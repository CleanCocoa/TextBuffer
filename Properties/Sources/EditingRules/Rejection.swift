import Foundation
import TextBuffer

/// Only throwing buffers see malformed ranges. Keep both history directions
/// populated and actually replay them after the attempted mutations.
@MainActor
public func rejectedRanges(_ input: [UInt8]) throws {
    let source = "a🎉e\u{301}"
    let valid = Set([0, 1, 3, 4, 5])
    let extremes = [-1, Int.min, Int.max - 1, NSNotFound]
    func coordinate(_ byte: UInt8) -> Int {
        let n = Int(byte)
        if n < extremes.count { return extremes[n] }
        return n < 128 ? n % 8 : n
    }
    var ranges = [NSRange(location: 2, length: 0), NSRange(location: 1, length: 1)]
    func includeInvalid(_ start: Int, _ length: Int) {
        if valid.contains(start), length >= 0, length <= 5 - start, valid.contains(start + length) {
            return
        }
        ranges.append(NSRange(location: start, length: length))
    }
    if input.count >= 16 {
        let start = input.prefix(8).reduce(0) { ($0 << 8) | Int($1) }
        let length = input.dropFirst(8).prefix(8).reduce(0) { ($0 << 8) | Int($1) }
        includeInvalid(start, length)
    }
    for i in stride(from: 0, to: input.count, by: 2) {
        includeInvalid(coordinate(input[i]), i + 1 < input.count ? coordinate(input[i + 1]) : 0)
    }

    func probe(_ editor: inout some CharacterEditing) throws {
        for range in ranges {
            let previous = editor.selectedRange
            func rejected(_ action: () throws -> Void) throws {
                do { try action() }
                catch is BufferAccessFailure { return }
                throw RuleFailure("accepted location \(range.location), length \(range.length)")
            }
            var called = false
            try rejected { try editor.modifying(affectedRange: range) { called = true } }
            try rejected { try editor.delete(in: range) }
            try rejected { try editor.replace(range: range, with: "x") }
            try rejected { _ = try editor.expandingToCharacterBoundaries(range) }
            if !valid.contains(range.location) {
                try rejected { try editor.insert("x", at: range.location) }
            }
            guard editor.selectedRange == previous else { throw RuleFailure("rejection moved selection") }
            editor.selectedRange = range
            try rejected { try editor.insert("x") }
            try rejected { try editor.perform(.deleteForward) }
            guard !called, editor.selectedRange == range, editor.content.utf16.elementsEqual(source.utf16) else {
                throw RuleFailure("\(type(of: editor)) rejection had side effects")
            }
            editor.selectedRange = previous
        }
    }

    var rope = RopeBuffer(source)
    var mutable = MutableStringBuffer(source)
    try probe(&rope)
    try probe(&mutable)
    for var editor in editors("") {
        try editor.replaceSelection(with: source)
        try editor.replaceSelection(with: "!")
        editor.rewind()
        try probe(&editor)
        guard editor.hasUndo, editor.hasRedo, editor.insertionLocation == 5 else {
            throw RuleFailure("\(type(of: editor)) rejection changed history or caret")
        }
        editor.replay()
        guard editor.content.utf16.elementsEqual((source + "!").utf16), editor.insertionLocation == 6 else {
            throw RuleFailure("\(type(of: editor)) rejection damaged redo")
        }
        editor.rewind()
        editor.rewind()
        guard editor.content.isEmpty, !editor.hasUndo, editor.insertionLocation == 0 else {
            throw RuleFailure("\(type(of: editor)) rejection damaged undo")
        }
    }
}
