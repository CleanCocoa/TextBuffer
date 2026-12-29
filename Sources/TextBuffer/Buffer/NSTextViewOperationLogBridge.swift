#if os(macOS)
import AppKit

/// Mirrors `NSTextView` edits into an ``OperationLog`` for transferable undo storage.
///
/// The text view remains the live content authority; the log records each edit as a
/// replayable delta. Feed the mirror by forwarding the text view's delegate callbacks:
///
/// ```swift
/// func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
///     bridge.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
///     return true
/// }
///
/// func textView(_ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
///     bridge.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
///     return true
/// }
///
/// func textDidChange(_ notification: Notification) {
///     bridge.textDidChange()
/// }
/// ```
///
/// The bridge keeps a copy of the text and compares it with the view wherever the text storage
/// reports a change. It records a forwarded edit when that edit turns the copy into the view's
/// text, applied in one step or several. Any other change discards the history, because that
/// history would no longer fit the text. An edit the delegate refuses changes no characters and
/// so leaves the history alone.
///
/// ``undo()`` and ``redo()`` replay log groups back onto the view, restoring content and
/// selection. Call ``enableSystemUndoIntegration()`` to route AppKit's Edit menu and Cmd+Z
/// to the log.
///
/// The bridge treats a `nil` replacement string as attribute-only. Characters changed under
/// such a forward discard the history, including those changed inside
/// ``NSTextViewBuffer/modifying(affectedRange:_:)``, which forwards exactly that `nil`.
/// The mutating methods of ``NSTextViewBuffer`` forward nothing. Wrap each of them in the view's
/// `shouldChangeText(in:replacementString:)` and `didChangeText()` to keep the history.
@MainActor
public final class NSTextViewOperationLogBridge {
    private struct Edit {
        var range: NSRange
        var replacement: String
        var selectionBefore: NSRange
    }

    private enum Forward {
        case edit(Edit)
        /// An edit of several ranges, which no single operation can represent.
        case multipleRanges
    }

    /// How much of the text at both ends certainly equals ``text``.
    private struct Untouched {
        var prefix: Int
        var suffix: Int

        mutating func formIntersection(_ other: Untouched) {
            prefix = min(prefix, other.prefix)
            suffix = min(suffix, other.suffix)
        }
    }

    private let textView: NSTextView

    /// The mirrored undo history. A value type: copy it to snapshot or transfer undo state.
    ///
    /// An edit appears after ``textDidChange()``. Empty when the text changed in any way that no
    /// forwarded edit explains. During a composition or an open `beginEditing()` group the log fits
    /// the text from before. Use ``sendableSnapshot()`` to get a text and a log that fit each other.
    public var log: OperationLog {
        guard storageObserver.storage === textView.textStorage || text == TextRope(textView.string) else {
            return OperationLog()
        }
        guard untouched != nil, composition == nil, !isReplaying, !textView.hasMarkedText(),
              explainingForward() == nil, difference() != nil else { return recorded }
        return OperationLog()
    }

    /// Fits ``text``.
    private var recorded: OperationLog

    /// The text that ``log`` fits. The view is ahead of it while an edit waits to be recorded.
    private var text: TextRope
    private var untouched: Untouched?
    /// Announced edits that did not happen yet. Refused ones never will, but nothing tells.
    private var forwards: [Forward] = []
    private static let maxForwards = 32
    /// The edit that began the current composition. ``text`` stays as it was before.
    private var composition: Edit?
    private var isReplaying = false
    private let replayBuffer: ReplayingNSTextViewBuffer
    private let storageObserver = TextStorageObserver()
    private var puppetUndoManager: PuppetUndoManager?

    /// Copies the text of `textView`, which takes time and memory in proportion to its length.
    public init(textView: NSTextView, log: OperationLog = OperationLog()) {
        self.textView = textView
        var log = log
        log.breakCoalescing()
        self.recorded = log
        self.text = TextRope(textView.string)
        self.replayBuffer = ReplayingNSTextViewBuffer(textView: textView)
        replayBuffer.confirm = { [weak self] in self?.confirmReplay(of: $0, with: $1) ?? false }
        replayBuffer.isUndisturbed = { [weak self] in self?.difference() == nil }
        storageObserver.onEdit = { [weak self] in self?.textStorageDidEdit() }
        storageObserver.storage = textView.textStorage
    }

