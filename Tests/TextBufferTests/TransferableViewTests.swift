import AppKit
import XCTest
import TextBuffer

@MainActor
final class TransferableViewTests: XCTestCase {
    func testUndoOfWrappedInsertionPreservesUntouchedAttachment() throws {
        let base = textView("ab")
        let storage = try XCTUnwrap(base.textView.textStorage)
        let attachment = NSTextAttachment()
        storage.insert(NSAttributedString(attachment: attachment), at: 1)
        let buffer = TransferableUndoable(base)
        buffer.insertionLocation = 0
        try buffer.modifying(affectedRange: buffer.range) {
            try! buffer.insert("X", at: 3)
        }
        buffer.undo()
        XCTAssertEqual(buffer.content, "a\u{fffc}b")
        XCTAssertTrue(storage.attribute(.attachment, at: 1, effectiveRange: nil) as? NSTextAttachment === attachment)
        buffer.redo()
        XCTAssertEqual(buffer.content, "a\u{fffc}bX")
        XCTAssertTrue(storage.attribute(.attachment, at: 1, effectiveRange: nil) as? NSTextAttachment === attachment)
    }
}
