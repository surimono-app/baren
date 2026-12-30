/// One bounded page of vector artwork. This is a closed resource graph,
/// not a general PDF reader. Never dispatch PDF actions or load fonts,
/// profiles or files from names supplied by the document.
struct PDFVectorPage {
    enum Font: String {
        case helvetica = "/Helvetica", helveticaBold = "/Helvetica-Bold"
        case helveticaOblique = "/Helvetica-Oblique", helveticaBoldOblique = "/Helvetica-BoldOblique"
        case times = "/Times-Roman", symbol = "/Symbol", dingbats = "/ZapfDingbats"

        var usesLatinEncoding: Bool {
            switch self {
            case .helvetica, .helveticaBold, .helveticaOblique, .helveticaBoldOblique, .times: return true
            case .symbol, .dingbats: return false
            }
        }
    }
    struct Alpha: Equatable {
        let value: Double
        let stroke: Bool
    }
    let minorVersion, widthBP, heightBP: Int
    let content: [UInt8]
    let fonts: [String: Font]
    let alpha: [String: Alpha]
    var hasSRGB: Bool { importedStreamCount > 0 }
    let importedObjectCount, importedStreamCount, decodedBytes: Int
    static let streamLimit = 2 * ProjectInputs.fileLimit

    init(_ data: [UInt8], remaining: Int = Self.streamLimit) throws {
        let table = try PDFObjectTable(data)
        minorVersion = table.minorVersion
        var graph = Graph(table: table)
        try graph.info()
        var root = try graph.object(table.root)
        try root.expectAll("<<", "/Type", "/Catalog", "/Pages")
        let parent = try root.reference()
        try root.closeDictionary()
        var pages = try graph.object(parent)
        try pages.expectAll("<<", "/Type", "/Pages", "/Kids", "[")
        var page = try graph.object(pages.reference())
        try pages.expectAll("]", "/Count", "1", "/MediaBox", "[", "0", "0")
        widthBP = try pages.unsigned()
        heightBP = try pages.unsigned()
        guard (1...14400).contains(widthBP), (1...14400).contains(heightBP) else {
            throw BarenError("Unsupported PDF page dimensions")
        }
        try pages.expect("]")
        try pages.closeDictionary()
        try page.expectAll("<<", "/Type", "/Page", "/Parent")
        guard try page.reference() == parent else { throw BarenError("Invalid PDF page parent") }
        try page.expect("/Contents")
        var commands = try graph.object(page.reference())
        try page.expect("/Resources")
        var resources = try graph.object(page.reference())
        try page.closeDictionary()

        try resources.expectAll("<<", "/ProcSet", "[", "/PDF")
        _ = try resources.consume("/Text")
        try resources.expect("]")
        fonts = try graph.fonts(&resources)
        alpha = try graph.alpha(&resources)
        let budget = min(remaining, Self.streamLimit)
        let profileBytes = try graph.colorSpace(&resources, remaining: budget)
        // Only the verified ICC stream may be referenced. Fonts with
        // embedded programs or ToUnicode streams are rejected above.
        importedStreamCount = profileBytes > 0 ? 1 : 0
        try resources.closeDictionary()
        guard graph.visited.count == table.count else { throw BarenError("Unreferenced PDF objects") }
        // pdfTeX copies Info for PTEX.InfoDict, but writes the page's
        // Resources dictionary inline. Catalog, page tree, page, content
        // and the Resources container therefore do not get object numbers.
        importedObjectCount = table.count - 5
        try commands.expect("<<")
        guard budget > profileBytes else { throw BarenError("PDF figure stream budget exceeded") }
        content = try commands.stream(limit: budget - profileBytes)
        decodedBytes = profileBytes + content.count
    }

    private struct Graph {
        let table: PDFObjectTable
        var visited = Set<Int>()

        mutating func object(_ id: Int) throws -> PDFByteReader {
            guard visited.insert(id).inserted else { throw BarenError("Repeated PDF resource reference") }
            return try table.reader(id)
        }

