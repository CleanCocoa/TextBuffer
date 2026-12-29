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
/// ``undo()`` and ``redo()`` replay log groups back onto the view, restoring content and
/// selection. Call ``enableSystemUndoIntegration()`` to route AppKit's Edit menu and Cmd+Z
/// to the log.
///
/// The bridge treats a `nil` replacement string as attribute-only and stages nothing, so
/// character mutations forwarded that way go unrecorded — including any performed inside
/// ``NSTextViewBuffer/modifying(affectedRange:_:)``, which wraps its block in exactly that
/// `nil`-replacement forward. Mutate characters through the buffer's typed mutation methods
/// instead while a bridge is attached.
@MainActor
public final class NSTextViewOperationLogBridge {
    private struct PendingChange {
        var affectedRange: NSRange
        var oldContent: String
        var replacement: String
        var selectionBefore: NSRange
        var textLengthBefore: Int

        func isConsistent(with string: NSMutableString) -> Bool {
            let expectedLength = textLengthBefore - affectedRange.length + replacement.utf16.count
            guard string.length == expectedLength else { return false }
            let replacedRange = NSRange(location: affectedRange.location, length: replacement.utf16.count)
            return (try? string.validateEdit(replacedRange)) != nil
                && string.substring(with: replacedRange).utf16.elementsEqual(replacement.utf16)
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

    private let textView: NSTextView

    /// The mirrored undo history. A value type: copy it to snapshot or transfer undo state.
    public private(set) var log: OperationLog

    private enum Stage {
        case idle
        case discard
        case forwarded(PendingChange?)
    }

    private var stage = Stage.idle
    // A superseded forward can be a veto or a reentrant edit. Only an
    // unmatched commit proves the latter. Retain no text for these edits.
    private var supersededEdits = 0

    private func beginForward() {
        switch stage {
        case .idle, .forwarded(nil): break
        case .discard, .forwarded(.some): supersededEdits += 1
        }
        stage = .idle
    }

    private var compositionBaseline: PendingChange?
    private var isReplaying = false
    private let replayBuffer: ReplayingNSTextViewBuffer
    private var puppetUndoManager: PuppetUndoManager?

    public init(textView: NSTextView, log: OperationLog = OperationLog()) {
        self.textView = textView
        var log = log
        log.breakCoalescing()
        self.log = log
        self.replayBuffer = ReplayingNSTextViewBuffer(textView: textView)
    }

    /// Stages the edit the text view is about to perform. Forward from
    /// `NSTextViewDelegate.textView(_:shouldChangeTextIn:replacementString:)`.
    ///
    /// A `nil` `replacementString` (attribute-only change) stages nothing, ends the current
    /// typing run — native treats a formatting pass like Cmd+B as an interaction break — and
    /// invalidates any previously staged edit that never committed, e.g. one whose delegate
    /// callback the host vetoed after forwarding it here. The bridge never vetoes an edit; the
    /// delegate's return value remains the caller's decision.
    ///
    /// While the view `hasMarkedText()`, composition intermediates stage nothing; the finished
    /// composition is recorded once, from the baseline staged when composition began. The view
    /// flips `hasMarkedText()` before consulting the delegate and fires no `textDidChange` for
    /// marked-only changes, so the first gated forward — whose content and selection are still
    /// pre-composition — is where the baseline is captured. If composition ended without a
    /// character-changing `textDidChange` (an unmark), the stale baseline is resolved first —
    /// committed or discarded against the view's current content — so the new edit cannot be
    /// folded into stale composition math.
    public func shouldChangeText(in affectedRange: NSRange, replacementString: String?) {
        guard !isReplaying else { return }
        beginForward()
        if replacementString != nil, (try? textView.nsMutableString.validateEdit(affectedRange)) == nil {
            stage = .discard
            return
        }
        guard !textView.hasMarkedText() else {
            if compositionBaseline == nil, replacementString != nil {
                compositionBaseline = PendingChange(
                    affectedRange: affectedRange,
                    oldContent: textView.nsMutableString.substring(with: affectedRange),
                    replacement: "",
                    selectionBefore: textView.selectedRange,
                    textLengthBefore: textView.nsMutableString.length
                )
            }
            return
        }
        resolveStaleCompositionBaseline()
        guard let replacementString else {
            stage = .forwarded(nil)
            log.breakCoalescing()
            return
        }
        let edit = PendingChange(
            affectedRange: affectedRange,
            oldContent: textView.nsMutableString.substring(with: affectedRange),
            replacement: replacementString,
            selectionBefore: textView.selectedRange,
            textLengthBefore: textView.nsMutableString.length
        )
        stage = .forwarded(edit)
    }

    /// Stages a multi-range edit. Forward from
    /// `NSTextViewDelegate.textView(_:shouldChangeTextInRanges:replacementStrings:)`.
    ///
    /// A single-range edit funnels into ``shouldChangeText(in:replacementString:)`` and records
    /// normally; `nil` `replacementStrings` (attribute-only change) behaves like the singular
    /// `nil` replacement string. An edit spanning more than one range (e.g. typing with multiple
    /// insertion points, or find-and-replace-all) cannot be recorded as one replayable delta, so
    /// the bridge discards the log at the next ``textDidChange()`` instead of recording an
    /// operation that would not replay — the same drop-history-rather-than-lie policy as the
    /// divergence check in the singular commit path. A staged discard whose edit the host
    /// vetoes — so no ``textDidChange()`` ever consumes it — is disarmed at the next staging
    /// call: every `shouldChangeText` forward, singular or plural, re-decides the discard for
    /// its own edit, so a vetoed multi-range edit never erases history at a later unrelated
    /// commit.
    public func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) {
        guard !isReplaying else { return }
        guard let replacementStrings else {
            shouldChangeText(in: .notFound, replacementString: nil)
            return
        }
        if affectedRanges.count == 1, replacementStrings.count == 1 {
            shouldChangeText(in: affectedRanges[0].rangeValue, replacementString: replacementStrings[0])
        } else {
            beginForward()
            stage = .discard
        }
    }