    /// Stages the edit the text view is about to perform. Forward from
    /// `NSTextViewDelegate.textView(_:shouldChangeTextIn:replacementString:)`.
    ///
    /// A `nil` `replacementString` (attribute-only change) stages nothing and ends the current
    /// typing run — native treats a formatting pass like Cmd+B as an interaction break. The
    /// bridge never vetoes an edit; the delegate's return value remains the caller's decision.
    ///
    /// Marked text is recorded as one edit when the composition ends, together with any other
    /// change made meanwhile.
    public func shouldChangeText(in affectedRange: NSRange, replacementString: String?) {
        guard !isReplaying else { return }
        followTextStorage()
        if !textView.hasMarkedText() {
            if !isReinsertion(of: replacementString, at: affectedRange) { recordChanges() }
            if replacementString == nil { recorded.breakCoalescing() }
        } else if composition == nil {
            recordChanges()
        }
        guard let replacementString,
              (try? textView.nsMutableString.validateEdit(affectedRange)) != nil else { return }
        stage(.edit(Edit(range: affectedRange, replacement: replacementString, selectionBefore: textView.selectedRange)))
    }

    /// Stages a multi-range edit. Forward from
    /// `NSTextViewDelegate.textView(_:shouldChangeTextInRanges:replacementStrings:)`.
    ///
    /// A single-range edit funnels into ``shouldChangeText(in:replacementString:)`` and records
    /// normally; `nil` `replacementStrings` (attribute-only change) behaves like the singular
    /// `nil` replacement string. An edit spanning more than one range (e.g. typing with multiple
    /// insertion points, or find-and-replace-all) cannot be recorded as one replayable delta, so
    /// the bridge discards the log when it happens.
    public func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) {
        guard !isReplaying else { return }
        guard let replacementStrings else {
            shouldChangeText(in: .notFound, replacementString: nil)
            return
        }
        if affectedRanges.count == 1, replacementStrings.count == 1 {
            shouldChangeText(in: affectedRanges[0].rangeValue, replacementString: replacementStrings[0])
        } else {
            followTextStorage()
            if composition == nil { recordChanges() }
            stage(.multipleRanges)
        }
    }

    /// Records the edit performed since the last call as one undo group or as part of the current
    /// typing run. Forward from `NSTextDelegate.textDidChange(_:)`. A call without a preceding
    /// edit changes nothing.
    public func textDidChange() {
        guard !isReplaying, !textView.hasMarkedText() else { return }
        recordChanges()
    }

    /// AppKit unmarks text by deleting it and inserting it again as a second edit. When the
    /// composition replaced a selection, both belong to the same undo step.
    private func isReinsertion(of replacement: String?, at range: NSRange) -> Bool {
        guard let composition, composition.range.length > 0, replacement?.isEmpty == false else { return false }
        return range == NSRange(location: composition.range.location, length: 0)
            && currentContent(replacing: composition.range) == ""
    }

    private func stage(_ forward: Forward) {
        // Forgetting an old one is safe: should it happen after all, nothing explains the change
        // and the history is discarded.
        if forwards.count == Self.maxForwards { forwards.removeFirst() }
        forwards.append(forward)
    }

    /// Hosts can exchange the text storage. The history remains if the text does.
    private func followTextStorage() {
        guard storageObserver.storage !== textView.textStorage else { return }
        storageObserver.storage = textView.textStorage
        let current = TextRope(textView.string)
        if current != text { recorded = OperationLog() }
        text = current
        forwards = []
        forgetChanges()
    }

    private func textStorageDidEdit() {
        noteEditedRange()
        guard !isReplaying else { return }
        if textView.hasMarkedText(), composition == nil, case .edit(let edit) = forwards.last {
            composition = edit
        }
        // One step of a forwarded edit changes nothing outside of it. Do not wait for
        // `textDidChange()` with any other change, which may never be announced.
        let canBeExplained = forwards.reversed().contains {
            if case .edit(let edit) = $0 { currentContent(replacing: edit.range) != nil } else { false }
        }
        if composition == nil, !canBeExplained { recordChanges() }
    }

    /// The storage reports its edited range during an open `beginEditing()` group as well.
    private func noteEditedRange() {
        guard let storage = storageObserver.storage, storage.editedMask.contains(.editedCharacters) else { return }
        let range = storage.editedRange
        let edited = Untouched(prefix: range.location, suffix: storage.length - range.upperBound)
        untouched?.formIntersection(edited)
        if untouched == nil { untouched = edited }
    }

    /// Brings ``text`` and ``log`` up to date with the view.
    private func recordChanges() {
        noteEditedRange()
        guard untouched != nil else {
            composition = nil
            return
        }
        defer { forgetChanges() }
        if let composition {
            record(composition: composition)
            return
        }
        if let (index, edit) = explainingForward() {
            record(edit)
            // Edits announced earlier may still be waiting for this one's callbacks to return.
            forwards.remove(at: index)
            return
        }
        guard let change = difference() else { return }
        recorded = OperationLog()
        replaceText(in: change.range, with: change.replacement)
    }

    private func explainingForward() -> (index: Int, edit: Edit)? {
        for (index, forward) in forwards.enumerated().reversed() {
            if case .edit(let edit) = forward, explains(edit.range, with: edit.replacement) { return (index, edit) }
        }
        return nil
    }

    /// A cancelled composition restored the original text and records nothing. Any other is its
    /// own undo group, macOS per-clause style: it neither joins a preceding typing run nor opens
    /// one.
    private func record(composition: Edit) {
        var edit = composition
        if let composed = currentContent(replacing: composition.range) {
            edit.replacement = composed
        } else if let change = difference() {
            edit.range = change.range
            edit.replacement = change.replacement
        } else {
            return
        }
        guard replaces(edit) else { return }
        recorded.breakCoalescing()
        record(edit)
        recorded.breakCoalescing()
    }

    private func replaces(_ edit: Edit) -> Bool {
        !text.utf16CodeUnits(in: edit.range.location..<edit.range.upperBound).elementsEqual(edit.replacement.utf16)
    }

    private func record(_ edit: Edit) {
        guard replaces(edit) else { return }
        let kind: BufferOperation.Kind
        switch (edit.range.length, edit.replacement.isEmpty) {
        case (0, _): kind = .insert(content: edit.replacement, at: edit.range.location)
        case (_, true): kind = .delete(range: edit.range, deletedContent: text.content(in: edit.range))
        case (_, false):
            kind = .replace(range: edit.range, oldContent: text.content(in: edit.range), newContent: edit.replacement)
        }
        // Another edit can have shortened the text since this one was announced.
        let selectionBefore = text.clamping(edit.selectionBefore)
        replaceText(in: edit.range, with: edit.replacement)
        recorded.coalesce(
            BufferOperation(kind: kind), selectionBefore: selectionBefore,
            selectionAfter: text.clamping(textView.selectedRange))
    }

    private func forgetChanges() {
        untouched = nil
        composition = nil
    }

    private func replaceText(in range: NSRange, with replacement: String) {
        text.replace(range: range.location..<range.upperBound, with: replacement)
    }

    /// Whether replacing `range` of ``text`` yields the text of the view.
    private func explains(_ range: NSRange, with replacement: String) -> Bool {
        isUnchanged(outside: range)
            && replacement.utf16.count == range.length + textView.nsMutableString.length - text.utf16Count
            && textView.nsMutableString.utf16CodeUnits(in: range.location..<range.location + replacement.utf16.count)
                .elementsEqual(replacement.utf16)
    }

    private func isUnchanged(outside range: NSRange) -> Bool {
        // The range of an old forward can split a surrogate pair by now.
        guard let untouched, (try? text.validateEdit(range)) != nil else { return false }
        let growth = textView.nsMutableString.length - text.utf16Count
        guard range.length + growth >= 0 else { return false }
        // One unit more on each side, where a lone surrogate can have become half of a pair.
        let after = range.upperBound..<min(text.utf16Count, max(text.utf16Count - untouched.suffix, range.upperBound) + 1)
        let before = max(0, min(untouched.prefix, range.location) - 1)..<range.location
        return isEqual(after, shiftedBy: growth) && isEqual(before, shiftedBy: 0)
    }

    /// Compares in pieces, because most differences show at once and paragraphs can be long.
    private func isEqual(_ range: Range<Int>, shiftedBy offset: Int) -> Bool {
        var start = range.lowerBound
        while start < range.upperBound {
            let end = min(start + 4096, range.upperBound)
            guard text.utf16CodeUnits(in: start..<end)
                    == textView.nsMutableString.utf16CodeUnits(in: start + offset..<end + offset) else { return false }
            start = end
        }
        return true
    }

    /// What the view shows in place of `range` of ``text``, or nil when anything else changed.
    private func currentContent(replacing range: NSRange) -> String? {
        guard isUnchanged(outside: range) else { return nil }
        let string = textView.nsMutableString
        let length = range.length + string.length - text.utf16Count
        return string.substring(with: NSRange(location: range.location, length: length))
    }

    /// The smallest replacement of whole Unicode scalars that turns ``text`` into the text of the
    /// view, or nil when they are equal.
    private func difference() -> (range: NSRange, replacement: String)? {
        guard let untouched else { return nil }
        let string = textView.nsMutableString
        // One unit more on each side shows whether the change splits a surrogate pair.
        let start = max(0, min(untouched.prefix, text.utf16Count, string.length) - 1)
        var suffix = max(0, min(untouched.suffix - 1, text.utf16Count - start, string.length - start))
        if suffix > 0, UTF16.isTrailSurrogate(string.character(at: string.length - suffix)) { suffix -= 1 }
        let old = text.utf16CodeUnits(in: start..<text.utf16Count - suffix)
        let new = string.utf16CodeUnits(in: start..<string.length - suffix)
        guard old != new else { return nil }
        var head = zip(old, new).prefix { $0 == $1 }.count
        var tail = zip(old.reversed(), new.reversed()).prefix(min(old.count, new.count) - head).prefix { $0 == $1 }.count
        var range: NSRange { NSRange(location: start + head, length: old.count - head - tail) }
        func splitsPair(_ units: [UInt16], _ index: Int) -> Bool {
            index > 0 && index < units.count && UTF16.isLeadSurrogate(units[index - 1]) && UTF16.isTrailSurrogate(units[index])
        }
        if splitsPair(old, head) || splitsPair(new, head) { head -= 1 }
        if splitsPair(old, old.count - tail) || splitsPair(new, new.count - tail) { tail -= 1 }
        return (range, String(decoding: new[head..<new.count - tail], as: UTF16.self))
    }
}

