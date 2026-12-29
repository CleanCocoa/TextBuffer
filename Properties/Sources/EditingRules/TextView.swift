#if os(macOS)
import AppKit
import TextBuffer

/// Drive a text view whose delegate refuses edits, starts others inside its callbacks, composes
/// marked text, and undoes at any moment. The recorded history must always fit the text and lead
/// only to texts the view has shown. It may be discarded only when characters changed
/// unannounced, in several ranges or while text was marked, or when a callback replayed or
/// interfered with a replay. Until then it must lead back to the initial text, and undo and redo
/// must produce the text and selection it predicts. A snapshot always shows the text of the view.
/// Any bytes form a valid script. The same bytes always replay the same steps.
@MainActor
public func textViewHistory(_ input: [UInt8]) throws {
    let host = Host(input)
    var isComplete = true
    while !host.isDone {
        let before = host.bridge.log.undoableCount
        host.mayDiscard = false
        host.didUndo = false
        let step = host.step(depth: 0)
        let log = host.bridge.log
        func fail(_ what: String) -> RuleFailure {
            RuleFailure("\(what) after \(step), steps \(host.trace), text \(host.view.string.debugDescription), history \(log.history.map(\.operations)) at \(log.cursor)")
        }
        if let mismatch = host.replayMismatch { throw fail(mismatch) }
        guard log.undoableCount >= before - (host.didUndo ? 1 : 0) || host.mayDiscard else { throw fail("history lost") }
        if host.mayDiscard { isComplete = false }
        if host.view.hasMarkedText() { continue }
        let current = host.bridge.sendableSnapshot()
        guard current.content.utf16.elementsEqual(host.view.string.utf16), !isComplete || current.log == host.bridge.log else {
            throw fail("snapshot shows \(current.content.debugDescription) and history \(current.log.history.map(\.operations))")
        }
        for undo in [false, true] {
            var text = Array(current.content.utf16)
            let groups = undo
                ? Array(current.log.history[..<current.log.cursor].reversed()) : Array(current.log.history[current.log.cursor...])
            for group in groups {
                for operation in undo ? group.operations.reversed() : group.operations {
                    let (at, old, new) = change(operation)
                    let (expected, replacement) = undo ? (new, old) : (old, new)
                    let end = at + expected.utf16.count
                    guard end <= text.count, text[at..<end].elementsEqual(expected.utf16) else {
                        throw fail("\(undo ? "undo" : "redo") does not fit")
                    }
                    text.replaceSubrange(at..<end, with: replacement.utf16)
                }
                guard host.shown.contains(text) else {
                    throw fail("\(undo ? "undo" : "redo") leads to \(String(decoding: text, as: UTF16.self).debugDescription), never shown,")
                }
            }
            guard !undo || !isComplete || text.elementsEqual(Host.initial.utf16) else {
                throw fail("undoing everything leads to \(String(decoding: text, as: UTF16.self).debugDescription)")
            }
        }
    }
}

private func change(_ operation: BufferOperation) -> (at: Int, old: String, new: String) {
    switch operation.kind {
    case .insert(let text, let at): (at, "", text)
    case .delete(let range, let text): (range.location, text, "")
    case .replace(let range, let old, let new): (range.location, old, new)
    }
}

@MainActor
private final class Host: NSObject, NSTextViewDelegate {
    let view = NSTextView(usingTextLayoutManager: false)
    let bridge: NSTextViewOperationLogBridge
    private(set) var shown: Set<[UInt16]> = []
    private(set) var trace: [String] = []
    static let initial = "a😀😁d"
    var mayDiscard = false
    var didUndo = false
    private(set) var replayMismatch: String?
    /// A callback refused an edit or took a step of its own.
    private var interfered = false
    private var bytes: ArraySlice<UInt8>
    private var depth = 0

