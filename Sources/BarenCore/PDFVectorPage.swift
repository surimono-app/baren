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
        let budget = min(remaining, Self.streamLimit)
        let leaf = try graph.page(budget: budget)
        widthBP = leaf.media.width
        heightBP = leaf.media.height
        fonts = leaf.resources.fonts
        alpha = leaf.resources.alpha
        let profileBytes = leaf.resources.profileBytes
        importedStreamCount = profileBytes > 0 ? 1 : 0
        guard budget > profileBytes else { throw BarenError("PDF figure stream budget exceeded") }
        var commands = try graph.object(leaf.contents)
        try commands.expect("<<")
        content = try commands.stream(limit: budget - profileBytes) { try graph.length($0) }
        guard graph.visited.count == table.count else { throw BarenError("Unreferenced PDF objects") }
        importedObjectCount = graph.importedCount
        decodedBytes = profileBytes + content.count
    }

    private struct Resources {
        var fonts: [String: Font] = [:]
        var alpha: [String: Alpha] = [:]
        var profileBytes = 0
    }

    private struct Media {
        let width, height: Int

        init(_ input: inout PDFByteReader) throws {
            try input.expectAll("[", "0", "0")
            width = try input.unsigned()
            height = try input.unsigned()
            guard (1...14400).contains(width), (1...14400).contains(height) else {
                throw BarenError("Unsupported PDF page dimensions")
            }
            try input.expect("]")
        }
    }

    private struct Leaf {
        let media: Media
        let contents: Int
        let resources: Resources
    }

    private struct Graph {
        let table: PDFObjectTable
        var visited = Set<Int>()

        mutating func object(_ id: Int) throws -> PDFByteReader {
            guard visited.insert(id).inserted else { throw BarenError("Repeated PDF resource reference") }
            return try table.reader(id)
        }

        // pdfTeX reads the page tree, the top-level Resources dictionary,
        // the contents and its indirect length without copying those objects.
        // Count only the referenced resources and the optional Info dictionary.
        var importedCount = 0

        mutating func copiedObject(_ id: Int) throws -> PDFByteReader {
            let reader = try object(id)
            importedCount += 1
            return reader
        }

        mutating func length(_ id: Int) throws -> Int {
            var input = try object(id)
            let value = try input.unsigned()
            try input.finish()
            return value
        }

        mutating func catalog() throws -> Int {
            var input = try object(table.root)
            try input.expect("<<")
            var keys: Set = ["/Type", "/Pages"]
            var parent: Int?
            while let key = try input.key(&keys) {
                if key == "/Type" { try input.expect("/Catalog") }
                else { parent = try input.reference() }
            }
            try input.finish()
            guard keys.isEmpty, let parent else { throw BarenError("Incomplete PDF catalog") }
            return parent
        }

        mutating func page(budget: Int) throws -> Leaf {
            let parent = try catalog()
            var input = try object(parent)
            try input.expect("<<")
            var keys: Set = ["/Type", "/Count", "/Kids", "/MediaBox"]
            var child: Int?
            var inherited: Media?
            while let key = try input.key(&keys) {
                switch key {
                case "/Type": try input.expect("/Pages")
                case "/Count": try input.expect("1")
                case "/Kids":
                    try input.expect("[")
                    child = try input.reference()
                    try input.expect("]")
                default: inherited = try Media(&input)
                }
            }
            try input.finish()
            guard !keys.contains("/Type"), !keys.contains("/Count"), let child else {
                throw BarenError("Incomplete PDF page tree")
            }
            var page = try object(child)
            try page.expect("<<")
            var fields: Set = ["/Type", "/Parent", "/Contents", "/Resources", "/MediaBox"]
            var contents: Int?
            var resources: Resources?
            var media = inherited
            while let key = try page.key(&fields) {
                switch key {
                case "/Type": try page.expect("/Page")
                case "/Parent":
                    guard try page.reference() == parent else { throw BarenError("Invalid PDF page parent") }
                case "/Contents": contents = try page.reference()
                case "/MediaBox": media = try Media(&page)
                default:
                    if try page.consume("<<") {
                        resources = try resourceDictionary(&page, budget: budget)
                    } else {
                        var dictionary = try object(page.reference())
                        try dictionary.expect("<<")
                        resources = try resourceDictionary(&dictionary, budget: budget)
                        try dictionary.finish()
                    }
                }
            }
            try page.finish()
            guard !fields.contains("/Type"), !fields.contains("/Parent"), let media, let contents, let resources else {
                throw BarenError("Incomplete PDF page")
            }
            return Leaf(media: media, contents: contents, resources: resources)
        }

        mutating func resourceDictionary(_ input: inout PDFByteReader, budget: Int) throws -> Resources {
            var resources = Resources()
            var keys: Set = ["/ProcSet", "/Font", "/ExtGState", "/ColorSpace"]
            while let key = try input.key(&keys) {
                switch key {
                case "/Font": resources.fonts = try fonts(&input)
                case "/ExtGState": resources.alpha = try alpha(&input)
                case "/ColorSpace": resources.profileBytes = try colorSpace(&input, remaining: budget)
                default:
                    // ProcSet describes legacy PostScript resources. It never
                    // enables an operator or authorizes an external lookup.
                    var names: Set = ["/PDF", "/Text", "/ImageB", "/ImageC", "/ImageI"]
                    try input.expect("[")
                    while !(try input.consume("]")) {
                        guard names.remove(try input.token()) != nil else { throw BarenError("Unsupported PDF ProcSet") }
                    }
                }
            }
            return resources
        }

        mutating func info() throws {
            guard let info = table.info else { return }
            var input = try copiedObject(info)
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
            try input.expect("<<")
            var encoding: Int?
            while !(try input.consume(">>")) {
                let name = try input.resourceName("/F")
                var item = try copiedObject(input.reference())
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
            var input = try copiedObject(id)
            try input.expectAll("<<", "/Type", "/Encoding", "/BaseEncoding", "/WinAnsiEncoding",
                                "/Differences", "[", "45", "/minus", "96", "/quoteleft",
                                "144", "/dotlessi", "/grave", "/acute", "/circumflex", "/tilde", "/macron",
                                "/breve", "/dotaccent", "/dieresis", "/.notdef", "/ring", "/cedilla",
                                "/.notdef", "/hungarumlaut", "/ogonek", "/caron", "/space", "]")
            try input.closeDictionary()
        }

        mutating func alpha(_ input: inout PDFByteReader) throws -> [String: Alpha] {
            var result: [String: Alpha] = [:]
            guard table.minorVersion >= 4 else {
                throw BarenError("Opacity requires a PDF 1.4 or later figure")
            }
            try input.expect("<<")
            while !(try input.consume(">>")) {
                let name = try input.resourceName("/GS")
                var item = try copiedObject(input.reference())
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
            try input.expectAll("<<", "/sRGB")
            var space = try copiedObject(input.reference())
            try input.expect(">>")
            try space.expectAll("[", "/ICCBased")
            var profile = try copiedObject(space.reference())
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
