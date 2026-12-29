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
/// The text storage reports each character change as it happens. The bridge records a change
/// that matches a forwarded edit, and discards the history when a change matches none, because
/// that history would no longer fit the text. An edit the delegate refuses changes no characters
/// and so leaves the history alone, however callbacks nest.
///
/// ``undo()`` and ``redo()`` replay log groups back onto the view, restoring content and
/// selection. Call ``enableSystemUndoIntegration()`` to route AppKit's Edit menu and Cmd+Z
/// to the log.
///
/// The bridge treats a `nil` replacement string as attribute-only. Characters changed under
/// such a forward discard the history, including those changed inside
/// ``NSTextViewBuffer/modifying(affectedRange:_:)``, which forwards exactly that `nil`.
/// Mutate characters through forwarded edits while a bridge is attached. Do not hold a
/// `beginEditing()` group open across several forwarded edits: the storage then reports them
/// as one change that matches none of them.
@MainActor
public final class NSTextViewOperationLogBridge {
    private struct PendingChange {
        var affectedRange: NSRange
        var oldContent: String
        var replacement: String
        var selectionBefore: NSRange

        var replacedRange: NSRange {
            NSRange(location: affectedRange.location, length: replacement.utf16.count)
        }

        var bufferOperation: BufferOperation? {
            switch (affectedRange.length, replacement.isEmpty) {
            case (0, true):
                return nil
            case (0, false):
                return BufferOperation(kind: .insert(content: replacement, at: affectedRange.location))
            case (_, true):
                return BufferOperation(kind: .delete(range: affectedRange, deletedContent: oldContent))
            case (_, false):
                return BufferOperation(kind: .replace(range: affectedRange, oldContent: oldContent, newContent: replacement))
            }
        }
    }

    private enum Forward {
        case edit(PendingChange)
        /// An edit of several ranges, which no single operation can represent.
        case multipleRanges
    }

    /// Marked text being composed in place of `original`.
    private struct Composition {
        var original: PendingChange
        var length: Int
        /// Characters elsewhere changed as well, so the history ends with this composition.
        var isDiverged = false

        var range: NSRange { NSRange(location: original.affectedRange.location, length: length) }
    }

    private let textView: NSTextView

    /// The mirrored undo history. A value type: copy it to snapshot or transfer undo state.
    public private(set) var log: OperationLog

    /// Edits announced since the characters last changed. Refused ones stay until the next change.
    private var forwards: [Forward] = []
    private static let maxForwards = 8
    /// Changes that happened and wait for ``textDidChange()``.
    private var applied: [PendingChange] = []
    private var composition: Composition?
    private var isReplaying = false
    private let replayBuffer: ReplayingNSTextViewBuffer
    private let storageObserver = TextStorageObserver()
    private var puppetUndoManager: PuppetUndoManager?

    public init(textView: NSTextView, log: OperationLog = OperationLog()) {
        self.textView = textView
        var log = log
        log.breakCoalescing()
        self.log = log
        self.replayBuffer = ReplayingNSTextViewBuffer(textView: textView)
        storageObserver.onCharacterEdit = { [weak self] in self?.charactersChanged(in: $0, changeInLength: $1) }
        storageObserver.storage = textView.textStorage
    }

