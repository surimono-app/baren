// LaTeX-derived reset and packaging portions retain LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources and adaptations.
// Preserve which local reset the already-packed header actually observed.
enum RunningSloppyReset: Sendable, Equatable {
    case standard, stretch
    case fuzz(tolerance: Int, badness: Int, horizontalSP: Int64, verticalSP: Int64)
}

struct RunningFieldReset: Sendable {
    let classHeadID: Int?
    let indexed: Bool
    let localReset: LocalParagraphReset?
    let sloppy: RunningSloppyReset
}

struct RunningFontUpdates: Sendable {
    var protrusion: [FontProtrusionCode: Int64] = [:]
    var expansion: [FontInstance: FontExpansion] = [:]
    var codes: [ExpansionCharacter: Int] = [:]
}

// Keep the two fields separate: the physical body and its deferred operations
// belong between them, even though both fields are packed before shipout.
struct RunningPageMaterial: Sendable {
    var accentWarnings = MathAccentWarnings()
    var boundColumnHeadMarks = false
    var pageStyleAfterGroup: [TeXToken] = []
    var pageStyleWrites: [(id: Int, source: SourcePoint)] = []
    var fontPickup: [TeXSymbol]? = nil
    var fieldReset: RunningFieldReset? = nil
    var paragraphTarget: RunningParagraphProgram? = nil
    let header: BarenPage
    var footer: BarenPage? = nil
    var footerHeight: Int64 = 0
    var pdfFields: PDFRunningFields? = nil
    var headerWrites: [Int] = []
    var footerWrites: [Int] = []
    var globalBoxes: RunningBoxContents? = nil
    var spacingUpdates: [FontInstance: [Int: Int64]] = [:]
    var fontUpdates = RunningFontUpdates()
}

extension EngineJob {
    // The callback may set properties on the physical instance it
    // just acquired. The field's layout events will be discarded, so
    // record the last value of each property for both page builders.
    func isRunningFieldPickup(_ font: FontInstance) -> Bool {
        guard runningPagePacking?.field != nil, io.shippingPage != nil, !isPackingRunningHead,
              !isPackingStandardOutputLayer, !isRunningNativeCustomOutput,
              let acquisition = nfssBodyAcquisition, acquisition.stage == .pickup,
              acquisition.request.declaredFace?.permitsRunningDefinition == true,
              state.nativeNFSSFontCaches.contains(.control(acquisition.request.key)),
              nfssFonts.body[acquisition.request.key] == font else { return false }
        return true
    }

    var supportsLiveRunningProfile: Bool {
        !usesBuiltinDocumentClass && fontProfile == .computerModern
    }

