import TextBuffer
import XCTest

@MainActor
final class RecordingTests: XCTestCase {
    enum Stop: Error { case cancel }

    func testOneUndoIncludesCallbackAndRedoRestoresFinalSelection() throws {
        let buffer = Undoable(MutableStringBuffer("ab"))
        func callback() throws { try buffer.insert("Y", at: 0) }
        let count = try buffer.recordingChanges {
            try buffer.insert("X", at: 1)
            try callback()
            buffer.selectedRange = NSRange(location: 1, length: 2)
            return buffer.range.length
        }
        XCTAssertEqual(count, 4)
        XCTAssertEqual(buffer.content, "YaXb")
        buffer.insertionLocation = 4
        buffer.undo()
        XCTAssertEqual(buffer.content, "ab")
        XCTAssertEqual(buffer.selectedRange, NSRange(location: 0, length: 0))
        XCTAssertFalse(buffer.undoManager!.canUndo)
        buffer.redo()
        XCTAssertEqual(buffer.content, "YaXb")
        XCTAssertEqual(buffer.selectedRange, NSRange(location: 1, length: 2))
    }

    func testThrowRestoresExactScalarsAndKeepsRedo() throws {
        let buffer = Undoable(RopeBuffer("e\u{301}b"))
        buffer.insertionLocation = 2
        try buffer.insert("!", at: 3)
        buffer.undo()
        XCTAssertThrowsError(try buffer.recordingChanges {
            try buffer.delete(in: NSRange(location: 1, length: 1))
            try buffer.replace(range: NSRange(location: 0, length: 1), with: "YZ")
            throw Stop.cancel
        }) { XCTAssertEqual($0 as? Stop, .cancel) }
        XCTAssertEqual(Array(buffer.content.utf16), [101, 769, 98])
        XCTAssertEqual(buffer.insertionLocation, 2)
        XCTAssertFalse(buffer.undoManager!.canUndo)
        buffer.redo()
        XCTAssertEqual(Array(buffer.content.utf16), [101, 769, 98, 33])
    }

    func testDirectCallbackEditsAroundWrapperWriteKeepTheirOrder() throws {
        let base = MutableStringBuffer("ab")
        let buffer = Undoable(base)
        try buffer.recordingChanges {
            try base.insert("!", at: 2)
            try buffer.insert("X", at: 1)
            try base.insert("Y", at: 0)
        }
        XCTAssertEqual(buffer.content, "YaXb!")
        buffer.undo()
        XCTAssertEqual(buffer.content, "ab")
        buffer.redo()
        XCTAssertEqual(buffer.content, "YaXb!")
    }

    func testThrowAfterDirectCallbackRollsBackBeforeReturning() throws {
        let base = RopeBuffer("ab")
        let buffer = Undoable(base)
        XCTAssertThrowsError(try buffer.recordingChanges {
            try buffer.insert("X", at: 1)
            try base.insert("Y", at: 0)
            throw Stop.cancel
        }) { XCTAssertEqual($0 as? Stop, .cancel) }
        XCTAssertEqual(buffer.content, "ab")
        XCTAssertFalse(buffer.undoManager!.canUndo)
    }
}
