import EditingRules
import PropertyBased
import Testing

@Test @MainActor func characterCommands() async {
    await propertyCheck(input: Gen.int(in: 0...255).array(of: 1...24)) { input in
        try EditingRules.commands(input.map { UInt8($0) })
    }
}

@Test(arguments: [
    ("CRLF joined backward, undone and redone after moves", [6, 5, 5, 2, 0, 8, 1, 9]),
    ("CRLF joined forward", [6, 4, 4, 3]),
    ("flags regrouped", [6, 8, 8, 2]),
    ("ZWJ sequence joined", [6, 13, 13, 3]),
    ("canonically equal replacement, then identical", [5, 0, 2, 5, 0, 0]),
    ("canonically equal replacement of equal length", [5, 21, 12, 5, 21, 0]),
    ("partial selection rejected with redo available", [3, 8, 6, 0, 1, 2]),
    ("caret inside a Character rejected", [6, 1, 1, 2, 2]),
    ("identical replacement beside a joiner", [18, 51, 14, 81, 249, 51, 14, 125, 121, 35]),
    ("emptied document", [6, 0, 16, 3, 2, 0, 1, 8]),
] as [(String, [UInt8])])
@MainActor func characterCommandReplay(_ name: String, _ input: [UInt8]) throws {
    try EditingRules.commands(input)
}

@Test @MainActor func regroupedCaret() throws {
    for input in UInt8(0)...127 { try EditingRules.regroupedCaret(input) }
}