    // A custom style supplies actual TeX programs. Resolve the selected field
    // control again at every physical output, including its outermost macro.
    func selectLiveRunningPage(once: Bool, overridesPlain: Bool = false) -> Bool {
        guard !once, supportsLiveRunningProfile else { return false }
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
        if overridesPlain, let known = liveRegularFieldID {
            id = known
        } else {
            guard liveRunningPageStyleCount < 256 else { return false }
            liveRunningPageStyleCount += 1
            id = -liveRunningPageStyleCount
            if overridesPlain { liveRegularFieldID = id }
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

    // A running field owns a balanced push and aftergroup pop. Check the
    // actual driver definitions without executing them to select a style.
    func hasRunningDriverColor() throws -> Bool { try runningDriverPush() != nil }

    private func runningDriverPush(usingColor: Bool = false, selected: [TeXSymbol]? = nil) throws -> DVIColorSpecial? {
        guard isOriginalPrimitive(controlToken("aftergroup")), isOriginalPrimitive(controlToken("let")),
              case .macro(let normal)? = getMeaning(controlToken("normalcolor")), normal.isProtected,
              runningColorReset(normal),
              let ink = selected ?? standardOutputMacroSymbols(getMeaning(controlToken("default@color"))),
              ink.allSatisfy({ [10, 11, 12].contains($0.category) }) else { return nil }
        let literal = ink.map(\.notation).joined()
        if engineProfile == .pdfTeX {
            guard isOriginalPrimitive(controlToken("pdfcolorstack")), isOriginalPrimitive(controlToken("relax")),
                  case .characterConstant(0)? = getMeaning(controlToken("main@pdfcolorstack")),
                  standardOutputMacroSymbols(getMeaning(controlToken("@pdfcolorstack"))) == [.control("main@pdfcolorstack")],
                  standardOutputMacroSymbols(getMeaning(controlToken("set@color"))) ==
                    (try Self.standardOutputFontSymbols(#"\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color"#)),
                  standardOutputMacroSymbols(getMeaning(controlToken("reset@color"))) ==
                    (try Self.standardOutputFontSymbols(#"\pdfcolorstack\@pdfcolorstack pop\relax"#)) else { return nil }
            guard let ink = Self.pdfColorOperands(literal) else { return nil }
            return ink.unquantized == nil ? .push(ink.packed) : .pushRGB(ink)
        }
        // The standard profile also selects DVI-mode packages. Ordinary
        // scoped colors have the same grammar there as in explicit DVI.
        // Only the DVI engine may resolve names from a color prologue.
        guard isOriginalPrimitive(controlToken("special")),
              standardOutputMacroSymbols(getMeaning(controlToken("set@color"))) ==
                  (try Self.standardOutputFontSymbols(#"\special{color push \current@color}\aftergroup\reset@color"#)),
              standardOutputMacroSymbols(getMeaning(controlToken("reset@color"))) ==
                  (try Self.standardOutputFontSymbols(#"\special{color pop}"#)) else { return nil }
        let payload = "color push " + literal
        if let push = DVIColorSpecial.parse(payload) { return push }
        guard engineProfile == .dvi else { return nil }
        if usingColor { return try prologueColor(payload, at: point) }
        // Looking at a page style is not a use of its ink.
        var probe = dviOutput.colorPrologue
        return try? probe.parseSpecial(payload, contents: io.files[colorProloguePath])
    }

    // A driver reset leaves a whatsit. Unlike a live running field, a
    // column rule cannot discard extra assignments, ink or diagnostics.
    @discardableResult
    func validateColumnColorReset(separator: EngineJob? = nil, painting: Bool = false) throws -> DVIColorSpecial? {
        if try hasKernelMeaning(controlToken("normalcolor"), named: "normalcolor") { return nil }
        let normal = standardOutputMacroSymbols(getMeaning(controlToken("normalcolor")))
        // An intercolumn mask can select a literal ink locally. There is no
        // intervening material before the driver consumes it. A footnote rule
        // can observe the definition itself, so don't fold a mask there.
        var selected: [TeXSymbol]?
        if separator == nil, normal?.last == .control("XC@display"),
           let mask = standardOutputMacroSymbols(getMeaning(controlToken("XC@mcolor"))),
           mask.count > 4, mask[0] == .control("def"), isOriginalPrimitive(controlToken("def")),
           mask[1] == .control("current@color"), mask[2].category == 1, mask.last?.category == 2 {
            selected = Array(mask.dropFirst(3).dropLast())
        }
        guard let push = try runningDriverPush(usingColor: painting || separator != nil, selected: selected),
              state.globalDefinitions <= 0 else {
            throw fail(separator == nil ? "Changed color driver in column or strip output is unsupported"
                : "Changed color driver in a footnote separator is unsupported")
        }
        guard normal?.last == .control("XC@display") else {
            separator?.restoreColumnColor()
            return push
        }
        guard let display = standardOutputMacroBody(getMeaning(controlToken("XC@display"))),
              isOriginalPrimitive(controlToken("ignorespaces")),
              ["XC@bcolor", "XC@mcolor", "XC@ecolor"].allSatisfy({ name in
                  (name == "XC@mcolor" && selected != nil) || standardOutputRelax(name)
                      || standardOutputMacroSymbols(getMeaning(controlToken(name)))?.isEmpty == true
              }) else {
            throw fail("An active xcolor hook in an implicit column color reset is unsupported")
        }
        // No tests between the hooks. Only a footnote rule can observe
        // either restored color inside the group.
        if display.count == 5 {
            separator?.restoreColumnColor(extended: true)
            return push
        }
        guard display[1].symbol == .control("XC@let@cN") else {
            throw fail("An extended display in an implicit column color reset is unsupported")
        }
        // Expand the driver's own tests. Preserve the local selection for
        // the separator, or use a temporary group for a column rule.
        let child = separator ?? EngineJob(project: project, fontProfile: fontProfile, engineProfile: engineProfile)
        if separator == nil {
            child.inheritTeXState(from: self)
            // The intercolumn rule is in a local group within the pair's
            // horizontal box. Mode tests must see restricted hmode here.
            child.beginGroup(.hbox, semi: false)
            child.horizontalBoxGroups[child.saved.count] = HorizontalBoxContext(leader: nil)
            child.beginGroup(.simple, semi: false)
        }
        child.restoreColumnColor(extended: true)
        child.columnColorContext = separator == nil ? .intercolumn : .footnote
        defer { child.columnColorContext = nil }
        try child.scanArgument(Array(display.dropFirst().dropLast(4))) {
            guard let command = try child.nextExpanded(), command.symbol == .control("let"),
                  child.isOriginalPrimitive(command),
                  try child.raw()?.symbol == .control("\\color@."),
                  let color = try child.raw(), color.symbol == .control("XC@current@color") else {
                throw fail("Changed xcolor selection in an implicit column color reset")
            }
            child.assign(.control("\\color@."), child.meaningForLet(color), global: false)
            guard try child.nextExpanded() == nil, child.conditions.isEmpty, child.messages.isEmpty else {
                throw fail("An active xcolor display in an implicit column color reset is unsupported")
            }
        }
        if separator == nil { try spend(child.execution.count) }
        return push
    }

    private func restoreColumnColor(extended: Bool = false) {
        assign(.control("current@color"), meaningForLet(controlToken("default@color")), global: false)
        if extended {
            assign(.control("XC@current@color"), meaningForLet(controlToken("XC@default@color")), global: false)
        }
    }

    // Resolve the one-page control inside the output group. A class can
    // change its definition between selection and physical page output.
    func liveHeadingOverrideID(_ command: String) throws -> Int? {
        // Other drivers retain the compact adapter's shipout-time check.
        guard supportsLivePageMaterial(override: command),
              standardOutputRelax("@typeset@protect"),
              liveRunningPageStyleCount < 256 || livePageOverrides.values.contains(command),
              state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true,
              try hasKernelMeaning(controlToken("normalcolor"), named: "normalcolor") || hasRunningDriverColor(),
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
        // A one-page style may restore its normal topskip globally. The
        // detached builder has already laid out the first box. Accept a
        // redundant assignment only if even the saved outer glues agree.
        let top = glue(.parameter("topskip"))
        let unchanged = saved.allSatisfy { snapshot in
            let value = snapshot.glues[.parameter("topskip")] ??
                TeXGlue(widthSP: snapshot.dimensions["topskip", default: 0])
            return value == top
        }
        try scanArgument([setup]) {
            try scanStandardOutputActions(unchangedTopSkip: unchanged ? top : nil) { token in
                try execute(token)
                guard saved.count >= depth, groups.count >= depth, groups[outputDepth - 1].kind == .output else {
                    throw fail("Unbalanced live one-page style")
                }
            }
        }
        guard saved.count == depth, afterAssignmentToken == nil, state.globalDefinitions == 0,
              assignmentPrefixes.isEmpty else {
            throw fail("Unbalanced assignments in live one-page style")
        }
    }

    // The paired builder packs both fields before runStandardOutputPage
    // expands the live action. A saved kernel page followed by a counter
    // increment has no work before packing. Leave the actual increment to
    // the interpreter, after shipout and its deferred writes.
    private func canPackPairedPageBeforeOutput() throws -> Bool {
        let action = controlToken("@outputpage")
        if try hasKernelMeaning(action, named: "@outputpage") { return true }
        guard let body = standardOutputMacroSymbols(getMeaning(action)), body.count == 5,
              case .control(let savedPage) = body[0],
              body[1] == .control("global"), body[2] == .control("advance"),
              case .control(let counter) = body[3], body[4] == .control("@ne"),
              isOriginalPrimitive(controlToken("global")), isOriginalPrimitive(controlToken("advance")),
              case .countRegister(let index)? = getMeaning(controlToken(counter)), index != 0,
              case .characterConstant(1)? = getMeaning(controlToken("@ne")) else { return false }
        return try hasKernelMeaning(controlToken(savedPage), named: "@outputpage")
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
              !isPackingRunningPageMaterial, !isPackingRunningHead, !isMeasuringNativeColumn,
              !isPackingStandardOutputLayer, !isApplyingPageCounterActions,
              !inMathMode, pending.isEmpty, verticalBoxLevels.isEmpty,
              state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Live running material requires a supported column output scope")
        }
        guard supportsLivePageMaterial(override: livePageOverrides[id]) else {
            throw fail("The one-page footer or its layout changed before page output")
        }
        let suspendedLines = pendingLineCounts
        pendingLineCounts = []
        defer { pendingLineCounts = suspendedLines }
        let pairedAction = inTwoColumns ? getMeaning(controlToken("@outputpage")) : nil
        if inTwoColumns {
            // The paired builder has consumed both boxes and restored the
            // first-column switch before LaTeX enters the page style. A
            // wrapper with leading work would have to run before this point.
            guard state.customOutputAt == nil, nativeCustomStandardOutput == nil,
                  balancedColumnActive || hasStockColumnPair,
                  try hasKernelMeaning(controlToken("@opcol"), named: "@opcol"),
                  try canPackPairedPageBeforeOutput(),
                  try hasKernelMeaning(controlToken("@firstcolumntrue"), named: "@firstcolumntrue") else {
                throw fail("Changed two-column output with live running material is unsupported")
            }
            assign(.control("if@firstcolumn"), .alias(.control("iftrue")), global: true)
        }
        // The column substitutions belong to the output group. The
        // one-page style is local to the box containing the fields:
        // only its global assignments reach the delayed writes.
        let oldMarks = activeOutputMarks
        activeOutputMarks = marks
        defer { activeOutputMarks = oldMarks }
        bindColumnHeadMarks(marks)
        let groupStyle = inTwoColumns && livePageOverrides[id] != nil
        func installPageStyle() throws {
            if let command = livePageOverrides[id] {
                // Wrapped output detaches the layout before resolving the style.
                // Its setup can already expand the page counter (e.g. in a write).
                let previousPage = io.shippingPage
                io.shippingPage = page
                defer { io.shippingPage = previousPage }
                try installLivePageOverride(command, outputDepth: outputDepth)
            }
        }
        if !groupStyle { try installPageStyle() }
        let paragraphTarget = try hookRegistry["selectfont"].flatMap {
            try runningParagraphProgram($0)
        }
        try validateStandardOutputFonts(.runningFields, runningParagraphTarget: paragraphTarget)
        guard standardOutputRelax("@typeset@protect") else {
            throw fail("Suppressed font resets in live running material are unsupported")
        }
        let indexed = try hasIndexedRunningHeads()
        // amsmath and lineno also install local resets in ordinary Latin
        // classes. The head and foot must observe them before they are packed.
        let localReset = try localParagraphReset()
        let sloppy = try runningSloppyReset()
        // In the stock program protect=noexpand suppresses robust sloppy.
        // The simplified float reset would instead overwrite live tolerance.
        let replayParagraph = indexed || engineProfile.isJapanese || localReset != nil
        let fieldReset: RunningFieldReset?
        if replayParagraph {
            for helper in ["@resetactivechars", "@newlistfalse", "@normalcr"] {
                guard try hasKernelMeaning(controlToken(helper), named: helper) else {
                    throw fail("Changed running-field reset helper during page output: " + helper)
                }
            }
            for (index, name) in RunningPagePacking.fieldResetSkips.sorted(by: { $0.key < $1.key }) {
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
            let regular = liveRegularFieldID == id && (state.pageStyle == .plain
                || (state.pageStyle == .empty && nativeCustomStandardOutput?.activeFieldGroup != nil))
            // A paired override has its own ID even when the persistent
            // fields use indexed fonts. The physical reset verifies those
            // original fields after the local style group has closed.
            guard id == state.classHeadID || groupStyle || (!indexed && (regular || livePageOverrides[id] != nil)) else {
                throw fail("Running style changed before page packaging")
            }
            fieldReset = RunningFieldReset(classHeadID: state.classHeadID, indexed: indexed,
                localReset: localReset, sloppy: sloppy)
        } else { fieldReset = nil }
        let colored = try hasRunningDriverColor()
        for name in ["@arrayparboxrestore", "@parboxrestore", "normalcolor"] {
            if colored && name == "normalcolor" { continue }
            if localReset != nil && name == "@arrayparboxrestore" { continue }
            guard try hasKernelMeaning(controlToken(name), named: name) else {
                throw fail("A changed paragraph or color helper in live running material is unsupported")
            }
        }
        func paragraphResetCommands() -> [String] {
            var commands = ["let", "protect", "noexpand"]
            if replayParagraph {
                // Save the list flag locally. Only the physical shipout
                // does the kernel's global bookkeeping.
                commands += ["language", "document@default@language", "@resetactivechars", "let", "@@if@newlist",
                             "if@newlist", "@newlistfalse"]
            }
            return commands + ["@arrayparboxrestore", "let", "\\", "@normalcr", "let", "protect", "relax"]
        }
        // The measuring layout must consume the paragraph reset as well
        // as the fields. Otherwise its boxes inherit the body indentation
        // even though the style reads a reset parindent register.
        let eventStart = events.count
        defer { events.removeSubrange(eventStart..<events.count) }
        if groupStyle {
            guard saved.count < 510 else { throw fail("Over-nested one-page style") }
            // A local redefinition in the style must not change the
            // paragraph reset that precedes the box in \@outputpage.
            beginGroup(.semiSimple, semi: true)
            let depth = saved.count
            let wasApplying = isApplyingPageCounterActions
            isApplyingPageCounterActions = true
            defer { isApplyingPageCounterActions = wasApplying }
            try scanArgument(paragraphResetCommands().map { controlToken($0) }) {
                try drainStandardOutputActions(allowParagraphReset: true)
            }
            guard saved.count == depth, state.globalDefinitions == 0, afterAssignmentToken == nil,
                  assignmentPrefixes.isEmpty else { throw fail("Unbalanced one-page style reset") }
            // The style runs inside the shipout vbox, one level
            // deeper than the group around the paragraph reset.
            beginGroup(.vbox, semi: false)
            try installPageStyle()
        }
        guard getMeaning(controlToken("@thehead")) == nil, getMeaning(controlToken("@thefoot")) == nil else {
            throw fail("A changed physical running-field wrapper is unsupported")
        }
        let fieldNames = ["@oddhead", "@evenhead", "@oddfoot", "@evenfoot", "@thehead", "@thefoot", "if@twoside"]
        let fieldMeanings = fieldNames.map { getMeaning(controlToken($0)) }
        if paragraphTarget != nil {
            guard !replayParagraph, isOriginalPrimitive(controlToken("noexpand")) else {
                throw fail("Unsupported paragraph reset in indexed or modified running fields")
            }
        }
        // The class can restore the format register between document
        // entry and shipout. Keep the validated storage identity while
        // packing both fields, even through a temporary local alias.
        guard case .skipRegister(let baseline)? = getMeaning(controlToken("normalbaselineskip")) else {
            throw fail("Expected a normal baseline register for running material")
        }
        let packing = RunningPagePacking(baselineRegister: baseline, replayParagraph: replayParagraph,
                                         colored: colored, paragraphTarget: paragraphTarget?.name)
        let resetNames = packing.resetTargets.sorted()
        let pickup = try scopedFontPickup()
        let originalReset = resetNames.map { getMeaning(controlToken($0)) }
        var resetMeanings = originalReset
        func requireUnchangedFields() throws {
            for (name, meaning) in zip(fieldNames, fieldMeanings) {
                let token = controlToken(name)
                guard sameMeaning(meaning, getMeaning(token), leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                    throw fail("A running-field definition changed during physical page packaging")
                }
            }
            guard packing.resetAssignment == nil, try scopedFontPickup() == pickup else {
                throw fail("A running-page reset helper changed during physical page packaging")
            }
            for (name, meaning) in zip(resetNames, resetMeanings) {
                let token = controlToken(name)
                guard sameMeaning(meaning, getMeaning(token), leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                    throw fail("A running-page reset helper changed during physical page packaging")
                }
            }
            try validateStandardOutputFonts(.runningFields, runningParagraphTarget: paragraphTarget)
        }
        let scopeDepth = saved.count
        let persistent = saved[scopeDepth - 1]
        let oldLayout = pageProbe
        let oldIndex = pageProbeIndex
        let oldPage = io.shippingPage
        let oldGeometry = explicitGeometry
        let oldSpanningDirty = spanningSettingsDirty
        let oldCustom = isRunningNativeCustomOutput
        let firstFieldBox = nextStoredBoxID
        let oldFontParameters = fontParameters
        let oldHyphenation = outputFontHyphenation
        let oldEmittedHyphenation = emittedFontHyphenation
        pageProbe = measurement
        pageProbeIndex = eventStart
        io.shippingPage = page
        runningPagePacking = packing
        isMeasuringNativeColumn = true
        isRunningNativeCustomOutput = false
        defer {
            pageProbe = oldLayout
            pageProbeIndex = oldIndex
            io.shippingPage = oldPage
            explicitGeometry = oldGeometry
            spanningSettingsDirty = oldSpanningDirty
            runningPagePacking = nil
            isMeasuringNativeColumn = false
            isRunningNativeCustomOutput = oldCustom
            emittedFontHyphenation = oldEmittedHyphenation
        }

        // The two running fields share one frame. A live pickup must run
        // exactly once per selector, before either field inspects its state.
        if pickup != nil {
            guard paragraphTarget == nil, try hasSupportedStandardOutputSpaceFactors(),
                  try hasKernelMeaning(controlToken("reset@font"), named: "reset@font") else {
                throw fail("Unsupported update during running-page NFSS pickup")
            }
            beginGroup(.semiSimple, semi: true)
            var commands = groupStyle ? [] : paragraphResetCommands()
            commands += ["reset@font", "normalsize", "normalsfcodes", "let", "label", "@gobble",
                         "let", "index", "@gobble", "let", "glossary", "@gobble"]
            try scanArgument(commands.map { controlToken($0) }) {
                try scanStandardOutputActions(allowParagraphReset: true, localFontReset: true) { try execute($0) }
            }
            guard saved.count == scopeDepth + 1, state.globalDefinitions == 0, afterAssignmentToken == nil,
                  assignmentPrefixes.isEmpty else { throw fail("Unbalanced running-page NFSS pickup") }
            resetMeanings = resetNames.map { getMeaning(controlToken($0)) }
            try requireUnchangedFields()
        }
        let fieldDepth = saved.count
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
            if pickup == nil {
                if replayParagraph && !groupStyle {
                    // Model the list flag locally in each field. The physical
                    // reset still owns its sole global save and restoration.
                    reset += controls(["let", "protect", "noexpand", "language", "document@default@language",
                        "@resetactivechars", "let", "@@if@newlist", "if@newlist", "@newlistfalse",
                        "@arrayparboxrestore", "let", "\\", "@normalcr"])
                }
                // The font hook observes the paragraph box reset and can change
                // resulting lengths. Both fields inherit that local result.
                if paragraphTarget != nil && !groupStyle {
                    reset += controls(["let", "protect", "noexpand", "@parboxrestore"])
                }
                reset += controls(["let", "protect", "relax", "let", "label", "@gobble",
                    "let", "index", "@gobble", "let", "glossary", "@gobble",
                    "normalfont", "normalsize", "normalsfcodes"])
                if !replayParagraph && paragraphTarget == nil && !groupStyle { reset += controls(["@parboxrestore"]) }
            }
            reset += controls(["normalcolor", "lineskip"])
            reset += symbolList("0pt", source) + controls(["lineskiplimit"])
            reset += symbolList("0pt", source) + controls(["baselineskip"])
            reset += footer ? controls(["footskip"]) : symbolList("0pt", source)
            reset += controls(["relax"])
            packing.beginField(at: saved.count + 1)
            defer { packing.endField() }
            let widthTokens = symbolList("to \(width)sp", source)
            // color@hbox surrounds a second, fixed-width box. Japanese
            // spacing is resolved when that inner list closes, before the
            // driver group restores the surrounding body's spacing.
            let inner = controls(["hbox"]) + widthTokens + [open]
            let end = colored ? [close, close, close] : [close, close]
            try push([open] + reset + inner + tokens + end)
            let box = try captureHorizontalBox(kind: .adjustedHBox, at: source)
            guard saved.count == fieldDepth, afterAssignmentToken == nil, state.globalDefinitions == 0 else {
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
        // The stock page consumes @outputbox between the two fields.
        // The builder already owns its material, so only the view expires.
        detachedOutputBox = nil
        let footer = try capture([controlToken(even ? "@evenfoot" : "@oddfoot")], footer: true)
        try requireUnchangedFields()
        if pickup != nil {
            guard afterGroupTokens[saved.count]?.isEmpty != false else {
                throw fail("Aftergroup at the running-page NFSS boundary is unsupported")
            }
            try endGroup(semi: true)
            resetMeanings = originalReset
            try requireUnchangedFields()
        }
        // TeX would already have expanded the wrapper before these fields.
        // Do not let a global redefinition remove or replace its pending tail.
        if let pairedAction {
            let action = controlToken("@outputpage")
            guard sameMeaning(pairedAction, getMeaning(action), leftSymbol: action.symbol, rightSymbol: action.symbol),
                  try canPackPairedPageBeforeOutput(),
                  try hasKernelMeaning(controlToken("@opcol"), named: "@opcol") else {
                throw fail("Changed two-column output while packing live running material is unsupported")
            }
        }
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
        guard outputFontHyphenation.preserves(oldHyphenation) else {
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
        if packing.strutRegisters.isEmpty {
            globalBoxes = nil
        } else {
            var roots: [Int] = []
            for index in packing.strutRegisters.sorted() {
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
        if colored, let output = nativeCustomStandardOutput, output.activeFieldGroup != nil {
            output.packedDriverFields = true
        }
        func linkFields() throws -> PDFRunningFields? {
            guard engineProfile == .pdfTeX, nativeCustomStandardOutput == nil,
                  head.width == width, footer.width == width,
                  try hasKernelMeaning(controlToken("hb@xt@"), named: "hb@xt@") else { return nil }
            // The kernel and color.sty both nest the measured hbox in
            // color@hbox. A different wrapper can change the link depth.
            for (name, body) in [("color@hbox", #"\hbox\bgroup\color@begingroup"#),
                                 ("color@endbox", #"\color@endgroup\egroup"#)] {
                let token = controlToken(name)
                // In the compact format the stock pair is implicit.
                if let meaning = getMeaning(token),
                   standardOutputMacroSymbols(meaning) != (try Self.standardOutputFontSymbols(body)) {
                    return nil
                }
            }
            // vfil stretches but cannot shrink. An overfull head keeps
            // its natural baseline below the nominal bottom of the vbox.
            return PDFRunningFields(width: width, headHeight: head.height, headDepth: head.depth,
                headOffset: max(0, head.height - header.height), footHeight: footer.height, footDepth: footer.depth)
        }
        var material = RunningPageMaterial(accentWarnings: layout.accentWarnings,
            boundColumnHeadMarks: marks.primitiveZero != nil,
            fontPickup: pickup, fieldReset: fieldReset, paragraphTarget: paragraphTarget,
            header: headerPage, footer: footerPage, footerHeight: footer.height,
            pdfFields: try linkFields(),
            headerWrites: headerWrites, footerWrites: footerWrites, globalBoxes: globalBoxes,
            spacingUpdates: spacingUpdates, fontUpdates: packing.fontUpdates)
        if groupStyle {
            // TeX inserts the box's aftergroup tokens after the shipout,
            // following \endgroup and \set@typeset@protect from the kernel.
            material.pageStyleAfterGroup = afterGroupTokens.removeValue(forKey: saved.count) ?? []
            try endGroup(semi: false)
            guard afterGroupTokens[saved.count]?.isEmpty != false else {
                throw fail("Aftergroup in the one-page paragraph reset is unsupported")
            }
            try endGroup(semi: true)
        }
        return material
    }
}
