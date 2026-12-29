#if os(macOS)
import AppKit
import Testing
import TextBuffer

/// Forwards every callback once. `during` runs once, inside the next `shouldChange` callback,
/// and decides whether that edit is accepted.
@MainActor
private final class Host: NSObject, NSTextViewDelegate {
    let view = NSTextView(usingTextLayoutManager: false)
    let bridge: NSTextViewOperationLogBridge
    private var during: (() -> Bool)?

    init(_ text: String) {
        view.string = text
        bridge = NSTextViewOperationLogBridge(textView: view)
        super.init()
        view.delegate = self
    }

    func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        bridge.shouldChangeText(in: range, replacementString: replacementString)
        guard let during else { return true }
        self.during = nil
        return during()
    }

    func textDidChange(_ notification: Notification) { bridge.textDidChange() }

    func duringNextEdit(_ body: @escaping () -> Bool) { during = body }
    func refuseNextEdit() { during = { false } }

    func insert(_ text: String, at location: Int, replacing length: Int = 0) {
        view.insertText(text, replacementRange: NSRange(location: location, length: length))
    }

    func colorFirstCharacter() {
        let range = NSRange(location: 0, length: 1)
        guard view.shouldChangeText(in: range, replacementString: nil) else { return }
        view.textStorage!.addAttribute(.foregroundColor, value: NSColor.red, range: range)
        view.didChangeText()
    }

    func compose(_ text: String, at location: Int, replacing length: Int = 0) {
        view.setSelectedRange(NSRange(location: location, length: length))
        view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: .notFound)
    }

    func undone() -> String {
        bridge.undo()
        return view.string
    }
}

@MainActor @Suite struct BridgeCallbackOrderTests {
    @Test func `an attribute change refused inside an edit keeps that edit recorded`() {
        let host = Host("")
        host.insert("a", at: 0)
        host.duringNextEdit { host.refuseNextEdit(); host.colorFirstCharacter(); return true }
        host.insert("bb", at: 0)
        #expect(host.view.string == "bba")
        #expect(host.undone() == "a")
    }

    @Test func `an edit refused inside another is not recorded in its place`() {
        let host = Host("ab")
        host.duringNextEdit { host.refuseNextEdit(); host.insert("z", at: 0, replacing: 1); return true }
        host.insert("zc", at: 0, replacing: 2)
        #expect(host.view.string == "zc")
        #expect(host.undone() == "ab")
    }

    @Test func `an edit refused inside another keeps earlier history`() {
        let host = Host("")
        host.insert("a", at: 0)
        host.bridge.breakUndoCoalescing()
        host.duringNextEdit { host.refuseNextEdit(); host.insert("q", at: 0); return true }
        host.insert("b", at: 1)
        #expect(host.undone() == "a")
        #expect(host.undone() == "")
    }

    @Test func `undo inside a shouldChange callback precedes the edit`() {
        let host = Host("a")
        host.insert("x", at: 0, replacing: 1)
        host.duringNextEdit { host.bridge.undo(); return true }
        host.insert("z", at: 0, replacing: 1)
        #expect(host.view.string == "z")
        #expect(host.undone() == "a")
        #expect(!host.bridge.log.canUndo)
    }

    @Test func `undo waits for a composition to end`() {
        let host = Host("a")
        host.insert("b", at: 1)
        host.compose("n", at: 0)
        #expect(host.undone() == "nab")
        #expect(!host.bridge.enableSystemUndoIntegration().canUndo)
        host.view.insertText("", replacementRange: .notFound)
        #expect(host.bridge.enableSystemUndoIntegration().canUndo)
        #expect(host.undone() == "a")
    }

    @Test func `an edit elsewhere during a composition is undone with it`() {
        let host = Host("helloworld")
        host.insert("!", at: 10)
        host.compose("n", at: 5)
        let start = NSRange(location: 0, length: 0)
        #expect(host.view.shouldChangeText(in: start, replacementString: "zz"))
        host.view.textStorage!.replaceCharacters(in: start, with: "zz")
        host.view.didChangeText()
        host.insert("X", at: 8)
        #expect(host.view.string == "zzhellonXworld!")
        #expect(host.undone() == "zzhellonworld!")
        #expect(host.undone() == "helloworld!")
        #expect(host.undone() == "helloworld")
    }

