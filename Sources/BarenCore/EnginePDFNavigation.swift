// A plain XYZ destination uses the current point. Under a PDF matrix,
// pdfTeX also applies the destination margin at shipout. Until that
// combination is representable, reject it in any order, even across boxes.
struct PDFDestinationFeatures: OptionSet {
    let rawValue: UInt8
    static let target = Self(rawValue: 1)
    static let margin = Self(rawValue: 2)
    static let matrix = Self(rawValue: 4)
    static let link = Self(rawValue: 8)
    static let linkMargin = Self(rawValue: 16)
    static let namedXYZ = Self(rawValue: 32)
    // A built-in label or hypertarget is not a pdfTeX object reservation.
    static let logicalAnchor = Self(rawValue: 64)
    // Unlike a plain LaTeX label, a built-in target or raw-TeX
    // anchor has no unambiguous mapping to a physical PDF object.
    static let unclassifiedAnchor = Self(rawValue: 128)
}

// Only typed navigation settings reach the output document. Other catalog
// entries and arbitrary action dictionaries require their own validation.
extension EngineJob {
    func observePDFDestinationFeature(_ feature: PDFDestinationFeatures, at source: SourcePoint) throws {
        guard engineProfile == .pdfTeX else { return }
        pdfDestinationFeatures.insert(feature)
        // Built-in text links cannot express an expanded annotation rectangle.
        // A register assignment may occur after a link was packed in a box.
        if pdfDestinationFeatures.contains([.link, .linkMargin]) {
            throw fail("A nonzero PDF link margin with a text link is unsupported", at: source)
        }
        if pdfDestinationFeatures.contains([.target, .margin, .matrix]) {
            throw fail("A nonzero PDF destination margin with a PDF matrix is unsupported", at: source)
        }
    }

    // Each box keeps its own node. The enclosing list determines the final
    // page and coordinates. An unused box contributes no destination.
    func scanPDFDestination(at source: SourcePoint) throws -> String {
        guard document, !isPackingStandardOutputLayer || isPackingHyperrefPageAnchor, !isPackingRunningHead,
              !isPackingRunningPageMaterial, !inMathMode,
              try glueKeyword("name") else {
            throw fail("Unsupported PDF destination context", at: source)
        }
        let name = try expandedPDFText()
        guard PDFLinkAnnotation.validName(name), try glueKeyword("xyz"), try !glueKeyword("zoom") else {
            throw fail("Unsupported PDF named destination", at: source)
        }
        try observePDFDestinationFeature([.target, .namedXYZ], at: source)
        if engineProfile == .pdfTeX { pdfResources.anchorOrigins.note(.destination, name) }
        return name
    }

    // pdfTeX checks a freshly scanned destination against already shipped
    // objects before choosing a mathchoice branch. All four alternatives
    // can warn, but none should create a second destination node. Pending
    // marks, logical labels, copies of boxes and output routines still go
    // through the normal ownership and shipout checks.
    func discardShippedMathDestination(_ name: String, at source: SourcePoint) throws -> Bool {
        guard innerMathList != nil, !horizontalBoxGroups.isEmpty,
              groups.contains(where: { $0.kind == .mathChoice }),
              !pdfDestinationFeatures.contains(.logicalAnchor), state.customOutputAt == nil,
              !isRunningNativeCustomOutput, !isMeasuringNativeColumn, io.shippingPage == nil,
              !isPackingStandardOutputLayer, !isApplyingPageCounterActions,
              let builder = pageProbe, builder.ownsDestination(name),
              let pages = builder.shippedPDFPages else { return false }
        for page in pages {
            try spend()
            var found = false
            for anchor in page.anchors {
                try spend()
                if anchor.id == name { found = true; break }
            }
            guard found else { continue }
            guard duplicateMathDestinations < 1000 else {
                throw fail("Too many duplicate PDF destinations", at: source)
            }
            duplicateMathDestinations += 1
            messages.append("pdfTeX warning (ext4): destination with the same identifier (name{\(name)}) has been already used, duplicate ignored")
            return true
        }
        return false
    }

    // Catalog extensions run immediately, even in an unshipped box. Keep
    // them on the job and validate the initial page against final output.
    func scanPDFCatalog(at source: SourcePoint) throws {
        let tokens = try expandedPDFTokens()
        var text = try spellTokens(tokens)
        var declared: [PDFPageLabel]?, labels: [PDFPageLabel]?
        if text.contains("/PageLabels") {
            // A prefix can have the raw bytes of a PDF string, which the
            // spelled text would encode a second time.
            let bytes = try driverStringBytes(tokens)
            do {
                if let entry = try PDFPageLabel.take(from: bytes) { (declared, text) = entry }
            } catch let error as BarenError { throw fail(error.description, at: source) }
        }
        guard let words = PDFWords.read(text, catalogStrings: true) else {
            throw fail("Unsupported PDF catalog content", at: source)
        }
        var view = pdfCatalogView ?? DocumentView()
        var entries = words.makeIterator()
        while let key = entries.next() {
            switch key {
            case "/Metadata":
                guard let metadata = pdfResources.metadata, !metadata.installed,
                      entries.next() == String(metadata.number), entries.next() == "0", entries.next() == "R" else {
                    throw fail("Invalid or duplicate PDF catalog metadata reference", at: source)
                }
                pdfResources.metadata?.installed = true
            case "/PageMode" where view.pageMode == nil:
                guard let name = entries.next(), name.first == "/",
                      let mode = DocumentView.PageMode(rawValue: String(name.dropFirst())) else {
                    throw fail("Unsupported PDF page mode", at: source)
                }
                view.pageMode = mode
            case "/Lang" where view.language == nil:
                guard let name = entries.next(), name.first == "(", name.last == ")" else {
                    throw fail("Unsupported PDF catalog language", at: source)
                }
                view.language = String(name.dropFirst().dropLast())
            case "/ViewerPreferences" where view.displayDocTitle == nil:
                guard entries.next() == "<<", entries.next() == "/DisplayDocTitle",
                      let value = entries.next(), value == "true" || value == "false", entries.next() == ">>" else {
                    throw fail("Unsupported PDF viewer preferences", at: source)
                }
                view.displayDocTitle = value == "true"
            case "/PageLabels" where declared != nil && pdfPageLabels == nil:
                swap(&labels, &declared)
            default:
                throw fail("Unsupported or duplicate PDF catalog entry", at: source)
            }
        }
        if try glueKeyword("openaction") {
            guard view.destination == nil else { throw fail("Duplicate PDF open action", at: source) }
            guard try glueKeyword("goto"), try glueKeyword("page") else {
                throw fail("Unsupported PDF open action", at: source)
            }
            let page = try integer()
            guard page > 0, page <= 65_535,
                  let fields = PDFWords.read(try expandedPDFText()),
                  let first = fields.first, first.first == "/",
                  let kind = DocumentView.Destination.Kind(rawValue: String(first.dropFirst())),
                  fields.dropFirst().allSatisfy({ $0 == "null" }) else {
                throw fail("Unsupported PDF open destination", at: source)
            }
            // pdfTeX writes the action immediately and reserves the
            // destination page even if it has not shipped yet.
            try checkPDFHeader(at: source)
            view.destination = .init(page: Int(page), kind: kind,
                                     parameters: fields.dropFirst().map { _ in nil })
        }
        if let labels { pdfPageLabels = labels }
        if !view.isEmpty {
            try view.validate()
            pdfCatalogView = view
        }
    }
}
