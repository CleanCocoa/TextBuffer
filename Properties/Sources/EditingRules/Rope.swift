@testable import TextRope

/// Compare raw scalar splices with a UTF-16 array on small trees of height 0 to 2.
/// Any bytes form a valid script. The same bytes always replay the same edits.
public func ropeEdits(_ input: [UInt8]) throws {
    var bytes = input.makeIterator()
    func next() -> Int { Int(bytes.next() ?? 0) }

    let shape = next()
    let leaves = [0, 1, 2, 9][shape % 4]
    let large = [600, 900].map { "e" + String(repeating: "\u{301}", count: $0) }
    var initial = String(repeating: "a", count: leaves * TextRope.Node.maxChunkUTF8)
    if shape >= 128 {
        initial += String(repeating: "a", count: 800) + large[shape % 2]
        if shape >= 192 { initial += large[1 - shape % 2] }
    }
    var trial = try RopeTrial(initial)
    let fragments = [
        "", "", "a", "\r", "\n", "\u{301}", "\u{200D}", "\u{600}", "🇩", "👩", "💻", "🏽", "👩\u{200D}", "\u{600}🇩",
        "क", "\u{94D}", "e\u{301}", String(repeating: "🇪🇫", count: 150), String(repeating: "🇪", count: 257),
        "e" + String(repeating: "\u{301}", count: 1100), String(repeating: "b", count: 1023), String(repeating: "c\r\n", count: 700),
    ]
    // One Character that falls apart when a joiner goes.
    let joined = String(repeating: "👩\u{200D}", count: 320)
    while let byte = bytes.next() {
        let place = next()
        let length = next()
        // Half of the edits start within four units of a leaf seam or a document edge.
        let seams = trial.seams
        let near = seams[place / 2 % seams.count] + length / 16 % 9 - 4
        let start = trial.scalarOffset(place.isMultiple(of: 2) ? near : trial.units.count * place / 255)
        let removed = [0, 0, 1, 2, 3, 5, 1024, 5000][length % 8]
        let end = trial.scalarOffset(start + removed)
        let insert = byte >= 240 ? joined : byte >= 224 ? large[Int(byte % 2)] : fragments[Int(byte) % fragments.count]
        try trial.splice(start..<max(start, end), with: insert)
    }
    try trial.finish()
}

/// Apply literal scalar-aligned splices with the same checks as the generated edits.
public func ropeSplices(_ initial: String, _ edits: [(range: Range<Int>, text: String)]) throws {
    var trial = try RopeTrial(initial)
    for edit in edits { try trial.splice(edit.range, with: edit.text) }
    try trial.finish()
}

/// A suspected fault at the seam between the first two children of the root.
public enum RopeSeam: CaseIterable, Sendable {
    /// Prepend and a lone indicator end one subtree, then more indicators arrive.
    case prependIndicators
    /// Removing the separator between Prepend and flags joins them across subtrees.
    case prependSeparator
    /// An indicator without a partner ends one subtree before a long flag paste.
    case loneIndicator
    /// One Character larger than a leaf arrives, grows, and loses its base.
    case oversizedCluster
    /// Removing the separator between ZWJ and an emoji joins them.
    case joinerSeparator
    /// Text inserted before a trailing ZWJ joins it to the next subtree.
    case joinerContext
}

/// Run one suspicion on a tree of the given height and return the number of edits.
/// The variant selects lengths and offsets.
public func ropeSeamEdits(_ seam: RopeSeam, height: Int, variant: [Int]) throws -> Int {
    func pick(_ index: Int, _ count: Int) -> Int { index < variant.count ? variant[index] % count : 0 }
    func indicators(_ count: Int) -> String {
        String(String.UnicodeScalarView((0..<count).map { Unicode.Scalar(0x1F1E6 + UInt32($0 % 26))! }))
    }

    switch seam {
    case .prependIndicators:
        var (trial, at) = try RopeTrial.seam(height: height, tail: "\u{600}🇩", head: "")
        try trial.splice(at..<at, with: indicators(pick(0, 1100) + 1))
        try trial.splice(at - 2..<at, with: "")
        try trial.splice(at - 3..<at - 2, with: "")
        try trial.splice(at - 3..<at - 3, with: "\u{600}")
        return try trial.finish()

    case .prependSeparator:
        var (trial, at) = try RopeTrial.seam(height: height, tail: "\u{600}\n", head: indicators(pick(0, 1100) + 1))
        try trial.splice(at - 1..<at, with: "")
        try trial.splice(at - 1..<at - 1, with: "\n")
        try trial.splice(at - 1..<at, with: "🇫")
        return try trial.finish()

    case .loneIndicator:
        var (trial, at) = try RopeTrial.seam(height: height, tail: "🇩", head: "")
        let count = pick(0, 1100) + 1
        try trial.splice(at..<at, with: indicators(count))
        try trial.splice(at - 2..<at, with: "")
        try trial.splice(at - 2..<at - 2, with: "🇫")
        let middle = at + 2 * (count / 2)
        try trial.splice(middle..<middle, with: "a")
        try trial.splice(middle..<middle + 1, with: "")
        return try trial.finish()

    case .oversizedCluster:
        var (trial, at) = try RopeTrial.seam(height: height, tail: "", head: "")
        let start = at + pick(0, 9) - 4
        let marks = 1000 + pick(1, 1300)
        try trial.splice(start..<start, with: "e" + String(repeating: "\u{301}", count: marks))
        try trial.splice(start + 1 + marks / 2..<start + 1 + marks / 2, with: "\u{302}")
        try trial.splice(start..<start + 1, with: "")
        try trial.splice(start + marks / 3..<start + marks / 3, with: "x")
        try trial.splice(start..<start + marks / 2, with: "")
        return try trial.finish()

    case .joinerSeparator:
        let length = [1, 2, 1023, 1024, 2048, 2049, 5000][pick(0, 7)]
        let before = pick(1, 2) == 0
        let short = length < 3
        let separator = String(repeating: "-", count: length)
        var (trial, at) = try RopeTrial.seam(
            height: height, tail: "👩\u{200D}" + (short && before ? separator : ""),
            head: (short && before ? "" : separator) + "💻")
        let start = short && before ? at - length : at
        try trial.splice(start..<start + length, with: "")
        try trial.splice(start..<start, with: "-")
        try trial.splice(start..<start + 1, with: "")
        return try trial.finish()

    case .joinerContext:
        let base = ["👩", "👩🏽", "👩\u{200D}👩"][pick(0, 3)]
        let extenders = String(repeating: "\u{FE0F}", count: pick(1, 3))
        var (trial, at) = try RopeTrial.seam(height: height, tail: "x" + extenders + "\u{200D}", head: "💻")
        let start = at - 1 - pick(1, 3)
        try trial.splice(start..<start, with: base)
        try trial.splice(start..<start + base.utf16.count, with: "")
        try trial.splice(start - 1..<start, with: base)
        return try trial.finish()
    }
}

