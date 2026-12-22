// The direct driver installs format aliases in the order below. The
// pdfoutput parameter is outside this set. In DVI mode pdfinfo also
// exists, but it only warns and scans its argument.
enum DirectPDFPrimitives {
    // Declaration order is also the alias installation order.
    enum GraphicsState: String, CaseIterable {
        case save = "pdfsave"
        case restore = "pdfrestore"
        case setMatrix = "pdfsetmatrix"
    }

    static let names = ["pdfcolorstack"] + GraphicsState.allCases.map(\.rawValue) + [
        "pdflastximage", "pdflastximagepages", "pdfximage", "pdfrefximage",
        "pdflastxform", "pdfxform", "pdfrefxform",
        "pdflastobj", "pdfobj", "pdfpageresources", "pdfliteral", "pdfcatalog", "pdfinfo", "pdfdest", "pdfoutline",
        "pdfstartlink", "pdfendlink", "pdflastlink"
    ]
    static let spellings = Set(names)
}

/// Only the special tokens in the driver's paired macros select implicit
/// transforms. The captured source positions follow aliases and copied boxes.
struct GraphicsDriverBindings {
    private struct Pair {
        let start, end: SourcePoint

        init?(_ start: TeXMacro?, _ end: TeXMacro?) {
            func origin(_ macro: TeXMacro?) -> SourcePoint? {
                guard let macro, macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
                      macro.documentArguments == nil, !macro.isOuter, !macro.isProtected,
                      let first = macro.body.first, first.symbol == .control("special"),
                      !first.protected, !first.frozenRelax,
                      first.point.file == "dvips.def" else { return nil }
                return first.point
            }
            guard let start = origin(start), let end = origin(end), start != end else { return nil }
            self.start = start
            self.end = end
        }
    }

    private let rotation: Pair?
    private let scale: Pair?

    init(macro: (String) -> TeXMacro?) {
        rotation = Pair(macro("Grot@start"), macro("Grot@end"))
        scale = Pair(macro("Gscale@start"), macro("Gscale@end"))
    }

    func accepts(_ operation: GraphicsTransformSpecial) -> Bool {
        switch operation.body {
        case .begin: return operation.source == rotation?.start
        case .end: return operation.source == rotation?.end
        case .beginScale: return operation.source == scale?.start
        case .endScale: return operation.source == scale?.end
        case .pdfSave, .matrix, .scaleMatrix, .imageMatrix: return false
        }
    }
}

private extension LaTeXLoader {
    var requestsDVIStockDriver: Bool {
        let options: Set<String> = ["dvips", "xdvi", "oztex"]
        return !(loaded["graphics.sty"] ?? []).isDisjoint(with: options) ||
            globalOptions.contains { options.contains($0.key) }
    }
}

extension EngineJob {
    // geometry can run its real PDF page-size callback even while the rest of
    // the format uses DVI macros. Preserve every explicit driver selection.
    func selectGeometryOutputDriver() {
        if usesPDFTeXFormatPaper, loader.loaded["geometry.sty"] != nil,
           sameMeaning(controlToken("Gm@driver"), controlToken("@empty")),
           let driver = getMeaning(controlToken("Gm@pdftex")) {
            assign(.control("Gm@driver"), driver, global: false)
        }
    }

    private func graphicsMacro(_ name: String) -> TeXMacro? {
        guard case .macro(let macro)? = getMeaning(controlToken(name)) else { return nil }
        return macro
    }

    // A driver can route unknown image extensions to the EPS reader.
    // Identify the actual read token, not an arbitrary stream in a document
    // that happens to use graphics or an input with a .png suffix.
    func isEPSBoundingBoxRead(at source: SourcePoint) -> Bool {
        guard source.file == "graphics.sty", let scan = graphicsMacro("Gread@eps@aux"),
              loader.graphicsReaders["Gread@eps@aux"] != nil,
              scan.body.contains(where: { $0.point == source && $0.symbol == .control("read") })
        else { return false }
        // Expanding a definition into its replacement text can keep the
        // exact original read token while adding document-specific actions.
        return loader.graphicsReaders.allSatisfy { name, original in
            let key = TeXSymbol.control(name)
            return sameMeaning(getMeaning(controlToken(name)), original, leftSymbol: key, rightSymbol: key)
        }
    }

