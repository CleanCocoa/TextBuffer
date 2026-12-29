import Foundation
import TextBuffer

/// Compare character commands with whole-string segmentation after each step.
/// Any bytes form a valid script. The same bytes always replay the same edits.
@MainActor
public func commands(_ input: [UInt8]) throws {
    // Deleting an "a" joins CRLF, a flag and a ZWJ sequence. The first two
    // Characters are canonically equal. So are U+212B and U+00C5, at equal length.
    let initial = "e\u{301}é\ra\n🇩a🇪🇫🇷👩\u{200D}a💻\u{212B}"
    try commands(input, initial: initial)
}

@MainActor
private func commands(_ input: [UInt8], initial: String) throws {

    let bare: [any CharacterEditing] = [RopeBuffer(initial), MutableStringBuffer(initial)]
    for var editor in bare {
        var model = Model(initial)
        var script = Script(input)
        while let step = script.next(in: model) {
            try apply(step, to: &editor, &model)
            try compare(editor, model, after: step)
        }
    }

    for var editor in editors(initial) {
        var model = Model(initial)
        var script = Script(input)
        while let step = script.next(in: model) {
            switch step {
            case .undo: editor.rewind(); model.undo()
            case .redo: editor.replay(); model.redo()
            default: try apply(step, to: &editor, &model)
            }
            try compareHistory(editor, model, after: step)
        }
        while !model.undone.isEmpty {
            editor.replay()
            model.redo()
            try compareHistory(editor, model, after: .redo)
        }
        while !model.done.isEmpty {
            editor.rewind()
            model.undo()
            try compareHistory(editor, model, after: .undo)
        }
    }
}

private enum Step {
    case select(Range<Int>)
    case command(CharacterCommand)
    case undo, redo
}

private struct Script {
    private var bytes: IndexingIterator<[UInt8]>

    init(_ input: [UInt8]) { bytes = input.makeIterator() }

    private mutating func pick<T>(_ choices: [T]) -> T {
        choices[Int(bytes.next() ?? 0) % choices.count]
    }

    mutating func next(in model: Model) -> Step? {
        guard let byte = bytes.next() else { return nil }
        let pieces: [Character] = [
            "a", "é", "e\u{301}", "\u{301}", "\u{200D}", "👩", "💻", "🇪", "\r", "\n", "\r\n", "\u{C5}", "\u{212B}",
        ]
        switch byte % 10 {
        case 0: return .command(.moveBackward)
        case 1: return .command(.moveForward)
        case 2: return .command(.deleteBackward)
        case 3: return .command(.deleteForward)
        case 4:
            let selected = model.text(in: model.state.selection)
            return .command(.replaceSelection(pick([selected, ""] + pieces.map { String($0) })))
        case 5:
            let position = pick(Array(0...model.state.units.count))
            let current = model.character(at: position).map { [Character(model.text(in: $0))] } ?? []
            return .command(.replaceCharacter(at: .utf16(position), with: pick(current + pieces)))
        case 6, 7:
            let ends = [pick(model.scalarOffsets), pick(model.scalarOffsets)].sorted()
            return .select(ends[0]..<ends[1])
        case 8: return .undo
        default: return .redo
        }
    }
}

private struct Model {
    struct State {
        var units: [UInt16]
        var selection: Range<Int>
    }

    private(set) var state: State
    private(set) var done: [(before: State, after: State)] = []
    private(set) var undone: [(before: State, after: State)] = []

    init(_ text: String) { state = State(units: Array(text.utf16), selection: 0..<0) }

    func text(in range: Range<Int>) -> String { String(decoding: state.units[range], as: UTF16.self) }

    private var text: String { text(in: 0..<state.units.count) }

    var characters: [Range<Int>] {
        var end = 0
        return text.map { character in
            let start = end
            end += character.utf16.count
            return start..<end
        }
    }

    var scalarOffsets: [Int] {
        text.unicodeScalars.reduce(into: [0]) { $0.append($0.last! + $1.utf16.count) }
    }

    func character(at offset: Int) -> Range<Int>? { characters.first { $0.contains(offset) } }

    func expanded(_ range: Range<Int>) -> Range<Int> {
        let touched = characters.filter { $0.overlaps(range) }
        guard let first = touched.first, let last = touched.last else { return range }
        return first.lowerBound..<last.upperBound
    }

    mutating func select(_ range: Range<Int>) { state.selection = range }

    private mutating func placeCaret(_ offset: Int) { select(offset..<offset) }

