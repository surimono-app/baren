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

// A host may have another reader for an extensionless name. The driver
// still gets its full search first. Report only names it actually tried,
// never names recovered by parsing the text of an error.
struct GraphicsFileSearch {
    let base, include: TeXMeaning
    let extensions: String
    let probe, failure: SourcePoint
    var missed: [String] = []
    var missingStream: (number: Int, path: String)?

    // Confine this trace to one conditional lookup. Preserve the spelling
    // (including ./) and order. If it exceeds the host ceiling, opt out.
    final class Trace {
        private(set) var names: [String] = []
        private var full = false

        func miss(_ name: String) {
            if full { return }
            if names.count < 1024 { names.append(name) }
            else { names = []; full = true }
        }
    }
}

extension EngineJob {
    private func literalGraphicsName(_ name: String) -> String? {
        guard let macro = graphicsMacro(name), macro.prefix.isEmpty, macro.delimiters.isEmpty,
              macro.optionalFirst == nil, macro.documentArguments == nil,
              !macro.isProtected, !macro.isOuter, macro.body.count <= 1024 else { return nil }
        var value = ""
        for token in macro.body {
            guard !token.protected, !token.frozenRelax, case .character(let c, let category) = token.symbol,
                  category == 11 || category == 12 || (category == 10 && c == " ") else { return nil }
            value.unicodeScalars.append(c)
        }
        return value
    }

    private func graphicsFileSearch() -> GraphicsFileSearch? {
        guard project.permitsGraphicsSearch, loader.graphicsBindings != nil,
              let base = graphicsMacro("Gin@getbase"), let include = graphicsMacro("Ginclude@graphics"),
              let probe = base.body.first(where: { $0.symbol == .control("IfFileExists") }),
              let failure = include.body.first(where: { $0.symbol == .control("@latex@error") }),
              probe.point.file == "graphics.sty", failure.point.file == "graphics.sty",
              let list = graphicsMacro("Gin@extensions"), list.body.allSatisfy({ $0.point.file == "dvips.def" }),
              let extensions = literalGraphicsName("Gin@extensions"), !extensions.isEmpty else { return nil }
        return GraphicsFileSearch(base: .macro(base), include: .macro(include), extensions: extensions,
                                  probe: probe.point, failure: failure.point)
    }

    /// A different renderer must also protect the names of later figures.
    /// Only collect these keys on a rejected image or a failed lookup.
    var generatedGraphicNames: Set<String> {
        Set(io.files.keys).union(io.inherited.keys).union(io.convertedEPS.keys)
    }

    func graphicSearchMiss(at source: SourcePoint) -> TypesettingRequirement? {
        guard let search = loader.graphicsSearch, !search.missed.isEmpty, usesImplicitDVIPSDriver,
              sameMeaning(getMeaning(controlToken("Gin@getbase")), search.base,
                          leftSymbol: .control("Gin@getbase"), rightSymbol: .control("Gin@getbase")),
              sameMeaning(getMeaning(controlToken("Ginclude@graphics")), search.include,
                          leftSymbol: .control("Ginclude@graphics"), rightSymbol: .control("Ginclude@graphics")),
              let current = literalGraphicsName("Gin@extensions"),
              current.utf8.elementsEqual(search.extensions.utf8),
              let last = current.split(separator: ",").last, last.first == ".", last.count > 1,
              let request = literalGraphicsName("@curr@file"), !request.isEmpty,
              search.missed[0].utf8.elementsEqual((request + last).utf8) else { return nil }

        if source == search.failure {
            guard project.permitsGraphicsSearch,
                  sameMeaning(controlToken("Gin@ext"), controlToken("relax")),
                  sameMeaning(controlToken("filename@ext"), controlToken("relax")) else { return nil }
        } else {
            // For a dotted stem, graphics restores the original suffix and
            // attempts a bounding-box read after exhausting the driver list.
            // Only the driver's first failed open and matching EOF qualify.
            guard project.checkedMissingGraphic, let probe = search.missingStream,
                  probe.path.utf8.elementsEqual(request.utf8),
                  isGraphicsReaderOperation("@latex@error", in: "Gread@eps@aux", at: source),
                  sameMeaning(controlToken("Gin@extsaved"), controlToken("relax")),
                  let suffix = literalGraphicsName("Gin@savedext"), !suffix.isEmpty,
                  let ext = literalGraphicsName("Gin@ext"), ext.utf8.elementsEqual(("." + suffix).utf8),
                  request.hasSuffix(ext), !current.split(separator: ",").contains(Substring(ext)) else { return nil }
        }

        // Only the host knows how its filesystem compares spellings.
        // It needs the complete set of currently shadowed names (bounded
        // by the virtual output limits), never their contents.
        let generated = generatedGraphicNames
        guard generated.isDisjoint(with: ["graphics.sty", "graphicx.sty", "graphics.cfg", "dvips.def"]) else {
            return nil
        }
        var stems: [String] = []
        for name in search.missed {
            guard name.hasSuffix(last) else { return nil }
            stems.append(String(name.dropLast(last.count)))
        }
        return .implicitGraphicSearch(stems, generated: generated)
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
        isGraphicsReaderOperation("read", in: "Gread@eps@aux", at: source)
    }

    func isGraphicsReaderOperation(_ operation: String, in name: String, at source: SourcePoint) -> Bool {
        guard source.file == "graphics.sty", let scan = graphicsMacro(name),
              loader.graphicsReaders[name] != nil,
              scan.body.contains(where: { $0.point == source && $0.symbol == .control(operation) })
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
        loader.graphicsSearch = graphicsFileSearch()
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
