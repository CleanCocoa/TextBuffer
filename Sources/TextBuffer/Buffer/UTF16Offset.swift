import Foundation

/// A distance from the document start in UTF-16 code units.
/// This names the unit. The receiving buffer checks bounds and boundaries
/// against its current text. Recompute the offset after edits.
@frozen
public struct UTF16Offset: Hashable, Sendable {
    public let rawValue: Int

    @inlinable public init(_ value: Int) { rawValue = value }

    /// Contextual spelling for a known code-unit offset, e.g. `.utf16(4)`.
    @inlinable public static func utf16(_ value: Int) -> Self { Self(value) }

    public static let start = UTF16Offset(0)

    /// Relative to the start of `source`, including for a Substring.
    /// The index must belong to this unmodified source. Its UTF-16 contents
    /// must match the editor's document for the result to address the same text.
    @inlinable public init<S: StringProtocol>(_ index: String.Index, in source: S) {
        self.init(index.utf16Offset(in: source))
    }
}

extension NSRange {
    /// Interpret a text range's location as a UTF-16 offset. NSNotFound
    /// remains out of bounds and is rejected by the receiving buffer.
    @inlinable public var utf16Start: UTF16Offset { UTF16Offset(location) }
}
