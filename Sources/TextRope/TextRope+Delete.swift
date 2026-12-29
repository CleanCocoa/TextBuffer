extension TextRope {
    /// Removes the content within a half-open range of UTF-16 code unit offsets.
    ///
    /// - Invariant: `utf16Range` must be within `0..<utf16Count`.
    public mutating func delete(in utf16Range: Range<Int>) {
        precondition(utf16Range.lowerBound >= 0, "delete range location \(utf16Range.lowerBound) must be non-negative")
        precondition(utf16Range.upperBound <= utf16Count, "delete range end \(utf16Range.upperBound) exceeds utf16Count \(utf16Count)")
        if utf16Range.isEmpty { return }
        let suffix = indicatorSuffix(at: utf16Range.upperBound)
        let end = utf16Range.upperBound + suffix.utf16.count
        let remainingTail = utf16Count - end
        deleteSplice(in: utf16Range.lowerBound..<end)
        if !suffix.isEmpty { insert(suffix, at: utf16Count - remainingTail) }
    }

    mutating func deleteSplice(in utf16Range: Range<Int>) {
        ensureUnique()

        let start = utf16Range.lowerBound
        let end = utf16Range.upperBound

        _ = Self.deleteFromNode(root, utf16Start: start, utf16End: end)

        if root.isLeaf, root.summary.utf8 > Node.maxChunkUTF8 {
            root = Self.buildTree(from: Self.chunkLeaves(from: root.chunk[...]))
        }
        if root.children.count > Node.maxChildren {
            let siblings = root.splitInner()
            root = Self.buildTree(from: [root] + siblings)
        }
        while !root.isLeaf && root.children.count == 1 {
            root = root.children[0]
        }

        if root.summary.utf8 == 0 {
            root = Node.emptyLeaf()
        }
    }

    private static func deleteFromNode(_ node: Node, utf16Start: Int, utf16End: Int) -> Bool {
        if node.isLeaf {
            return deleteFromLeaf(node, utf16Start: utf16Start, utf16End: utf16End)
        } else {
            return deleteFromInner(node, utf16Start: utf16Start, utf16End: utf16End)
        }
    }

    private static func deleteFromLeaf(_ node: Node, utf16Start: Int, utf16End: Int) -> Bool {
        let localStart = max(0, utf16Start)
        let localEnd = min(node.summary.utf16, utf16End)

        if localStart >= localEnd { return false }

        let utf16View = node.chunk.utf16
        let startIdx = utf16View.index(utf16View.startIndex, offsetBy: localStart)
        let endIdx = utf16View.index(utf16View.startIndex, offsetBy: localEnd)

        // A single BMP scalar has an independent byte and LF contribution.
        // Leave partial surrogate pairs on the general mutation path.
        if localEnd - localStart == 1, let scalar = Unicode.Scalar(utf16View[startIdx]) {
            node.summary.subtract(Summary.of(String(scalar)))
            node.chunk.removeSubrange(startIdx..<endIdx)
        } else {
            node.chunk.removeSubrange(startIdx..<endIdx)
            node.summary = Summary.of(node.chunk)
        }

        return node.chunk.utf8.count < Node.minChunkUTF8
    }

    private static func deleteFromInner(_ node: Node, utf16Start: Int, utf16End: Int) -> Bool {
        var utf16Pos = 0
        var indicesToRemove: [Int] = []
        var oversizedLeaves: [Int] = []
        var childBecameUndersized = false

        for i in 0..<node.children.count {
            // Read only the scalar, never the node: a `Node` binding here would be a second
            // strong reference still live when `ensureUniqueChild(at:)` runs below, making
            // `isKnownUniquelyReferenced` fail and forcing a path copy on every delete (DEF-003).
            let childUTF16 = node.children[i].summary.utf16
            let childEnd = utf16Pos + childUTF16

            if utf16Pos >= utf16End { break }

            if childEnd <= utf16Start {
                utf16Pos = childEnd
                continue
            }

            let localStart = utf16Start - utf16Pos
            let localEnd = utf16End - utf16Pos

            if localStart <= 0 && localEnd >= childUTF16 {
                indicesToRemove.append(i)
            } else {
                node.ensureUniqueChild(at: i)
                if deleteFromNode(node.children[i], utf16Start: localStart, utf16End: localEnd) {
                    childBecameUndersized = true
                }
                if node.children[i].isLeaf, node.children[i].summary.utf8 > Node.maxChunkUTF8 {
                    oversizedLeaves.append(i)
                }
            }

            utf16Pos = childEnd
        }

        // A leaf may exceed the maximum only as a single Character. Removing its joiner or base
        // can leave several.
        for i in oversizedLeaves.reversed() {
            let leaves = chunkLeaves(from: node.children[i].chunk[...])
            guard leaves.count > 1 else { continue }
            node.children.replaceSubrange(i...i, with: leaves)
            indicesToRemove = indicesToRemove.map { $0 > i ? $0 + leaves.count - 1 : $0 }
            childBecameUndersized = true
        }
        for i in indicesToRemove.reversed() {
            node.children.remove(at: i)
        }

        // Joining across a deletion can replace two leaves with three.
        // Only children on the edited path can have grown, and those are
        // already unique. Split from the right to preserve earlier indices.
        for i in node.children.indices.reversed() where node.children[i].children.count > Node.maxChildren {
            let siblings = node.children[i].splitInner()
            node.children.insert(contentsOf: siblings, at: i + 1)
        }

        // The seam scan is an unconditional or-term (DEF-016): a deletion can expose a
        // joining adjacency (e.g. removing a base character whose combining mark starts
        // the next leaf) while no child became undersized and none was removed. The
        // absorbable-starved-edge scan is another (DEF-017): a within-parent merge below
        // can emit an undersized leaf at its parent's edge whose document-order neighbor
        // sits under the adjacent sibling subtree, with nothing removed and no *child of
        // this node* reporting undersize — only this or-term opens the gate for that shape.
        if childBecameUndersized || !indicesToRemove.isEmpty || hasGraphemeSeam(node)
            || hasAbsorbableStarvedEdge(node) {
            mergeUndersizedChildren(node)
        }
        recalculateSummary(node)

        return node.children.count < Node.minChildren
    }

    private static func hasGraphemeSeam(_ node: Node) -> Bool {
        guard node.children.count > 1 else { return false }
        for i in 0..<(node.children.count - 1) {
            if graphemeSeam(between: node.children[i], and: node.children[i + 1]) {
                return true
            }
        }
        return false
    }

    private static func hasAbsorbableStarvedEdge(_ node: Node) -> Bool {
        guard node.children.count > 1 else { return false }
        for i in 0..<(node.children.count - 1) {
            if absorbableStarvedEdge(between: node.children[i], and: node.children[i + 1]) {
                return true
            }
        }
        return false
    }

    static func recalculateSummary(_ node: Node) {
        var summary = Summary.zero
        for child in node.children {
            summary.add(child.summary)
        }
        node.summary = summary
    }
}
