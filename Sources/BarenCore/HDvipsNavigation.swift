// hdvips /OUT and the PageLabels number tree. The scanner accepts the
// driver's literal forms only. No source PostScript survives into Page IR.
struct HDvipsOutline: Codable, Equatable, Sendable {
    // pdfmark counts immediate children. A negative count closes the branch.
    let count: Int
    let nameHex, titleHex: String

    func operands() throws -> (HyperrefDestinationName, HyperrefStringBytes) {
        let name = try HyperrefDestinationName(hex: nameHex)
        let title = try HDvipsDocumentInfo.checkedText(titleHex)
        guard (-65_535...65_535).contains(count), !name.bytes.isEmpty, !name.bytes.contains(0),
              !title.bytes.isEmpty else { throw BarenError("Invalid hdvips outline entry") }
        return (name, title)
    }
}

struct HDvipsPageLabel: Codable, Equatable, Sendable {
    enum Style: String, Codable, Sendable {
        case decimal = "D", roman = "r", upperRoman = "R", alpha = "a", upperAlpha = "A"
        case blank
    }

    let index: Int // zero-based physical page
    let style: Style
    let start: Int

    static func check(_ entries: [Self]) throws {
        let error = BarenError("Invalid hdvips page labels")
        guard entries.first?.index == 0, entries.count <= 4096 else { throw error }
        var previous = -1
        for row in entries {
            guard row.index > previous, row.index < 65_535, (1...2_147_483_647).contains(row.start),
                  row.style != .blank || row.start == 1 else { throw error }
            previous = row.index
        }
    }

    var declaration: String {
        let base = style == .blank ? "/P()" : "/S/" + style.rawValue
        let offset = start == 1 ? "" : " /St " + String(start)
        return String(index) + "<<" + base + offset + ">>"
    }
}

enum HDvipsNavigation {
    case outline(HDvipsOutline)
    case pageLabels([HDvipsPageLabel])

    static func parse(_ text: String) throws -> Self? {
        guard text.contains("/OUT") || text.contains("/PageLabels") else { return nil }
        typealias Token = HyperrefPositionTokens.Token
        let raw = text.utf8.drop(while: { [UInt8(0), 9, 10, 12, 13, 32].contains($0) })
        guard raw.starts(with: "ps:SDict".utf8) else { return nil }
        var reader = HyperrefPositionTokens(bytes: Array(raw), allowDictionary: true)
        func atom(_ s: String) -> Token { .atom(Array(s.utf8)) }
        func name(_ s: String) -> Token { .name(Array(s.utf8)) }
        guard try reader.next() == atom("ps:SDict"), try reader.next() == atom("begin"),
              try reader.next() == .delimiter(91) else { return nil }
        let error = BarenError("Unsupported hdvips navigation instruction")
        func expect(_ token: Token) throws {
            guard try reader.next() == token else { throw error }
        }
        func integer(_ token: Token?, signed: Bool = false) throws -> Int {
            guard case .atom(let word) = token, !word.isEmpty, word.count <= 11 else { throw error }
            let digits = signed && word.first == 45 ? word.dropFirst() : word[...]
            guard !digits.isEmpty, digits.allSatisfy({ (48...57).contains($0) }),
                  let value = Int(String(decoding: word, as: UTF8.self)) else { throw error }
            return value
        }
        func literal() throws -> String {
            guard case .string(let bytes) = try reader.next() else { throw error }
            return try HyperrefStringBytes(bytes).hex
        }
        let first = try reader.next()
        guard first == name("Count") || first == .delimiter(123) else { return nil }
        guard reader.bytes.count <= 131_072 else { throw BarenError("Excessive hdvips navigation payload") }
        let result: Self
        if first == name("Count") {
            let count = try integer(reader.next(), signed: true)
            try expect(name("Dest"))
            let destination = try literal()
            try expect(atom("cvn"))
            try expect(name("Title"))
            let entry = try HDvipsOutline(count: count, nameHex: destination, titleHex: literal())
            _ = try entry.operands()
            try expect(name("OUT"))
            result = .outline(entry)
        } else if first == .delimiter(123), text.contains("/PageLabels") {
            try expect(atom("Catalog"))
            try expect(.delimiter(125))
            try expect(.openDictionary)
            try expect(name("PageLabels"))
            try expect(.openDictionary)
            try expect(name("Nums"))
            try expect(.delimiter(91))
            var entries: [HDvipsPageLabel] = []
            while true {
                let token = try reader.next()
                if token == .delimiter(93) { break }
                guard entries.count < 4096 else { throw error }
                let index = try integer(token)
                try expect(.openDictionary)
                let key = try reader.next()
                let style: HDvipsPageLabel.Style
                if key == name("P") {
                    try expect(.string([]))
                    style = .blank
                } else {
                    guard key == name("S"), case .name(let code) = try reader.next(),
                          code.count == 1, let value = HDvipsPageLabel.Style(rawValue: String(decoding: code, as: UTF8.self))
                    else { throw error }
                    style = value
                }
                var start = 1
                let tail = try reader.next()
                if tail == name("St"), style != .blank {
                    start = try integer(reader.next())
                    try expect(.closeDictionary)
                } else if tail != .closeDictionary { throw error }
                entries.append(HDvipsPageLabel(index: index, style: style, start: start))
            }
            try expect(.closeDictionary)
            try expect(.closeDictionary)
            try expect(name("PUT"))
            try HDvipsPageLabel.check(entries)
            result = .pageLabels(entries)
        } else { return nil }
        try expect(atom("pdfmark"))
        try expect(atom("end"))
        guard try reader.next() == nil else { throw error }
        return result
    }
}

