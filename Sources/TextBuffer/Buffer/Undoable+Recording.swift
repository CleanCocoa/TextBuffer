import Foundation
#if os(macOS)
import AppKit
#endif

extension Undoable {
    enum Phase {
        case idle
        case recording(Recording)
        case observingStorage
        case replaying
    }

    @MainActor
    final class Recording {
        var edits: [Inverse] = []
        private var checkpoint: Content?

        func apply(_ inverse: Inverse, to base: Base,
                   _ change: () throws(BufferAccessFailure) -> Void) throws(BufferAccessFailure) {
            reconcile(base)
            // Clients notify after writing but before returning. Reserve the
            // inverse first, even if a replacement leaves the text unchanged.
            let index = edits.count
            edits.append(inverse)
            checkpoint = nil
            defer { if Content.self == String.self { checkpoint = base.content } }
            do {
                try change()
            } catch {
                edits.remove(at: index)
                throw error
            }
        }

        // Preserve unannounced changes between calls through this wrapper.
        func reconcile(_ base: Base) {
            guard Content.self == String.self else { return }
            let current = base.content
            if let previous = checkpoint, let before = previous as? String,
               let after = current as? String, !before.utf8.elementsEqual(after.utf8) {
                edits.append(.replace(base.range, previous))
            }
            checkpoint = current
        }
    }

    enum Inverse {
        case insert(Content, at: Int)
        case delete(NSRange)
        case replace(NSRange, Content)
        #if os(macOS)
        case attributed(NSRange, NSAttributedString)
        #endif
    }

    /// Record synchronous edits through this wrapper as one undo step.
    /// On error restore text and selection without discarding earlier Redo.
    ///
    /// Keep a dedicated, enabled undo manager for the duration of the call.
    /// Nested recording throws before running its body. While recording or
    /// replaying, this wrapper ignores undo() and redo(). Do not drive the
    /// manager directly until the operation returns.
    /// Registration pauses on that manager, so finish the batch before
    /// starting another one or editing a different target. Custom buffers
    /// must accept the inverse of each successful mutation. Notify observers
    /// after a successful write. During rollback, Undo and Redo, callbacks
    /// must handle refusal of new writes through this wrapper.
    ///
    /// For NSTextViewBuffer, finish input composition first and use the same
    /// manager as the view when native undo is enabled. Processed storage
    /// edits include formatting and attachments. During recording, modifying
    /// finishes each storage mutation before publishing the caret to delegates.
    /// A surrounding editing group can delay notifications. Keep its
    /// boundaries outside this call.
    public func recordingChanges<T>(_ body: () throws -> T) throws -> T {
        #if os(macOS)
        if let adapter = base as? NSTextViewBuffer {
            let view = adapter.textView
            guard view.textStorage != nil else {
                throw BufferAccessFailure.modificationForbidden(in: NSRange(location: 0, length: 0))
            }
            guard !adapter.isRecordingChanges, !view.hasMarkedText() else {
                throw BufferAccessFailure.modificationForbidden(in: range)
            }
        }
        #endif
        guard let manager = undoManager, manager.isUndoRegistrationEnabled else {
            throw BufferAccessFailure.modificationForbidden(in: range)
        }
        let original = selectedRange
        let history = Recording()
        let value = try manager.withoutRegistration {
            do {
                return try capture(history, body)
            } catch {
                _ = try replay(history.edits, selection: original)
                throw error
            }
        }
        if !history.edits.isEmpty || original != selectedRange {
            register(history.edits, on: manager, restoring: original, returningTo: selectedRange)
        }
        return value
    }

    private func capture<T>(_ history: Recording, _ body: () throws -> T) throws -> T {
        #if os(macOS)
        if let adapter = base as? NSTextViewBuffer {
            let view = adapter.textView
            guard let storage = view.textStorage,
                  !view.allowsUndo || view.undoManager?.isUndoRegistrationEnabled != true else {
                throw BufferAccessFailure.modificationForbidden(in: range)
            }
            // Only the shared manager is paused. Capture the actual processed
            // edits instead of also logging the wrapper's plain text inverses.
            let observer = TextStorageHistory(storage: storage) { span, text in
                history.edits.append(.attributed(span, text))
            }
            phase = .observingStorage
            adapter.isRecordingChanges = true
            defer {
                adapter.isRecordingChanges = false
                phase = .idle
            }
            return try observer.capture(body)
        }
        #endif
        phase = .recording(history)
        history.reconcile(base)
        defer {
            history.reconcile(base)
            phase = .idle
        }
        return try body()
    }

    private func replay(_ edits: [Inverse], selection: NSRange) throws -> [Inverse] {
        phase = .replaying
        defer { phase = .idle }
        var opposite: [Inverse] = []
        for edit in edits.reversed() {
            switch edit {
            #if os(macOS)
            case let .attributed(range, text):
                guard let storage = (base as? NSTextViewBuffer)?.textView.textStorage else {
                    throw BufferAccessFailure.modificationForbidden(in: range)
                }
                let old = storage.attributedSubstring(from: range)
                storage.replaceCharacters(in: range, with: text)
                opposite.append(.attributed(NSRange(location: range.location, length: text.length), old))
            #endif
            case let .insert(text, location):
                try base.insert(text, at: location)
                opposite.append(.delete(NSRange(location: location, length: text.length)))
            case let .delete(range):
                let old = try base.contentForUndo(in: range)
                try base.delete(in: range)
                opposite.append(.insert(old, at: range.location))
            case let .replace(range, text):
                let old = try base.contentForUndo(in: range)
                try base.replace(range: range, with: text)
                opposite.append(.replace(NSRange(location: range.location, length: text.length), old))
            }
        }
        base.selectedRange = selection
        return opposite
    }

    private func register(_ edits: [Inverse], on manager: UndoManager,
                          restoring original: NSRange, returningTo final: NSRange) {
        manager.beginUndoGrouping()
        defer { manager.endUndoGrouping() }
        manager.registerUndo(withTarget: self) { buffer in
            guard let manager = buffer.undoManager else { return }
            do {
                let opposite = try manager.withoutRegistration {
                    try buffer.replay(edits, selection: original)
                }
                buffer.register(opposite, on: manager, restoring: final, returningTo: original)
            } catch {
                assertionFailure("Cannot replay recorded edit: \(error)")
            }
        }
    }
}

private extension UndoManager {
    func withoutRegistration<T>(_ body: () throws -> T) rethrows -> T {
        disableUndoRegistration()
        defer { enableUndoRegistration() }
        return try body()
    }
}