    /// Commits the staged edit to the log as one undo group. Forward from
    /// `NSTextDelegate.textDidChange(_:)`. A second commit after
    /// overlapping delegate forwards invalidates history. An edit that was merely
    /// vetoed sends no second commit and leaves the new history available.
    /// Forward each notification once. After a veto, a duplicate notification
    /// is indistinguishable from an outer commit and can invalidate history.
    ///
    /// When the view's content is inconsistent with the staged edit — e.g. a multi-range edit
    /// like find-and-replace-all funneled more than one range through
    /// ``shouldChangeText(in:replacementString:)`` — the bridge discards the log instead of
    /// recording an operation that would not replay: stale history replayed against diverged
    /// content would corrupt it. That protection only fires while an edit is staged: a host
    /// that forwards nothing but the singular method lets a multi-range edit slip past with the
    /// log silently stale. Forward ``shouldChangeText(inRanges:replacementStrings:)`` as well,
    /// which marks the log for discard here whenever an edit spans more than one range.
    public func textDidChange() {
        guard !isReplaying else { return }
        let pending: PendingChange?
        switch stage {
        case .discard:
            stage = .idle
            compositionBaseline = nil
            log = OperationLog()
            return
        case .idle:
            if supersededEdits > 0, compositionBaseline == nil, !textView.hasMarkedText() {
                supersededEdits -= 1
                log = OperationLog()
                return
            }
            pending = nil
        case .forwarded(let edit):
            stage = .idle
            pending = edit
        }
        if textView.hasMarkedText() {
            if compositionBaseline == nil { compositionBaseline = pending }
            return
        }
        if let baseline = compositionBaseline {
            compositionBaseline = nil
            commitComposition(from: baseline)
            return
        }
        guard let pending else { return }
        commit(pending)
    }

    private func commit(_ pending: PendingChange) {
        guard pending.isConsistent(with: textView.nsMutableString) else {
            log = OperationLog()
            return
        }
        guard let operation = pending.bufferOperation else { return }
        log.coalesce(operation, selectionBefore: pending.selectionBefore, selectionAfter: textView.selectedRange)
    }

