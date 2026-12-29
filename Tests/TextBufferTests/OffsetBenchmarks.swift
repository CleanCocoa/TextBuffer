import XCTest
import TextBuffer

final class OffsetBenchmarks: XCTestCase {
    func testOffsets() throws {
        guard ProcessInfo.processInfo.environment["OFFSET_BENCH"] != nil else { return }
        for bytes in [10_000, 1_000_000, 50_000_000] {
            let prefix = String(repeating: "abc👍🏽e\u{301}\r\n", count: bytes / 32)
            let source = prefix + "👍🏽" + prefix
            let middle = prefix.utf16.count
            let index = source.index(source.startIndex, offsetBy: prefix.count)
            try run(RopeBuffer(source), bytes, source, index, middle)
            try run(MutableStringBuffer(source), bytes, source, index, middle)
        }
    }

    private func run<B: CharacterEditing>(_ initial: B, _ bytes: Int, _ source: String,
                                          _ index: String.Index, _ middle: Int) throws {
        var b = initial
        let repetitions = bytes == 50_000_000 && B.self == MutableStringBuffer.self ? 8 : 256
        for trial in 0...7 {
            func time(_ name: String, _ count: Int, _ action: () throws -> Int) rethrows {
                let start = DispatchTime.now().uptimeNanoseconds
                let check = try action()
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                XCTAssertEqual(check, count * 4)
                if trial > 0 {
                    print("OFFSET,\(B.self),\(bytes),\(name),\(trial),\(Double(elapsed) / Double(count))")
                }
            }
            time("control", 1024) { 4096 }
            try time("lookup", 1024) {
                var sum = 0
                for i in 0..<1024 {
                    sum += try b.characterRange(at: .utf16(middle + (i & 3)))?.length ?? 0
                }
                return sum
            }
            try time("sourceIndex", 1024) {
                var sum = 0
                for _ in 0..<1024 {
                    sum += try b.characterRange(at: .init(index, in: source))?.length ?? 0
                }
                return sum
            }
            try time("replace", repetitions) {
                var sum = 0
                for i in 0..<repetitions {
                    try b.replaceCharacter(at: .utf16(middle), with: i.isMultiple(of: 2) ? "👍🏻" : "👍🏽")
                    sum += b.insertionLocation - middle
                }
                return sum
            }
        }
        XCTAssertTrue(b.content.utf16.elementsEqual(source.utf16))
    }
}
