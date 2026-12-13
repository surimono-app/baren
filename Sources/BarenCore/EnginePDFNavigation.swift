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
        guard document, !isPackingStandardOutputLayer, !isPackingRunningHead,
              !isPackingRunningPageMaterial, !inMathMode,
              try glueKeyword("name") else {
            throw fail("Unsupported PDF destination context", at: source)
        }
        let name = try expandedPDFText()
        guard !name.isEmpty, name.utf8.count <= 256,
              !["pages", "baren-paper-style", "baren-document", "baren-document-view"].contains(name),
              name.utf8.allSatisfy({ byte in
                  switch byte {
                  // hyperref uses a literal '*' for unnumbered headings (section*.1).
                  case 42, 45, 46, 48...57, 58, 65...90, 95, 97...122: return true
                  default: return false
                  }
              }), try glueKeyword("xyz"), try !glueKeyword("zoom") else {
            throw fail("Unsupported PDF named destination", at: source)
        }
        try observePDFDestinationFeature(.target, at: source)
        return name
    }

    // Catalog extensions run immediately, even in an unshipped box. Keep
    // them on the job and validate the initial page against final output.
    func scanPDFCatalog(at source: SourcePoint) throws {
        guard let words = PDFWords.read(try expandedPDFText()) else {
            throw fail("Unsupported PDF catalog content", at: source)
        }
        var view = pdfCatalogView ?? DocumentView()
        if !words.isEmpty {
            guard words.count == 2, words[0] == "/PageMode", words[1].first == "/",
                  let mode = DocumentView.PageMode(rawValue: String(words[1].dropFirst())),
                  view.pageMode == nil else {
                throw fail("Unsupported or duplicate PDF catalog entry", at: source)
            }
            view.pageMode = mode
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
            view.destination = .init(page: Int(page), kind: kind,
                                     parameters: fields.dropFirst().map { _ in nil })
        }
        if view.pageMode != nil || view.destination != nil {
            try view.validate()
            pdfCatalogView = view
        }
    }
}