    /// Records a finished marked-text composition as one edit: the pre-composition range the
    /// baseline staged, replaced by whatever the view holds there now. The committed length is
    /// the view's length delta since the baseline plus the baseline range's length; a cancelled
    /// composition restores the baseline content and records nothing. A commit is its own undo
    /// group, macOS per-clause style: it neither joins a preceding typing run nor opens one.
    ///
    /// The committed operation is built from the view's own content, so the staged edit is
    /// consistent by construction and always passes `commit(_:)`'s divergence check — the
    /// divergence-reset guarantee does not hold while marked text is active.
    private func commitComposition(from baseline: PendingChange) {
        let length = textView.nsMutableString.length
        let committedLength = length - baseline.textLengthBefore + baseline.affectedRange.length
        guard committedLength >= 0, baseline.affectedRange.location + committedLength <= length else {
            log = OperationLog()
            return
        }
        var committed = baseline
        committed.replacement = textView.nsMutableString.substring(
            with: NSRange(location: baseline.affectedRange.location, length: committedLength)
        )
        guard !committed.replacement.utf16.elementsEqual(baseline.oldContent.utf16) else { return }
        log.breakCoalescing()
        commit(committed)
        log.breakCoalescing()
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
    /// cancel it, which would fabricate a commit that never happened. A stale baseline left by
    /// an unmark without a character change is resolved first — committed or discarded against
    /// the view's current content — exactly as the next staging call would resolve it.
    public func sendableSnapshot() -> SendableRopeBuffer {
        precondition(!isReplaying, "sendableSnapshot() called during undo/redo replay: the view holds post-replay content while the log cursor is pre-replay; snapshot only after undo()/redo() returns")
        precondition(!textView.hasMarkedText(), "sendableSnapshot() called during marked-text composition: the uncommitted composition is in the view but not in the log; snapshot only after the composition commits or cancels")
        resolveStaleCompositionBaseline()
        var snapshot = SendableRopeBuffer(textView.string)
        snapshot.selectedRange = textView.selectedRange
        snapshot.log = log
        return snapshot
    }
}

extension NSTextViewOperationLogBridge {
    /// Replays the most recent undo group back onto the text view, restoring content and selection.
    ///
    /// Replay makes the view emit its regular change callbacks for downstream consumers; the
    /// bridge suppresses re-recording. Callbacks observe ``log`` as it was before the replay;
    /// the replayed log is written back afterwards.
    ///
    /// A stale baseline left by an unmark without a character change is resolved first —
    /// committed or discarded against the view's current content, exactly as the next staging
    /// call would resolve it — so replay operates on a log that accounts for the unmarked
    /// composition instead of folding a later edit into stale composition math.
    public func undo() {
        resolveStaleCompositionBaseline()
        isReplaying = true
        defer { isReplaying = false }
        // Replay on a copy: mutating `log` directly would hold exclusive access on it while the view re-emits change callbacks, trapping any consumer that reads `log` from those callbacks.
        var replayed = log
        _ = replayed.undo(on: replayBuffer)
        log = replayed
    }

    /// Reapplies the most recently undone group onto the text view, restoring content and selection.
    ///
    /// A stale baseline left by an unmark without a character change is resolved first, as in
    /// ``undo()``; a resolution that commits truncates the redo tail, so this call then reapplies
    /// nothing — the unmarked composition was the newer edit.
    public func redo() {
        resolveStaleCompositionBaseline()
        isReplaying = true
        defer { isReplaying = false }
        var replayed = log
        _ = replayed.redo(on: replayBuffer)
        log = replayed
    }

    private func resolveStaleCompositionBaseline() {
        guard !textView.hasMarkedText(), let baseline = compositionBaseline else { return }
        compositionBaseline = nil
        commitComposition(from: baseline)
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
    var puppetCanUndo: Bool { log.canUndo }
    var puppetCanRedo: Bool { log.canRedo }
    var puppetUndoActionName: String { log.undoActionName ?? "" }
    var puppetRedoActionName: String { log.redoActionName ?? "" }
}

/// Replays log operations onto the view wrapped in `shouldChangeText(in:replacementString:)`
/// and `didChangeText()` so the view re-emits its regular change callbacks for downstream
/// consumers, and a vetoed or non-editable replay surfaces as ``BufferAccessFailure`` instead
/// of silently no-oping while the log cursor advances.
@MainActor
final class ReplayingNSTextViewBuffer: NSTextViewBuffer {
    override func insert(_ content: String, at location: Int) throws(BufferAccessFailure) {
        try textView.nsMutableString.validateEdit(NSRange(location: location, length: 0))
        let affectedRange = NSRange(location: location, length: 0)
        guard textView.shouldChangeText(in: affectedRange, replacementString: content) else {
            throw BufferAccessFailure.modificationForbidden(in: affectedRange)
        }
        try super.insert(content, at: location)
        textView.didChangeText()
    }

    override func delete(in deletedRange: NSRange) throws(BufferAccessFailure) {
        try textView.nsMutableString.validateEdit(deletedRange)
        guard textView.shouldChangeText(in: deletedRange, replacementString: "") else {
            throw BufferAccessFailure.modificationForbidden(in: deletedRange)
        }
        try super.delete(in: deletedRange)
        textView.didChangeText()
    }

    override func replace(range replacementRange: NSRange, with content: String) throws(BufferAccessFailure) {
        try textView.nsMutableString.validateEdit(replacementRange)
        guard textView.shouldChangeText(in: replacementRange, replacementString: content) else {
            throw BufferAccessFailure.modificationForbidden(in: replacementRange)
        }
        try super.replace(range: replacementRange, with: content)
        textView.didChangeText()
    }
}
#endif
