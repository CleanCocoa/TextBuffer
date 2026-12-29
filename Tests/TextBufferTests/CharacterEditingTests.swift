import XCTest
import TextBuffer

final class CharacterEditingTests: XCTestCase {
    func testLogicalCommands() throws {
        let sample = "👍🏽e\u{301}\r\n👨‍👩‍👧‍👦"
        func check<B: CharacterEditing>(_ original: B) throws {
            var b = original
            XCTAssertNil(try b.characterRange(before: .start))
            XCTAssertNil(try b.characterRange(after: .utf16(19)))
            XCTAssertThrowsError(try b.characterRange(before: .utf16(Int.min)))
            XCTAssertThrowsError(try b.characterRange(after: .utf16(Int.max)))
            XCTAssertEqual(try b.characterRange(at: .utf16(1)), NSRange(location: 0, length: 4))
            XCTAssertEqual(try b.characterRange(before: .utf16(8)), NSRange(location: 6, length: 2))
            XCTAssertEqual(try b.characterRange(after: .utf16(4)), NSRange(location: 4, length: 2))
            b.selectedRange = NSRange(location: 2, length: 2)
            XCTAssertThrowsError(try b.deleteForward())
            XCTAssertThrowsError(try b.expandingToCharacterBoundaries(NSRange(location: 1, length: 2)))
            b.selectedRange = try b.expandingToCharacterBoundaries(b.selectedRange)
            try b.replaceSelection(with: "👍🏻")
            XCTAssertEqual(b.insertionLocation, 4)
            try b.moveBackward()
            XCTAssertEqual(b.insertionLocation, 0)
            try b.moveForward()
            try b.deleteForward()
            XCTAssertEqual(b.content, "👍🏻\r\n👨‍👩‍👧‍👦")
            b.insertionLocation = b.range.length
            try b.deleteBackward()
            XCTAssertEqual(b.content, "👍🏻\r\n")
        }
        try check(RopeBuffer(sample))
        try check(MutableStringBuffer(sample))
        try check(SendableRopeBuffer(sample))
    }

    @MainActor
    func testCaretAndReplay() throws {
        let foundation = Undoable(RopeBuffer("\rX\n"))
        foundation.insertionLocation = 2
        try foundation.deleteBackward()
        XCTAssertEqual(foundation.content, "\r\n")
        XCTAssertEqual(foundation.insertionLocation, 0)
        try foundation.moveForward()
        foundation.undo()
        XCTAssertEqual(foundation.content, "\rX\n")
        XCTAssertEqual(foundation.insertionLocation, 2)
        try foundation.moveBackward()
        foundation.redo()
        XCTAssertEqual(foundation.content, "\r\n")
        XCTAssertEqual(foundation.insertionLocation, 0)

        let editor = TransferableUndoable(MutableStringBuffer("👍🏽"))
        try editor.replaceCharacter(at: .start, with: "👍🏻")
        try editor.moveBackward()
        editor.undo()
        XCTAssertEqual(editor.content, "👍🏽")
        try editor.deleteBackward()
        try editor.moveForward()
        XCTAssertThrowsError(try editor.replaceCharacter(at: .utf16(2), with: "x"))
        XCTAssertTrue(editor.canRedo)
        var snapshot = editor.sendableSnapshot()
        snapshot.redo()
        XCTAssertEqual(snapshot.content, "👍🏻")
        XCTAssertEqual(snapshot.insertionLocation, 4)
        snapshot.undo()
        XCTAssertEqual(snapshot.insertionLocation, 0)
    }

    func testNestedGroup() throws {
        var b = SendableRopeBuffer("\rX\n")
        b.insertionLocation = 1
        try b.undoGrouping {
            try $0.deleteForward()
            XCTAssertEqual($0.insertionLocation, 2)
            try $0.replaceSelection(with: "a")
        }
        b.undo()
        XCTAssertEqual(b.content, "\rX\n")
        XCTAssertEqual(b.insertionLocation, 1)
        b.redo()
        XCTAssertEqual(b.content, "\r\na")
        XCTAssertEqual(b.insertionLocation, 3)
    }

