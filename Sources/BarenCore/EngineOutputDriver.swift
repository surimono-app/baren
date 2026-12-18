// The direct driver installs format aliases in the order below. The
// pdfoutput parameter also exists in DVI mode and is outside this set.
enum DirectPDFPrimitives {
    static let names = [
        "pdfcolorstack", "pdfsave", "pdfrestore", "pdfsetmatrix",
        "pdflastximage", "pdflastximagepages", "pdfximage", "pdfrefximage",
        "pdflastxform", "pdfxform", "pdfrefxform",
        "pdflastobj", "pdfobj", "pdfpageresources", "pdfliteral", "pdfcatalog", "pdfdest"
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

    // Recheck the current selection when a captured token executes. Neither
    // a redefined driver nor an explicit dvips request opts in to this path.
    private var usesImplicitDVIPSTransforms: Bool {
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

    func captureGraphicsTransforms() {
        loader.graphicsBindings = usesImplicitDVIPSTransforms ? GraphicsDriverBindings(macro: graphicsMacro) : nil
    }

    func allowsGraphicsTransform(_ operation: GraphicsTransformSpecial) -> Bool {
        if engineProfile == .dvi { return true }
        return usesImplicitDVIPSTransforms && loader.graphicsBindings?.accepts(operation) == true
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
        return selected
    }
}
