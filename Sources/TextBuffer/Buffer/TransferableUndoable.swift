import Foundation

/// Decorator of any ``Buffer`` to add undo/redo functionality through an ``OperationLog``.
///
/// Unlike ``Undoable``, which relies on Foundation's `UndoManager`, `TransferableUndoable` records
/// all mutations as ``BufferOperation`` values for replay-based undo. This makes the undo history
/// inspectable, serializable, and transferable between buffer instances.
///
/// ## Snapshots and State Transfer
///
/// - ``snapshot()`` captures the current content, selection, and operation log as a new
///   `TransferableUndoable<MutableStringBuffer>`.
/// - ``sendableSnapshot()`` produces a ``SendableRopeBuffer`` that can cross actor boundaries.
/// - `represent(_:)` restores state from another `TransferableUndoable` or a ``SendableRopeBuffer``.
///
/// ## System Undo Integration
///
/// Call ``enableSystemUndoIntegration()`` to obtain an `UndoManager` that bridges to this buffer's
/// ``OperationLog``, enabling AppKit undo menu items and the responder chain.
@MainActor
public final class TransferableUndoable<Base>: @MainActor Buffer where Base: Buffer, Base.Range == NSRange, Base.Content == String {
    public typealias Range = NSRange
    public typealias Content = String

    let base: Base
    public internal(set) var log: OperationLog
    private var puppetUndoManager: PuppetUndoManager?

    public init(_ base: Base) {
        self.base = base
        self.log = OperationLog()
    }

    init(_ base: Base, log: OperationLog) {
        self.base = base
        self.log = log
    }

    public var content: String { base.content }
    public var range: NSRange { base.range }
    public var selectedRange: NSRange {
        get { base.selectedRange }
        set { base.selectedRange = newValue }
    }

    public func content(in subrange: NSRange) throws(BufferAccessFailure) -> String {
        try base.content(in: subrange)
    }

    public func unsafeCharacter(at location: Int) -> String {
        base.unsafeCharacter(at: location)
    }

    public func insert(_ content: String, at location: Int) throws(BufferAccessFailure) {
        try prepareEdit(NSRange(location: location, length: 0))
        let needsAutoGroup = !log.isGrouping
        if needsAutoGroup {
            log.beginUndoGroup(selectionBefore: base.selectedRange)
        }
        defer {
            if needsAutoGroup { log.finishEdit(selectionAfter: base.selectedRange) }
        }
        try base.insert(content, at: location)
        record(BufferOperation(kind: .insert(content: content, at: location)))
    }

    public func delete(in deletedRange: NSRange) throws(BufferAccessFailure) {
        try prepareEdit(deletedRange)
        let needsAutoGroup = !log.isGrouping
        if needsAutoGroup {
            log.beginUndoGroup(selectionBefore: base.selectedRange)
        }
        defer {
            if needsAutoGroup { log.finishEdit(selectionAfter: base.selectedRange) }
        }
        let oldContent = try base.contentForUndo(in: deletedRange)
        try base.delete(in: deletedRange)
        record(BufferOperation(kind: .delete(range: deletedRange, deletedContent: oldContent)))
    }

    public func replace(range replacementRange: NSRange, with content: String) throws(BufferAccessFailure) {
        try prepareEdit(replacementRange)
        let needsAutoGroup = !log.isGrouping
        if needsAutoGroup {
            log.beginUndoGroup(selectionBefore: base.selectedRange)
        }
        defer {
            if needsAutoGroup { log.finishEdit(selectionAfter: base.selectedRange) }
        }
        let oldContent = try base.contentForUndo(in: replacementRange)
        try base.replace(range: replacementRange, with: content)
        record(BufferOperation(kind: .replace(range: replacementRange, oldContent: oldContent, newContent: content)))
    }

    // The text on either side of the current scope is still untouched.
    // Track the suffix length because direct edits can move the right edge.
    private final class Scope {
        var original: String
        var directSpans: [DirectSpan] = []
        var start: Int
        var suffix: Int