extension NSString {
    /// Like the units of the receiver as a `String`, which has U+FFFD in place of a lone surrogate.
    fileprivate func utf16CodeUnits(in range: Range<Int>) -> [UInt16] {
        guard !range.isEmpty else { return [] }
        var units = Array(unsafeUninitializedCapacity: range.count) { buffer, count in
            getCharacters(buffer.baseAddress!, range: NSRange(range))
            count = range.count
        }
        func unit(_ index: Int) -> UInt16 {
            units.indices.contains(index) ? units[index]
                : (0..<length).contains(range.lowerBound + index) ? character(at: range.lowerBound + index) : 0
        }
        let lone = units.indices.filter { index in
            UTF16.isLeadSurrogate(units[index]) && !UTF16.isTrailSurrogate(unit(index + 1))
                || UTF16.isTrailSurrogate(units[index]) && !UTF16.isLeadSurrogate(unit(index - 1))
        }
        for index in lone { units[index] = 0xFFFD }
        return units
    }
}

extension TextRope {
    /// `range` moved back into the text and to the start of a Unicode scalar at both ends.
    fileprivate func clamping(_ range: NSRange) -> NSRange {
        func aligned(_ offset: Int) -> Int {
            let offset = min(offset, utf16Count)
            guard offset > 0, offset < utf16Count else { return offset }
            let units = utf16CodeUnits(in: offset - 1..<offset + 1)
            return UTF16.isLeadSurrogate(units[0]) && UTF16.isTrailSurrogate(units[1]) ? offset - 1 : offset
        }
        let start = aligned(range.location)
        return NSRange(location: start, length: aligned(range.upperBound) - start)
    }
}

