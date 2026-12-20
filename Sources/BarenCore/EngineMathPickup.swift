// LaTeX-derived family installation adapted under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources and changes.

extension EngineJob {
    // A package may use g@addto@macro to append a local action. Retain the
    // complete original lookup, and run the actual extended macro, including
    // its conditionals. A replacement loader needs a different interpreter.
    func scopedFontPickup() throws -> [TeXSymbol]? {
        guard fontProfile == .computerModern, engineProfile.usesPDFTeXPrimitives,
              let actual = standardOutputMacroSymbols(getMeaning(controlToken("pickup@font"))),
              let stock = standardOutputMacroSymbols(try Self.kernelControlMeaning("pickup@font")),
              actual.starts(with: stock), actual.dropFirst(stock.count).first == .control("begingroup"),
              actual.last == .control("endgroup"), try hasUnchangedBodyFontLoader() else { return nil }
        return actual
    }

    private enum PickupTarget {
        case symbol(String)
        case allocating(String)
        case installed

        var control: String? {
            switch self {
            case .symbol(let name), .allocating(let name): return name
            case .installed: return nil
            }
        }
    }

    private typealias PickupFamily = (index: Int, target: PickupTarget, face: String)

    // Check both the selector and its normal-version face before assigning
    // a family. The installed program retains its declaration order.
    static let normalPickupAlphabets = ["mathbf": "OT1/cmr/bx/n", "mathbbm": "U/bbm/m/n"]

    func executeMathFontPickup(_ pickup: [TeXSymbol], layout: MathLayout) throws {
        let extra = layout.parameters.familyFaces
        // Use the installed version's order and symbol names. Loading an
        // optional family before AMS changes every following family number.
        let supported = ["U/msa/m/n", "U/msb/m/n", "U/eur/m/n", "U/rsfs/m/n", "OML/txmi/m/it"]
        let version = mathFonts.installed.name
        let bold = version == "bold"
        let stockBold = [0: "OT1/cmr/bx/n", 1: "OML/cmm/b/it", 2: "OMS/cmsy/b/n"]
        let assigned = mathFonts.allocations[version] ?? [:]
        guard extra.allSatisfy({ index, face in
                  if index < 4 { return bold && stockBold[index] == face }
                  if let name = assigned.first(where: { $0.value == index })?.key {
                      return !bold && Self.normalPickupAlphabets[name] == face
                  }
                  return (4...15).contains(index) && (supported.contains(face) || (bold && face == "U/eur/b/n"))
              }), bold || version == "normal", let program = mathFonts.installed.program,
              saved.count < 512, nfssBodyAcquisition == nil, state.globalDefinitions == 0,
              afterAssignmentToken == nil, assignmentPrefixes.isEmpty else {
            throw fail("Unsupported NFSS math pickup context")
        }
        try checkOmittedBodyFontHelpers(["math@fonts"])
        if bold { try checkBoldPickupDeclaration() }
        for name in assigned.keys.sorted() {
            if let face = Self.normalPickupAlphabets[name] { try checkAlphabetPickupDeclaration(face) }
        }
        let families = program.entries.compactMap { entry -> PickupFamily? in
            if case .symbol(let name, let index) = entry.selector { return (index, .symbol("sym" + name), entry.face) }
            if case .alphabet(let name) = entry.selector, let index = assigned[name],
               Self.normalPickupAlphabets[name] == entry.face {
                return (index, .installed, entry.face)
            }
            return nil
        }
        // The alphabet's slot can follow AMS numerically while its
        // declaration precedes AMS. Check coverage without changing order.
        let count = 4 + extra.keys.filter { $0 >= 4 }.count
        guard families.map({ $0.index }).sorted() == Array(0..<count) else {
            throw fail("Unsupported math version during NFSS pickup")
        }
        try executeFamilyPickups(pickup, layout: layout, families: families)
    }

    // The first independent alphabet selection happens after math setup.
    // Its family count still has the previous value during all three calls.
    func executeAlphabetPickup(_ pickup: [TeXSymbol], family: Int, face: String) throws {
        guard (4...15).contains(family), let installed = mathFonts.lastSettings,
              inMathMode, !mathFonts.executingPickup, !isPackingRunningHead, !isPackingRunningPageMaterial,
              io.shippingPage == nil,
              !isMeasuringNativeColumn, !isRunningNativeCustomOutput,
              saved.count < 512, nfssBodyAcquisition == nil, state.globalDefinitions == 0,
              afterAssignmentToken == nil, assignmentPrefixes.isEmpty else {
            throw fail("Unsupported NFSS alphabet pickup context")
        }
        try checkOmittedBodyFontHelpers(["math@fonts", "getanddefine@fonts", "define@newfont"])
        try checkAlphabetPickupDeclaration(face)
        var parameters = installed.parameters
        parameters.familyFaces[family] = face
        let layout = MathLayout(baseSize: installed.size, metrics: try Self.fixedFontMetrics.get(), parameters: parameters)
        try executeFamilyPickups(pickup, layout: layout, families: [(family, .allocating("c@mv@normal"), face)])
    }

