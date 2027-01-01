//  Copyright © 2027 Christian Tietze. All rights reserved. Distributed under the MIT License.

import XCTest
import TextBuffer

/// What every kind of buffer promises alike. Each row runs against each entry of ``ContractKinds``.
@MainActor
final class BufferContractTests: XCTestCase {
    /// UTF-16 offsets: a 0, 🎉 1-2, e 3, combining accent 4, CR 5, LF 6, b 7.
    private let mixed = "a🎉e\u{301}\r\nb"

    private let invalidRanges = [
        NSRange(location: 9, length: 0),
        NSRange(location: 8, length: 1),
        NSRange(location: 0, length: 9),
        NSRange(location: -1, length: 0),
        NSRange(location: -1, length: 2),
        NSRange(location: 2, length: -1),
        NSRange(location: 1, length: Int.max),
        NSRange(location: NSNotFound, length: 0),
    ]

    private func assertState(
        _ buffer: any ContractBuffer, _ text: String, selection: NSRange? = nil,
        _ message: String, line: UInt = #line
    ) {
        XCTAssertEqual(Array(buffer.content.utf16), Array(text.utf16), message, line: line)
        if let selection { XCTAssertEqual(buffer.selectedRange, selection, message, line: line) }
    }

    // MARK: - Reading

    func testReading() throws {
        let rows: [(NSRange, String)] = [
            (NSRange(location: 0, length: 0), ""),
            (NSRange(location: 8, length: 0), ""),
            (NSRange(location: 2, length: 0), ""),
            (NSRange(location: 0, length: 8), mixed),
            (NSRange(location: 7, length: 1), "b"),
            (NSRange(location: 1, length: 1), "🎉"),
            (NSRange(location: 2, length: 1), "🎉"),
            (NSRange(location: 2, length: 2), "🎉e\u{301}"),
            (NSRange(location: 3, length: 1), "e\u{301}"),
            (NSRange(location: 4, length: 1), "e\u{301}"),
            (NSRange(location: 5, length: 2), "\r\n"),
        ]
        for kind in ContractKinds.all {
            let buffer = kind.make(mixed)
            XCTAssertEqual(buffer.range, NSRange(location: 0, length: 8), kind.name)
            for (range, expected) in rows {
                XCTAssertEqual(Array(try buffer.content(in: range).utf16), Array(expected.utf16), "\(kind.name) \(range)")
            }
            XCTAssertEqual(try buffer.character(at: 2), "🎉", kind.name)
            XCTAssertEqual(buffer.unsafeCharacter(at: 2), "🎉", kind.name)
        }
    }

    func testEmptyBuffer() throws {
        let start = NSRange(location: 0, length: 0)
        for kind in ContractKinds.all {
            var buffer = kind.make("")
            XCTAssertEqual(buffer.range, start, kind.name)
            XCTAssertEqual(try buffer.content(in: start), "", kind.name)
            XCTAssertEqual(try buffer.lineRange(for: start), start, kind.name)
            XCTAssertEqual(try buffer.wordRange(for: start), start, kind.name)
            XCTAssertThrowsError(try buffer.character(at: 0), kind.name)
            try buffer.delete(in: start)
            try buffer.insert("é")
            assertState(buffer, "é", selection: NSRange(location: 1, length: 0), kind.name)
        }
    }

    func testInvalidRangesThrowAndChangeNothing() {
        let selection = NSRange(location: 3, length: 2)
        for kind in ContractKinds.all {
            var buffer = kind.make(mixed)
            buffer.select(selection)
            for range in invalidRanges {
                let row = "\(kind.name) \(range)"
                XCTAssertThrowsError(try buffer.content(in: range), row) { XCTAssert($0 is BufferAccessFailure, row) }
                XCTAssertThrowsError(try buffer.lineRange(for: range), row)
                XCTAssertThrowsError(try buffer.wordRange(for: range), row)
                XCTAssertThrowsError(try buffer.delete(in: range), row)
                XCTAssertThrowsError(try buffer.replace(range: range, with: "X"), row)
                XCTAssertThrowsError(try buffer.modifying(affectedRange: range) { XCTFail(row) }, row)
            }
            for location in [-1, 9, Int.max] {
                XCTAssertThrowsError(try buffer.insert("X", at: location), "\(kind.name) \(location)")
            }
            XCTAssertThrowsError(try buffer.character(at: 8), kind.name)
            assertState(buffer, mixed, selection: selection, kind.name)
        }
    }

