/// MakeIndex .ist attributes used to parse an index and typeset its entries.
/// The style is data. Parsing it never reads another file or executes TeX.
struct MakeIndexStyle {
    struct Syntax {
        var keyword = "\\indexentry"
        var open: Character = "{"
        var close: Character = "}"
        var level: Character = "!"
        var actual: Character = "@"
        var encap: Character = "|"
        var quote: Character = "\""
        var escape: Character = "\\"
        var rangeOpen: Character = "("
        var rangeClose: Character = ")"
        var compositor = "-"
        var pagePrecedence = "rnaRA"
    }

    let maximumOutputBytes: Int
    var syntax = Syntax()
    var headings = 0
    var lineLength = 72
    var indentLength = 16
    private var strings = [
        "preamble": "\\begin{theindex}\n", "postamble": "\n\n\\end{theindex}\n",
        "group_skip": "\n\n  \\indexspace\n", "heading_prefix": "", "heading_suffix": "",
        "symhead_positive": "Symbols", "symhead_negative": "symbols",
        "numhead_positive": "Numbers", "numhead_negative": "numbers",
        "item_0": "\n  \\item ", "item_1": "\n    \\subitem ", "item_2": "\n      \\subsubitem ",
        "item_x1": "\n    \\subitem ", "item_01": "\n    \\subitem ",
        "item_x2": "\n      \\subsubitem ", "item_12": "\n      \\subsubitem ",
        "delim_0": ", ", "delim_1": ", ", "delim_2": ", ", "delim_n": ", ",
        "delim_r": "--", "delim_t": "", "suffix_2p": "", "suffix_3p": "", "suffix_mp": "",
        "encap_prefix": "\\", "encap_infix": "{", "encap_suffix": "}", "indent_space": "\t\t"
    ]
    subscript(_ attribute: String) -> String { strings[attribute]! }

    init(_ source: String? = nil) throws {
        // Preserve existing standalone default indexes larger than 1 MiB.
        // Custom styles can multiply each entry by long strings.
        maximumOutputBytes = source == nil ? Int.max : ProjectInputs.fileLimit
        guard let source else { return }
        guard source.utf8.count <= 65_536 else { throw BarenError("Index style exceeds 64 KiB") }
        guard !source.utf8.contains(0) else { throw BarenError("Index style contains a NUL byte") }
        var scanner = StyleScanner(source)
        while let (name, line) = scanner.nextName() {
            let key = name.lowercased()
            switch key {
            case "headings_flag": headings = try scanner.integer(line: line, range: -1...1)
            case "line_max": lineLength = try scanner.integer(line: line, range: 1...4096)
            case "indent_length": indentLength = try scanner.integer(line: line, range: 0...4096)
            case "arg_open": syntax.open = try scanner.character(line: line)
            case "arg_close": syntax.close = try scanner.character(line: line)
            case "actual": syntax.actual = try scanner.character(line: line)
            case "level": syntax.level = try scanner.character(line: line)
            case "encap": syntax.encap = try scanner.character(line: line)
            case "quote": syntax.quote = try scanner.character(line: line)
            case "escape": syntax.escape = try scanner.character(line: line)
            case "range_open": syntax.rangeOpen = try scanner.character(line: line)
            case "range_close": syntax.rangeClose = try scanner.character(line: line)
            case "keyword": syntax.keyword = try scanner.string(line: line)
            case "page_compositor": syntax.compositor = try scanner.string(line: line)
            case "page_precedence": syntax.pagePrecedence = try scanner.string(line: line)
            default:
                guard strings[key] != nil else { throw BarenError("Index style line \(line): Unsupported attribute '\(name)'") }
                strings[key] = try scanner.string(line: line)
            }
        }
        let separators = [syntax.open, syntax.close, syntax.level, syntax.actual, syntax.encap, syntax.quote, syntax.escape]
        guard Set(separators).count == separators.count, syntax.rangeOpen != syntax.rangeClose,
              !syntax.keyword.isEmpty, syntax.keyword.allSatisfy({ $0.isASCII && !$0.isWhitespace && $0 != syntax.open }),
              !syntax.compositor.isEmpty, syntax.compositor.allSatisfy({ $0.isASCII && !$0.isLetter && !$0.isNumber && !$0.isWhitespace }),
              !syntax.pagePrecedence.isEmpty, Set(syntax.pagePrecedence).isSubset(of: Set("rnaRA")),
              Set(syntax.pagePrecedence).count == syntax.pagePrecedence.count else {
            throw BarenError("Index style: Invalid or overlapping input delimiters, keyword or page precedence")
        }
    }
}

private struct StyleScanner {
    private let characters: [Character]
    private var offset = 0
    private var line = 1

    init(_ source: String) {
        // Swift treats CRLF as one Character.
        characters = source.map { $0.isNewline ? "\n" : $0 }
    }
    private var head: Character? { offset < characters.count ? characters[offset] : nil }
    private mutating func take() -> Character? {
        guard let c = head else { return nil }
        offset += 1
        if c == "\n" { line += 1 }
        return c
    }
    private mutating func skipSpace() {
        while let c = head {
            if c == "%" {
                while let next = take(), next != "\n" {}
            } else if c.isWhitespace {
                _ = take()
            } else { return }
        }
    }
    private mutating func word() -> String {
        var word = ""
        while let c = head, !c.isWhitespace, c != "%" {
            word.append(c)
            _ = take()
        }
        return word
    }
    mutating func nextName() -> (String, Int)? {
        skipSpace()
        guard head != nil else { return nil }
        let start = line
        return (word(), start)
    }
    mutating func integer(line: Int, range: ClosedRange<Int>) throws -> Int {
        skipSpace()
        guard let n = Int(word()), range.contains(n) else {
            throw BarenError("Index style line \(line): Expected an integer in \(range)")
        }
        return n
    }
    mutating func character(line: Int) throws -> Character {
        skipSpace()
        guard take() == "'", let c = take(), c.isASCII, !c.isWhitespace, take() == "'" else {
            throw BarenError("Index style line \(line): Expected a single ASCII character between apostrophes")
        }
        return c
    }
    mutating func string(line: Int) throws -> String {
        skipSpace()
        guard take() == "\"" else { throw BarenError("Index style line \(line): Expected a quoted string") }
        var result = ""
        while let c = take() {
            if c == "\"" { return result }
            if c == "\\" {
                guard let next = take() else { break }
                switch next {
                case "n": result.append("\n")
                case "t": result.append("\t")
                default: result.append(next)
                }
            } else {
                result.append(c)
            }
            guard result.utf8.count <= 1023, c != "\0" else { throw BarenError("Index style line \(line): Invalid or oversized string") }
        }
        throw BarenError("Index style line \(line): Unterminated string")
    }
}
