import XCTest
import TextBuffer
#if os(macOS)
import AppKit
#endif

final class EditorResilienceTests: XCTestCase {
    @MainActor
    func testRandomEdits_RestoreEveryState() throws {
        for seed: UInt64 in [28, 20261228, 0xDEADBEEF] {
            try exercise(MutableStringBuffer(""), seed: seed)
            try exercise(RopeBuffer(), seed: seed)
            #if os(macOS)
            try exercise(NSTextViewBuffer(textView: NSTextView(frame: .zero)), seed: seed)
            #endif
        }
    }

    @MainActor
    private func exercise<B: Buffer>(_ base: B, seed: UInt64) throws
    where B.Content == String, B.Range == NSRange {
        let editor = TransferableUndoable(base)
        var state = seed
        func pick(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state >> 32) % bound
        }
        let alphabet = ["a", "🎉", "e\u{301}", "\r\n", "🇩🇪", "漢", "👩‍💻"]
        var tokens = [String]()
        var history = [""]
        func check(_ step: Int) {
            let context = "\(B.self) seed \(seed) step \(step)"
            XCTAssertTrue(editor.content.utf16.elementsEqual(history[step].utf16), context)
            XCTAssertEqual(editor.range.length, history[step].utf16.count, context)
            XCTAssertEqual(editor.log.cursor, step, context)
            XCTAssertTrue(editor.range.contains(editor.selectedRange), context)
        }
        for step in 1...512 {
            let index = pick(tokens.count + 1)
            let at = tokens.prefix(index).reduce(0) { $0 + $1.utf16.count }
            let token = alphabet[pick(alphabet.count)]
            switch index == tokens.count ? 0 : pick(4) {
            case 0, 1:
                try editor.insert(token, at: at)
                tokens.insert(token, at: index)
            case 2:
                try editor.delete(in: NSRange(location: at, length: tokens[index].utf16.count))
                tokens.remove(at: index)
            default:
                try editor.replace(range: NSRange(location: at, length: tokens[index].utf16.count), with: token)
                tokens[index] = token
            }
            history.append(tokens.joined())
            check(step)
        }
        for step in (0..<512).reversed() {
            editor.undo()
            check(step)
        }
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: 0))
        for step in 1...512 {
            editor.redo()
            check(step)
        }
        XCTAssertFalse(editor.canRedo)
    }
}

#if os(macOS)
@MainActor
private final class EditingDelegate: NSObject, NSTextViewDelegate {
    var editor: TransferableUndoable<NSTextViewBuffer>?
    func textDidChange(_ notification: Notification) {
        guard let editor else { return }
        self.editor = nil
        XCTAssertNoThrow(try editor.insert("!", at: 1))
    }
}

extension EditorResilienceTests {
    @MainActor
    func testDelegate_EditingDuringNotification_RecordsOnce() throws {
        let view = NSTextView(frame: .zero)
        let editor = TransferableUndoable(NSTextViewBuffer(textView: view))
        let delegate = EditingDelegate()
        delegate.editor = editor
        view.delegate = delegate
        try editor.insert("a", at: 0)
        view.didChangeText()
        XCTAssertEqual(editor.content, "a!")
        editor.undo()
        XCTAssertEqual(editor.content, "a")
        editor.undo()
        XCTAssertEqual(editor.content, "")
    }

    @MainActor
    func testHistoryMemory() throws {
        guard ProcessInfo.processInfo.environment["EDITOR_MEMORY"] != nil else { return }
        for cycle in 0...5 {
            try autoreleasepool {
                let editor = TransferableUndoable(RopeBuffer())
                for i in 0..<10000 { try editor.insert("x", at: i) }
                for _ in 0..<10000 { editor.undo() }
                XCTAssertEqual(editor.content, "")
                XCTAssertEqual(editor.log.history.count, 10000)
            }
            var info = mach_task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
                }
            }
            XCTAssertEqual(status, KERN_SUCCESS)
            print("RSS cycle \(cycle) bytes \(info.resident_size)")
        }
    }
}
#endif

