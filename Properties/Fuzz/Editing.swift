import EditingRules
import Foundation

private let rule: @MainActor ([UInt8]) throws -> Void = {
    let name = getenv("RULE").map { String(cString: $0) } ?? "rope"
    switch name {
    case "rope": return EditingRules.ropeEdits
    case "seams": return { bytes in
        guard bytes.count >= 6 else { return }
        let seam = RopeSeam.allCases[Int(bytes[0]) % RopeSeam.allCases.count]
        let variant = [Int(bytes[2]) << 8 | Int(bytes[3]), Int(bytes[4]) << 8 | Int(bytes[5])]
        _ = try EditingRules.ropeSeamEdits(seam, height: Int(bytes[1] % 3) + 1, variant: variant)
    }
    case "commands": return EditingRules.commands
    case "scalars": return EditingRules.scalarSplices
    case "groups": return EditingRules.groupsAndTransfer
    case "rejection": return EditingRules.rejectedRanges
    default: fatalError("unknown RULE \(name)")
    }
}()

@_cdecl("LLVMFuzzerTestOneInput")
public func editing(_ bytes: UnsafePointer<UInt8>?, _ count: Int) -> Int32 {
    let input = Array(UnsafeBufferPointer(start: bytes, count: count))
    MainActor.assumeIsolated {
        do { try autoreleasepool { try rule(input) } } catch {
            print("rule failed: \(error)\ninput: \(input)")
            fflush(nil)
            abort()
        }
    }
    return 0
}