    func hostRejectsEPSScan(of path: String) -> Bool {
        // Generated files shadow the host's snapshot under the same name.
        guard loader.graphicsBindings != nil, usesImplicitDVIPSDriver else { return false }
        for name in [path, "graphics.sty", "graphicx.sty", "graphics.cfg", "dvips.def"] {
            if io.files[name] != nil || io.inherited[name] != nil || io.convertedEPS[name] != nil { return false }
        }
        return project.rejectsEPSScan(of: path)
    }

    // Recheck the current selection when a captured token executes. Neither
    // a redefined driver nor an explicit dvips request opts in to this path.
    private var usesImplicitDVIPSDriver: Bool {
        let name = "dvips.def"
        guard engineProfile == .standard, !loader.requestsDVIStockDriver,
              let driver = graphicsMacro("Gin@driver"),
              driver.prefix.isEmpty, driver.delimiters.isEmpty, driver.optionalFirst == nil,
              driver.documentArguments == nil, !driver.isLong, !driver.isOuter, !driver.isProtected,
              driver.body.count == name.utf8.count else { return false }
        return zip(driver.body, name.unicodeScalars).allSatisfy { token, scalar in
            !token.protected && !token.frozenRelax &&
            token.symbol == .character(scalar, scalar == "." ? 12 : 11)
        }
    }

    func captureGraphicsDriver() {
        loader.graphicsReaders.removeAll()
        for name in ["Gread@eps", "Gread@generic", "Gread@generic@aux", "Gread@eps@aux"] {
            if let definition = getMeaning(controlToken(name)) {
                loader.graphicsReaders[name] = definition
            }
        }
        loader.graphicsBindings = usesImplicitDVIPSDriver ? GraphicsDriverBindings(macro: graphicsMacro) : nil
    }

    func allowsGraphicsTransform(_ operation: GraphicsTransformSpecial) -> Bool {
        if engineProfile == .dvi { return true }
        return usesImplicitDVIPSDriver && loader.graphicsBindings?.accepts(operation) == true
    }

    func executePDFGraphicsState(_ change: DirectPDFPrimitives.GraphicsState, at source: SourcePoint) throws {
        guard !isPackingStandardOutputLayer, !isPackingRunningHead else {
            throw fail("PDF graphics state in a running head or shipout layer is unsupported", at: source)
        }
        // A vertical whatsit needs its own node in the page builder, with
        // the final glue adjustment and possible transfer to box 255.
        // Only horizontal lists retain the graphics origin through packing.
        guard try inHorizontalList() else {
            throw fail("PDF graphics state requires a horizontal list", at: source)
        }
        let operation: GraphicsTransformSpecial.Body
        switch change {
        case .save: operation = .pdfSave
        case .restore: operation = .end
        case .setMatrix:
            operation = try readPDFMatrix(at: source)
            try observePDFDestinationFeature(.matrix, at: source)
        }
        let node = GraphicsTransformSpecial(body: operation, source: source)
        emit(.pgfSpecial(PGFSpecial(body: .pageTransform(node), source: source), source))
    }

    private func readPDFMatrix(at source: SourcePoint) throws -> GraphicsTransformSpecial.Body {
        guard try expandedOperand("PDF matrix").symbol.category == 1 else {
            throw fail("Expected a braced PDF matrix", at: source)
        }
        let payload = try spellTokens(expandList(groupBody()))
        do {
            return try GraphicsTransformSpecial.pdfMatrix(payload, at: source)
        } catch {
            guard !pdfImages.images.isEmpty, payload.utf8.count <= 1024,
                  let matrix = PDFRasterMatrix(payload) else { throw error }
            return .imageMatrix(matrix)
        }
    }

    func executePDFLiteral(at source: SourcePoint) throws {
        guard !isPackingStandardOutputLayer, !isPackingRunningHead, !inMathMode, try inHorizontalList() else {
            throw fail("A PDF drawing literal requires a horizontal list", at: source)
        }
        let commands = try PDFDrawing.parse(expandedPDFText(), at: source)
        for case .hatch(let id, _) in commands { pdfResources.hatchUses.insert(id) }
        let body = PGFSpecial.Body.pdfLiteral(commands)
        emit(.pgfSpecial(PGFSpecial(body: body, source: source), source))
    }

