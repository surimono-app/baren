/// Document-wide declarations emitted by the DVI backend. These belong to
/// the physical output of a job, outside TeX groups and local box builders.
struct DVIOutputState {
    private var firstPageMaterial: [TeXToken] = []
    // nil means the hook has not run. A hook producing no headers has run.
    private var firstPageHeaders: [String]?
    var colorPrologue = DVIColorPrologue()
    var metadata: (page: Int, xml: String)?
    var firstPagePaper: PDFMediaRegisters?
    var hdvipsPaper: PDFMediaRegisters?
    var hdvipsFirstPage: DVIHyperrefSpecial?
    var hdvipsPagePatches: [HDvipsPagePatch] = []
    private(set) var pgfPrologs: [Int] = []
    private(set) var hatches: [Int: (firstPage: Int, cell: HatchPattern)] = [:]

    var hasPendingMaterial: Bool { !firstPageMaterial.isEmpty }
    var firstHookChecked: Bool { firstPageHeaders != nil }
    var headerFiles: [String] { firstPageHeaders ?? [] }
    var hasFirstPageWrapper: Bool { hasPendingMaterial || !headerFiles.isEmpty }

    mutating func appendFirstPageMaterial(_ material: [TeXToken]) -> Bool {
        guard firstPageMaterial.count + material.count <= 250_000 else { return false }
        firstPageMaterial += material
        return true
    }

    mutating func takeFirstPageMaterial() -> [TeXToken] {
        let material = firstPageMaterial
        firstPageMaterial.removeAll()
        return material
    }

    mutating func finishFirstHook(headers: [String]) {
        firstPageHeaders = headers
    }

    mutating func appendPrologs(background: [Int], foreground: [Int]) -> Bool {
        guard pgfPrologs.count + background.count + foreground.count <= 1024 else { return false }
        // Hooks execute foreground first. The physical list prepends the
        // background and appends the foreground around the shipped body.
        pgfPrologs += background
        pgfPrologs += foreground
        return true
    }

    mutating func registerHatch(_ id: Int, cell: HatchPattern, page: Int) throws {
        if let prior = hatches[id] {
            guard prior.cell == cell else { throw BarenError("Conflicting PGF hatch definitions") }
        } else {
            guard hatches.count < 256 else { throw BarenError("PGF hatch definition limit exceeded") }
            hatches[id] = (page, cell)
        }
    }
}

extension EngineJob {
    func validateFirstPhysicalShipoutHook() throws {
        guard !dviOutput.firstHookChecked else { return }
        let name = "shipout/firstpage"
        let registered = hookRegistry[name] ?? DocumentHook()
        guard registered.phase != .completed else { return }
        let reversed = registered.declaredReversed ?? false
        let labels = try orderedLabels(registered.names, for: name, reversed: reversed)
        let contributions = registered.contributions(labels: labels, reversed: reversed) + registered.nextContributions
        let headers = usesHDvipsPackage || usesHPDFTeXPackage
            ? try runHyperrefFirstPage(contributions)
            : try standardDVIHeaders(contributions)
        // A normal hook remains available for later manual invocations, but
        // its next-use contributions have been consumed by this invocation.
        hookRegistry.clearNext(name)
        dviOutput.finishFirstHook(headers: headers)
        // The shipout code calls this ordinary hook only on its first page.
        // It does not mark a generic one-time hook complete: registrations
        // made after that page remain dormant, as in the original kernel.
    }

    func isStandardDVIHeader(_ payload: String) -> Bool {
        let fields = payload.split(separator: "=", omittingEmptySubsequences: false)
        return fields.count == 2 && fields[0].split(separator: " ") == ["header"]
            && fields[1].split(separator: " ") == ["l3backend-dvips.pro"]
    }

    private func standardDVIHeaders(_ contributions: [DocumentHook.Contribution]) throws -> [String] {
        var headers: [String] = []
        for contribution in contributions where !contribution.tokens.isEmpty {
            guard !contribution.usesArguments else {
                throw fail("Unsupported shipout/firstpage hook at first physical shipout")
            }
            try scanArgument(contribution.tokens) {
                let conditionDepth = conditions.count
                while let token = try nextExpanded(ordinaryExecution: true) {
                    if token.symbol.category == 10 || primitiveName(token) == "relax" { continue }
                    guard engineProfile != .pdfTeX, primitiveName(token) == "special" else {
                        throw fail("Unsupported shipout/firstpage hook at first physical shipout")
                    }
                    let payload = try textArg()
                    guard isStandardDVIHeader(payload), headers.count < 1024 else {
                        throw fail("Unsupported shipout/firstpage hook at first physical shipout")
                    }
                    headers.append("l3backend-dvips.pro")
                }
                guard conditions.count == conditionDepth else {
                    throw fail("Unsupported shipout/firstpage hook at first physical shipout")
                }
            }
        }
        return headers
    }
}
