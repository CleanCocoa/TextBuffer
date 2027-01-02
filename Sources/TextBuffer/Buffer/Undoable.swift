//  Copyright © 2024 Christian Tietze. All rights reserved. Distributed under the MIT License.

import Foundation

/// Decorator of any ``Buffer`` to add undo/redo functionality through Foundation's `UndoManager`.
///
/// ## How Undo Grouping Works
///
/// All direct mutations are wrapped in `beginUndoGrouping()`/`endUndoGrouping()` calls, so any deletion's and insertion's inverse action is added to the undo stack.
///
/// To group multiple buffer mutations in a single undo group, e.g. to delete parts of text in multiple places as one action, you can use the ``undoGrouping(actionName:undoingSelectionChanges:_:)`` function directly.
///
/// ## Caveats and Pitfalls
///
/// You need to make sure that the ``Undoable`` instance stays in memory (there's at least 1 strong reference) for undoing to work, especially if you register with the "global" undo manager of the current window.
///
/// Conversely, you can't treat ``Undoable`` instances as lightweight wrappers that you throw away after use. That would effectively remove all undoable actions.
///
/// **Reason:** ``Undoable`` removes all undo groups from its ``undoManager`` upon deinitialization. If you've ever worked with the block-based `UndoManager.registerUndo(withTarget:handler:)`, you know that the `target` parameter is not retained. It's an unowned reference. We can't keep the undoable action on the undo stack when the target, your ``Undoable`` buffer, is gone. It cleans up after itself to avoid crashes.
///
/// ## Example
///
/// It's up to you and your requirements if you want hold on to the original, non-undoable buffer, or wrap it in ``Undoable`` and then the resulting object instead.
///
/// This example demonstrates how a regular buffer is decorated with undo support and how the original is still perfectly usable:
///
/// ```swift
/// let buffer: Buffer = MutableStringBuffer("")
/// print(buffer) // => ""
///
/// let undoable = Undoable(buffer)
///
/// // Combine changes into one operation:
/// undoable.undoGrouping {
///     undoable.insert("World", at: 0)
///     undoable.insert("Hello, ", at: 0)
/// }
/// print(buffer) // => "Hello, World"
///
/// undoable.undo()
/// print(buffer) // => ""
///
/// undoable.redo()
/// print(buffer) // => "Hello, World"
/// ```
@MainActor
public final class Undoable<Base>: @MainActor Buffer where Base: Buffer, Base.Range == NSRange {
    public typealias Range = NSRange
    public typealias Content = Base.Content

    let base: Base
    var phase: Phase = .idle

    private func prepareEdit(_ range: NSRange) throws(BufferAccessFailure) -> Recording? {
        try base.validateBeforeCapture(range)
        switch phase {
        case .idle, .observingStorage: return nil
        case .recording(let history): return history
        case .replaying: throw .modificationForbidden(in: range)
        }
    }

    public var content: Base.Content { base.content }
    public var range: Base.Range { base.range }
    public var selectedRange: Base.Range {
        get { base.selectedRange }
        set {
            guard isRestoringSelection else {
                base.selectedRange = newValue
                return
            }
            guard let undoManager
            else { preconditionFailure("Undoable buffer used without UndoManager") }

            let oldSelection = base.selectedRange
            base.selectedRange = newValue

            undoManager.beginUndoGrouping()
            undoManager.registerUndo(withTarget: self) { undoableBuffer in
                undoableBuffer.withSelectionRestoration(true) {
                    undoableBuffer.selectedRange = oldSelection
                }
            }
            undoManager.endUndoGrouping()
        }
    }

    /// Whether inverse of `select(_:)` commands should also be added to the undo stack.
    @usableFromInline
    var isRestoringSelection: Bool = false

    /// Lazy `UndoManager` access. Required to support `NSTextView`'s default behavior of not shipping with its own `UndoManager`, but delegating to the window or document.
    @usableFromInline
    let getUndoManager: () -> UndoManager?

    /// Undo manager used by the buffer.
    ///
    /// By default, this is lazily evaluated to support using the `NSTextView`/`UITextView` behavior of bubbling up undo manager access up the responder chain until their window is reached. Misconfigured text views may ultimately return `nil` here.
    ///
    /// To guarantee that an undo manager is used to track changes to the buffer, use ``init(_:undoManager:)`` and supply an `UndoManager` instance (or use the default instance).
    @inlinable @inline(__always)
    public var undoManager: UndoManager? { getUndoManager() }

