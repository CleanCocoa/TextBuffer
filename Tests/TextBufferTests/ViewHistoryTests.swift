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
