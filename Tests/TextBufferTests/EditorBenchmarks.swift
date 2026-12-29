#if os(macOS)
import AppKit
import XCTest
import TextBuffer

final class EditorBenchmarks: XCTestCase {
    @MainActor
    func testEditor() throws {
        guard let mode = ProcessInfo.processInfo.environment["EDITOR_BENCH"] else { return }
        let sizes = mode == "smoke" ? [10_000] : [10_000, 1_000_000, 50_000_000]
        for round in 1...(mode == "smoke" ? 1 : 5) {
            for size in sizes {
                // Even number of identical lines. Midpoint is a line start.
                let line = "alpha beta 👋 e\u{301} gamma\r\n"
                let text = String(repeating: line, count: size / (2 * line.utf8.count) * 2)
                try autoreleasepool { try run(MutableStringBuffer(text), size, round) }
                try autoreleasepool { try run(RopeBuffer(text), size, round) }
                try autoreleasepool {
                    let view = NSTextView(frame: .zero)
                    view.string = text
                    try run(NSTextViewBuffer(textView: view), size, round)
                }
            }
        }
    }

    @MainActor
    private func run<B: Buffer & TextAnalysisCapable>(_ buffer: B, _ bytes: Int, _ round: Int) throws
    where B.Range == NSRange, B.Content == String {
        let n = buffer.range.length
        let mid = n / 2
        let point = NSRange(location: mid + 2, length: 0)
        func time(_ name: String, _ count: Int, _ action: () throws -> Int) rethrows {
            let start = DispatchTime.now().uptimeNanoseconds
            let check = try action()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            let row = "BENCH,\(round),\(B.self),\(bytes),\(name),\(count),\(elapsed),\(check)\n"
            FileHandle.standardOutput.write(Data(row.utf8))
        }
        time("control", 1) { 0 }
        for (name, at) in [("start", 0), ("middle", mid), ("end", n)] {
            buffer.selectedRange = NSRange(location: at, length: 0)
            try time(name, 16) {
                for i in 0..<16 { try buffer.insert("x", at: at + i) }
                return buffer.range.length
            }
            XCTAssertEqual(buffer.range.length, n + 16)
            try buffer.delete(in: NSRange(location: at, length: 16))
        }
        let pasted = String(repeating: "abc👋e\u{301}\r\n", count: 100_000)
        try time("paste", 1) {
            try buffer.insert(pasted, at: mid)
            return buffer.range.length
        }
        let span = NSRange(location: mid, length: pasted.utf16.count)
        XCTAssertEqual(buffer.range.length, n + span.length)
        try time("delete", 1) {
            try buffer.delete(in: span)
            return buffer.range.length
        }
        let reads = bytes > 1_000_000 ? 8 : 128
        for name in ["line", "word"] {
            try time(name, reads) {
                var total = 0
                for _ in 0..<reads { total += try (name == "line" ? buffer.lineRange(for: point) : buffer.wordRange(for: point)).length }
                return total
            }
        }
        let slice = NSRange(location: mid, length: 23)
        try time("substring", 128) {
            var total = 0
            for _ in 0..<128 { total += try buffer.content(in: slice).utf8.count }
            return total
        }
        XCTAssertEqual(buffer.range.length, n)
        guard bytes == 10_000 else { return }
        let editor = TransferableUndoable(buffer)
        try time("group", 512) {
            try editor.undoGrouping {
                for i in 0..<512 { try editor.insert("x", at: mid + i) }
            }
            return editor.log.cursor
        }
        editor.undo()
        XCTAssertEqual(editor.range.length, n)
        for i in 0..<2000 { try editor.insert("x", at: mid + i) }
        time("undo", 2000) {
            for _ in 0..<2000 { editor.undo() }
            return editor.range.length
        }
        XCTAssertEqual(editor.range.length, n)
        time("redo", 2000) {
            for _ in 0..<2000 { editor.redo() }
            return editor.range.length
        }
        XCTAssertEqual(editor.range.length, n + 2000)
    }
}
#endif

#if os(macOS)
extension EditorBenchmarks {
    @MainActor
    func testCharacterEditing() throws {
        guard ProcessInfo.processInfo.environment["EDITOR_BENCH"] != nil else { return }
        for size in [10_000, 1_000_000, 50_000_000] {
            let text = String(repeating: "abc👍🏽e\u{301}\r\n", count: size / 32 * 2)
            let middle = text.utf16.count / 2
            let rope = RopeBuffer(text)
            let mutable = MutableStringBuffer(text)
            for round in 1...5 {
                for buffer in [rope as any CharacterEditing, mutable as any CharacterEditing] {
                    var editor = buffer
                    let count = size == 50_000_000 && buffer is MutableStringBuffer ? 2 : 32
                    for action in ["query", "move", "edit"] {
                        editor.insertionLocation = middle + 3
                        var check = 0
                        let start = DispatchTime.now().uptimeNanoseconds
                        for _ in 0..<count {
                            switch action {
                            case "query":
                                check += try editor.characterRange(at: .utf16(middle + 4))?.length ?? 0
                            case "move":
                                try editor.moveForward()
                                try editor.moveBackward()
                                check += editor.insertionLocation - middle
                            default:
                                try editor.replaceSelection(with: "x")
                                try editor.deleteBackward()
                                check += editor.insertionLocation - middle
                            }
                        }
                        let ns = DispatchTime.now().uptimeNanoseconds - start
                        XCTAssertEqual(check, count * (action == "query" ? 4 : 3))
                        let row = "CHAR,\(round),\(type(of: buffer)),\(size),\(action),\(Double(ns) / Double(count))\n"
                        FileHandle.standardOutput.write(Data(row.utf8))
                    }
                }
            }
        }
    }
}
#endif
