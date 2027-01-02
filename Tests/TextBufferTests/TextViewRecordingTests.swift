#if os(macOS)
import AppKit
import TextBuffer
import XCTest

@MainActor
final class TextViewRecordingTests: XCTestCase {
    func testModifyingPublishesFinalCaretToDelegateDuringRecording() throws {
        final class Delegate: NSObject, NSTextViewDelegate {
            var caret: Int?
            func textDidChange(_ notification: Notification) {
                caret = (notification.object as? NSTextView)?.selectedRange().location
            }
        }
        let view = NSTextView(usingTextLayoutManager: false)
        view.string = "ab"
        let delegate = Delegate()
        view.delegate = delegate
        defer { withExtendedLifetime(delegate) {} }
        let buffer = Undoable(NSTextViewBuffer(textView: view), undoManager: UndoManager())
        buffer.insertionLocation = 1
        try buffer.recordingChanges {
            try buffer.modifying(affectedRange: buffer.range) {
                try! buffer.insert("!", at: 1)
            }
        }
        XCTAssertEqual(buffer.content, "a!b")
        XCTAssertEqual(delegate.caret, 2)
        XCTAssertEqual(buffer.insertionLocation, 2)
    }

    func testUndoCannotConsumePreviousViewEditDuringRecording() throws {
        let view = NSTextView()
        view.string = "ab"
        let manager = UndoManager()
        manager.groupsByEvent = false
        let buffer = Undoable(NSTextViewBuffer(textView: view), undoManager: manager)
        try buffer.recordingChanges { try buffer.insert("!", at: 2) }
        try buffer.recordingChanges {
            try buffer.insert("X", at: 0)
            buffer.undo()
        }
        XCTAssertEqual(view.string, "Xab!")
        buffer.undo()
        XCTAssertEqual(view.string, "ab!")
        buffer.undo()
        XCTAssertEqual(view.string, "ab")
    }

    func testRollbackRestoresColourAppliedByALaterStorageObserver() throws {
        let view = NSTextView()
        view.string = "ab"
        let buffer = Undoable(NSTextViewBuffer(textView: view), undoManager: UndoManager())
        let storage = try XCTUnwrap(view.textStorage)
        let first = NSRange(location: 0, length: 1)
        storage.addAttribute(.foregroundColor, value: NSColor.blue, range: first)
        XCTAssertThrowsError(try buffer.recordingChanges {
            let observer = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil) { _ in
                MainActor.assumeIsolated {
                    view.textStorage!.addAttribute(.foregroundColor, value: NSColor.red, range: first)
                }
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            try buffer.insert("!", at: 2)
            XCTAssertEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .red)
            throw RecordingTests.Stop.cancel
        })
        XCTAssertEqual(storage.string, "ab")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .blue)
    }

    func testRollbackRestoresAttachmentAndAttributesInsideOuterEdit() throws {
        let view = NSTextView()
        let base = NSTextViewBuffer(textView: view)
        let buffer = Undoable(base, undoManager: UndoManager())
        let storage = try XCTUnwrap(view.textStorage)
        let attachment = NSTextAttachment()
        storage.append(NSAttributedString(attachment: attachment))
        try base.wrapAsEditing {
            try base.insert("!", at: 1)
            XCTAssertThrowsError(try buffer.recordingChanges {
                try buffer.delete(in: NSRange(location: 0, length: 1))
                storage.addAttribute(.foregroundColor, value: NSColor.red, range: buffer.range)
                throw RecordingTests.Stop.cancel
            }) { XCTAssertEqual($0 as? RecordingTests.Stop, .cancel) }
        }
        XCTAssertEqual(buffer.content, "\u{fffc}!")
        XCTAssertTrue(storage.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment === attachment)
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor, .red)
        XCTAssertFalse(buffer.undoManager!.canUndo)
    }

    func testRejectsActiveCompositionBeforeRunningBody() throws {
        let view = NSTextView()
        view.string = "ab"
        view.setMarkedText("ka", selectedRange: NSRange(location: 2, length: 0),
                           replacementRange: NSRange(location: 1, length: 0))
        let buffer = Undoable(NSTextViewBuffer(textView: view), undoManager: UndoManager())
        XCTAssertThrowsError(try buffer.recordingChanges {
            XCTFail("Should wait for composition")
        }) { XCTAssertTrue($0 is BufferAccessFailure) }
        XCTAssertEqual(view.markedRange(), NSRange(location: 1, length: 2))
    }

    func testUnavailableStorageRefusesBeforeTouchingSelection() {
        final class View: NSTextView {
            var detached = false
            override var textStorage: NSTextStorage? { detached ? nil : super.textStorage }
        }
        final class DetachedBuffer: NSTextViewBuffer {
            override var selectedRange: NSRange {
                get { XCTFail("No selection to read"); return NSRange(location: 0, length: 0) }
                set { XCTFail("No selection to restore") }
            }
        }
        let view = View()
        let buffer = Undoable(DetachedBuffer(textView: view), undoManager: UndoManager())
        view.detached = true
        defer { view.detached = false }
        XCTAssertEqual(buffer.range, NSRange(location: 0, length: 0))
        XCTAssertThrowsError(try buffer.recordingChanges {
            XCTFail("No storage to edit")
        }) { XCTAssertTrue($0 is BufferAccessFailure) }
    }
}
#endif
