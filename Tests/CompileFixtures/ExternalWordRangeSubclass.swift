import AppKit
import TextBuffer

final class Client: NSTextViewBuffer {
    func wordRange(for r: NSRange) throws(BufferAccessFailure) -> NSRange { r }
}

protocol WordQuery {
    func wordRange(for r: NSRange) throws -> NSRange
}
final class InheritingClient: NSTextViewBuffer, WordQuery {}
