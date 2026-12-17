// LaTeX-derived reset and packaging portions retain LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources and adaptations.
// Preserve which local reset the already-packed header actually observed.
enum RunningSloppyReset: Sendable { case standard, stretch, fuzz }

struct RunningFieldReset: Sendable {
    let classHeadID: Int?
    let indexed: Bool
    let localEquations: Bool
    let sloppy: RunningSloppyReset
}

// Keep the two fields separate: the physical body and its deferred operations
// belong between them, even though both fields are packed before shipout.
struct RunningPageMaterial: Sendable {
    var fieldReset: RunningFieldReset? = nil
    var paragraphTarget: RunningParagraphProgram? = nil
    let header: BarenPage
    var footer: BarenPage? = nil
    var footerHeight: Int64 = 0
    var headerWrites: [Int] = []
    var footerWrites: [Int] = []
    var globalBoxes: RunningBoxContents? = nil
    var spacingUpdates: [FontInstance: [Int: Int64]] = [:]
}

extension EngineJob {
    // These resets occur once around the original physical frame, whereas
    // the finite renderer initializes the two isolated field lists. A local
    // definition is restored by its box; a global one cannot be replayed by
    // initializing the second list again, including an equal-value assignment.
    static let runningPageResetControls: Set<String> = [
        "protect", "@typeset@protect", "set@typeset@protect", "label", "index", "glossary", "@gobble",
        "normalfont", "normalfont ", "reset@font", "normalsize", "normalsize ", "normalsfcodes",
        "@parboxrestore", "@arrayparboxrestore", "normalcolor", "let", "relax", "kanjiskip", "xkanjiskip",
        "lineskip", "lineskiplimit", "baselineskip", "hbox", "vbox", "vfil", "box", "dp",
        "hb@xt@", "headheight", "textwidth", "footskip",
        // The adapted @parboxrestore in EngineFloats initializes these
        // controls. Track both sides of its lets: a changed @@par would
        // otherwise replace the first field's saved par meaning at reset.
        "if@nobreak", "if@noskipsec", "par", "iffalse", "@@par",
        "parindent", "parskip", "everypar", "linewidth", "hsize", "@totalleftmargin",
        "leftskip", "rightskip", "parfillskip", "z@",
        "normallineskip", "normallineskiplimit", "normalbaselineskip",
        "tolerance", "hbadness", "emergencystretch", "hfuzz", "vfuzz",
        // normalfont/normalsize also overwrite observable NFSS metadata.
        // Comparing physical font state alone cannot detect a global macro
        // assignment which a repeated reset would erase before the footer.
        "f@encoding", "f@family", "f@series", "f@shape", "f@size", "f@baselineskip", "f@linespread",
        "cf@encoding", "enc@update", "size@update",
        "@currsize", "@listi", "@listI", "baselinestretch", "encodingdefault", "familydefault",
        "seriesdefault", "shapedefault", "rmdefault", "selectfont", "fontsize", "fontencoding",
        "set@fontsize", "@setfontsize", "@nomath", "@@enc@update", "@defaultfamilyhook", "@empty",
        "strutbox", "@height", "@depth", "@width", "@vpt", "@vipt", "@viipt", "@viiipt", "@ixpt",
        "@xivpt", "@xviipt", "@xxpt", "@xxvpt", "@xpt", "@xipt", "@xiipt", "p@", "@plus", "@minus",
        "abovedisplayskip", "abovedisplayshortskip", "belowdisplayskip", "belowdisplayshortskip"
    ]

    // The live paragraph path executes the original array reset and the class's
    // normal-size selector. Neither an equal-value assignment nor an alias
    // must replace one of the temporary frame meanings between the fields.
    static let fieldParagraphResetControls: Set<String> = [
        "language", "document@default@language", "@normalcr", "\\", "sloppy", "sloppy ",
        "@newlistfalse", "if@newlist", "@@if@newlist",
        "@rightskip", "@flushglue", "z@skip",
        "@dischyph", "@acci", "@accii", "@acciii", "-", "'", "`", "=", "@resetactivechars",
        "ingather@false", "ifingather@", "inalign@false", "ifinalign@", "default@tag", "tag",
        "dft@tag", "spread@equation", "@spread@equation", "reset@equation", "print@eqnum", "incr@eqnum",
        "@xsetfontsize", "@typesizes", "@currsizeindex", "@adjustvertspacing", "@xp", "@nx",
        "bigskipamount", "medskipamount", "smallskipamount", "jot", "@tempa", "def", "noexpand"
    ]