    /// Stages the edit the text view is about to perform. Forward from
    /// `NSTextViewDelegate.textView(_:shouldChangeTextIn:replacementString:)`.
    ///
    /// A `nil` `replacementString` (attribute-only change) stages nothing and ends the current
    /// typing run — native treats a formatting pass like Cmd+B as an interaction break. The
    /// bridge never vetoes an edit; the delegate's return value remains the caller's decision.
    ///
    /// Marked text is recorded as one edit when the composition ends, replacing what the view
    /// held before it began.
    public func shouldChangeText(in affectedRange: NSRange, replacementString: String?) {
        guard !isReplaying else { return }
        followTextStorage()
        if !textView.hasMarkedText() {
            if !isReinsertion(of: replacementString, at: affectedRange) { finishComposition() }
            if replacementString == nil { log.breakCoalescing() }
        }
        guard let replacementString,
              (try? textView.nsMutableString.validateEdit(affectedRange)) != nil else { return }
        stage(.edit(PendingChange(
            affectedRange: affectedRange,
            oldContent: textView.nsMutableString.substring(with: affectedRange),
            replacement: replacementString,
            selectionBefore: textView.selectedRange
        )))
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
            stage(.multipleRanges)
        }
    }

    /// Records the edits performed since the last call, each as one undo group or as part of
    /// the current typing run. Forward from `NSTextDelegate.textDidChange(_:)`. A call without
    /// a preceding edit changes nothing.
    public func textDidChange() {
        guard !isReplaying, !textView.hasMarkedText() else { return }
        commitApplied()
        finishComposition()
    }

    /// AppKit unmarks text by deleting it and inserting it again as a second edit. When the
    /// composition replaced a selection, both belong to the same undo step.
    private func isReinsertion(of replacement: String?, at range: NSRange) -> Bool {
        guard let composition, replacement?.isEmpty == false else { return false }
        return composition.length == 0 && !composition.original.oldContent.isEmpty && range == composition.range
    }

    private func stage(_ forward: Forward) {
        // Each entry holds the text it would replace. Forgetting an old one is safe: should it
        // happen after all, it matches nothing and discards the history.
        if forwards.count == Self.maxForwards { forwards.removeFirst() }
        forwards.append(forward)
    }

    /// Hosts can exchange the text storage. The history belongs to the previous one.
    private func followTextStorage() {
        guard storageObserver.storage !== textView.textStorage else { return }
        storageObserver.storage = textView.textStorage
        discardHistory()
    }

    private func charactersChanged(in range: NSRange, changeInLength: Int) {
        guard !isReplaying else {
            replayBuffer.charactersChanged(in: range, changeInLength: changeInLength)
            return
        }
        let edit = forwardedEdit(for: range, changeInLength: changeInLength)
        forwards = []
        if let current = composition {
            // Its text is read from the view at the end, so only the place of a change matters.
            let replaced = edit?.affectedRange
                ?? NSRange(location: range.location, length: range.length - changeInLength)
            if current.range.location <= replaced.location, replaced.upperBound <= current.range.upperBound {
                composition?.length += changeInLength
            } else {
                discardHistory()
            }
        } else if let edit {
            if textView.hasMarkedText() {
                commitApplied()
                composition = Composition(original: edit, length: edit.replacement.utf16.count)
            } else {
                applied.append(edit)
            }
        } else {
            discardHistory()
        }
    }

    /// The forwarded edit that produced this change of the storage. Changing attributes in the
    /// same `beginEditing()` group widens `range`. Then several forwards can fit, for example a
    /// refused one inside the callback of another, and guessing could record the wrong text.
    private func forwardedEdit(for range: NSRange, changeInLength: Int) -> PendingChange? {
        let fitting = forwards.reversed().compactMap { forward -> PendingChange? in
            guard case .edit(let edit) = forward,
                  edit.replacement.utf16.count - edit.affectedRange.length == changeInLength,
                  range.location <= edit.replacedRange.location,
                  edit.replacedRange.upperBound <= range.upperBound,
                  textView.nsMutableString.substring(with: edit.replacedRange).utf16.elementsEqual(edit.replacement.utf16)
            else { return nil }
            return edit
        }
        if let exact = fitting.first(where: { $0.replacedRange == range }) { return exact }
        guard let latest = fitting.first,
              fitting.allSatisfy({ $0.affectedRange == latest.affectedRange }) else { return nil }
        return latest
    }

    private func discardHistory() {
        log = OperationLog()
        applied = []
        composition?.isDiverged = true
    }

    private func commitApplied() {
        let edits = applied
        applied = []
        for edit in edits { record(edit) }
    }

    private func record(_ edit: PendingChange) {
        guard let operation = edit.bufferOperation else { return }
        log.coalesce(operation, selectionBefore: edit.selectionBefore, selectionAfter: textView.selectedRange)
    }

    /// Records a finished composition as one edit. A cancelled one restored the original text and
    /// records nothing. It is its own undo group, macOS per-clause style: it neither joins a
    /// preceding typing run nor opens one.
    private func finishComposition() {
        guard let finished = composition else { return }
        composition = nil
        guard !finished.isDiverged else {
            log = OperationLog()
            return
        }
        var edit = finished.original
        edit.replacement = textView.nsMutableString.substring(with: finished.range)
        guard !edit.replacement.utf16.elementsEqual(edit.oldContent.utf16) else { return }
        log.breakCoalescing()
        record(edit)
        log.breakCoalescing()
    }
}

