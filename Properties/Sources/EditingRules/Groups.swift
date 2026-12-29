import Foundation
import TextBuffer

private enum Interrupted: Error { case afterEdits }

/// Make the inner group throw after completing real commands. Neither owner
/// may lose them or leave a group open. Always append at a Character boundary.
@MainActor
public func groupsAndTransfer(_ input: [UInt8]) throws {
    let alphabet = ["a", "🎉", "e\u{301}", "🇩", "🇪", "\u{301}", "\u{200D}", "👩", "💻", "\r", "\n"]
    let pieces = input.map { alphabet[Int($0) % alphabet.count] }
    let initial = "x"
    let final = initial + "!" + pieces.joined()

    func verify(_ value: some History) throws {
        var editor = value
        func matches(_ text: String, undo: Bool) throws {
            guard editor.content.utf16.elementsEqual(text.utf16),
                  editor.selectedRange == NSRange(location: text.utf16.count, length: 0),
                  editor.hasUndo == undo, editor.hasRedo != undo else {
                throw RuleFailure("\(type(of: value)) group expected \(Array(text.utf16)) at end, undo \(undo)")
            }
        }
        try matches(final, undo: true)
        try editor.moveBackward()
        editor.rewind()
        try matches(initial, undo: false)
        try editor.moveBackward()
        editor.replay()
        try matches(final, undo: true)
    }

    let interrupted = input.first?.isMultiple(of: 2) == true
    func checkInterruption(_ work: () throws -> Void) throws {
        do {
            try work()
            if interrupted { throw RuleFailure("group swallowed the error") }
        } catch Interrupted.afterEdits where interrupted {}
    }

    func append(_ editor: inout some CharacterEditing) throws {
        for text in pieces { try editor.replaceSelection(with: text) }
        if interrupted { throw Interrupted.afterEdits }
    }

    var value = SendableRopeBuffer(initial)
    value.insertionLocation = 1
    try checkInterruption {
        try value.undoGrouping { outer in
            try outer.replaceSelection(with: "!")
            try outer.undoGrouping { try append(&$0) }
        }
    }
    try verify(value)

    func check<B: CharacterEditingStorage>(_ base: B) throws {
        let log = TransferableUndoable(base)
        log.insertionLocation = 1
        try checkInterruption {
            try log.undoGrouping {
                try log.replaceSelection(with: "!")
                try log.undoGrouping {
                    var editor = log
                    try append(&editor)
                }
            }
        }
        try verify(log)
        try verify(log.sendableSnapshot())
        log.undo()
        try log.moveBackward()
        let receiver = TransferableUndoable(RopeBuffer())
        receiver.represent(log.sendableSnapshot())
        guard receiver.content.utf16.elementsEqual(initial.utf16),
              receiver.selectedRange == NSRange(location: 0, length: 0), receiver.canRedo else {
            throw RuleFailure("transfer to \(type(of: receiver)) lost text, caret or redo, caret \(receiver.selectedRange)")
        }
        receiver.redo()
        try verify(receiver)
    }
    try check(RopeBuffer(initial))
    try check(MutableStringBuffer(initial))

    func checkFoundation<B: CharacterEditingStorage>(_ base: B) throws {
        let owner = Undoable(base)
        owner.insertionLocation = 1
        try checkInterruption {
            try owner.undoGrouping {
                try owner.replaceSelection(with: "!")
                try owner.undoGrouping {
                    var editor = owner
                    try append(&editor)
                }
            }
        }
        try verify(owner)
    }
    try checkFoundation(RopeBuffer(initial))
    try checkFoundation(MutableStringBuffer(initial))
}