    // Use storage identities as well as control meanings. A global write of
    // the original outer value still replaces the temporary frame value and
    // must survive the field group in TeX; comparing final values misses it.
    static let runningPageResetValueControls: Set<String> = [
        "parindent", "hsize", "linewidth", "@totalleftmargin", "lineskiplimit",
        "emergencystretch", "hfuzz", "vfuzz", "tolerance", "hbadness", "everypar",
        "parskip", "leftskip", "rightskip", "parfillskip", "baselineskip", "lineskip",
        "normalbaselineskip", "kanjiskip", "xkanjiskip", "abovedisplayskip", "abovedisplayshortskip",
        "belowdisplayskip", "belowdisplayshortskip"
    ]

    // Include values read by the second field's reset as well as its
    // assignment targets. A numbered write can bypass the original name.
    static let fieldResetSkips = [11: "z@skip", 23: "@flushglue", 24: "smallskipamount",
                                    25: "medskipamount", 26: "bigskipamount", 29: "@rightskip"]

    func recordRunningPageResetValue(_ name: String, global: Bool) {
        guard isPackingRunningPageMaterial, global, runningPageResetAssignment == nil else { return }
        if Self.runningPageResetValueControls.contains(name)
            || (Self.fieldParagraphResetControls.contains(name) && runningPageResetTargets.contains(name)) {
            runningPageResetAssignment = name
        }
    }

    func recordRunningPageResetSpaceFactor(_ code: UInt32, global: Bool) {
        if isPackingRunningPageMaterial, global, runningPageResetAssignment == nil,
           [46, 63, 33, 58, 59, 44].contains(code) {
            runningPageResetAssignment = "sfcode " + String(code)
        }
    }

    var supportsLiveRunningProfile: Bool {
        !usesBuiltinDocumentClass && fontProfile == .computerModern
    }

    // A custom style supplies actual TeX programs. Resolve the selected field
    // control again at every physical output, including its outermost macro.
    func selectLiveRunningPage(once: Bool, overridesPlain: Bool = false) -> Bool {
        guard !once, (!inTwoColumns || engineProfile.isJapanese), supportsLiveRunningProfile else { return false }
        func field(_ name: String) -> Bool {
            guard case .macro(let macro)? = getMeaning(controlToken(name)),
                  macro.prefix.isEmpty, macro.delimiters.isEmpty,
                  macro.optionalFirst == nil, macro.documentArguments == nil else { return false }
            return true
        }
        let duplex = sameMeaning(controlToken("if@twoside"), controlToken("iftrue"))
        guard field("@oddhead"), field("@oddfoot"),
              !duplex || field("@evenhead") && field("@evenfoot") else { return false }
        let id: Int
        if overridesPlain, let known = liveStyleWithPlainID {
            id = known
        } else {
            guard liveRunningPageStyleCount < 256 else { return false }
            liveRunningPageStyleCount += 1
            id = -liveRunningPageStyleCount
            if overridesPlain { liveStyleWithPlainID = id }
        }
        state.pageStyle = .headings
        state.classHeadID = id
        state.unsupportedHead = nil
        emit(.runningHeadError(nil))
        emit(.classRunningHead(id, once: false))
        return true
    }

    // xcolor restores the symbolic color as well as the driver literal.
    // The field executes this live program, including its hooks. Look for
    // the normal driver call here, then check the actual pushes and pops
    // at the group boundary and on the packed ink.
    private func runningColorReset(_ normal: TeXMacro) -> Bool {
        guard let body = standardOutputMacroSymbols(.macro(normal)) else { return false }
        let restore: [TeXSymbol] = [.control("let"), .control("current@color"), .control("default@color")]
        if body == restore + [.control("set@color")] { return true }
        guard body == restore + [.control("let"), .control("XC@current@color"),
                .control("XC@default@color"), .control("XC@display")],
              standardOutputMacroSymbols(getMeaning(controlToken("XC@default@color"))) != nil,
              let display = standardOutputMacroSymbols(getMeaning(controlToken("XC@display"))),
              display.first == .control("XC@bcolor"),
              display.filter({ $0 == .control("set@color") }).count == 1 else { return false }
        return display.suffix(4).elementsEqual([.control("XC@mcolor"), .control("set@color"),
                                                .control("XC@ecolor"), .control("ignorespaces")])
    }

