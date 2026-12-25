package enum PDFMediaAxis: Sendable { case width, height, linkMargin }

/// Assignments to these pdfTeX primitives have ordinary TeX group scope.
struct PDFMediaRegisters: Equatable {
    var width: Int64?
    var height: Int64?
}

extension EngineJob {
    static let pdfTeXFormatPaper = PDFMediaRegisters(width: texDimension("210mm"), height: texDimension("297mm"))

    var usesPDFTeXFormatPaper: Bool {
        engineProfile.usesPDFTeXFormat && pageProfileActive && loader.loaded["baren.cls"] == nil
    }

    /// Explicit driver dimensions are captured at each shipout. They override
    /// the dimensions in the pinned pdfLaTeX format without reflowing the page.
    func resolveOutputMedia(_ document: PageDocument) throws -> PageDocument {
        if let initial = dviOutput.firstPagePaper, let stock = dviOutput.hdvipsPaper, initial != stock {
            throw fail("Conflicting physical first-page paper declarations")
        }
        let resolved = DVIPaperSpecial.resolve(document, initial: dviOutput.hdvipsPaper ?? dviOutput.firstPagePaper)
        let document = try DocumentViewSpecial.resolve(resolved.document, applies: acceptsHDvipsPositions)
        if let view = pdfCatalogView {
            guard document.documentView == nil else { throw fail("Conflicting document view settings") }
            try view.validate(pageCount: document.pages.count)
        }
        if let last = pdfPageLabels?.last, last.index >= document.pages.count {
            throw fail("PDF page label refers to a missing physical page")
        }
        // dvips performs a document-wide prescan. pdfTeX's direct PDF output
        // ignores papersize specials and uses its own shipout registers.
        let dviPaper = acceptsHDvipsPositions ? resolved.paper : nil
        // Only an active hdvips route needs the driver's named default.
        // Keep the logical class sheet separate from dvips' physical stock.
        let namedA4 = acceptsHDvipsPositions && dviPaper == nil && readerPageFrame == nil
            && (dviOutput.hdvipsFirstPage != nil || document.pages.contains { $0.rules.contains { $0.dviHyperref != nil } })
        let paper = usesPDFTeXFormatPaper || namedA4 ? Self.pdfTeXFormatPaper : PDFMediaRegisters()
        var remainingHatchSegments = 100_000
        let wrappers = pdfResources.hyperrefPageAnchors
        if usesHPDFTeXPackage || !wrappers.isEmpty {
            guard wrappers.map(\.page) == document.pages.indices.map(Optional.some) else {
                throw fail("Missing hpdftex declarations at physical shipout")
            }
        }
        var pageDestinations: Set<[UInt8]> = [], repeated: [String] = []
        let pages = try document.pages.enumerated().map { index, original in
            var page = original
            try attachHDvipsPrefix(to: &page, at: index, count: document.pages.count)
            // hyperref names a destination after the printed number of each
            // page. pdfTeX keeps the first page of a repeated name. Only these
            // names can repeat. The final check stops on any other duplicate.
            if !wrappers.isEmpty, let target = wrappers[index].target {
                if wrappers[index].namesPage, !pageDestinations.insert(Array(target.id.utf8)).inserted {
                    repeated.append(target.id)
                } else { page.anchors.insert(target, at: 0) }
            }
            let width = readerPageFrame != nil ? page.widthSP : (dviPaper?.width ?? page.mediaWidthSP ?? paper.width ?? page.widthSP)
            let height = readerPageFrame != nil ? page.heightSP : (dviPaper?.height ?? page.mediaHeightSP ?? paper.height ?? page.heightSP)
            guard width > 0, height > 0 else {
                throw BarenError("An automatic PDF page dimension derived from the shipped box is unsupported")
            }
            guard width <= 4000 * 65536, height <= 4000 * 65536 else {
                throw BarenError("PDF output paper exceeds the renderer's 4000pt dimension limit")
            }
            page.mediaWidthSP = width == page.widthSP ? nil : width
            page.mediaHeightSP = height == page.heightSP ? nil : height
            for (offset, reference) in page.pendingHatches.sorted(by: { $0.key < $1.key }) {
                let cell: HatchPattern
                switch reference {
                case .dvips(let id):
                    guard let definition = dviOutput.hatches[id], definition.firstPage <= index else {
                        throw fail("Missing PGF hatch declaration on this page")
                    }
                    cell = definition.cell
                case .pdf(let id):
                    guard let pattern = pdfResources.cell(id) else { throw fail("Missing PDF hatch resource") }
                    cell = pattern
                }
                guard page.paths?.indices.contains(offset) == true,
                      let region = page.paths?[offset], region.style != .stroke else {
                    throw fail("Missing hatch geometry")
                }
                page.paths?[offset] = try cell.strokes(in: region, heightSP: height, remaining: &remainingHatchSegments)
            }
            page.pendingHatches = [:]
            if page.rules.contains(where: { $0.dviHyperref != nil }) { try page.retainDVIBoxRanges() }
            return page
        }
        if let metadata = dviOutput.metadata {
            guard engineProfile == .dvi, document.pdfMetadataXML == nil, metadata.page > 0, metadata.page <= pages.count,
                  dviOutput.hdvipsFirstPage == nil || dviOutput.hdvipsFirstPage?.omitsDocumentInfo == true else {
                throw fail("Conflicting or misplaced dvips XMP metadata")
            }
        }
        var warnings = repeated.prefix(5).map {
            "pdfTeX warning (ext4): destination with the same identifier (name{\($0)}) has been already used, duplicate ignored"
        }
        if repeated.count > 5 {
            warnings.append("pdfTeX warning: \(repeated.count - 5) more duplicate page destination(s) ignored")
        }
        return PageDocument(version: document.version, units: document.units, producer: document.producer,
                            pages: pages, inputs: document.inputs, messages: document.messages + warnings,
                            dviHeaderFiles: document.dviHeaderFiles,
                            dviPGFPrologs: document.dviPGFPrologs,
                            pdfGlyphToUnicodeMappings: document.pdfGlyphToUnicodeMappings,
                            pdfGenerateUnicode: document.pdfGenerateUnicode, pdfInfo: document.pdfInfo,
                            pdfMetadataXML: dviOutput.metadata?.xml ?? document.pdfMetadataXML,
                            documentView: pdfCatalogView ?? document.documentView,
                            dviEmptyCatalogPuts: document.dviEmptyCatalogPuts,
                            dviCatalogPuts: document.dviCatalogPuts,
                            dviMetadataPage: dviOutput.metadata?.page,
                            dviHyperrefDefaultA4: namedA4 ? true : nil)
    }
}
