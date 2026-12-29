extension TextRope {
    /// - Invariant: `utf16Offset` must be in `0...utf16Count`.
    public mutating func insert(_ string: String, at utf16Offset: Int) {
        precondition(utf16Offset >= 0 && utf16Offset <= utf16Count, "insert offset \(utf16Offset) out of range 0...\(utf16Count)")
        if string.isEmpty { return }
        let suffix = indicatorSuffix(at: utf16Offset)
        let prefix = unpairedIndicator(before: utf16Offset, joining: string)
        let start = utf16Offset - prefix.utf16.count
        if !suffix.isEmpty || !prefix.isEmpty {
            deleteSplice(in: start..<(utf16Offset + suffix.utf16.count))
        }
        let utf16Offset = start
        let string = suffix.isEmpty && prefix.isEmpty ? string : prefix + string + suffix
        ensureUnique()
        if root.isLeaf {
            spliceIntoLeaf(root, at: utf16Offset, content: string)
            if root.chunk.utf8.count > Node.maxChunkUTF8 {
                root = Self.buildTree(from: Self.chunkLeaves(from: root.chunk[...]))
            }
            return
        }
        let siblings = insertIntoNode(root, at: utf16Offset, content: string).siblings
        if !siblings.isEmpty {
            root = Self.buildTree(from: [root] + siblings)
        }
        while !root.isLeaf && root.children.count == 1 {
            root = root.children[0]
        }
    }

    /// The nodes split off after `node`, and whether its first and last leaf may have changed.
    private typealias Insertion = (siblings: [Node], first: Bool, last: Bool)

    private func insertIntoNode(_ node: Node, at utf16Offset: Int, content: String) -> Insertion {
        if node.isLeaf {
            return (insertIntoLeaf(node, at: utf16Offset, content: content), true, true)
        }

        var remaining = utf16Offset
        for i in 0..<node.children.count {
            let childUTF16 = node.children[i].summary.utf16
            if remaining < childUTF16 || i == node.children.count - 1 {
                node.ensureUniqueChild(at: i)
                let (siblings, first, last) = insertIntoNode(node.children[i], at: remaining, content: content)
                if !siblings.isEmpty {
                    node.children.insert(contentsOf: siblings, at: i + 1)
                }
                // Either edge can change, including the context of a trailing
                // joiner. Repair across parent boundaries just as deletion does.
                func needsRepair(before index: Int) -> Bool {
                    guard index > 0, index < node.children.count else { return false }
                    let left = node.children[index - 1]
                    let right = node.children[index]
                    return Self.graphemeSeam(between: left, and: right)
                        || Self.absorbableStarvedEdge(between: left, and: right)
                }
                let next = i + 1 + siblings.count
                var reaches = (first: first && i == 0, last: last && next == node.children.count)
                if (first && needsRepair(before: i)) || (last && needsRepair(before: next))
                    || (!node.children[i].isLeaf && node.children[i].children.count < Node.minChildren) {
                    Self.mergeUndersizedChildren(node)
                    reaches = (true, true)
                }
                Self.recalculateSummary(node)
                let split = node.children.count > Node.maxChildren ? node.splitInner() : []
                return (split, reaches.first, reaches.last)
            }
            remaining -= childUTF16
        }
        return ([], false, false)
    }

    private func insertIntoLeaf(_ node: Node, at utf16Offset: Int, content: String) -> [Node] {
        spliceIntoLeaf(node, at: utf16Offset, content: content)

        guard node.chunk.utf8.count > Node.maxChunkUTF8 else { return [] }
        // Re-chunk the whole overflowing leaf so a starved residual-band split is repaired
        // against the chunk carved before it (chunkLeaves), not taken in isolation.
        let leaves = Self.chunkLeaves(from: node.chunk[...])
        node.chunk = leaves[0].chunk
        node.summary = leaves[0].summary
        return Array(leaves.dropFirst())
    }

    private func spliceIntoLeaf(_ node: Node, at utf16Offset: Int, content: String) {
        let utf16View = node.chunk.utf16
        let insertIdx: String.Index
        if utf16Offset >= node.summary.utf16 {
            insertIdx = node.chunk.endIndex
        } else {
            insertIdx = utf16View.index(utf16View.startIndex, offsetBy: utf16Offset)
        }

        node.chunk.insert(contentsOf: content, at: insertIdx)
        // Bytes, UTF-16 units and LF bytes are additive even when the
        // insertion joins adjacent graphemes. Splits rebuild their own summaries.
        node.summary.add(Summary.of(content))
    }
}
