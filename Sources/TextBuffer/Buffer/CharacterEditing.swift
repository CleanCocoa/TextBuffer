import Foundation
import TextRope

/// Logical editing in Swift Characters. Positions and ranges use UTF-16.
public protocol CharacterEditing: TextBuffer where Range == NSRange, Content == String {
    /// Character containing this code unit, or nil at the document end.
    func characterRange(at location: UTF16Offset) throws(BufferAccessFailure) -> NSRange?
    /// Expand a nonempty scalar-aligned selection. An empty caret stays empty.
    func expandingToCharacterBoundaries(_ range: NSRange) throws(BufferAccessFailure) -> NSRange
    mutating func perform(_ command: CharacterCommand) throws(BufferAccessFailure)
}

/// A reference buffer that can host one undo owner. Keeping this capability
/// off the undo owners prevents nested histories for character commands.
public protocol CharacterEditingStorage: Buffer, CharacterEditing {}

/// Ordinary editor actions. Partial-character edits require explicit expansion.
public enum CharacterCommand: Sendable {
    case moveBackward, moveForward, deleteBackward, deleteForward
    case replaceSelection(String)
    case replaceCharacter(at: UTF16Offset, with: Character)
}

extension CharacterEditing {
    /// Use the code unit immediately to the left of the caret.
    public func characterRange(before offset: UTF16Offset) throws(BufferAccessFailure) -> NSRange? {
        let location = offset.rawValue
        guard location >= 0, location <= range.length else {
            throw .outOfRange(location: location, available: range)
        }
        return location == 0 ? nil : try characterRange(at: .utf16(location - 1))
    }

    /// Use the code unit immediately to the right of the caret.
    public func characterRange(after location: UTF16Offset) throws(BufferAccessFailure) -> NSRange? {
        try characterRange(at: location)
    }

    fileprivate func expanded(_ span: NSRange) throws(BufferAccessFailure) -> NSRange {
        guard span.length > 0, let first = try characterRange(at: span.utf16Start),
              let last = try characterRange(before: .utf16(span.endLocation)) else { return span }
        return NSRange(startLocation: first.location, endLocation: last.endLocation)
    }
}

private func swiftCharacterRange(in text: String, at offset: Int, origin: Int = 0) -> NSRange? {
    // Both callers have already excluded the end and located the containing window.
    var index = text.utf16.index(text.startIndex, offsetBy: offset)
    for distance in 0...min(3, offset) {
        if distance > 0 { index = text.utf16.index(before: index) }
        if let cursor = String.Index(index, within: text) {
            let end = text.index(after: cursor)
            let length = text.utf16.distance(from: cursor, to: end)
            return NSRange(location: origin + offset - distance, length: length)
        }
    }
    // A long cluster can make a boundary probe at each preceding unit
    // quadratic. Segment the bounded window once for interior positions.
    var start = 0
    for character in text {
        let length = character.utf16.count
        if start + length > offset {
            return NSRange(location: origin + start, length: length)
        }
        start += length
    }
    return nil
}

extension MutableStringBuffer: CharacterEditingStorage {
    public func characterRange(at offset: UTF16Offset) throws(BufferAccessFailure) -> NSRange? {
        let location = offset.rawValue
        guard location >= 0, location <= range.length else {
            throw .outOfRange(location: location, available: range)
        }
        let n = storage.length
        guard location < n else { return nil }
        // Two adjacent printable ASCII scalars always break. So do the
        // positions after LF and before CR. Never cut a CRLF or guess a
        // maximum cluster width. Uninterrupted runs can reach either end.
        func breaks(at i: Int) -> Bool {
            let left = storage.character(at: i - 1)
            let right = storage.character(at: i)
            return left == 10 || right == 13 ||
                ((32...126).contains(left) && (32...126).contains(right))
        }
        var start = location
        var end = location + 1
        while start > 0 && !breaks(at: start) { start -= 1 }
        while end < n && !breaks(at: end) { end += 1 }
        let window = storage.substring(with: NSRange(location: start, length: end - start))
        return swiftCharacterRange(in: window, at: location - start, origin: start)
    }

    public func expandingToCharacterBoundaries(_ span: NSRange) throws(BufferAccessFailure) -> NSRange {
        try storage.validateEdit(span)
        return try expanded(span)
    }
}

extension TextRope {
    func swiftCharacter(at location: Int) throws(BufferAccessFailure) -> NSRange? {
        guard location >= 0, location <= utf16Count else {
            throw .outOfRange(location: location, available: NSRange(location: 0, length: utf16Count))
        }
        guard location < utf16Count else { return nil }
        let (chunk, local) = characterChunk(at: location)
        return swiftCharacterRange(in: chunk, at: local, origin: location - local)
    }
}

