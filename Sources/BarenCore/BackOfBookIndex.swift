#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Build a LaTeX index from MakeIndex's default English style.
/// Unsupported input is diagnosed before any output reaches the caller.
public enum BackOfBookIndex {
    private struct Field: Hashable {
        let sort: String
        let display: String?
        var printed: String { display ?? sort }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.sort == rhs.sort && (lhs.display ?? "").utf8.elementsEqual((rhs.display ?? "").utf8)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(sort)
            for byte in (display ?? "").utf8 { hasher.combine(byte) }
        }
    }

    private enum Marker { case page, open, close }

    private struct Entry {
        let page: MakeIndexPage
        let marker: Marker
        let encapsulator: String
        let line: Int
    }

    private struct Run {
        let first: MakeIndexPage
        var last: MakeIndexPage
        let encapsulator: String
        var explicit: Bool

        func rendered(using style: MakeIndexStyle) -> String {
            var result = first.spelling
            if last != first {
                let span = last.components.last!.value - first.components.last!.value
                if span == 1 && !style["suffix_2p"].isEmpty {
                    result += style["suffix_2p"]
                } else if span == 2 && !style["suffix_3p"].isEmpty {
                    result += style["suffix_3p"]
                } else if span >= 2 && !style["suffix_mp"].isEmpty {
                    result += style["suffix_mp"]
                } else {
                    result += (span == 1 && !explicit ? style["delim_n"] : style["delim_r"]) + last.spelling
                }
            }
            if encapsulator.isEmpty { return result }
            return style["encap_prefix"] + encapsulator + style["encap_infix"] + result + style["encap_suffix"]
        }
    }

    private static func error(_ line: Int, _ detail: String) -> BarenError {
        BarenError("Index line \(line): " + detail)
    }

    private static func parseKey(_ key: ArraySlice<UInt8>, line: Int, syntax: MakeIndexStyle.Syntax) throws -> ([Field], String) {
        var fields: [Field] = []
        var sort: String?
        var part: [UInt8] = []
        var quoted = false
        var inFormatter = false
        func finishField() throws {
            guard !part.isEmpty, fields.count < 3 else { throw error(line, "Expected one to three nonempty index levels") }
            let value = String(decoding: part, as: UTF8.self)
            let key = sort ?? value
            guard key.utf8.allSatisfy({ $0 < 128 }) else {
                throw error(line, "Non-ASCII printed terms need an ASCII sort key before '\(syntax.actual)'")
            }
            fields.append(Field(sort: key, display: sort == nil ? nil : value))
            sort = nil
            part.removeAll(keepingCapacity: true)
        }
        var oddEscapes = false
        for c in key {
            if quoted {
                part.append(c)
                quoted = false
                oddEscapes = false
            } else if c == syntax.quote.asciiValue && !oddEscapes {
                quoted = true
            } else {
                oddEscapes = c == syntax.escape.asciiValue && !oddEscapes
                if c == syntax.level.asciiValue || c == syntax.actual.asciiValue || c == syntax.encap.asciiValue {
                    guard !inFormatter else { throw error(line, "Unquoted separator in page formatter") }
                    if c == syntax.actual.asciiValue {
                        guard sort == nil && !part.isEmpty else { throw error(line, "Invalid sort and display key") }
                        sort = String(decoding: part, as: UTF8.self)
                        part.removeAll(keepingCapacity: true)
                    } else {
                        try finishField()
                        inFormatter = c == syntax.encap.asciiValue
                    }
                } else {
                    part.append(c)
                }
            }
        }
        guard !quoted else { throw error(line, "Incomplete MakeIndex quote") }
        if inFormatter { return (fields, String(decoding: part, as: UTF8.self)) }
        try finishField()
        return (fields, "")
    }

    private static func parse(_ bytes: ArraySlice<UInt8>, line: Int, syntax: MakeIndexStyle.Syntax,
                              scanner: inout MakeIndexPage.Scanner) throws -> ([Field], Entry) {
        guard bytes.count <= 1024, bytes.starts(with: syntax.keyword.utf8),
              bytes.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) }) else {
            throw error(line, "Expected a \(syntax.keyword) record of at most 1024 bytes")
        }
        func blank(_ c: UInt8) -> Bool { c == 32 || c == 9 }
        let args = bytes.dropFirst(syntax.keyword.utf8.count).drop(while: blank)
        guard args.first == syntax.open.asciiValue else { throw error(line, "Missing index key") }
        let body = args.dropFirst()
        var depth = 0
        var keyEnd = body.startIndex
        while keyEnd < body.endIndex {
            let c = body[keyEnd]
            // Delimiter matching and field quoting are separate MakeIndex rules.
            if c == syntax.quote.asciiValue || c == syntax.escape.asciiValue {
                keyEnd = min(keyEnd + 2, body.endIndex)
                continue
            }
            if c == syntax.close.asciiValue && depth == 0 { break }
            if c == syntax.open.asciiValue { depth += 1 }
            if c == syntax.close.asciiValue { depth -= 1 }
            keyEnd += 1
        }
        guard keyEnd < body.endIndex else { throw error(line, "Unclosed index key") }
        let suffix = body[(keyEnd + 1)...].drop(while: blank)
        guard suffix.first == syntax.open.asciiValue, suffix.last == syntax.close.asciiValue else {
            throw error(line, "Missing page number")
        }
        var pageBytes = suffix.dropFirst().dropLast().drop(while: blank)
        while let last = pageBytes.last, blank(last) { pageBytes = pageBytes.dropLast() }
        let pageText = String(decoding: pageBytes, as: UTF8.self)
        let page = try scanner.read(pageText[...], line: line)
        let (fields, rawEncap) = try parseKey(body[..<keyEnd], line: line, syntax: syntax)
        let marker: Marker
        switch rawEncap.first {
        case syntax.rangeOpen: marker = .open
        case syntax.rangeClose: marker = .close
        default: marker = .page
        }
        let encap = marker == .page ? rawEncap : String(rawEncap.dropFirst())
        // MakeIndex treats numerically equal forms of a pure numeric field as tied.
        // Padded or overflowing numeric sort keys are outside this profile.
        for term in fields.flatMap({ [$0.sort, $0.display ?? ""] }) where !term.isEmpty && term.utf8.allSatisfy({ (48...57).contains($0) }) {
            guard let value = Int(term), value <= 999_999_999, String(value) == term else {
                throw error(line, "Expected an unpadded numeric key of at most nine digits")
            }
        }
        return (fields, Entry(page: page, marker: marker, encapsulator: encap, line: line))
    }

    private static func category(_ term: String) -> Int {
        guard let first = term.utf8.first else { return -1 }
        // MakeIndex sorts keys beginning with an ASCII space in their own
        // letter group, after numeric keys and before A. Keep the space in print.
        if first >= 128 || first == 32 || (65...90).contains(first) || (97...122).contains(first) { return 3 }
        if (48...57).contains(first) { return Int(term) != nil && term.utf8.allSatisfy({ (48...57).contains($0) }) ? 2 : 1 }
        return 0
    }

    private static func compare(_ a: String, _ b: String) -> Bool {
        let kind = category(a), other = category(b)
        if kind != other { return kind < other }
        if kind == 2, let x = Int(a), let y = Int(b) { return x < y }
        if kind == 3 {
            // MakeIndex uses byte ordering in the C locale. Preserve the
            // spelling of accented/Unicode display strings with ASCII readings.
            func fold(_ c: UInt8) -> UInt8 { (65...90).contains(c) ? c + 32 : c }
            let left = a.utf8.lazy.map(fold)
            let right = b.utf8.lazy.map(fold)
            if !left.elementsEqual(right) { return left.lexicographicallyPrecedes(right) }
        }
        return a.utf8.lexicographicallyPrecedes(b.utf8)
    }

    private static func precedes(_ a: [Field], _ b: [Field]) -> Bool {
        for (x, y) in zip(a, b) {
            if x.sort != y.sort { return compare(x.sort, y.sort) }
            if !(x.display ?? "").utf8.elementsEqual((y.display ?? "").utf8) { return compare(x.display ?? "", y.display ?? "") }
        }
        return a.count < b.count
    }

    private static func pageGroups(_ pages: [Entry]) throws -> [Run] {
        // Sort by page first. At one page the original order of range markers
        // determines whether a normal entry lies inside or outside the range.
        let sorted = pages.sorted { $0.page.precedes($1.page) }
        for (a, b) in zip(sorted, sorted.dropFirst()) where a.page.conflicts(with: b.page) {
            throw error(b.line, "Ambiguous mixed page-number rank")
        }
        var runs: [Run] = []
        func append(_ start: Entry, through last: MakeIndexPage, explicit: Bool) {
            if let tail = runs.last, start.encapsulator.utf8.elementsEqual(tail.encapsulator.utf8),
               start.page == tail.last || start.page.follows(tail.last) {
                runs[runs.count - 1].last = last
                runs[runs.count - 1].explicit = tail.explicit || explicit
            } else {
                runs.append(Run(first: start.page, last: last, encapsulator: start.encapsulator, explicit: explicit))
            }
        }
        var opening: Entry?
        var i = 0
        while i < sorted.count {
            if i.isMultiple(of: 256) { try JobDeadline.check() }
            let first = sorted[i]
            var j = i + 1
            while j < sorted.count && !first.page.precedes(sorted[j].page) {
                j += 1
            }
            let group = sorted[i..<j]
            let entries = group.allSatisfy({ $0.marker == .page })
                ? group.sorted { compare($0.encapsulator, $1.encapsulator) }
                : Array(group)
            for entry in entries {
                switch entry.marker {
                case .open:
                    guard opening == nil else { throw error(entry.line, "Nested explicit page range") }
                    opening = entry
                case .close:
                    guard let start = opening else { throw error(entry.line, "Unmatched range closing operator") }
                    guard start.page.hasSameSeries(as: entry.page) else {
                        throw error(entry.line, "Page range crosses a numbering style or chapter boundary")
                    }
                    guard entry.encapsulator.isEmpty || entry.encapsulator.utf8.elementsEqual(start.encapsulator.utf8) else {
                        throw error(entry.line, "Page range closed with a different formatter")
                    }
                    append(start, through: entry.page, explicit: true)
                    opening = nil
                case .page:
                    if let opening {
                        guard opening.page.hasSameSeries(as: entry.page) else {
                            throw error(entry.line, "Page range crosses a numbering style or chapter boundary")
                        }
                        guard entry.encapsulator.isEmpty || entry.encapsulator.utf8.elementsEqual(opening.encapsulator.utf8) else {
                            throw error(entry.line, "Inconsistent page formatter inside an explicit range")
                        }
                    } else {
                        append(entry, through: entry.page, explicit: false)
                    }
                }
            }
            i = j
        }
        if let opening { throw error(opening.line, "Unmatched range opening operator") }
        return runs
    }

    private static func group(_ key: String) -> String {
        let kind = category(key)
        if kind == 3 { return String(key.prefix(1)).lowercased() }
        return kind == 2 ? "number-group" : "symbol-group"
    }

    public static func generate(_ input: String, style: String? = nil) throws -> String {
        try generate(input, with: MakeIndexStyle(style))
    }

    static func generate(_ input: String, with style: MakeIndexStyle) throws -> String {
        guard input.utf8.count <= ProjectInputs.fileLimit else { throw BarenError("Index input exceeds 1 MiB") }
        var scanner = MakeIndexPage.Scanner(style.syntax)
        var items: [[Field]: [Entry]] = [:]
        // Split at LF only. A CR belongs to the line ending, never to the key.
        let lines = input.utf8.split(separator: 10, omittingEmptySubsequences: false)
        for (offset, bytes) in lines.enumerated() {
            if offset.isMultiple(of: 256) { try JobDeadline.check() }
            var content = bytes.last == 13 ? bytes.dropLast() : bytes[...]
            while content.first == 32 || content.first == 9 { content = content.dropFirst() }
            while content.last == 32 || content.last == 9 { content = content.dropLast() }
            if content.isEmpty { continue }
            let (key, page) = try parse(Array(content)[...], line: offset + 1, syntax: style.syntax, scanner: &scanner)
            items[key, default: []].append(page)
        }
        guard !items.isEmpty else { return "" }
        var output = style["preamble"]
        var previous: [Field] = []
        var lastGroup: String?
        var previousHadOneRecord = false
        for key in items.keys.sorted(by: precedes) {
            try JobDeadline.check()
            let currentGroup = group(key[0].sort)
            let sameGroup = lastGroup == currentGroup
            if !sameGroup {
                if lastGroup != nil { output += style["delim_t"] + style["group_skip"] }
                if style.headings != 0 {
                    let positive = style.headings > 0
                    let title: String
                    switch currentGroup {
                    case "symbol-group": title = style[positive ? "symhead_positive" : "symhead_negative"]
                    case "number-group": title = style[positive ? "numhead_positive" : "numhead_negative"]
                    default: title = positive ? currentGroup.uppercased() : currentGroup
                    }
                    output += style["heading_prefix"] + title + style["heading_suffix"]
                }
                lastGroup = currentGroup
            }
            let common = zip(previous, key).prefix(while: { $0 == $1 }).count
            let leaf = key.count - 1
            var line = ""
            for i in common...leaf {
                let command: String
                if i > common {
                    // A new parent printed above this child has no pages of its own.
                    command = "item_x" + String(i)
                } else if i > 0 && i == previous.count && previousHadOneRecord {
                    command = "item_" + String(i - 1) + String(i)
                } else {
                    command = "item_" + String(i)
                }
                let terminator = i == common && sameGroup ? style["delim_t"] : ""
                line = terminator + style[command] + key[i].printed
                if i < leaf { output += line }
            }
            line += style["delim_" + String(leaf)]
            var indent = 0
            let pages = items[key]!
            let runs = try pageGroups(pages)
            let first = pages[0]
            // MakeIndex selects item_01/item_12 only when the parent has one
            // distinct input record (identical repeated records count once).
            previousHadOneRecord = pages.dropFirst().allSatisfy {
                $0.page == first.page && $0.marker == first.marker && $0.encapsulator.utf8.elementsEqual(first.encapsulator.utf8)
            }
            for (i, run) in runs.enumerated() {
                let part = run.rendered(using: style)
                if line.utf8.count + part.utf8.count + indent > style.lineLength {
                    output += line + "\n"
                    line = style["indent_space"]
                    indent = style.indentLength
                }
                line += part
                if i < runs.count - 1 { line += style["delim_n"] }
                guard output.utf8.count + line.utf8.count <= style.maximumOutputBytes else {
                    throw BarenError("Generated index exceeds 1 MiB")
                }
            }
            output += line
            previous = key
        }
        output += style["delim_t"] + style["postamble"]
        guard output.utf8.count <= style.maximumOutputBytes else { throw BarenError("Generated index exceeds 1 MiB") }
        return output
    }
}
