import Testing
import TextBuffer
import PropertyBased

#if PLANT_CARET
@Test(.fixedSeed("ljdzn7bA0hlaVhftpCAX4Q+cNdZ0jT64ekJfg8Le8yc="))
#else
@Test
#endif
@MainActor func insertionCaret() async {
    await propertyCheck(input: Gen.int(in: 0...3).array(of: 1...32)) { edits in
        let alphabet = ["a", "🎉", "e\u{301}", "👍🏽"]
        var editor = SendableRopeBuffer()
        var units: [UInt16] = []
        for edit in edits {
            let text = alphabet[edit]
            units += text.utf16
            try editor.replaceSelection(with: text)
            #if PLANT_CARET
            if edit == 3 { editor.insertionLocation -= 1 }
            #endif
            guard editor.insertionLocation == units.count else {
                Issue.record("caret \(editor.insertionLocation), expected \(units.count)")
                return
            }
            #expect(editor.content.utf16.elementsEqual(units))
        }
    }
}