    @usableFromInline
    required init(
        _ base: Base,
        getUndoManager: @escaping () -> UndoManager?
    ) {
        self.base = base
        self.getUndoManager = getUndoManager
    }

    /// Wraps `base` to support automatic undo/redo of buffer mutations using `undoManager`.
    ///
    /// > Warning: Nesting `Undoable<Undoable<Undoable<...>>>` is technically possible, but undefined.
    ///
    /// - Parameters:
    ///   - base: Buffer to add undo support for.
    ///   - undoManager: Undo manager to use for undo grouping. By default uses a new `UndoManager` instance per buffer that disables `groupsByEvent` to manually control event grouping instead of automatically grouping operations per `RunLoop` iteration.
    @inlinable
    public convenience init(
        _ base: Base,
        undoManager: UndoManager
    ) {
        self.init(base) {
            return undoManager
        }
    }

    @inlinable
    public convenience init(_ base: Base) {
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        self.init(base, undoManager: undoManager)
    }

    // NB: Cannot use `isolated deinit` here. When a @MainActor class with
    // `isolated deinit` is deallocated without a running RunLoop (e.g. in
    // XCTest's command-line runner), the Swift 6.2 runtime tries to hop to
    // the MainActor for deinit execution and aborts (signal 6) when no
    // RunLoop services the hop. `MainActor.assumeIsolated` asserts main-thread
    // execution without requiring the actor hop mechanism.
    deinit {
        MainActor.assumeIsolated {
            undoManager?.removeAllActions(withTarget: self)
        }
    }

    public func content(in range: NSRange) throws(BufferAccessFailure) -> Base.Content {
        return try base.content(in: range)
    }

    public func unsafeCharacter(at location: Location) -> Base.Content {
        return base.unsafeCharacter(at: location)
    }

    public func delete(in deletedRange: Base.Range) throws(BufferAccessFailure) {
        let recording = try prepareEdit(deletedRange)
        guard let undoManager
        else { preconditionFailure("Undoable buffer used without UndoManager") }

        let oldContent = try base.contentForUndo(in: deletedRange)
        let oldSelection = self.isRestoringSelection ? base.selectedRange : nil

        if let recording {
            return try recording.apply(.insert(oldContent, at: deletedRange.location), to: base) { () throws(BufferAccessFailure) in
                try base.delete(in: deletedRange)
            }
        }
        try base.delete(in: deletedRange)

        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { undoableBuffer in
            try? undoableBuffer.insert(oldContent, at: deletedRange.location)
            if let oldSelection {
                undoableBuffer.withSelectionRestoration(true) {
                    undoableBuffer.select(oldSelection)
                }
            }
        }
        undoManager.endUndoGrouping()
    }

    public func replace(range replacementRange: Base.Range, with content: Base.Content) throws(BufferAccessFailure) {
        let recording = try prepareEdit(replacementRange)
        guard let undoManager
        else { preconditionFailure("Undoable buffer used without UndoManager") }

        let oldContent = try base.contentForUndo(in: replacementRange)
        let oldSelection = self.isRestoringSelection ? base.selectedRange : nil

        let newRange = NSRange(location: replacementRange.location, length: content.length)
        if let recording {
            return try recording.apply(.replace(newRange, oldContent), to: base) { () throws(BufferAccessFailure) in
                try base.replace(range: replacementRange, with: content)
            }
        }
        try base.replace(range: replacementRange, with: content)

        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { undoableBuffer in
            try? undoableBuffer.replace(range: newRange, with: oldContent)
            if let oldSelection {
                undoableBuffer.withSelectionRestoration(true) {
                    undoableBuffer.select(oldSelection)
                }
            }
        }
        undoManager.endUndoGrouping()
    }

    public func insert(_ content: Base.Content, at location: Base.Location) throws(BufferAccessFailure) {
        let recording = try prepareEdit(NSRange(location: location, length: 0))
        guard let undoManager
        else { preconditionFailure("Undoable buffer used without UndoManager") }

        let oldSelection = self.isRestoringSelection ? base.selectedRange : nil

        let newRange = NSRange(location: location, length: content.length)
        if let recording {
            return try recording.apply(.delete(newRange), to: base) { () throws(BufferAccessFailure) in
                try base.insert(content, at: location)
            }
        }
        try base.insert(content, at: location)

        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { undoableBuffer in
            try? undoableBuffer.delete(in: newRange)
            if let oldSelection {
                undoableBuffer.withSelectionRestoration(true) {
                    undoableBuffer.select(oldSelection)
                }
            }
        }
        undoManager.endUndoGrouping()
    }

