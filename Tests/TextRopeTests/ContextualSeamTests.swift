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
}