    // The graphics driver also computes stock in a begin-document callback.
    // Our DVI-format macros select dvips.def by default. Its conditional stock
    // calculation corresponds to the one in pdftex.def at normal magnification.
    func applyPDFStockDriver(_ material: [TeXToken], at source: SourcePoint) throws -> Bool {
        let driver = source.file.split(separator: "/").last
        guard usesPDFTeXFormatPaper, document, beginningDocument,
              driver == "geometry.sty" || driver == "dvips.def" else { return false }
        let paper = try readDVIPaper(material, expected: nil, allowLandscape: driver == "geometry.sty")
        if driver == "dvips.def" {
            guard engineProfile != .pdfTeX else { return false }
            // An author who explicitly selected dvips asked for DVI specials;
            // pdfTeX ignores that stock declaration when writing a physical PDF.
            if loader.requestsDVIStockDriver { return true }
        }
        if driver == "dvips.def", let width = paper?.width, let height = paper?.height {
            try setDimension("pdfpagewidth", width, global: false)
            try setDimension("pdfpageheight", height, global: false)
        }
        return true
    }

    func validateFirstPageDVI(width: Int64, height: Int64) throws {
        let material = dviOutput.takeFirstPageMaterial()
        let useIndependentStock = (usesPDFTeXFormatPaper && readerPageFrame == nil) || engineProfile == .dvi
        dviOutput.firstPagePaper = try readDVIPaper(material, expected: useIndependentStock ? nil : (width, height))
    }

    private func readDVIPaper(_ material: [TeXToken], expected: (width: Int64, height: Int64)?,
                              allowLandscape: Bool = false) throws -> PDFMediaRegisters? {
        var selected: PDFMediaRegisters?
        var expectsPalette = false
        try scanArgument(material) {
            let outerGroups = saved.count, outerConditions = conditions.count
            while let token = try nextExpanded(ordinaryExecution: true) {
                if token.symbol.category == 10 || primitiveName(token) == "relax" { continue }
                // dvips.def selects stock or paper dimensions inside a group.
                // Only balanced groups and the metadata special may execute here.
                if primitiveName(token) == "begingroup" {
                    guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
                    beginGroup(.semiSimple, semi: true)
                    continue
                }
                if primitiveName(token) == "endgroup" {
                    guard saved.count > outerGroups else { throw fail("Unexpected DVI end group") }
                    state = saved.removeLast()
                    groups.removeLast()
                    continue
                }
                guard primitiveName(token) == "special" else {
                    throw EngineDiagnostic(point: token.point, reason: "Unsupported first-page DVI material")
                }
                let declaration = try textArg()
                if expectsPalette {
                    guard declaration == "header=" + colorProloguePath else {
                        throw fail("Missing xcolor prologue dictionary header", at: token.point)
                    }
                    try dviOutput.colorPrologue.registerHeaders()
                    expectsPalette = false
                    continue
                }
                if engineProfile == .dvi, declaration == "header=xcolor.pro" {
                    expectsPalette = true
                    continue
                }
                if allowLandscape && declaration == "! /landplus90 true store" {
                    // geometry's dvips landscape switch rotates PostScript coordinates.
                    // In PDF/SVG coordinates the paper dimensions already include this rotation.
                    continue
                }
                guard let paper = try dviPaperSpecial(declaration, at: token.point) else {
                    throw EngineDiagnostic(point: token.point, reason: "Unsupported first-page DVI special: " + declaration)
                }
                let w = paper.widthSP, h = paper.heightSP
                if let expected {
                    let fromManuscript = manuscriptPaperBeforeReaderFrame.map { $0.width == w && $0.height == h } ?? false
                    guard (w == expected.width && h == expected.height) || fromManuscript else {
                        throw EngineDiagnostic(point: token.point, reason: "DVI papersize differs from the first page's physical sheet")
                    }
                }
                selected = PDFMediaRegisters(width: w, height: h)
            }
            guard saved.count == outerGroups, conditions.count == outerConditions else {
                throw fail("Unbalanced first-page DVI material")
            }
        }
        guard !expectsPalette else { throw fail("Missing xcolor prologue dictionary header") }
        return selected
    }
}
