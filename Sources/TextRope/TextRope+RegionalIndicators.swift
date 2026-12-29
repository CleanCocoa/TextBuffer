extension TextRope {
    // Pairing depends on the parity of the entire preceding run. Include the
    // unedited suffix in the splice so chunking sees the changed pairing.
    func indicatorSuffix(at start: Int) -> String {
        guard !root.isLeaf, start < utf16Count else { return "" }
        var offset = start
        var result = ""
        while offset < utf16Count {
            let position = findLeaf(utf16Offset: offset)
            let chunk = position.node.chunk
            let index = String.Index(utf16Offset: position.offsetInLeaf, in: chunk)
            // All regional indicators start with the same lead surrogate.
            guard chunk.utf16[index] == 0xD83C,
                  let scalar = index.samePosition(in: chunk.unicodeScalars) else { break }
            let run = chunk.unicodeScalars[scalar...].prefix { (0x1F1E6...0x1F1FF).contains($0.value) }
            guard !run.isEmpty else { break }
            result.unicodeScalars.append(contentsOf: run)
            if run.endIndex != chunk.endIndex { break }
            offset += position.node.summary.utf16 - position.offsetInLeaf
        }
        return result
    }
}

extension TextRope {
    func unpairedIndicator(before offset: Int, joining text: String) -> String {
        guard !root.isLeaf, offset >= 2, let first = text.unicodeScalars.first,
              (0x1F1E6...0x1F1FF).contains(first.value) else { return "" }
        let position = findLeaf(utf16Offset: offset - 2)
        let chunk = position.node.chunk
        let index = String.Index(utf16Offset: position.offsetInLeaf, in: chunk)
        let indicators: ClosedRange<UInt32> = 0x1F1E6...0x1F1FF
        guard let scalar = index.samePosition(in: chunk.unicodeScalars),
              indicators.contains(chunk.unicodeScalars[scalar].value) else { return "" }
        // A Prepend scalar can share the Character with its first indicator.
        // Only a second indicator in the same Character completes a pair.
        if String.Index(index, within: chunk) == nil,
           let previous = chunk.unicodeScalars[..<scalar].last,
           indicators.contains(previous.value) { return "" }
        return String(chunk.unicodeScalars[scalar])
    }
}