private struct RopeTrial {
    private(set) var rope: TextRope
    private(set) var units: [UInt16]
    private var copies: [(rope: TextRope, units: [UInt16])] = []

    init(_ text: String) throws {
        rope = TextRope(text)
        units = Array(text.utf16)
        try check(rope, units, "initial")
    }

    /// A tree whose first root seam falls exactly between `tail` and `head`.
    static func seam(height: Int, tail: String, head: String) throws -> (RopeTrial, Int) {
        let leaves = [1: 2, 2: 9, 3: 72][height]!
        let total = leaves * TextRope.Node.maxChunkUTF8
        let plain = TextRope(String(repeating: "a", count: total))
        let split = plain.root.children[0].summary.utf8
        let left = String(repeating: "a", count: split - tail.utf8.count) + tail
        let right = head + String(repeating: "b", count: max(0, total - split - head.utf8.count))
        let trial = try RopeTrial(left + right)
        let root = trial.rope.root
        guard Int(root.height) == height, root.children[0].summary.utf8 == split else {
            throw RuleFailure("setup lost the seam at height \(height) between \(tail.debugDescription) and \(head.prefix(4).debugDescription)")
        }
        return (trial, left.utf16.count)
    }

    var seams: [Int] { collectLeaves(rope.root).reduce(into: [0]) { $0.append($0.last! + $1.summary.utf16) } }

    /// Clamp to the document and step back from the middle of a surrogate pair.
    func scalarOffset(_ offset: Int) -> Int {
        let offset = min(max(offset, 0), units.count)
        return offset < units.count && UTF16.isTrailSurrogate(units[offset]) ? offset - 1 : offset
    }

    mutating func splice(_ range: Range<Int>, with text: String) throws {
        copies.append((rope, units))
        units.replaceSubrange(range, with: text.utf16)
        if range.isEmpty {
            rope.insert(text, at: range.lowerBound)
        } else if text.isEmpty {
            rope.delete(in: range)
        } else {
            rope.replace(range: range, with: text)
        }
        let summary = "\(text.unicodeScalars.prefix(4).map { String($0.value, radix: 16) }) (\(text.utf16.count) units)"
        let step = "edit \(copies.count) \(range) with \(summary)"
        try check(rope, units, step)
        try check(copies.last!.rope, copies.last!.units, "copy before \(step)")
    }

    /// Check every copy again and return the number of edits.
    @discardableResult
    func finish() throws -> Int {
        for (index, copy) in copies.enumerated() {
            try check(copy.rope, copy.units, "old copy \(index)")
        }
        return copies.count
    }

    private func check(_ rope: TextRope, _ units: [UInt16], _ step: String) throws {
        let content = rope.content
        guard Array(content.utf16) == units else {
            let actual = Array(content.utf16)
            let index = zip(actual, units).enumerated().first { $1.0 != $1.1 }?.offset ?? min(actual.count, units.count)
            throw RuleFailure("\(step): content differs at \(index), \(actual.count) units, expected \(units.count)")
        }
        let bytes = String(decoding: units, as: UTF16.self).utf8.count
        guard rope.utf16Count == units.count, rope.utf8Count == bytes, rope.isEmpty == units.isEmpty else {
            throw RuleFailure("\(step): counts \(rope.utf16Count), \(rope.utf8Count), expected \(units.count), \(bytes)")
        }
        let violations = treeInvariantViolations(in: rope)
        guard violations.isEmpty else {
            throw RuleFailure("\(step), height \(rope.root.height): \(violations.prefix(3).joined(separator: "; "))")
        }
    }
}
