// A finite body-acquisition path for the preloaded OT1 typewriter family.
// TeX font keys retain the spelling of f@size; physical TFM instances do not.
struct NFSSBodyFontRequest {
    let key: String
    let fields: [String]
    let sizeText: String
    let sizeSP: Int64
}

struct NFSSBodyAcquisition {
    let request: NFSSBodyFontRequest
    let outerDepth: Int
    let fontNameMeaning: TeXMeaning
    let conditionState: [EngineJob.ConditionalFrame]
    var font: FontInstance?
}

extension EngineJob {
    private func checkBodyAcquisitionPrimitives() throws {
        for name in ["begingroup", "endgroup", "let", "def", "edef", "xdef", "font", "hyphenchar", "skewchar",
                     "global", "expandafter", "ifx", "csname", "endcsname", "relax", "string",
                     "if", "ifdim", "else", "fi", "the", "escapechar"] {
            guard isOriginalPrimitive(controlToken(name)) else {
                throw fail("A redefined primitive during NFSS body acquisition is unsupported: " + name)
            }
        }
    }

    private func checkOmittedBodyFontHelpers(_ names: [String]) throws {
        for name in names {
            let token = controlToken(name)
            let current = getMeaning(token)
            let expected = try Self.kernelControlMeaning(name)
            let unchanged = expected == nil ? current == nil :
                sameMeaning(current, expected, leftSymbol: token.symbol, rightSymbol: token.symbol)
            guard unchanged else {
                throw fail("A redefined helper during NFSS body acquisition is unsupported: " + name)
            }
        }
    }

    private func checkBodyFontExtractionHelpers() throws {
        try checkOmittedBodyFontHelpers([
            "extract@font", "get@external@font", "curr@fontshape", "wrong@fontshape",
            "try@size@range", "extract@rangefontinfo", "is@range", "check@single", "check@range",
            "set@simple@size@args", "extract@sizefn", "set@size@funct@args", "set@size@funct@args@",
            "execute@size@function", "s@fct@", "empty@sfcnt", "remove@angles", "remove@star", "remove@to@nnil", "ifnot@nil",
            "@ifnextchar", "@ifnch", "@xifnch", "@empty", "space", "@tempdimb", "lower@bound", "upper@bound"
        ])
        guard case .dimensionRegister(11)? = getMeaning(controlToken("p@")), state.dimensions["p@"] == 65536,
              case .dimensionRegister(12)? = getMeaning(controlToken("z@")), state.dimensions["z@"] == 0 else {
            throw fail("Changed dimension constants during NFSS body acquisition are unsupported")
        }
    }

    private func hasUnchangedBodyFontLoader() throws -> Bool {
        for name in ["try@load@fontshape", "baren@fontshapeloader"] {
            let token = controlToken(name)
            if !sameMeaning(getMeaning(token), try Self.kernelControlMeaning(name),
                            leftSymbol: token.symbol, rightSymbol: token.symbol) { return false }
        }
        return true
    }

