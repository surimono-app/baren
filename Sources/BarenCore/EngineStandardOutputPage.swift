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

    init(_ transition: StandardOutputTransition, outputGroupDepth: Int, needsFirstMarkAlias: Bool) {
        self.transition = transition
        self.outputGroupDepth = outputGroupDepth
        self.needsFirstMarkAlias = needsFirstMarkAlias
    }
}

extension EngineJob {
    // A robust class command dispatches through the separate, space-suffixed
    // implementation. A wrapper comparison alone misses changes to that body.
    static let standardOutputNormalSizeNames = ["normalsize", "normalsize "]

    // State transitions surrounding the already-packed standard page. The
    // original robust sloppy call is suppressed by protect=noexpand here;
    // its underlying protected implementation must not be executed instead.
    static let standardOutputStateDefinitions = #"""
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
      \let\if@nobreak\iffalse\let\if@noskipsec\iffalse
      \let\par\@@par\let\-\@dischyph\let\'\@acci\let\`\@accii\let\=\@acciii
      \parindent\z@\parskip\z@skip\everypar{}\linewidth\hsize\@totalleftmargin\z@
      \leftskip\z@skip\rightskip\z@skip\@rightskip\z@skip\parfillskip\@flushglue
      \lineskip\normallineskip\lineskiplimit\normallineskiplimit\baselineskip\normalbaselineskip
      \let\\\@normalcr}
    """#

    func runStandardOutputPage(_ transition: StandardOutputTransition) throws {
        guard let step = transition.pageCounterStep else { throw fail("Missing standard output page number") }
        guard standardOutputPageContext == nil, !isApplyingPageCounterActions, saved.count < 510 else {
            throw fail("Recursive or over-nested standard output page is unsupported")
        }
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Standard output page with nonzero globaldefs or pending afterassignment is unsupported")
        }
        let depth = saved.count
        let eventStart = events.count
        let oldPage = io.shippingPage
        let oldMarks = activeOutputMarks
        let ownsOutputGroup = groups.last?.kind != .output
        // An exact kernel wrapper has no code after the native action. If
        // this adapter also owns its output group, the last local mark alias
        // would be immediately restored without any observer. Avoid copying
        // the entire definitions table for that common case only.
        let needsFirstMarkAlias: Bool
        if ownsOutputGroup { needsFirstMarkAlias = !(try hasKernelMeaning(controlToken("@outputpage"), named: "@outputpage")) }
        else { needsFirstMarkAlias = true }
        let context = StandardOutputPageContext(transition, outputGroupDepth: depth + (ownsOutputGroup ? 1 : 0),
                                                needsFirstMarkAlias: needsFirstMarkAlias)
        standardOutputPageContext = context
        io.shippingPage = step.number
        activeOutputMarks = step.marks
        isApplyingPageCounterActions = true
        if ownsOutputGroup { beginGroup(.output, semi: false) }
        defer {
            // TeX discards aftergroup tokens belonging to its output group.
            // Ordinary nested groups have already run theirs through endGroup.
            while saved.count > depth {
                state = saved.removeLast()
                _ = groups.popLast()
                afterGroupTokens.removeValue(forKey: saved.count + 1)
            }
            events.removeSubrange(eventStart..<events.count)
            standardOutputPageContext = nil
            io.shippingPage = oldPage
            activeOutputMarks = oldMarks
            isApplyingPageCounterActions = false
        }
        try executeStandardOutputActions([controlToken("@outputpage")])
        guard context.phase == .finished else {
            throw fail("A standard output page must ship its packed page exactly once")
        }
        guard saved.count == depth + (ownsOutputGroup ? 1 : 0) else {
            throw fail("Unbalanced standard output page group")
        }
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Standard output page with nonzero globaldefs or pending afterassignment is unsupported")
        }
    }

    func executeStandardOutputPageBody() throws {
        guard let context = standardOutputPageContext else {
            throw fail("The standard output page action requires a packed physical page")
        }
        guard context.phase == .pending else {
            throw fail("A standard output page must ship its packed page exactly once")
        }
        guard state.definitions[.control("shipout")] == nil else {
            throw fail("An explicit shipout definition during standard page output is unsupported")
        }
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Standard output page with nonzero globaldefs or pending afterassignment is unsupported")
        }
        // The native packed-page adapter does not yet execute the kernel's
        // two font resets while constructing the header and footer. Do not
        // silently omit a user replacement's observable callbacks there.
        let selectFont = controlToken("selectfont")
        guard isDefined(selectFont.symbol), sameMeaning(getMeaning(selectFont), nil,
                          leftSymbol: selectFont.symbol, rightSymbol: selectFont.symbol) else {
            throw fail("A redefined selectfont during standard page output is unsupported")
        }
        let normalFont = controlToken("normalfont")
        guard isDefined(normalFont.symbol),
              sameMeaning(getMeaning(normalFont), nil, leftSymbol: normalFont.symbol, rightSymbol: normalFont.symbol),
              getMeaning(controlToken("normalfont ")) == nil else {
            throw fail("A redefined normalfont during standard page output is unsupported")
        }
        for name in Self.standardOutputNormalSizeNames {
            let token = controlToken(name)
            let current = getMeaning(token)
            if case .undefined? = current {
                throw fail("An undefined normalsize during standard page output is unsupported")
            }
            guard sameMeaning(current, loader.classNormalSizeMeanings[token.symbol],
                              leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                throw fail("A redefined normalsize during standard page output is unsupported")
            }
        }
        for name in ["@parboxrestore", "@arrayparboxrestore", "sloppy", "@resetactivechars", "reset@font"] {
            guard try hasKernelMeaning(controlToken(name), named: name) else {
                throw fail("A redefined " + name + " during standard page output is unsupported")
            }
        }
        let spaceFactors = controlToken("normalsfcodes")
        guard try hasKernelMeaning(spaceFactors, named: "normalsfcodes")
                || hasKernelMeaning(spaceFactors, named: "frenchspacing")
                || hasKernelMeaning(spaceFactors, named: "nonfrenchspacing") else {
            throw fail("A redefined normalsfcodes during standard page output is unsupported")
        }
        guard let step = context.transition.pageCounterStep else { throw fail("Missing standard output page number") }
        context.phase = .shipping
        // The kernel's shipout hooks and delayed writes share a semi-simple
        // group. Local changes in before remain visible to the writes and
        // after hook, then disappear before stepcounter and @outputpage's tail.
        try executeStandardOutputActions([controlToken("begingroup")])
        let resetStart = events.count
        try scanArgument([controlToken("baren@standardoutputreset")]) {
            try drainStandardOutputActions(allowParagraphReset: true)
        }
        events.removeSubrange(resetStart..<events.count)
        try checkStandardShipoutContinuation()
        try resetStandardTypesetProtection()
        try executeStandardOutputHook("shipout/before")
        try checkStandardShipoutContinuation()
        try checkUnsupportedStandardPaintingHooks()
        if context.transition.isFirstPhysicalPage { try validateFirstPhysicalShipoutHook() }
        try executeStandardOutputHook("shipout")
        try checkStandardShipoutContinuation()
        try checkUnsupportedStandardPaintingHooks()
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
        try executeStandardOutputActions([controlToken("global"), controlToken("let"),
                                          controlToken("if@newlist"), controlToken("@@if@newlist")])
        try setDimension("@colht", state.dimensions["textheight", default: 550 * 65536], global: true)
        let addToCounter = controlToken("addtocounter")
        guard try hasKernelMeaning(controlToken("stepcounter"), named: "stepcounter"),
              isDefined(addToCounter.symbol), sameMeaning(getMeaning(addToCounter), nil,
                  leftSymbol: addToCounter.symbol, rightSymbol: addToCounter.symbol) else {
            throw fail("A redefined page-counter command during standard page output is unsupported")
        }
        io.shippingPage = step.number + 1
        isApplyingPageCounterActions = false
        defer { isApplyingPageCounterActions = true }
        try applyPageCounterActions(after: step.number, marks: step.marks, withinOutputGroup: true)
        try checkStandardShipoutContinuation()
        // The remaining kernel assignment precedes appended output-page code.
        if context.needsFirstMarkAlias {
            assign(.control("firstmark"), getMeaning(controlToken("botmark")) ?? .alias(.control("botmark")), global: false)
        }
        context.phase = .finished
    }

    private func checkStandardShipoutContinuation() throws {
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Standard shipout hook leaves nonzero globaldefs or pending afterassignment")
        }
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

    private func checkUnsupportedStandardPaintingHooks() throws {
        for name in ["shipout/foreground", "shipout/background", "shipout/lastpage"] {
            let registered = namedHooks[name] ?? DocumentHook()
            let contributions = registered.contributions(labels: registered.names, reversed: false)
                + registered.nextContributions
            guard !contributions.contains(where: { !$0.tokens.isEmpty }) else {
                throw fail("A nonempty " + name + " hook during standard page output is unsupported")
            }
        }
    }

    private func executeStandardOutputHook(_ hook: String) throws {
        // Resolve each hook at its invocation, including the next-use queue.
        // The public UseHook macro is not the kernel's compiled call site.
        try scanArgument([]) {
            try useNamedHook(hook)
            try drainStandardOutputActions()
        }
    }

    private func executeStandardOutputActions(_ tokens: [TeXToken]) throws {
        try scanArgument(tokens) { try drainStandardOutputActions() }
    }

    private func drainStandardOutputActions(allowParagraphReset: Bool = false) throws {
        var checkedEvents = events.count
        while let token = try nextExpanded() {
            if token.symbol.category == 10 { continue }
            try execute(token)
            if let context = standardOutputPageContext {
                guard saved.count >= context.outputGroupDepth,
                      groups.count >= context.outputGroupDepth,
                      groups[context.outputGroupDepth - 1].kind == .output else {
                    throw fail("Unbalanced standard output page group")
                }
            }
            for event in events[checkedEvents...] {
                if case .textBoundary = event { continue }
                if allowParagraphReset {
                    switch event {
                    case .dimension, .verticalGlue, .paragraphParameters: continue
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
