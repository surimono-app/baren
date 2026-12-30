// TeX's exception table stores positions between letters, including empty
// position sets that suppress every automatic break for a particular word.
extension EngineJob {
    func declareHyphenation() throws {
        let list = try expandList(argument())
        var exceptions: [String: [Int]] = [:]
        var spelling = "", positions: [Int] = []
        func finish() {
            if !spelling.isEmpty { exceptions[spelling] = positions }
            spelling = ""
            positions.removeAll(keepingCapacity: true)
        }
        for token in list {
            if token.symbol.category == 10 { finish(); continue }
            guard case .character(let scalar, let category) = token.symbol, [11,12].contains(category) else {
                throw fail("Expected letters, spaces or hyphens in a hyphenation exception")
            }
            if scalar == "-" {
                if positions.last != spelling.unicodeScalars.count { positions.append(spelling.unicodeScalars.count) }
            } else {
                let lower = characterCaseCode(Int(scalar.value), upper: false)
                if lower > 255 { throw fail("Hyphenation exceptions require eight-bit lowercase codes") }
                guard (1...255).contains(lower), let normalized = Unicode.Scalar(lower) else {
                    throw fail("Nonletter in hyphenation exception")
                }
                guard spelling.unicodeScalars.count < 63 else { throw fail("Hyphenation exception exceeds 63 letters") }
                spelling.unicodeScalars.append(normalized)
            }
        }
        finish()
        if !exceptions.isEmpty {
            let language = state.paragraph.languageID
            emit(language == 0 ? .hyphenationExceptions(exceptions) : .languageHyphenationExceptions(language, exceptions))
        }
    }
}