/// Reports each processed edit of one text storage, after its delegate had the last word.
@MainActor
private final class TextStorageObserver: NSObject {
    var onEdit: (() -> Void)?

    weak var storage: NSTextStorage? {
        didSet {
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let storage else { return }
            center.addObserver(self, selector: #selector(didProcess), name: NSTextStorage.didProcessEditingNotification, object: storage)
        }
    }

    // A storage detached from its view may be edited on any thread.
    @objc private nonisolated func didProcess() {
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated {
            if storage?.editedMask.contains(.editedCharacters) == true { onEdit?() }
        }
    }
}

extension NSTextViewOperationLogBridge {
    /// Ends the current typing run so the next edit starts a new undo group.
    ///
    /// Continuous typing coalesces into one undo group, macOS-style — never one group per
    /// keystroke. The bridge cannot observe interaction breaks itself, so forward them from the
    /// host app: mouse-down in the view, cursor repositioning, focus changes.
    public func breakUndoCoalescing() {
        recorded.breakCoalescing()
    }
}

extension NSTextViewOperationLogBridge {
    /// Captures the view's content, selection, and the mirrored ``log`` as a ``SendableRopeBuffer``
    /// for storage or transfer across actor boundaries, mirroring
    /// ``TransferableUndoable/sendableSnapshot()``.
    ///
    /// To restore, configure a fresh view from the snapshot's content and selection, then hand the
    /// snapshot's log to ``init(textView:log:)``.
    ///
    /// Snapshotting requires quiescence. During ``undo()``/``redo()`` replay the view already
    /// holds the post-replay content while ``log`` still holds the pre-replay cursor, and while
    /// the view `hasMarkedText()` the uncommitted composition is in the view but gated out of
    /// the log — a snapshot taken in either state would restore to a buffer that repeats an
    /// operation or traps on an out-of-range undo, so this method traps instead of capturing
    /// torn state. Do not snapshot from a change callback fired by replay, and do not snapshot
    /// mid-composition; wait until ``undo()``/``redo()`` returns and the composition commits or
    /// cancels. Resolving an active composition here is not an option because the user may still
    /// cancel it, which would fabricate a commit that never happened. The snapshot includes an edit
    /// that still waits for ``textDidChange()``. The view may not have moved its selection yet
    /// then, for example in a callback of the text storage.
    public func sendableSnapshot() -> SendableRopeBuffer {
        precondition(!isReplaying, "sendableSnapshot() called during undo/redo replay: the view holds post-replay content while the log cursor is pre-replay; snapshot only after undo()/redo() returns")
        precondition(!textView.hasMarkedText(), "sendableSnapshot() called during marked-text composition: the uncommitted composition is in the view but not in the log; snapshot only after the composition commits or cancels")
        followTextStorage()
        let isProcessing = storageObserver.storage?.editedMask.contains(.editedCharacters) == true
        if composition != nil, !isProcessing { recordChanges() }
        // The edit in progress can have further steps, and its selection is not final.
        let waiting = (recorded, text, untouched, forwards, composition)
        defer { (recorded, text, untouched, forwards, composition) = waiting }
        recordChanges()
        var snapshot = SendableRopeBuffer()
        snapshot.rope = text
        snapshot.selectedRange = text.clamping(textView.selectedRange)
        snapshot.log = recorded
        return snapshot
    }
}

extension NSTextViewOperationLogBridge {
    /// Replays the most recent undo group back onto the text view, restoring content and selection.
    ///
    /// Does nothing while the view has marked text, because the uncommitted composition is not in
    /// the log, and nothing when the view is read-only or its delegate refuses the first edit. If
    /// a later edit of the group is refused, or a callback changes other characters during the
    /// replay, the history no longer fits the text and is discarded.
    ///
    /// Replay makes the view emit its regular change callbacks for downstream consumers; the
    /// bridge suppresses re-recording. Callbacks observe ``log`` as it was before the replay;
    /// the replayed log is written back afterwards.
    public func undo() {
        replay { (log, buffer) throws(BufferAccessFailure) in _ = try log.replayUndo(on: buffer) }
    }