    private func directBodyFontRequest() throws -> NFSSBodyFontRequest? {
        guard fontProfile == .computerModern, !engineProfile.isJapanese else { return nil }
        let fields = try ["encoding", "family", "series", "shape"].map {
            try textValue([controlToken("f@" + $0)])
        }
        guard fields == ["OT1", "cmtt", "m", "n"] else { return nil }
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

    func beginBodyFontAcquisition() throws -> Bool {
        guard nfssBodyAcquisition == nil else {
            throw fail("Reentrant selectfont during NFSS body acquisition is unsupported")
        }
        guard fontProfile == .computerModern, !engineProfile.isJapanese else {
            state.font.acquisitionAdjustmentPending = false
            return false
        }
        let unchanged = try hasUnchangedBodyFontLoader()
        if isPackingRunningPageMaterial {
            guard unchanged else { throw fail("A changed NFSS loader in live running material is unsupported") }
            try checkOmittedBodyFontHelpers(["pickup@font", "curr@fontshape", "@forced@seriesfalse", "define@newfont", "split@name"])
        }
        let body = document && !beginningDocument && !isPackingRunningHead && io.shippingPage == nil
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
        if case .textFont(let font)? = getMeaning(key), acquiredBodyFonts[request.key] == font {
            try checkBodyAcquisitionPrimitives()
            try checkOmittedBodyFontHelpers(["pickup@font", "curr@fontshape", "@forced@seriesfalse"])
            if !unchanged { try checkBodyPhysicalFontPolicy(font, newHyphen: nil) }
            setTokenMacro("font@name", [key], global: true)
            try finishFontSelection(acquired: font)
            return true
        }
        // Existing callback-free declarations retain their established resolver.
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
        guard acquiredBodyFonts.count < 4096 || acquiredBodyFonts[request.key] != nil else {
            throw fail("NFSS body font instance limit exceeded")
        }
        try checkBodyAcquisitionPrimitives()
        try checkBodyFontExtractionHelpers()
        guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
        if !isDefined(key.symbol) {
            let wasAbsent = state.definitions[key.symbol] == nil
            assign(key.symbol, .alias(.control("relax")), global: false, applyingGlobalDefinitions: false)
            if wasAbsent { state.implicitlyCreatedControls.insert(key.symbol) }
        }
        setTokenMacro("font@name", [key], global: true)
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
        try checkGlobalDefinitionsSupport(for: "selectfont")
        try checkBodyAcquisitionPrimitives()
        try checkBodyFontExtractionHelpers()
        guard var acquisition = nfssBodyAcquisition, acquisition.font == nil,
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
        let physical = try directBodyPhysicalFont(request)
        let font = FontInstance(name: physical.name, size: physical.sizeSP)
        knownNFSSPhysicalFonts.insert(font)
        bodyAcquisitionHyphenPolicies[font.name] = (0...255).contains(fontHyphenCharacters[font, default: 45])
        assign(.control(request.key), .textFont(font), global: true)
        acquiredBodyFonts[request.key] = font
        acquisition.font = font
        nfssBodyAcquisition = acquisition
        // endGroup restores locals and inserts aftergroup tokens ahead of the
        // selection continuation. Global definitions and messages stay live.
        try push([controlToken("baren@nfssbodyselected")])
        try endGroup(semi: true)
    }

    func finishBodyFontAcquisition() throws {
        try checkGlobalDefinitionsSupport(for: "selectfont")
        guard let acquisition = nfssBodyAcquisition, let font = acquisition.font,
              saved.count == acquisition.outerDepth,
              case .textFont(let selected)? = getMeaning(controlToken(acquisition.request.key)), selected == font,
              afterAssignmentToken == nil else {
            throw fail("An altered NFSS body acquisition continuation is unsupported")
        }
        try checkBodyAcquisitionConditions(acquisition)
        // Callback changes to the outer request must not be silently replaced.
        guard let request = try directBodyFontRequest(), request.key == acquisition.request.key else {
            throw fail("Changing the request after an NFSS body loader is unsupported")
        }
        guard sameMeaning(getMeaning(controlToken("font@name")), acquisition.fontNameMeaning,
                          leftSymbol: .control("font@name"), rightSymbol: .control("font@name")) else {
            throw fail("Changing the font key after an NFSS body loader is unsupported")
        }
        nfssBodyAcquisition = nil
        try finishFontSelection(acquired: font)
    }

    private func checkBodyAcquisitionConditions(_ acquisition: NFSSBodyAcquisition) throws {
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
              let request = try directBodyFontRequest(), try hasUnchangedBodyFontLoader() else { return }
        let key = controlToken(request.key)
        if acquiredBodyFonts[request.key] != nil { return }
        guard getMeaning(key) == nil || sameMeaning(getMeaning(key), nil,
                  leftSymbol: key.symbol, rightSymbol: .control("relax")) else { return }
        let selected = try selectedTextFont()
        let font = FontInstance(name: selected.name, size: selected.size)
        guard acquiredBodyFonts.count < 4096 else { throw fail("NFSS body font instance limit exceeded") }
        assign(key.symbol, .textFont(font), global: true)
        acquiredBodyFonts[request.key] = font
    }

    func applyAcquiredBodyFont(_ font: FontInstance) throws {
        guard let face = BarenFontFace(rawValue: font.name), face.hasDeclaredSize else {
            throw fail("Unavailable acquired NFSS body font")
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
        knownNFSSPhysicalFonts.insert(font)
        try checkRetainedBodyFontPolicy(font)
    }

    func checkRetainedBodyFontPolicy(_ font: FontInstance) throws {
        guard let allowed = bodyAcquisitionHyphenPolicies[font.name] else { return }
        guard knownNFSSPhysicalFonts.allSatisfy({
            $0.name != font.name || (0...255).contains(fontHyphenCharacters[$0, default: 45]) == allowed
        }) else {
            throw fail("Mixed physical-font hyphen policies during NFSS body acquisition are unsupported")
        }
    }

    func checkBodyPhysicalFontPolicy(_ font: FontInstance, newHyphen: Int?) throws {
        // Layout records hyphenation by face. This finite path must not make
        // instances sharing that face disagree, or modify a shared roman face.
        let typewriters: Set<String> = ["cmtt8", "cmtt9", "cmtt10", "cmtt12", "cmitt10", "cmsltt10", "cmtcsc10"]
        guard typewriters.contains(font.name) else {
            throw fail("Changing a shared physical font during NFSS body acquisition is unsupported")
        }
        let old = fontHyphenCharacters[font, default: 45]
        let target = newHyphen ?? old
        if knownNFSSPhysicalFonts.contains(font), newHyphen != nil, old != target {
            throw fail("Changing an existing physical font's hyphen character during body acquisition is unsupported")
        }
        let allowed = (0...255).contains(target)
        guard knownNFSSPhysicalFonts.allSatisfy({
            $0.name != font.name || (0...255).contains(fontHyphenCharacters[$0, default: 45]) == allowed
        }) else {
            throw fail("Mixed physical-font hyphen policies during NFSS body acquisition are unsupported")
        }
    }
}