private struct CharacterChange {
    let span: NSRange
    let text: String
    var backward = false

    func caret<B: CharacterEditing>(in buffer: B) throws(BufferAccessFailure) -> NSRange {
        var offset = span.location + text.utf16.count
        if let joined = try buffer.characterRange(at: .utf16(offset)), joined.location < offset {
            offset = backward ? joined.location : joined.endLocation
        }
        return NSRange(location: offset, length: 0)
    }
}

private enum CharacterAction {
    case select(NSRange)
    case edit(CharacterChange)
    case none
}

/// The text of exactly this range. Public reads expand to composed sequences.
private typealias ExactRead = (NSRange) throws(BufferAccessFailure) -> String

extension CharacterEditing {
    private func replacement(
        _ span: NSRange, with text: String, reading read: ExactRead
    ) throws(BufferAccessFailure) -> CharacterAction {
        if span.length == text.utf16.count, try read(span).utf16.elementsEqual(text.utf16) {
            return .select(NSRange(location: span.endLocation, length: 0))
        }
        return .edit(CharacterChange(span: span, text: text))
    }

    fileprivate func plan(
        _ command: CharacterCommand, reading read: ExactRead
    ) throws(BufferAccessFailure) -> CharacterAction {
        let selection = selectedRange
        let outer = try expandingToCharacterBoundaries(selection)
        let at = selection.utf16Start
        switch command {
        case .moveBackward, .moveForward:
            let offset: Int
            if case .moveBackward = command {
                offset = selection.length > 0 ? outer.location : try characterRange(before: at)?.location ?? 0
            } else {
                offset = selection.length > 0 ? outer.endLocation : try characterRange(at: at)?.endLocation ?? range.length
            }
            return .select(NSRange(location: offset, length: 0))
        default: break
        }
        // Expansion already checked both ends of a nonempty selection.
        // Document edges are always boundaries, including the empty document.
        guard selection == outer else { throw .invalidBoundary("Character", in: selection) }
        if selection.length == 0, at != .start, selection.location != range.length,
           try characterRange(at: at)?.utf16Start != at {
            throw .invalidBoundary("Character", in: selection)
        }
        switch command {
        case .replaceCharacter(let position, let value):
            guard let span = try characterRange(at: position), span.utf16Start == position else {
                throw .invalidBoundary("Character", in: NSRange(location: position.rawValue, length: 0))
            }
            return try replacement(span, with: String(value), reading: read)
        case .replaceSelection(let text):
            if selection.length == 0 && text.isEmpty { return .none }
            return try replacement(selection, with: text, reading: read)
        case .deleteBackward, .deleteForward:
            let backward: Bool
            if case .deleteBackward = command { backward = true } else { backward = false }
            let target = selection.length > 0 ? selection :
                try (backward ? characterRange(before: at) : characterRange(at: at))
            guard let target else { return .none }
            return .edit(CharacterChange(span: target, text: "", backward: backward))
        default: preconditionFailure("movement handled above")
        }
    }
}

extension CharacterEditing {
    public mutating func moveBackward() throws(BufferAccessFailure) {
        try perform(.moveBackward)
    }
    public mutating func moveForward() throws(BufferAccessFailure) {
        try perform(.moveForward)
    }
    public mutating func deleteBackward() throws(BufferAccessFailure) {
        try perform(.deleteBackward)
    }
    public mutating func deleteForward() throws(BufferAccessFailure) {
        try perform(.deleteForward)
    }
    public mutating func replaceSelection(with text: String) throws(BufferAccessFailure) {
        try perform(.replaceSelection(text))
    }
    public mutating func replaceCharacter(at position: UTF16Offset, with value: Character) throws(BufferAccessFailure) {
        try perform(.replaceCharacter(at: position, with: value))
    }
}

extension CharacterEditing where Self: Buffer {
    public func moveBackward() throws(BufferAccessFailure) {
        var buffer = self
        try buffer.perform(.moveBackward)
    }
    public func moveForward() throws(BufferAccessFailure) {
        var buffer = self
        try buffer.perform(.moveForward)
    }
    public func deleteBackward() throws(BufferAccessFailure) {
        var buffer = self
        try buffer.perform(.deleteBackward)
    }
    public func deleteForward() throws(BufferAccessFailure) {
        var buffer = self
        try buffer.perform(.deleteForward)
    }
    public func replaceSelection(with text: String) throws(BufferAccessFailure) {
        var buffer = self
        try buffer.perform(.replaceSelection(text))
    }
    public func replaceCharacter(at position: UTF16Offset, with value: Character) throws(BufferAccessFailure) {
        var buffer = self
        try buffer.perform(.replaceCharacter(at: position, with: value))
    }
}

