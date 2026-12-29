import XCTest
import TextBuffer

final class CharacterEditingTests: XCTestCase {
    func testLogicalCommands() throws {
        let sample = "👍🏽e\u{301}\r\n👨‍👩‍👧‍👦"
        func check<B: CharacterEditing>(_ original: B) throws {
            var b = original
            XCTAssertNil(try b.characterRange(before: 0))
            XCTAssertNil(try b.characterRange(after: 19))
            XCTAssertThrowsError(try b.characterRange(before: Int.min))
            XCTAssertThrowsError(try b.characterRange(after: Int.max))
            XCTAssertEqual(try b.characterRange(at: 1), NSRange(location: 0, length: 4))
            XCTAssertEqual(try b.characterRange(before: 8), NSRange(location: 6, length: 2))
            XCTAssertEqual(try b.characterRange(after: 4), NSRange(location: 4, length: 2))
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
        try editor.replaceCharacter(at: 0, with: "👍🏻")
        try editor.moveBackward()
        editor.undo()
        XCTAssertEqual(editor.content, "👍🏽")
        try editor.deleteBackward()
        try editor.moveForward()
        XCTAssertThrowsError(try editor.replaceCharacter(at: 2, with: "x"))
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
        try b.replaceCharacter(at: 0, with: "👍🏽")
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
                    XCTAssertEqual(try buffer.characterRange(at: i), expected)
                    XCTAssertEqual(try rope.characterRange(at: i), expected)
                }
                start = expected.endLocation
            }
        }
    }
}
