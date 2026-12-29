import Foundation
import TextRope

extension NSRange {
    func validateEdit(length count: Int, unit: (Int) -> UInt16) throws(BufferAccessFailure) {
        let available = NSRange(location: 0, length: count)
        guard available.contains(self) else { throw .outOfRange(requested: self, available: available) }
        func splitsScalar(_ i: Int) -> Bool {
            i > 0 && i < count && UTF16.isTrailSurrogate(unit(i)) && UTF16.isLeadSurrogate(unit(i - 1))
        }
        if splitsScalar(location) || (length > 0 && splitsScalar(endLocation)) {
            throw .invalidBoundary("Unicode scalar", in: self)
        }
    }
}

extension NSString {
    @usableFromInline
    func validateEdit(_ span: NSRange) throws(BufferAccessFailure) {
        try span.validateEdit(length: length, unit: character(at:))
    }
}

extension TextRope {
    @usableFromInline
    func validateEdit(_ span: NSRange) throws(BufferAccessFailure) {
        try span.validateEdit(length: utf16Count) { offset in
            let (chunk, local) = characterChunk(at: offset)
            return chunk.utf16[String.Index(utf16Offset: local, in: chunk)]
        }
    }
}

extension Buffer where Range == NSRange {
    @MainActor
    func validateBeforeCapture(_ span: NSRange) throws(BufferAccessFailure) {
        if let memory = self as? MutableStringBuffer { return try memory.storage.validateEdit(span) }
        if let rope = self as? RopeBuffer { return try rope.rope.validateEdit(span) }
        #if os(macOS)
        if let view = self as? NSTextViewBuffer { return try view.textView.nsMutableString.validateEdit(span) }
        #endif
        if let string = content as? String { try (string as NSString).validateEdit(span) }
    }
}
