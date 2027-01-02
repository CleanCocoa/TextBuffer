import TextBuffer
import XCTest

/// A client buffer which can synchronously notify its owner before returning.
@MainActor
private final class ClientBuffer: @MainActor Buffer {
    private let text = MutableStringBuffer("ab")
    var didInsert: (() -> Void)?
    var didReplace: (() -> Void)?

    var range: NSRange { text.range }
    var content: String { text.content }
    var selectedRange: NSRange {
        get { text.selectedRange }
        set { text.selectedRange = newValue }
    }
    func content(in range: NSRange) throws(BufferAccessFailure) -> String {
        try text.content(in: range)
    }
    func unsafeCharacter(at location: Int) -> String { text.unsafeCharacter(at: location) }
    func insert(_ content: String, at location: Int) throws(BufferAccessFailure) {
        try text.insert(content, at: location)
        didInsert?()
    }
    func delete(in range: NSRange) throws(BufferAccessFailure) {
        try text.delete(in: range)
    }
    func replace(range: NSRange, with content: String) throws(BufferAccessFailure) {
        guard range.location > 0 else { throw .modificationForbidden(in: range) }
        try text.replace(range: range, with: content)
        didReplace?()
    }
    func modifying<T>(affectedRange: NSRange, _ block: () -> T) throws(BufferAccessFailure) -> T {
        try text.modifying(affectedRange: affectedRange, block)
    }
}

@MainActor
final class CustomRecordingTests: XCTestCase {
    func testClientNotifiesOwnerBeforeInsertReturns() throws {
        let base = ClientBuffer()
        let buffer = Undoable(base)
        base.didInsert = {
            base.didInsert = nil
            try! buffer.insert("Y", at: 0)
        }
        try buffer.recordingChanges {
            try buffer.insert("X", at: 1)
        }
        XCTAssertEqual(buffer.content, "YaXb")
        buffer.undo()
        XCTAssertEqual(buffer.content, "ab")
        buffer.redo()
        XCTAssertEqual(buffer.content, "YaXb")
    }

    func testRollbackKeepsTheProtectedPrefixOutsideBothInverses() {
        let base = ClientBuffer()
        let buffer = Undoable(base)
        base.didInsert = {
            base.didInsert = nil
            try! buffer.insert("Y", at: 1)
        }
        XCTAssertThrowsError(try buffer.recordingChanges {
            try buffer.insert("X", at: 1)
            XCTAssertEqual(buffer.content, "aYXb")
            throw RecordingTests.Stop.cancel
        }) { XCTAssertEqual($0 as? RecordingTests.Stop, .cancel) }
        XCTAssertEqual(buffer.content, "ab")
    }

    func testRollbackRejectsNewWritesFromClientCallbacks() {
        let base = ClientBuffer()
        let buffer = Undoable(base)
        var refused = false
        base.didInsert = {
            base.didInsert = nil
            do {
                try buffer.insert("Y", at: 0)
            } catch {
                refused = true
            }
        }
        XCTAssertThrowsError(try buffer.recordingChanges {
            try buffer.delete(in: NSRange(location: 0, length: 1))
            throw RecordingTests.Stop.cancel
        }) { XCTAssertEqual($0 as? RecordingTests.Stop, .cancel) }
        XCTAssertTrue(refused)
        XCTAssertEqual(buffer.content, "ab")
        XCTAssertFalse(buffer.undoManager!.canUndo)
    }

    func testReplacingWithIdenticalTextStillPrecedesTheCallback() throws {
        let base = ClientBuffer()
        let buffer = Undoable(base)
        base.didReplace = {
            base.didReplace = nil
            try! buffer.insert("Y", at: 0)
        }
        try buffer.recordingChanges {
            try buffer.replace(range: NSRange(location: 1, length: 1), with: "b")
        }
        XCTAssertEqual(buffer.content, "Yab")
        buffer.undo()
        XCTAssertEqual(buffer.content, "ab")
        buffer.redo()
        XCTAssertEqual(buffer.content, "Yab")
    }

    func testClientVetoOnlyReversesEarlierSuccessfulWrites() {
        let buffer = Undoable(ClientBuffer())
        XCTAssertThrowsError(try buffer.recordingChanges {
            try buffer.insert("X", at: 2)
            try buffer.replace(range: NSRange(location: 0, length: 1), with: "too long")
        }) { XCTAssertTrue($0 is BufferAccessFailure) }
        XCTAssertEqual(buffer.content, "ab")
        XCTAssertFalse(buffer.undoManager!.canUndo)
    }
}
