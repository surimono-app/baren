// The page probe exposes anchor IDs, not their creating commands. Never
// reserve an object at scan time: a box may be discarded, copied or
// shipped out of order. Retain bounded origin data only for distinguishing
// mixed labels and destinations when a later image needs a number.
struct PDFAnchorOrigins {
    enum Kind { case label, destination, ambiguous }

    private var kinds: [String: Kind] = [:]
    private var remainingBytes = 1_048_576
    private(set) var complete = true

    mutating func note(_ kind: Kind, _ name: String) {
        guard complete else { return }
        if let previous = kinds[name] {
            if previous != kind { kinds[name] = .ambiguous }
        } else if kinds.count < 8192, name.utf8.count <= remainingBytes {
            remainingBytes -= name.utf8.count
            kinds[name] = kind
        } else {
            // Do not impose new limits on jobs that never need this
            // distinction. Stop only if a mixed lookup is required.
            complete = false
            kinds.removeAll()
        }
    }

    subscript(_ name: String) -> Kind { kinds[name] ?? .ambiguous }
}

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
        case patterns([Int: Int])
        case uncoloredRGBPattern(String)
    }

    struct Header {
        var major: Int64
        var minor: Int64
        var compressObjects: Bool
        var compressImports: Bool
    }

    // The first real PDF write fixes the format. Reserving object numbers
    // alone does not. The first compressible object consumes an additional
    // number for the stream, which holds up to 100 objects.
    var header: Header?
    var information: [String: String] = [:]
    struct Metadata {
        let number: Int
        let xml: String
        var installed = false
    }
    var metadata: Metadata?
    var outlines: [PDFOutline] = []
    var outlineBytes = 0
    // A named destination has a single object, whether first mentioned
    // by an outline, a shipped GoTo action, or the destination itself.
    var namedDestinations: Set<String> = []
    var anchorOrigins = PDFAnchorOrigins()
    private var writtenDestinations: Set<String> = []
    private var usedLinkReservations: Set<Int> = []
    private var extraLinkObjects = 0
    private var writtenLinks = 0
    var navigationObjects: Int {
        3 * outlines.count + namedDestinations.count + linkReservations + extraLinkObjects
    }

    mutating func includeDestination(_ target: PageAnchor) {
        namedDestinations.insert(target.id)
        writtenDestinations.insert(target.id)
    }

    mutating func includeLink(_ boundary: PDFLinkBoundary) {
        guard let start = boundary.start else { return }
        // A copied start or an extra line gets its own annotation. A
        // discarded start has a reservation but no compressed dictionary.
        if boundary.continuation != nil || !usedLinkReservations.insert(start.reservation).inserted {
            extraLinkObjects += 1
        }
        writtenLinks += 1
        if start.uri == nil { namedDestinations.insert(start.target) }
    }
    // One entry for every physical hpdftex wrapper. A disabled page anchor
    // is a real wrapper with no destination, not a missing shipout.
    var hyperrefPageAnchors: [HyperrefPageAnchor] = []
    func objectStreamCount(including images: PDFImageWrites, hasOpenAction: Bool) -> Int {
        guard let header, header.compressObjects else { return 0 }
        // Imported PDF objects and the PNG transparency group require
        // level two, while local form dictionaries already use level one.
        let written = images.formCount + (header.compressImports ? images.importedDictionaries : 0)
        // /Page and /Resources are compressible. The page content stream
        // is not. Parents and fonts are only reserved until finalization.
        let total = objects.count + written + writtenLinks + writtenDestinations.count
            + 2 * (images.pages + outlines.count) + (hasOpenAction ? 1 : 0)
        return (total + 99) / 100
    }

    var reserved = 0
    var lastObject = 0
    // pdfTeX reserves an annotation object while scanning a start, even
    // in a discarded box. Copies receive their extra objects at shipout.
    var linkReservations = 0
    var lastLink: Int? = 0
    var references: [Kind: Int] = [:]
    var objects: [Int: Object] = [:]
    var hatches: [Int: HatchPattern] = [:]
    var hatchUses = Set<Int>()

    // PGF writes its page dictionaries at the end. Validate even a
    // selection that was restored before any paint took place.
    var resolved: Bool {
        guard objects.count == reserved else { return false }
        if hatches.isEmpty { return hatchUses.isEmpty }
        guard let space = references[.colorSpace],
              case .uncoloredRGBPattern("/pgfprgb") = objects[space],
              let table = references[.pattern], case .patterns(let entries) = objects[table] else { return false }
        return Set(entries.values) == Set(hatches.keys) && hatchUses.isSubset(of: entries.keys)
    }

    func cell(_ name: Int) -> HatchPattern? {
        guard let id = references[.pattern], case .patterns(let entries) = objects[id],
              let number = entries[name] else { return nil }
        return hatches[number]
    }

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
        if references[.pattern] == id, fields.first == "<<", fields.last == ">>" {
            var pairs = fields.dropFirst().dropLast()
            var names: [Int: Int] = [:]
            while !pairs.isEmpty {
                guard pairs.count >= 4, names.count < 256 else { return false }
                let name = pairs.removeFirst(), token = pairs.removeFirst()
                guard name.first == "/", let key = HatchPattern.number(String(name.dropFirst())),
                      names[key] == nil, let object = Int(token), String(object) == token,
                      hatches[object] != nil, pairs.removeFirst() == "0", pairs.removeFirst() == "R"
                else { return false }
                names[key] = object
            }
            objects[id] = .patterns(names)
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
        try expandedBracedTokens("PDF content", deferBranchAt: depth)
    }

    func expandedBracedTokens(_ context: String, deferBranchAt depth: Int?) throws -> [TeXToken] {
        var opening = try expandedOperand("opening brace of " + context, deferBranchAt: depth)
        while primitiveName(opening) == "relax" {
            opening = try expandedOperand("opening brace of " + context, deferBranchAt: depth)
        }
        let isLeftBrace: Bool
        if case .alias(let original)? = getMeaning(opening) { isLeftBrace = original.category == 1 }
        else { isLeftBrace = opening.symbol.category == 1 }
        guard isLeftBrace || primitiveName(opening) == "bgroup" else {
            throw fail("Expected braced " + context)
        }
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        return try expandedListBody(use: .expandedText, balanced: true)
    }

    // A catalog page action reserves one compressible dictionary and
    // refers to the page object. Once the page ships, its number is
    // already part of pageObjects and must not be counted a second time.
    func nextPDFObjectNumber() -> Int {
        let written = pdfImages.written
        let target = pdfCatalogView?.destination?.page
        let actionObjects = target.map { $0 > written.pages ? 2 : 1 } ?? 0
        let streams = pdfResources.objectStreamCount(including: written, hasOpenAction: target != nil)
        let previous = pdfResources.reserved + pdfResources.navigationObjects
        let assets = pdfImages.count + pdfResources.hatches.count + (pdfResources.metadata == nil ? 0 : 1) + written.count
        return previous + streams + actionObjects + assets + written.pageObjects + 1
    }

    func checkPDFHeader(at source: SourcePoint) throws {
        let params = state.pdfIntegerParameters
        let major = params.majorVersion, minor = params.minorVersion
        guard major >= 1, (0...9).contains(minor) else { throw fail("Invalid PDF version", at: source) }
        if let header = pdfResources.header {
            guard header.major == major, header.minor == minor else {
                throw fail("PDF version changed after output started", at: source)
            }
        } else {
            let compressed = (major > 1 || minor >= 5) && params.objectCompression > 0
            pdfResources.header = .init(major: major, minor: minor, compressObjects: compressed,
                                        compressImports: compressed && params.objectCompression >= 2)
        }
    }

    private func scanPDFMetadata(at source: SourcePoint) throws {
        guard pdfResources.metadata == nil, !isPackingRunningHead, !inMathMode,
              !isPackingHyperrefPageAnchor, !isMeasuringNativeColumn else {
            throw fail("Duplicate or misplaced PDF metadata stream", at: source)
        }
        // No metadata dictionary or object syntax passes to the writer.
        // Keep the expanded bytes intact, including packet padding and BOM.
        let bytes = try pdfStringOperand(deferBranchAt: nil)
        guard !bytes.isEmpty, bytes.allSatisfy({ $0 >= 32 || $0 == 9 || $0 == 10 || $0 == 13 }),
              let xml = String(validating: bytes, as: UTF8.self) else {
            throw fail("Expected UTF-8 PDF metadata", at: source)
        }
        if let context = standardOutputPageContext {
            if context.transition.physicalPageIndex != 0 {
                // The current page is still in its output routine. Count only
                // earlier physical pages, even if the builder queued more.
                // Unlike a body image scan this runs during page counter
                // actions, with the standard output dimensions installed.
                guard context.executingLastPageLayer, isPackingStandardOutputLayer,
                      let index = context.transition.physicalPageIndex, let pages = shipoutBoxes?.physicalPages,
                      index > 0, index <= pages.count, index >= pdfImages.written.pages,
                      pdfResources.hatches.isEmpty, !isRunningNativeCustomOutput, !isPackingRunningPageMaterial,
                      pdfDestinationFeatures.intersection([.logicalAnchor, .link]).isEmpty else {
                    throw fail("PDF metadata numbering after an earlier shipout is unsupported", at: source)
                }
                try includeShippedPDFObjects(pages.prefix(index), at: source)
            }
        } else if !preamble {
            try advanceLayoutProbe()
            guard pageProbe?.physicalShipoutCount == 0, !dviOutput.firstHookChecked else {
                throw fail("PDF metadata numbering after an earlier shipout is unsupported", at: source)
            }
        }
        try checkPDFHeader(at: source)
        let number = nextPDFObjectNumber()
        pdfResources.metadata = .init(number: number, xml: xml)
        pdfResources.lastObject = number
    }

    func scanPDFObject(immediate: Bool, at source: SourcePoint) throws {
        // Restrict numbering to the initial reservations. Once output starts
        // the writer can also allocate objects for fonts, pages and images.
        // An open action allocates writer objects while being scanned.
        if !immediate, preamble, pdfResources.metadata == nil, pdfResources.outlines.isEmpty, pdfImages.count == 0, pdfResources.hatches.isEmpty,
           pdfCatalogView?.destination == nil, pdfResources.references.isEmpty,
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
            try checkPDFHeader(at: source)
            // This is the reserved dictionary number. A new object stream
            // consumes its own internal number without changing pdflastobj.
            pdfResources.lastObject = id
            return
        }
        if immediate, try glueKeyword("stream"), try glueKeyword("attr") {
            let attributes = try expandedPDFText()
            if let keys = PDFWords.read(attributes),
               keys == ["/Type", "/Metadata", "/Subtype", "/XML"] ||
               keys == ["/Subtype", "/XML", "/Type", "/Metadata"] {
                try scanPDFMetadata(at: source)
                return
            }
            guard !isPackingRunningHead, !isPackingStandardOutputLayer, !inMathMode,
                  pdfResources.references[.pattern] != nil, pdfResources.references[.colorSpace] != nil,
                  pdfResources.hatches.count < 256,
                  let cell = try HatchPattern.pdf(attributes: attributes, stream: expandedPDFText()) else {
                throw fail("Unsupported PDF tiling pattern stream", at: source)
            }
            try checkPDFHeader(at: source)
            let id = try nextPDFAssetID(at: source, pattern: true)
            pdfResources.hatches[id] = cell
            pdfResources.lastObject = id
            return
        }
        throw fail("Unsupported PDF object operation", at: source)
    }
}