extension EditorResilienceTests {
    @MainActor
    func testRejectedEdit_PreservesRedoAndNextGroup() throws {
        for kind in 0..<4 {
            let editor = TransferableUndoable(RopeBuffer("ok"))
            try editor.insert("!", at: 2)
            editor.undo()
            let bad = NSRange(location: 3, length: 1)
            do {
                switch kind {
                case 0: try editor.insert("x", at: -1)
                case 1: try editor.delete(in: bad)
                case 2: try editor.replace(range: bad, with: "")
                default: try editor.modifying(affectedRange: bad) { XCTFail() }
                }
                XCTFail("accepted invalid range")
            } catch {
                XCTAssertEqual(error.label, "out of range")
            }
            XCTAssertFalse(editor.log.isGrouping)
            XCTAssertTrue(editor.canRedo)
            try editor.insert("?", at: 2)
            XCTAssertFalse(editor.canRedo)
            editor.undo()
            XCTAssertEqual(editor.content, "ok")
        }
    }

    @MainActor
    func testThrowingGroup_KeepsCompletedEditsUndoable() throws {
        enum Stop: Error { case now }
        let editor = TransferableUndoable(MutableStringBuffer(""))
        XCTAssertThrowsError(try editor.undoGrouping {
            try editor.insert("a", at: 0)
            throw Stop.now
        })
        editor.undo()
        XCTAssertEqual(editor.content, "")
        var value = SendableRopeBuffer()
        XCTAssertThrowsError(try value.undoGrouping {
            try $0.insert("a", at: 0)
            throw Stop.now
        })
        value.undo()
        XCTAssertEqual(value.content, "")
    }
}

extension EditorResilienceTests {
    @MainActor
    func testRange_HalfSurrogateReadsAndInvalidBounds() throws {
        try check(MutableStringBuffer("a🎉b"))
        try check(RopeBuffer("a🎉b"))
        #if os(macOS)
        let view = NSTextView(frame: .zero)
        view.string = "a🎉b"
        try check(NSTextViewBuffer(textView: view))
        #endif
        func check<B: Buffer>(_ base: B) throws where B.Range == NSRange, B.Content == String {
            for at in [1, 2] {
                XCTAssertEqual(try base.content(in: NSRange(location: at, length: 1)), "🎉")
            }
            for bad in [NSRange(location: 1, length: -1), NSRange(location: -1, length: 0),
                        NSRange(location: 5, length: 0), NSRange(location: NSNotFound, length: 1),
                        NSRange(location: 1, length: Int.max)] {
                XCTAssertThrowsError(try base.content(in: bad))
                XCTAssertThrowsError(try base.delete(in: bad))
                XCTAssertEqual(base.content, "a🎉b")
            }
        }
    }
}

extension EditorResilienceTests {
    @MainActor
    func testInverse_PartialCluster_RestoresOnlyRemovedUnits() throws {
        let accent = NSRange(location: 1, length: 1)
        let editor = TransferableUndoable(RopeBuffer("e\u{301}\r\n"))
        try editor.delete(in: accent)
        XCTAssertEqual(editor.content, "e\r\n")
        editor.undo()
        XCTAssertEqual(Array(editor.content.utf16), [101, 769, 13, 10])

        let cr = NSRange(location: 0, length: 1)
        let string = TransferableUndoable(MutableStringBuffer("\r\n"))
        try string.replace(range: cr, with: "x")
        XCTAssertEqual(string.content, "x\n")
        string.undo()
        XCTAssertEqual(string.content, "\r\n")
        string.redo()
        XCTAssertEqual(string.content, "x\n")

        let foundation = Undoable(MutableStringBuffer("e\u{301}"))
        try foundation.delete(in: accent)
        foundation.undo()
        XCTAssertEqual(Array(foundation.content.utf16), [101, 769])
    }
}

