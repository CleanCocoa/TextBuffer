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

extension MixedHistoryTests {
    func testTransientDirectEditChangesWhichOffsetsAreLegal() throws {
        let base = MutableStringBuffer("ab")
        let buffer = TransferableUndoable(base)
        let both = NSRange(location: 0, length: 2)
        try buffer.modifying(affectedRange: both) {
            try! buffer.replace(range: both, with: "😀")
            try! base.replace(range: both, with: "ab")
            try! buffer.insert("X", at: 1)
            try! buffer.delete(in: NSRange(location: 1, length: 1))
            try! base.replace(range: both, with: "😀")
        }
        XCTAssertEqual(buffer.content, "😀")
        buffer.undo()
        XCTAssertEqual(buffer.content, "ab")
        buffer.redo()
        XCTAssertEqual(buffer.content, "😀")
    }
}

extension MixedHistoryTests {
    func testWrappedEditBeyondTheAnnouncedRangeDoesNotHideDirectEdit() throws {
        let base = MutableStringBuffer("abcd")
        let buffer = TransferableUndoable(base)
        let first = NSRange(location: 0, length: 1)
        try buffer.modifying(affectedRange: first) {
            try! base.replace(range: first, with: "x")
            try! buffer.replace(range: NSRange(location: 3, length: 1), with: "y")
        }
        XCTAssertEqual(buffer.content, "xbcy")
        buffer.undo()
        XCTAssertEqual(buffer.content, "abcd")
        buffer.redo()
        XCTAssertEqual(buffer.content, "xbcy")
    }
}
