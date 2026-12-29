import EditingRules
import PropertyBased
import Testing

@Test @MainActor func groupsAndTransfer() async {
    await propertyCheck(input: Gen.int(in: 0...255).array(of: 1...8)) { input in
        try EditingRules.groupsAndTransfer(input.map { UInt8($0) })
    }
}
