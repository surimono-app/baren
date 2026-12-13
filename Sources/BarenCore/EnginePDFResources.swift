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
    func scanPDFObject(immediate: Bool, at source: SourcePoint) throws {
        // Restrict numbering to the initial reservations. Once output starts
        // the writer can also allocate objects for fonts, pages and images.
        if !immediate, preamble, pdfResources.references.isEmpty,
           pdfResources.reserved < PDFPageResources.Kind.allCases.count, try glueKeyword("reserveobjnum") {
            if let next = try nextExpanded(), !isScannedSpace(next) { try putBackExpanded(next) }
            pdfResources.reserved += 1
            return
        }
        if immediate, try glueKeyword("useobjnum") {
            let id = try integer()
            let text = try spellTokens(expandList(generalText()))
            guard pdfResources.resolve(id, text) else {
                throw fail("Unsupported PDF page resource object \(id)", at: source)
            }
            return
        }
        throw fail("Unsupported PDF object operation", at: source)
    }
}
