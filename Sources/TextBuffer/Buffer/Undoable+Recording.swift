import Foundation

extension Undoable {
    final class Recording {
        var edits: [Inverse] = []
    }

    enum Inverse {
        case insert(Content, at: Int)
        case delete(NSRange)
        case replace(NSRange, Content)
    }

    /// Record synchronous edits through this wrapper as one undo step.
    /// On error restore text and selection without discarding earlier Redo.
    ///
    /// Keep a dedicated, enabled undo manager for the duration of the call.
    /// Registration pauses on that manager, so finish the batch before
    /// starting another one or editing a different target. Custom buffers
    /// must accept the inverse of each successful mutation.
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
        recording = history
        defer { recording = nil }
        return try body()
    }

    private func replay(_ edits: [Inverse], selection: NSRange) throws -> [Inverse] {
        var opposite: [Inverse] = []
        for edit in edits.reversed() {
            switch edit {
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
