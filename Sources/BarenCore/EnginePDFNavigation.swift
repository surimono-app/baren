// Only typed navigation settings reach the output document. Other catalog
// entries and arbitrary action dictionaries require their own validation.
extension EngineJob {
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
