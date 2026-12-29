@testable import TextRope

/// Every structural rule of the tree, independent of a test framework.
/// The Properties package compiles this file through a symlink.
func treeInvariantViolations(in rope: TextRope) -> [String] {
    let root = rope.root
    return leafDepthViolations(in: root)
        + childCountViolations(in: root, isRoot: true)
        + chunkSizeViolations(in: root)
        + splitCRLFViolations(in: root)
        + leafSeamViolations(in: root)
        + summaryViolations(in: root)
        + heightViolations(in: root)
}

private func leafDepthViolations(in root: TextRope.Node) -> [String] {
    func depths(_ node: TextRope.Node, _ depth: Int) -> [Int] {
        node.isLeaf ? [depth] : node.children.flatMap { depths($0, depth + 1) }
    }
    let leafDepths = depths(root, 0)
    return Set(leafDepths).count == 1 ? [] : ["Leaves at inconsistent depths: \(leafDepths)"]
}

private func childCountViolations(in node: TextRope.Node, isRoot: Bool) -> [String] {
    guard !node.isLeaf else { return [] }
    let count = node.children.count
    var violations: [String] = []
    if count > TextRope.Node.maxChildren {
        violations.append("Inner node has \(count) children, max is \(TextRope.Node.maxChildren)")
    }
    if !isRoot && count < TextRope.Node.minChildren {
        violations.append("Non-root inner node has \(count) children, min is \(TextRope.Node.minChildren)")
    }
    return violations + node.children.flatMap { childCountViolations(in: $0, isRoot: false) }
}

func collectLeaves(_ node: TextRope.Node) -> [TextRope.Node] {
    if node.isLeaf { return [node] }
    var result: [TextRope.Node] = []
    for child in node.children {
        result.append(contentsOf: collectLeaves(child))
    }
    return result
}

/// Exact ADR-012 chunk-size predicates — no fuzzy byte tolerances:
/// - A leaf may exceed `maxChunkUTF8` only when its chunk is a single grapheme cluster
///   (the whole-cluster leaf).
/// - A leaf may fall below `minChunkUTF8` only under provable boundary starvation: for
///   each adjacent leaf, the combined slice exceeds `maxChunkUTF8` **and** has no
///   `Character` boundary in its legal `[low, high]` window, so no conforming
///   redistribution exists. A leaf without neighbors (single-leaf tree) is vacuously
///   justified.
func chunkSizeViolations(in root: TextRope.Node) -> [String] {
    let leaves = collectLeaves(root)
    var violations: [String] = []
    for (index, leaf) in leaves.enumerated() {
        let size = leaf.chunk.utf8.count
        if size > TextRope.Node.maxChunkUTF8 && leaf.chunk.count > 1 {
            violations.append("Leaf \(index) has \(size) UTF-8 bytes and more than one Character, max is \(TextRope.Node.maxChunkUTF8)")
        }
        if size < TextRope.Node.minChunkUTF8 {
            for neighborIndex in [index - 1, index + 1] where leaves.indices.contains(neighborIndex) {
                let combined = neighborIndex < index
                    ? leaves[neighborIndex].chunk + leaf.chunk
                    : leaf.chunk + leaves[neighborIndex].chunk
                if !isStarvationJustified(combined: combined) {
                    violations.append("Leaf \(index) has \(size) UTF-8 bytes, min is \(TextRope.Node.minChunkUTF8), and redistribution with leaf \(neighborIndex) (combined \(combined.utf8.count) bytes) would conform")
                }
            }
        }
    }
    return violations
}

/// True when no conforming two-way split of `combined` exists (ADR-012 boundary
/// starvation): the combination is too large for one chunk, and its legal window
/// `[max(min, count - max), min(max, count - min)]` holds no `Character` boundary.
/// An empty window (`count > 2 * maxChunkUTF8`, reachable only next to an oversized
/// whole-cluster leaf) is trivially boundary-free.
private func isStarvationJustified(combined: String) -> Bool {
    let count = combined.utf8.count
    guard count > TextRope.Node.maxChunkUTF8 else { return false }
    let low = max(TextRope.Node.minChunkUTF8, count - TextRope.Node.maxChunkUTF8)
    let high = min(TextRope.Node.maxChunkUTF8, count - TextRope.Node.minChunkUTF8)
    guard low <= high else { return true }
    // Enumerate the legal boundaries independently of the split-point search.
    var offset = 0
    for character in combined {
        offset += character.utf8.count
        if offset > high { return true }
        if offset >= low { return false }
    }
    return true
}

/// ADR-012: chunk seams always fall on `Character` boundaries. A seam inside a grapheme
/// cluster is unconditionally a violation — there is no starvation carve-out for seams.
func leafSeamViolations(in root: TextRope.Node) -> [String] {
    let leaves = collectLeaves(root)
    guard leaves.count > 1 else { return [] }
    let content = leaves.map(\.chunk).joined()
    let utf8 = content.utf8
    var violations: [String] = []
    var offset = 0
    for (index, leaf) in leaves.dropLast().enumerated() {
        offset += leaf.chunk.utf8.count
        let candidate = utf8.index(utf8.startIndex, offsetBy: offset)
        if String.Index(candidate, within: content) == nil {
            violations.append("Chunk seam after leaf \(index) at UTF-8 offset \(offset) falls inside a grapheme cluster")
        }
    }
    return violations
}

private func splitCRLFViolations(in root: TextRope.Node) -> [String] {
    let leaves = collectLeaves(root)
    return zip(leaves, leaves.dropFirst()).enumerated().compactMap { index, pair in
        guard pair.0.chunk.utf8.last == UInt8(ascii: "\r"), pair.1.chunk.utf8.first == UInt8(ascii: "\n") else { return nil }
        return "CRLF pair split across adjacent leaves \(index) and \(index + 1)"
    }
}

private func summaryViolations(in node: TextRope.Node) -> [String] {
    var violations: [String] = []
    var expected = TextRope.Summary.zero
    if node.isLeaf {
        expected.utf8 = node.chunk.utf8.count
        expected.utf16 = node.chunk.utf16.count
        for byte in node.chunk.utf8 where byte == 10 { expected.lines += 1 }
    } else {
        for child in node.children {
            violations += summaryViolations(in: child)
            expected.utf8 += child.summary.utf8
            expected.utf16 += child.summary.utf16
            expected.lines += child.summary.lines
        }
    }
    if node.summary != expected {
        violations.append("\(node.isLeaf ? "Leaf" : "Inner node") summary mismatch: stored \(node.summary), recomputed \(expected)")
    }
    return violations
}

private func heightViolations(in root: TextRope.Node) -> [String] {
    var violations: [String] = []
    func actualHeight(_ node: TextRope.Node) -> UInt8 {
        // `isLeaf` reads the stored height, so judge by the children instead.
        let actual = node.children.isEmpty ? 0 : node.children.map(actualHeight).max()! + 1
        if node.height != actual {
            violations.append("Height mismatch: stored \(node.height), actual \(actual)")
        }
        return actual
    }
    _ = actualHeight(root)
    return violations
}
