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

    @Test func `undo inside a shouldChange callback discards the overtaken history`() {
        let host = Host("a")
        host.insert("x", at: 0, replacing: 1)
        host.duringNextEdit { host.bridge.undo(); return true }
        host.insert("z", at: 0, replacing: 1)
        #expect(host.view.string == "z")
        #expect(host.bridge.log.history.isEmpty)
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

    @Test func `an edit elsewhere during a composition discards the history`() {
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
        #expect(!host.bridge.log.canUndo)
    }

    @Test func `a composition begun inside another edit discards the history`() {
        let host = Host("a")
        host.duringNextEdit { host.compose("n", at: 1); return true }
        let start = NSRange(location: 0, length: 0)
        #expect(host.view.shouldChangeText(in: start, replacementString: "b"))
        host.view.textStorage!.replaceCharacters(in: start, with: "b")
        host.view.didChangeText()
        host.insert("X", at: 3)
        #expect(host.view.string == "banX")
        #expect(host.undone() == "ban")
        #expect(!host.bridge.log.canUndo)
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
}
#endif
