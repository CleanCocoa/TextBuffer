//  Copyright © 2024 Christian Tietze. All rights reserved. Distributed under the MIT License.

import Foundation

/// Error thrown by ``Buffer`` operations when access would be out of range or a modification is forbidden.
public struct BufferAccessFailure: Error, Sendable {
    public let label: String
    public let context: String?
    public let underlyingError: Error?

    fileprivate init(
        label: String,
        context: String? = nil,
        underlyingError: Error? = nil
    ) {
        self.label = label
        self.context = context
        self.underlyingError = underlyingError
    }

    /// Thrown when `requested` range falls outside the `available` buffer range.
    public static func outOfRange<R: BufferRange>(
        requested: R,
        available: R
    ) -> BufferAccessFailure {
        // Even a rejected NSRange may have an unrepresentable upper bound.
        func describe(_ range: R) -> String {
            if let start = range.location as? Int, let count = range.length as? Int,
               start.addingReportingOverflow(count).overflow {
                return "\(start), length \(count)"
            }
            return "\(range.location)..<\(range.location + range.length)"
        }
        return BufferAccessFailure(
            label: "out of range",
            context: "tried to access (\(describe(requested))) in available range (\(describe(available)))"
        )
    }

    /// Thrown when a single `location` (with optional `length`) falls outside the `available` buffer range.
    public static func outOfRange<R: BufferRange>(
        location: R.Position,
        length: R.Position = 0,
        available: R
    ) -> BufferAccessFailure {
        return outOfRange(
            requested: R(location: location, length: length),
            available: available
        )
    }

    /// Thrown when a modification to `requestedRange` is rejected by the buffer (e.g., via `shouldChangeText`).
    public static func modificationForbidden<R: BufferRange>(
        in requestedRange: R
    ) -> BufferAccessFailure {
        BufferAccessFailure(
            label: "modification not allowed",
            context: "tried to modify (\(requestedRange.location)..<\(requestedRange.location + requestedRange.length))"
        )
    }

    /// Wraps any `Error` as a `BufferAccessFailure`, passing through existing `BufferAccessFailure` values unchanged.
    public static func wrap(_ error: any Error) -> BufferAccessFailure {
        return error as? BufferAccessFailure
          ?? BufferAccessFailure(
            label: "",
            context: error.localizedDescription,
            underlyingError: error
          )
    }
}

extension BufferAccessFailure: CustomDebugStringConvertible {
    public var debugDescription: String {
        return [
            label,
            (context ?? ""),
            // Do not include underlyingError here: we expect an error to be wrapped via `wrap(_:)`, which includes the wrapped errors description in `context`.
        ].filter(\.isEmpty.inverted).joined(separator: "\n")
    }
}

extension BufferAccessFailure {
    static func invalidBoundary(_ unit: String, in range: NSRange) -> Self {
        Self(label: "range splits a " + unit, context: String(describing: range))
    }
}