    @Test func `a composition begun inside another edit is undone with it`() {
        let host = Host("a")
        host.duringNextEdit { host.compose("n", at: 1); return true }
        let start = NSRange(location: 0, length: 0)
        #expect(host.view.shouldChangeText(in: start, replacementString: "b"))
        host.view.textStorage!.replaceCharacters(in: start, with: "b")
        host.view.didChangeText()
        host.insert("X", at: 3)
        #expect(host.view.string == "banX")
        #expect(host.undone() == "ban")
        #expect(host.undone() == "a")
    }

    @Test(arguments: [false, true])
    func `an earlier refusal does not cost history`(refused: Bool) {
        let host = Host("")
        host.insert("a", at: 0)
        host.bridge.breakUndoCoalescing()
        if refused { host.refuseNextEdit(); host.insert("v", at: 0) }
        host.duringNextEdit { host.insert("b", at: 1); return true }
        host.colorFirstCharacter()
        host.view.didChangeText()
        #expect(host.view.string == "ab")
        #expect(host.undone() == "a")
        #expect(host.undone() == "")
    }

    @Test func `a composition over a selection is one undo step after unmarking`() {
        let host = Host("abcd")
        host.compose("n", at: 3, replacing: 1)
        host.view.unmarkText()
        #expect(host.view.string == "abcn")
        #expect(host.bridge.log.history.count == 1)
        #expect(host.undone() == "abcd")
    }

    @Test func `characters changed without a forward discard the history`() {
        let host = Host("")
        host.insert("a", at: 0)
        host.view.string = "b"
        #expect(!host.bridge.log.canUndo)
    }