/// Reports character changes of one text storage before layout and attribute fixing see them.
@MainActor
private final class TextStorageObserver: NSObject {
    var onCharacterEdit: ((_ range: NSRange, _ changeInLength: Int) -> Void)?

    weak var storage: NSTextStorage? {
        willSet { NotificationCenter.default.removeObserver(self) }
        didSet {
            guard let storage else { return }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(willProcessEditing),
                name: NSTextStorage.willProcessEditingNotification,
                object: storage
            )
        }
    }

    @objc private func willProcessEditing() {
        guard let storage, storage.editedMask.contains(.editedCharacters) else { return }
        onCharacterEdit?(storage.editedRange, storage.changeInLength)
    }
}

extension NSTextViewOperationLogBridge {
    /// Ends the current typing run so the next edit starts a new undo group.
    ///
    /// Continuous typing coalesces into one undo group, macOS-style — never one group per
    /// keystroke. The bridge cannot observe interaction breaks itself, so forward them from the
    /// host app: mouse-down in the view, cursor repositioning, focus changes.
    public func breakUndoCoalescing() {
        log.breakCoalescing()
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
    /// cancel it, which would fabricate a commit that never happened. Edits that still wait for
    /// ``textDidChange()`` and a composition unmarked without one are recorded first.
    public func sendableSnapshot() -> SendableRopeBuffer {
        precondition(!isReplaying, "sendableSnapshot() called during undo/redo replay: the view holds post-replay content while the log cursor is pre-replay; snapshot only after undo()/redo() returns")
        precondition(!textView.hasMarkedText(), "sendableSnapshot() called during marked-text composition: the uncommitted composition is in the view but not in the log; snapshot only after the composition commits or cancels")
        commitApplied()
        finishComposition()
        var snapshot = SendableRopeBuffer(textView.string)
        snapshot.selectedRange = textView.selectedRange
        snapshot.log = log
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
    private var canReplay: Bool { textView.isEditable && !textView.hasMarkedText() }

    private func replay(_ body: (inout OperationLog, ReplayingNSTextViewBuffer) throws(BufferAccessFailure) -> Void) {
        guard !isReplaying, canReplay else { return }
        followTextStorage()
        commitApplied()
        finishComposition()
        forwards = []
        isReplaying = true
        defer { isReplaying = false }
        replayBuffer.beginReplay()
        // Replay on a copy: mutating `log` directly would hold exclusive access on it while the view re-emits change callbacks, trapping any consumer that reads `log` from those callbacks.
        var replayed = log
        do {
            try body(&replayed, replayBuffer)
            log = replayBuffer.hasDiverged ? OperationLog() : replayed
        } catch {
            if replayBuffer.hasChangedText { log = OperationLog() }
        }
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
/// consumers. Throws when the view refuses an edit, and before every further edit once
/// anything but the replay has changed characters.
@MainActor
final class ReplayingNSTextViewBuffer: NSTextViewBuffer {
    private var expected: (range: NSRange, changeInLength: Int)?
    private(set) var hasChangedText = false
    private(set) var hasDiverged = false

    func beginReplay() {
        expected = nil
        hasChangedText = false
        hasDiverged = false
    }

    func charactersChanged(in range: NSRange, changeInLength: Int) {
        hasChangedText = true
        if let expected, expected == (range, changeInLength) {
            self.expected = nil
        } else {
            hasDiverged = true
        }
    }

    override var selectedRange: NSRange {
        get { super.selectedRange }
        set { if !hasDiverged { super.selectedRange = newValue } }
    }

    private func perform(
        replacing range: NSRange,
        with content: String,
        _ edit: () throws(BufferAccessFailure) -> Void
    ) throws(BufferAccessFailure) {
        try textView.nsMutableString.validateEdit(range)
        guard !hasDiverged,
              textView.shouldChangeText(in: range, replacementString: content),
              !hasDiverged else {
            throw BufferAccessFailure.modificationForbidden(in: range)
        }
        let length = content.utf16.count
        expected = (NSRange(location: range.location, length: length), length - range.length)
        try edit()
        expected = nil
        textView.didChangeText()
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
