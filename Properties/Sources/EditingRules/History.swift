import TextBuffer

/// A common interface for checking both history implementations.
@MainActor
protocol History: CharacterEditing {
    var hasUndo: Bool { get }
    var hasRedo: Bool { get }
    mutating func rewind()
    mutating func replay()
}

extension SendableRopeBuffer: History {
    var hasUndo: Bool { canUndo }
    var hasRedo: Bool { canRedo }
    mutating func rewind() { undo() }
    mutating func replay() { redo() }
}

extension TransferableUndoable: @MainActor History where Base: CharacterEditingStorage {
    var hasUndo: Bool { canUndo }
    var hasRedo: Bool { canRedo }
    func rewind() { undo() }
    func replay() { redo() }
}

extension Undoable: @MainActor History where Base: CharacterEditingStorage {
    var hasUndo: Bool { undoManager!.canUndo }
    var hasRedo: Bool { undoManager!.canRedo }
    func rewind() { undo() }
    func replay() { redo() }
}

@MainActor
func editors(_ text: String) -> [any History] {
    [SendableRopeBuffer(text),
     TransferableUndoable(RopeBuffer(text)), TransferableUndoable(MutableStringBuffer(text)),
     Undoable(RopeBuffer(text)), Undoable(MutableStringBuffer(text))]
}
