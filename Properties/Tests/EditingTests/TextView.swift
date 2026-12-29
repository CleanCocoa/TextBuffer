import EditingRules
import PropertyBased
import Testing

@Test @MainActor func textViewHistory() async {
    await propertyCheck(count: 2000, input: Gen.int(in: 0...255).array(of: 1...60)) { input in
        try EditingRules.textViewHistory(input.map { UInt8($0) })
    }
}
