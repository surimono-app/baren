// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

// Finite body-acquisition paths for preloaded OT1 typewriter and roman faces.
// TeX font keys retain the spelling of f@size; physical TFM instances do not.
struct NFSSBodyFontRequest {
    let key: String
    let fields: [String]
    let sizeText: String
    let sizeSP: Int64

    /// Only the named, unscaled T1 declaration may use this pickup path.
    enum DeclaredFace {
        case times(PSNFSSTimesFace)
        case palatino(PSNFSSPalatinoFace)
        enum EC: String {
            case roman = "ecrm"
            case slanted = "ecsl"
            case bold = "ecbx"
            case italic = "ecti"
            case boldItalic = "ecbi"
        }
        case ec(EC)
        case ecTypewriter
        case courier(PSNFSSCourierFace)

        var isTypewriter: Bool {
            switch self {
            case .ecTypewriter, .courier: return true
            default: return false
            }
        }

        var hyphen: Int { isTypewriter ? -1 : 45 }

        init?(_ fields: [String]) {
            switch fields {
            case ["T1", "ptm", "m", "n"]: self = .times(.ptmr8t)
            case ["T1", "ptm", "b", "n"]: self = .times(.ptmb8t)
            case ["T1", "ptm", "m", "it"]: self = .times(.ptmri8t)
            case ["T1", "ptm", "b", "it"]: self = .times(.ptmbi8t)
            case ["T1", "ptm", "m", "sc"]: self = .times(.ptmrc8t)
            case ["T1", "ptm", "b", "sc"]: self = .times(.ptmbc8t)
            case ["T1", "ppl", "m", "n"]: self = .palatino(.pplr8t)
            case ["T1", "ppl", "b", "n"]: self = .palatino(.pplb8t)
            case ["T1", "ppl", "m", "it"]: self = .palatino(.pplri8t)
            case ["T1", "ppl", "b", "it"]: self = .palatino(.pplbi8t)
            case ["T1", "ppl", "m", "sc"]: self = .palatino(.pplrc8t)
            case ["T1", "ppl", "b", "sc"]: self = .palatino(.pplbc8t)
            case ["T1", "cmtt", "m", "n"]: self = .ecTypewriter
            case ["T1", "pcr", "m", "n"]: self = .courier(.pcrr8t)
            case ["T1", "pcr", "b", "n"]: self = .courier(.pcrb8t)
            case ["T1", "cmr", "m", "n"]: self = .ec(.roman)
            case ["T1", "cmr", "m", "sl"]: self = .ec(.slanted)
            case ["T1", "cmr", "bx", "n"]: self = .ec(.bold)
            case ["T1", "cmr", "m", "it"]: self = .ec(.italic)
            case ["T1", "cmr", "bx", "it"]: self = .ec(.boldItalic)
            default: return nil
            }
        }

        var permitsRunningDefinition: Bool {
            switch self {
            case .times(.ptmrc8t), .palatino(.pplrc8t), .times(.ptmri8t), .palatino(.pplri8t): return true
            default: return false
            }
        }

        var permitsSeriesAdjustment: Bool {
            switch self {
            case .ec, .courier, .times(.ptmr8t), .times(.ptmb8t), .times(.ptmri8t), .times(.ptmbi8t),
                 .palatino(.pplr8t), .palatino(.pplb8t), .palatino(.pplri8t), .palatino(.pplbi8t): return true
            default: return false
            }
        }

        var sizeRule: String {
            switch self {
            case .times(let face): return "<->" + face.rawValue
            case .palatino(let face): return "<->" + face.rawValue
            case .courier(let face): return "<->" + face.rawValue
            case .ecTypewriter:
                return "<5><6><7><8>ectt0800<9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*ectt"
            case .ec(let face):
                return "<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*" + face.rawValue
            }
        }

        var family: String {
            switch self {
            case .times: return "Times"
            case .palatino: return "Palatino"
            case .courier: return "Courier"
            case .ecTypewriter: return "EC typewriter"
            case .ec(.roman): return "EC roman"
            case .ec(.slanted): return "EC slanted"
            case .ec(.bold): return "EC bold"
            case .ec(.italic): return "EC italic"
            case .ec(.boldItalic): return "EC bold italic"
            }
        }
    }

    var declaredFace: DeclaredFace? { DeclaredFace(fields) }

    func replacingSeries(_ series: String) -> Self {
        var changed = fields
        changed[2] = series
        return Self(key: changed.joined(separator: "/") + "/" + sizeText,
                    fields: changed, sizeText: sizeText, sizeSP: sizeSP)
    }

    static func isBoldSubstitution(_ fields: [String]) -> Bool {
        fields == ["T1", "ptm", "bx", "n"] || fields == ["T1", "ppl", "bx", "n"]
    }

    enum SmallCapsFace {
        case times, timesBold, palatino, palatinoBold

        var family: String { self == .times || self == .timesBold ? "ptm" : "ppl" }
        var name: String { family == "ptm" ? "Times" : "Palatino" }
    }

    var smallCapsFace: SmallCapsFace? {
        switch declaredFace {
        case .times(.ptmrc8t): return .times
        case .times(.ptmbc8t): return .timesBold
        case .palatino(.pplrc8t): return .palatino
        case .palatino(.pplbc8t): return .palatinoBold
        default: return nil
        }
    }

    // These additional physical faces may take the live pickup path
    // only with their exact preloaded size rules and unmodified loader.
    static func pickupShape(_ descriptor: String) -> String? {
        if descriptor == "OT1/cmr/m/it" { return EngineJob.preloadedRomanAcquisitionShapes[descriptor] }
        return EngineJob.preloadedSansAcquisitionShapes[descriptor]
    }
    var pickupShape: String? { Self.pickupShape(physicalKey.descriptor) }
    var pickupFaceName: String { fields[1] == "cmr" ? "roman italic" : "sans serif" }
    var physicalKey: NFSSSelectionKey {
        NFSSSelectionKey(descriptor: fields.joined(separator: "/"), size: sizeSP)
    }
}

struct NFSSBodyAcquisition {
    enum Stage { case acquisition, pickup, seriesMerge, seriesAdjustment, typewriterSubstitution }
    var request: NFSSBodyFontRequest
    let outerDepth: Int
    let fontNameMeaning: TeXMeaning
    let conditionState: [EngineJob.ConditionalFrame]
    var stage = Stage.acquisition
    // This belongs to the entire pickup invocation. The real kernel's
    // closing group can immediately run aftergroup tokens before pickup
    // returns, and a live extractor can close and reopen the group itself.
    var hasRunPackedFontLoader = false
    // A nearest-size definition emits a second global selector from
    // do@subst@correction when the definition group closes.
    var opticalSizeCorrection: (key: String, font: FontInstance)?
    var font: FontInstance?
    var freshTypewriterFont: FontInstance?
    // On the first fallback the original kernel changes font@name
    // inside the loader, while the outer family remains as requested.
    var substitutedSymbolKey: String?
    var selectedKey: String { substitutedSymbolKey ?? request.key }
}

struct NFSSDeferredBodySeries {
    struct Request {
        let field: String
        let tokens: [TeXToken]
        var shapeFamily: String? = nil
        var shapeEncoding: String? = nil
    }
    var requests: [Request]
    var expectedMeaning: TeXMeaning
    var shapeChanged = false
}

extension EngineJob {
    private static let bodyPrimitives = [
        "begingroup", "endgroup", "let", "def", "edef", "xdef", "font", "hyphenchar", "skewchar",
        "global", "expandafter", "ifx", "csname", "endcsname", "relax", "string",
        "if", "ifdim", "else", "fi", "the", "escapechar"
    ]
    private static let bodyPrimitiveIDs = bodyPrimitives.map { TeXDefinitions.commandID(.control($0)) }

    func checkBodyAcquisitionPrimitives() throws {
        // These core primitives have fixed implicit meanings in this job.
        // Check the current group's slots every time. Any binding (even an
        // alias to the primitive itself) needs the full meaning comparison.
        let unbound = state.definitions.allUnbound(Self.bodyPrimitiveIDs)
        if unbound && verifiedUnboundBodyPrimitives { return }
        for name in Self.bodyPrimitives {
            guard isOriginalPrimitive(controlToken(name)) else {
                throw fail("A redefined primitive during NFSS body acquisition is unsupported: " + name)
            }
        }
        if unbound { verifiedUnboundBodyPrimitives = true }
    }

    func bodyFontHelperIsUnchanged(_ name: String) throws -> Bool {
        let token = controlToken(name)
        let current = getMeaning(token)
        let expected = try Self.kernelControlMeaning(name)
        return expected == nil ? current == nil :
            sameMeaning(current, expected, leftSymbol: token.symbol, rightSymbol: token.symbol)
    }

    func checkOmittedBodyFontHelpers(_ names: [String]) throws {
        for name in names {
            guard try bodyFontHelperIsUnchanged(name) else {
                throw fail("A redefined helper during NFSS body acquisition is unsupported: " + name)
            }
        }
    }

    private static let bodyFontExtractionHelpers = [
        "extract@font", "get@external@font", "curr@fontshape", "wrong@fontshape",
        "try@size@range", "extract@rangefontinfo", "is@range", "check@single", "check@range",
        "set@simple@size@args", "extract@sizefn", "set@size@funct@args", "set@size@funct@args@",
        "execute@size@function", "s@fct@", "empty@sfcnt", "remove@angles", "remove@star", "remove@to@nnil", "ifnot@nil",
        "gen@sfcnt", "s@fct@gen", "try@simple@size", "try@size@substitution", "try@simples",
        "@ifnextchar", "@ifnch", "@xifnch", "@empty", "space", "@tempdimb", "lower@bound", "upper@bound"
    ]

    private var hasBodyFontDimensionConstants: Bool {
        guard case .dimensionRegister(11)? = getMeaning(controlToken("p@")), state.dimensions["p@"] == 65536,
              case .dimensionRegister(12)? = getMeaning(controlToken("z@")), state.dimensions["z@"] == 0 else { return false }
        return true
    }

    // The Japanese sizing wrapper supplies these three definitions.
    // Its caller checks the entire wrapper against its own template.
    // In addition to those helpers, m@ne controls the escape character
    // and maxdimen closes open-ended size ranges. Their bindings alone
    // say nothing about the register values at the moment of selection.
    func hasJapaneseClassExtractionHelpers() throws -> Bool {
        guard hasBodyFontDimensionConstants, state.counts[22] == -1,
              state.numberedDimensions[10] == 1_073_741_823,
              Self.bodyPrimitives.allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
              isOriginalPrimitive(controlToken("futurelet")),
              try ["define@newfont", "split@name", "@iwhiledim", "@gobble", "rem@pt",
                   "@firstofone", "@nnil", "@sptoken", "maxdimen"].allSatisfy(bodyFontHelperIsUnchanged)
        else { return false }
        for name in Self.bodyFontExtractionHelpers {
            if ["get@external@font", "execute@size@function", "gen@sfcnt"].contains(name) { continue }
            if try !bodyFontHelperIsUnchanged(name) { return false }
        }
        return true
    }

    func checkBodyFontExtractionHelpers() throws {
        try checkOmittedBodyFontHelpers(Self.bodyFontExtractionHelpers)
        guard hasBodyFontDimensionConstants else {
            throw fail("Changed dimension constants during NFSS body acquisition are unsupported")
        }
    }

