// NFSS font definition files describe size ranges separately for each face.
// Keep the physical TFM name selected by the file all the way to Page IR.
struct NFSSMathSizes: Equatable, Sendable {
    let text, script, scriptscript: Int64

    func size(_ style: MathStyle) -> Int64 {
        switch style {
        case .text, .display: return text
        case .script: return script
        case .scriptscript: return scriptscript
        }
    }
}

struct NFSSSelectionKey: Hashable {
    let descriptor: String
    let size: Int64
}

struct NFSSFamilySetup {
    // An omitted assignment leaves an already loaded physical font intact.
    var hyphen: Int?
    var skew: UInt8?
}

struct NFSSPhysicalFont: Equatable, Sendable {
    let name: String
    let sizeSP: Int64
    let hyphen: Int
    let skew: UInt8?
}

struct NFSSMathFonts: Equatable, Sendable {
    let text, script, scriptscript: NFSSPhysicalFont

    func font(_ style: MathStyle) -> NFSSPhysicalFont {
        switch style {
        case .display, .text: return text
        case .script: return script
        case .scriptscript: return scriptscript
        }
    }
}

extension EngineJob {
    static func isLatinModernFamily(_ name: String) -> Bool {
        ["lmr", "lmss", "lmtt", "lmvtt", "lmm", "lmsy", "lmex"].contains(name)
    }

    static func hasDeclaredFontFamily(_ family: String) -> Bool {
        isLatinModernFamily(family) || family == "ptm" || family == "ppl" || family == "pcr" ||
            family == "phv" || family == "cmtt" ||
            family == "msa" || family == "eur" || family == TXTextRing.font || family == FontAwesomeFree.family ||
            NewTXFonts.declarations[family] != nil
    }

    static func isStockTextFamily(_ family: String) -> Bool {
        ["cmr", "cmss", "cmtt"].contains(family)
    }

    static func isStockMathFamily(encoding: String, family: String) -> Bool {
        (encoding == "OML" && family == "cmm") || (encoding == "OMS" && family == "cmsy") ||
            (encoding == "OMX" && family == "cmex")
    }

    func declaredTextFace(_ physical: String, family: String, encoding: String) throws -> TextFace {
        if let supported = NewTXFonts.declarations[family] {
            guard encoding == "OT1" || encoding == "T1", supported[encoding]?.contains(physical) == true else {
                throw fail("Unavailable NewTX text font mapping: " + family + "/" + physical)
            }
            return .computerModern(physical)
        }
        if family == FontAwesomeFree.family || FontAwesomeFree.names.contains(physical) {
            guard family == FontAwesomeFree.family, encoding == "U", FontAwesomeFree.names.contains(physical) else {
                throw fail("Unavailable Font Awesome text mapping")
            }
            return .computerModern(physical)
        }
        if family == TXTextRing.font || physical == TXTextRing.font {
            guard family == TXTextRing.font, physical == TXTextRing.font else {
                throw fail("Unavailable TX symbol font mapping")
            }
            return .computerModern(physical)
        }
        if family == "eur" {
            guard EulerRomanText.names.contains(physical) else { throw fail("Unavailable Euler Roman font: " + physical) }
            return .computerModern(physical)
        }
        if family == "msa" {
            guard StockTextFace.amsTextNames.contains(physical) else {
                throw fail("Unavailable AMSa text font: " + physical)
            }
            return .computerModern(physical)
        }
        if Self.isStockTextFamily(family) {
            guard try StockTextFace.catalog.get()[physical] != nil else { throw fail("Missing stock TFM: " + physical) }
            return .computerModern(physical)
        }
        if family == "pcr" {
            guard let face = PSNFSSCourierFace(rawValue: physical), encoding == (face.isT1 ? "T1" : "OT1") else {
                throw fail("Unavailable PSNFSS Courier font: " + encoding + "/" + physical)
            }
            return .psnfssCourier(face)
        }
        if family == "phv" {
            guard let face = PSNFSSHelveticaFace(rawValue: physical), encoding == (face.isT1 ? "T1" : "OT1") else {
                throw fail("Unavailable PSNFSS Helvetica font: " + encoding + "/" + physical)
            }
            return .psnfssHelvetica(face)
        }
        if family == "ppl" {
            guard let face = PSNFSSPalatinoFace(rawValue: physical) else {
                throw fail("Unavailable PSNFSS Palatino font: " + physical)
            }
            return .psnfssPalatino(face)
        }
        if family == "ptm" {
            guard let face = PSNFSSTimesFace(rawValue: physical) else {
                throw fail("Unavailable PSNFSS Times font: " + physical)
            }
            return .psnfss(face)
        }
        _ = try LatinModernMetrics.metrics(named: physical)
        return .latinModern(physical)
    }

    func textField(_ field: String) throws -> String {
        try textValue([controlToken("f@" + field)])
    }

    func setTextField(_ field: String, _ value: String) throws {
        // Keep the existing string-based adapter for the Japanese
        // romanencoding command; its token scanner is a separate contract.
        try setTextField(field, tokens: symbolList(value, point))
    }

