import Foundation
import TextRope

/// The span that can be replayed as one exact UTF-16 operation.
/// The requested range remains the input to the original edit.
struct ReplaySpan {
    let range: NSRange
    let retainedPrefix: String

    init<B: Buffer>(_ requested: NSRange, on base: B, replacing: Bool)
    where B.Range == NSRange {
        self.init(requested, rope: (base as? RopeBuffer)?.rope, replacing: replacing)
    }

    init(_ requested: NSRange, rope: TextRope?, replacing: Bool) {
        guard let rope, NSRange(location: 0, length: rope.utf16Count).contains(requested) else {
            // Non-rope bases use the original coordinates. Invalid requests
            // still go to the base's throwing access check.
            range = requested
            retainedPrefix = ""
            return
        }

        func scalarStart(_ offset: Int) -> Int {
            guard offset > 0, offset < rope.utf16Count else { return offset }
            let unit = rope.utf16CodeUnits(in: offset..<offset + 1)[0]
            return UTF16.isTrailSurrogate(unit) ? offset - 1 : offset
        }
        let start = scalarStart(requested.location)
        let end = scalarStart(requested.endLocation)

        // Replace deletes first, then inserts at the original offset. When
        // deletion started one unit earlier, insertion can skip one BMP
        // scalar. Include that scalar on both sides of the logged replacement.
        if replacing, start < requested.location, end < rope.utf16Count,
           let scalar = Unicode.Scalar(rope.utf16CodeUnits(in: end..<end + 1)[0]) {
            retainedPrefix = String(scalar)
        } else {
            retainedPrefix = ""
        }
        range = NSRange(location: start, length: end - start + retainedPrefix.utf16.count)
    }
}
