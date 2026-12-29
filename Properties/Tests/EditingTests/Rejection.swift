import EditingRules
import PropertyBased
import Testing

@Test @MainActor func rejectedRanges() async throws {
    try EditingRules.rejectedRanges([0, 8, 1, 0, 2, 5, 3, 8, 5, 3, 4, 0, 10, 8])
    await propertyCheck(input: Gen.int(in: 0...255).array(of: 1...16)) { input in
        try EditingRules.rejectedRanges(input.map { UInt8($0) })
    }
}