    /// Return whether the command is valid. A rejected command changes nothing.
    mutating func perform(_ command: CharacterCommand) -> Bool {
        let selection = state.selection
        let caret = selection.lowerBound
        let previous = selection.isEmpty ? character(at: caret - 1) ?? selection : expanded(selection)
        let next = selection.isEmpty ? character(at: caret) ?? selection : expanded(selection)

        switch command {
        case .moveBackward: placeCaret(previous.lowerBound); return true
        case .moveForward: placeCaret(next.upperBound); return true
        default: break
        }

        let boundaries = [0] + characters.map(\.upperBound)
        guard boundaries.contains(caret), boundaries.contains(selection.upperBound) else { return false }
        switch command {
        case .deleteBackward: replace(previous, with: "", backward: true)
        case .deleteForward: replace(next, with: "")
        case .replaceSelection(let text): replace(selection, with: text)
        case .replaceCharacter(let position, let value):
            guard let target = character(at: position.rawValue),
                  target.lowerBound == position.rawValue else { return false }
            replace(target, with: String(value))
        case .moveBackward, .moveForward: break
        }
        return true
    }

    private mutating func replace(_ range: Range<Int>, with text: String, backward: Bool = false) {
        guard !state.units[range].elementsEqual(text.utf16) else { return placeCaret(range.upperBound) }
        let before = state
        state.units.replaceSubrange(range, with: text.utf16)
        let end = range.lowerBound + text.utf16.count
        if let joined = character(at: end), joined.lowerBound < end {
            placeCaret(backward ? joined.lowerBound : joined.upperBound)
        } else {
            placeCaret(end)
        }
        done.append((before, state))
        undone = []
    }

    mutating func undo() {
        guard let edit = done.popLast() else { return }
        state = edit.before
        undone.append(edit)
    }

    mutating func redo() {
        guard let edit = undone.popLast() else { return }
        state = edit.after
        done.append(edit)
    }
}

@MainActor
private func apply(_ step: Step, to editor: inout some CharacterEditing, _ model: inout Model) throws {
    switch step {
    case .select(let range):
        editor.selectedRange = NSRange(range)
        model.select(range)
    case .command(let command):
        let valid = model.perform(command)
        do {
            try editor.perform(command)
        } catch {
            if valid { throw error }
            return
        }
        guard valid else { throw RuleFailure("\(type(of: editor)) accepted \(command) in \(model.state)") }
    case .undo, .redo: break
    }
}

@MainActor
private func compareHistory(_ editor: some History, _ model: Model, after step: Step) throws {
    try compare(editor, model, after: step)
    guard editor.hasUndo != model.done.isEmpty, editor.hasRedo != model.undone.isEmpty else {
        throw RuleFailure("\(type(of: editor)) \(step) undo \(editor.hasUndo), redo \(editor.hasRedo) in \(model.state)")
    }
}

@MainActor
private func compare(_ editor: some CharacterEditing, _ model: Model, after step: Step) throws {
    func check<T: Equatable>(_ label: String, _ actual: T, _ expected: T) throws {
        guard actual == expected else {
            throw RuleFailure("\(type(of: editor)) \(step) \(label) \(actual), expected \(expected) in \(model.state)")
        }
    }
    let count = model.state.units.count
    let selection = model.state.selection
    try check("text", Array(editor.content.utf16), model.state.units)
    try check("selection", editor.selectedRange, NSRange(selection))

    try check("before start", editor.characterRange(before: .start), nil)
    for character in model.characters {
        for unit in character {
            try check("at \(unit)", editor.characterRange(at: .utf16(unit)), NSRange(character))
            try check("after \(unit)", editor.characterRange(after: .utf16(unit)), NSRange(character))
            try check("before \(unit + 1)", editor.characterRange(before: .utf16(unit + 1)), NSRange(character))
        }
    }
    try check("at end", editor.characterRange(at: .utf16(count)), nil)
    try check("after end", editor.characterRange(after: .utf16(count)), nil)

    let whole = NSRange(model.expanded(selection))
    try check("expansion", editor.expandingToCharacterBoundaries(NSRange(selection)), whole)
    try check("repeated expansion", editor.expandingToCharacterBoundaries(whole), whole)
}

/// Vary the number of indicators on both sides of the deleted separator.
/// The command model checks caret direction after resegmentation and replay.
@MainActor
public func regroupedCaret(_ byte: UInt8) throws {
    let left = Int(byte & 7) + 1
    let right = Int(byte >> 3 & 7) + 1
    let backward = byte & 64 != 0
    let text = String(repeating: "🇩", count: left) + "x" + String(repeating: "🇪", count: right)
    let caret = UInt8(left + (backward ? 1 : 0))
    try commands([6, caret, caret, backward ? 2 : 3, 0, 8, 1, 9], initial: text)
}
