import XCTest
@testable import TextRope

/// Compare the split-point searches with every boundary found by walking the Characters.
final class BoundarySearchTests: XCTestCase {
    private func offsets(_ text: Substring) -> [Int] {
        text.reduce(into: [0]) { $0.append($0.last! + $1.utf8.count) }
    }

    private func offset(_ index: String.Index?, in text: Substring) -> Int? {
        index.map { text.utf8.distance(from: text.startIndex, to: $0) }
    }

    func testNearestBoundaryAgreesWithEnumeration() {
        let marks = String(repeating: "\u{301}", count: 4)
        let texts = [
            "abcdef", "ae" + marks + "b", "x\r\ny\r\n", "a👩🏽\u{200D}💻b", "🇩🇪🇫🇷🇪", "\u{600}🇩🇪a", marks + "a" + marks,
            "\u{200D}👩\u{200D}", "क\u{94D}षa", "\u{1100}\u{1161}\u{11A8}b",
        ]
        var checks = 0
        for text in texts {
            // A slice must not take context from the string around it.
            let whole = "👩\u{200D}🇩" + text + "\u{301}🇪"
            let start = whole.utf8.index(whole.startIndex, offsetBy: "👩\u{200D}🇩".utf8.count)
            let embedded = whole[start..<whole.utf8.index(start, offsetBy: text.utf8.count)]
            for slice in [text[...], embedded] {
                let count = slice.utf8.count
                let boundaries = offsets(slice)
                for low in 0...count {
                    for high in low...count {
                        for target in 0...count {
                            let expected = boundaries.filter { (low...high).contains($0) }
                                .min { (abs($0 - target), $0) < (abs($1 - target), $1) }
                            let actual = offset(TextRope.Node.boundary(in: slice, nearest: target, within: low...high), in: slice)
                            XCTAssertEqual(actual, expected, "\(text.debugDescription) \(low)...\(high) near \(target)")
                            checks += 1
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checks, 10_000)
    }

    func testShortfallSplitAgreesWithEnumeration() {
        let min = TextRope.Node.minChunkUTF8, max = TextRope.Node.maxChunkUTF8
        for before in [0, 1, 500, 1022, 1023] {
            for after in [0, 1, 500, 1022, 1023] {
                for marks in [520, 700, 1000, 1300] {
                    let text = String(repeating: "a", count: before) + "e" + String(repeating: "\u{301}", count: marks)
                        + String(repeating: "b", count: after)
                    let count = text.utf8.count
                    guard count > max else { continue }
                    func shortfall(_ p: Int) -> Int { Swift.max(0, min - p) + Swift.max(0, min - (count - p)) }
                    let expected = offsets(text[...])
                        .filter { $0 >= Swift.max(1, count - max) && $0 <= Swift.min(max, count - 1) }
                        .min { (shortfall($0), $0) < (shortfall($1), $1) }
                    let actual = offset(TextRope.Node.minimalShortfallSplitPoint(in: text[...]), in: text[...])
                    XCTAssertEqual(actual, expected, "\(before) a, \(marks) marks, \(after) b")
                }
            }
        }
    }
}