        init(original: String, start: Int, suffix: Int) {
            self.original = original
            self.start = start
            self.suffix = suffix
        }
    }
    private var scope: Scope?

    private func prepareEdit(_ range: NSRange) throws(BufferAccessFailure) {
        try base.validateBeforeCapture(range)
        guard let scope else { return }
        try recordDirectChanges(in: scope)
        if range.location < scope.start {
            let prefix = NSRange(location: range.location, length: scope.start - range.location)
            scope.original = try base.contentForUndo(in: prefix) + scope.original
            scope.start = range.location
        }
        let end = base.range.length - scope.suffix
        if range.endLocation > end {
            let extra = NSRange(location: end, length: range.endLocation - end)
            scope.original += try base.contentForUndo(in: extra)
            scope.suffix -= extra.length
        }
    }

    // The full scope can grow to include distant wrapper writes. Keep the
    // announced span separate so replay never replaces the gap as plain text.
    private struct DirectSpan {
        var start: Int
        var suffix: Int
        var text: String

        mutating func apply(_ edit: BufferOperation) {
            let (location, old, new) = edit.replacement
            let end = location + old.utf16.count
            let directEnd = start + text.utf16.count
            let delta = new.utf16.count - old.utf16.count
            if end <= start {
                start += delta
            } else if location >= directEnd {
                suffix += delta
            } else {
                // A replacement across a boundary absorbs the overlapping
                // part of this span, leaving the opposite edge anchored.
                let overlap = NSRange(location: max(0, location - start),
                                      length: min(end, directEnd) - max(location, start))
                text = (text as NSString).replacingCharacters(in: overlap, with: new)
                start = min(start, location)
                suffix -= max(0, end - directEnd)
            }
        }
    }

    private func record(_ edit: BufferOperation) {
        log.record(edit)
        guard let scope else { return }
        for index in scope.directSpans.indices {
            scope.directSpans[index].apply(edit)
        }
    }

    private func recordDirectChanges(in scope: Scope) throws(BufferAccessFailure) {
        guard var direct = scope.directSpans.popLast() else { return }
        defer { scope.directSpans.append(direct) }
        let live = NSRange(location: direct.start, length: base.range.length - direct.start - direct.suffix)
        let current = try base.contentForUndo(in: live)
        guard !direct.text.utf8.elementsEqual(current.utf8) else { return }
        let old = NSRange(location: direct.start, length: direct.text.utf16.count)
        record(BufferOperation(kind: .replace(range: old, oldContent: direct.text, newContent: current)))
        direct.text = current
    }

    private func modify<T>(in scope: Scope, range: NSRange, _ block: () -> T) throws(BufferAccessFailure) -> T {
        #if os(macOS)
        if base is NSTextViewBuffer {
            let text = try base.contentForUndo(in: range)
            scope.directSpans.append(DirectSpan(start: range.location, suffix: base.range.length - range.endLocation, text: text))
            defer { scope.directSpans.removeLast() }
            let result = try base.modifying(affectedRange: range, block)
            try recordDirectChanges(in: scope)
            return result
        }
        #endif
        return try base.modifying(affectedRange: range, block)
    }

    /// Treats `block` as a single undoable action group. Without a text change it leaves the history alone.
    ///
    /// Keep direct writes to the base within the announced `affectedRange`.
    /// For edits outside it, use only this wrapper so each edit can be replayed.
    public func modifying<T>(affectedRange: NSRange, _ block: () -> T) throws(BufferAccessFailure) -> T {
        try prepareEdit(affectedRange)
        if let scope { return try modify(in: scope, range: affectedRange, block) }
        let needsAutoGroup = !log.isGrouping
        if needsAutoGroup {
            log.beginUndoGroup(selectionBefore: base.selectedRange)
        }
        defer {
            if needsAutoGroup { log.finishEdit(selectionAfter: base.selectedRange) }
        }
        let capture = Scope(original: try base.contentForUndo(in: affectedRange),
                            start: affectedRange.location, suffix: base.range.length - affectedRange.endLocation)
        let recordedBefore = log.openOperationCount
        scope = capture
        defer { scope = nil }
        let result = try modify(in: capture, range: affectedRange, block)
        let before = NSRange(location: capture.start, length: capture.original.utf16.count)
        let after = NSRange(location: capture.start, length: base.range.length - capture.suffix - capture.start)
        let newContent = try base.contentForUndo(in: after)
        let change = BufferOperation(kind: .replace(range: before, oldContent: capture.original, newContent: newContent))
        // Preserve the smaller operations when they explain the entire
        // change. Replacing the whole span would strip untouched attributes.
        if change.changesText, log.matches(change, from: recordedBefore) { return result }
        log.discardOpenOperations(from: recordedBefore)
        if change.changesText { log.record(change) }
        return result
    }
}