    /// Reapplies the most recently undone group onto the text view, restoring content and
    /// selection. The conditions of ``undo()`` apply.
    public func redo() {
        replay { (log, buffer) throws(BufferAccessFailure) in _ = try log.replayRedo(on: buffer) }
    }

    /// Whether the view accepts a replay now.
    private var canReplay: Bool {
        textView.isEditable && !textView.hasMarkedText() && storageObserver.storage === textView.textStorage
    }

    private func replay(_ body: (inout OperationLog, ReplayingNSTextViewBuffer) throws(BufferAccessFailure) -> Void) {
        guard !isReplaying else { return }
        followTextStorage()
        guard canReplay else { return }
        recordChanges()
        isReplaying = true
        defer { isReplaying = false }
        replayBuffer.hasChangedText = false
        replayBuffer.wasRefused = false
        // Replay on a copy: mutating `log` directly would hold exclusive access on it while the view re-emits change callbacks, trapping any consumer that reads `log` from those callbacks.
        var replayed = recorded
        do {
            try body(&replayed, replayBuffer)
            recorded = replayed
        } catch {
            // A refusal can be temporary. Anything else would block the history for good.
            if replayBuffer.hasChangedText || !replayBuffer.wasRefused { recorded = OperationLog() }
        }
        // Discards the history if a callback changed anything else.
        recordChanges()
    }