    // The DVI color package makes a balanced pair of specials. Recognize
    // the current definitions, including a literal default color, without
    // evaluating arbitrary driver code to decide how to select a style.
    func hasRunningDVIPSColor() throws -> Bool {
        guard engineProfile.isJapanese,
              isOriginalPrimitive(controlToken("special")), isOriginalPrimitive(controlToken("aftergroup")),
              isOriginalPrimitive(controlToken("let")),
              case .macro(let normal)? = getMeaning(controlToken("normalcolor")), normal.isProtected,
              runningColorReset(normal),
              standardOutputMacroSymbols(getMeaning(controlToken("set@color"))) ==
                  (try Self.standardOutputFontSymbols(#"\special{color push \current@color}\aftergroup\reset@color"#)),
              standardOutputMacroSymbols(getMeaning(controlToken("reset@color"))) ==
                  (try Self.standardOutputFontSymbols(#"\special{color pop}"#)),
              let ink = standardOutputMacroSymbols(getMeaning(controlToken("default@color"))),
              ink.allSatisfy({ [10, 11, 12].contains($0.category) }) else { return false }
        return DVIColorSpecial.parse("color push " + ink.map(\.notation).joined()) != nil
    }

    // Resolve the one-page control inside the output group. A class can
    // change its definition between selection and physical page output.
    func liveHeadingOverrideID(_ command: String) throws -> Int? {
        // Other drivers retain the compact adapter's shipout-time check.
        guard supportsLiveRunningProfile, standardOutputRelax("@typeset@protect"),
              liveRunningPageStyleCount < 256 || livePageOverrides.values.contains(command),
              state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true,
              try hasKernelMeaning(controlToken("normalcolor"), named: "normalcolor") || hasRunningDVIPSColor(),
              try hasKernelMeaning(controlToken("@parboxrestore"), named: "@parboxrestore") else { return nil }
        return try livePageOverrideID(command)
    }

    func livePageOverrideID(_ command: String) throws -> Int {
        if let id = livePageOverrides.first(where: { $0.value == command })?.key { return id }
        guard liveRunningPageStyleCount < 256 else { throw fail("Too many live running page styles") }
        liveRunningPageStyleCount += 1
        let id = -liveRunningPageStyleCount
        livePageOverrides[id] = command
        return id
    }

    func installLivePageOverride(_ command: String, outputDepth: Int) throws {
        let setup = controlToken(command)
        let depth = saved.count
        guard case .macro(let macro)? = getMeaning(setup), macro.prefix.isEmpty,
              macro.delimiters.isEmpty, macro.optionalFirst == nil, macro.documentArguments == nil else {
            throw fail("Invalid live one-page style at shipout")
        }
        let wasApplying = isApplyingPageCounterActions
        isApplyingPageCounterActions = true
        defer { isApplyingPageCounterActions = wasApplying }
        try scanArgument([setup]) {
            try scanStandardOutputActions { token in
                try execute(token)
                guard saved.count >= depth, groups.count >= depth, groups[outputDepth - 1].kind == .output else {
                    throw fail("Unbalanced live one-page style")
                }
            }
        }
        guard saved.count == depth, afterAssignmentToken == nil, state.globalDefinitions == 0,
              !globalNext, !longNext, !protectedNext, !outerNext else {
            throw fail("Unbalanced assignments in live one-page style")
        }
    }

    func packRunningPage(id: Int, even: Bool, page: Int64, width: Int64,
                         marks: TeXMarkSnapshot, measurement: ParagraphLayout?) throws -> RunningPageMaterial {
        if id >= 0 {
            return RunningPageMaterial(header: try packClassRunningHead(id: id, even: even,
                page: page, width: width, marks: marks))
        }
        // A class may append work after a saved output token list. The
        // outer output group then contains the original list's braces.
        let outputDepth = groups.last?.kind == .output ? groups.count : (nativeCustomStandardOutput?.activeFieldGroup ?? 0)
        guard -id > 0, -id <= liveRunningPageStyleCount, let measurement,
              groups.indices.contains(outputDepth - 1), groups[outputDepth - 1].kind == .output,
              groups.dropFirst(outputDepth).allSatisfy({ $0.kind == .simple || $0.kind == .semiSimple }),
              (!inTwoColumns || engineProfile.isJapanese), supportsLiveRunningProfile,
              !isPackingRunningPageMaterial, !isPackingRunningHead, !isMeasuringNativeColumn,
              !isPackingStandardOutputLayer, !isApplyingPageCounterActions,
              !inMathMode, pending.isEmpty, verticalBoxLevels.isEmpty,
              state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Live running material requires a supported column output scope")
        }
        if inTwoColumns {
            // The paired builder has consumed both boxes and restored the
            // first-column switch before LaTeX enters the page style. A
            // wrapped output command would have to run before this point.
            guard state.customOutputAt == nil, nativeCustomStandardOutput == nil,
                  getMeaning(controlToken("@outputdblcol")) == nil,
                  try hasKernelMeaning(controlToken("@opcol"), named: "@opcol"),
                  try hasKernelMeaning(controlToken("@outputpage"), named: "@outputpage"),
                  try hasKernelMeaning(controlToken("@firstcolumntrue"), named: "@firstcolumntrue") else {
                throw fail("Changed two-column output with live running material is unsupported")
            }
            assign(.control("if@firstcolumn"), .alias(.control("iftrue")), global: true)
        }
        if let command = livePageOverrides[id] {
            // Wrapped output detaches the layout before resolving the style.
            // Its setup can already expand the page counter (e.g. in a write).
            let previousPage = io.shippingPage
            io.shippingPage = page
            defer { io.shippingPage = previousPage }
            try installLivePageOverride(command, outputDepth: outputDepth)
        }
        let paragraphTarget = try hookRegistry["selectfont"].flatMap {
            try runningParagraphProgram($0)
        }
        try validateStandardOutputFonts(runningParagraphTarget: paragraphTarget)
        guard standardOutputRelax("@typeset@protect") else {
            throw fail("Suppressed font resets in live running material are unsupported")
        }
        let indexed = try hasIndexedRunningHeads()
        let equations = try (indexed || engineProfile.isJapanese) && hasLocalEquationReset()
        let sloppy = try runningSloppyReset()
        // In the stock program protect=noexpand suppresses robust sloppy.
        // The simplified float reset would instead overwrite live tolerance.
        let replayParagraph = indexed || engineProfile.isJapanese
        let fieldReset: RunningFieldReset?
        if replayParagraph {
            for helper in ["@resetactivechars", "@newlistfalse", "@normalcr"] {
                guard try hasKernelMeaning(controlToken(helper), named: helper) else {
                    throw fail("Changed running-field reset helper during page output: " + helper)
                }
            }
            for (index, name) in Self.fieldResetSkips.sorted(by: { $0.key < $1.key }) {
                guard case .skipRegister(index)? = getMeaning(controlToken(name)) else {
                    throw fail("Changed running-field skip during page output: " + name)
                }
            }
            // At begin-document the initial sentinel is replaced by a
            // character constant holding the selected language.
            guard let sloppy,
                  case .characterConstant? = getMeaning(controlToken("document@default@language")),
                  case .dimensionRegister(53)? = getMeaning(controlToken("jot")),
                  isOriginalPrimitive(controlToken("language")), isOriginalPrimitive(controlToken("iffalse")),
                  isOriginalPrimitive(controlToken("noexpand")), isOriginalPrimitive(controlToken("let")) else {
                throw fail("Changed running-field reset during page output")
            }
            // A one-page style is installed inside the output group. Its
            // selected ID need not be the document's persistent heading ID.
            let plain = state.pageStyle == .plain && liveStyleWithPlainID == id
            guard id == state.classHeadID || (!indexed && (plain || livePageOverrides[id] != nil)) else {
                throw fail("Running style changed before page packaging")
            }
            fieldReset = RunningFieldReset(classHeadID: state.classHeadID, indexed: indexed,
                localEquations: equations, sloppy: sloppy)
        } else { fieldReset = nil }
        let colored = try hasRunningDVIPSColor()
        for name in ["@arrayparboxrestore", "@parboxrestore", "normalcolor"] {
            if colored && name == "normalcolor" { continue }
            if equations && name == "@arrayparboxrestore" { continue }
            guard try hasKernelMeaning(controlToken(name), named: name) else {
                throw fail("A changed paragraph or color helper in live running material is unsupported")
            }
        }
        guard getMeaning(controlToken("@thehead")) == nil, getMeaning(controlToken("@thefoot")) == nil else {
            throw fail("A changed physical running-field wrapper is unsupported")
        }
        let fieldNames = ["@oddhead", "@evenhead", "@oddfoot", "@evenfoot", "@thehead", "@thefoot", "if@twoside"]
        let fieldMeanings = fieldNames.map { getMeaning(controlToken($0)) }
        var resetControls = replayParagraph ? Self.runningPageResetControls.union(Self.fieldParagraphResetControls)
                                    : Self.runningPageResetControls
        if colored {
            resetControls.formUnion(["default@color", "current@color", "set@color", "reset@color",
                                     "special", "aftergroup", "XC@display", "XC@default@color",
                                     "XC@current@color", "XC@bcolor", "XC@mcolor", "XC@ecolor"])
        }
        if let target = paragraphTarget {
            guard !replayParagraph, isOriginalPrimitive(controlToken("noexpand")) else {
                throw fail("Unsupported paragraph reset in indexed or modified running fields")
            }
            // Even a global assignment equal to the outer definition would
            // overwrite the local relaxation shared by the physical fields.
            resetControls.insert(target.name)
            resetControls.formUnion(["noexpand", "par@updaterelative", "parindent@update", "parskip@update",
                                     "parfillskip@update", "scr@parindent", "scr@parskip", "scr@parfillskip",
                                     "f@parindent", "f@parskip", "f@parfillskip"])
        }
        let resetNames = resetControls.sorted()
        let resetMeanings = resetNames.map { getMeaning(controlToken($0)) }
        func requireUnchangedFields() throws {
            for (name, meaning) in zip(fieldNames, fieldMeanings) {
                let token = controlToken(name)
                guard sameMeaning(meaning, getMeaning(token), leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                    throw fail("A running-field definition changed during physical page packaging")
                }
            }
            guard runningPageResetAssignment == nil else {
                throw fail("A running-page reset helper changed during physical page packaging")
            }
            for (name, meaning) in zip(resetNames, resetMeanings) {
                let token = controlToken(name)
                guard sameMeaning(meaning, getMeaning(token), leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                    throw fail("A running-page reset helper changed during physical page packaging")
                }
            }
            try validateStandardOutputFonts(runningParagraphTarget: paragraphTarget)
        }
        // The class can restore the format register between document
        // entry and shipout. Keep the validated storage identity while
        // packing both fields, even through a temporary local alias.
        guard case .skipRegister(let baseline)? = getMeaning(controlToken("normalbaselineskip")) else {
            throw fail("Expected a normal baseline register for running material")
        }
        let scopeDepth = saved.count
        let persistent = saved[scopeDepth - 1]
        let oldLayout = pageProbe
        let oldIndex = pageProbeIndex
        let eventStart = events.count
        let oldPage = io.shippingPage
        let oldMarks = activeOutputMarks
        let oldGeometry = explicitGeometry
        let oldSpanningDirty = spanningSettingsDirty
        let oldCustom = isRunningNativeCustomOutput
        let firstFieldBox = nextStoredBoxID
        let oldFontParameters = fontParameters
        let oldHyphenCharacters = fontHyphenCharacters
        let oldEmittedHyphenation = emittedFontHyphenation
        pageProbe = measurement
        pageProbeIndex = eventStart
        io.shippingPage = page
        activeOutputMarks = marks
        runningPageBaselineRegister = baseline
        runningPageResetTargets = resetControls
        isPackingRunningPageMaterial = true
        runningPageResetAssignment = nil
        isMeasuringNativeColumn = true
        isRunningNativeCustomOutput = false
        defer {
            events.removeSubrange(eventStart..<events.count)
            pageProbe = oldLayout
            pageProbeIndex = oldIndex
            io.shippingPage = oldPage
            activeOutputMarks = oldMarks
            explicitGeometry = oldGeometry
            spanningSettingsDirty = oldSpanningDirty
            isPackingRunningPageMaterial = false
            runningPageStrutRegisters.removeAll()
            runningPageResetTargets = []
            runningPageBaselineRegister = nil
            runningPageFieldDepth = nil
            runningPageResetAssignment = nil
            isMeasuringNativeColumn = false
            isRunningNativeCustomOutput = oldCustom
            emittedFontHyphenation = oldEmittedHyphenation
        }

        func capture(_ tokens: [TeXToken], footer: Bool = false) throws -> StoredHorizontalBox {
            guard (state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true),
                  (state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true),
                  state.globalDefinitions == 0, afterAssignmentToken == nil else {
                throw fail("Box callbacks or pending assignments in live running material are unsupported")
            }
            let source = tokens.first?.point ?? point
            let open = TeXToken(symbol: .character("{", 1), point: source)
            let close = TeXToken(symbol: .character("}", 2), point: source)
            func controls(_ names: [String]) -> [TeXToken] {
                names.map { TeXToken(symbol: .control($0), point: source) }
            }
            // symbolList creates character tokens for dimension literals; it
            // is not a TeX lexer and must never receive control-sequence text.
            // The array reset precedes the typesetting reset. In particular
            // \protect suppresses robust \sloppy there, but must be restored
            // before \scriptsize and the actual marks are typeset.
            // Establish the color scope before any NFSS helper can open
            // a transient group at the same depth.
            var reset: [TeXToken] = colored ? [open] : []
            if replayParagraph {
                // Model the list flag locally in each field. The physical
                // reset still owns its sole global save and restoration.
                reset += controls(["let", "protect", "noexpand", "language", "document@default@language",
                    "@resetactivechars", "let", "@@if@newlist", "if@newlist", "@newlistfalse",
                    "@arrayparboxrestore", "let", "\\", "@normalcr"])
            }
            // The font hook observes the paragraph box reset and can change
            // resulting lengths. Both fields inherit that local result.
            if paragraphTarget != nil {
                reset += controls(["let", "protect", "noexpand", "@parboxrestore"])
            }
            reset += controls(["let", "protect", "relax", "let", "label", "@gobble",
                "let", "index", "@gobble", "let", "glossary", "@gobble",
                "normalfont", "normalsize", "normalsfcodes"])
            if !replayParagraph && paragraphTarget == nil { reset += controls(["@parboxrestore"]) }
            reset += controls(["normalcolor", "lineskip"])
            reset += symbolList("0pt", source) + controls(["lineskiplimit"])
            reset += symbolList("0pt", source) + controls(["baselineskip"])
            reset += footer ? controls(["footskip"]) : symbolList("0pt", source)
            reset += controls(["relax"])
            runningPageFieldDepth = saved.count + 1
            runningPageColorDepth = colored ? saved.count + 2 : nil
            defer { runningPageFieldDepth = nil; runningPageColorDepth = nil }
            let widthTokens = symbolList("to \(width)sp", source)
            // color@hbox surrounds a second, fixed-width box. Japanese
            // spacing is resolved when that inner list closes, before the
            // driver group restores the surrounding body's spacing.
            let inner = controls(["hbox"]) + widthTokens + [open]
            let end = colored ? [close, close, close] : [close, close]
            try push([open] + reset + inner + tokens + end)
            let box = try captureHorizontalBox(kind: .adjustedHBox, at: source)
            guard saved.count == scopeDepth, afterAssignmentToken == nil, state.globalDefinitions == 0 else {
                throw fail("Unbalanced groups or pending assignments in live running material")
            }
            return box
        }

        let head = try capture([controlToken(even ? "@evenhead" : "@oddhead")])
        try requireUnchangedFields()
        // The standard header's real vfil/vbox-to-height pack determines its
        // baseline even when its contents exceed headheight. Clearing depth
        // afterward does not move its already packed ink.
        var header = try packVerticalNodes([
            .glue(TeXGlue(stretch: .init(amountSP: 65_536, order: 1))), .box(head)
        ], to: .to(state.dimensions["headheight", default: 0]),
            maxDepth: 1_073_741_823, at: point)
        header.depth = 0
        let footer = try capture([controlToken(even ? "@evenfoot" : "@oddfoot")], footer: true)
        try requireUnchangedFields()
        guard let layout = pageProbe, saved.count == scopeDepth else {
            throw fail("Missing live running-page material")
        }
        func layoutDimensions(_ value: TeXState) -> [String: Int64] {
            value.dimensions.filter { Self.layoutDefaults[$0.key] != nil || ["z@", "p@"].contains($0.key) }
        }
        func layoutGlues(_ value: TeXState) -> [GlueRegister: TeXGlue] {
            value.glues.filter { register, _ in
                if case .parameter = register { return true }
                return register == .numbered(11)
            }
        }
        let restored = saved[scopeDepth - 1]
        guard fontHyphenCharacters == oldHyphenCharacters else {
            throw fail("Persistent font changes in live running material are unsupported")
        }
        // A family setup can run on the first use of a font in a field.
        // Font parameters survive TeX grouping. Recover just the validated
        // interword assignments before discarding the measurement events.
        var spacingUpdates: [FontInstance: [Int: Int64]] = [:]
        if fontParameters != oldFontParameters {
            var expected = oldFontParameters
            for event in events[eventStart...] {
                guard case let .textFontParameter(name, size, number, value) = event else { continue }
                let font = FontInstance(name: name, size: size)
                expected[font, default: [:]][number] = value
                spacingUpdates[font, default: [:]][number] = value
            }
            guard expected == fontParameters else {
                throw fail("Untracked font change in live running material")
            }
        }
        guard layoutDimensions(restored) == layoutDimensions(persistent),
              layoutGlues(restored) == layoutGlues(persistent),
              restored.paragraph == persistent.paragraph, restored.pagePenalties == persistent.pagePenalties,
              restored.pageStyle == persistent.pageStyle, restored.classHeadID == persistent.classHeadID,
              restored.font.face == persistent.font.face, restored.font.sizeSP == persistent.font.sizeSP,
              restored.font.baselineSP == persistent.font.baselineSP, restored.font.selections == persistent.font.selections,
              restored.spaceFactorCodes == persistent.spaceFactorCodes,
              restored.counts[0] == persistent.counts[0],
              restored.tokenLists[Self.outputRegister]?.map(\.symbol)
                == persistent.tokenLists[Self.outputRegister]?.map(\.symbol) else {
            throw fail("Persistent layout changes in live running material are unsupported")
        }
        func render(_ box: StoredHorizontalBox, role: String) throws -> (BarenPage, [Int]) {
            let replacements = try copyStoredOperations(box.writes, stored: false)
            var page = try layout.storedBoxPage(box, role: role)
            if colored {
                // A field cannot pop a body color or leave a pending
                // restore for the following column or physical page.
                var depth = 0
                for step in page.paintOrder ?? [] {
                    if step.kind == "colorPush" { depth += 1 }
                    if step.kind == "colorPop" { depth -= 1 }
                    guard depth >= 0 else { throw fail("Unmatched color pop in a running field") }
                }
                guard depth == 0 else { throw fail("Unbalanced color stack in a running field") }
            }
            for index in page.rules.indices {
                if let id = page.rules[index].deferredIO {
                    guard let replacement = replacements[id] else {
                        throw fail("A running field contains an unowned stream operation")
                    }
                    page.rules[index].deferredIO = replacement
                }
            }
            return (page, try box.writes.map { id in
                guard let replacement = replacements[id] else { throw fail("Missing running-field operation") }
                return replacement
            })
        }
        let globalBoxes: RunningBoxContents?
        if runningPageStrutRegisters.isEmpty {
            globalBoxes = nil
        } else {
            var roots: [Int] = []
            for index in runningPageStrutRegisters.sorted() {
                guard let box = restored.boxes[index], box.width == 0, box.verticalList == nil,
                      box.writes.isEmpty, box.rawWrites.isEmpty, box.trailingAdjustments.isEmpty,
                      (firstFieldBox..<nextStoredBoxID).contains(box.material) else {
                    throw fail("Unsupported persistent math strut in live running material")
                }
                roots.append(box.material)
            }
            globalBoxes = try layout.runningBoxContents(roots, allocated: firstFieldBox..<nextStoredBoxID,
                                                       materials: knownBoxMaterials)
        }
        let (headerPage, headerWrites) = try render(header, role: "header")
        let (footerPage, footerWrites) = try render(footer, role: "footer")
        return RunningPageMaterial(fieldReset: fieldReset, paragraphTarget: paragraphTarget,
            header: headerPage, footer: footerPage, footerHeight: footer.height,
            headerWrites: headerWrites, footerWrites: footerWrites, globalBoxes: globalBoxes,
            spacingUpdates: spacingUpdates)
    }
}
