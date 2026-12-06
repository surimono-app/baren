// String functions for the ASCII BST profile. Braces protect TeX text during
// case conversion and keep a group intact when formatting a corporate name.
enum BibText {
    static func split(_ string: String, on separator: (Character) -> Bool) -> [String] {
        var groups: [String] = [], current = "", depth = 0
        for c in string {
            if depth == 0 && separator(c) { groups.append(current); current = ""; continue }
            current.append(c)
            if c == "{" { depth += 1 }
            if c == "}" { depth -= 1 }
        }
        groups.append(current)
        return groups
    }

    static func names(_ source: String) -> [String] {
        var result: [String] = [], words: [String] = []
        for word in split(source, on: { $0 == " " }).filter({ !$0.isEmpty }) {
            if word.lowercased() == "and" {
                result.append(words.joined(separator: " ")); words = []
            } else { words.append(word) }
        }
        if !words.isEmpty { result.append(words.joined(separator: " ")) }
        return result
    }

    struct NameToken {
        let text: String
        let separator: Character
    }

    static func nameParts(_ name: String) throws -> [Character: [NameToken]] {
        func tokens(_ source: String) -> [NameToken] {
            var result: [NameToken] = [], word = "", depth = 0
            var separator: Character = " "
            for c in source {
                if depth == 0 && (c == " " || c == "~" || c == "-") {
                    if !word.isEmpty { result.append(.init(text: word, separator: separator)); word = ""; separator = c }
                    else if c != " " { separator = c }
                } else {
                    word.append(c)
                    if c == "{" { depth += 1 }
                    if c == "}" { depth -= 1 }
                }
            }
            if !word.isEmpty { result.append(.init(text: word, separator: separator)) }
            return result
        }
        func von(_ word: NameToken) -> Bool {
            let bytes = Array(word.text.utf8)
            var i = 0
            while i < bytes.count {
                let b = bytes[i]
                if b == 123 {
                    let end = BibCharacters.groupEnd(bytes, i)
                    if i + 1 < end && bytes[i+1] == 92 {
                        let group = String(decoding: bytes[i..<end], as: UTF8.self)
                        if let letter = BibCharacters.process(group, .purify).text.first(where: { $0.isLetter }) {
                            return letter.isLowercase
                        }
                    }
                    i = end
                } else if BibCharacters.letter(b) { return b >= 97 }
                else { i += 1 }
            }
            return false
        }
        let comma = split(name, on: { $0 == "," })
        guard comma.count <= 3 else { throw BarenError("Too many commas in bibliography name: " + name) }
        let words = tokens(comma[0])
        guard !words.isEmpty else { throw BarenError("Empty bibliography name") }
        let capitals = words.dropLast()
        var lastStart = words.count - 1
        while lastStart > 0 && words[lastStart].separator == "-" { lastStart -= 1 }
        let vonEnd = capitals.lastIndex(where: von).map { $0 + 1 } ?? (comma.count == 1 ? lastStart : 0)
        let vonStart = comma.count == 1 ? (capitals.firstIndex(where: von) ?? vonEnd) : 0
        let first = comma.count == 1 ? Array(words[..<vonStart]) : tokens(comma.last!)
        return ["f":first, "v":Array(words[vonStart..<vonEnd]), "l":Array(words[vonEnd...]),
                "j":comma.count == 3 ? tokens(comma[1]) : []]
    }

    static func formatName(_ source: String, number: Int, format: String) throws -> String {
        let all = names(source)
        guard number > 0, number <= all.count else { throw BarenError("Bibliography name number is out of range") }
        let parts = try nameParts(all[number - 1])
        let chars = Array(format)
        var i = 0, output = "", processed = 0
        while i < chars.count {
            guard chars[i] == "{" else { output.append(chars[i]); i += 1; continue }
            i += 1
            let start = i
            var depth = 0, spec: Int?
            while i < chars.count {
                let c = chars[i]
                if c == "}" && depth == 0 { break }
                if c == "{" { depth += 1 }
                if c == "}" { depth -= 1 }
                if depth == 0 && c.isLetter && spec == nil { spec = i }
                i += 1
            }
            guard i < chars.count, let spec, let field = parts[chars[spec]] else { throw BarenError("Unsupported BST name format: " + format) }
            let end = i
            i += 1
            if field.isEmpty { continue }
            var p = spec + 1
            let full = p < end && chars[p] == chars[spec]
            if full { p += 1 }
            var separator: String?
            if p < end && chars[p] == "{" {
                let sepStart = p + 1
                guard let close = chars[sepStart..<end].firstIndex(of: "}") else { throw BarenError("Invalid BST name separator") }
                separator = String(chars[sepStart..<close]); p = close + 1
            }
            let suffix = String(chars[p..<end])
            guard !suffix.contains(where: { $0.isLetter }) else { throw BarenError("Multiple BST name specifiers in one group") }
            let wordBytes = field.reduce(0) { $0 + $1.text.utf8.count }
            let separatorBytes = separator?.utf8.count ?? 2
            let estimate = Int64(wordBytes + end - start) + Int64(field.count - 1) * Int64(separatorBytes)
            guard estimate <= Int64(ProjectInputs.fileLimit - processed) else { throw BarenError("BST name formatting exceeds the output limit") }
            processed += Int(estimate)
            let prefix = String(chars[start..<spec])
            var formatted = "", textLength = BibCharacters.process(prefix, .length).value
            for (index, word) in field.enumerated() {
                if index > 0 {
                    if let separator { formatted += separator }
                    else {
                        if !full { formatted += "."; textLength += 1 }
                        if word.separator != " " { formatted.append(word.separator) }
                        else { formatted += index == field.count - 1 || textLength < 3 ? "~" : " " }
                        textLength += 1
                    }
                }
                let content = full ? word.text : BibCharacters.initial(word.text)
                formatted += content
                textLength += BibCharacters.process(content, .length).value
            }
            var tail = suffix
            if tail.hasSuffix("~~") { tail.removeLast() }
            else if tail.hasSuffix("~") && textLength + BibCharacters.process(String(tail.dropLast()), .length).value >= 3 {
                tail.removeLast(); tail += " "
            }
            output += prefix + formatted + tail
        }
        return output
    }

    static func changeCase(_ string: String, mode: String) throws -> String {
        guard ["t","l","u"].contains(mode.lowercased()) else { throw BarenError("Unsupported BST letter case: " + mode) }
        let op: BibCharacters.Operation
        switch mode.lowercased() {
        case "t": op = .title
        case "l": op = .lower
        default: op = .upper
        }
        return BibCharacters.process(string, op).text
    }

    // BibTeX's width$ uses these fixed character widths (thousandths of an em).
    static let widths = [
        278,278,500,833,500,833,778,278,389,389,500,778,278,333,278,500,
        500,500,500,500,500,500,500,500,500,500,278,278,278,778,472,472,
        778,750,708,722,764,681,653,785,750,361,514,778,625,917,750,778,
        681,778,736,556,722,750,750,1028,750,750,611,278,500,278,500,278,
        278,500,556,444,556,444,306,500,556,278,306,528,278,833,556,500,
        556,528,392,394,389,556,528,722,528,528,444,500,1000,500,500
    ]
}
