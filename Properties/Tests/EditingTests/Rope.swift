import EditingRules
import PropertyBased
import Testing

@Test func ropeEdits() async {
    await propertyCheck(count: 200, input: Gen.int(in: 0...255).array(of: 1...19)) { input in
        try EditingRules.ropeEdits(input.map { UInt8($0) })
    }
}

@Test(arguments: [
    [2, 107, 0, 0, 147, 66, 21],
    [5, 41, 0, 80, 2, 61],
    [0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 195, 0, 0, 2, 19],
] as [[UInt8]])
func ropeEditsReplay(_ input: [UInt8]) throws {
    try EditingRules.ropeEdits(input)
}

/// Twelve variants per height.
@Test(arguments: [
    (.prependIndicators, 144), (.prependSeparator, 108), (.loneIndicator, 180), (.joinerSeparator, 108), (.joinerContext, 108),
] as [(RopeSeam, Int)])
func ropeSeams(_ seam: RopeSeam, _ expectedEdits: Int) async {
    await checkSeam(seam, expectedEdits)
}

@Test func ropeOversizedClusters() async {
    await checkSeam(.oversizedCluster, 180)
}

private func checkSeam(_ seam: RopeSeam, _ expectedEdits: Int) async {
    var edits = 0
    for height in 1...3 {
        await propertyCheck(count: 12, input: Gen.int(in: 0...9999).array(of: 2)) { variant in
            edits += try ropeSeamEdits(seam, height: height, variant: variant)
        }
    }
    #expect(edits == expectedEdits)
}

private func run(_ text: String, _ count: Int) -> String { String(repeating: text, count: count) }

private struct Replay: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let initial: String
    let range: Range<Int>
    let text: String

    init(_ name: String, _ initial: String, _ range: Range<Int>, _ text: String) {
        (testDescription, self.initial, self.range, self.text) = (name, initial, range, text)
    }
}

private let replays: [Replay] = [
    Replay("ZWJ gains an emoji before it at the end of a leaf",
           run("a", 2045) + "\u{200D}💻" + run("b", 2044), 2045..<2045, "👩"),
    Replay("ZWJ gains an emoji by replacement",
           run("a", 2045) + "\u{200D}💻" + run("b", 2044), 2044..<2045, "👩"),
    Replay("long paste completes a flag after Prepend",
           run("a", 2042) + "\u{600}🇩" + run("b", 2048), 2045..<2045, run("🇪", 513)),
    Replay("three-way split leaves a mergeable leaf",
           run("a", 4096), 2048..<2048, run("\u{301}", 1000)),
    Replay("seam repair leaves a starved leaf before its right neighbor",
           run("a", 4096), 2048..<2048, run("\u{301}", 513)),
    Replay("starved leaf at a parent edge ignores the neighboring parent",
           run("a", 9 * 2048), 11240..<11240, "e" + run("\u{301}", 600)),
    Replay("deleting a separator overfills an inner node",
           run("a", 16376) + "👩\u{200D}-💻" + run("b", 16380), 16379..<16380, ""),
]

@Test(arguments: replays)
private func ropeReplay(_ replay: Replay) throws {
    try ropeSplices(replay.initial, [(replay.range, replay.text)])
}

/// The rope traps, so the edit runs in its own process.
@Test func ropeOversizedSeamReplay() async {
    await #expect(processExitsWith: .success) {
        try ropeSplices(String(repeating: "a", count: 4096), [(2048..<2048, String(repeating: "\u{301}", count: 1025))])
    }
}
