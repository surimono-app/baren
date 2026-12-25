/// A dvips paper declaration is a shipped whatsit, not a scoped TeX register.
/// The driver's prescan uses the last declaration in the final DVI page order.
package struct DVIPaperSpecial: Sendable, Equatable {
    let widthSP: Int64
    let heightSP: Int64
    let source: SourcePoint

    /// Remove driver-only markers after boxes, floats and math have reached
    /// their final positions. Discarded boxes never enter this scan.
    static func resolve(_ document: PageDocument, initial: PDFMediaRegisters?)
        -> (document: PageDocument, paper: PDFMediaRegisters?) {
        var selected = initial
        let pages = document.pages.map { original in
            guard original.rules.contains(where: { $0.dviPaper != nil }) else { return original }
            var page = original
            var indices: [Int] = []
            var rules: [PageRule] = []
            for rule in original.rules {
                indices.append(rules.count)
                if rule.dviPaper == nil { rules.append(rule) }
            }
            let order = original.paintOrder
                ?? original.rules.indices.map { PaintStep(kind: "rule", index: $0) }
                 + original.runs.indices.map { PaintStep(kind: "run", index: $0) }
            page.paintOrder = order.compactMap { step in
                guard step.kind == "rule" else { return step }
                if let special = original.rules[step.index].dviPaper {
                    selected = PDFMediaRegisters(width: special.widthSP, height: special.heightSP)
                    return nil
                }
                return PaintStep(kind: "rule", index: indices[step.index])
            }
            page.rules = rules
            return page
        }
        return (PageDocument(version: document.version, units: document.units, producer: document.producer,
                             pages: pages, inputs: document.inputs, messages: document.messages,
                             dviHeaderFiles: document.dviHeaderFiles,
                             dviPGFPrologs: document.dviPGFPrologs,
                             pdfGlyphToUnicodeMappings: document.pdfGlyphToUnicodeMappings,
                             pdfGenerateUnicode: document.pdfGenerateUnicode, pdfInfo: document.pdfInfo,
                             pdfMetadataXML: document.pdfMetadataXML,
                             documentView: document.documentView,
                             dviEmptyCatalogPuts: document.dviEmptyCatalogPuts,
                             dviCatalogPuts: document.dviCatalogPuts), selected)
    }
}

extension EngineJob {
    func dviPaperSpecial(_ payload: String, at source: SourcePoint) throws -> DVIPaperSpecial? {
        let declaration = payload.drop(while: { $0.isWhitespace })
        guard declaration.hasPrefix("papersize=") else { return nil }
        let parts = declaration.dropFirst("papersize=".count).split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            throw EngineDiagnostic(point: source, reason: "Expected two DVI paper dimensions")
        }
        func dimension(_ text: Substring) throws -> Int64 {
            let trimmed = text.drop(while: { $0.isWhitespace }).reversed().drop(while: { $0.isWhitespace }).reversed()
            let value = String(trimmed)
            let unit = String(value.suffix(2))
            let number = value.dropLast(2).drop(while: { $0.isWhitespace })
                .reversed().drop(while: { $0.isWhitespace }).reversed()
            let coefficient = String(number)
            let digits = coefficient.first == "+" || coefficient.first == "-" ? coefficient.dropFirst() : coefficient[...]
            guard ["pt", "pc", "in", "bp", "cm", "mm", "dd", "cc", "sp"].contains(unit),
                  digits.contains(where: { $0 >= "0" && $0 <= "9" }),
                  digits.allSatisfy({ $0 == "." || ($0 >= "0" && $0 <= "9") }),
                  digits.filter({ $0 == "." }).count <= 1 else {
                throw EngineDiagnostic(point: source, reason: "Expected a literal DVI paper dimension with a physical unit")
            }
            let result = try plainDimension(symbolList(value, source))
            guard result > 0, result <= 4000 * 65536 else {
                throw EngineDiagnostic(point: source, reason: "DVI paper dimension is outside the renderer's 0–4000pt range")
            }
            return result
        }
        return try DVIPaperSpecial(widthSP: dimension(parts[0]), heightSP: dimension(parts[1]), source: source)
    }
}
