// A page in Baren carries resolved drawing operations, never a raw PDF
// dictionary. Keep the forward references until they can be checked. Only
// resources whose complete meaning we can represent may finish the job.
struct PDFPageResources {
    enum Kind: String, CaseIterable {
        case colorSpace = "/ColorSpace"
        case pattern = "/Pattern"
        case graphicsState = "/ExtGState"
    }

    enum Object {
        case empty
        case uncoloredRGBPattern(String)
    }

    var reserved = 0
    var lastObject = 0
    var references: [Kind: Int] = [:]
    var objects: [Int: Object] = [:]

    mutating func install(_ text: String) -> Bool {
        guard references.isEmpty, let words = PDFWords.read(text) else { return false }
        var fields = words[...]
        var entries: [Kind: Int] = [:]
        while !fields.isEmpty {
            guard fields.count >= 4, let key = Kind(rawValue: fields.removeFirst()),
                  entries[key] == nil else { return false }
            let number = fields.removeFirst()
            guard let id = Int(number), number == String(id), id > 0, id <= reserved,
                  !entries.values.contains(id), fields.removeFirst() == "0", fields.removeFirst() == "R"
            else { return false }
            entries[key] = id
        }
        references = entries
        return true
    }

    mutating func resolve(_ id: Int, _ text: String) -> Bool {
        guard objects[id] == nil, references.values.contains(id) else { return false }
        guard let fields = PDFWords.read(text) else { return false }
        if fields == ["<<", ">>"] {
            objects[id] = .empty
            return true
        }
        guard references[.colorSpace] == id, fields.count == 7,
              fields[0] == "<<", fields[1].first == "/", fields[1].count > 1,
              fields[1].dropFirst().allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              fields[2...] == ["[", "/Pattern", "/DeviceRGB", "]", ">>"] else { return false }
        objects[id] = .uncoloredRGBPattern(fields[1])
        return true
    }
}

extension EngineJob {
    // pdfTeX uses scan_toks(false, true) for ordinary PDF extensions.
    // Resolve the closing brace during expansion, preserving protected
    // commands and token-register contents as in an expanded token list.
    func expandedPDFText() throws -> String {
        try spellTokens(expandedPDFTokens())
    }

    func expandedPDFTokens(deferBranchAt depth: Int? = nil) throws -> [TeXToken] {
        var opening = try expandedOperand("opening brace of PDF content", deferBranchAt: depth)
        while primitiveName(opening) == "relax" {
            opening = try expandedOperand("opening brace of PDF content", deferBranchAt: depth)
        }
        let isLeftBrace: Bool
        if case .alias(let original)? = getMeaning(opening) { isLeftBrace = original.category == 1 }
        else { isLeftBrace = opening.symbol.category == 1 }
        guard isLeftBrace || primitiveName(opening) == "bgroup" else {
            throw fail("Expected braced PDF content")
        }
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        return try expandedListBody(use: .expandedText, balanced: true)
    }

    func scanPDFObject(immediate: Bool, at source: SourcePoint) throws {
        // Restrict numbering to the initial reservations. Once output starts
        // the writer can also allocate objects for fonts, pages and images.
        // An open action allocates writer objects while being scanned.
        if !immediate, preamble, pdfImages.count == 0, pdfCatalogView?.destination == nil, pdfResources.references.isEmpty,
           pdfResources.reserved < PDFPageResources.Kind.allCases.count, try glueKeyword("reserveobjnum") {
            if let next = try nextExpanded(), !isScannedSpace(next) { try putBackExpanded(next) }
            pdfResources.reserved += 1
            pdfResources.lastObject = pdfResources.reserved
            return
        }
        if immediate, try glueKeyword("useobjnum") {
            let id = try integer()
            let text = try expandedPDFText()
            guard pdfResources.resolve(id, text) else {
                throw fail("Unsupported PDF page resource object \(id)", at: source)
            }
            // useobjnum updates the last number after scanning the body,
            // without allocating an object or changing the high-water mark.
            pdfResources.lastObject = id
            return
        }
        throw fail("Unsupported PDF object operation", at: source)
    }
}