    @Test func `attributes changed in the same group do not hide the edit`() {
        let host = Host("abc")
        let range = NSRange(location: 1, length: 1)
        #expect(host.view.shouldChangeText(in: range, replacementString: "xy"))
        let storage = host.view.textStorage!
        storage.beginEditing()
        storage.replaceCharacters(in: range, with: "xy")
        storage.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 4))
        storage.endEditing()
        host.view.didChangeText()
        #expect(host.undone() == "abc")
    }

    @Test func `a read-only view refuses undo and keeps the history`() {
        let host = Host("")
        host.insert("a", at: 0)
        host.view.isEditable = false
        #expect(!host.bridge.enableSystemUndoIntegration().canUndo)
        #expect(host.undone() == "a")
        host.view.isEditable = true
        #expect(host.undone() == "")
    }

    @Test func `a refused replay changes nothing and can be repeated`() {
        let host = Host("")
        host.insert("a", at: 0)
        host.refuseNextEdit()
        #expect(host.undone() == "a")
        #expect(host.undone() == "")
        host.refuseNextEdit()
        host.bridge.redo()
        #expect(host.view.string == "")
        host.bridge.redo()
        #expect(host.view.string == "a")
    }

    @Test func `a replay refused halfway discards the history`() {
        let host = Host("")
        host.insert("a", at: 0)
        host.insert("b", at: 1)
        #expect(host.bridge.log.history.count == 1)
        host.duringNextEdit { host.refuseNextEdit(); return true }
        #expect(host.undone() == "a")
        #expect(!host.bridge.log.canUndo)
        #expect(!host.bridge.log.canRedo)
    }

    @Test func `an edit made by a callback during replay discards the history`() {
        let host = Host("")
        host.insert("a", at: 0)
        host.insert("b", at: 1)
        host.duringNextEdit { host.view.textStorage!.replaceCharacters(in: NSRange(location: 0, length: 0), with: "z"); return true }
        #expect(host.undone() == "zab")
        #expect(!host.bridge.log.canUndo)
    }

    @Test(arguments: [
        ("hello brave world", 0, 11, [(6, 0, "brave ")]),
        ("bye world", 0, 5, [(0, 5, ""), (0, 0, "bye")]),
        ("  hello  world", 0, 11, [(6, 0, " "), (0, 0, "  ")]),
    ] as [(String, Int, Int, [(Int, Int, String)])])
    func `a forwarded edit applied in smaller steps is one undo step`(
        result: String, location: Int, length: Int, steps: [(Int, Int, String)]
    ) {
        for grouped in [false, true] {
            let host = Host("hello world")
            host.insert("!", at: 11)
            let storage = host.view.textStorage!
            let replacement = String(result.dropLast(11 - length))
            #expect(host.view.shouldChangeText(in: NSRange(location: location, length: length), replacementString: replacement))
            if grouped { storage.beginEditing() }
            for (location, length, text) in steps {
                storage.replaceCharacters(in: NSRange(location: location, length: length), with: text)
            }
            if grouped { storage.endEditing() }
            host.view.didChangeText()
            #expect(host.view.string == result + "!")
            #expect(host.undone() == "hello world!")
            #expect(host.undone() == "hello world")
        }
    }

    @Test func `forwarded edits and undo inside one editing group stay separate steps`() {
        let host = Host("say hello now")
        let storage = host.view.textStorage!
        storage.beginEditing()
        for (range, text) in [(NSRange(location: 4, length: 5), "HELLO"), (NSRange(location: 0, length: 9), "SAY HOWDY")] {
            #expect(host.view.shouldChangeText(in: range, replacementString: text))
            storage.replaceCharacters(in: range, with: text)
            host.view.didChangeText()
        }
        #expect(host.undone() == "say HELLO now")
        storage.endEditing()
        #expect(host.undone() == "say hello now")
        host.bridge.redo()
        host.bridge.redo()
        #expect(host.view.string == "SAY HOWDY now")
    }

    @Test func `a refusal beside highlighting costs no history`() {
        let host = Host("")
        host.view.layoutManager!.replaceTextStorage(HighlightingStorage())
        host.insert("> hello world", at: 0)
        host.refuseNextEdit()
        host.insert("", at: 1, replacing: 1)
        host.insert("", at: 8, replacing: 1)
        host.refuseNextEdit()
        host.insert("", at: 1, replacing: 1)
        host.compose("n", at: 7, replacing: 2)
        host.view.insertText("に", replacementRange: .notFound)
        #expect(host.view.string == "> helloにrld")
        #expect(host.undone() == "> hello orld")
        #expect(host.undone() == "> hello world")
        #expect(host.undone() == "")
    }

    @Test func `a refused edit does not explain an unforwarded one`() {
        let host = Host("> hello world")
        host.insert("!", at: 13)
        host.refuseNextEdit()
        host.insert("", at: 1, replacing: 1)
        host.view.textStorage!.deleteCharacters(in: NSRange(location: 8, length: 1))
        #expect(!host.bridge.log.canUndo)
    }

    @Test func `characters exchanged by a storage delegate discard the history`() {
        let host = Host("ab")
        host.insert("c", at: 2)
        let uppercase = Uppercase()
        host.view.textStorage!.delegate = uppercase
        host.insert("d", at: 1)
        #expect(host.view.string == "ADBC")
        #expect(!host.bridge.log.canUndo)
    }

    @Test func `an edit applied only in part discards the history`() {
        let host = Host("hello")
        host.insert("!", at: 5)
        #expect(host.view.shouldChangeText(in: NSRange(location: 0, length: 5), replacementString: "bye"))
        host.view.textStorage!.deleteCharacters(in: NSRange(location: 0, length: 5))
        host.view.didChangeText()
        #expect(!host.bridge.log.canUndo)
    }

    @Test func `a storage delegate that adds characters discards the history`() {
        let host = Host("ab")
        host.insert("c", at: 2)
        let spaces = TabsToSpaces()
        host.view.textStorage!.delegate = spaces
        host.insert("\t", at: 1)
        #expect(host.view.string == "a    bc")
        #expect(!host.bridge.log.canUndo)
    }

    @Test func `highlighting while the storage processes an edit keeps the history`() {
        let host = Host("")
        host.view.layoutManager!.replaceTextStorage(HighlightingStorage())
        host.insert("hello", at: 0)
        host.insert("a", at: 5)
        host.insert("b", at: 6)
        #expect(host.undone() == "hello")
        host.bridge.redo()
        #expect(host.view.string == "helloab")
        host.compose("n", at: 2, replacing: 1)
        host.compose("ni", at: 2)
        host.view.insertText("に", replacementRange: .notFound)
        #expect(host.view.string == "heにloab")
        #expect(host.undone() == "helloab")
        #expect(host.undone() == "hello")
        #expect(host.undone() == "")
    }

    @Test func `an edit inside the callback of an accepted edit keeps both`() {
        let host = Host("hello world")
        host.insert("!", at: 11)
        host.duringNextEdit { host.insert(")", at: 5); host.view.setSelectedRange(NSRange(location: 5, length: 0)); return true }
        host.insert("(", at: 5)
        #expect(host.view.string == "hello() world!")
        #expect(host.undone() == "hello) world!")
        #expect(host.undone() == "hello world!")
        #expect(host.undone() == "hello world")
    }

    @Test func `an edit made while AppKit unmarks text keeps the history`() {
        let host = Host("abcd")
        host.compose("x", at: 3, replacing: 1)
        host.duringNextEdit {
            host.duringNextEdit { host.insert("y", at: 3); return true }
            return true
        }
        host.view.unmarkText()
        #expect(host.view.string == "abcxy")
        while host.bridge.log.canUndo { host.bridge.undo() }
        #expect(host.view.string == "abcd")
    }

    @Test func `half a surrogate pair elsewhere costs no history`() {
        let host = Host(String(utf16CodeUnits: [0x61, 0x62, 0x20, 0xD83C, 0x20, 0x63], count: 6))
        host.view.layoutManager!.replaceTextStorage(HighlightingStorage())
        host.view.textStorage!.setAttributedString(
            NSAttributedString(string: String(utf16CodeUnits: [0x61, 0x62, 0x20, 0xD83C, 0x20, 0x63], count: 6)))
        host.insert("x", at: 0)
        host.bridge.breakUndoCoalescing()
        host.insert("yz", at: 7)
        #expect(host.bridge.log.history.count == 2)
        host.bridge.undo()
        host.bridge.undo()
        #expect(Array((host.view.string as NSString).substring(with: NSRange(location: 0, length: 3)).utf16) == [0x61, 0x62, 0x20])
        #expect((host.view.string as NSString).character(at: 3) == 0xD83C)
        #expect(host.view.string.utf16.count == 6)
    }

    @Test(arguments: ["😀😁 text", "one 😀😁 two", "🇩🇪🇫🇷", "😁😀😁😀"])
    func `a snapshot after unannounced edits shows the text of the view`(text: String) {
        let count = text.unicodeScalars.count
        for removed in 0..<count {
            let host = Host(text)
            let scalar = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: removed)
            let range = NSRange(scalar..<text.unicodeScalars.index(after: scalar), in: text)
            host.view.textStorage!.deleteCharacters(in: range)
            #expect(host.bridge.sendableSnapshot().content == host.view.string)
            host.insert("xy", at: host.view.string.utf16.count)
            #expect(host.bridge.sendableSnapshot().content == host.view.string)
        }
    }

    @Test func `a refused range that now splits an emoji explains nothing`() {
        let host = Host("abcd")
        host.insert("S", at: 4)
        host.duringNextEdit {
            host.refuseNextEdit()
            host.insert("", at: 1, replacing: 2)
            host.insert("😀😁", at: 0, replacing: 4)
            return true
        }
        host.insert("", at: 0, replacing: 2)
        #expect(host.view.string == "😁S")
        #expect(host.undone() == "😀😁S")
        #expect(host.undone() == "abcdS")
        #expect(host.undone() == "abcd")
    }

    @Test func `joining two halves of a surrogate pair discards the history`() {
        let units: [UInt16] = [0x61, 0xD83D, 0x78, 0xDE00, 0x62]
        let host = Host(String(utf16CodeUnits: units, count: units.count))
        host.insert("S", at: 5)
        host.insert("", at: 2, replacing: 1)
        #expect(host.view.string == "a😀bS")
        #expect(host.bridge.sendableSnapshot().content == "a😀bS")
        #expect(!host.bridge.log.canUndo)
        host.insert("T", at: 5)
        #expect(host.undone() == "a😀bS")
    }

    @Test func `a history that cannot be replayed does not block later edits`() {
        let host = Host("ab")
        host.insert("S", at: 2)
        host.insert(String(utf16CodeUnits: [0xDF89], count: 1), at: 1)
        host.bridge.undo()
        host.bridge.undo()
        #expect(!host.bridge.log.canUndo)
        host.insert("T", at: 0)
        #expect(host.bridge.log.canUndo)
    }

    @Test func `the log is empty as soon as it no longer fits the text`() {
        let host = Host("hello world")
        host.refuseNextEdit()
        host.insert("", at: 0, replacing: 11)
        host.insert("J", at: 0, replacing: 1)
        host.view.string = "bye"
        #expect(!host.bridge.log.canUndo)
        #expect(!host.bridge.enableSystemUndoIntegration().canUndo)
    }

    @Test func `a snapshot before the selection moved has a valid caret`() throws {
        let host = Host("abc😀😁")
        let autosave = Autosave(bridge: host.bridge)
        host.view.textStorage!.delegate = autosave
        host.view.setSelectedRange(NSRange(location: 3, length: 0))
        host.view.deleteBackward(nil)
        var snapshot = try #require(autosave.saved.first)
        #expect(snapshot.content == "ab😀😁")
        try snapshot.insert("x")
        #expect(snapshot.content == "abx😀😁")
    }

    @Test func `a snapshot between two steps leaves the edit whole`() {
        let host = Host("hello")
        host.insert("!", at: 5)
        #expect(host.view.shouldChangeText(in: NSRange(location: 0, length: 5), replacementString: "bye"))
        host.view.textStorage!.deleteCharacters(in: NSRange(location: 0, length: 5))
        #expect(host.bridge.sendableSnapshot().content == "!")
        host.view.textStorage!.insert(NSAttributedString(string: "bye"), at: 0)
        host.view.didChangeText()
        #expect(host.undone() == "hello!")
        #expect(host.undone() == "hello")
    }

    @Test func `snapshots while the storage processes an edit do not disturb it`() {
        let host = Host("hello")
        let autosave = Autosave(bridge: host.bridge)
        host.view.textStorage!.delegate = autosave
        host.insert("a", at: 5)
        host.insert("b", at: 6)
        host.view.setSelectedRange(NSRange(location: 7, length: 0))
        host.view.deleteToBeginningOfLine(nil)
        #expect(autosave.saved.map(\.content) == ["helloa", "helloab", ""])
        for snapshot in autosave.saved { #expect(snapshot.selectedRange.location <= snapshot.content.utf16.count) }
        host.view.textStorage!.delegate = nil
        #expect(host.undone() == "helloab")
        #expect(host.view.selectedRange == NSRange(location: 7, length: 0))
        #expect(host.undone() == "hello")
        host.bridge.redo()
        #expect(host.view.selectedRange == NSRange(location: 7, length: 0))
    }

    @Test func `exchanging the storage for one with equal text keeps the history`() {
        let host = Host("hello")
        host.insert("!", at: 5)
        host.view.layoutManager!.replaceTextStorage(NSTextStorage(string: "hello!"))
        #expect(host.undone() == "hello")
    }

    @Test func `a snapshot after exchanging the storage carries no foreign history`() {
        let host = Host("hello")
        host.insert("!", at: 5)
        host.view.layoutManager!.replaceTextStorage(NSTextStorage(string: "x"))
        #expect(!host.bridge.log.canUndo)
        #expect(!host.bridge.enableSystemUndoIntegration().canUndo)
        let snapshot = host.bridge.sendableSnapshot()
        #expect(snapshot.content == "x")
        #expect(!snapshot.canUndo)
    }
}