    func hasUnchangedBodyFontLoader() throws -> Bool {
        for name in ["try@load@fontshape", "baren@fontshapeloader"] {
            let token = controlToken(name)
            if !sameMeaning(getMeaning(token), try Self.kernelControlMeaning(name),
                            leftSymbol: token.symbol, rightSymbol: token.symbol) { return false }
        }
        return true
    }

    private func directBodyFontRequest(includeStockSelectors: Bool = false,
                                       includePickupShapes: Bool = false) throws -> NFSSBodyFontRequest? {
        guard fontProfile == .computerModern, !engineProfile.isJapanese else { return nil }
        let fields = try ["encoding", "family", "series", "shape"].map {
            try textValue([controlToken("f@" + $0)])
        }
        let stockSelector = includeStockSelectors && ((fields[0] == "OT1" && Self.isStockTextFamily(fields[1])) ||
            NFSSBodyFontRequest.isBoldSubstitution(fields))
        let face = NFSSBodyFontRequest.DeclaredFace(fields)
        let declaredPickup = includePickupShapes && face != nil
        let extraShape = includePickupShapes && NFSSBodyFontRequest.pickupShape(fields.joined(separator: "/")) != nil
        let symbol = includePickupShapes && NFSSBodyFontRequest.isUprightSymbol(fields)
        guard stockSelector || declaredPickup || extraShape || symbol || isFiniteBodyFontFields(fields) else { return nil }
        let spelling = try textValue([controlToken("f@size")])
        // This finite path does not reinterpret arbitrary csname expansion.
        // Decimal point spellings are intentionally not canonicalized.
        guard !spelling.isEmpty, spelling.first?.isNumber == true,
              spelling.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || $0 == "." }),
              spelling.filter({ $0 == "." }).count <= 1,
              let size = texDimension(spelling + "pt"), size > 0, size < 1 << 27 else { return nil }
        return NFSSBodyFontRequest(key: fields.joined(separator: "/") + "/" + spelling,
                                   fields: fields, sizeText: spelling, sizeSP: size)
    }

    private var livePSNFSSField: Bool {
        liveRunningField && literalPSNFSSField("encoding", is: "T1") &&
            (literalPSNFSSField("family", is: "ptm") || literalPSNFSSField("family", is: "ppl"))
    }

    private func canDeferBodySeries() throws -> Bool {
        guard fontProfile == .computerModern, !engineProfile.isJapanese, document,
              !beginningDocument, !isPackingRunningHead else { return false }
        if livePSNFSSField { return try scopedFontPickup() != nil }
        guard !isPackingRunningPageMaterial, io.shippingPage == nil else { return false }
        if state.font.deferredBodySeries != nil { return true }
        // A pickup wrapper can inspect the selected series and the saved
        // defaults even if it leaves the file loader completely unchanged.
        if try !hasKernelMeaning(controlToken("pickup@font"), named: "pickup@font") {
            if try textField("encoding") == "OT1", ["cmr", "cmss"].contains(try textField("family")) {
                if try textField("shape") == "n" { return true }
                if try textField("family") == "cmr", try textField("shape") == "it", try textField("series") == "m" { return true }
            } else if permitsDeclaredPickupContext, try textField("encoding") == "T1" {
                // A declared face must also pass the exact descriptor check
                // before the first request can be added to the queue.
                return try hasUnchangedBodyFontLoader() && hasFiniteBodyFontFields()
            }
        }
        return !(try hasUnchangedBodyFontLoader())
    }

    private func isFiniteBodyFontFields(_ fields: [String]) -> Bool {
        fields.count == 4 && fields[0] == "OT1" && ["m", "bx"].contains(fields[2]) &&
            ((fields[1] == "cmr" && fields[3] == "n") ||
             (fields[1] == "cmtt" && ["n", "it"].contains(fields[3])))
    }

    private func hasFiniteBodyFontFields() throws -> Bool {
        let fields = try ["encoding", "family", "series", "shape"].map { try textField($0) }
        if let face = NFSSBodyFontRequest.DeclaredFace(fields) {
            if ["ptm", "ppl", "pcr"].contains(fields[1]) {
                // A partial declaration must not turn an eager request in
                // a packed extractor into a new, deferred request.
                guard nfssBodyAcquisition == nil, let current = try directBodyFontRequest(includePickupShapes: true) else {
                    return false
                }
                for series in ["m", "b"] {
                    guard declaredPickupFont(current.replacingSeries(series)) != nil else { return false }
                }
            }
            return try face.permitsSeriesAdjustment && (permitsDeclaredPickupContext || livePSNFSSField) &&
                !hasKernelMeaning(controlToken("pickup@font"), named: "pickup@font") && hasUnchangedBodyFontLoader()
        }
        if NFSSBodyFontRequest.pickupShape(fields.joined(separator: "/")) != nil {
            return try !hasKernelMeaning(controlToken("pickup@font"), named: "pickup@font") && hasUnchangedBodyFontLoader()
        }
        return isFiniteBodyFontFields(fields)
    }

    private func checkBodySeriesPrimitives() throws {
        try checkBodyAcquisitionPrimitives()
        for name in ["ifcsname", "iffalse"] {
            guard isOriginalPrimitive(controlToken(name)) else {
                throw fail("A redefined primitive during NFSS body acquisition is unsupported: " + name)
            }
        }
    }

    // Keep default expansion, meaning-based update and declaration hooks on
    // the ordinary token stack. In particular, fontseries retains the named
    // family default until the declaration hook has run; it must not turn
    // bfseries into an early literal bx request.
    func beginBodySeriesDeclaration(_ command: String) throws -> Bool {
        guard !inMathMode, try canDeferBodySeries(), try hasFiniteBodyFontFields() else { return false }
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment during NFSS series declaration is unsupported")
        }
        try checkBodySeriesPrimitives()
        let adapter = "baren@body@" + command
        try checkOmittedBodyFontHelpers([adapter])
        try push([controlToken(adapter)])
        return true
    }

    private func canDeferBodyShape() throws -> Bool {
        guard try canDeferBodySeries(), try hasFiniteBodyFontFields() else { return false }
        if try textField("family") == "cmtt" { return true }
        // Both series of the current shape have been verified. The saved
        // NFSS program resolves the destination, then interpreted pickup
        // checks its exact declaration and unchanged loader before use.
        if try ["ptm", "ppl"].contains(textField("family")) { return true }
        // hasFiniteBodyFontFields has already restricted T1/cmr to the
        // declared faces. Both medium and bold can change shape.
        return try textField("family") == "cmr" &&
            (textField("encoding") == "T1" || textField("series") == "m") &&
            !hasKernelMeaning(controlToken("pickup@font"), named: "pickup@font") && hasUnchangedBodyFontLoader()
    }

    func beginBodyShapeDeclaration(_ command: String) throws -> Bool {
        guard ["itshape", "upshape", "slshape"].contains(command), !inMathMode, try canDeferBodyShape() else { return false }
        if command == "slshape", try textField("encoding") != "T1" { return false }
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment during NFSS shape declaration is unsupported")
        }
        try checkBodySeriesPrimitives()
        let adapter = "baren@body@" + command
        try checkOmittedBodyFontHelpers([adapter])
        try push([controlToken(adapter)])
        return true
    }

    func checkUnsupportedShapeDeclarationEffects(_ command: String) throws {
        if command == "slshape" {
            try checkOmittedBodyFontHelpers(["sldefault", "shape@n@sl", "shape@it@sl"])
            return
        }
        guard ["itshape", "upshape"].contains(command) else { return }
        try checkOmittedBodyFontHelpers([command == "itshape" ? "itdefault" : "updefault"])
        try checkBodyShapeMergeHelpers()
    }

    // The callback-free selector still resolves its established shape set.
    // Newly observable merge controls must not be silently discarded there.
    func checkBodyShapeMergeHelpers() throws {
        try checkOmittedBodyFontHelpers(["delayed@merge@font@shape", "merge@font@shape@without@substitution",
            "merge@font@shape@without@substitution@", "shape@n@it", "shape@n@up", "shape@it@up"])
        for name in ["shape@n@n", "shape@it@n", "shape@it@it"] {
            if getMeaning(controlToken(name)) == nil { continue }
            if case .alias(.control("relax"))? = getMeaning(controlToken(name)) { continue }
            throw fail("A changed deferred shape rule during NFSS body acquisition is unsupported")
        }
    }

    private func usesPlainBoldSeries(_ name: String) -> Bool {
        matchesFontMacro(name, body: [TeXToken(symbol: .character("b", 11), point: point)])
    }

    // Only the kernel's two literal bold defaults can be used by the
    // callback-free adapter. Preserve the rm, sf, tt precedence.
    func stockBoldSeries() throws -> String {
        let family = try textField("family")
        for kind in ["rm", "sf", "tt"] {
            if try family == textValue([controlToken(kind + "default")]) {
                return usesPlainBoldSeries("bfseries@" + kind) ? "b" : "bx"
            }
        }
        return "bx"
    }

    // The older callback-free adapters still handle other families, profiles,
    // preamble selection and running material. Exposing the default controls
    // must not make those adapters silently ignore a newly observable hook,
    // changed default or changed helper. Empty declared hooks are harmless.
    func checkUnsupportedSeriesDeclarationEffects(_ command: String) throws {
        let relevantHooks = ["expand@font@defaults", command, command + "/defaults"]
        for name in relevantHooks {
            if let hook = hookRegistry[name], hook.hasContributions || !hook.nextContributions.isEmpty {
                throw fail("Series declaration hooks outside bounded roman body acquisition are unsupported")
            }
        }
        for name in ["bfseries@rm", "bfseries@sf", "bfseries@tt"] {
            if !usesPlainBoldSeries(name) {
                try checkOmittedBodyFontHelpers([name])
            }
        }
        try checkOmittedBodyFontHelpers([
            "bfdefault", "mddefault", "bfdefault@previous", "mddefault@previous",
            "mdseries@rm", "mdseries@sf", "mdseries@tt",
            "expand@font@defaults", "maybe@update@bfseries@defaults", "maybe@update@mdseries@defaults",
            "not@math@alphabet", "@empty", "series@maybe@drop@one@m", "series@maybe@drop@one@m@x",
            "series@check@toks", "series@drop@one@m", "UseHook", "fontseries"
        ])
    }

    private func checkBodySeriesRequest(_ raw: [TeXToken]) throws {
        let literal = raw.allSatisfy { token in
            guard case .character(let scalar, let category) = token.symbol else { return false }
            return [11, 12].contains(category) && ["m", "b", "x"].contains(scalar)
        }
        let familyDefault = raw.count == 1 && !raw[0].protected && !raw[0].frozenRelax &&
            ["bfseries@rm", "mdseries@rm", "bfseries@sf", "mdseries@sf", "bfseries@tt", "mdseries@tt",
             "bfdefault", "mddefault"].contains(raw[0].symbol.name ?? "")
        guard literal || familyDefault else {
            throw fail("A nonliteral deferred series request during NFSS body acquisition is unsupported")
        }
        // A default control is intentionally expanded by the retained merge
        // program, after the declaration hook. The completed request is still
        // checked against the supported acquisition scope.
        if !familyDefault {
            let series = try textValue(raw)
            let bold = try series == "b" && textField("encoding") == "T1" &&
                (["ptm", "ppl"].contains(textField("family")) && ["n", "it"].contains(textField("shape")) ||
                 textField("family") == "pcr" && textField("shape") == "n")
            guard ["m", "bx"].contains(series) || bold else {
                throw fail("This deferred series merge during NFSS body acquisition is unsupported")
            }
        }
    }

    func deferBodySeriesRequest(_ raw: [TeXToken]) throws -> Bool {
        guard try canDeferBodySeries() else { return false }
        guard try hasFiniteBodyFontFields() else { return false }
        try checkBodySeriesPrimitives()
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment during deferred NFSS series request is unsupported")
        }
        if state.font.deferredBodySeries == nil && state.font.acquisitionAdjustmentPending {
            throw fail("Series or shape adjustment with a changed NFSS loader is unsupported")
        }
        try checkOmittedBodyFontHelpers(["@empty", "@forced@seriesfalse", "delayed@merge@font@series",
            "merge@font@series@without@substitution", "merge@font@series@without@substitution@",
            "set@target@series", "series@maybe@drop@one@m"])
        // With just a pickup wrapper the argument can go out of scope
        // without a selection. Keep the unexpanded tokens until that point.
        if try hasUnchangedBodyFontLoader() {
            try validateBody(raw, parameters: 0)
        } else {
            try checkBodySeriesRequest(raw)
        }
        let current = getMeaning(controlToken("delayed@f@adjustment"))
        let expected = try state.font.deferredBodySeries?.expectedMeaning ?? Self.kernelControlMeaning("delayed@f@adjustment")
        guard sameMeaning(current, expected, leftSymbol: .control("delayed@f@adjustment"),
                          rightSymbol: .control("delayed@f@adjustment")) else {
            throw fail("A changed deferred series program during NFSS body acquisition is unsupported")
        }
        var requests = state.font.deferredBodySeries?.requests ?? []
        requests.append(.init(field: "series", tokens: raw))
        try installDeferredBodyRequests(requests)
        assign(.control("if@forced@series"), .alias(.control("iffalse")), global: false)
        return true
    }

    func deferBodyShapeRequest(_ raw: [TeXToken]) throws -> Bool {
        guard try canDeferBodyShape() else { return false }
        try checkBodySeriesPrimitives()
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment during deferred NFSS shape request is unsupported")
        }
        if state.font.deferredBodySeries == nil && state.font.acquisitionAdjustmentPending {
            throw fail("Series or shape adjustment with a changed NFSS loader is unsupported")
        }
        let literal = raw.allSatisfy { token in
            guard !token.protected, !token.frozenRelax,
                  case .character(_, let category) = token.symbol else { return false }
            return [11, 12].contains(category)
        }
        let encoding = try textField("encoding")
        let t1 = encoding == "T1"
        let defaults = t1 ? ["itdefault", "updefault", "sldefault"] : ["itdefault", "updefault"]
        let namedDefault = raw.count == 1 && !raw[0].protected && !raw[0].frozenRelax &&
            defaults.contains(raw[0].symbol.name ?? "")
        guard literal || namedDefault else {
            throw fail("A nonliteral deferred shape request during NFSS body acquisition is unsupported")
        }
        if !namedDefault, !(t1 ? ["n", "it", "up", "sl"] : ["n", "it", "up"]).contains(try textValue(raw)) {
            throw fail("This deferred shape merge during NFSS body acquisition is unsupported")
        }
        let expected = try state.font.deferredBodySeries?.expectedMeaning ?? Self.kernelControlMeaning("delayed@f@adjustment")
        guard sameMeaning(getMeaning(controlToken("delayed@f@adjustment")), expected,
                          leftSymbol: .control("delayed@f@adjustment"), rightSymbol: .control("delayed@f@adjustment")) else {
            throw fail("A changed deferred series program during NFSS body acquisition is unsupported")
        }
        var requests = state.font.deferredBodySeries?.requests ?? []
        requests.append(.init(field: "shape", tokens: raw, shapeFamily: try textField("family"), shapeEncoding: encoding))
        try installDeferredBodyRequests(requests)
        return true
    }

    private func installDeferredBodyRequests(_ requests: [NFSSDeferredBodySeries.Request]) throws {
        var body: [TeXToken] = []
        for request in requests {
            body += [controlToken("delayed@merge@font@" + request.field), TeXToken(symbol: .character("{", 1), point: point)]
                + request.tokens + [TeXToken(symbol: .character("}", 2), point: point)]
        }
        // The retained program is copied, not shared. Charge that allocation
        // just as other native macro constructors charge their new body.
        try chargeExpansion(body.count)
        try JobDeadline.check()
        setTokenMacro("delayed@f@adjustment", body)
        state.font.deferredBodySeries = NFSSDeferredBodySeries(requests: requests,
            expectedMeaning: getMeaning(controlToken("delayed@f@adjustment"))!,
            shapeChanged: state.font.deferredBodySeries?.shapeChanged ?? false)
        state.font.acquisitionAdjustmentPending = true
        state.font.explicitFields = true
    }

    private func checkBodySeriesProgram(_ pending: NFSSDeferredBodySeries) throws {
        for request in pending.requests where request.field == "series" {
            try checkBodySeriesRequest(request.tokens)
        }
        guard !pending.shapeChanged,
              sameMeaning(getMeaning(controlToken("delayed@f@adjustment")), pending.expectedMeaning,
                          leftSymbol: .control("delayed@f@adjustment"), rightSymbol: .control("delayed@f@adjustment")) else {
            throw fail("A changed deferred series program during NFSS body acquisition is unsupported")
        }
        try checkBodySeriesPrimitives()
        try checkOmittedBodyFontHelpers(["@empty", "maybe@load@fontshape", "@forced@seriesfalse",
            "delayed@merge@font@series", "merge@font@series@without@substitution",
            "merge@font@series@without@substitution@", "set@target@series", "series@maybe@drop@one@m",
            "series@maybe@drop@one@m@x", "series@check@toks", "series@drop@one@m", "series@m@bx"])
        for name in ["series@m@m", "series@bx@m", "series@bx@bx"] {
            if getMeaning(controlToken(name)) == nil { continue }
            if case .alias(.control("relax"))? = getMeaning(controlToken(name)) { continue }
            throw fail("A changed deferred series rule during NFSS body acquisition is unsupported")
        }
        var allowsSlant = false
        if pending.requests.contains(where: { $0.field == "shape" }) {
            let encoding = try textField("encoding")
            guard pending.requests.allSatisfy({ $0.field != "shape" || $0.shapeEncoding == encoding }) else {
                throw fail("Changing the encoding after a deferred NFSS shape request is unsupported")
            }
            allowsSlant = encoding == "T1"
            let family = try textField("family")
            guard pending.requests.allSatisfy({ $0.field != "shape" || $0.shapeFamily == family }) else {
                throw fail("Changing the family after a deferred NFSS shape request is unsupported")
            }
            try checkBodyShapeMergeHelpers()
            if allowsSlant {
                try checkOmittedBodyFontHelpers(["shape@n@sl", "shape@sl@up", "shape@sl@it", "shape@it@sl"])
                for name in ["shape@sl@sl", "shape@sl@n"] {
                    if getMeaning(controlToken(name)) == nil { continue }
                    if case .alias(.control("relax"))? = getMeaning(controlToken(name)) { continue }
                    throw fail("A changed deferred shape rule during NFSS body acquisition is unsupported")
                }
            }
        }
        for request in pending.requests where request.tokens.count == 1 && request.tokens[0].symbol.name != nil {
            // The finite named-default path permits a literal macro, with
            // the original empty suffix used by default updates. Reject
            // arbitrary expansion programs before they could be evaluated
            // more than once by the staged request validation.
            guard case .macro(let value)? = getMeaning(request.tokens[0]),
                  value.prefix.isEmpty, value.delimiters.isEmpty, value.optionalFirst == nil,
                  !value.isProtected, !value.isOuter,
                  value.body.allSatisfy({ token in
                      guard !token.protected, !token.frozenRelax else { return false }
                      if request.field == "series", token.symbol == .control("@empty") { return true }
                      guard case .character(let scalar, let category) = token.symbol else { return false }
                      guard [11, 12].contains(category) else { return false }
                      if request.field == "series" { return ["m", "b", "x"].contains(scalar) }
                      if allowsSlant, scalar == "s" || scalar == "l" { return true }
                      return ["n", "i", "t", "u", "p"].contains(scalar)
                  }) else {
                throw fail("A nonliteral NFSS " + request.field + " default during body acquisition is unsupported")
            }
            if request.field == "shape" {
                let allowed = allowsSlant ? ["n", "it", "up", "sl"] : ["n", "it", "up"]
                guard allowed.contains(try textValue(request.tokens)) else {
                    throw fail("This deferred shape default during NFSS body acquisition is unsupported")
                }
            }
        }
    }

    private func beginBodySeriesAdjustment() throws {
        try checkGlobalDefinitionsSupport(for: "selectfont")
        guard let pending = state.font.deferredBodySeries, !pending.shapeChanged,
              fontProfile == .computerModern, !engineProfile.isJapanese,
              document, !beginningDocument, !isPackingRunningHead,
              (livePSNFSSField || (!isPackingRunningPageMaterial && io.shippingPage == nil)),
              try hasFiniteBodyFontFields() else {
            throw fail("Series or shape adjustment with a changed NFSS loader is unsupported")
        }
        try checkBodySeriesProgram(pending)
        for name in ["baren@nfssbodyloaded", "baren@nfssbodyselected"] {
            guard primitiveName(controlToken(name)) == name else {
                throw fail("A redefined NFSS body acquisition continuation is unsupported")
            }
        }
        assign(.control("f@series@saved"), getMeaning(controlToken("f@series")) ?? .undefined, global: false)
        assign(.control("f@shape@saved"), getMeaning(controlToken("f@shape")) ?? .undefined, global: false)
        guard let request = try directBodyFontRequest(includePickupShapes: true),
              case .macro(let loader)? = getMeaning(controlToken("try@load@fontshape")),
              loader.prefix.isEmpty, loader.delimiters.isEmpty, loader.optionalFirst == nil else {
            throw fail("This deferred series loader during NFSS body acquisition is unsupported")
        }
        guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
        nfssBodyAcquisition = NFSSBodyAcquisition(request: request, outerDepth: saved.count,
            fontNameMeaning: getMeaning(controlToken("font@name")) ?? .undefined,
            conditionState: conditions, stage: .seriesMerge)
        try push([controlToken("delayed@f@adjustment"), controlToken("baren@nfssbodyloaded")])
    }

    private func completeBodySeriesMerge() throws {
        try checkGlobalDefinitionsSupport(for: "selectfont")
        guard var acquisition = nfssBodyAcquisition, acquisition.stage == .seriesMerge,
              saved.count == acquisition.outerDepth, let pending = state.font.deferredBodySeries,
              let request = try directBodyFontRequest(includePickupShapes: true), afterAssignmentToken == nil,
              request.fields[0] == acquisition.request.fields[0],
              request.fields[1] == acquisition.request.fields[1],
              request.sizeText == acquisition.request.sizeText,
              sameMeaning(getMeaning(controlToken("font@name")), acquisition.fontNameMeaning,
                          leftSymbol: .control("font@name"), rightSymbol: .control("font@name")) else {
            throw fail("An altered deferred series merge continuation is unsupported")
        }
        try checkBodySeriesProgram(pending)
        var expectedFields = acquisition.request.fields
        for adjustment in pending.requests {
            let value = try textValue(adjustment.tokens)
            if adjustment.field == "series" { expectedFields[2] = value }
            else { expectedFields[3] = value == "up" ? "n" : value }
        }
        guard request.fields == expectedFields else {
            throw fail("An altered deferred series merge continuation is unsupported")
        }
        try checkBodyAcquisitionConditions(acquisition)
        acquisition.request = request
        acquisition.stage = .seriesAdjustment
        nfssBodyAcquisition = acquisition
        textGroupBoundary()
        beginGroup(.semiSimple, semi: true)
        assign(.control("typeout"), getMeaning(controlToken("@font@info")) ?? .undefined, global: false)
        try push([controlToken("try@load@fontshape"), controlToken("baren@nfssbodyloaded")])
    }

    private func checkBodySeriesContinuation(_ acquisition: NFSSBodyAcquisition) throws {
        try checkGlobalDefinitionsSupport(for: "selectfont")
        guard let pending = state.font.deferredBodySeries, afterAssignmentToken == nil,
              let request = try directBodyFontRequest(includePickupShapes: true), request.key == acquisition.request.key,
              sameMeaning(getMeaning(controlToken("font@name")), acquisition.fontNameMeaning,
                          leftSymbol: .control("font@name"), rightSymbol: .control("font@name")) else {
            throw fail("An altered deferred series acquisition continuation is unsupported")
        }
        try checkBodySeriesProgram(pending)
        try checkBodyAcquisitionConditions(acquisition)
    }

    private func completeBodySeriesAdjustment() throws {
        guard let acquisition = nfssBodyAcquisition, acquisition.stage == .seriesAdjustment,
              saved.count == acquisition.outerDepth + 1, groups.last?.semi == true else {
            throw fail("An altered deferred series acquisition group is unsupported")
        }
        try checkBodySeriesContinuation(acquisition)
        try push([controlToken("baren@nfssbodyselected")])
        try endGroup(semi: true)
    }

    private func finishBodySeriesAdjustment() throws {
        guard let acquisition = nfssBodyAcquisition, acquisition.stage == .seriesAdjustment,
              saved.count == acquisition.outerDepth else {
            throw fail("An altered deferred series acquisition continuation is unsupported")
        }
        try checkBodySeriesContinuation(acquisition)
        guard isDefined(.control(acquisition.request.fields.joined(separator: "/"))) else {
            throw fail("Deferred NFSS series fallback is unsupported")
        }
        nfssBodyAcquisition = nil
        state.font.deferredBodySeries = nil
        state.font.acquisitionAdjustmentPending = false
        assign(.control("delayed@f@adjustment"), getMeaning(controlToken("@empty")) ?? .undefined, global: false)
        assign(.control("if@forced@series"), .alias(.control("iffalse")), global: false)
        try selectFont(checkSpread: false)
    }

    // Both acquisition paths publish the literal request globally before
    // the loader sees it. As with csname, a new selector starts as a local
    // implicit relax and only becomes global when the font is defined.
    private func publishBodyFontKey(_ key: TeXToken) {
        if !isDefined(key.symbol) {
            let wasAbsent = state.definitions[key.symbol] == nil
            assign(key.symbol, .alias(.control("relax")), global: false, applyingGlobalDefinitions: false)
            if wasAbsent { state.implicitlyCreatedControls.insert(key.symbol) }
        }
        setTokenMacro("font@name", [key], global: true)
    }

    private var permitsDeclaredPickupContext: Bool {
        !inMathMode && ordinaryBodyPickupSite
    }

    // The pdftex Reader path resolves physical faces, optical sizes and
    // selectors in logical TeX units. Scale only the final page geometry.
    private var permitsDeclaredPickupLayout: Bool {
        readerPageFrame == nil || engineProfile == .pdfTeX
    }

    private var ordinaryBodyPickupSite: Bool {
        permitsDeclaredPickupLayout && !isPackingRunningHead && !isPackingRunningPageMaterial &&
            !isPackingStandardOutputLayer && !isRunningNativeCustomOutput && !isMeasuringNativeColumn &&
            io.shippingPage == nil
    }

    private var liveRunningField: Bool {
        runningPagePacking?.field != nil && io.shippingPage != nil && !isPackingRunningHead &&
            !inMathMode && permitsDeclaredPickupLayout && !isPackingStandardOutputLayer && !isRunningNativeCustomOutput
    }

    private func hasSmallCapsShapeProgram() throws -> Bool {
        // The compact format does not expose scdefault or custom rules for
        // these two transitions. Do not interpret replacements as stock sc.
        for name in ["scdefault", "shape@n@sc", "shape@sc@sc", "not@math@alphabet",
                     "delayed@merge@font@shape", "merge@font@shape@without@substitution",
                     "merge@font@shape@without@substitution@", "fontshape"] {
            let token = controlToken(name)
            let expected = try Self.kernelControlMeaning(name)
            let actual = getMeaning(token)
            // The original merge scans the absent rule with csname; that
            // scan leaves a relax for its next invocation in this group.
            if expected == nil, name.hasPrefix("shape@"),
               state.implicitlyCreatedControls.contains(token.symbol),
               case .alias(.control("relax"))? = actual { continue }
            if expected == nil ? actual != nil :
                !sameMeaning(actual, expected, leftSymbol: token.symbol, rightSymbol: token.symbol) { return false }
        }
        return true
    }

    private func literalPSNFSSField(_ name: String, is value: String) -> Bool {
        literalNFSSValue("f@" + name, is: value)
    }

    func literalNFSSValue(_ name: String, is value: String) -> Bool {
        guard case .macro(let macro)? = getMeaning(controlToken(name)),
              macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
              !macro.isProtected, macro.body.count == value.utf8.count else { return false }
        return zip(macro.body, value.utf8).allSatisfy { $0.indexableASCII == $1 }
    }

    private var literalSmallCapsFace: NFSSBodyFontRequest.SmallCapsFace? {
        guard literalPSNFSSField("encoding", is: "T1"),
              literalPSNFSSField("series", is: "m") || literalPSNFSSField("series", is: "b") else { return nil }
        let bold = literalPSNFSSField("series", is: "b")
        if literalPSNFSSField("family", is: "ptm") { return bold ? .timesBold : .times }
        if literalPSNFSSField("family", is: "ppl") { return bold ? .palatinoBold : .palatino }
        return nil
    }

    private func hasStockSmallCapsPickupHandlers() throws -> Bool {
        try hasKernelMeaning(controlToken("pickup@font"), named: "pickup@font") &&
            hasKernelMeaning(controlToken("define@newfont"), named: "define@newfont")
    }

    // When the spread changes, stock selectfont calls set@fontsize before
    // the queued merge. Only a literal, unobserved update may keep the
    // established eager resolver. Do not give it verified pickup provenance.
    private func hasStockSmallCapsSpreadUpdate() throws -> Bool {
        let hook = hookRegistry["selectfont"]
        guard primitiveName(controlToken("baren@fontrequest")) == "baren@fontrequest",
              primitiveName(controlToken("baren@updatesize")) == "baren@updatesize",
              primitiveName(controlToken("UseHook")) == "UseHook", getMeaning(controlToken("UseHook ")) == nil,
              hook?.hasContributions != true, hook?.nextContributions.isEmpty != false,
              !hookRegistry.ordering.hasLocalRules(for: "selectfont"), standardOutputRelax("enc@update"),
              state.tokenLists[Self.everyHBoxRegister]?.isEmpty != false,
              // The compact size adapter omits both default-unit calls.
              // It also cannot move a live series reset ahead of sizing.
              sameMeaning(controlToken("if@forced@series"), controlToken("iffalse")),
              try bodyFontHelperIsUnchanged("@defaultunits"),
              try hasKernelMeaning(controlToken("set@fontsize"), named: "set@fontsize"),
              try hasStockSmallCapsPickupHandlers() else { return false }
        // Do not expand a live macro here: the same tokens could read the
        // old shape in TeX and the new shape through the eager adapter.
        for name in ["baselinestretch", "f@baselineskip"] {
            guard let body = standardOutputMacroSymbols(getMeaning(controlToken(name))),
                  body.allSatisfy({ $0.category != nil }),
                  standardOutputFontLiteral(name, numeric: true) != nil else { return false }
        }
        return true
    }

    func performDeclaredSmallCapsMerge() throws -> Bool {
        guard fontProfile == .computerModern, !engineProfile.isJapanese,
              permitsDeclaredPickupContext || liveRunningField, !state.font.acquisitionAdjustmentPending,
              state.font.deferredBodySeries == nil, let face = literalSmallCapsFace,
              literalPSNFSSField("shape", is: "n") || literalPSNFSSField("shape", is: "sc") ||
                  literalPSNFSSField("shape", is: "it"),
              case .macro(let size)? = getMeaning(controlToken("f@size")),
              size.prefix.isEmpty, size.delimiters.isEmpty, size.optionalFirst == nil,
              !size.isProtected, !size.isOuter, size.body.count <= 16,
              size.body.allSatisfy({ token in
                  token.indexableASCII.map { (48...57).contains($0) || $0 == 46 } ?? false
              }),
              let old = try directBodyFontRequest(includePickupShapes: true) else { return false }
        let fields = ["T1", face.family, old.fields[2], "sc"]
        let request = NFSSBodyFontRequest(key: fields.joined(separator: "/") + "/" + old.sizeText,
                                          fields: fields, sizeText: old.sizeText, sizeSP: old.sizeSP)
        // Only use this path if the actual declared face and family are
        // already available. The legacy resolver retains other ordinary
        // configurations; it must not become interpreted pickup.
        guard declaredPickupFont(request) != nil else { return false }

        // Stock selectfont still scans the omitted fallback branch for
        // outer commands, even when the requested shape is declared. In
        // particular the old shape/series would be copied to the saved
        // selectors used in that branch, with their outer meaning intact.
        // Check the fontshape argument, delayed definition and omitted
        // substitution before a non-stock shape could fall back to legacy.
        for name in ["f@encoding", "f@family", "f@series", "f@shape",
                     "f@baselineskip", "baselinestretch", "set@fontsize",
                     "scdefault", "delayed@merge@font@shape", "merge@font@shape@without@substitution",
                     "merge@font@shape", "merge@font@series", "delayed@merge@font@series",
                     "merge@font@series@without@substitution"] {
            if case .macro(let macro)? = getMeaning(controlToken(name)), macro.isOuter {
                throw fail("Outer control during T1 \(face.name) small-caps selection: " + name)
            }
        }

        let italic = old.fields[3] == "it"
        if italic {
            // Only the actual absent-shape branch is modeled. A declaration
            // of either candidate, even an explicit relax, changes ifcsname.
            let prefix = fields.dropLast().joined(separator: "/") + "/"
            guard !isDefined(.control(prefix + "scit")), !isDefined(.control(prefix + "scsl")),
                  try hasSmallCapsShapeProgram(), try latexWarningRoute() != nil else {
                throw fail("Unsupported T1 \(face.name) italic small-caps substitution")
            }
            try checkOmittedBodyFontHelpers(["shape@it@sc", "merge@font@shape", "merge@font@shape@",
                                            "@font@shape@subst@warning", "@font@warning",
                                            "delayed@merge@font@series", "merge@font@series@without@substitution"])
        } else if try !hasSmallCapsShapeProgram() { return false }

        // The original calls the live selectfont with the shape still
        // queued, and even stock selectfont can call the size handler
        // before consuming it. Only commute the merge across an entirely
        // inert entry: a stock selector with no size-spread update.
        guard primitiveName(controlToken("selectfont")) == "selectfont",
              primitiveName(controlToken("baren@selectfontafterrequest")) == "baren@selectfontafterrequest",
              sameMeaning(controlToken("delayed@f@adjustment"), controlToken("@empty")),
              afterAssignmentToken == nil, state.globalDefinitions == 0, nfssBodyAcquisition == nil,
              try hasUnchangedBodyFontLoader(),
              try hasKernelMeaning(controlToken("maybe@load@fontshape"), named: "maybe@load@fontshape"),
              let empty = getMeaning(controlToken("@empty")),
              let shape = getMeaning(controlToken("f@shape")),
              let series = getMeaning(controlToken("f@series")) else {
            throw fail("Unsupported T1 \(face.name) small-caps selection timing")
        }
        try checkBodySeriesPrimitives()
        // In the pinned format fontshape and selectfont still dispatch to
        // robust backing macros. A hidden replacement can observe or change
        // the pending request before the point to which we commute the
        // merge. The public primitive spelling alone does not prove it.
        try checkOmittedBodyFontHelpers(["@empty", "@forced@seriesfalse", "fontshape ", "selectfont ", "curr@fontshape"])
        if !sameMeaning(controlToken("f@linespread"), controlToken("baselinestretch")) {
            // The legacy spread update does not replay the italic
            // substitution or its warning. Never drop into it on retry.
            guard !italic, try hasStockSmallCapsSpreadUpdate() else {
                throw fail("Unsupported T1 \(face.name) small-caps selection timing")
            }
            try checkBodyFontExtractionHelpers()
            try checkOmittedBodyFontHelpers(["split@name", "@font@info"])
            return false
        }
        let resetForcedSeries = try !sameMeaning(controlToken("if@forced@series"), controlToken("iffalse"))
            && hasStockSmallCapsPickupHandlers()
        // Retain the stock saved meanings and execute the actual merge:
        // pickup wrappers may observe these and the scratch assignments.
        let smallCaps = "sc".unicodeScalars.map { TeXToken(symbol: .character($0, 11), point: point) }
        setTokenMacro("delayed@f@adjustment", [controlToken("delayed@merge@font@shape")] + braceKeyArgument(smallCaps))
        assign(.control("f@shape@saved"), shape, global: false)
        assign(.control("f@series@saved"), series, global: false)
        func merge() throws {
            try scanArgument([controlToken("delayed@f@adjustment")]) {
                while let token = try nextExpanded(ordinaryExecution: true) { try execute(token) }
            }
        }
        try merge()
        if italic {
            guard literalPSNFSSField("shape", is: "scit"),
                  let direct = getMeaning(controlToken("delayed@merge@font@shape")),
                  let retry = getMeaning(controlToken("merge@font@shape")) else {
                throw fail("Unsupported T1 \(face.name) italic small-caps adjustment")
            }
            try loadFontShape()
            assign(.control("f@shape"), shape, global: false)
            assign(.control("f@series"), series, global: false)
            assign(.control("delayed@merge@font@shape"), retry, global: false)
            try merge()
            assign(.control("delayed@merge@font@shape"), direct, global: false)
        }
        let sizeToken = controlToken("f@size")
        guard literalSmallCapsFace == face, literalPSNFSSField("shape", is: "sc"),
              afterAssignmentToken == nil, state.globalDefinitions == 0,
              sameMeaning(controlToken("f@linespread"), controlToken("baselinestretch")),
              sameMeaning(getMeaning(sizeToken), .macro(size), leftSymbol: sizeToken.symbol,
                          rightSymbol: sizeToken.symbol),
              try hasSmallCapsShapeProgram(),
              let merged = try directBodyFontRequest(includePickupShapes: true), merged.key == request.key,
              declaredPickupFont(merged) != nil else {
            throw fail("Unsupported T1 \(face.name) small-caps shape adjustment")
        }
        // Stock maybe@load@fontshape's local setup is unobservable for
        // this still-loaded family. The genuine handler must not read an fd.
        if !italic { try loadFontShape() }
        assign(.control("delayed@f@adjustment"), empty, global: false)
        // Stock selectfont resets the flag locally just after the merge.
        // An interpreted pickup already does this at its own entry.
        if resetForcedSeries {
            assign(.control("if@forced@series"), .alias(.control("iffalse")), global: false)
        }
        state.font.explicitFields = true
        state.font.verifiedSmallCapsFace = face
        return true
    }

    // Only the listed declarations can share the real
    // pickup path. Only the live extractor may run an EC size substitution.
    // A stock heading may be changed or never used. Before the first
    // shipout, read the exact EC shape without running its loader, creating
    // an identifier or publishing a selector that would suppress a real miss.
    func slantedHeadingPreview(_ descriptor: String, at size: Int64) -> FontInstance? {
        let key = NFSSSelectionKey(descriptor: descriptor, size: size)
        guard descriptor == "T1/cmr/m/sl", fontProfile == .computerModern,
              engineProfile.usesPDFTeXPrimitives, permitsDeclaredPickupLayout,
              pageProbe?.physicalShipoutCount == 0, selectedLatinFonts[key] == nil,
              selectedLatinFonts.headingPreview == nil || selectedLatinFonts.headingPreview == key,
              !hasFontShapeAdjustment(descriptor),
              fontDeclarations.familySetup["T1+cmr"]?.isEmpty != false else { return nil }
        let spelling = nfssSizeString(size)
        let request = NFSSBodyFontRequest(key: descriptor + "/" + spelling,
                                          fields: ["T1", "cmr", "m", "sl"], sizeText: spelling, sizeSP: size)
        guard let font = declaredPickupFont(request) else { return nil }
        selectedLatinFonts.headingPreview = key
        return font
    }

    private func declaredPickupFont(_ request: NFSSBodyFontRequest, live: Bool = false) -> FontInstance? {
        guard let face = request.declaredFace else { return nil }
        let descriptor = request.physicalKey.descriptor
        let sizeRule = face.sizeRule
        let setup = face.isTypewriter ? ["hyphenchar", "font", "m@ne"].map(controlToken) : []
        guard textShapeSpecification(descriptor) == sizeRule,
              matchesFontMacro("T1+" + request.fields[1], body: setup),
              matchesPlainFontShape(descriptor, specification: sizeRule) else { return nil }
        return expectedDeclaredFont(request, face: face, live: live)
    }

    private func expectedDeclaredFont(_ request: NFSSBodyFontRequest, face: NFSSBodyFontRequest.DeclaredFace,
                                      live: Bool) -> FontInstance? {
        let sizeRule = face.sizeRule, descriptor = request.physicalKey.descriptor
        guard let (expression, size) = try? nfssSizeRule(sizeRule, at: request.sizeSP, descriptor: descriptor) else {
            return nil
        }
        if case .ecTypewriter = face {
            let name = expression == "genb*ectt" ? "ectt" + generatedFontSuffix(size) : String(expression)
            guard ECTextFonts.names.contains(name), size == request.sizeSP else { return nil }
            return FontInstance(name: name, size: size)
        }
        if case .ec(let ec) = face {
            let name = ec.rawValue + generatedFontSuffix(size)
            guard ECTextFonts.names.contains(name), live || size == request.sizeSP else { return nil }
            return FontInstance(name: name, size: size)
        }
        return FontInstance(name: String(expression), size: size)
    }

    // Leave the actual file read inside define@newfont. The expected
    // instance is only a prediction until pickup has finished: validate
    // the loaded family, both declaration macros and the real selector then.
    private func unloadedCourier(_ request: NFSSBodyFontRequest) -> FontInstance? {
        guard case .courier(let face)? = request.declaredFace, permitsDeclaredPickupContext,
              availableForDefinition(.control("T1+" + request.fields[1])),
              availableForDefinition(.control(request.physicalKey.descriptor)),
              textShapeSpecification(request.physicalKey.descriptor) == nil,
              selectedLatinFonts[request.physicalKey] == nil,
              nfssFonts.body[request.key] == nil else { return nil }
        return expectedDeclaredFont(request, face: .courier(face), live: true)
    }

    func loadPackedFontShape(_ token: TeXToken, kind: GroupKind, adjustment: Bool, level: Int) throws {
        guard (kind == .vbox || kind == .vtop || kind == .insertion), !adjustment,
              try isOriginalPackedDefinitionLoader(token) else {
            throw EngineDiagnostic(point: token.point,
                                   reason: "Unsupported material in a packed vbox: " + token.symbol.notation)
        }
        // A request in an enclosing box may have published an
        // observable effect consumed in this new box. Reject only
        // the cold loader, not unrelated warm or unobserved boxes.
        if let earlier = verticalBoxLevels.lazy.compactMap(\.earlierEagerFontRequest).first {
            throw fail("An earlier eager font request in a packed NFSS box is unsupported", at: earlier)
        }
        // The same loader used by the ordinary dispatcher, without
        // that dispatcher's unrelated text and alignment bookkeeping.
        try loadFontShape()
        nfssBodyAcquisition?.hasRunPackedFontLoader = true
        verticalBoxLevels[level].usedPackedFontLoader = true
    }

    // Internal vertical lists use a narrower dispatcher than the main
    // interpreter. Admit the live loader only from the original grouped
    // definition of a verified cache miss, never a vbox file load.
    private func isOriginalPackedDefinitionLoader(_ token: TeXToken) throws -> Bool {
        func sameSourceToken(_ actual: TeXToken, _ expected: TeXToken) -> Bool {
            actual.symbol == expected.symbol && actual.point == expected.point &&
                actual.protected == expected.protected && actual.frozenRelax == expected.frozenRelax
        }
        guard let acquisition = nfssBodyAcquisition,
              acquisition.stage == .pickup || acquisition.stage == .seriesAdjustment,
              permitsDeclaredPickupContext,
              saved.count == acquisition.outerDepth + 1, groups.last?.kind == .semiSimple,
              groups.last?.semi == true, afterAssignmentToken == nil, state.globalDefinitions == 0,
              assignmentPrefixes.isEmpty,
              // The live callback can set this flag after pickup begins
              // without changing the request key. The stock loader cannot
              // reproduce the delayed series/shape queue in that case.
              state.font.acquisitionAdjustmentPending == (acquisition.stage == .seriesAdjustment),
              token.symbol == .control("baren@fontshapeloader"), !token.protected, !token.frozenRelax,
              case .alias(.control("try@load@fontshape"))? = getMeaning(token),
              frames.count >= 2, let wrapper = frames.last, wrapper.reader == nil,
              wrapper.cursor == 1, wrapper.tokenCount == 1,
              case .macro(let kernelLoader)? = try Self.kernelControlMeaning("try@load@fontshape"),
              kernelLoader.body.count == 1, let expected = kernelLoader.body.first,
              sameSourceToken(token, expected), sameSourceToken(wrapper.token(at: 0), expected),
              case .macro(let definition)? = try Self.kernelControlMeaning("define@newfont") else { return false }
        let caller = frames[frames.count - 2]
        // The saved alias has the same source point even when user code
        // invokes try@load@fontshape itself. Prove the enclosing invocation
        // against the kernel definition's literal token frame, not its name.
        guard caller.reader == nil, caller.cursor > 0, caller.cursor < caller.tokenCount,
              caller.token(at: caller.cursor - 1).symbol == .control("try@load@fontshape"),
              try hasUnchangedBodyFontLoader(),
              let request = try directBodyFontRequest(includePickupShapes: true),
              request.key == acquisition.request.key,
              try hasLoadedPickupShape(request) || (acquisition.stage == .pickup && unloadedCourier(request) != nil),
              sameMeaning(getMeaning(controlToken("font@name")), acquisition.fontNameMeaning,
                          leftSymbol: .control("font@name"), rightSymbol: .control("font@name")) else { return false }
        // Both callers take the already-loaded branch. The adjustment
        // checks for a shape before a new selector has been published.
        if acquisition.stage == .seriesAdjustment {
            return caller.cursor == 1 && caller.tokenCount == 2 &&
                caller.token(at: 1).symbol == .control("baren@nfssbodyloaded") &&
                state.font.deferredBodySeries != nil && request.declaredFace?.permitsSeriesAdjustment != false
        }
        guard case .alias(.control("relax"))? = getMeaning(controlToken(request.key)) else { return false }
        return caller.tokenCount == definition.body.count && definition.body.indices.allSatisfy {
            sameSourceToken(caller.token(at: $0), definition.body[$0])
        }
    }

    private func hasLoadedPickupShape(_ request: NFSSBodyFontRequest) throws -> Bool {
        if request.declaredFace != nil { return declaredPickupFont(request, live: true) != nil }
        let descriptor = request.fields.joined(separator: "/")
        // A native measurement without the matching TeX selector is not
        // enough to distinguish a cold load from a cache hit.
        let family = request.fields[1]
        let key = "OT1+" + family
        guard let stock = Self.preloadedRomanAcquisitionShapes[descriptor] ?? Self.preloadedSansAcquisitionShapes[descriptor],
              selectedLatinFonts[request.physicalKey] == nil ||
                state.nativeNFSSFontCaches.contains(.control(request.key)),
              try bodyFontHelperIsUnchanged("split@name"), try bodyFontHelperIsUnchanged("@font@info"),
              (textShapeSpecification(descriptor) ?? stock) == stock,
              case .macro(let setup)? = try Self.kernelControlMeaning(key),
              matchesFontMacro(key, body: try setup.body.tokens(in: self)),
              try hasFiniteBodyFontSetup(family: family),
              matchesPlainFontShape(descriptor, specification: stock) else { return false }
        return true
    }

    private func matchesStockPickup(_ font: FontInstance, _ request: NFSSBodyFontRequest) throws -> Bool {
        let descriptor = request.physicalKey.descriptor
        guard let stock = request.pickupShape else { return false }
        let (name, size) = try nfssSizeRule(stock, at: request.sizeSP, descriptor: descriptor)
        return font.name == name && font.size == size && size == request.sizeSP
    }

    // Running fields and the empty-page reset each reselect a known
    // subset of body fonts. Require both caches and the TeX control to
    // agree before the hook, and again on return. Neither path may load
    // a new shape, publish a selector or correct an optical size.
    private func permitsInterpretedPickup(_ request: NFSSBodyFontRequest, font: FontInstance) throws -> Bool {
        if ordinaryBodyPickupSite && (!inMathMode || groups.last?.kind == .semiSimple) { return true }
        if request.declaredFace?.permitsRunningDefinition == true {
            // The same font can be selected for the first time in a
            // header and reused in the footer or on a later page.
            return try liveRunningField && font.size == request.sizeSP && scopedFontPickup() != nil
        }
        let key = TeXSymbol.control(request.key)
        switch request.declaredFace {
        case .ec(.roman)?:
            guard isPackingRunningPageMaterial else { return false }
        case .times(.ptmr8t)?, .palatino(.pplr8t)?:
            // Live headers and footers pack in their own measurement
            // frame. The separate empty-page reset must stay outside it.
            guard isPackingRunningPageMaterial ||
                (standardOutputPageContext?.executingFontPickup == true && !isMeasuringNativeColumn) else {
                return false
            }
        default: return false
        }
        guard io.shippingPage != nil, !isPackingRunningHead,
              !inMathMode, permitsDeclaredPickupLayout, !isPackingStandardOutputLayer, !isRunningNativeCustomOutput,
              font.size == request.sizeSP,
              state.nativeNFSSFontCaches.contains(key), nfssFonts.body[request.key] == font,
              case .textFont(let current)? = getMeaning(controlToken(request.key)), current == font,
              selectedLatinFonts[request.physicalKey] == NFSSPhysicalFont(
                name: font.name, sizeSP: font.size, hyphen: 45, skew: nil),
              try scopedFontPickup() != nil else { return false }
        return true
    }

    // Only the kernel's literal global font definition may escape the
    // field on a miss. A callback can also invoke extract@font, so check
    // both its frame and its caller, not just the font token's location.
    func permitsRunningFontDefinition(at point: SourcePoint) throws -> Bool {
        guard liveRunningField, let acquisition = nfssBodyAcquisition, acquisition.stage == .pickup,
              acquisition.request.declaredFace?.permitsRunningDefinition == true,
              saved.count == acquisition.outerDepth + 1, groups.last?.kind == .semiSimple,
              afterAssignmentToken == nil, state.globalDefinitions == 0,
              !state.nativeNFSSFontCaches.contains(.control(acquisition.request.key)),
              case .alias(.control("relax"))? = getMeaning(controlToken(acquisition.request.key)),
              frames.count >= 4 else { return false }
        // expandafter has put the selector and the font primitive on
        // separate one-token frames over the suspended extractor.
        let selector = frames[frames.count - 2]
        guard selector.reader == nil, selector.cursor == 0, selector.tokenCount == 1,
              selector.token(at: 0).symbol == .control(acquisition.request.key) else { return false }
        for (offset, name, last) in [(3, "extract@font", "font@name"), (4, "define@newfont", "extract@font")] {
            let frame = frames[frames.count - offset]
            guard frame.reader == nil, frame.cursor > 0, frame.cursor < frame.tokenCount,
                  frame.token(at: frame.cursor - 1).symbol == .control(last),
                  case .macro(let original)? = try Self.kernelControlMeaning(name),
                  frame.tokenCount == original.body.count,
                  original.body.indices.allSatisfy({ index in
                      let actual = frame.token(at: index), expected = original.body[index]
                      return actual.symbol == expected.symbol && actual.point == expected.point &&
                          actual.protected == expected.protected && actual.frozenRelax == expected.frozenRelax
                  }) else { return false }
            if offset == 3 {
                guard frame.cursor >= 2, frame.token(at: frame.cursor - 2).point == point else { return false }
            }
        }
        return true
    }

    func checkRunningFontDefinition(_ font: FontInstance, selector: TeXSymbol) throws {
        guard let acquisition = nfssBodyAcquisition, acquisition.stage == .pickup,
              acquisition.request.declaredFace?.permitsRunningDefinition == true, selector == .control(acquisition.request.key),
              declaredPickupFont(acquisition.request, live: true) == font else {
            throw fail("A changed running font definition is unsupported")
        }
    }

    private func beginInterpretedPickup(symbolRequest: NFSSBodyFontRequest? = nil) throws {
        if let symbolRequest {
            try checkUprightSymbolRequest(symbolRequest)
            state.font.acquisitionAdjustmentPending = false
        }
        if state.font.acquisitionAdjustmentPending {
            if let face = literalSmallCapsFace, literalPSNFSSField("shape", is: "sc") {
                throw fail("Unsupported T1 \(face.name) small-caps shape adjustment")
            }
            throw fail("A changed NFSS pickup outside direct roman body selection is unsupported")
        }
        guard let request = try directBodyFontRequest(includePickupShapes: true),
              symbolRequest?.key == request.key || (!NFSSBodyFontRequest.isUprightSymbol(request.fields) &&
                  (request.fields[1] == "cmr" || request.declaredFace != nil || request.pickupShape != nil)) else {
            throw fail("A changed NFSS pickup outside direct roman body selection is unsupported")
        }
        if let face = request.smallCapsFace {
            guard state.font.verifiedSmallCapsFace == face, try hasSmallCapsShapeProgram() else {
                throw fail("Unsupported T1 \(face.name) small-caps shape adjustment")
            }
        }
        if request.pickupShape != nil {
            guard try hasUnchangedBodyFontLoader(), try hasLoadedPickupShape(request) else {
                throw fail("A changed or unverified \(request.pickupFaceName) pickup is unsupported")
            }
            try checkBodyFontExtractionHelpers()
        }
        var correction: (key: String, font: FontInstance)?
        if let declared = request.declaredFace {
            guard let font = declaredPickupFont(request, live: true) ?? unloadedCourier(request),
                  try permitsInterpretedPickup(request, font: font), try hasUnchangedBodyFontLoader() else {
                throw fail("Unsupported declared T1 \(declared.family) pickup context or declaration")
            }
            // A native measurement can cache the physical size without
            // publishing TeX's exact selector (e.g. a custom output box).
            // Treating that state as new would run define@newfont on an
            // original hit. Different spellings of the same cached size
            // are also ambiguous unless their exact textual key is proven.
            // A page could now have used the preview in its running text.
            // Do not infer a miss from an absent selector after shipout.
            let mayHaveShipped = selectedLatinFonts.headingPreview == request.physicalKey &&
                pageProbe?.physicalShipoutCount != 0
            guard (!mayHaveShipped && selectedLatinFonts[request.physicalKey] == nil) ||
                    state.nativeNFSSFontCaches.contains(.control(request.key)) else {
                throw fail("Unproven cached selector during declared T1 \(declared.family) pickup: " + request.key)
            }
            if font.size != request.sizeSP {
                // Keep the requested spelling in font@name. The kernel
                // defines the design-size key separately, even on a hit
                // for that other key. Do not synthesize a second load.
                // The correction is executed, not bypassed. Packages may
                // append code to observe which physical key was defined.
                try checkOmittedBodyFontHelpers(["tryif@simple"])
                let name = request.physicalKey.descriptor + "/" + nfssSizeString(font.size)
                if !state.nativeNFSSFontCaches.contains(.control(request.key)) {
                    guard nfssFonts.canRegister([request.key, name]) else {
                        throw fail("NFSS body font instance limit exceeded")
                    }
                    correction = (name, font)
                }
            }
            try checkBodyFontExtractionHelpers()
            try checkOmittedBodyFontHelpers(["split@name", "@font@info"])
        }
        // Publishing a fresh relax for a native math-only selector would
        // turn an original hit into a miss and fire define@newfont again.
        if !state.nativeNFSSFontCaches.contains(.control(request.key)),
           fontIdentifiers.mayHaveMathRomanSelector(request.key) {
            throw fail("Unsupported NFSS pickup for an unpublished math selector: " + request.key)
        }
        try checkGlobalDefinitionsSupport(for: "selectfont")
        try checkBodySeriesPrimitives()
        try checkOmittedBodyFontHelpers(["curr@fontshape", "@forced@seriesfalse", "delayed@f@adjustment"])
        guard primitiveName(controlToken("baren@nfssbodyselected")) == "baren@nfssbodyselected" else {
            throw fail("A redefined NFSS body acquisition continuation is unsupported")
        }
        assign(.control("if@forced@series"), .alias(.control("iffalse")), global: false)
        publishBodyFontKey(controlToken(request.key))
        nfssBodyAcquisition = NFSSBodyAcquisition(request: request, outerDepth: saved.count,
            fontNameMeaning: getMeaning(controlToken("font@name"))!, conditionState: conditions, stage: .pickup)
        nfssBodyAcquisition?.opticalSizeCorrection = correction
        // Even a cache hit must execute the live wrapper. Its own ifx
        // determines whether to run the grouped definition program.
        try push([controlToken("pickup@font"), controlToken("baren@nfssbodyselected")])
    }

    func beginBodyFontAcquisition() throws -> Bool {
        guard nfssBodyAcquisition == nil else {
            throw fail("Reentrant selectfont during NFSS body acquisition is unsupported")
        }
        let body = document && !beginningDocument && !isPackingRunningHead && io.shippingPage == nil
        let changedPickup = try !hasKernelMeaning(controlToken("pickup@font"), named: "pickup@font")
            || !hasKernelMeaning(controlToken("define@newfont"), named: "define@newfont")
        if changedPickup {
            // The begin hook is marked running when *scheduled*, before
            // reference processing and the class's normal size reset. Only
            // extend interpreted pickup once its frame has started executing.
            let beginHook = document && beginningDocument && !inMathMode
                && !isPackingRunningHead && io.shippingPage == nil
                && hookRegistry.documentHook(.begin)?.phase == .running
                && frames.contains { $0.completesDocumentHook == .begin && $0.cursor > 0 }
            let outputReset = try standardOutputPageContext?.executingFontPickup == true
                && scopedFontPickup() != nil
            let fields = try isPackingRunningPageMaterial && scopedFontPickup() != nil
            guard body || beginHook || outputReset || fields,
                  fontProfile == .computerModern, !engineProfile.isJapanese else {
                throw fail("A changed NFSS pickup outside direct roman body selection is unsupported")
            }
        }
        guard fontProfile == .computerModern, !engineProfile.isJapanese else {
            state.font.acquisitionAdjustmentPending = false
            return false
        }
        let unchanged = try hasUnchangedBodyFontLoader()
        if isPackingRunningPageMaterial {
            guard unchanged else { throw fail("A changed NFSS loader in live running material is unsupported") }
            if !changedPickup { try checkOmittedBodyFontHelpers(["pickup@font"]) }
            try checkOmittedBodyFontHelpers(["curr@fontshape", "@forced@seriesfalse", "define@newfont", "split@name"])
        }
        if state.font.deferredBodySeries != nil {
            try beginBodySeriesAdjustment()
            return true
        }
        if body, literalPSNFSSField("encoding", is: "U"),
           let request = try directBodyFontRequest(includePickupShapes: true),
           try shouldPickUpUprightSymbol(request) {
            try beginInterpretedPickup(symbolRequest: request)
            return true
        }
        if changedPickup {
            try beginInterpretedPickup()
            return true
        }
        if body && !unchanged && state.font.acquisitionAdjustmentPending {
            throw fail("Series or shape adjustment with a changed NFSS loader is unsupported")
        }
        state.font.acquisitionAdjustmentPending = false
        guard let request = try directBodyFontRequest() else {
            if body && !unchanged {
                throw fail("This body font request with a changed NFSS loader is unsupported")
            }
            return false
        }
        if body && !unchanged {
            try checkBodyAcquisitionPrimitives()
            try checkOmittedBodyFontHelpers(["pickup@font", "curr@fontshape", "@forced@seriesfalse"])
        }
        let key = controlToken(request.key)
        if state.nativeNFSSFontCaches.contains(key.symbol),
           case .textFont(let font)? = getMeaning(key), nfssFonts.body[request.key] == font {
            if unchanged, request.fields[1] == "cmr", nfssFonts.bodyHyphenation[font.name] == nil {
                return false
            }
            try checkBodyAcquisitionPrimitives()
            try checkOmittedBodyFontHelpers(["pickup@font", "curr@fontshape", "@forced@seriesfalse"])
            if !unchanged { try checkBodyPhysicalFontPolicy(font, newHyphen: nil) }
            setTokenMacro("font@name", [key], global: true)
            try finishFontSelection(acquired: font)
            return true
        }
        // Existing callback-free declarations retain their established resolver.
        // Newly exposed extraction helpers must not be silently skipped by
        // that resolver when this finite font key still needs acquisition.
        // The cache-hit branch above executes no extractor in the original.
        if unchanged {
            try checkBodyFontExtractionHelpers()
            try checkOmittedBodyFontHelpers(["split@name", "sub@sfcnt", "s@fct@ssub", "s@fct@sub",
                "do@subst@correction", "tryif@simple", "@font@info"])
            // The stock OT1 roman declarations use unscaled direct names
            // or gen*. Neither calls the warning callback on an exact size.
            // A substitution, scaling program or altered declaration may.
            if try !hasKernelMeaning(controlToken("@font@warning"), named: "@font@warning") {
                let descriptor = request.fields.joined(separator: "/")
                guard let stock = Self.preloadedRomanAcquisitionShapes[descriptor],
                      textShapeSpecification(descriptor) ?? stock == stock,
                      !hasFontShapeAdjustment(descriptor),
                      try nfssSizeRule(stock, at: request.sizeSP, descriptor: descriptor).1 == request.sizeSP else {
                    throw fail("A redefined helper during NFSS body acquisition is unsupported: @font@warning")
                }
            }
        }
        guard body, !unchanged else { return false }
        try checkOmittedBodyFontHelpers(["define@newfont", "split@name"])
        let meaning = getMeaning(key)
        guard meaning == nil || sameMeaning(meaning, nil, leftSymbol: key.symbol, rightSymbol: .control("relax")) else {
            throw fail("A redefined NFSS body font cache is unsupported: " + request.key)
        }
        guard case .macro(let loader)? = getMeaning(controlToken("try@load@fontshape")),
              loader.prefix.isEmpty, loader.delimiters.isEmpty, loader.optionalFirst == nil else {
            throw fail("An argument-taking or nonmacro NFSS body loader is unsupported")
        }
        for name in ["baren@nfssbodyloaded", "baren@nfssbodyselected"] {
            guard primitiveName(controlToken(name)) == name else {
                throw fail("A redefined NFSS body acquisition continuation is unsupported")
            }
        }
        guard nfssFonts.canRegister(request.key) else {
            throw fail("NFSS body font instance limit exceeded")
        }
        try checkBodyAcquisitionPrimitives()
        try checkBodyFontExtractionHelpers()
        guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
        publishBodyFontKey(key)
        nfssBodyAcquisition = NFSSBodyAcquisition(request: request, outerDepth: saved.count,
            fontNameMeaning: getMeaning(controlToken("font@name"))!, conditionState: conditions)
        textGroupBoundary()
        beginGroup(.semiSimple, semi: true)
        // define@newfont splits the string of the key inside its local group.
        // These tokens have string categories, not the caller's categories.
        for (name, value) in zip(["encoding", "family", "series", "shape", "size"],
                                 request.fields + [request.sizeText]) {
            setTokenMacro("f@" + name, symbolList(value, point))
        }
        assign(.control("typeout"), getMeaning(controlToken("@font@info")) ?? .undefined, global: false)
        state.escapeCharacter = -1
        try push([controlToken("try@load@fontshape"), controlToken("baren@nfssbodyloaded")])
        return true
    }

    func completeBodyFontAcquisition() throws {
        if nfssBodyAcquisition?.stage == .typewriterSubstitution {
            try completeTypewriterBodySubstitution()
            return
        }
        if nfssBodyAcquisition?.stage == .seriesMerge {
            try completeBodySeriesMerge()
            return
        }
        if nfssBodyAcquisition?.stage == .seriesAdjustment {
            try completeBodySeriesAdjustment()
            return
        }
        try checkGlobalDefinitionsSupport(for: "selectfont")
        try checkBodyAcquisitionPrimitives()
        try checkBodyFontExtractionHelpers()
        guard var acquisition = nfssBodyAcquisition, acquisition.stage == .acquisition, acquisition.font == nil,
              saved.count == acquisition.outerDepth + 1, groups.last?.semi == true else {
            throw fail("An altered NFSS body acquisition group is unsupported")
        }
        try checkBodyAcquisitionConditions(acquisition)
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment during NFSS body acquisition is unsupported")
        }
        let request = acquisition.request
        guard let current = try directBodyFontRequest(), current.key == request.key,
              sameMeaning(getMeaning(controlToken("font@name")), acquisition.fontNameMeaning,
                          leftSymbol: .control("font@name"), rightSymbol: .control("font@name")) else {
            throw fail("Changing the request inside an NFSS body loader is unsupported")
        }
        if request.fields[1] == "cmtt", request.fields[2] == "bx" {
            try beginTypewriterBodySubstitution(acquisition)
            return
        }
        let physical = try directBodyPhysicalFont(request)
        let font = FontInstance(name: physical.name, size: physical.sizeSP)
        let key = physical.sizeSP == request.sizeSP ? request.key
            : request.fields.joined(separator: "/") + "/" + nfssSizeString(physical.sizeSP)
        try registerFontIdentifier(font, named: key)
        nfssFonts.recordAcquisition(font, hyphen: fontHyphenCharacters[font, default: 45])
        try rememberNativeBodyFontCache(request.key, font: font)
        acquisition.font = font
        nfssBodyAcquisition = acquisition
        // endGroup restores locals and inserts aftergroup tokens ahead of the
        // selection continuation. Global definitions and messages stay live.
        try push([controlToken("baren@nfssbodyselected")])
        try endGroup(semi: true)
    }

    func finishBodyFontAcquisition() throws {
        if nfssBodyAcquisition?.stage == .seriesAdjustment {
            try finishBodySeriesAdjustment()
            return
        }
        try checkGlobalDefinitionsSupport(for: "selectfont")
        guard let acquisition = nfssBodyAcquisition, saved.count == acquisition.outerDepth,
              case .textFont(let font)? = getMeaning(controlToken(acquisition.selectedKey)),
              acquisition.stage == .pickup || acquisition.font == font,
              afterAssignmentToken == nil else {
            throw fail("An altered NFSS body acquisition continuation is unsupported")
        }
        try checkBodyAcquisitionConditions(acquisition)
        // Callback changes to the outer request must not be silently replaced.
        guard let request = try directBodyFontRequest(includePickupShapes: acquisition.stage == .pickup),
              request.key == acquisition.request.key else {
            throw fail("Changing the request after an NFSS body loader is unsupported")
        }
        if NFSSBodyFontRequest.isUprightSymbol(request.fields) {
            try checkUprightSymbolSelection(acquisition, font: font)
        } else if !sameMeaning(getMeaning(controlToken("font@name")), acquisition.fontNameMeaning,
                               leftSymbol: .control("font@name"), rightSymbol: .control("font@name")) {
            throw fail("Changing the font key after an NFSS body loader is unsupported")
        }
        if acquisition.stage == .pickup {
            // An intervening let destroys ownership even when it restores
            // an equal selector. Do not promote that result to a native hit.
            let symbol = TeXSymbol.control(acquisition.selectedKey)
            guard state.nativeNFSSFontCaches.contains(symbol), nfssFonts.body[acquisition.selectedKey] == font,
                  saved.allSatisfy({ $0.nativeNFSSFontCaches.contains(symbol) }) else {
                throw fail("A redefined NFSS body font cache is unsupported: " + request.key)
            }
            if let declared = request.declaredFace {
                if let face = request.smallCapsFace {
                    guard state.font.verifiedSmallCapsFace == face, try hasSmallCapsShapeProgram() else {
                        throw fail("Unsupported T1 \(face.name) small-caps shape adjustment")
                    }
                }
                guard acquisition.opticalSizeCorrection == nil else {
                    throw fail("Missing EC optical-size correction: " + request.key)
                }
                guard try permitsInterpretedPickup(request, font: font), declaredPickupFont(request, live: true) == font,
                      fontHyphenCharacters[font, default: 45] == declared.hyphen, try hasUnchangedBodyFontLoader(),
                      nfssFonts.physical.allSatisfy({
                          $0.name != font.name || fontHyphenCharacters[$0, default: 45] == declared.hyphen
                      }) else {
                    throw fail("Unsupported declared T1 \(declared.family) pickup font or hyphen policy")
                }
                // The ordinary resolver uses this second physical cache.
                // Retain the acquired size when a later selection restores
                // the original pickup macro or the surrounding group ends.
                try retainDeclaredPickupSelection(font, for: request)
            } else {
                if request.pickupShape != nil {
                    guard try hasLoadedPickupShape(request), try matchesStockPickup(font, request) else {
                        throw fail("A changed or unverified \(request.pickupFaceName) pickup is unsupported")
                    }
                } else if !font.name.hasPrefix("cmr") && !font.name.hasPrefix("cmbx") {
                    throw fail("A nonroman physical font during NFSS pickup is unsupported")
                }
                try checkBodyPhysicalFontPolicy(font, newHyphen: nil)
            }
            nfssFonts.recordAcquisition(font, hyphen: fontHyphenCharacters[font, default: 45])
        }
        if acquisition.stage == .typewriterSubstitution {
            let target = typewriterSubstitutionTarget(acquisition.request)
            guard case .textFont(let corrected)? = getMeaning(controlToken(target.key)), corrected == font else {
                throw fail("An altered NFSS substitution cache correction is unsupported")
            }
            try rememberExecutedBodyFontCache(target.key, font: font)
        }
        nfssBodyAcquisition = nil
        try finishFontSelection(acquired: font)
    }

    func checkBodyAcquisitionConditions(_ acquisition: NFSSBodyAcquisition) throws {
        guard conditions.count == acquisition.conditionState.count,
              zip(conditions, acquisition.conditionState).allSatisfy({
                  $0.type == $1.type && $0.branch == $1.branch
              }) else {
            throw fail("Changing conditional state across NFSS body acquisition is unsupported")
        }
    }

    // Existing preamble selection remains on its established adapter. Record
    // only callback-free selections so a later body wrapper sees their hits.
    func rememberBodyFontSelection() throws {
        guard !isPackingRunningHead, io.shippingPage == nil,
              let request = try directBodyFontRequest(includeStockSelectors: true, includePickupShapes: true),
              try hasUnchangedBodyFontLoader() else { return }
        let substitution = NFSSBodyFontRequest.isBoldSubstitution(request.fields)
        let target = substitution ? request.replacingSeries("b") : request
        if target.declaredFace != nil {
            guard permitsDeclaredPickupContext, let declared = declaredPickupFont(target) else { return }
            if substitution {
                let spec = "<->ssub*" + request.fields[1] + "/b/n"
                let descriptor = request.fields.joined(separator: "/")
                guard textShapeSpecification(descriptor) == spec,
                      matchesPlainFontShape(descriptor, specification: spec) else { return }
                try checkOmittedBodyFontHelpers(["s@fct@ssub", "sub@sfcnt", "do@subst@correction", "extract@font"])
            }
            if let face = request.smallCapsFace {
                guard state.font.verifiedSmallCapsFace == face, try hasSmallCapsShapeProgram() else { return }
                // A later size-only selection can publish another global key
                // while the verified shape survives a local key redirection.
                try checkOmittedBodyFontHelpers(["curr@fontshape"])
            }
            let selected = try selectedTextFont()
            guard declared == FontInstance(name: selected.name, size: selected.size) else { return }
        }
        let key = controlToken(request.key)
        // The public selector updates this global key on every selection,
        // including a callback-free selection before a later loader wrapper.
        setTokenMacro("font@name", [key], global: true)
        if nfssFonts.body[request.key] != nil { return }
        guard getMeaning(key) == nil || sameMeaning(getMeaning(key), nil,
                  leftSymbol: key.symbol, rightSymbol: .control("relax")) else { return }
        let selected = try selectedTextFont()
        let font = FontInstance(name: selected.name, size: selected.size)
        if substitution {
            // The requested bx key stays in font@name. The original silent
            // substitution also makes its b target available after the group.
            try checkSubstitutionCapacity(request, target: target)
            if nfssFonts.body[target.key] == nil {
                let existing = getMeaning(controlToken(target.key))
                guard existing == nil || sameMeaning(existing, nil, leftSymbol: .control(target.key),
                                                      rightSymbol: .control("relax")) else {
                    throw fail("A changed bold substitution target is unsupported")
                }
                try rememberNativeBodyFontCache(target.key, font: font)
            }
        }
        if !isFiniteBodyFontFields(request.fields) {
            // Unchanged stock selections still publish the requested key,
            // even when the physical descriptor uses a substituted size.
            // Do not enable the separate loader-callback path for this key.
            try rememberNativeBodyFontCache(request.key, font: font)
            return
        }
        if request.fields[1] == "cmr" {
            // Record only requests for which this finite extractor agrees
            // with the old stock resolver. A cache hit must preserve the
            // physical name and size produced by the current declaration.
            guard let physical = try JobDeadline.attempt({ try directBodyPhysicalFont(request) }),
                  physical.name == font.name, physical.sizeSP == font.size else { return }
        }
        if request.fields[1] == "cmtt", request.fields[2] == "bx" {
            // The original silent substitution also defines the target key
            // after the acquisition group. Retain that provenance when an
            // earlier callback-free selection used the same finite program.
            let target = typewriterSubstitutionTarget(request)
            try checkOmittedBodyFontHelpers(["sub@sfcnt", "do@subst@correction", "extract@font"])
            guard textShapeSpecification(request.fields.joined(separator: "/")) == "<->ssub*cmtt/m/" + request.fields[3],
                  let physical = try JobDeadline.attempt({ try directBodyPhysicalFont(target) }),
                  physical.name == font.name, physical.sizeSP == font.size else { return }
            // Neither global selector may be published until both fit.
            try checkSubstitutionCapacity(request, target: target)
            try rememberNativeBodyFontCache(target.key, font: font)
        }
        try rememberNativeBodyFontCache(request.key, font: font)
    }

    func rememberNativeBodyFontCache(_ name: String, font: FontInstance) throws {
        try registerBodyFont(name, font: font)
        let symbol = TeXSymbol.control(name)
        assign(symbol, .textFont(font), global: true)
        // Font acquisition defines its cache globally. Its provenance must
        // follow the same save-stack updates, then ordinary assignments clear
        // it even when they restore an equal saved font selector.
        recordBodyFontProvenance(symbol)
    }

    // The retained extraction program has already defined these selectors
    // globally. Record that result without assigning again: a later callback
    // can hide a changed global definition behind an equal local selector.
    // Repeating a global assignment would silently destroy that saved value.
    func rememberExecutedBodyFontCache(_ name: String, font: FontInstance) throws {
        let symbol = TeXSymbol.control(name)
        guard case .textFont(let current)? = state.definitions[symbol], current == font,
              saved.allSatisfy({ snapshot in
                  guard case .textFont(let previous)? = snapshot.definitions[symbol] else { return false }
                  return previous == font
              }) else {
            throw fail("An altered globally defined NFSS body font cache is unsupported: " + name)
        }
        try registerBodyFont(name, font: font)
        recordBodyFontProvenance(symbol)
    }

    private func registerBodyFont(_ name: String, font: FontInstance) throws {
        guard nfssFonts.register(font, as: name) else {
            throw fail("NFSS body font instance limit exceeded")
        }
    }

    func recordBodyFontProvenance(_ symbol: TeXSymbol) {
        state.nativeNFSSFontCaches.insert(symbol)
        for i in saved.indices { saved[i].nativeNFSSFontCaches.insert(symbol) }
    }

    func applyAcquiredBodyFont(_ font: FontInstance) throws {
        guard var face = TextFace(rawValue: font.name), face.hasDeclaredSize else {
            throw fail("Unavailable acquired NFSS body font")
        }
        // Retain the established Page IR face for an unchanged stock roman
        // selection. A declaration selecting a different TFM or a nonstock
        // physical size still carries its exact declared face and size.
        if let request = try directBodyFontRequest(), request.fields[1] == "cmr",
           font.size == StockTextFace.canonicalSize(request.sizeSP) {
            let stock: TextFace = request.fields[2] == "m" ? .regular : .bold
            if try StockTextFace.select(stock, at: font.size).name == font.name { face = stock }
        }
        if state.font.face != face || state.dimensions["fontsize"] != font.size { state.font.pending = true }
        state.font.declaredSizeSP = font.size
        let allowed = (0...255).contains(fontHyphenCharacters[font, default: 45])
        if emittedFontHyphenation[face, default: true] != allowed {
            emit(.fontHyphenation(face, allowed: allowed))
            emittedFontHyphenation[face] = allowed
        }
        chooseFontFace(face)
        state.font.explicitFields = false
    }

    func rememberSelectedNFSSPhysicalFont() throws {
        guard fontProfile == .computerModern, !state.font.isNull else { return }
        let selected = try selectedTextFont()
        let font = FontInstance(name: selected.name, size: selected.size)
        nfssFonts.record(font)
        if let descriptor = state.font.face.stockNFSSDescriptor, engineProfile.usesPDFTeXPrimitives {
            try registerFontIdentifier(font, named: descriptor + "/" + nfssSizeString(font.size))
        }
        try checkRetainedBodyFontPolicy(font)
    }

    func checkRetainedBodyFontPolicy(_ font: FontInstance) throws {
        guard let allowed = nfssFonts.bodyHyphenation[font.name] else { return }
        guard nfssFonts.physical.allSatisfy({
            $0.name != font.name || (0...255).contains(fontHyphenCharacters[$0, default: 45]) == allowed
        }) else {
            throw fail("Mixed physical-font hyphen policies during NFSS body acquisition are unsupported")
        }
    }

    func isDeclaredTypewriter(_ font: FontInstance) -> Bool {
        guard let acquisition = nfssBodyAcquisition, acquisition.stage == .pickup,
              acquisition.request.declaredFace?.isTypewriter == true else { return false }
        return declaredPickupFont(acquisition.request, live: true) == font
    }

    func isAdditionalStockPickup(_ font: FontInstance) -> Bool {
        guard let acquisition = nfssBodyAcquisition, acquisition.stage == .pickup,
              acquisition.request.pickupShape != nil else { return false }
        return (try? matchesStockPickup(font, acquisition.request)) == true
    }

    func checkBodyPhysicalFontPolicy(_ font: FontInstance, newHyphen: Int?, initiallyAbsent: Bool = false) throws {
        // Layout records hyphenation by face. This finite path must not make
        // instances sharing that face disagree, or change a shared roman
        // face's policy. The stock roman family merely retains hyphenchar=45.
        let typewriters: Set<String> = ["cmtt8", "cmtt9", "cmtt10", "cmtt12", "cmitt10", "cmsltt10", "cmtcsc10"]
        let old = fontHyphenCharacters[font, default: 45]
        let retainingStock = (font.name.hasPrefix("cmr") || font.name.hasPrefix("cmbx") ||
            isAdditionalStockPickup(font)) && old == 45 && (newHyphen == nil || newHyphen == 45)
        guard typewriters.contains(font.name) || retainingStock || isDeclaredTypewriter(font) else {
            throw fail("Changing a shared physical font during NFSS body acquisition is unsupported")
        }
        let target = newHyphen ?? old
        if !initiallyAbsent, nfssFonts.physical.contains(font), newHyphen != nil, old != target {
            throw fail("Changing an existing physical font's hyphen character during body acquisition is unsupported")
        }
        let allowed = (0...255).contains(target)
        guard nfssFonts.physical.allSatisfy({
            (initiallyAbsent && $0 == font) || $0.name != font.name ||
                (0...255).contains(fontHyphenCharacters[$0, default: 45]) == allowed
        }) else {
            throw fail("Mixed physical-font hyphen policies during NFSS body acquisition are unsupported")
        }
    }
}