    // MARK: - Line breaks

    func testLineBreaks() throws {
        for lineBreak in ["\n", "\r", "\r\n", "\u{85}", "\u{2028}", "\u{2029}"] {
            let size = lineBreak.utf16.count
            let first = NSRange(location: 0, length: 2 + size)
            let second = NSRange(location: 2 + size, length: 2)
            for kind in ContractKinds.all {
                let row = "\(kind.name) \(lineBreak.debugDescription)"
                let buffer = kind.make("ab" + lineBreak + "cd")
                XCTAssertEqual(try buffer.lineRange(for: NSRange(location: 0, length: 0)), first, row)
                XCTAssertEqual(try buffer.lineRange(for: NSRange(location: 2, length: 0)), first, row)
                XCTAssertEqual(try buffer.lineRange(for: NSRange(location: 1 + size, length: 1)), first, row)
                XCTAssertEqual(try buffer.lineRange(for: NSRange(location: 2 + size, length: 0)), second, row)
                XCTAssertEqual(try buffer.lineRange(for: NSRange(location: 4 + size, length: 0)), second, row)
                XCTAssertEqual(try buffer.lineRange(for: NSRange(location: 1, length: size + 2)), buffer.range, row)

                let end = NSRange(location: 2 + size, length: 0)
                XCTAssertEqual(try kind.make("ab" + lineBreak).lineRange(for: end), end, row)
            }
        }
    }

    func testPositionBetweenCarriageReturnAndLineFeedBelongsToTheirLine() {
        for kind in ContractKinds.all {
            let range = NSRange(location: 3, length: 0)
            XCTAssertEqual(try kind.make("ab\r\ncd").lineRange(for: range), NSRange(location: 0, length: 4), kind.name)
        }
    }

    func testVerticalTabAndFormFeedDoNotEndALine() {
        for kind in ContractKinds.all {
            let range = NSRange(location: 0, length: 0)
            XCTAssertEqual(try kind.make("a\u{B}b\u{C}c").lineRange(for: range), NSRange(location: 0, length: 5), kind.name)
        }
    }

    // MARK: - Editing

    private struct EditRow {
        let selection: NSRange
        let edit: ContractEdit
        let text: String
        let selectionAfter: NSRange
        let line: UInt

        init(_ location: Int, _ length: Int, _ edit: ContractEdit, _ text: String, _ locationAfter: Int, _ lengthAfter: Int, line: UInt = #line) {
            selection = NSRange(location: location, length: length)
            self.edit = edit
            self.text = text
            selectionAfter = NSRange(location: locationAfter, length: lengthAfter)
            self.line = line
        }
    }

    /// Start text is 0123456789.
    private let editRows: [EditRow] = [
        EditRow(5, 0, .insert("XX", at: 0), "XX0123456789", 7, 0),
        EditRow(5, 0, .insert("XX", at: 5), "01234XX56789", 7, 0),
        EditRow(5, 0, .insert("XX", at: 6), "012345XX6789", 5, 0),
        EditRow(10, 0, .insert("XX", at: 10), "0123456789XX", 12, 0),
        EditRow(3, 4, .insert("XX", at: 3), "012XX3456789", 5, 4),
        EditRow(3, 4, .insert("XX", at: 5), "01234XX56789", 3, 4),
        EditRow(3, 4, .insert("XX", at: 7), "0123456XX789", 3, 4),
        EditRow(3, 4, .insert("", at: 3), "0123456789", 3, 4),
        EditRow(5, 0, .delete(NSRange(location: 1, length: 2)), "03456789", 3, 0),
        EditRow(5, 0, .delete(NSRange(location: 3, length: 4)), "012789", 3, 0),
        EditRow(3, 4, .delete(NSRange(location: 2, length: 2)), "01456789", 2, 3),
        EditRow(3, 4, .delete(NSRange(location: 4, length: 2)), "01236789", 3, 2),
        EditRow(3, 4, .delete(NSRange(location: 6, length: 3)), "0123459", 3, 3),
        EditRow(3, 4, .delete(NSRange(location: 0, length: 10)), "", 0, 0),
        EditRow(3, 4, .delete(NSRange(location: 10, length: 0)), "0123456789", 3, 4),
        EditRow(5, 0, .replace(NSRange(location: 5, length: 1), with: "XX"), "01234XX6789", 7, 0),
        EditRow(3, 4, .replace(NSRange(location: 2, length: 2), with: "XYZ"), "01XYZ456789", 5, 3),
        EditRow(3, 4, .replace(NSRange(location: 4, length: 2), with: "XYZ"), "0123XYZ6789", 3, 2),
        EditRow(3, 4, .replace(NSRange(location: 3, length: 4), with: "é🎉"), "012é🎉789", 6, 0),
        EditRow(3, 4, .replace(NSRange(location: 8, length: 2), with: ""), "01234567", 3, 4),
        EditRow(5, 0, .type("XX"), "01234XX56789", 7, 0),
        EditRow(3, 4, .type("XX"), "012XX789", 5, 0),
        EditRow(0, 10, .type(""), "", 0, 0),
    ]

