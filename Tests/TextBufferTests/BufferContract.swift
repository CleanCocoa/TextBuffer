//  Copyright © 2027 Christian Tietze. All rights reserved. Distributed under the MIT License.

import Foundation
import TextBuffer

/// A buffer the contract table can drive without knowing its kind.
protocol ContractBuffer: TextAnalysisCapable where Range == NSRange, Content == String {}

protocol ContractHistoryBuffer: ContractBuffer {
    static var undoRestoresSelection: Bool { get }
    mutating func undoStep()
    mutating func redoStep()
    mutating func group(_ edits: [ContractEdit]) throws
}

enum ContractEdit {
    case insert(String, at: Int)
    case delete(NSRange)
    case replace(NSRange, with: String)
    case type(String)
    case select(NSRange)
}

extension ContractBuffer {
    mutating func apply(_ edit: ContractEdit) throws {
        switch edit {
        case .insert(let text, let location): try insert(text, at: location)
        case .delete(let range): try delete(in: range)
        case .replace(let range, let text): try replace(range: range, with: text)
        case .type(let text): try insert(text)
        case .select(let range): select(range)
        }
    }
}

extension MutableStringBuffer: ContractBuffer {}
extension RopeBuffer: ContractBuffer {}

extension SendableRopeBuffer: ContractHistoryBuffer {
    static var undoRestoresSelection: Bool { true }
    mutating func undoStep() { undo() }
    mutating func redoStep() { redo() }
    mutating func group(_ edits: [ContractEdit]) throws {
        try undoGrouping { buffer in
            for edit in edits { try buffer.apply(edit) }
        }
    }
}

extension Undoable: @MainActor ContractBuffer where Base: TextAnalysisCapable, Base.Content == String {}
extension Undoable: @MainActor ContractHistoryBuffer where Base: TextAnalysisCapable, Base.Content == String {
    static var undoRestoresSelection: Bool { false }
    func undoStep() { undo() }
    func redoStep() { redo() }
    func group(_ edits: [ContractEdit]) throws {
        try undoGrouping {
            var buffer = self
            for edit in edits { try buffer.apply(edit) }
        }
    }
}

extension TransferableUndoable: @MainActor ContractBuffer where Base: TextAnalysisCapable {}
extension TransferableUndoable: @MainActor ContractHistoryBuffer where Base: TextAnalysisCapable {
    static var undoRestoresSelection: Bool { true }
    func undoStep() { undo() }
    func redoStep() { redo() }
    func group(_ edits: [ContractEdit]) throws {
        try undoGrouping {
            var buffer = self
            for edit in edits { try buffer.apply(edit) }
        }
    }
}

#if os(macOS)
extension NSTextViewBuffer: @MainActor ContractBuffer {}
#endif

struct ContractKind<Make> {
    let name: String
    let make: Make
}

/// A detached text view has no undo manager of its own.
func manualUndoManager() -> UndoManager {
    let manager = UndoManager()
    manager.groupsByEvent = false
    return manager
}

@MainActor
enum ContractKinds {
    typealias Plain = ContractKind<@MainActor (String) -> any ContractBuffer>
    typealias History = ContractKind<@MainActor (String) -> any ContractHistoryBuffer>

    static var all: [Plain] {
        var kinds = [
            Plain(name: "MutableStringBuffer") { MutableStringBuffer($0) },
            Plain(name: "RopeBuffer") { RopeBuffer($0) },
        ]
        #if os(macOS)
        kinds.append(Plain(name: "NSTextViewBuffer") { textView($0) })
        #endif
        return kinds + histories.map { kind in Plain(name: kind.name) { kind.make($0) } }
    }

    static var histories: [History] {
        var kinds = [
            History(name: "SendableRopeBuffer") { SendableRopeBuffer($0) },
            History(name: "Undoable<MutableStringBuffer>") { Undoable(MutableStringBuffer($0)) },
            History(name: "Undoable<RopeBuffer>") { Undoable(RopeBuffer($0)) },
            History(name: "TransferableUndoable<MutableStringBuffer>") { TransferableUndoable(MutableStringBuffer($0)) },
            History(name: "TransferableUndoable<RopeBuffer>") { TransferableUndoable(RopeBuffer($0)) },
        ]
        #if os(macOS)
        kinds += [
            History(name: "Undoable<NSTextViewBuffer>") { Undoable(textView($0), undoManager: manualUndoManager()) },
            History(name: "TransferableUndoable<NSTextViewBuffer>") { TransferableUndoable(textView($0)) },
        ]
        #endif
        return kinds
    }
}