    private func checkAlphabetPickupDeclaration(_ face: String) throws {
        if face == "OT1/cmr/bx/n" { return try checkBoldPickupDeclaration() }
        // The compact BBM mapping is valid only without a replacement
        // family or size program. Callbacks can change either control.
        guard face == "U/bbm/m/n", textShapeSpecification(face) == nil,
              [face, "U+bbm"].allSatisfy({ getMeaning(controlToken($0)) == nil || standardOutputRelax($0) }) else {
            throw fail("Changed math alphabet declaration during NFSS pickup: " + face)
        }
    }

    private func checkBoldPickupDeclaration() throws {
        let face = "OT1/cmr/bx/n"
        // fix-cm and type1cm replace the discrete optical sizes with
        // intervals. Verify both the live declaration and each physical
        // face before handing its selector to the pickup program.
        guard let stock = Self.preloadedRomanAcquisitionShapes[face] else {
            throw fail("Missing stock bold math alphabet declaration")
        }
        let spec = textShapeSpecification(face) ?? stock
        let continuous = "<-6>cmbx5<6-7>cmbx6<7-8>cmbx7<8-9>cmbx8<9-10>cmbx9<10-12>cmbx10<12->cmbx12"
        guard spec == stock || spec == continuous,
              matchesPlainFontShape(face, specification: spec) else {
            throw fail("Changed bold math alphabet declaration during NFSS pickup")
        }
    }

    private func executeFamilyPickups(_ pickup: [TeXSymbol], layout: MathLayout,
                                      families: [PickupFamily]) throws {
        let extra = layout.parameters.familyFaces
        mathFonts.executingPickup = true
        defer { mathFonts.executingPickup = false }
        let depth = saved.count
        beginGroup(.semiSimple, semi: true)
        state.escapeCharacter = -1
        // The kernel builds this register program one family at a time.
        // Later pickups can inspect even the partially constructed macro.
        var assignments: [TeXToken] = []
        setTokenMacro("math@fonts", assignments)
        let declarations = families.flatMap { _, target, face -> [String] in
            let parts = face.split(separator: "/")
            let spec = RegisterSymbolFamily(face: face)?.skewedSizeRule ?? textShapeSpecification(face) ??
                Self.preloadedRomanAcquisitionShapes[face]
            var inputs = [face, parts.prefix(2).joined(separator: "+")]
            if let control = target.control { inputs.append(control) }
            if case .allocating = target { inputs += ["math@bgroup", "math@egroup"] }
            if let spec { inputs.append(spec) }
            return inputs
        }
        var selectors: [TeXSymbol] = []
        for (family, target, face) in families {
            let register: [TeXToken]
            switch target {
            case .symbol(let name):
                let token = controlToken(name)
                guard case .characterConstant(family)? = getMeaning(token) else {
                    throw fail("Changed math family during NFSS pickup")
                }
                register = [token]
            case .allocating(let counter): register = [controlToken(counter)]
            case .installed: register = symbolList(String(family), point)
            }
            guard face == (extra[family] ?? Self.defaultSymbolFaces[family]) else {
                throw fail("Changed math family during NFSS pickup")
            }
            for (style, name) in [(MathStyle.text, "textfont"), (.script, "scriptfont"),
                                  (.scriptscript, "scriptscriptfont")] {
                let size = layout.requestedSize(style)
                guard size == layout.size(style) else {
                    throw fail("An optical substitution during NFSS math pickup is unsupported")
                }
                let selected = try inspectedMathFont(layout, family: family, face: face, style: style)
                if face == "OT1/cmr/bx/n", let spec = textShapeSpecification(face),
                   spec != Self.preloadedRomanAcquisitionShapes[face] {
                    let (rule, physicalSize) = try nfssSizeRule(spec, at: size, descriptor: face)
                    guard selected.name == rule, selected.size == physicalSize else {
                        throw fail("Unsupported bold math alphabet optical size during NFSS pickup")
                    }
                }
                let font = FontInstance(name: selected.name, size: selected.size)
                // Additional families have no correction here for a
                // selector at a different optical size.
                if family >= 4, font.size != size {
                    throw fail("A substituted symbol size during NFSS math pickup is unsupported")
                }
                let key = face + "/" + nfssSizeString(size)
                let selector = controlToken(key)
                // AMS can release the preloaded extension selector after
                // declaring optical cmex sizes. Its next pickup reloads it.
                let released = face == FontIdentifiers.stockExtensionFace && size == 655_360 &&
                    font == FontIdentifiers.stockExtensionFont && layout.parameters.declaredFonts[face] != nil &&
                    standardOutputRelax(key)
                if getMeaning(selector) == nil || released {
                    // Recheck the extraction path before *each* cache miss:
                    // a preceding callback may have replaced a helper.
                    try checkBodyFontExtractionHelpers()
                    try checkOmittedBodyFontHelpers(["getanddefine@fonts", "split@name"])
                    guard !saved.contains(where: { snapshot in
                        guard let value = snapshot.definitions[selector.symbol] else { return false }
                        return !released || !sameMeaning(value, nil, leftSymbol: selector.symbol, rightSymbol: .control("relax"))
                    }), nfssFonts.body[key] == nil else {
                        throw fail("Shadowed math font selector during NFSS pickup: " + key)
                    }
                    try rememberNativeBodyFontCache(key, font: font)
                }
                guard case .textFont(let current)? = getMeaning(selector), current == font,
                      state.nativeNFSSFontCaches.contains(selector.symbol), nfssFonts.body[key] == font else {
                    throw fail("An altered math font selector during NFSS pickup is unsupported: " + key)
                }
                selectors.append(selector.symbol)
                setTokenMacro("font@name", [selector], global: true)
                try checkBodyAcquisitionPrimitives()
                try runMathFontPickup(pickup, selector: selector, depth: depth + 1, declarations: declarations)
                assignments += [controlToken(name)] + register + [selector]
                if style != .scriptscript {
                    setTokenMacro(style == .text ? "textfont@name" : "scriptfont@name", [selector])
                }
            }
            setTokenMacro("math@fonts", assignments)
        }
        // math@fonts consumes the selector tokens only after the last
        // pickup. A later callback must not invalidate an earlier one.
        guard selectors.allSatisfy({ state.nativeNFSSFontCaches.contains($0) }) else {
            throw fail("A previous math font selector changed during NFSS pickup")
        }
        guard afterGroupTokens[saved.count]?.isEmpty != false else {
            throw fail("Aftergroup at the math family boundary is unsupported")
        }
        try endGroup(semi: true)
    }