    /// Wrapping changes inside `block` in a modification request to bundle updates.
    ///
    /// Treats `block` as a single undoable action group. See ``undoGrouping(actionName:undoingSelectionChanges:_:)``
    /// If the text view records its own undo, use its manager here too or disable
    /// native undo. Two independent histories cannot safely replay the same edit.
    /// Only edits through this buffer can be undone, not those `block` makes directly in the base buffer.
    ///
    /// - Throws: ``BufferAccessFailure`` if changes to `affectedRange` are not permitted.
    public func modifying<T>(affectedRange: NSRange, _ block: () -> T) throws(BufferAccessFailure) -> T {
        _ = try prepareEdit(affectedRange)
        guard let undoManager else {
            assertionFailure("Undoable buffer used without UndoManager")
            return try base.modifying(affectedRange: affectedRange, block)
        }
        #if os(macOS)
        if let view = (base as? NSTextViewBuffer)?.textView, view.allowsUndo,
           let native = view.undoManager, native !== undoManager, native.isUndoRegistrationEnabled {
            throw BufferAccessFailure.modificationForbidden(in: affectedRange)
        }
        #endif
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        return try base.modifying(affectedRange: affectedRange, block)
    }
}

extension Undoable: @MainActor TextAnalysisCapable where Base: TextAnalysisCapable, Base.Content == String {
    public func lineRange(for searchRange: NSRange) throws(BufferAccessFailure) -> NSRange {
        return try base.lineRange(for: searchRange)
    }
}

// MARK: - Undo/Redo

extension Undoable {
    /// Treat `block` as a single undoable action group.
    ///
    /// Wraps the execution of `block` in `UndoManager`  `beginUndoGrouping()`/`endUndoGrouping()` calls to achieve the grouping.
    ///
    /// - Parameters:
    ///   - undoingSelectionChanges: Whether inverse of `select(_:)` commands should also be added to the undo stack during execution of `block`. By default, that's not what users expect on the undo stack as they move the insertion point around. For complex buffer modifications, restoring the original context including the selection is desirable, though.
    ///   - actionName: User-facing action name to set. Can be shown in the Undo/Redo main menu items. `nil` doesn't set any and preserves action names set elsewhere (default).
    ///   - block: Actions to run inside an undo group.
    @inlinable
    public func undoGrouping<T>(
        actionName: String? = nil,
        undoingSelectionChanges: Bool = false,
        _ block: () throws -> T
    ) rethrows -> T {
        guard let undoManager else {
            assertionFailure("Undoable buffer used without UndoManager")
            return try block()
        }

        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        if let actionName {
            undoManager.setActionName(actionName)
        }

        return try withSelectionRestoration(undoingSelectionChanges) {
            return try block()
        }
    }

    /// Run` block` with `isRestoringSelection` enabled or disabled, depending on `isEnabled`.
    public func withSelectionRestoration<T>(
        _ isEnabled: Bool,
        _ block: () throws -> T
    ) rethrows -> T {
        let oldSelectionRestoration = self.isRestoringSelection
        self.isRestoringSelection = isEnabled
        defer { self.isRestoringSelection = oldSelectionRestoration }
        return try block()
    }

    public func undo() {
        guard case .idle = phase else { return }
        assert(undoManager != nil,
               "Undoable buffer used without UndoManager")
        undoManager?.undoNestedGroup()
    }

    public func redo() {
        guard case .idle = phase else { return }
        assert(undoManager != nil,
               "Undoable buffer used without UndoManager")
        undoManager?.redo()
    }
}

extension Buffer where Range == NSRange {
    /// Public reads expand to composed sequences. Replay must insert only
    /// what was removed, even for an edit of one combining mark.
    func contentForUndo(in span: NSRange) throws(BufferAccessFailure) -> Content {
        let expanded = try content(in: span)
        guard expanded.length != span.length, Content.self == String.self else { return expanded }
        if let buffer = self as? RopeBuffer {
            return buffer.rope.content(in: span.location..<span.endLocation) as! Content
        }
        let source = content as! String
        return (source as NSString).substring(with: span) as! Content
    }
}
