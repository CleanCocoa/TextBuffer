import AppKit
import XCTest
import TextBuffer

@MainActor
final class ViewHistoryTests: XCTestCase {
    func testModificationLeavesCompositionForTheInputMethodToCommit() throws {
        let base = textView("ab")
        let view = base.textView
        let wrapper = Undoable(base, undoManager: UndoManager())
        view.setMarkedText("ka", selectedRange: NSRange(location: 2, length: 0),
                           replacementRange: NSRange(location: 1, length: 0))
        XCTAssertEqual(view.string, "akab")
        XCTAssertThrowsError(try wrapper.modifying(affectedRange: wrapper.range) {
            try! wrapper.delete(in: NSRange(location: 1, length: 2))
        }) { error in
            XCTAssertEqual((error as? BufferAccessFailure)?.label, "modification not allowed")
        }
        XCTAssertEqual(view.markedRange(), NSRange(location: 1, length: 2))
        view.insertText("か", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.string, "aかb")
    }
}

extension ViewHistoryTests {
    @MainActor private final class Delegate: NSObject, NSTextViewDelegate {
        let manager = UndoManager()
        func undoManager(for view: NSTextView) -> UndoManager? { manager }
    }

    func testModificationRefusesTwoActiveHistories() throws {
        let base = textView("abcd")
        let delegate = Delegate()
        defer { withExtendedLifetime(delegate) {} }
        base.textView.delegate = delegate
        base.textView.allowsUndo = true
        let wrapper = Undoable(base, undoManager: manualUndoManager())
        assertThrows(try wrapper.modifying(affectedRange: wrapper.range) {
            try! wrapper.insert("X", at: 1)
        }, error: .modificationForbidden(in: NSRange(location: 0, length: 4)))
        XCTAssertEqual(base.content, "abcd")
        XCTAssertFalse(delegate.manager.canUndo)
        XCTAssertFalse(wrapper.undoManager!.canUndo)

        base.textView.allowsUndo = false
        try wrapper.modifying(affectedRange: wrapper.range) { try! wrapper.insert("X", at: 1) }
        XCTAssertEqual(base.content, "aXbcd")
        wrapper.undo()
        XCTAssertEqual(base.content, "abcd")
        XCTAssertFalse(delegate.manager.canUndo)
    }
}
