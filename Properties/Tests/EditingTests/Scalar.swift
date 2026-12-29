import EditingRules
import PropertyBased
import Testing

@Test @MainActor func scalarSplices() async {
    await propertyCheck(input: Gen.int(in: 0...255).array(of: 1...16)) { input in
        try EditingRules.scalarSplices(input.map { UInt8($0) })
    }
}

@Test @MainActor func partialClusterReplay() throws {
    try EditingRules.scalarSplices([16])
}