extension MutableStringBuffer {
    public func perform(_ command: CharacterCommand) throws(BufferAccessFailure) {
        switch try plan(command, reading: { storage.substring(with: $0) }) {
        case .none: return
        case .select(let range): selectedRange = range
        case .edit(let change):
            try replace(range: change.span, with: change.text)
            selectedRange = try change.caret(in: self)
        }
    }
}

extension RopeBuffer: CharacterEditingStorage {
    public func characterRange(at location: UTF16Offset) throws(BufferAccessFailure) -> NSRange? {
        try rope.swiftCharacter(at: location.rawValue)
    }

    public func expandingToCharacterBoundaries(_ span: NSRange) throws(BufferAccessFailure) -> NSRange {
        try rope.validateEdit(span)
        return try expanded(span)
    }

    public func perform(_ command: CharacterCommand) throws(BufferAccessFailure) {
        switch try plan(command, reading: { rope.content(in: $0) }) {
        case .none: return
        case .select(let range): selectedRange = range
        case .edit(let change):
            try replace(range: change.span, with: change.text)
            selectedRange = try change.caret(in: self)
        }
    }
}

extension SendableRopeBuffer: CharacterEditing {
    public func characterRange(at location: UTF16Offset) throws(BufferAccessFailure) -> NSRange? {
        try rope.swiftCharacter(at: location.rawValue)
    }

    public func expandingToCharacterBoundaries(_ span: NSRange) throws(BufferAccessFailure) -> NSRange {
        try rope.validateEdit(span)
        return try expanded(span)
    }

    public mutating func perform(_ command: CharacterCommand) throws(BufferAccessFailure) {
        switch try plan(command, reading: { rope.content(in: $0) }) {
        case .none: return
        case .select(let range): selectedRange = range
        case .edit(let change):
            beginUndoGroup()
            defer { endUndoGroup() }
            try replace(range: change.span, with: change.text)
            selectedRange = try change.caret(in: self)
        }
    }
}

extension TransferableUndoable: @MainActor CharacterEditing where Base: CharacterEditingStorage {
    public func characterRange(at location: UTF16Offset) throws(BufferAccessFailure) -> NSRange? {
        try base.characterRange(at: location)
    }

    public func expandingToCharacterBoundaries(_ span: NSRange) throws(BufferAccessFailure) -> NSRange {
        try base.expandingToCharacterBoundaries(span)
    }

    public func perform(_ command: CharacterCommand) throws(BufferAccessFailure) {
        switch try plan(command, reading: base.contentForUndo) {
        case .none: return
        case .select(let range): base.selectedRange = range
        case .edit(let change):
            do {
                try undoGrouping {
                    try replace(range: change.span, with: change.text)
                    selectedRange = try change.caret(in: base)
                }
            } catch { throw .wrap(error) }
        }
    }
}

extension Undoable: @MainActor CharacterEditing where Base: CharacterEditingStorage {
    public func characterRange(at location: UTF16Offset) throws(BufferAccessFailure) -> NSRange? {
        try base.characterRange(at: location)
    }

    public func expandingToCharacterBoundaries(_ span: NSRange) throws(BufferAccessFailure) -> NSRange {
        try base.expandingToCharacterBoundaries(span)
    }

    public func perform(_ command: CharacterCommand) throws(BufferAccessFailure) {
        switch try plan(command, reading: base.contentForUndo) {
        case .none: return
        case .select(let range): base.selectedRange = range
        case .edit(let change):
            precondition(undoManager != nil, "Missing UndoManager")
            let before = selectedRange
            let old = try base.contentForUndo(in: change.span)
            try base.replace(range: change.span, with: change.text)
            base.selectedRange = try change.caret(in: base)
            registerInverse(at: change.span.location, removing: change.text, inserting: old,
                            selection: before, opposite: selectedRange)
        }
    }

    private func registerInverse(at offset: Int, removing: String, inserting: String,
                                 selection: NSRange, opposite: NSRange) {
        guard let manager = undoManager else { preconditionFailure("Missing UndoManager") }
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: self) { owner in
            let span = NSRange(location: offset, length: removing.utf16.count)
            do { try owner.base.replace(range: span, with: inserting) }
            catch { preconditionFailure("Invalid character edit history: \(error)") }
            owner.base.selectedRange = selection
            owner.registerInverse(at: offset, removing: inserting, inserting: removing,
                                  selection: opposite, opposite: selection)
        }
        manager.endUndoGrouping()
    }
}
