import XCTest
import TextBuffer

@MainActor
final class MixedHistoryTests: XCTestCase {
    func testDirectEditAndNestedWrapperEditUndoTogether() throws {
        let base = MutableStringBuffer("abcd")
        let buffer = TransferableUndoable(base)
        try buffer.undoGrouping {
            try buffer.insert("!", at: 4)
            try buffer.modifying(affectedRange: NSRange(location: 0, length: 2)) {
                buffer.undoGrouping {
                    try! buffer.insert("X", at: 1)
                }
                try! base.insert("Y", at: 0)
            }
        }
        XCTAssertEqual(buffer.content, "YaXbcd!")
        buffer.undo()
        XCTAssertEqual(buffer.content, "abcd")
        buffer.redo()
        XCTAssertEqual(buffer.content, "YaXbcd!")
    }

    func testDirectReplacementBesideWrapperReplacement() throws {
        let base = RopeBuffer("abcd")
        let buffer = TransferableUndoable(base)
        try buffer.modifying(affectedRange: buffer.range) {
            try! base.replace(range: NSRange(location: 0, length: 1), with: "x")
            try! buffer.replace(range: NSRange(location: 2, length: 1), with: "y")
        }
        XCTAssertEqual(buffer.content, "xbyd")
        buffer.undo()
        XCTAssertEqual(buffer.content, "abcd")
        buffer.redo()
        XCTAssertEqual(buffer.content, "xbyd")
    }
}
