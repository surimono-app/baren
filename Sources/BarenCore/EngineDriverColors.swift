extension EngineJob {
    func driverColorSpecial(_ payload: String, at source: SourcePoint) throws -> DVIColorSpecial? {
        guard let instruction = DVIColorSpecial.parse(payload) else { return nil }
        guard instruction == .postScriptBlack else { return instruction }
        switch engineProfile {
        case .dvi: return .postScriptBlack
        case .standard:
            // pdfTeX's direct PDF backend ignores this exact dvips special.
            // Keep that finite, observed behavior distinct from DVI painting.
            return .ignoredPostScriptBlack
        case .pTeX, .upTeX:
            throw EngineDiagnostic(point: source,
                reason: "Raw PostScript black requires the latex or pdflatex profile")
        }
    }
}