private final class TabsToSpaces: NSObject, NSTextStorageDelegate {
    func textStorage(
        _ storage: NSTextStorage, willProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength: Int
    ) {
        storage.mutableString.replaceOccurrences(of: "\t", with: "    ", range: range)
    }
}

private final class Uppercase: NSObject, NSTextStorageDelegate {
    func textStorage(
        _ storage: NSTextStorage, willProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength: Int
    ) {
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: storage.string.uppercased())
    }
}

@MainActor
private final class Autosave: NSObject, @MainActor NSTextStorageDelegate {
    let bridge: NSTextViewOperationLogBridge
    private(set) var saved: [SendableRopeBuffer] = []
    init(bridge: NSTextViewOperationLogBridge) { self.bridge = bridge }

    func textStorage(
        _ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength: Int
    ) {
        if mask.contains(.editedCharacters) { saved.append(bridge.sendableSnapshot()) }
    }
}

private final class HighlightingStorage: NSTextStorage {
    private let text = NSMutableAttributedString()
    override var string: String { text.string }

    override func attributes(at location: Int, effectiveRange: NSRangePointer?) -> [NSAttributedString.Key: Any] {
        text.attributes(at: location, effectiveRange: effectiveRange)
    }

    override func replaceCharacters(in range: NSRange, with string: String) {
        text.replaceCharacters(in: range, with: string)
        edited(.editedCharacters, range: range, changeInLength: string.utf16.count - range.length)
    }

    override func setAttributes(_ attributes: [NSAttributedString.Key: Any]?, range: NSRange) {
        text.setAttributes(attributes, range: range)
        edited(.editedAttributes, range: range, changeInLength: 0)
    }

    override func processEditing() {
        if editedMask.contains(.editedCharacters) {
            addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: length))
        }
        super.processEditing()
    }
}
#endif
