//  Copyright © 2024 Christian Tietze. All rights reserved. Distributed under the MIT License.

#if os(macOS)
import AppKit

extension NSTextView {
    /// `NSString` contents of the receiver avoiding Swift `String` bridging overhead.
    @usableFromInline @inline(__always)
    var nsMutableString: NSMutableString {
        guard let textStorage = self.textStorage else {
            preconditionFailure("NSTextView.textStorage expected to be non-nil")
        }
        return textStorage.mutableString
    }
}

/// Adapter for `NSTextView` to perform ``Buffer`` commands.
///
/// Mutations are performed on the ``textView``'s `NSTextStorage` directly and wrapped in `beginEditing()`/`endEditing()` calls to correctly process changes in `NSTextStorage.processEditing()`. This includes the standard behavior of attribute range fixing and interfacing with the `NSLayoutManager`.
///
/// To group multiple buffer mutations as a single edit, e.g. to delete parts of text in multiple places as one action that coalesces attribute updates, you can  use the ``wrapAsEditing(_:)`` function directly.
@MainActor
open class NSTextViewBuffer: @MainActor Buffer, @MainActor TextAnalysisCapable {
    public typealias Range = NSRange
    public typealias Content = String

    public let textView: NSTextView

    @usableFromInline
    var isRecordingChanges = false

    @usableFromInline
    var pendingSelection: NSRange?

    @inlinable
    open var selectedRange: NSRange {
        get { pendingSelection ?? textView.selectedRange }
        set {
            if pendingSelection != nil { pendingSelection = newValue }
            else { textView.selectedRange = newValue }
        }
    }

    @inlinable
    open var range: NSRange { NSRange(location: 0, length: textView.textStorage?.length ?? 0) }

    @inlinable
    open var content: String { textView.nsMutableString as String }

    /// Wraps `textView` as the target of all ``Buffer`` related actions.
    public init(textView: NSTextView) {
        self.textView = textView
    }

    /// Wrap the execution of `body` in `beginEditing()`/`endEditing()` calls to group changes inside into a single `NSTextStorage.processEditing()` run.
    @inlinable
    open func wrapAsEditing<T>(_ body: () throws -> T) rethrows -> T {
        textView.textStorage?.beginEditing()
        defer { textView.textStorage?.endEditing() }
        return try body()
    }

    @inlinable
    open func lineRange(for searchRange: NSRange) throws(BufferAccessFailure) -> NSRange {
        guard contains(range: searchRange) else {
            throw BufferAccessFailure.outOfRange(
                requested: searchRange,
                available: self.range
            )
        }
        return textView.nsMutableString.lineRange(for: searchRange)
    }

    @inlinable
    open func content(in subrange: NSRange) throws(BufferAccessFailure) -> String {
        guard contains(range: subrange) else {
            throw BufferAccessFailure.outOfRange(
                requested: subrange,
                available: self.range
            )
        }

        return textView.nsMutableString.unsafeContent(in: subrange)
    }

    @inlinable
    open func unsafeCharacter(at location: Int) -> String {
        // Raises an `NSExceptionName` of name `.rangeException` if `location` is out of bounds.
        return textView.nsMutableString.unsafeCharacter(at: location)
    }

    @inlinable
    open func insert(_ content: String, at location: Int) throws(BufferAccessFailure) {
        try textView.nsMutableString.validateEdit(NSRange(location: location, length: 0))
        let selectedRange = self.selectedRange
        defer {
            self.selectedRange = selectedRange
                .shifted(by: location <= selectedRange.location ? content.utf16.count : 0)
        }

        wrapAsEditing {
            textView.nsMutableString.insert(content, at: location)
        }
    }

    @inlinable
    open func delete(in deletedRange: NSRange) throws(BufferAccessFailure) {
        try textView.nsMutableString.validateEdit(deletedRange)
        let selectedRange = self.selectedRange
        defer {
            self.selectedRange = selectedRange.subtracting(deletedRange)
        }

        wrapAsEditing {
            textView.nsMutableString.deleteCharacters(in: deletedRange)
        }
    }

    @inlinable
    open func replace(range replacementRange: NSRange, with content: String) throws(BufferAccessFailure) {
        try textView.nsMutableString.validateEdit(replacementRange)
        let selectedRange = self.selectedRange
        defer {
            // Restore the recoverable part of the formerly selected range. By default, when the replaced range overlaps with the text view's selection, it removes the selection and switches to 0-length insertion point.
            self.selectedRange = selectedRange
                .subtracting(replacementRange)
                .shifted(by: replacementRange.location <= selectedRange.location ? content.utf16.count : 0)
        }

        wrapAsEditing {
            textView.nsMutableString.replaceCharacters(in: replacementRange, with: content)
        }
    }

    /// Wraps `block` in `shouldChangeText(in:replacementString:)`/`didChangeText()` with a `nil`
    /// replacement string — the AppKit contract for an attribute-only change.
    /// During input composition the request is refused so the input method retains its marked range.
    ///
    /// - Warning: Character mutations inside `block` make an attached
    ///   ``NSTextViewOperationLogBridge`` discard its history. Reserve this method for
    ///   attribute-only changes. To keep the history, announce the edit with the view's
    ///   `shouldChangeText(in:replacementString:)` and finish it with `didChangeText()`.
    @inlinable
    open func modifying<T>(affectedRange: NSRange, _ block: () -> T) throws(BufferAccessFailure) -> T {
        try textView.nsMutableString.validateEdit(affectedRange)
        guard !textView.hasMarkedText(), textView.shouldChangeText(in: affectedRange, replacementString: nil) else {
            throw BufferAccessFailure.modificationForbidden(in: affectedRange)
        }
        defer { textView.didChangeText() }

        // A group of edits can share original offsets. Keep storage callbacks
        // outside that group, then publish the caret before didChangeText so
        // the delegate can move it again without our overwriting its choice.
        let ownsSelection = isRecordingChanges && pendingSelection == nil
        if ownsSelection { pendingSelection = textView.selectedRange }
        defer {
            if ownsSelection, let final = pendingSelection {
                pendingSelection = nil
                if textView.selectedRange != final { textView.selectedRange = final }
            }
        }
        return wrapAsEditing(block)
    }

    @inlinable // Explicit `open` declaration required so subclasses can override; protocol extension defaults are not overridable.
    open func setSelectedRange(_ range: NSRange) { selectedRange = range }

    @inlinable
    open func setInsertionLocation(_ location: Int) {
        selectedRange = NSRange(location: location, length: 0)
    }
}
#endif