extension TransferableUndoable {
    public func undoGrouping<T>(actionName: String? = nil, _ block: () throws -> T) rethrows -> T {
        log.beginUndoGroup(selectionBefore: base.selectedRange, actionName: actionName)
        do {
            let result = try block()
            log.endUndoGroup(selectionAfter: base.selectedRange)
            return result
        } catch {
            log.finishEdit(selectionAfter: base.selectedRange)
            throw error
        }
    }
}

extension TransferableUndoable {
    public var canUndo: Bool { log.canUndo }
    public var canRedo: Bool { log.canRedo }

    public func undo() {
        _ = log.undo(on: base)
    }

    public func redo() {
        _ = log.redo(on: base)
    }
}

extension TransferableUndoable {
    public func enableSystemUndoIntegration() -> UndoManager {
        if let existing = puppetUndoManager { return existing }
        let puppet = PuppetUndoManager(owner: self)
        puppetUndoManager = puppet
        return puppet
    }
}

extension TransferableUndoable: PuppetUndoManagerDelegate {
    func puppetUndo() { undo() }
    func puppetRedo() { redo() }
    var puppetCanUndo: Bool { log.canUndo }
    var puppetCanRedo: Bool { log.canRedo }
    var puppetUndoActionName: String { log.undoActionName ?? "" }
    var puppetRedoActionName: String { log.redoActionName ?? "" }
}

extension TransferableUndoable: @MainActor TextAnalysisCapable where Base: TextAnalysisCapable {
    public func lineRange(for searchRange: NSRange) throws(BufferAccessFailure) -> NSRange {
        try base.lineRange(for: searchRange)
    }
}

extension TransferableUndoable {
    public func snapshot() -> TransferableUndoable<MutableStringBuffer> {
        return TransferableUndoable<MutableStringBuffer>(
            MutableStringBuffer(copying: base),
            log: log
        )
    }
}

extension TransferableUndoable {
    public func represent<Source: Buffer>(_ source: TransferableUndoable<Source>) where Source.Range == NSRange, Source.Content == String {
        precondition(!log.isGrouping, "represent(_:) called while an undo group is open")
        do {
            try base.replace(range: base.range, with: source.content)
        } catch {
            preconditionFailure("TransferableUndoable invariant violated: represent(_:) failed to replace buffer content — \(error)")
        }
        base.selectedRange = source.selectedRange
        log = source.log
    }
}

extension TransferableUndoable {
    public func sendableSnapshot() -> SendableRopeBuffer {
        var srb: SendableRopeBuffer
        if let ropeBase = base as? RopeBuffer {
            srb = SendableRopeBuffer()
            srb.rope = ropeBase.rope
            srb.selectedRange = ropeBase.selectedRange
        } else {
            srb = SendableRopeBuffer(base.content)
            srb.selectedRange = base.selectedRange
        }
        srb.log = log
        return srb
    }

    public func represent(_ snapshot: SendableRopeBuffer) {
        precondition(!log.isGrouping, "represent(_:) called while an undo group is open")
        do {
            try base.replace(range: base.range, with: snapshot.content)
        } catch {
            preconditionFailure("TransferableUndoable invariant violated: represent(_:) failed to replace buffer content — \(error)")
        }
        base.selectedRange = snapshot.selectedRange
        log = snapshot.log
    }
}
