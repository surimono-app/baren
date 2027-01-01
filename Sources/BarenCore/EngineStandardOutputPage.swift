// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

// The native builder owns page geometry. This adapter executes the current
// @outputpage wrapper around one already-packed physical page. It admits
// state-only actions and immediate messages; replacing the page material or
// suppressing/repeating shipout remains an explicit unsupported boundary.
final class StandardOutputPageContext {
    enum Phase { case pending, shipping, finished }
    let transition: StandardOutputTransition
    let outputGroupDepth: Int
    let needsFirstMarkAlias: Bool
    var phase = Phase.pending
    var luaShipoutGroupDepth: Int?
    var holdsLegacyPage = false
    var usesIndexedSize = false
    var localParagraphUpdate: String?
    var sizeUpdateCallback: TeXSymbol?
    var executingSizeUpdate: TeXSymbol?
    var executingFontPickup = false
    var executingLastPageLayer = false

    init(_ transition: StandardOutputTransition, outputGroupDepth: Int, needsFirstMarkAlias: Bool) {
        self.transition = transition
        self.outputGroupDepth = outputGroupDepth
        self.needsFirstMarkAlias = needsFirstMarkAlias
    }
}

extension EngineJob {
    // State transitions surrounding the already-packed standard page. The
    // original robust sloppy call is suppressed by protect=noexpand here;
    // its underlying protected implementation must not be executed instead.
    // The pinned format already reserves boxes through 51. Its shipout
    // temporary is box 47; exposing that existing register must not consume
    // another public newbox allocation.
    static let standardOutputStateDefinitions = #"""
    \chardef\baren@shipoutlayerbox=47
    \expandafter\let\csname l__shipout_tmp_box\endcsname\baren@shipoutlayerbox
    \let\@kernel@before@shipout@background\@empty
    \let\@kernel@after@shipout@background\@empty
    \let\@kernel@after@shipout@lastpage\@empty
    \let\document@default@language\m@ne
    \let\@dischyph\-
    \def\@activechar@info#1{\@latex@info@no@line{Active #1 character found while
      output routine is active\MessageBreak This may be a bug in a package file you are using}}
    \begingroup
    \obeylines\obeyspaces%
    \catcode`\'\active%
    \gdef\@resetactivechars{%
    \def^^M{\@activechar@info{EOL}\space}%
    \def {\@activechar@info{space}\space}%
    \let'\active@math@prime}%
    \endgroup
    \def\baren@standardoutputreset{%
      \let\protect\noexpand
      \language\document@default@language
      \@resetactivechars
      \global\let\@@if@newlist\if@newlist
      \global\@newlistfalse
      \@arrayparboxrestore
      \let\\\@normalcr}
    """#

    static let shipoutCountDefinitions = #"""
    \long\def\thetotalpages{\arabic{totalpages}}
    \def\PreviousTotalPages{0}
    \def\@abspage@last{1073741823}
    \def\@kernel@before@begindocument{\baren@previouspages}
    \def\@kernel@after@enddocument{\baren@predictlastpage}
    """#

    var shipoutRegister: Int { engineProfile.isJapanese ? 172 : 176 }

    // Format aliases share the original registers. They do not allocate
    // new counters or participate in the logical page reset chain.
    func installShipoutCounters() {
        for (name, index) in [("ReadonlyShipoutCounter", shipoutRegister),
                              ("g_shipout_readonly_int", shipoutRegister),
                              ("c@totalpages", shipoutRegister + 1),
                              ("g_shipout_totalpages_int", shipoutRegister + 1)] {
            assign(.control(name), .countRegister(index), global: true)
            state.counts[index] = 0
        }
    }

    func advanceShipoutCounters() throws {
        let index = shipoutRegister
        guard case .countRegister(index)? = getMeaning(controlToken("g_shipout_readonly_int")),
              case .countRegister(index + 1)? = getMeaning(controlToken("g_shipout_totalpages_int")) else {
            throw fail("Changed internal physical shipout counters are unsupported")
        }
        // The before hook has already run. Baren admits only real,
        // nonvoid output here, so both increments precede the layers.
        try writeCount(index + 1, value: (state.counts[index + 1] ?? 0) + 1, global: true)
        try writeCount(index, value: (state.counts[index] ?? 0) + 1, global: true)
    }

    func runStandardOutputPage(_ transition: StandardOutputTransition, expandedAction: Bool = false,
                               existingOutputGroupDepth: Int? = nil) throws {
        guard let step = transition.pageCounterStep else { throw fail("Missing standard output page number") }
        guard standardOutputPageContext == nil, !isApplyingPageCounterActions, saved.count < 510 else {
            throw fail("Recursive or over-nested standard output page is unsupported")
        }
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Standard output page with nonzero globaldefs or pending afterassignment is unsupported")
        }
        let wrappedColumn = try !expandedAction && !hasKernelMeaning(controlToken("@opcol"), named: "@opcol")
        let ownsOutputGroup = existingOutputGroupDepth == nil && groups.last?.kind != .output
        // An exact kernel wrapper has no code after the native action. If
        // this adapter also owns its output group, the last local mark alias
        // would be immediately restored without any observer. Avoid copying
        // the entire definitions table for that common case only.
        let needsFirstMarkAlias: Bool
        if ownsOutputGroup { needsFirstMarkAlias = try wrappedColumn || !hasKernelMeaning(controlToken("@outputpage"), named: "@outputpage") }
        else { needsFirstMarkAlias = true }
        let scope = enterOutputAction(page: step.number, marks: step.marks)
        let outputDepth = existingOutputGroupDepth ?? scope.depth + (ownsOutputGroup ? 1 : 0)
        let context = StandardOutputPageContext(transition, outputGroupDepth: outputDepth,
                                                needsFirstMarkAlias: needsFirstMarkAlias)
        standardOutputPageContext = context
        isApplyingPageCounterActions = true
        if ownsOutputGroup { beginGroup(.output, semi: false) }
        if !transition.boundColumnHeadMarks { bindColumnHeadMarks(step.marks) }
        defer {
            discardOutputAction(scope)
            standardOutputPageContext = nil
            isApplyingPageCounterActions = false
        }
        if expandedAction { try executeStandardOutputPageBody() }
        else { try executeStandardOutputActions([controlToken(wrappedColumn ? "@opcol" : "@outputpage")]) }
        guard context.phase == .finished else {
            throw fail("A standard output page must ship its packed page exactly once")
        }
        guard saved.count == scope.depth + (ownsOutputGroup ? 1 : 0) else {
            throw fail("Unbalanced standard output page group")
        }
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Standard output page with nonzero globaldefs or pending afterassignment is unsupported")
        }
        try checkNativeColumnContinuation()
    }

    // Selecting the stock adapter committed the text column to a native
    // continuation. An assignment by @makecol or a page wrapper can still
    // change the meaning before the kernel would execute @startcolumn.
    private func checkNativeColumnContinuation() throws {
        // The token program is suspended, not finished, while its
        // standard shipout packages a detached header and footer.
        if nativeCustomStandardOutput == nil, try !hasKernelMeaning(controlToken("@startcolumn"), named: "@startcolumn") {
            throw fail("Changing @startcolumn inside native page output is unsupported")
        }
    }

    func executeStandardOutputPageBody() throws {
        if standardOutputPageContext == nil, isRunningNativeCustomOutput {
            try executeNativeCustomStandardOutput()
            return
        }
        guard let context = standardOutputPageContext else {
            throw fail("The standard output page action requires a packed physical page")
        }
        guard context.phase == .pending else {
            throw fail("A standard output page must ship its packed page exactly once")
        }
        let legacyAction = try legacyShipoutAction()
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Standard output page with nonzero globaldefs or pending afterassignment is unsupported")
        }
        if pageProfileActive, !usesBuiltinDocumentClass {
            try checkEmptyRunningFields(context.transition)
            try checkHeadOnlyFields(context)
        }
        // The bare engine and the built-in compact Baren profile have no
        // class NFSS stage. The class loader handles Baren directly without
        // reading a class file; actual LaTeX classes require this validation.
        if usesBuiltinDocumentClass, state.tokenLists[Self.everyVBoxRegister]?.isEmpty == false {
            throw fail("Box callbacks with the built-in document class are unsupported")
        }
        let selector = pageProfileActive && !usesBuiltinDocumentClass
            ? try validateStandardOutputFonts(.pageReset) : nil
        for name in ["@parboxrestore", "sloppy", "@resetactivechars", "reset@font"] {
            guard try hasStandardOutputResetMeaning(name) else {
                throw fail("A redefined " + name + " during standard page output is unsupported")
            }
        }
        guard try hasSupportedStandardOutputSpaceFactors() else {
            throw fail("A redefined normalsfcodes during standard page output is unsupported")
        }
        guard let step = context.transition.pageCounterStep else { throw fail("Missing standard output page number") }
        context.phase = .shipping
        // The kernel's shipout hooks and delayed writes share a semi-simple
        // group. Local changes in before remain visible to the writes and
        // after hook, then disappear before stepcounter and @outputpage's tail.
        let depthBeforeShipout = saved.count
        try executeStandardOutputActions([controlToken("begingroup")])
        if experimentalLuaChunk != nil, saved.count == depthBeforeShipout + 1, groups.last?.kind == .semiSimple {
            context.luaShipoutGroupDepth = saved.count
        }
        let finalSelector = try executeStandardOutputParagraphReset(selector: selector)
        let pickup = pageProfileActive && !usesBuiltinDocumentClass && context.transition.runningFontPickup == nil
            ? try scopedFontPickup() : nil
        if context.localParagraphUpdate != nil || context.sizeUpdateCallback != nil || pickup != nil {
            let target = context.localParagraphUpdate
            context.localParagraphUpdate = nil
            try executeLocalParagraphFontUpdate(target, pickup: pickup, context: context)
        }
        if let name = finalSelector {
            // Even on a cache hit, kernel selectfont globally defines
            // font@name before shipout hooks and delayed writes can read it.
            setTokenMacro("font@name", [controlToken(name)], global: true)
        }
        try applyClassStyleTopSkip(context.transition)
        // The real page-frame packs follow its paragraph/font reset. The
        // native frame does not expose their glue lists yet, so a strut pack
        // performed during reset cannot stand in for the physical vpack.
        lastBoxPacking = .unavailable("standard physical page packing")
        try checkStandardShipoutContinuation()
        if let legacyAction {
            try executeLegacyShipout(legacyAction, context: context)
            try checkStandardShipoutContinuation()
            lastBoxPacking = .unavailable("standard physical page packing")
        }
        try resetStandardTypesetProtection()
        try executeStandardOutputHook("shipout/before")
        try checkStandardShipoutContinuation()
        try advanceShipoutCounters()
        if context.transition.isFirstPhysicalPage { try validateFirstPhysicalShipoutHook() }
        let foregroundDeclarations = try executeStandardOutputLayer("shipout/foreground", pageIndex: context.transition.physicalPageIndex)
        let backgroundDeclarations = try executeStandardOutputLayer("shipout/background", pageIndex: context.transition.physicalPageIndex)
        guard dviOutput.appendPrologs(background: backgroundDeclarations, foreground: foregroundDeclarations) else {
            throw fail("Standard PGF prolog declaration limit exceeded")
        }
        // First-page and layer wrappers can repack the physical page after
        // shipout/before. Do not let their inner natural packs impersonate the
        // final wrapper when a delayed write reads the global observation.
        lastBoxPacking = .unavailable("standard physical page packing")
        try executeLastPhysicalPageLayer(pageIndex: context.transition.physicalPageIndex)
        try executeStandardOutputHook("shipout")
        try checkStandardShipoutContinuation()
        guard try effectiveMagnification() == 1000 else {
            throw fail("Non-default physical page magnification is not supported by the renderer")
        }
        do {
            defer { explicitOutput.deadCycles = 0 }
            try applyShippedIO(context.transition.writes)
        }
        try resetStandardTypesetProtection()
        try executeStandardOutputHook("shipout/after")
        try checkStandardShipoutContinuation()
        // Restore paragraph registers before aftergroup tokens run. Their
        // restoration events belong to this output scope, not the document.
        try scanArgument([]) {
            let restoreStart = events.count
            try endGroup(semi: true)
            events.removeSubrange(restoreStart..<events.count)
            try drainStandardOutputActions()
        }
        try checkStandardShipoutContinuation()
        try resetStandardTypesetProtection()
        if !context.transition.pageStyleAfterGroup.isEmpty {
            let depth = saved.count
            let start = events.count
            try scanArgument(context.transition.pageStyleAfterGroup) {
                try scanStandardOutputActions(returnStyleWrites: true) { try execute($0) }
            }
            // The surrounding wrapper must not see these nodes a second time.
            events.removeSubrange(start...)
            guard saved.count == depth, afterAssignmentToken == nil, assignmentPrefixes.isEmpty else {
                throw fail("Unbalanced or incomplete one-page style aftergroup action")
            }
            try checkStandardShipoutContinuation()
        }
        try executeStandardOutputActions([controlToken("global"), controlToken("let"),
                                          controlToken("if@newlist"), controlToken("@@if@newlist")])
        try setDimension("@colht", state.dimensions["textheight", default: 550 * 65536], global: true)
        try executeStandardPageCounter(after: step.number)
        try checkStandardShipoutContinuation()
        // The remaining kernel assignment precedes appended output-page code.
        if context.needsFirstMarkAlias {
            assign(.control("firstmark"), getMeaning(controlToken("botmark")) ?? .alias(.control("botmark")), global: false)
        }
        context.phase = .finished
    }

    func hasSupportedStandardOutputSpaceFactors() throws -> Bool {
        let token = controlToken("normalsfcodes")
        if try hasKernelMeaning(token, named: "normalsfcodes")
            || hasKernelMeaning(token, named: "frenchspacing")
            || hasKernelMeaning(token, named: "nonfrenchspacing") { return true }
        guard case .macro(let macro)? = getMeaning(token),
              macro.prefix.isEmpty, macro.delimiters.isEmpty,
              macro.optionalFirst == nil, macro.documentArguments == nil,
              !macro.isOuter else { return false }
        // The running-material evaluator already executes these local
        // space-factor settings. Empty macros remain inert even when their
        // long/protected flags distinguish them from the kernel's empty one.
        if macro.body.isEmpty { return true }
        // AMS punctuation uses six distinct factors so that addpunct can
        // distinguish terminal punctuation. The running frame executes
        // the original short assignments, including their final delimiter.
        if macro.body.count == Self.amsSpaceFactors.count,
           isOriginalPrimitive(controlToken("sfcode")),
           standardOutputMacroSymbols(getMeaning(token)) == Self.amsSpaceFactors { return true }
        guard macro.body.count == 1, let bodyToken = macro.body.first,
              !bodyToken.protected, !bodyToken.frozenRelax,
              case .control(let name) = bodyToken.symbol,
              name == "frenchspacing" || name == "nonfrenchspacing" else { return false }
        return try hasKernelMeaning(bodyToken, named: name)
    }

    private static let amsSpaceFactors: [TeXSymbol] = {
        var result: [TeXSymbol] = []
        for (index, mark) in [".", "?", "!", ":", ";", ","].enumerated() {
            result += [.control("sfcode"), .character("`", 12), .control(mark)]
            result += String(1006 - index).unicodeScalars.map { .character($0, 12) }
        }
        return result + [.character(" ", 10)]
    }()

    private func checkStandardShipoutContinuation() throws {
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Standard shipout hook leaves nonzero globaldefs or pending afterassignment")
        }
    }

    // The page vbox has a local font reset. Its paragraph assignments
    // disappear before the first shipout hook or delayed write. Execute the
    // actual reset, including aftergroup work and numeric scanning errors.
    private func executeLocalParagraphFontUpdate(_ target: String?, pickup: [TeXSymbol]?,
                                                 context: StandardOutputPageContext) throws {
        func unchangedHook() throws -> Bool {
            guard let target else { return true }
            guard let hook = hookRegistry["selectfont"] else { return false }
            return try localParagraphFontHook(hook) == target
        }
        guard try unchangedHook() else {
            throw fail("Changed paragraph update during the output font reset")
        }
        let previousLayout = pickup.map { _ in StandardOutputPersistentLayout(state, zeroSkipIndex: 11) }
        // A global change may be hidden by an equal local definition until
        // the frame closes. Check the outer NFSS values again after the pop.
        let fontFields = pickup == nil ? [] : ["f@encoding", "f@family", "f@series", "f@shape",
                                               "f@size", "f@baselineskip", "f@linespread"]
        let previousMeanings = fontFields.map { getMeaning(controlToken($0)) }
        // The header and footer observe local definitions inside the output
        // vbox. Also check after the pop, in case a local meaning masked a
        // global change. Even another valid driver literal may differ from
        // the meaning observed on entry to this reset.
        let colorFields = pickup != nil && context.transition.standardFontLocalHookStyle == nil
            ? ["normalcolor", "default@color", "current@color", "set@color", "reset@color",
               "color@hbox", "color@endbox", "color@begingroup", "color@endgroup", "XC@ecolor"] : []
        let colors = colorFields.map { controlToken($0) }.map { ($0, getMeaning($0)) }
        func checkRunningColor() throws {
            guard !colors.isEmpty else { return }
            guard try hasRunningDriverColor(), colors.allSatisfy({ token, meaning in
                sameMeaning(meaning, getMeaning(token), leftSymbol: token.symbol, rightSymbol: token.symbol)
            }) else {
                throw fail("Changed running color during the output font reset")
            }
        }
        if pickup != nil {
            guard try permitsEmptyPagePickup(context.transition), standardOutputRelax("@typeset@protect") else {
                throw fail("Unsupported page style during live NFSS pickup")
            }
            context.executingFontPickup = true
        }
        defer { context.executingFontPickup = false }
        let depth = saved.count
        let start = events.count
        let previousFace = state.font.face
        let previousSize = state.dimensions["fontsize"]
        let previousBaseline = state.dimensions["baselineskip"]
        let spacing = context.sizeUpdateCallback.map { _ in
            (glue(.parameter("kanjiskip")), glue(.parameter("xkanjiskip")))
        }
        try executeStandardOutputActions([controlToken("begingroup")])
        try resetStandardTypesetProtection()
        if pickup != nil, let request = context.transition.styleOverride {
            guard request.style == .empty, !request.resetsTopSkip,
                  try hasKernelMeaning(controlToken(request.command), named: "ps@empty") else {
                throw fail("Changed empty style during NFSS pickup is unsupported")
            }
            try executeStandardOutputActions([controlToken(request.command)])
        }
        context.executingSizeUpdate = context.sizeUpdateCallback
        defer { context.executingSizeUpdate = nil }
        try scanArgument([controlToken("reset@font"), controlToken("normalsize")]) {
            try scanStandardOutputActions(allowParagraphReset: true, localFontReset: true) { try execute($0) }
        }
        try checkRunningColor()
        guard pickup == nil || emptyRunningMaterial else {
            throw fail("Changed running material during the output font reset")
        }
        guard saved.count == depth + 1, target.map({ standardOutputRelax($0) }) != false,
              afterAssignmentToken == nil, state.globalDefinitions == 0,
              assignmentPrefixes.isEmpty else {
            throw fail("Unbalanced paragraph update during the output font reset")
        }
        // Closing this group can itself restore paragraph parameters.
        // Drain that restoration with the same event checks as the reset.
        try scanArgument([controlToken("endgroup")]) {
            try scanStandardOutputActions(allowParagraphReset: true, localFontReset: true) { try execute($0) }
        }
        guard saved.count == depth, state.font.face == previousFace,
              state.dimensions["fontsize"] == previousSize, state.dimensions["baselineskip"] == previousBaseline,
              try unchangedHook() else {
            throw fail("A local paragraph update escaped the output font reset")
        }
        if let spacing {
            guard glue(.parameter("kanjiskip")) == spacing.0, glue(.parameter("xkanjiskip")) == spacing.1 else {
                throw fail("A spacing update escaped the output font reset")
            }
        }
        if let previousLayout {
            guard previousLayout == StandardOutputPersistentLayout(state, zeroSkipIndex: 11),
                  try scopedFontPickup() == pickup else {
                throw fail("A persistent change during the output font reset is unsupported")
            }
            for (name, previous) in zip(fontFields, previousMeanings) {
                let token = controlToken(name)
                guard sameMeaning(previous, getMeaning(token), leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                    throw fail("A persistent NFSS change during the output font reset is unsupported: " + name)
                }
            }
            try checkRunningColor()
            try checkEmptyRunningFields(context.transition)
        }
        events.removeSubrange(start...)
    }

    private func resetStandardTypesetProtection() throws {
        let protect = controlToken("protect")
        let typeset = controlToken("@typeset@protect")
        guard try hasKernelMeaning(controlToken("set@typeset@protect"), named: "set@typeset@protect") else {
            throw fail("A redefined typesetting-protection helper during standard page output is unsupported")
        }
        // With no assignment callback, the unchanged kernel let has no
        // observable effect when both meanings already agree. Avoid cloning
        // the definitions table in this common case.
        if afterAssignmentToken == nil, state.globalDefinitions == 0,
           sameMeaning(getMeaning(protect), getMeaning(typeset), leftSymbol: protect.symbol, rightSymbol: typeset.symbol) {
            return
        }
        try executeStandardOutputActions([controlToken("set@typeset@protect")])
        try checkStandardShipoutContinuation()
    }

    private func executeStandardOutputHook(_ hook: String) throws {
        // Resolve each hook at its invocation, including the next-use queue.
        // The public UseHook macro is not the kernel's compiled call site.
        try scanArgument([]) {
            try useNamedHook(hook)
            guard hook == "shipout/before", usesHDvipsPackage || usesHPDFTeXPackage else {
                try drainStandardOutputActions()
                return
            }
            // Hyperref temporarily decrements the folio inside a group to
            // decide whether another PageLabels entry is needed. Keep these
            // assignments on TeX's save stack, off the suspended builder.
            guard localShipoutPageDepth == nil, let page = io.shippingPage else {
                throw fail("Missing physical page for hdvips shipout")
            }
            let oldPage = state.counts[0]
            localShipoutPageDepth = saved.count
            state.counts[0] = page
            defer {
                localShipoutPageDepth = nil
                state.counts[0] = oldPage
            }
            let count = hyperrefPagePatchCount
            try scanStandardOutputActions { token in
                if primitiveName(token) == "setbox" {
                    let target = try nonspace("shipout box")
                    if target.symbol == .control("AtBeginShipoutBox"),
                       try hasKernelMeaning(target, named: "ShipoutBox") {
                        try runHyperrefBoxPrefix(at: token.point)
                        return
                    }
                    try push([target])
                }
                try execute(token)
            }
            guard hyperrefPagePatchCount == count + 1, localShipoutPageDepth == saved.count,
                  state.counts[0] == page else {
                throw fail("Expected one " + (usesHPDFTeXPackage ? "hpdftex" : "hdvips") + " wrapper per physical shipout")
            }
        }
    }

    func executeStandardOutputActions(_ tokens: [TeXToken]) throws {
        try scanArgument(tokens) { try drainStandardOutputActions() }
    }

    // A wrapped @opcol or @outputpage may set a token, count, or field
    // used by a live header. Execute the prefix with the actual output box
    // still present, then synchronously let the builder pack the physical
    // frame at the saved action. Do not replay the wrapper at shipout.
    func runLivePageWrapper<Result>(liveOverride: Bool, floatBox: RunningOutputBox? = nil,
                                    deliver: () throws -> Result) throws -> Result {
        if let floatBox {
            guard detachedOutputBox == nil,
                  try hasKernelMeaning(controlToken("@outputbox"), named: "@outputbox"),
                  case .characterConstant(let index)? = getMeaning(controlToken("@outputbox")),
                  state.boxes[index] == nil else {
                throw fail("Expected a free output register for the pending float box")
            }
            detachedOutputBox = (index, floatBox, true)
        }
        defer { if floatBox != nil { detachedOutputBox = nil } }
        guard liveOverride || (state.classHeadID ?? 0) < 0 else { return try deliver() }
        let column = try !hasKernelMeaning(controlToken("@opcol"), named: "@opcol")
        guard try column || !hasKernelMeaning(controlToken("@outputpage"), named: "@outputpage") else {
            return try deliver()
        }
        let depth = saved.count
        guard !livePageActionPending, !isApplyingPageCounterActions, depth > 0,
              !inTwoColumns, groups.last?.kind == .output else {
            throw fail("A live page wrapper requires an ordinary output group")
        }
        let action = controlToken(column ? "@opcol" : "@outputpage")
        var result: Result?
        isApplyingPageCounterActions = true
        defer {
            isApplyingPageCounterActions = false
            livePageActionPending = false
        }
        try scanArgument([action]) {
            try scanStandardOutputActions { token in
                switch primitiveName(token) {
                case "baren@floatpageentry":
                    break
                case "baren@standardoutputpage":
                    guard result == nil, saved.count == depth, groups.last?.kind == .output,
                          afterAssignmentToken == nil, state.globalDefinitions == 0 else {
                        throw fail("A live page wrapper must ship exactly once in its output group")
                    }
                    if floatBox != nil {
                        guard try hasKernelMeaning(controlToken("@outputbox"), named: "@outputbox") else {
                            throw fail("Changing the pending float box register is unsupported")
                        }
                    }
                    livePageActionPending = true
                    isApplyingPageCounterActions = false
                    result = .some(try deliver())
                    isApplyingPageCounterActions = true
                    guard !livePageActionPending else { throw fail("A live page action did not ship") }
                default:
                    try execute(token)
                }
                guard saved.count >= depth, groups.count >= depth, groups[depth - 1].kind == .output else {
                    throw fail("Unbalanced live page wrapper")
                }
            }
        }
        guard let result, saved.count == depth, afterAssignmentToken == nil, state.globalDefinitions == 0 else {
            throw fail("A live page wrapper must ship exactly once in its output group")
        }
        try checkNativeColumnContinuation()
        return result
    }

    func drainStandardOutputActions(allowParagraphReset: Bool = false) throws {
        try scanStandardOutputActions(allowParagraphReset: allowParagraphReset) { try execute($0) }
    }

    func scanStandardOutputActions(allowParagraphReset: Bool = false, localFontReset: Bool = false,
                                   unchangedTopSkip: TeXGlue? = nil, returnStyleWrites: Bool = false,
                                   action: (TeXToken) throws -> Void) throws {
        var checkedEvents = events.count
        while let token = try nextExpanded(ordinaryExecution: true) {
            if token.symbol.category == 10 { continue }
            try action(token)
            if let context = standardOutputPageContext {
                guard saved.count >= context.outputGroupDepth,
                      groups.count >= context.outputGroupDepth,
                      groups[context.outputGroupDepth - 1].kind == .output else {
                    throw fail("Unbalanced standard output page group")
                }
            }
            for event in events[checkedEvents...] {
                if consumeNonpaintingBoxPack(event) { continue }
                if case .textBoundary = event { continue }
                if case let .verticalGlue("topskip", value) = event, value == unchangedTopSkip { continue }
                // Only ordinary write nodes emitted after the page box has
                // shipped can return to the contribution list through this path.
                if returnStyleWrites, case let .deferredIO(id, false) = event,
                   let saved = io.pending[id], case .write = saved.operation, let shipoutBoxes {
                    shipoutBoxes.pageStyleWrites.append((id, saved.point))
                    continue
                }
                if allowParagraphReset {
                    switch event {
                    case .dimension, .verticalGlue, .paragraphParameters: continue
                    case .japaneseSpacingParameters:
                        if localFontReset && standardOutputPageContext?.executingSizeUpdate != nil { continue }
                    case .spaceFactorCodes:
                        // normalsfcodes belongs to the live frame. Its events
                        // flow into both boxes and the group restores the body.
                        if localFontReset && isPackingRunningPageMaterial { continue }
                    case .fontFace, .fontSelection:
                        // Only the isolated reset restores these before
                        // discarding its own events. Shipout hooks and the
                        // surrounding paragraph reset cannot paint or set fonts.
                        if localFontReset { continue }
                    case .pageNumber:
                        throw fail("Page geometry or folio changes in the standard output paragraph reset are unsupported")
                    default: break
                    }
                }
                throw fail("Layout or delayed I/O in standard output page actions is unsupported")
            }
            checkedEvents = events.count
            if !pending.isEmpty { throw fail("Text in standard output page actions is unsupported") }
        }
    }
}