    func testSeededCharacterEdits() throws {
        let fragments = ["a", "👍🏽", "🇩", "🇪", "\r", "\n", "\u{301}", "👩‍💻", "\u{200D}"]
        for seed: UInt64 in [29, 20261229, 0xDEADBEEF] {
            var state = seed
            func pick(_ n: Int) -> Int {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Int(state >> 32) % n
            }
            var reference = String(repeating: "🇩🇪", count: 512)
            var b = SendableRopeBuffer(reference)
            for step in 0..<300 {
                let i = reference.index(reference.startIndex, offsetBy: pick(reference.count))
                b.insertionLocation = i.utf16Offset(in: reference)
                let value = fragments[pick(fragments.count)]
                if pick(2) == 0 {
                    reference.insert(contentsOf: value, at: i)
                    try b.replaceSelection(with: value)
                } else {
                    reference.remove(at: i)
                    try b.deleteForward()
                }
                let context = "seed \(seed) step \(step)"
                XCTAssertTrue(b.content.utf16.elementsEqual(reference.utf16), context)
                let caret = String.Index(utf16Offset: b.insertionLocation, in: reference)
                XCTAssertNotNil(String.Index(caret, within: reference), context)
            }
            while b.canUndo { b.undo() }
            XCTAssertEqual(b.content, String(repeating: "🇩🇪", count: 512))
        }
    }
}

extension CharacterEditingTests {
    func testChoosingCurrentSkinTonePreservesRedo() throws {
        var b = SendableRopeBuffer("👍🏽")
        try b.deleteForward()
        b.undo()
        try b.replaceCharacter(at: .start, with: "👍🏽")
        XCTAssertTrue(b.canRedo)
        XCTAssertEqual(b.insertionLocation, 4)
    }
}

extension CharacterEditingTests {
    func testEveryCodeUnitAgainstWholeString() throws {
        for text in ["ab\r\ncd👍🏽e\u{301}👨‍👩‍👧‍👦ab", "a\u{600}a\u{301}bc\n🇦🇧🇨a\r\nb",
                     "ab" + String(repeating: "🇩🇪", count: 300) + "ab",
                     "ab" + String(repeating: "\u{301}", count: 1100) + "xy"] {
            let buffer = MutableStringBuffer(text)
            let rope = RopeBuffer(text)
            var start = 0
            for character in text {
                let expected = NSRange(location: start, length: character.utf16.count)
                for i in start..<expected.endLocation {
                    XCTAssertEqual(try buffer.characterRange(at: .utf16(i)), expected)
                    XCTAssertEqual(try rope.characterRange(at: .utf16(i)), expected)
                }
                start = expected.endLocation
            }
        }
    }
}

extension CharacterEditingTests {
    func testTypedOffsetFromSelectionAndSource() throws {
        let source = "👍🏽e\u{301}🇩🇪"
        let accent = source.index(after: source.startIndex)
        let slice = source[accent...]
        XCTAssertEqual(UTF16Offset(accent, in: source), .utf16(4))
        XCTAssertEqual(UTF16Offset(accent, in: slice), .start)
        XCTAssertEqual(UTF16Offset(slice.endIndex, in: slice), .utf16(6))

        let buffer = RopeBuffer(source)
        let range = try XCTUnwrap(buffer.characterRange(at: .init(accent, in: source)))
        XCTAssertEqual(range, NSRange(location: 4, length: 2))
        try buffer.replaceCharacter(at: range.utf16Start, with: "x")
        XCTAssertEqual(buffer.content, "👍🏽x🇩🇪")
        XCTAssertThrowsError(try buffer.replaceCharacter(at: .utf16(2), with: "y"))
        XCTAssertThrowsError(try buffer.characterRange(at: NSRange(location: NSNotFound, length: 0).utf16Start))
        XCTAssertEqual(buffer.content, "👍🏽x🇩🇪")
    }

