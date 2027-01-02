import AppKit
import XCTest
import TextBuffer

@MainActor
final class MixedViewHistoryTests: XCTestCase {
    func testMixedEditsPreserveUntouchedAttachmentAndColour() throws {
        try checkMixedEdits(delayed: false)
    }

    func testMixedEditsInsideOuterStorageEdit() throws {
        try checkMixedEdits(delayed: true)
    }

    func testDirectInsertionBesideIdenticalColouredLetterAfterWrapperEdit() throws {
        let base = textView("aab")
        let storage = try XCTUnwrap(base.textView.textStorage)
        storage.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 1, length: 1))
        let buffer = TransferableUndoable(base)
        buffer.insertionLocation = 0
        try buffer.modifying(affectedRange: NSRange(location: 0, length: 1)) {
            try! buffer.replace(range: NSRange(location: 2, length: 1), with: "y")
            try! base.insert("a", at: 0)
        }
        XCTAssertEqual(buffer.content, "aaay")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor, .red)
        buffer.undo()
        XCTAssertEqual(buffer.content, "aab")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor, .red)
        buffer.redo()
        XCTAssertEqual(buffer.content, "aaay")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor, .red)
    }

    func testNestedDirectDeletionHasItsOwnAnnouncedSpan() throws {
        let base = textView("abcde")
        let storage = try XCTUnwrap(base.textView.textStorage)
        storage.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 1, length: 1))
        let buffer = TransferableUndoable(base)
        buffer.insertionLocation = 0
        let first = NSRange(location: 0, length: 1)
        let last = NSRange(location: 3, length: 2)
        try buffer.modifying(affectedRange: first) {
            try! base.replace(range: first, with: "x")
            try! buffer.modifying(affectedRange: last) {
                try! base.delete(in: last)
            }
        }
        XCTAssertEqual(buffer.content, "xbc")
        buffer.undo()
        XCTAssertEqual(buffer.content, "abcde")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor, .red)
        buffer.redo()
        XCTAssertEqual(buffer.content, "xbc")
    }

    private func checkMixedEdits(delayed: Bool) throws {
        let base = textView("acb")
        let storage = try XCTUnwrap(base.textView.textStorage)
        let attachment = NSTextAttachment()
        storage.insert(NSAttributedString(attachment: attachment), at: 1)
        storage.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 2, length: 1))
        let buffer = TransferableUndoable(base)
        buffer.insertionLocation = 0
        let first = NSRange(location: 0, length: 1)
        func edit() throws {
            try buffer.modifying(affectedRange: first) {
                try! base.replace(range: first, with: "x")
                try! buffer.replace(range: NSRange(location: 3, length: 1), with: "y")
            }
        }
        if delayed { try base.wrapAsEditing(edit) } else { try edit() }
        func checkMiddle() {
            XCTAssertTrue(storage.attribute(.attachment, at: 1, effectiveRange: nil) as? NSTextAttachment === attachment)
            XCTAssertEqual(storage.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor, .red)
        }
        checkMiddle()
        buffer.undo()
        XCTAssertEqual(buffer.content, "a\u{fffc}cb")
        checkMiddle()
        buffer.redo()
        XCTAssertEqual(buffer.content, "x\u{fffc}cy")
        checkMiddle()
    }
}
