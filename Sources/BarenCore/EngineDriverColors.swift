extension EngineJob {
    func driverColorSpecial(_ payload: String, at source: SourcePoint) throws -> DVIColorSpecial? {
        guard let instruction = DVIColorSpecial.parse(payload) else { return nil }
        let ignored: DVIColorSpecial
        let description: String
        switch instruction {
        case .postScriptBlack:
            ignored = .ignoredPostScriptBlack
            description = "black"
        case .postScriptRGB(let rgb):
            ignored = .ignoredPostScriptRGB(rgb)
            description = "RGB"
        default: return instruction
        }
        switch engineProfile {
        case .dvi: return instruction
        case .standard, .pdfTeX:
            // pdfTeX's direct PDF backend ignores this exact dvips special.
            // Keep that finite, observed behavior distinct from DVI painting.
            return ignored
        case .pTeX, .upTeX:
            throw EngineDiagnostic(point: source,
                reason: "Raw PostScript \(description) requires the latex or pdflatex profile")
        }
    }
}