// Validate in the order of shipped whatsits. The input may discard or copy
// boxed declarations, and a bookmark can precede its target by many pages.
struct HDvipsNavigationState {
    private var remaining: [Int] = []
    private var references: [(HyperrefDestinationName, SourcePoint)] = []
    private var lastLabel: (Int, SourcePoint)?

    mutating func emit(_ node: DVIHyperrefSpecial) throws -> String? {
        guard node.kind == .outline || node.kind == .pageLabels else { return nil }
        let error = BarenError("Invalid hdvips navigation operands")
        guard node.pageOffset == nil, node.documentInfo == nil, node.operand == nil,
              node.nameHex == nil else { throw error }
        switch (node.kind, node.outline, node.pageLabels) {
        case (.outline, let entry?, nil):
            let (name, title) = try entry.operands()
            guard references.count < 65_535 else { throw BarenError("Too many hdvips outlines") }
            if !remaining.isEmpty { remaining[remaining.count - 1] -= 1 }
            if entry.count != 0 {
                guard remaining.count < 64 else { throw BarenError("Excessive hdvips outline depth") }
                remaining.append(abs(entry.count))
            }
            while remaining.last == 0 { remaining.removeLast() }
            references.append((name, node.source))
            return "ps:SDict begin [/Count " + String(entry.count) + "/Dest (" + name.octal
                + ") cvn/Title (" + title.octal + ") /OUT pdfmark end"
        case (.pageLabels, nil, let labels?):
            try HDvipsPageLabel.check(labels)
            guard lastLabel == nil, let row = labels.last else { throw error }
            lastLabel = (row.index, node.source)
            return "ps:SDict begin [ {Catalog} <</PageLabels<</Nums[" +
                labels.map(\.declaration).joined() + "]>>>> /PUT pdfmark end"
        default: throw error
        }
    }

    func finish(pages: Int, destinations: HyperrefDestinationTable) throws {
        if !remaining.isEmpty, let last = references.last {
            throw EngineDiagnostic(point: last.1, reason: "Incomplete hdvips outline tree")
        }
        for (name, point) in references where destinations.values[name] == nil {
            throw EngineDiagnostic(point: point, reason: "Missing hdvips outline destination")
        }
        if let (last, point) = lastLabel, last >= pages {
            throw EngineDiagnostic(point: point, reason: "Page label refers to a missing physical page")
        }
    }
}