    func testOffsetsForGeneratedStringAndSubstringIndices() throws {
        let fragments = ["a", "é", "e\u{301}", "👍🏽", "🇩", "🇪", "\r", "\n", "\u{301}", "👩‍💻", "\u{200D}", "漢", "𝄞"]
        func check<S: StringProtocol>(_ source: S, _ context: String) throws {
            let editor = RopeBuffer(String(source))
            var offset = 0
            for index in source.utf16.indices {
                XCTAssertEqual(UTF16Offset(index, in: source), .utf16(offset), context)
                offset += 1
            }
            XCTAssertEqual(UTF16Offset(source.endIndex, in: source), .utf16(offset), context)
            offset = 0
            for index in source.unicodeScalars.indices {
                XCTAssertEqual(UTF16Offset(index, in: source), .utf16(offset), context)
                offset += source.unicodeScalars[index].utf16.count
            }
            offset = 0
            for index in source.indices {
                let expected = NSRange(location: offset, length: source[index].utf16.count)
                XCTAssertEqual(try editor.characterRange(at: .init(index, in: source)), expected, context)
                offset += expected.length
            }
            XCTAssertNil(try editor.characterRange(at: .init(source.endIndex, in: source)), context)
        }
        for seed: UInt64 in [29, 20261229, 0xDEADBEEF] {
            var state = seed
            func pick(_ n: Int) -> Int {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Int(state >> 32) % n
            }
            for step in 0..<100 {
                let source = (0..<pick(40)).map { _ in fragments[pick(fragments.count)] }.joined()
                let boundaries = Array(source.unicodeScalars.indices) + [source.endIndex]
                let first = pick(boundaries.count)
                let last = first + pick(boundaries.count - first)
                let context = "seed \(seed) step \(step) scalars \(first)..<\(last)"
                try check(source, context)
                try check(source[boundaries[first]..<boundaries[last]], context)
            }
        }
    }

    @MainActor
    func testGenericMutationAndWrapperDispatch() throws {
        func replace<B: CharacterEditing>(_ b: inout B, at offset: UTF16Offset) throws {
            try b.replaceCharacter(at: offset, with: "👍🏻")
        }
        var editor = SendableRopeBuffer("a👍🏽")
        try replace(&editor, at: .utf16(1))
        XCTAssertEqual(editor.content, "a👍🏻")
        editor.undo()
        XCTAssertEqual(editor.content, "a👍🏽")

        let wrapper = Undoable(MutableStringBuffer("a👍🏽"))
        try wrapper.perform(.replaceCharacter(at: .utf16(1), with: "👍🏻"))
        XCTAssertEqual(wrapper.content, "a👍🏻")
        wrapper.undo()
        XCTAssertEqual(wrapper.content, "a👍🏽")
    }

    /// Foundation composes the joiner with the letter after it, so public reads return both.
    @MainActor
    func testIdenticalReplacementBesideJoinerPreservesRedo() throws {
        let text = "e\u{301}\u{200D}é"
        func check(_ editor: some CharacterEditing, _ canRedo: (any CharacterEditing) -> Bool, _ undo: (inout any CharacterEditing) -> Void) throws {
            var editor: any CharacterEditing = editor
            try editor.replaceSelection(with: "!")
            undo(&editor)
            XCTAssertTrue(canRedo(editor))
            try editor.replaceCharacter(at: .start, with: "e\u{301}\u{200D}")
            XCTAssertTrue(canRedo(editor), "\(type(of: editor))")
            XCTAssertEqual(editor.selectedRange, NSRange(location: 3, length: 0))
            try editor.replaceCharacter(at: .start, with: "x")
            XCTAssertFalse(canRedo(editor))
        }
        try check(SendableRopeBuffer(text), { ($0 as! SendableRopeBuffer).canRedo }) {
            var buffer = $0 as! SendableRopeBuffer
            buffer.undo()
            $0 = buffer
        }
        let rope = TransferableUndoable(RopeBuffer(text))
        try check(rope, { _ in rope.canRedo }) { _ in rope.undo() }
        let mutable = TransferableUndoable(MutableStringBuffer(text))
        try check(mutable, { _ in mutable.canRedo }) { _ in mutable.undo() }
        let foundation = Undoable(RopeBuffer(text))
        try check(foundation, { _ in foundation.undoManager!.canRedo }) { _ in foundation.undo() }
    }
}