#if os(macOS)
extension EditorResilienceTests {
    @MainActor
    func testWordRange_ViewAndCustomContent() throws {
        final class Projected: NSTextViewBuffer {
            override var content: String { "a bcd" + String(repeating: " ", count: 70_000) }
        }
        func generic<B: TextAnalysisCapable>(_ buffer: B, _ range: NSRange) throws -> NSRange where B.Range == NSRange {
            try buffer.wordRange(for: range)
        }
        let view = NSTextView(frame: .zero)
        view.string = "abc d" + String(repeating: " ", count: 70_000)
        let point = NSRange(location: 0, length: 0)
        XCTAssertEqual(try NSTextViewBuffer(textView: view).wordRange(for: point), NSRange(location: 0, length: 3))
        XCTAssertEqual(try Projected(textView: view).wordRange(for: point), NSRange(location: 0, length: 1))
        XCTAssertEqual(try generic(NSTextViewBuffer(textView: view), point), NSRange(location: 0, length: 3))
        XCTAssertEqual(try generic(Projected(textView: view), point), NSRange(location: 0, length: 1))
    }

    @MainActor
    func testWordRange_SubclassDeclaresItsOwn() throws {
        final class Client: NSTextViewBuffer {
            func wordRange(for r: NSRange) throws(BufferAccessFailure) -> NSRange { r }
            func inheritedWordRange(for r: NSRange) throws(BufferAccessFailure) -> NSRange {
                try super.wordRange(for: r)
            }
        }
        let view = NSTextView(frame: .zero)
        view.string = "abc d"
        let point = NSRange(location: 0, length: 0)
        let client = Client(textView: view)
        XCTAssertEqual(try client.wordRange(for: point), point)
        XCTAssertEqual(try client.inheritedWordRange(for: point), NSRange(location: 0, length: 3))
    }
}
#endif

extension EditorResilienceTests {
    @MainActor
    func testSplitSurrogatesFailBeforeMutation() throws {
        func check<B: Buffer>(_ buffer: B) throws where B.Range == NSRange, B.Content == String {
            buffer.selectedRange = NSRange(location: 3, length: 0)
            XCTAssertThrowsError(try buffer.insert("x", at: 2))
            XCTAssertThrowsError(try buffer.delete(in: NSRange(location: 2, length: 1)))
            XCTAssertThrowsError(try buffer.replace(range: NSRange(location: 1, length: 1), with: "x"))
            XCTAssertThrowsError(try buffer.modifying(affectedRange: NSRange(location: 2, length: 0)) { XCTFail() })
            XCTAssertEqual(buffer.content, "a🎉")
            XCTAssertEqual(buffer.selectedRange, NSRange(location: 3, length: 0))
        }
        try check(MutableStringBuffer("a🎉"))
        try check(RopeBuffer("a🎉"))
        try check(Undoable(RopeBuffer("a🎉")))
        let editor = TransferableUndoable(RopeBuffer("a🎉"))
        try editor.insert("!", at: 3)
        editor.undo()
        try check(editor)
        XCTAssertTrue(editor.canRedo)
        var value = SendableRopeBuffer("a🎉")
        XCTAssertThrowsError(try value.insert("x", at: 2))
        XCTAssertFalse(value.canUndo)
        #if os(macOS)
        let view = NSTextView(frame: .zero)
        view.string = "a🎉"
        try check(NSTextViewBuffer(textView: view))
        #endif
    }

    func testTrailingSurrogateAtEnd_ReplacementCanComplete() {
        var rope = TextRope("a🎉")
        rope.replace(range: 2..<3, with: "x")
        XCTAssertEqual(rope.content, "ax")
    }
}

extension EditorResilienceTests {
    @MainActor
    func testEveryUTF16Span_ReplacementRoundTrips() throws {
        let original = "a🎉b🎉🎉e\u{301}\r\n🎉"
        for start in 0...original.utf16.count {
            for end in start...original.utf16.count {
                let span = NSRange(location: start, length: end - start)
                let editor = TransferableUndoable(RopeBuffer(original))
                if [2, 5, 7, 13].contains(start) || [2, 5, 7, 13].contains(end) {
                    XCTAssertThrowsError(try editor.replace(range: span, with: "X"))
                    XCTAssertFalse(editor.canUndo)
                    continue
                }
                try editor.replace(range: span, with: "X")
                let edited = editor.content
                editor.undo()
                XCTAssertTrue(editor.content.utf16.elementsEqual(original.utf16), "undo \(span)")
                editor.redo()
                XCTAssertTrue(editor.content.utf16.elementsEqual(edited.utf16), "redo \(span)")
            }
        }
    }
}