        mutating func info() throws {
            guard let info = table.info else { return }
            var input = try object(info)
            try input.expect("<<")
            var keys: Set = ["/CreationDate", "/ModDate", "/Title", "/Producer", "/Creator", "/Author", "/Subject"]
            while !(try input.consume(">>")) {
                guard keys.remove(try input.token()) != nil else { throw BarenError("Unknown PDF information field") }
                input.skipSpace()
                try input.literal("(")
                guard let length = input.bytes.prefix(513).firstIndex(of: 41).map({ $0 - input.bytes.startIndex }),
                      try input.take(length).allSatisfy({ $0 >= 32 && $0 <= 126 && $0 != 40 && $0 != 92 }) else {
                    throw BarenError("Unsupported PDF information string")
                }
                try input.literal(")")
            }
            try input.finish()
        }

        mutating func fonts(_ input: inout PDFByteReader) throws -> [String: Font] {
            var fonts: [String: Font] = [:]
            guard try input.consume("/Font") else { return fonts }
            try input.expect("<<")
            var encoding: Int?
            while !(try input.consume(">>")) {
                let name = try input.resourceName("/F")
                var item = try object(input.reference())
                try item.expectAll("<<", "/Type", "/Font", "/Subtype", "/Type1", "/Name", name, "/BaseFont")
                guard let font = try Font(rawValue: item.token()), fonts[name] == nil else {
                    throw BarenError("Unsupported or duplicate PDF font")
                }
                if font.usesLatinEncoding {
                    try item.expect("/Encoding")
                    let id = try item.reference()
                    if let encoding {
                        guard encoding == id else { throw BarenError("Multiple PDF Latin encodings") }
                    } else {
                        try latinEncoding(id)
                        encoding = id
                    }
                }
                try item.closeDictionary()
                fonts[name] = font
            }
            return fonts
        }

        // R's ISOLatin1 encoding changes even ASCII slots 45 and 96.
        mutating func latinEncoding(_ id: Int) throws {
            var input = try object(id)
            try input.expectAll("<<", "/Type", "/Encoding", "/BaseEncoding", "/WinAnsiEncoding",
                                "/Differences", "[", "45", "/minus", "96", "/quoteleft",
                                "144", "/dotlessi", "/grave", "/acute", "/circumflex", "/tilde", "/macron",
                                "/breve", "/dotaccent", "/dieresis", "/.notdef", "/ring", "/cedilla",
                                "/.notdef", "/hungarumlaut", "/ogonek", "/caron", "/space", "]")
            try input.closeDictionary()
        }

        mutating func alpha(_ input: inout PDFByteReader) throws -> [String: Alpha] {
            var result: [String: Alpha] = [:]
            guard try input.consume("/ExtGState") else { return result }
            guard table.minorVersion >= 4 else {
                throw BarenError("Opacity requires a PDF 1.4 or later figure")
            }
            try input.expect("<<")
            while !(try input.consume(">>")) {
                let name = try input.resourceName("/GS")
                var item = try object(input.reference())
                try item.expectAll("<<", "/Type", "/ExtGState")
                let key = try item.token()
                guard key == "/ca" || key == "/CA", result[name] == nil,
                      let value = try PDFDrawing.decimal(item.token()), (0...1).contains(value) else {
                    throw BarenError("Invalid PDF graphics state")
                }
                result[name] = Alpha(value: value, stroke: key == "/CA")
                try item.closeDictionary()
            }
            return result
        }

        mutating func colorSpace(_ input: inout PDFByteReader, remaining: Int) throws -> Int {
            guard try input.consume("/ColorSpace") else { return 0 }
            try input.expectAll("<<", "/sRGB")
            var space = try object(input.reference())
            try input.expect(">>")
            try space.expectAll("[", "/ICCBased")
            var profile = try object(space.reference())
            try space.expect("]")
            try space.finish()
            try profile.expectAll("<<", "/Alternate", "/DeviceRGB", "/N", "3")
            let bytes = try profile.stream(limit: min(16_384, remaining))
            guard RGBDisplayProfile.accepts(bytes, requireSRGB: true) else {
                throw BarenError("Unsupported PDF RGB profile")
            }
            return bytes.count
        }
    }
}

private extension PDFByteReader {
    mutating func expectAll(_ tokens: String...) throws {
        for token in tokens { try expect(token) }
    }

    mutating func closeDictionary() throws {
        try expect(">>")
        try finish()
    }

    mutating func resourceName(_ prefix: String) throws -> String {
        let key = try token()
        guard key.hasPrefix(prefix), key.utf8.count > prefix.utf8.count,
              key.utf8.dropFirst(prefix.utf8.count).allSatisfy({ (48...57).contains($0) }) else {
            throw BarenError("Invalid PDF resource name")
        }
        return key
    }
}
