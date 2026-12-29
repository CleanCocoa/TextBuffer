import Foundation
import TextBuffer

/// Choose scalar endpoints independently of the storage's accessors.
@MainActor
public func scalarSplices(_ bytes: [UInt8]) throws {
    let initial = "e\u{301}🎉\r\n🇩🇪👩‍💻"
    let fragments = ["", "a", "🎉", "e\u{301}", "é", "🇪", "\u{301}", "\u{200D}", "\r", "\n"]
    for var editor in editors(initial) {
        var units = Array(initial.utf16)
        for (step, byte) in bytes.enumerated() {
            let text = String(decoding: units, as: UTF16.self)
            var offsets = [0]
            for scalar in text.unicodeScalars { offsets.append(offsets.last! + scalar.utf16.count) }
            let start = Int(byte) % offsets.count
            let count = min(offsets.count - 1 - start, Int(byte >> 4) % 4)
            let range = offsets[start]..<offsets[start + count]
            let new = fragments[Int(byte >> 2) % fragments.count]
            let old = units
            units.replaceSubrange(range, with: new.utf16)
            editor.insertionLocation = old.count
            if count == 0 {
                try editor.insert(new, at: range.lowerBound)
            } else if new.isEmpty {
                try editor.delete(in: NSRange(range))
            } else {
                try editor.replace(range: NSRange(range), with: new)
            }
            guard editor.content.utf16.elementsEqual(units), editor.insertionLocation == units.count else {
                throw RuleFailure("\(type(of: editor)) scalar splice \(step) \(range) expected \(units) at end")
            }
            editor.rewind()
            guard editor.content.utf16.elementsEqual(old), editor.hasRedo else {
                throw RuleFailure("\(type(of: editor)) scalar undo \(step) \(range) expected \(old), got \(Array(editor.content.utf16))")
            }
            editor.replay()
            guard editor.content.utf16.elementsEqual(units), !editor.hasRedo else {
                throw RuleFailure("\(type(of: editor)) scalar redo \(step) \(range) expected \(units)")
            }
        }
        for _ in bytes { editor.rewind() }
        guard !editor.hasUndo, editor.content.utf16.elementsEqual(initial.utf16) else {
            throw RuleFailure("\(type(of: editor)) incomplete scalar rewind")
        }
    }
}