    /// Whether the view shows ``text`` with exactly this replacement, which ``text`` then adopts.
    private func confirmReplay(of range: NSRange, with replacement: String) -> Bool {
        noteEditedRange()
        guard explains(range, with: replacement) else { return false }
        replaceText(in: range, with: replacement)
        untouched = nil
        return true
    }
}

extension NSTextViewOperationLogBridge {
    /// Returns an `UndoManager` that routes undo/redo to this bridge's ``OperationLog``.
    ///
    /// Assign it to your window or document (e.g. via
    /// `NSWindowDelegate.windowWillReturnUndoManager(_:)`) to enable AppKit's Edit menu items
    /// and Cmd+Z. Repeated calls return the same instance.
    ///
    /// Alternatively, return it from `NSTextViewDelegate.undoManager(for:)`. The text view
    /// consults that delegate method only while `allowsUndo == true` (empirically verified;
    /// with `allowsUndo == false` the view never asks and falls back to the window's undo
    /// manager). Setting `allowsUndo = true` also makes the view register its native
    /// typing-undo actions with whatever undo manager it obtains — the returned
    /// ``PuppetUndoManager`` swallows those registrations (selector- and block-based
    /// `registerUndo` and `prepare(withInvocationTarget:)`), so they stay inert and the log
    /// remains the only undo authority.
    public func enableSystemUndoIntegration() -> UndoManager {
        if let existing = puppetUndoManager { return existing }
        let puppet = PuppetUndoManager(owner: self)
        puppetUndoManager = puppet
        return puppet
    }
}

extension NSTextViewOperationLogBridge: PuppetUndoManagerDelegate {
    func puppetUndo() { undo() }
    func puppetRedo() { redo() }
    var puppetCanUndo: Bool { log.canUndo && canReplay }
    var puppetCanRedo: Bool { log.canRedo && canReplay }
    var puppetUndoActionName: String { log.undoActionName ?? "" }
    var puppetRedoActionName: String { log.redoActionName ?? "" }
}

/// Replays log operations onto the view wrapped in `shouldChangeText(in:replacementString:)`
/// and `didChangeText()` so the view re-emits its regular change callbacks for downstream
/// consumers. Throws when the view refuses an edit or a callback changes other characters.
@MainActor
final class ReplayingNSTextViewBuffer: NSTextViewBuffer {
    /// Whether the text now differs from the text before by exactly this replacement.
    var confirm: ((NSRange, String) -> Bool)?
    /// Whether nothing else changed since.
    var isUndisturbed: (() -> Bool)?
    var hasChangedText = false
    var wasRefused = false

    private func perform(
        replacing range: NSRange,
        with content: String,
        _ edit: () throws(BufferAccessFailure) -> Void
    ) throws(BufferAccessFailure) {
        try textView.nsMutableString.validateEdit(range)
        wasRefused = !textView.shouldChangeText(in: range, replacementString: content)
        guard !wasRefused, isUndisturbed?() == true else {
            throw BufferAccessFailure.modificationForbidden(in: range)
        }
        try edit()
        hasChangedText = true
        let isConfirmed = confirm?(range, content) == true
        textView.didChangeText()
        guard isConfirmed, isUndisturbed?() == true else { throw BufferAccessFailure.modificationForbidden(in: range) }
    }

    override func insert(_ content: String, at location: Int) throws(BufferAccessFailure) {
        try perform(replacing: NSRange(location: location, length: 0), with: content) { () throws(BufferAccessFailure) in
            try super.insert(content, at: location)
        }
    }

    override func delete(in deletedRange: NSRange) throws(BufferAccessFailure) {
        try perform(replacing: deletedRange, with: "") { () throws(BufferAccessFailure) in
            try super.delete(in: deletedRange)
        }
    }

    override func replace(range replacementRange: NSRange, with content: String) throws(BufferAccessFailure) {
        try perform(replacing: replacementRange, with: content) { () throws(BufferAccessFailure) in
            try super.replace(range: replacementRange, with: content)
        }
    }
}
#endif