    private func setFormatTextField(_ field: String, _ value: String) throws {
        // These strings are literals in the format, whose letters were read
        // with category 11. User-supplied requests use the token overload so
        // their own categories survive the equivalent of an NFSS edef.
        let tokens = value.unicodeScalars.map { scalar in
            let letter = (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
            return TeXToken(symbol: .character(scalar, scalar == " " ? 10 : letter ? 11 : 12), point: point)
        }
        try setTextField(field, tokens: tokens)
    }

    private var usesLoadedFontInContainingBox: Bool {
        verticalBoxLevels.contains(where: \.usedPackedFontLoader)
    }

    private func recordEarlierEagerPackedFontRequest() {
        // A child's visible effects can survive its close, and a cold child
        // can see its parent's effects. Mark each active packing ancestor.
        for index in verticalBoxLevels.indices.reversed() where verticalBoxLevels[index].packingNodes {
            if verticalBoxLevels[index].earlierEagerFontRequest != nil { break }
            verticalBoxLevels[index].earlierEagerFontRequest = point
        }
    }

    private var observesPackedFontAdapters: Bool {
        nfssBodyAcquisition?.hasRunPackedFontLoader == true || verticalBoxLevels.contains(where: \.packingNodes)
    }

    private func recordOrRejectUnmodeledPackedFontAdapter(_ command: String) throws {
        if nfssBodyAcquisition?.hasRunPackedFontLoader == true || usesLoadedFontInContainingBox {
            throw fail("An unmodeled font adapter inside a packed NFSS box is unsupported: " + command)
        }
        recordEarlierEagerPackedFontRequest()
    }

    // The installed format uses direct native entries instead of the
    // reference's robust backing macros. A live replacement of the omitted
    // name must not silently join the newly admitted cold-box program.
    func checkPackedRobustFontAdapter(_ command: String) throws {
        if observesPackedFontAdapters, try !bodyFontHelperIsUnchanged(command + " ") {
            try recordOrRejectUnmodeledPackedFontAdapter(command)
        }
    }

    private var hasStockNormalFontDispatch: Bool {
        let hook = hookRegistry["normalfont"]
        return primitiveName(controlToken("normalfont")) == "normalfont" &&
            primitiveName(controlToken("UseHook")) == "UseHook" &&
            getMeaning(controlToken("normalfont ")) == nil &&
            getMeaning(controlToken("UseHook ")) == nil &&
            hook?.hasContributions != true && hook?.nextContributions.isEmpty != false &&
            !hookRegistry.ordering.hasLocalRules(for: "normalfont") &&
            afterAssignmentToken == nil && state.globalDefinitions == 0
    }

    func setTextField(_ field: String, tokens: [TeXToken], eagerKernelReset: Bool = false) throws {
        if field == "series" || field == "shape" {
            // The live extractor and its aftergroup tokens are still in
            // pickup. Once pickup returns, TeX *also* defers these requests
            // in the same box. Our eager fallback could change printed
            // content when a later token inspects that queue or shape.
            if nfssBodyAcquisition?.hasRunPackedFontLoader == true {
                throw fail("A deferred font request inside a packed NFSS font definition is unsupported")
            }
            if !eagerKernelReset {
                if usesLoadedFontInContainingBox {
                    throw fail("A deferred font request after pickup in the same packed NFSS box is unsupported")
                }
                // Faithful deferred programs never enter the eager setter.
                recordEarlierEagerPackedFontRequest()
            }
        }
        state.font.verifiedSmallCapsFace = nil
        if field == "series" || field == "shape" { state.font.acquisitionAdjustmentPending = true }
        if field == "series" || field == "shape" { state.font.deferredBodySeries?.shapeChanged = true }
        setTokenMacro("f@" + field, tokens)
        if field == "encoding" { updateEncodingRequest() }
        state.font.explicitFields = true
    }

    func nfssSizeString(_ sp: Int64) -> String {
        var value = String(printScaled(sp).dropLast(2))
        if value.hasSuffix(".0") { value.removeLast(2) }
        return value
    }

    // NFSS computes a previously unlisted size once, before picking
    // optical faces. TeX uses a fixed-point coefficient for each ratio.
    private func prepareMathSizes(_ request: Int64) throws {
        guard fontProfile == .computerModern, declaredMathSizes[request] == nil,
              MathLayout.stockSizes[request] == nil else { return }
        guard request > 0, request < 1 << 27 else { throw fail("Invalid NFSS math size") }
        func scaled(_ name: String) throws -> Int64 {
            let ratio = try plainDimension([controlToken(name)] + symbolList("pt", point))
            let result = request * ratio / 65_536
            guard result > 0, result < 1 << 27 else { throw fail("Invalid NFSS math script size") }
            return result
        }
        let sizes = try NFSSMathSizes(text: request, script: scaled("defaultscriptratio"),
                                      scriptscript: scaled("defaultscriptscriptratio"))
        installMathSizes(sizes, for: request)
    }

    // The restoration macro can request a new math size while retaining
    // the current text font. Limit the temporary size to family resolution:
    // pickup@font reads the real current font and its physical parameters.
    private func resolveMathSettings(_ requested: Int64) throws
        -> (parameters: MathParameters, size: Int64, pickup: [TeXSymbol]?) {
        let oldFont = state.font
        let oldSize = state.dimensions["fontsize"]
        defer { state.font = oldFont; state.dimensions["fontsize"] = oldSize }
        state.font.selectedRequestSP = requested
        let size = fontProfile == .computerModern ? StockTextFace.canonicalSize(requested) : requested
        state.dimensions["fontsize"] = size
        try prepareMathSizes(requested)
        guard !mathFonts.executingPickup else { throw fail("Recursive NFSS math pickup is unsupported") }
        try activateMathVersion()
        let pickup = try scopedFontPickup()
        try checkOmittedBodyFontHelpers(pickup == nil ? ["pickup@font", "define@newfont"] : ["define@newfont"])
        return try (currentMathFontParameters(settingFamilies: true), size, pickup)
    }

    func updateGlobalMathFontSettings() throws {
        let requested = try sizeDimension([controlToken("f@size")])
        // Resolve against the requested version. On failure keep the markers
        // of the last installation; the TeX version request itself is not undone.
        let previous = mathFonts.installed
        do {
            let settings = try resolveMathSettings(requested)
            try recordMathFontSettings(settings.parameters, at: settings.size, pickup: settings.pickup)
        } catch {
            mathFonts.installed = previous
            throw error
        }
        // Run the live hook through the ordinary scanner. Avoid manufacturing
        // a frame for the stock empty register, without assuming its number.
        let the = controlToken("the")
        let hook = controlToken("every@math@size")
        if primitiveName(the) == "the", case .tokenRegister(let index)? = getMeaning(hook),
           state.tokenLists[index]?.isEmpty != false { return }
        try push([the, hook])
    }

    func recordMathFontSettings(_ parameters: MathParameters, at mathSize: Int64? = nil,
                                pickup: [TeXSymbol]? = nil) throws {
        let size = mathSize ?? state.dimensions["fontsize", default: 655360]
        // An unresolved compact family must leave the installed registers
        // and any local overrides intact, including in saved scopes.
        let layout = MathLayout(baseSize: size, metrics: try Self.fixedFontMetrics.get(), parameters: parameters)
        try registerMathFontIdentifiers(layout, parameters: parameters)

        // Resolve and run pickup before committing the family registers.
        // The previous installation is still observable inside the callback.
        let sizes = NFSSMathSizes(text: layout.requestedSize(.text), script: layout.requestedSize(.script),
                                  scriptscript: layout.requestedSize(.scriptscript))
        if mathFonts.lastSizes != sizes || pickup != nil {
            for (name, value) in [("tf@size", sizes.text), ("sf@size", sizes.script), ("ssf@size", sizes.scriptscript)] {
                setTokenMacro(name, symbolList(nfssSizeString(value), point), global: true)
            }
        }
        if let pickup { try executeMathFontPickup(pickup, layout: layout) }

        // NFSS installs family registers globally, including when restoring
        // the surrounding size after a differently sized nested formula.
        if state.localMathTextFontZero != nil {
            state.localMathTextFontZero = nil
            for i in saved.indices { saved[i].localMathTextFontZero = nil }
        }
        mathFonts.lastSettings = (size, parameters)
        if let current = getMeaning(controlToken("f@size")) { assign(.control("glb@currsize"), current, global: true) }
        mathFonts.lastSizes = sizes
    }

    func declareMathSizes() throws {
        guard !document else { throw fail("DeclareMathSizes can be used only in the preamble") }
        guard try !takeStar() else { throw fail("Disabling NFSS math font setup with DeclareMathSizes* is unsupported") }
        let key = try sizeDimension(argument())
        let text = try argument()
        guard !text.isEmpty else { throw fail("Disabling NFSS math font setup with an empty math size is unsupported") }
        let sizes = try NFSSMathSizes(text: sizeDimension(text), script: sizeDimension(argument()),
                                      scriptscript: sizeDimension(argument()))
        guard [key, sizes.text, sizes.script, sizes.scriptscript].allSatisfy({ $0 > 0 && $0 < 1 << 27 }) else {
            throw fail("Declared math size exceeds the supported TFM range")
        }
        installMathSizes(sizes, for: key)
    }

    private func installMathSizes(_ sizes: NFSSMathSizes, for key: Int64) {
        declaredMathSizes[key] = sizes
        var body: [TeXToken] = []
        for (name, size) in [("tf@size", sizes.text), ("sf@size", sizes.script), ("ssf@size", sizes.scriptscript)] {
            body += [controlToken("gdef"), controlToken(name)] + counterArgument(nfssSizeString(size))
        }
        body.append(controlToken("math@fontstrue"))
        setTokenMacro("S@" + nfssSizeString(key), body, global: true)
    }

    func beginBodyFamilyDeclaration(_ command: String) throws -> Bool {
        guard ["sffamily", "rmfamily", "ttfamily"].contains(command),
              fontProfile == .computerModern, !engineProfile.isJapanese,
              document, !beginningDocument, !inMathMode,
              !isPackingRunningHead, !isPackingRunningPageMaterial, !isPackingStandardOutputLayer,
              !isRunningNativeCustomOutput, !isMeasuringNativeColumn, io.shippingPage == nil,
              nfssBodyAcquisition == nil, state.font.deferredBodySeries == nil,
              !state.font.acquisitionAdjustmentPending, afterAssignmentToken == nil,
              try !hasKernelMeaning(controlToken("pickup@font"), named: "pickup@font"),
              try textField("shape") == "n",
              try bodyFontHelperIsUnchanged(command + " ") else { return false }
        if command == "ttfamily" {
            guard try textField("encoding") == "T1", ["ptm", "ppl"].contains(try textField("family")),
                  try textField("series") == "m", try hasUnchangedBodyFontLoader(),
                  literalNFSSValue("ttdefault", is: "cmtt") || literalNFSSValue("ttdefault", is: "pcr") else {
                return false
            }
        } else {
            guard try textField("encoding") == "OT1", ["cmr", "cmss"].contains(try textField("family")),
                  ["m", "bx"].contains(try textField("series")) else { return false }
        }
        let adapter = "baren@body@" + command
        try checkOmittedBodyFontHelpers([adapter])
        try push([controlToken(adapter)])
        return true
    }

    func selectTextDeclaration(_ command: String) throws {
        if ["rmfamily", "sffamily", "ttfamily"].contains(command) {
            // These legacy adapters only assign the family before dispatching
            // their public hook. The stock program also prepares series and
            // defaults, including hooks and scratch meanings visible to that
            // same public hook. Do not treat even a stock name as proof that
            // the entire family program is faithfully evaluated.
            if observesPackedFontAdapters { try recordOrRejectUnmodeledPackedFontAdapter(command) }
        } else if command != "normalfont" {
            try checkPackedRobustFontAdapter(command)
        }
        if ["bfseries", "mdseries"].contains(command) {
            if try beginBodySeriesDeclaration(command) { return }
            try checkUnsupportedSeriesDeclarationEffects(command)
            if engineProfile.isJapanese, pageProfileActive {
                try checkOmittedBodyFontHelpers(["baren@jpdeclare"])
                let weight = command == "bfseries" ? "bf" : "md"
                try push([controlToken("baren@jpdeclare"), TeXToken(symbol: .character("{", 1), point: point)]
                    + symbolList(weight, point) + [TeXToken(symbol: .character("}", 2), point: point)])
                return
            }
        }
        if ["itshape", "upshape", "slshape"].contains(command) {
            if try beginBodyShapeDeclaration(command) { return }
            try checkUnsupportedShapeDeclarationEffects(command)
        }
        func reset(_ field: String, to macro: String, eagerKernelReset: Bool = false) throws {
            let tokens = try expandList([controlToken(macro)], use: .macroReplacement)
            try validateBody(tokens, parameters: 0)
            try setTextField(field, tokens: tokens, eagerKernelReset: eagerKernelReset)
        }
        switch command {
        case "normalfont":
            // Stock normalfont directly edefs the series and shape and clears
            // the queue, but the original also executes its hooks/helpers.
            // A replaced helper may leave a visible global side effect after
            // its definition goes out of scope. Refuse only the new cold
            // admission if the earlier reset had any unmodeled work.
            let helpers = ["@defaultfamilyhook", "@empty", "fontencoding", "fontencoding "]
            if usesLoadedFontInContainingBox {
                guard hasStockNormalFontDispatch else {
                    throw fail("A non-stock normalfont reset in a packed NFSS box is unsupported")
                }
                try checkOmittedBodyFontHelpers(helpers)
            } else if verticalBoxLevels.contains(where: \.packingNodes),
                      try !(hasStockNormalFontDispatch && helpers.allSatisfy(bodyFontHelperIsUnchanged)) {
                recordEarlierEagerPackedFontRequest()
            }
            try reset("encoding", to: "encodingdefault")
            try reset("family", to: "familydefault")
            try reset("series", to: "seriesdefault", eagerKernelReset: true)
            try reset("shape", to: "shapedefault", eagerKernelReset: true)
            state.font.acquisitionAdjustmentPending = false
            state.font.deferredBodySeries = nil
            assign(.control("delayed@f@adjustment"), getMeaning(controlToken("@empty")) ?? .undefined, global: false)
        case "rmfamily": try reset("family", to: "rmdefault")
        case "sffamily": try reset("family", to: "sfdefault")
        case "ttfamily": try reset("family", to: "ttdefault")
        case "bfseries", "mdseries":
            try setFormatTextField("series", command == "bfseries" ? stockBoldSeries() : "m")
        case "itshape": try setFormatTextField("shape", "it")
        case "slshape": try setFormatTextField("shape", "sl")
        case "scshape":
            if try !performDeclaredSmallCapsMerge() { try setFormatTextField("shape", "sc") }
        case "upshape": try setFormatTextField("shape", "n")
        default: throw fail("Unknown text font declaration: " + command)
        }
        // NFSS declarations invoke the current public selector. A package
        // may wrap it, replace it with relax, or make it consume the next
        // token. Keep that invocation on the ordinary input stack so family
        // hooks run before it and saved primitive aliases keep their meaning.
        try push([controlToken("selectfont")])
    }

    func readLatinFontFamily(_ encoding: String, _ family: String) throws {
        let key = encoding + "+" + family
        guard availableForDefinition(.control(key)) else { return }
        let file = (encoding + family + ".fd").lowercased()
        guard !loadingFontFamilies.contains(key) else { throw fail("Recursive NFSS font definition: " + file) }
        loadingFontFamilies.insert(key)
        defer { loadingFontFamilies.remove(key) }
        let categories = state.categories
        defer { state.categories = categories }
        nfssCatcodes()
        try scanArgument([]) {
            try readFile(file, makeAtLetter: true)
            while let t = try nextExpanded(ordinaryExecution: true) {
                if t.symbol.category != 10 { try execute(t) }
            }
        }
    }

    func latinFamilySetup(_ tokens: [TeXToken], selecting font: FontInstance? = nil) throws -> NFSSFamilySetup {
        guard !tokens.isEmpty else { return NFSSFamilySetup() }
        // extract@font executes the family program after selecting the
        // physical instance. Keep the caller's NFSS request and selector
        // intact. Interword dimensions belong to the job, outside TeXState.
        let outer = state
        defer { state = outer }
        // define@newfont suppresses the escape prefix for the duration
        // of the extraction, including calls inside the family program.
        state.escapeCharacter = -1
        if let font, let face = TextFace(rawValue: font.name), face.hasDeclaredSize {
            state.font.isNull = false
            state.font.face = face
            state.dimensions["fontsize"] = font.size
        }
        return try scanArgument([]) {
            // Expanding the zero-argument family macro turns each ## into
            // one parameter token before a nested declaration is scanned.
            try installMacroReplacement(tokens, arguments: [])
            var settings = NFSSFamilySetup()
            while let token = try nextExpanded() {
                if token.symbol.category == 10 { continue }
                if primitiveName(token) == "providecommand" {
                    // A family can supply a local default before invoking a
                    // package hook. The definition expires after extraction.
                    guard font != nil, state.globalDefinitions == 0,
                          !isPackingRunningHead, !isPackingRunningPageMaterial,
                          afterAssignmentToken == nil else {
                        throw fail("Unsupported NFSS family command declaration in this scope")
                    }
                    try newcommand("providecommand", global: false, inFamilySetup: true)
                    continue
                }
                if primitiveName(token) == "fontdimen" {
                    // An isolated head has no way to export persistent
                    // state. Live Japanese fields carry spacing changes
                    // back to the page builder with their packed ink.
                    guard let font, !isPackingRunningHead,
                          !isPackingRunningPageMaterial || (engineProfile.isJapanese && runningPagePacking?.field != nil),
                          afterAssignmentToken == nil else {
                        throw fail("Unsupported NFSS spacing assignment in this scope")
                    }
                    let number = try integer()
                    guard primitiveName(try expandedOperand("current font")) == "font" else {
                        throw fail("NFSS spacing requires the current font")
                    }
                    let current = try selectedTextFont()
                    guard current.name == font.name, current.size == font.size else {
                        throw fail("Unavailable NFSS spacing font: " + font.name)
                    }
                    try assignInterwordParameter(number, for: font)
                    continue
                }
                guard let name = primitiveName(token), ["hyphenchar", "skewchar"].contains(name),
                      primitiveName(try expandedOperand("current font")) == "font" else {
                    throw fail("Unsupported NFSS font family setup: " + token.symbol.notation)
                }
                try scanOptionalEquals()
                let value = try integer()
                if name == "skewchar" {
                    settings.skew = UInt8(exactly: value)
                } else {
                    guard value == 45 || !(0...255).contains(value) else { throw fail("Unsupported NFSS hyphen slot: " + String(value)) }
                    settings.hyphen = value
                }
            }
            return settings
        }
    }

    private struct StockMathMetricUnavailable: Error {
        let underlying: BarenError
    }

    private func unsupportedNewTXMapping(_ name: String, for descriptor: String) -> EngineDiagnostic? {
        let fields = descriptor.split(separator: "/")
        guard fields.count == 4 else { return nil }
        let families = NewTXFonts.declarations[String(fields[1])]
        guard families != nil || NewTXFonts.names.contains(name) else { return nil }
        guard fontProfile == .computerModern,
              families?[String(fields[0])]?.contains(name) == true else {
            return fail("Unavailable NewTX font mapping: " + descriptor + " -> " + name)
        }
        return nil
    }

    // This only recognizes a direct, already declared stock operator
    // selection. Do not execute NFSS, load an .fd file, or warm a selector
    // merely to preserve its unsupported mapping on a failed formula.
    private func existingStockOperatorMappingError(at layout: MathLayout) -> EngineDiagnostic? {
        let descriptor = "OT1/cmr/m/n"
        guard let spec = fontDeclarations.specification(for: descriptor),
              !availableForDefinition(.control("OT1+cmr")),
              !hasFontShapeAdjustment(descriptor),
              fontDeclarations.familySetup["OT1+cmr", default: []].isEmpty else { return nil }
        for style in [MathStyle.text, .script, .scriptscript] {
            let size = layout.requestedSize(style)
            if selectedLatinFonts[NFSSSelectionKey(descriptor: descriptor, size: size)] != nil { continue }
            guard let (expression, _) = try? nfssSizeRule(spec, at: size, descriptor: descriptor),
                  !expression.contains("*") else { return nil }
            let name = String(expression)
            if let error = unsupportedNewTXMapping(name, for: descriptor) { return error }
            guard (try? StockTextFace.catalog.get()[name]) != nil else { return nil }
        }
        return nil
    }

    // Availability does not imply a valid math role, glyph or DVI mapping.
    // Other physical catalogs can prove existence without admitting new
    // math faces. Preserve the ordinary lookup error for an absent TFM.
    private func requireStockMathMetric(_ name: String) throws {
        guard try MathFont.catalog.get()[name] == nil, try StockTextFace.catalog.get()[name] == nil,
              PSNFSSTimesFace(rawValue: name) == nil, PSNFSSPalatinoFace(rawValue: name) == nil,
              PSNFSSCourierFace(rawValue: name) == nil, PSNFSSHelveticaFace(rawValue: name) == nil,
              !PSNFSSCompanion.names.contains(name),
              !JapaneseFontSelection.supportedNames.contains(name), TextCompanion.dviHeaders[name] == nil else { return }
        do { _ = try MathFont.declaredMetrics(named: name) }
        catch let error as BarenError { throw StockMathMetricUnavailable(underlying: error) }
    }

    func latinPhysicalFont(_ descriptor: String, at size: Int64, seen: Set<String> = [],
                           checkingStockMath: Bool = false, directMathShape: String? = nil) throws -> NFSSPhysicalFont {
        let key = NFSSSelectionKey(descriptor: descriptor, size: size)
        // A new substitution key re-extracts and replaces the target
        // selector even if its own key was used before. A repeat of the
        // same key does not. See latex.ltx's do@subst@correction.
        if seen.isEmpty, let cached = selectedLatinFonts[key] {
            if checkingStockMath { try requireStockMathMetric(cached.name) }
            return cached
        }
        let result: NFSSPhysicalFont
        if seen.isEmpty, fontProfile == .computerModern, engineProfile.usesPDFTeXPrimitives,
           descriptor == FontIdentifiers.stockExtensionFace,
           let installed = try compactStockExtensionFont(at: size) {
            result = installed
        } else {
            result = try resolveLatinFont(descriptor, at: size, seen: seen, checkingStockMath: checkingStockMath,
                                          directMathShape: directMathShape)
        }
        // Validate the result of substitutions as well as direct requests.
        if let error = unsupportedNewTXMapping(result.name, for: descriptor) { throw error }
        if PSNFSSMath(rawValue: result.name) != nil || PSNFSSMath.byDescriptor[descriptor] != nil {
            guard fontProfile == .computerModern, PSNFSSMath.byDescriptor[descriptor]?.rawValue == result.name else {
                throw fail("Unavailable PSNFSS math font mapping: " + descriptor + " -> " + result.name)
            }
        }
        // Policy checks inspect all loaded fonts, including this one, before
        // attempting to publish a selector. A failed publication stops the job.
        let instance = FontInstance(name: result.name, size: result.sizeSP)
        nfssFonts.record(instance)
        try checkRetainedBodyFontPolicy(instance)
        try cacheLatinFont(result, for: key)
        return result
    }

    private func compactStockExtensionFont(at size: Int64) throws -> NFSSPhysicalFont? {
        let selector = FontIdentifiers.stockExtensionFace + "/" + nfssSizeString(size)
        guard fontIdentifiers.knowsCompactStockExtensionSelector(selector),
              getMeaning(controlToken(selector)) == nil else { return nil }
        // A new shape replaces only uncached keys, not the preloaded or
        // previously installed stock selector. Its actual size is 10pt.
        let font = FontIdentifiers.stockExtensionFont
        try registerFontIdentifier(font, named: selector)
        return initializedNFSSFont(font.name, size: font.size, setup: NFSSFamilySetup())
    }

    private func initializedNFSSFont(_ name: String, size: Int64, setup: NFSSFamilySetup) -> NFSSPhysicalFont {
        // NFSS's family setup changes the shared physical font, even when
        // that font already has another selector. Font parameters are global.
        let instance = FontInstance(name: name, size: size)
        if let value = setup.hyphen { fontHyphenCharacters[instance] = value }
        return NFSSPhysicalFont(name: name, sizeSP: size,
                                hyphen: fontHyphenCharacters[instance, default: 45], skew: setup.skew)
    }

    // A new textual NFSS key must see the current shape declaration even if
    // another spelling of the same numeric size was acquired earlier.
    private func finiteBodyFamilySetupTokens(_ name: String) throws -> [TeXToken] {
        if let tokens = fontDeclarations.familySetup[name] { return tokens }
        if name == "OT1+cmr" || name == "OT1+cmss", case .macro(let macro)? = try Self.kernelControlMeaning(name) {
            return try macro.body.tokens(in: self)
        }
        return []
    }

    func hasFiniteBodyFontSetup(family: String = "cmtt") throws -> Bool {
        let name = "OT1+" + family
        var tokens = try finiteBodyFamilySetupTokens(name)
        // TeX's integer assignment accepts an optional equals sign. Only
        // normalize it for this comparison, after the two literal primitives.
        // The stored declaration and the program we run stay unchanged.
        if family == "cmr", tokens.count > 2, tokens[0].symbol == .control("hyphenchar"),
           tokens[1].symbol == .control("font"), tokens[2].symbol == .character("=", 12),
           isOriginalPrimitive(tokens[0]), isOriginalPrimitive(tokens[1]) {
            tokens.remove(at: 2)
        }
        let meaning = TeXMeaning.macro(TeXMacro(prefix: [], delimiters: [], body: tokens, optionalFirst: nil))
        return sameMeaning(meaning, try Self.kernelControlMeaning(name),
                leftSymbol: .control(name), rightSymbol: .control(name))
    }

    func directBodyPhysicalFont(_ request: NFSSBodyFontRequest) throws -> NFSSPhysicalFont {
        let descriptor = request.fields.joined(separator: "/")
        let roman = request.fields[0] == "OT1" && request.fields[1] == "cmr" &&
            ["m", "bx"].contains(request.fields[2]) && request.fields[3] == "n"
        let typewriter = request.fields[0] == "OT1" && request.fields[1] == "cmtt" &&
            request.fields[2] == "m" && ["n", "it"].contains(request.fields[3])
        guard typewriter || roman,
              let spec = textShapeSpecification(descriptor) ?? Self.preloadedRomanAcquisitionShapes[descriptor] else {
            throw fail("This direct NFSS body font declaration is unsupported")
        }
        let (expression, size) = try nfssSizeRule(spec, at: request.sizeSP, descriptor: descriptor)
        let name: String
        if roman, expression.hasPrefix("gen*"), expression.dropFirst(4).allSatisfy({ $0.isASCII && $0.isLetter }),
           !expression.dropFirst(4).isEmpty {
            // gen appends the live textual f@size. TeX then takes the file's
            // name component and supplies the .tfm extension itself, so the
            // decimal suffix in cmr9.00 does not change the physical name.
            // Nearest-size substitution first installs the selected size.
            let generated = String(expression.dropFirst(4)) +
                (size == request.sizeSP ? request.sizeText : nfssSizeString(size))
            name = String(generated.prefix { $0 != "." })
        } else if !expression.contains("*"), !expression.isEmpty, roman || size == request.sizeSP {
            name = String(expression)
        } else {
            throw fail("NFSS substitution or size functions during body acquisition are unsupported")
        }
        // Direct control-sequence redefinitions must not be hidden by the
        // declaration dictionaries. Both programs execute during extraction.
        let familyKey = "OT1+" + request.fields[1]
        let setupTokens = try finiteBodyFamilySetupTokens(familyKey)
        guard matchesFontMacro(familyKey, body: setupTokens),
              matchesPlainFontShape(descriptor, specification: spec) else {
            throw fail("A redefined NFSS declaration program during body acquisition is unsupported: " + descriptor)
        }
        _ = try physicalFont(name)
        guard try hasFiniteBodyFontSetup(family: request.fields[1]) else {
            // General family programs can inspect scratch assignments made by
            // the original extractor. This finite adapter does not lower them.
            throw fail("A nonstandard NFSS body family setup is unsupported")
        }
        let setup = try latinFamilySetup(setupTokens)
        try checkBodyPhysicalFontPolicy(FontInstance(name: name, size: size), newHyphen: setup.hyphen)
        return initializedNFSSFont(name, size: size, setup: setup)
    }

    // Compact equivalents of the preloaded omlcmm.fd and omscmsy.fd
    // sizes (LaTeX Project, LPPL 1.3c+). Only a substitution can consult
    // these here. They do not install declarations for unrelated formulas.
    private static let preloadedSymbolShapes = [
        "OML/cmm/m/it": "<5><6><7><8><9>gen*cmmi<10><10.95>cmmi10<12><14.4><17.28><20.74><24.88>cmmi12",
        "OML/cmm/b/it": "<5><6><7><8><9>gen*cmmib<10><10.95><12><14.4><17.28><20.74><24.88>cmmib10",
        "OML/cmm/bx/it": "<->ssub*cmm/b/it",
        "OMS/cmsy/m/n": "<5><6><7><8><9><10>gen*cmsy<10.95><12><14.4><17.28><20.74><24.88>cmsy10",
        "OMS/cmsy/b/n": "<5><6><7><8><9>gen*cmbsy<10><10.95><12><14.4><17.28><20.74><24.88>cmbsy10"
    ]

    private func resolveLatinFont(_ descriptor: String, at size: Int64, seen: Set<String>,
                                  checkingStockMath: Bool, directMathShape: String?) throws -> NFSSPhysicalFont {
        let fields = descriptor.split(separator: "/").map(String.init)
        guard fields.count == 4, !seen.contains(descriptor), seen.count < 16 else {
            throw fail("Invalid or cyclic NFSS font substitution: " + descriptor)
        }
        try readLatinFontFamily(fields[0], fields[1])
        let familyKey = fields[0] + "+" + fields[1]
        let preloaded: String?
        if !checkingStockMath, let candidate = Self.preloadedSymbolShapes[descriptor],
           seen.contains(where: { $0.hasPrefix(fields[0] + "/ptm/") || $0.hasPrefix(fields[0] + "/pcr/") ||
               $0.hasPrefix(fields[0] + "/phv/") }) {
            preloaded = candidate
        } else {
            preloaded = nil
        }
        guard !hasFontShapeAdjustment(descriptor, fallback: preloaded) else {
            throw fail("Unsupported NFSS font shape adjustment: " + descriptor)
        }
        guard let spec = textShapeSpecification(descriptor) ?? directMathShape ?? preloaded else {
            throw fail("Missing declared font shape: " + descriptor)
        }
        let (expression, size) = try nfssSizeRule(spec, at: size, descriptor: descriptor)
        func load(_ name: String, at actual: Int64) throws -> NFSSPhysicalFont {
            // NFSS picks all three styles before scanning the formula. An
            // unavailable TFM must not publish its selector or run its setup.
            // Leave the dedicated NewTX mapping check in charge of its faces.
            if checkingStockMath, NewTXFonts.declarations[fields[1]] == nil {
                try requireStockMathMetric(name)
            }
            let font = FontInstance(name: name, size: actual)
            try registerFontIdentifier(font, named: descriptor + "/" + nfssSizeString(size))
            let setup = try latinFamilySetup(fontDeclarations.familySetup[familyKey] ?? [], selecting: font)
            return initializedNFSSFont(name, size: actual, setup: setup)
        }
        if let split = expression.firstIndex(of: "*") {
            let mode = expression[..<split]
            let target = String(expression[expression.index(after: split)...])
            // The empty and silent size functions scale the NFSS request,
            // before the TFM dimensions are read. Preserve the original
            // request as the cache key and as the value of \f@size.
            if mode.isEmpty || mode == "s" {
                var physical = target[...]
                var scaled = size
                if physical.first == "[" {
                    guard let end = physical.firstIndex(of: "]") else {
                        throw fail("Unterminated NFSS font scale")
                    }
                    let factor = physical[physical.index(after: physical.startIndex)..<end]
                    physical = physical[physical.index(after: end)...]
                    if !factor.isEmpty {
                        guard factor.utf8.count <= 64, factor.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 || $0 == 44 }),
                              factor.utf8.contains(where: { (48...57).contains($0) }),
                              factor.utf8.filter({ $0 == 46 || $0 == 44 }).count <= 1 else {
                            throw fail("Invalid NFSS font scale")
                        }
                        let coefficient = String(factor.map { $0 == "," ? "." : $0 })
                        scaled = try internalUnit(coefficient, size: size)
                    }
                }
                guard !physical.isEmpty, scaled > 0, scaled < 1 << 27 else {
                    throw fail("NFSS scaled font requires a name and a size below 2048 pt")
                }
                return try load(String(physical), at: scaled)
            }
            if mode == "sub" || mode == "ssub" {
                return try latinPhysicalFont(fields[0] + "/" + target, at: size, seen: seen.union([descriptor]),
                                             checkingStockMath: checkingStockMath)
            }
            if mode == "genb" || mode == "sgenb" {
                return try load(target + generatedFontSuffix(size), at: size)
            }
            if mode == "gen" {
                return try load(target + nfssSizeString(size), at: size)
            }
            guard mode == "sfixed" || mode == "fixed" else {
                throw fail("Unsupported NFSS size function: " + String(mode))
            }
            let metrics = try MathFont.declaredMetrics(named: target)
            return try load(target, at: metrics.designSizeSP)
        }
        return try load(String(expression), at: size)
    }

    func generatedFontSuffix(_ size: Int64) -> String {
        // latex.ltx's genb@x pads the integer part and takes the first
        // two decimal digits. It truncates the textual size, not rounds.
        let parts = nfssSizeString(size).split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(parts[0])
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        return (whole.count < 2 ? "0" : "") + whole + String((fraction + "00").prefix(2))
    }

    /// Resolve chained size labels and nearest-design substitutions for both Latin and Japanese NFSS faces.
    func nfssSizeRule(_ spec: String, at size: Int64, descriptor: String) throws -> (Substring, Int64) {
        var ranges: [Substring] = []
        var closestSize: Int64?
        var source = spec[...]
        while !source.isEmpty {
            guard source.first == "<", let end = source.firstIndex(of: ">") else {
                throw fail("Unsupported NFSS size specification: " + spec)
            }
            ranges.append(source[source.index(after: source.startIndex)..<end])
            source = source[source.index(after: end)...]
            let expression = source.prefix { $0 != "<" }
            if expression.isEmpty { continue }
            // NFSS substitutes the nearest listed point size if none of the
            // declarations covers the request. For a range the requested
            // size is preserved, even when the optical design is different.
            let matches = try ranges.contains { range in
                let parts = range.split(separator: "-", omittingEmptySubsequences: false)
                if parts.count == 1, let value = texDimension(String(parts[0]) + "pt") {
                    if closestSize.map({ abs(value - size) < abs($0 - size) }) ?? true { closestSize = value }
                    return size == value
                }
                guard parts.count == 2 else { throw fail("Invalid NFSS size range: " + String(range)) }
                let lo = parts[0].isEmpty ? 0 : texDimension(String(parts[0]) + "pt")
                let hi = parts[1].isEmpty ? Int64.max : texDimension(String(parts[1]) + "pt")
                guard let lo, let hi, lo <= hi else { throw fail("Invalid NFSS size range: " + String(range)) }
                return (lo..<hi).contains(size)
            }
            if matches { return (expression, size) }
            ranges.removeAll(keepingCapacity: true)
            source = source.dropFirst(expression.count)
        }
        if let closestSize, closestSize != size {
            return try nfssSizeRule(spec, at: closestSize, descriptor: descriptor)
        }
        throw fail("No NFSS size in " + descriptor + " for " + printScaled(size))
    }

    func selectSlantedRunningFont() throws {
        let slanted = try runningFont(at: normalRunningRequestSP, slanted: true)
        if let size = slanted.sizeSP, size != normalRunningSize {
            emit(.sizedSlantedRunningFont(slanted.face, sizeSP: size))
        } else {
            emit(.slantedRunningFont(slanted.face))
        }
    }

    func runningFont(at size: Int64, slanted: Bool = false) throws -> (face: TextFace, sizeSP: Int64?) {
        let family = try textValue([controlToken("familydefault")])
        let encoding = try textValue([controlToken("encodingdefault")])
        let series = try textValue([controlToken("seriesdefault")])
        let shape = try slanted ? "sl" : textValue([controlToken("shapedefault")])
        let descriptor = [encoding, family, series, shape].joined(separator: "/")
        guard Self.hasDeclaredFontFamily(family) || (fontProfile == .computerModern && textShapeSpecification(descriptor) != nil) else {
            return (slanted ? .slanted : .regular, nil)
        }
        if slanted, let font = slantedHeadingPreview(descriptor, at: size) {
            return try (declaredTextFace(font.name, family: family, encoding: encoding), font.size)
        }
        let physical = try latinPhysicalFont(descriptor, at: size)
        return try (declaredTextFace(physical.name, family: family, encoding: encoding), physical.sizeSP)
    }

    func addDeclaredMathFonts(to parameters: inout MathParameters) throws {
        guard fontDeclarations.hasShapes || !parameters.familyFaces.isEmpty else { return }
        let selected = Self.defaultSymbolFaces.merging(parameters.familyFaces) { _, replacement in replacement }
        let timesMath = parameters.usesComputerModern && PSNFSSMath.isInstalled(in: selected)
        // A class-7 accent can be the only use of an extra alphabet.
        // Resolve its literal OT1 shape through the same three NFSS
        // selectors as a known family, without changing the four core
        // families or admitting the alias as a body text font.
        var direct: [String: String] = [:]
        if parameters.usesComputerModern {
            let core = Set((0...3).compactMap { selected[$0] })
            for (family, descriptor) in selected where family >= 4 && !core.contains(descriptor) {
                direct[descriptor] = try directOT1MathShape(descriptor)
            }
        }
        let descriptors = Set(selected.values.filter { descriptor in
            if direct[descriptor] != nil { return true }
            let fields = descriptor.split(separator: "/")
            if fields.count == 4, fields[1] == "ztmcm" {
                return timesMath && PSNFSSMath.byDescriptor[descriptor] != nil
            }
            if timesMath && PSNFSSMath.alphabets[descriptor] != nil { return true }
            return fields.count == 4 && (Self.isLatinModernFamily(String(fields[1])) ||
                (parameters.usesComputerModern &&
                 (NewTXFonts.declarations[String(fields[1])] != nil || textShapeSpecification(descriptor) != nil)))
        })
        guard !descriptors.isEmpty else { return }
        let size = state.dimensions["fontsize", default: 655360]
        let layout = MathLayout(baseSize: size, metrics: try selectedTextFont().metrics, parameters: parameters)
        // Stay within the normal stock roles. In particular, do not mask
        // an unresolved operator or letter family with a later TFM error.
        let stock = parameters.usesComputerModern && engineProfile.usesPDFTeXPrimitives &&
            (0...2).allSatisfy { selected[$0] == Self.defaultSymbolFaces[$0] }
        for descriptor in descriptors.sorted() {
            let check = stock && (descriptor == selected[2] ||
                (descriptor == selected[3] && descriptor == FontIdentifiers.stockExtensionFace))
            func pick(_ style: MathStyle) throws -> NFSSPhysicalFont {
                let font = try latinPhysicalFont(descriptor, at: layout.requestedSize(style),
                                                 checkingStockMath: check, directMathShape: direct[descriptor])
                // These OT1 text metrics can implement the two declared
                // alphabets. Never let a rebound letter or symbol family
                // interpret the same byte as a different character.
                let expected = timesMath ? PSNFSSMath.alphabets[descriptor] : nil
                if expected != nil || PSNFSSTimesFace(rawValue: font.name) != nil {
                    guard expected?.rawValue == font.name else {
                        throw fail("Unavailable PSNFSS math alphabet: " + descriptor + " -> " + font.name)
                    }
                }
                return font
            }
            let faces: NFSSMathFonts
            do {
                faces = try NFSSMathFonts(text: pick(.text), script: pick(.script), scriptscript: pick(.scriptscript))
            } catch let missing as StockMathMetricUnavailable {
                // The compact pass walks descriptors lexically; the default
                // OT1 operator can follow OMS. Keep a proven existing Baren
                // mapping refusal, without treating the mapping as admitted.
                if let operators = selected[0], descriptor < operators, descriptors.contains(operators),
                   let prior = existingStockOperatorMappingError(at: layout) { throw prior }
                throw missing.underlying
            }
            parameters.declaredFonts[descriptor] = faces
            for face in [faces.text, faces.script, faces.scriptscript] {
                if let skew = face.skew { parameters.declaredSkewSlots[face.name] = skew }
            }
        }
    }
}