    // The caller obtained the whole program through scopedFontPickup.
    // Require that exact program again, including the token flags checked
    // by the reader. Only the live bindings need to be reread per selector.
    private func stillUsesPickup(_ pickup: [TeXSymbol], selector: TeXSymbol) throws -> Bool {
        guard let body = standardOutputMacroBody(getMeaning(controlToken("pickup@font"))),
              body.count == pickup.count, body.elementsEqual(pickup, by: { $0.symbol == $1 }),
              try hasUnchangedBodyFontLoader(),
              let name = standardOutputMacroBody(getMeaning(controlToken("font@name"))),
              name.count == 1 else { return false }
        return name[0].symbol == selector
    }

    private func runMathFontPickup(_ pickup: [TeXSymbol], selector: TeXToken, depth: Int,
                                   declarations: [String]) throws {
        let probe: MathPickupProbe?
        if canObservePickup(pickup, depth: depth) {
            if let proof = pickupProofs[selector.symbol], let checks = proof.checksNeeded(self),
               state.nativeNFSSFontCaches.contains(selector.symbol),
               try stillUsesPickup(pickup, selector: selector.symbol),
               try replayMathPickup(proof, checks: checks) {
                return
            }
            probe = MathPickupProbe(depth: depth, conditions: conditions.count)
        } else {
            probe = nil
        }
        // Later lookups read the size macros again. In the compact path
        // the resolved sizes and register program are already fixed.
        let inputs = (declarations + ["tf@size", "sf@size", "ssf@size", "f@size", "textfont@name", "scriptfont@name",
                      "math@fonts", "getanddefine@fonts", "define@newfont", "mv@normal", "mv@bold",
                      "textfont", "scriptfont", "scriptscriptfont"])
            .map { controlToken($0) }
        let meanings = inputs.map { getMeaning($0) }
        let prior = conditions
        let start = events.count
        try observePickup(probe) {
            try scanArgument([controlToken("pickup@font")]) {
                while let token = try nextExpanded(ordinaryExecution: true) {
                    if inMathMode, token.symbol.category == 10 { continue }
                    try execute(token)
                    guard saved.count >= depth, pending.isEmpty else {
                        throw fail("Material or unbalanced groups during math pickup are unsupported")
                    }
                }
            }
        }
        guard saved.count == depth, events.count >= start, pending.isEmpty, conditions.count == prior.count,
              zip(conditions, prior).allSatisfy({ $0.type == $1.type && $0.branch == $1.branch }),
              state.globalDefinitions == 0, state.escapeCharacter == -1, afterAssignmentToken == nil,
              assignmentPrefixes.isEmpty, state.nativeNFSSFontCaches.contains(selector.symbol),
              try scopedFontPickup() == pickup,
              standardOutputMacroSymbols(getMeaning(controlToken("font@name"))) == [selector.symbol] else {
            throw fail("A changed selector, pickup or unbalanced NFSS math callback is unsupported")
        }
        for (token, meaning) in zip(inputs, meanings) {
            guard sameMeaning(meaning, getMeaning(token), leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                throw fail("An NFSS family input changed during math pickup: " + token.symbol.notation)
            }
        }
        if let probe { learnPickup(probe, start: start, selector: selector) }
        for event in events[start...] {
            // Leave the font properties in order for the paragraph builder.
            switch event {
            case .textBoundary, .fontProtrusionCode, .fontExpansion, .fontExpansionCode: continue
            default: throw fail("Layout or delayed output during NFSS math pickup is unsupported")
            }
        }
    }
}
