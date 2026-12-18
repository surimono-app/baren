// Direct pdfTeX document information is cumulative, including commands in
// boxes that will never ship. Store text only, never an arbitrary dictionary.
extension EngineJob {
    func scanPDFInfo(at source: SourcePoint) throws {
        // pdfTeX in DVI mode warns *before* scanning the expanded general
        // text. Expansion still has observable effects, including errors.
        guard engineProfile == .pdfTeX else {
            try recordTranscript(#"pdfTeX warning (\pdfinfo): not allowed in DVI mode (\pdfoutput <= 0); ignoring it"#)
            _ = try expandedPDFTokens()
            return
        }
        let payload = try expandedPDFText()
        do {
            try pdfResources.addInformation(payload)
        } catch {
            throw fail("Unsupported or duplicate PDF document information", at: source)
        }
    }
}

extension PDFPageResources {
    private static let informationKeys: Set<String> = [
        "Author", "Title", "Subject", "Creator", "Keywords", "Producer", "TemplateVersion"
    ]

    mutating func addInformation(_ payload: String) throws {
        let invalid = BarenError("Invalid PDF document information")
        guard payload.utf8.count <= 32_768, payload.utf8.allSatisfy({ $0 < 128 }) else { throw invalid }
        // The supported literal strings share the PDF/PostScript escape rules
        // used for hyperref's document fields, including octal UTF-16BE text.
        var scanner = HyperrefPositionTokens(bytes: Array(payload.utf8))
        var fields = information
        while let token = try scanner.next() {
            guard case .name(let rawName) = token else { throw invalid }
            let name = String(decoding: rawName, as: UTF8.self)
            guard Self.informationKeys.contains(name), fields[name] == nil,
                  case .string(let bytes)? = try scanner.next(),
                  let value = try HyperrefStringBytes(bytes).documentText else { throw invalid }
            fields[name] = value
        }
        information = fields
    }
}