    func testEditsMoveTheSelection() throws {
        for kind in ContractKinds.all {
            for row in editRows {
                var buffer = kind.make("0123456789")
                buffer.select(row.selection)
                try buffer.apply(row.edit)
                assertState(buffer, row.text, selection: row.selectionAfter, "\(kind.name) \(row.edit)", line: row.line)
            }
        }
    }

    /// Edits may separate a base from its accent or CR from LF, but not the halves of a surrogate pair.
    func testEveryRangeOfMixedTextIsEditedExactlyOrRejected() throws {
        let units = Array(mixed.utf16)
        for kind in ContractKinds.all {
            for start in 0...units.count {
                for end in start...units.count {
                    for replacement in ["", "x", "é🎉\u{2029}"] {
                        let range = NSRange(location: start, length: end - start)
                        let row = "\(kind.name) \(range) \(replacement.debugDescription)"
                        var buffer = kind.make(mixed)
                        buffer.select(NSRange(location: 0, length: 0))
                        if start == 2 || end == 2 {
                            XCTAssertThrowsError(try buffer.replace(range: range, with: replacement), row)
                            assertState(buffer, mixed, selection: NSRange(location: 0, length: 0), row)
                        } else {
                            try buffer.replace(range: range, with: replacement)
                            let expected = units[..<start] + Array(replacement.utf16) + units[end...]
                            XCTAssertEqual(Array(buffer.content.utf16), Array(expected), row)
                        }
                    }
                }
            }
        }
    }

    #if os(macOS)
    /// AppKit widens a selection to whole composed characters. Other buffers keep it as set.
    func testOnlyTextViewsWidenASelectionThatCutsACharacter() {
        let half = NSRange(location: 2, length: 1)
        for kind in ContractKinds.all {
            var buffer = kind.make(mixed)
            buffer.select(half)
            let isView = kind.name.contains("NSTextViewBuffer")
            XCTAssertEqual(buffer.selectedRange, isView ? NSRange(location: 1, length: 2) : half, kind.name)
        }
    }
    #endif

    #if os(macOS)
    func testSelectingInAViewWithoutAnUndoManager() {
        let view = textView("abcd")
        XCTAssertNil(view.textView.undoManager)
        let buffer = Undoable(view)
        buffer.select(NSRange(location: 1, length: 2))
        XCTAssertEqual(buffer.selectedRange, NSRange(location: 1, length: 2))
    }
    #endif

    // MARK: - Undo

    func testUndoAndRedoRestoreEachEdit() throws {
        for kind in ContractKinds.histories {
            for row in editRows {
                var buffer = kind.make("0123456789")
                let restoresSelection = type(of: buffer).undoRestoresSelection
                let message = "\(kind.name) \(row.edit)"
                buffer.select(row.selection)
                try buffer.apply(row.edit)
                buffer.undoStep()
                assertState(buffer, "0123456789", selection: restoresSelection ? row.selection : nil, message, line: row.line)
                buffer.redoStep()
                assertState(buffer, row.text, selection: restoresSelection ? row.selectionAfter : nil, message, line: row.line)
            }
        }
    }

    func testUndoRestoresExactUnitsOfPartialCharacters() throws {
        let edits: [ContractEdit] = [
            .delete(NSRange(location: 4, length: 1)),
            .delete(NSRange(location: 3, length: 1)),
            .delete(NSRange(location: 6, length: 1)),
            .insert("x", at: 6),
            .insert("\u{301}", at: 3),
            .replace(NSRange(location: 1, length: 3), with: "\u{301}"),
        ]
        for kind in ContractKinds.histories {
            for edit in edits {
                var buffer = kind.make(mixed)
                try buffer.apply(edit)
                let edited = buffer.content
                XCTAssertNotEqual(Array(edited.utf16), Array(mixed.utf16), "\(kind.name) \(edit)")
                buffer.undoStep()
                assertState(buffer, mixed, "\(kind.name) \(edit)")
                buffer.redoStep()
                assertState(buffer, edited, "\(kind.name) \(edit)")
            }
        }
    }

