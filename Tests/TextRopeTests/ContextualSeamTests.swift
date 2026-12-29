import XCTest
@testable import TextRope

final class ContextualSeamTests: XCTestCase {
    func testPrependBeforeIndicatorPaste() {
        let left = String(repeating: "a", count: 2042) + "\u{600}🇩"
        let right = String(repeating: "b", count: 2048)
        let paste = String(repeating: "🇪", count: 513)
        var rope = TextRope(left + right)
        rope.insert(paste, at: left.utf16.count)
        XCTAssertTrue(rope.content.utf16.elementsEqual((left + paste + right).utf16))
        verifyTreeInvariants(rope)
    }

    func testInsertingPictographBeforeTrailingJoiner() {
        let prefix = String(repeating: "a", count: 2045)
        let suffix = "\u{200D}💻" + String(repeating: "b", count: 2044)
        var rope = TextRope(prefix + suffix)
        rope.insert("👩", at: 2045)
        XCTAssertTrue(rope.content.utf16.elementsEqual((prefix + "👩" + suffix).utf16))
        verifyTreeInvariants(rope)
    }

    func testStarvedEdgeAcrossParents() {
        var rope = TextRope(String(repeating: "a", count: 18432))
        rope.insert("e" + String(repeating: "\u{301}", count: 600), at: 11240)
        verifyTreeInvariants(rope)
    }

    func testStarvedEdgeAfterJoining() {
        var rope = TextRope(String(repeating: "a", count: 4096))
        rope.insert(String(repeating: "\u{301}", count: 513), at: 2048)
        verifyTreeInvariants(rope)
    }

    func testJoinedEmojiExpandsFullParents() {
        let left = String(repeating: "a", count: 16376) + "👩\u{200D}"
        let right = "💻" + String(repeating: "b", count: 16380)
        var rope = TextRope(left + "-" + right)
        rope.delete(in: 16379..<16380)
        XCTAssertTrue(rope.content.utf16.elementsEqual((left + right).utf16))
        verifyTreeInvariants(rope)
    }

    func testJoinedEmojiExpandsFullRootAndChild() {
        for leaves in [8, 24] {
            let left = String(repeating: "a", count: 8184) + "👩\u{200D}"
            let right = "💻" + String(repeating: "b", count: (leaves - 4) * 2048 - 4)
            var rope = TextRope(left + "-" + right)
            rope.delete(in: 8187..<8188)
            XCTAssertTrue(rope.content.utf16.elementsEqual((left + right).utf16))
            verifyTreeInvariants(rope)
        }
    }

    func testCombiningPasteAtSeam() {
        for count in [1000, 1025] {
            let half = String(repeating: "a", count: 2048)
            let marks = String(repeating: "\u{301}", count: count)
            var rope = TextRope(half + half)
            rope.insert(marks, at: 2048)
            XCTAssertTrue(rope.content.utf16.elementsEqual((half + marks + half).utf16))
            verifyTreeInvariants(rope)
        }
    }

    func testCombiningPasteLeavesMergeableMiddleChunk() {
        let left = String(repeating: "a", count: 1901)
        let right = "e" + String(repeating: "\u{301}", count: 900) + String(repeating: "a", count: 99)
        var rope = TextRope(left + right)
        rope.insert(String(repeating: "\u{301}", count: 74), at: 1901)
        verifyTreeInvariants(rope)
    }

    func testPreviouslyStarvedLeafCanMergeAfterRightNeighborShrinks() {
        let base = String(repeating: "a", count: 800) + "e" + String(repeating: "\u{301}", count: 600)
        var rope = TextRope(base + String(repeating: "a", count: 300))
        rope.insert(String(repeating: "a", count: 1347), at: 1701)
        verifyTreeInvariants(rope)
        rope.delete(in: 2647..<3048)
        verifyTreeInvariants(rope)
    }

    func testDeletingInsideOversizedCharacterSplitsItsLeaf() {
        let emoji = String(repeating: "👩\u{200D}", count: 300)
        let cases = [
            ("joiner", String(emoji.unicodeScalars.dropLast()), "\u{200D}", emoji + "👩"),
            ("emoji between joiners", emoji, "👩", "\u{200D}" + emoji + "👩"),
            ("Hangul vowel", String(repeating: "\u{1100}", count: 400), "\u{1161}", String(repeating: "\u{11A8}", count: 400)),
        ]
        for (name, left, removed, right) in cases {
            for padding in [0, 2048] {
                let ascii = String(repeating: "a", count: padding)
                let start = padding + left.utf16.count
                var rope = TextRope(ascii + left + removed + right + ascii)
                rope.delete(in: start..<start + removed.utf16.count)
                XCTAssertTrue(rope.content.utf16.elementsEqual((ascii + left + right + ascii).utf16), name)
                XCTAssertEqual(treeInvariantViolations(in: rope), [], "\(name), \(padding) a on each side")
            }
        }
    }
}