    init(_ input: [UInt8]) {
        bytes = input[...]
        view.string = Self.initial
        bridge = NSTextViewOperationLogBridge(textView: view)
        super.init()
        view.delegate = self
        shown.insert(Array(view.string.utf16))
        NotificationCenter.default.addObserver(
            self, selector: #selector(changed), name: NSTextStorage.didProcessEditingNotification, object: view.textStorage)
    }

    var isDone: Bool { bytes.isEmpty }
    private func pick(_ count: Int) -> Int { Int(bytes.popFirst() ?? 0) % count }

    @objc private func changed() {
        shown.insert(Array(view.string.utf16))
        if depth > 0, view.hasMarkedText(), view.textStorage!.editedMask.contains(.editedCharacters) { mayDiscard = true }
    }

    func textView(_ view: NSTextView, shouldChangeTextInRanges ranges: [NSValue], replacementStrings: [String]?) -> Bool {
        bridge.shouldChangeText(inRanges: ranges, replacementStrings: replacementStrings)
        // 0 refuses, 1 and 2 first take another step, the rest accepts at once.
        let decision = pick(8)
        // AppKit itself raises exceptions when its marked text changes in the middle of composing.
        if decision == 1 || decision == 2, depth < 2, !view.hasMarkedText() {
            depth += 1
            _ = step(depth: depth)
            depth -= 1
        }
        // A nested step can make the range invalid. AppKit would raise an exception or split an emoji.
        let offsets = Set(view.string.unicodeScalars.reduce(into: [0]) { $0.append($0.last! + $1.utf16.count) })
        let accepted = decision != 0 && decision != 1 && ranges.allSatisfy {
            offsets.contains($0.rangeValue.location) && offsets.contains($0.rangeValue.upperBound)
        }
        if !accepted || decision == 2 { interfered = true }
        trace.append(accepted ? "accept" : "refuse")
        return accepted
    }

    func textDidChange(_ notification: Notification) { bridge.textDidChange() }

    private func replay(undo: Bool) {
        // Marked text blocks a replay. Inside a callback the pending edit overtakes it.
        guard depth == 0, !view.hasMarkedText() else {
            mayDiscard = true
            return undo ? bridge.undo() : bridge.redo()
        }
        var predicted = bridge.sendableSnapshot()
        if undo { predicted.undo() } else { predicted.redo() }
        interfered = false
        didUndo = undo
        if undo { bridge.undo() } else { bridge.redo() }
        guard !interfered else {
            mayDiscard = true
            return
        }
        if !view.string.utf16.elementsEqual(predicted.content.utf16) || view.selectedRange != predicted.selectedRange
            || bridge.log != predicted.log {
            replayMismatch = "expected \(predicted.content.debugDescription) selecting \(predicted.selectedRange)"
        }
    }

    @discardableResult
    func step(depth: Int) -> String {
        let length = view.string.utf16.count
        let offsets = view.string.unicodeScalars.reduce(into: [0]) { $0.append($0.last! + $1.utf16.count) }
        let first = pick(offsets.count)
        let last = first + pick(min(3, offsets.count - 1 - first) + 1)
        let range = NSRange(offsets[first]..<offsets[last])
        let text = ["", "x", "yy", "に", "😀", "😁😀"][pick(6)]
        let kind = pick(13)
        let name = ["insert", "insert", "program", "compose", "commit", "cancel", "unmark", "color", "undo", "redo", "ranges", "break", "unannounced"][kind]
        trace.append("\(String(repeating: ">", count: depth))\(name) \(range) \(text.debugDescription)")
        switch kind {
        case 0, 1:
            if view.hasMarkedText() { mayDiscard = true }
            view.insertText(text, replacementRange: range)
        case 2:
            if view.hasMarkedText() { mayDiscard = true }
            guard view.shouldChangeText(in: range, replacementString: text) else { break }
            view.textStorage!.replaceCharacters(in: range, with: text)
            view.didChangeText()
        case 3:
            if !view.hasMarkedText() { view.setSelectedRange(range) }
            view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: .notFound)
        case 4: view.insertText(text, replacementRange: .notFound)
        case 5: view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: .notFound)
        case 6: view.unmarkText()
        case 7:
            guard view.shouldChangeText(in: range, replacementString: nil) else { break }
            let end = min(range.upperBound, view.string.utf16.count)
            if range.location < end {
                view.textStorage!.addAttribute(
                    .foregroundColor, value: NSColor.red, range: NSRange(location: range.location, length: end - range.location))
            }
            view.didChangeText()
        case 8: replay(undo: true)
        case 9: replay(undo: false)
        case 10:
            guard offsets.count > 3 else { break }
            let ranges = [NSRange(offsets[0]..<offsets[1]), NSRange(offsets[2]..<offsets[3])]
            guard view.shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: ["Q", "R"]) else { break }
            mayDiscard = true
            view.textStorage!.replaceCharacters(in: ranges[1], with: "R")
            view.textStorage!.replaceCharacters(in: ranges[0], with: "Q")
            view.didChangeText()
        case 11: bridge.breakUndoCoalescing()
        default:
            mayDiscard = true
            view.textStorage!.replaceCharacters(in: range, with: text)
        }
        return trace.last!
    }
}
#endif
