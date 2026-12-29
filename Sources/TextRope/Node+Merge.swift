extension TextRope {
    /// Detects a grapheme seam between two adjacent subtrees (DEF-016): the left
    /// subtree's last `Character` and the right subtree's first `Character` lose their
    /// boundary under Swift stdlib segmentation. Regional indicators can
    /// regroup without changing the count. `\r\n` is the named special case (one Swift
    /// `Character`), matched by the general rule instead of by byte comparison.
    ///
    /// Producer/validator pairing: this predicate must stay in agreement with the
    /// test-side `leafSeamViolations` validator (`TreeInvariantValidation.swift`) — the
    /// same pairing `Node.isBoundaryStarved` has for starvation. Swift stdlib
    /// segmentation only; the TextRope target is Foundation-free (ADR-013).
    static func graphemeSeam(between left: Node, and right: Node) -> Bool {
        var last = left
        while !last.isLeaf { last = last.children[last.children.count - 1] }
        guard let leftEdge = last.chunk.last else { return false }

        var first = right
        while !first.isLeaf { first = first.children[0] }
        guard let rightEdge = first.chunk.first else { return false }

        let joined = String(leftEdge) + String(rightEdge)
        return joined.first!.utf8.count != leftEdge.utf8.count
    }
    /// Detects an adjacent-subtree pair whose facing edge leaves include an undersized
    /// one that the cross-seam combination could conformingly absorb (DEF-017, design
    /// D1/D3). Adjacency in ADR-012's starvation predicate is **document order** over
    /// the flattened leaf sequence — which inner node groups two adjacent leaves is a
    /// batching artifact — so an undersized leaf at its parent's edge must be judged
    /// against the facing edge leaf of the adjacent subtree, exactly as the test-side
    /// `chunkSizeViolations` validator does.
    static func absorbableStarvedEdge(between left: Node, and right: Node) -> Bool {
        var last = left
        while !last.isLeaf { last = last.children[last.children.count - 1] }

        var first = right
        while !first.isLeaf { first = first.children[0] }

        guard last.chunk.utf8.count < Node.minChunkUTF8
                || first.chunk.utf8.count < Node.minChunkUTF8 else { return false }

        let combined = last.chunk + first.chunk
        return !Node.isBoundaryStarved(combined[...])
    }

    /// Consuming the next sibling can change the preceding seam. Reconsider
    /// the replacement run from its first node, including its left neighbor.
    /// Prefer the right neighbor unless a small node is last. A starved
    /// leaf may still need the ADR-012 minimum-shortfall split.
    static func mergeUndersizedChildren(_ node: Node) {
        var pending = Array(node.children.reversed())
        var repaired = ContiguousArray<Node>()
        while let right = pending.popLast() {
            guard let left = repaired.last, needsMerge(left, right, last: pending.isEmpty) else {
                repaired.append(right)
                continue
            }
            repaired.removeLast()
            if left.isLeaf {
                let joined = left.chunk + right.chunk
                let chunks = Node.rebalancedChunks(in: joined[...])
                if chunks.count == 2, chunks[0].utf8.count == left.summary.utf8 {
                    // Same text and same byte boundary: already at the best split.
                    repaired.append(left)
                    repaired.append(right)
                } else {
                    pending.append(contentsOf: chunks.reversed().map { Node.leaf(String($0)) })
                }
            } else {
                let combined = Node.inner(left.children + right.children)
                mergeUndersizedChildren(combined)
                recalculateSummary(combined)
                if combined.children.count > Node.maxChildren {
                    pending.append(contentsOf: combined.splitInner().reversed())
                }
                pending.append(combined)
            }
        }
        node.children = repaired
    }

    private static func needsMerge(_ left: Node, _ right: Node, last: Bool) -> Bool {
        if left.isLeaf {
            if left.summary.utf8 < Node.minChunkUTF8 || (last && right.summary.utf8 < Node.minChunkUTF8) {
                return true
            }
        } else if left.children.count < Node.minChildren || (last && right.children.count < Node.minChildren) {
            return true
        }
        return graphemeSeam(between: left, and: right) || absorbableStarvedEdge(between: left, and: right)
    }
}
