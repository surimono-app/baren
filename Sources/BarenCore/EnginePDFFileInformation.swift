extension EngineJob {
    /// Resolve the expanded file name in the same namespace as primitive
    /// input. Use the captured bytes, including BOMs, and never try to
    /// decode an image as TeX. Missing inputs give an empty expansion.
    func pdfFileInput(deferBranchAt depth: Int?, imageAt point: SourcePoint? = nil) throws -> ResolvedInput? {
        let tokens = try expandedPDFTokens(deferBranchAt: depth)
        // pdfTeX removes quotes but preserves spaces in general text.
        // Keep the octet spelling used by the format's UTF-8 scanner.
        var bytes: [UInt8] = []
        try spellTokens(tokens) { part, spelling in
            guard bytes.count <= 1024 else { return }
            if !state.categories.readsLuaScalars, spelling == .single,
               part.unicodeScalars.allSatisfy({ $0.value <= 255 }) {
                for scalar in part.unicodeScalars where scalar != "\"" {
                    bytes.append(UInt8(scalar.value))
                }
            } else {
                bytes.append(contentsOf: part.utf8.filter { $0 != 34 })
            }
        }
        if bytes.isEmpty { return nil }
        guard bytes.count <= 1024 else { throw fail("Filename exceeds 1024 bytes") }
        // The virtual tree has only UTF-8 names. A non-UTF-8 byte
        // sequence cannot denote an entry; do not repair or alias it.
        guard let name = String(validating: bytes, as: UTF8.self) else { return nil }
        // Check the supplied spelling before trying an implicit extension.
        do { _ = try ProjectInputs.relativePath(name) }
        catch let error as BarenError { throw fail(error) }
        guard let input = try primitiveInputCandidate(name)?.input else {
            // Metadata probes expand to nothing. A required image has a
            // different contract, but an empty or invalid name above is
            // still unrelated to project access.
            guard let point else { return nil }
            var diagnostic = fail("Missing PDF image input", at: point)
            diagnostic.requirement = .missingImageInput
            throw diagnostic
        }
        let use: TeXInputBudget.Use = input.file.hasPNGEnvelope(path: input.path) ? (point != nil ? .pngImage : .pngMetadata) : .data
        try chargeInput(input.file.byteCount, for: use)
        io.recordInput(input.path)
        return input
    }
}