    func testGroupIsOneStep() throws {
        for kind in ContractKinds.histories {
            var buffer = kind.make("ab")
            try buffer.insert("0", at: 2)
            try buffer.group([.insert("1", at: 0), .delete(NSRange(location: 1, length: 1)), .insert("2", at: 2)])
            assertState(buffer, "1b20", kind.name)
            buffer.undoStep()
            assertState(buffer, "ab0", kind.name)
            buffer.undoStep()
            assertState(buffer, "ab", kind.name)
            buffer.undoStep()
            assertState(buffer, "ab", "nothing left: \(kind.name)")
            buffer.redoStep()
            buffer.redoStep()
            assertState(buffer, "1b20", kind.name)
            buffer.redoStep()
            assertState(buffer, "1b20", "nothing left: \(kind.name)")
        }
    }

    func testFailingGroupKeepsItsFinishedEditsAsOneStep() {
        for kind in ContractKinds.histories {
            var buffer = kind.make("ab")
            XCTAssertThrowsError(
                try buffer.group([.insert("1", at: 0), .insert("2", at: 3), .delete(NSRange(location: 9, length: 1))]),
                kind.name
            )
            assertState(buffer, "1ab2", kind.name)
            buffer.undoStep()
            assertState(buffer, "ab", kind.name)
        }
    }

    func testRejectedEditKeepsRedoAndNewEditDropsIt() throws {
        for kind in ContractKinds.histories {
            var buffer = kind.make("a🎉")
            try buffer.insert("X", at: 3)
            buffer.undoStep()
            XCTAssertThrowsError(try buffer.insert("Y", at: 2), kind.name)
            XCTAssertThrowsError(try buffer.delete(in: NSRange(location: 3, length: 1)), kind.name)
            XCTAssertThrowsError(try buffer.replace(range: NSRange(location: 1, length: 1), with: ""), kind.name)
            buffer.select(NSRange(location: 1, length: 0))
            buffer.redoStep()
            assertState(buffer, "a🎉X", kind.name)

            buffer.undoStep()
            try buffer.insert("Z", at: 0)
            buffer.redoStep()
            assertState(buffer, "Za🎉", kind.name)
        }
    }

    func testEditsInsideModifyingUndoAsOneStep() throws {
        try assertEditsInsideModifyingUndo(Undoable(MutableStringBuffer("abcd")))
        try assertEditsInsideModifyingUndo(Undoable(RopeBuffer("abcd")))
        try assertEditsInsideModifyingUndo(TransferableUndoable(MutableStringBuffer("abcd")))
        try assertEditsInsideModifyingUndo(TransferableUndoable(RopeBuffer("abcd")))
        #if os(macOS)
        try assertEditsInsideModifyingUndo(Undoable(textView("abcd"), undoManager: manualUndoManager()))
        try assertEditsInsideModifyingUndo(TransferableUndoable(textView("abcd")))
        #endif
    }

    private func assertEditsInsideModifyingUndo<Kind: ContractHistoryBuffer & AnyObject>(
        _ buffer: Kind, line: UInt = #line
    ) throws {
        var buffer = buffer
        let wrapper = buffer
        func run(_ edits: [ContractEdit], expecting text: String) throws {
            try buffer.modifying(affectedRange: NSRange(location: 0, length: 2)) {
                var inner = wrapper
                do { for edit in edits { try inner.apply(edit) } } catch { XCTFail("\(error)", line: line) }
            }
            assertState(buffer, text, "\(Kind.self) edited", line: line)
            buffer.undoStep()
            assertState(buffer, "abcd", "\(Kind.self) undone", line: line)
            buffer.redoStep()
            assertState(buffer, text, "\(Kind.self) redone", line: line)
            buffer.undoStep()
        }
        try run([.insert("XY", at: 1)], expecting: "aXYbcd")
        try run([.delete(NSRange(location: 0, length: 1)), .insert("é", at: 1)], expecting: "bécd")
        try run([.delete(NSRange(location: 0, length: 4))], expecting: "")
    }
}
