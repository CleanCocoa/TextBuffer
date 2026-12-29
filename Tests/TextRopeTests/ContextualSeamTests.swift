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
}
