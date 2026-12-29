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

    @inlinable
    open var selectedRange: NSRange {
        get { textView.selectedRange }
        set { textView.selectedRange = newValue }
    }

    @inlinable
    open var range: NSRange { NSRange(location: 0, length: textView.nsMutableString.length) }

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

    public func wordRange(for searchRange: NSRange) throws(BufferAccessFailure) -> NSRange {
        let available = range
        guard available.contains(searchRange) else {
            throw BufferAccessFailure.outOfRange(requested: searchRange, available: available)
        }
        // The text storage proxy can search in place. Preserve custom content
        // projections in subclasses that previously used the protocol default.
        // Proxy enumeration costs more than a small snapshot (see the 2026-12-28 entry in docs/journal).
        let source: NSString = available.length >= 65_536 && type(of: self) == NSTextViewBuffer.self
            ? textView.nsMutableString
            : content as NSString
        return computeWordRange(for: searchRange, in: source, contentRange: available)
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
        guard contains(range: NSRange(location: location, length: 0)) else {
            throw BufferAccessFailure.outOfRange(
                location: location,
                available: self.range
            )
        }

        let selectedRange = self.selectedRange
        defer {
            textView.setSelectedRange(selectedRange
                .shifted(by: location <= selectedRange.location ? content.utf16.count : 0))
        }

        wrapAsEditing {
            textView.nsMutableString.insert(content, at: location)
        }
    }

    @inlinable
    open func delete(in deletedRange: NSRange) throws(BufferAccessFailure) {
        guard contains(range: deletedRange) else {
            throw BufferAccessFailure.outOfRange(
                requested: deletedRange,
                available: self.range
            )
        }

        let selectedRange = self.selectedRange
        defer {
            textView.setSelectedRange(selectedRange.subtracting(deletedRange))
        }

        wrapAsEditing {
            textView.nsMutableString.deleteCharacters(in: deletedRange)
        }
    }

    @inlinable
    open func replace(range replacementRange: NSRange, with content: String) throws(BufferAccessFailure) {
        guard contains(range: replacementRange) else {
            throw BufferAccessFailure.outOfRange(requested: replacementRange, available: self.range)
        }

        let selectedRange = self.selectedRange
        defer {
            // Restore the recoverable part of the formerly selected range. By default, when the replaced range overlaps with the text view's selection, it removes the selection and switches to 0-length insertion point.
            textView.setSelectedRange(selectedRange
                .subtracting(replacementRange)
                .shifted(by: replacementRange.location <= selectedRange.location ? content.utf16.count : 0))
        }

        wrapAsEditing {
            textView.nsMutableString.replaceCharacters(in: replacementRange, with: content)
        }
    }

    /// Wraps `block` in `shouldChangeText(in:replacementString:)`/`didChangeText()` with a `nil`
    /// replacement string — the AppKit contract for an attribute-only change.
    ///
    /// - Warning: Character mutations inside `block` are invisible to an attached
    ///   ``NSTextViewOperationLogBridge``: a `nil`-replacement forward stages nothing, so the
    ///   bridge records no operation for them and its mirrored log goes silently stale. With a
    ///   live bridge, mutate characters through ``insert(_:at:)``, ``delete(in:)``, or
    ///   ``replace(range:with:)`` instead, and reserve this method for attribute-only changes.
    @inlinable
    open func modifying<T>(affectedRange: NSRange, _ block: () -> T) throws(BufferAccessFailure) -> T {
        guard textView.shouldChangeText(in: affectedRange, replacementString: nil) else {
            throw BufferAccessFailure.modificationForbidden(in: affectedRange)
        }
        defer { textView.didChangeText() }

        return wrapAsEditing {
            return block()
        }
    }

    @inlinable // Explicit `open` declaration required so subclasses can override; protocol extension defaults are not overridable.
    open func setSelectedRange(_ range: NSRange) { selectedRange = range }

    @inlinable
    open func setInsertionLocation(_ location: Int) {
        selectedRange = NSRange(location: location, length: 0)
    }
}
#endif
