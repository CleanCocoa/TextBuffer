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
        try base.validateBeforeCapture(NSRange(location: location, length: 0))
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
        try base.validateBeforeCapture(deletedRange)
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
        try base.validateBeforeCapture(replacementRange)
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

    // A block can write directly to the base, so its recorded operations
    // alone cannot tell us how far the right edge has moved.
    private struct Scope {
        let start: Int
        let trailingLength: Int
        var escaped = false
    }
    private var scopes: [Scope] = []

    private func record(_ operation: BufferOperation) {
        log.record(operation)
        guard !scopes.isEmpty, operation.changesText else { return }
        let written: NSRange
        switch operation.kind {
        case .insert(let text, let location):
            written = NSRange(location: location, length: text.utf16.count)
        case .delete(let range, _):
            written = NSRange(location: range.location, length: 0)
        case .replace(let range, _, let text):
            written = NSRange(location: range.location, length: text.utf16.count)
        }
        for i in scopes.indices {
            if written.location < scopes[i].start || written.endLocation > base.range.length - scopes[i].trailingLength {
                scopes[i].escaped = true
            }
        }
    }

    /// Treats `block` as a single undoable action group. Without a text change it leaves the history alone.
    ///
    /// If writing directly to the base, keep all changes within `affectedRange`.
    /// For edits outside it, use only this wrapper so each edit can be replayed.
    public func modifying<T>(affectedRange: NSRange, _ block: () -> T) throws(BufferAccessFailure) -> T {
        try base.validateBeforeCapture(affectedRange)
        let needsAutoGroup = !log.isGrouping
        if needsAutoGroup {
            log.beginUndoGroup(selectionBefore: base.selectedRange)
        }
        defer {
            if needsAutoGroup { log.finishEdit(selectionAfter: base.selectedRange) }
        }
        let oldContent = try base.contentForUndo(in: affectedRange)
        let oldLength = base.range.length
        let recordedBefore = log.openOperationCount
        scopes.append(Scope(start: affectedRange.location, trailingLength: oldLength - affectedRange.endLocation))
        defer { scopes.removeLast() }
        let result = try base.modifying(affectedRange: affectedRange, block)
        // An out-of-scope edit requires the original operations. Otherwise
        // the range captures both direct and wrapped edits exactly once.
        guard scopes.last?.escaped == false else { return result }
        log.discardOpenOperations(from: recordedBefore)
        let newLength = base.range.length
        let lengthDelta = newLength - oldLength
        let newAffectedLength = affectedRange.length + lengthDelta
        let newContent: String
        do {
            newContent = try base.contentForUndo(in: NSRange(location: affectedRange.location, length: newAffectedLength))
        } catch {
            preconditionFailure("TransferableUndoable invariant violated: failed to read back modified range — \(error)")
        }
        let change = BufferOperation(kind: .replace(range: affectedRange, oldContent: oldContent, newContent: newContent))
        if change.changesText { record(change) }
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
