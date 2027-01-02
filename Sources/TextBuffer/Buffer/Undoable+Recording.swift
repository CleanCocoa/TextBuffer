import Foundation
#if os(macOS)
import AppKit
#endif

extension Undoable {
    @MainActor
    final class Recording {
        var edits: [Inverse] = []
        private var checkpoint: Content?

        // Client buffers may call back into the wrapper before or after their
        // own write. At each handoff, capture any write already visible.
        func begin(in base: Base) -> Int {
            reconcile(base)
            return edits.count
        }

        func finish(_ edit: Inverse, in base: Base, since start: Int) {
            if edits.count == start {
                edits.append(edit)
                if checkpoint != nil { checkpoint = base.content }
            } else {
                // A nested edit already accounted for part of this call.
                reconcile(base)
            }
        }

        func reconcile(_ base: Base) {
            guard Content.self == String.self else { return }
            let current = base.content
            if let previous = checkpoint {
                if let before = previous as? String, let after = current as? String,
                   before.utf8.elementsEqual(after.utf8) { return }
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
    /// Registration pauses on that manager, so finish the batch before
    /// starting another one or editing a different target. Custom buffers
    /// must accept the inverse of each successful mutation.
    ///
    /// For NSTextViewBuffer, finish input composition first and use the same
    /// manager as the view when native undo is enabled. Processed storage
    /// edits include formatting and attachments. A surrounding editing group
    /// can delay notifications, so keep its boundaries outside this call.
    public func recordingChanges<T>(_ body: () throws -> T) throws -> T {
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
        if let view = (base as? NSTextViewBuffer)?.textView {
            guard !view.hasMarkedText(), let storage = view.textStorage,
                  !view.allowsUndo || view.undoManager?.isUndoRegistrationEnabled != true else {
                throw BufferAccessFailure.modificationForbidden(in: range)
            }
            // Only the shared manager is paused. Capture the actual processed
            // edits instead of also logging the wrapper's plain text inverses.
            let observer = TextStorageHistory(storage: storage) { span, text in
                history.edits.append(.attributed(span, text))
            }
            return try observer.capture(body)
        }
        #endif
        recording = history
        history.reconcile(base)
        defer {
            history.reconcile(base)
            recording = nil
        }
        return try body()
    }

    private func replay(_ edits: [Inverse], selection: NSRange) throws -> [Inverse] {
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
