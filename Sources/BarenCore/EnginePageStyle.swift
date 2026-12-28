#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

package enum PageStyle: String, Sendable {
    case empty, plain, headings
}

enum PlainFolio: Equatable {
    case normal
    case selected(Int64, TextFace)
    case outer(String)
    case unsupported(String)
}

package enum PageNumberFormat: String, Sendable {
    case arabic, lowerRoman = "roman", upperRoman = "Roman"
    case lowerAlpha = "alph", upperAlpha = "Alph", gobble

    func label(_ number: Int64) throws -> String {
        switch self {
        case .arabic: return String(number)
        case .gobble: return ""
        case .lowerAlpha, .upperAlpha:
            if number == 0 { return "" }
            guard (1...26).contains(number) else { throw BarenError("Alphabetic page counter outside 1...26") }
            return String(Unicode.Scalar(UInt8(number + (self == .lowerAlpha ? 96 : 64))))
        case .lowerRoman, .upperRoman:
            guard number > 0 else { return "" }
            // Restrict output before allocating a string for an arbitrary count register.
            guard number < 4_096_000 else { throw BarenError("Roman page label exceeds the output limit") }
            let values: [(Int64, String)] = [(1000,"m"),(900,"cm"),(500,"d"),(400,"cd"),
                (100,"c"),(90,"xc"),(50,"l"),(40,"xl"),(10,"x"),(9,"ix"),(5,"v"),(4,"iv"),(1,"i")]
            var remaining = number
            var result = ""
            for (value, text) in values {
                result += String(repeating: text, count: Int(remaining / value))
                remaining %= value
            }
            return self == .upperRoman ? result.uppercased() : result
        }
    }
}

extension EngineJob {
    func beginPageProfile() {
        pageProfileActive = true
        assign(.control("c@page"), .countRegister(0), global: true)
        if getMeaning(controlToken("cl@page")) == nil { setTokenMacro("cl@page", [], global: true) }
        installNumberFormat(.arabic)
    }

    static let columnOriginRegisters: Set<String> = [
        "oddsidemargin", "evensidemargin", "hoffset", "voffset", "topmargin", "headheight", "headsep"
    ]

    // Raw LaTeX side/top registers are offsets from the DVI origin. Recompute
    // the physical text area after e.g. a newgeometry or restoregeometry page break.
    func emitColumnOrigin() {
        // A custom routine packs its own boxes; the suspended class frame
        // must not become an extra offset inside that detached material.
        // TeX assignments and scope restoration still update state. Direct
        // shipout reads the current offsets, and persistent changes retain
        // the custom handoff's explicit unsupported-layout check.
        guard !isRunningNativeCustomOutput else { return }
        // DVI positions the driver origin at one physical inch, rounded to the nearest sp.
        let inch = PageCoordinateOrigin.physicalOneInchSP
        let odd = inch + state.dimensions["oddsidemargin", default: 0] + state.dimensions["hoffset", default: 0]
        let twoSided = sameMeaning(controlToken("if@twoside"), controlToken("iftrue"))
        let even = twoSided ? inch + state.dimensions["evensidemargin", default: 0] + state.dimensions["hoffset", default: 0] : odd
        let first = glue(.parameter("topskip")).widthSP
        let top = inch + state.dimensions["voffset", default: 0] + state.dimensions["topmargin", default: 0]
            + state.dimensions["headheight", default: 0] + state.dimensions["headsep", default: 0]
        emit(.runningHeadingGeometry(headSeparation: state.dimensions["headsep", default: 0], twoSided: twoSided))
        emit(.columnMargins(odd: odd, even: even))
        emit(.textAreaTopOffset(first))
        emit(.dimension("topmargin", top + first))
    }

    // Page media belong to the output driver. External classes start on US
    // Letter with TeX's one-inch origin and ten-point first baseline. A class
    // inheriting the built-in Baren class requests its smaller demonstration
    // canvas. In both cases explicit document or class assignments prevail.
    func applyPageGeometry() {
        let needsDefaultMedia = pageProfileActive && loader.loaded["baren.cls"] == nil
            && !explicitGeometry.contains("paperwidth") && !explicitGeometry.contains("paperheight")
        // A class can choose raw TeX column geometry without choosing the
        // physical medium. Apply the driver's default before either origin
        // path so that a full-size text area is never measured on the demo page.
        if needsDefaultMedia {
            for (key, value) in [("paperwidth", texDimension("8.5in")!), ("paperheight", texDimension("11in")!)] {
                if state.dimensions[key] != value {
                    state.dimensions[key] = value
                    emit(.dimension(key, value))
                }
            }
        }
        // Some classes set the TeX page registers directly during initialization.
        let textBlock = explicitGeometry.isSuperset(of: ["textwidth", "textheight"])
        let sideMargins = explicitGeometry.isSuperset(of: ["oddsidemargin", "evensidemargin"])
        let sheet = explicitGeometry.isSuperset(of: ["paperwidth", "paperheight"])
        // Demo classes specify a direct left edge, without raw side margins.
        let physicalBlock = sheet && !explicitGeometry.contains("leftmargin")
        if !usesColumnGeometry, loader.loaded["baren.cls"] == nil, textBlock, sideMargins || physicalBlock {
            usesColumnGeometry = true
            // In LaTeX this is a physical offset from the inch origin. The
            // demo layout uses a baseline position in its own coordinate space.
            if !explicitGeometry.contains("topmargin") {
                state.dimensions["topmargin"] = 0
            }
        }
        if usesColumnGeometry {
            // At begin-document LaTeX derives the column width again from
            // the final preamble text width and separation.
            let width = columnMeasure(textWidth: state.dimensions["textwidth", default: 0], two: inTwoColumns)
            for name in ["columnwidth", "hsize", "linewidth"] { state.dimensions[name] = width }
            emit(.columnWidth(inTwoColumns ? width : nil))
            let height = state.dimensions["textheight", default: 0]
            for name in ["@colht", "@colroom", "vsize"] { state.dimensions[name] = height }
            // A class can set the column registers without invoking
            // \onecolumn. Its paragraphs still need real TeX glue settings.
            if inTwoColumns {
                tracksColumnShipouts = true
                state.paragraph.paragraphMeasureSP = width
            }
            if inTwoColumns || !state.paragraph.usesLineSettings {
                state.paragraph.usesLineSettings = true
                emit(.paragraphParameters(state.paragraph))
            }
            emitColumnOrigin()
            if !explicitGeometry.contains("parskip") {
                storeGlue(.parameter("parskip"), TeXGlue(widthSP: 0, stretch: .init(amountSP: 65536)), global: true)
            }
            return
        }
        for name in ["leftmargin","topmargin"] where explicitGeometry.contains(name) {
            if let value = state.dimensions[name] { emit(.dimension(name, value)) }
        }
        guard needsDefaultMedia else { return }
        let first = glue(.parameter("topskip")).widthSP
        emit(.textAreaTopOffset(first))
        let inch = texDimension("1in")!
        let geometry: [(String, Int64)] = [
            ("leftmargin",inch), ("topmargin",inch + first), ("parskip",0)
        ]
        for (key, standardValue) in geometry where !explicitGeometry.contains(key) {
            let value = standardValue
            if state.dimensions[key] != value {
                state.dimensions[key] = value
                emit(.dimension(key, value))
            }
        }
    }

    func updateOutputColumnDimensions(_ captured: (height: Int64, room: Int64)? = nil, verticalSize: Int64? = nil) {
        guard let dimensions = captured ?? pageProbe?.outputColumnDimensions else { return }
        for (name, value) in [("@colht", dimensions.height), ("@colroom", dimensions.room), ("vsize", verticalSize ?? dimensions.room)] {
            state.dimensions[name] = value
            for index in saved.indices { saved[index].dimensions[name] = value }
        }
    }

    // ltfiles.dtx initializes these after begindocument, before its /end
    // hook. Later assignments, including the /end hook's, are unrestricted.
    func initializeOutputRegisters() {
        guard pageProfileActive else { return }
        // \twocolumn[...] needs a positive topskip to detect a blank column.
        // The kernel replaces the whole glue, including stretch and shrink.
        let top = GlueRegister.parameter("topskip")
        if glue(top).widthSP < 1 {
            storeGlue(top, TeXGlue(widthSP: 1), global: true)
        }
        // Each @makecol restores this register globally, even for a left
        // column held until the right column reaches physical shipout.
        let value = state.dimensions["maxdepth", default: 0]
        state.dimensions["@maxdepth"] = value
        for index in saved.indices { saved[index].dimensions["@maxdepth"] = value }
    }

    func restoreStandardOutputMaximumDepth(_ queues: FloatQueueOccupancy, hasFootnotes: Bool) throws -> Int64 {
        // Recheck after entry actions. A callback can replace a helper in
        // the output group, even when the original builder was supported.
        let builder = try pairedColumnBuilder()
        let joined = try pairedInsertionSteps() != nil
        if let name = try changedColumnHelper(queues, observedBuilder: builder != nil || joined) {
            throw fail("A redefined " + name + " in native column output is unsupported")
        }
        if builder?.observes == true { try observePairedColumn(queues, hasFootnotes: hasFootnotes) }
        let value = state.dimensions["@maxdepth", default: 0]
        publishStandardOutputMaximumDepth(value)
        return value
    }

    func publishStandardOutputMaximumDepth(_ value: Int64) {
        state.dimensions["maxdepth"] = value
        for index in saved.indices { saved[index].dimensions["maxdepth"] = value }
    }

    // The output routine expands the active class hook after choosing a
    // column break. Only glue contributes to its supported vertical list.
    func columnTopGlue(page: Int64, marks: TeXMarkSnapshot) throws -> TeXGlue {
        let token = controlToken("@texttop")
        if primitiveName(token) == "relax" { return TeXGlue() }
        let child = EngineJob(project: project, fontProfile: fontProfile, engineProfile: engineProfile)
        child.inheritTeXState(from: self)
        child.state.counts[0] = page
        child.io.shippingPage = page
        child.activeOutputMarks = marks
        try child.push([token])
        var result = TeXGlue()
        while let item = try child.nextExpanded(ordinaryExecution: true) {
            if item.symbol.category == 10 || child.primitiveName(item) == "relax" { continue }
            guard child.primitiveName(item) == "vskip" else {
                throw child.fail("Unsupported material in @texttop: " + item.symbol.notation)
            }
            guard let combined = try result.adding(child.readGlue()) else { throw child.fail("Column top glue overflow") }
            result = combined
        }
        try spend(child.execution.count)
        try adoptFontStateAndMatches(from: child)
        return result
    }

    func currentPage() throws -> Int64 {
        if localShipoutPageDepth != nil, let local = state.counts[0] { return local }
        if let shipped = io.shippingPage { return shipped }
        try advancePageProbe()
        guard let pageProbe else { throw fail("Page counter unavailable outside a live layout or shipout") }
        return pageProbe.pageNumber
    }

    func advancePageProbe() throws {
        guard pageProfileActive else { throw fail("Page counter requires a document class") }
        try advanceLayoutProbe()
    }

    func advanceLayoutProbe() throws {
        if isRunningNativeCustomOutput {
            try advanceNativeCustomOutputProbe()
            return
        }
        if isMeasuringNativeColumn {
            try advanceNativeColumnProbe()
            return
        }
        if isPackingStandardOutputLayer {
            try advanceStandardOutputLayerProbe()
            return
        }
        // Writes and reset actions see the output snapshot. The layout is
        // detached during delivery; rebuilding it here would consume the
        // suspended event twice and could discard a following page.
        if standardOutputDimensions != nil || isApplyingPageCounterActions { return }
        if spanningSettingsDirty, tracksColumnShipouts {
            spanningSettingsDirty = false
            emit(.spanningFloatLimits(try spanningFloatLimits()))
        }
        try installPageProbeIfNeeded()
        try consumePendingPageEvents()
        try synchronizeProbedPage()
    }

    // Keep setup and observation temporaries off the stack while a page
    // event can synchronously ship a column or run output callbacks.
    @inline(never)
    private func installPageProbeIfNeeded() throws {
        if !hasPageProbe {
            pageProbe = try ParagraphLayout.start(profile: fontProfile, compactHandout: readerPageFrame?.compactHandout == true,
                                                  trackDVIBoxes: acceptsHDvipsPositions, japaneseOutput: engineProfile.isJapanese)
            bindPageProbe()
        }
    }

    // Rebind every callback, including the standard output entry scope,
    // when installing a value snapshot into a different pass.
    @inline(never)
    func bindPageProbe() {
        if hasPageProbe {
            attachBoxPackingObserver()
            pageProbe?.retainNativeColumns = outputProduct == .events
            pageProbe?.observeActiveT1ProtrusionEdge = activeT1ProtrusionEdgeObserver
            var entryScope: StandardOutputEntryScope?
            pageProbe?.deferStockFloatRegister = { [weak self] register, source in
                guard let self else { throw BarenError("Float deferral outside its document") }
                try self.deferNativeFloatRegister(register, at: source)
            }
            pageProbe?.requireStockFloatOutput = { [weak self] held, vertical, source in
                guard let self else { throw BarenError("Float output outside its document") }
                try self.requireStockFloatOutput(held: held, vertical: vertical, at: source)
            }
            pageProbe?.admitInTextFloatRegister = { [weak self] register, previous in
                guard let self else { throw BarenError("Float placement outside its document") }
                try self.admitInTextFloatRegister(register, after: previous)
            }
            pageProbe?.releaseStockFloatRegisters = { [weak self] registers, inText in
                guard let self else { throw BarenError("Float output outside its document") }
                try self.releaseNativeFloatRegisters(registers, inText: inText)
            }
            pageProbe?.needsNativeColumnOutput = { [weak self] queues in
                guard let self else { throw BarenError("Page output outside its document") }
                return try self.needsLiveNativeColumnOutput(queues)
            }
            pageProbe?.needsLiveColumnStart = { [weak self] in
                guard let self else { throw BarenError("Column start outside its document") }
                return try self.needsLiveColumnStart()
            }
            pageProbe?.columnTopMark = { [weak self] marks in try self?.expandedColumnTopMark(marks) }
            pageProbe?.lineNumberOutput = { [weak self] in self?.state.lineNumberOutputAt }
            pageProbe?.numberedColumn = { [weak self] first, source in
                guard let self else { throw BarenError("Numbered column outside its document") }
                try self.validateLineNumberOutput(at: source)
                guard self.refs.writeEnabled else { return nil }
                let stream = try self.auxiliaryStream()
                let tokens = self.symbolList(first ? #"\@LN@col{1}"# : #"\@LN@col{2}"#, source)
                return try self.queueOperation(.init(operation: .write(stream, tokens), point: source), stored: false)
            }
            pageProbe?.applyNativeCustomOutput = { [weak self] column in
                guard let self else { throw BarenError("Page output outside its document") }
                return try self.applyNativeCustomOutput(column)
            }
            pageProbe?.applyNativeColumnOutput = { [weak self] column, consume in
                guard let self else { throw BarenError("Page output outside its document") }
                return try self.applyNativeColumnOutput(column, consume: consume)
            }
            pageProbe?.balanceSettings = { [weak self] in
                guard let self else { throw BarenError("Column balance outside its document") }
                return try self.columnBalanceSettings()
            }
            pageProbe?.mayFlushColumns = { [weak self] in self?.mayFlushColumns == true }
            pageProbe?.flushSettings = { [weak self] in
                guard let self else { throw BarenError("Column balance outside its document") }
                return try self.flushColumnSettings()
            }
            pageProbe?.finishFlush = { [weak self] in
                guard let self else { throw BarenError("Column balance outside its document") }
                try self.finishFlushColumns()
            }
            pageProbe?.finishBalance = { [weak self] split, marks in
                guard let self else { throw BarenError("Column balance outside its document") }
                try self.finishColumnBalance(split, marks: marks)
            }
            pageProbe?.beginStandardOutput = { [weak self] entry in
                guard let self else { throw BarenError("Page output outside its document") }
                guard entryScope == nil else {
                    throw self.fail("Nested standard output during entry actions is unsupported")
                }
                self.balancedColumnActive = false
                entryScope = try self.beginStandardOutputEntry(entry)
            }
            pageProbe?.withFloatOutput = { [weak self] page, marks, dimensions, singleBox, deliver in
                guard let self else { throw BarenError("Float output outside its document") }
                func output() throws {
                    guard let singleBox else { return try deliver() }
                    try self.runLivePageWrapper(liveOverride: true, floatBox: singleBox, deliver: deliver)
                }
                guard entryScope == nil, self.groups.last?.kind != .output else { return try output() }
                guard self.state.globalDefinitions == 0, self.afterAssignmentToken == nil,
                      !self.isApplyingPageCounterActions, self.saved.count < 512,
                      self.state.customOutputAt == nil, self.nativeCustomStandardOutput == nil else {
                    throw self.fail("Unsupported state while resuming a float output group")
                }
                // Resume without another break penalty or dead cycle. Only
                // the scope opened here is ours to close, even on failure.
                let scope = self.activateStandardOutputEntry(page: page, marks: marks, dimensions: dimensions)
                entryScope = scope
                defer {
                    entryScope = nil
                    self.balancedColumnActive = false
                }
                self.beginGroup(.output, semi: false)
                self.assign(.control("par"), self.meaningForLet(self.controlToken("@@par")), global: false)
                do { try output() }
                catch {
                    self.discardStandardOutputEntry(scope)
                    throw error
                }
                try self.finishStandardOutputEntry(scope)
            }
            pageProbe?.endStandardOutput = { [weak self] inheritedInsertion in
                defer { self?.balancedColumnActive = false }
                guard let self else { throw BarenError("Page output outside its document") }
                if let scope = entryScope {
                    entryScope = nil
                    try self.finishStandardOutputEntry(scope)
                }
                // Resume outside the output group and read only the same
                // insertion class, without executing TeX or delivering more work.
                guard let current = inheritedInsertion, self.state.counts[current] == 1000,
                      case .characterConstant(let primary)? = self.getMeaning(self.controlToken("footins")),
                      try current == primary || self.isLiveSingleColumnSeries(current) else { return nil }
                return FootnoteRegisters(register: current, skip: self.glue(.numbered(current)),
                    limit: self.state.numberedDimensions[current] ?? 0, emptyBox: self.state.boxes[current] == nil)
            }
            pageProbe?.abortStandardOutput = { [weak self] in
                self?.balancedColumnActive = false
                if let self, let scope = entryScope {
                    entryScope = nil
                    self.discardStandardOutputEntry(scope)
                }
            }
            pageProbe?.applyPhysicalOutput = { [weak self] transitions, boxes in
                guard let self else { throw BarenError("Page output outside its document") }
                guard self.shipoutBoxes == nil else { throw self.fail("Nested physical box transfer") }
                self.shipoutBoxes = boxes
                defer { self.shipoutBoxes = nil }
                try self.applyStandardOutputTransitions(transitions)
                guard transitions.contains(where: { $0.styleOverride?.resetsTopSkip == true }) else { return nil }
                return self.glue(.parameter("topskip"))
            }
            pageProbe?.restoreStandardOutputMaximumDepth = { [weak self] queues, hasFootnotes in
                guard let self else { throw BarenError("Page output outside its document") }
                return try self.restoreStandardOutputMaximumDepth(queues, hasFootnotes: hasFootnotes)
            }
            pageProbe?.makeColumnRuleColor = { [weak self] in
                guard let self else { throw BarenError("Column rule outside its document") }
                return try self.validateColumnColorReset(painting: true)
            }
            pageProbe?.makeFootnoteSeparator = { [weak self] width, marks, notes in
                guard let self else { throw BarenError("Footnote outside its document") }
                let joins = try self.joinPairedInsertions(notes)
                var separator = try self.footnoteSeparator(columnWidth: width, marks: marks)
                separator.joins = joins
                return separator
            }
            pageProbe?.makeColumnTopGlue = { [weak self] number, marks in
                guard let self, self.tracksColumnTopGlue else { return TeXGlue() }
                return try self.columnTopGlue(page: number, marks: marks)
            }
            pageProbe?.changedPlainFields = { [weak self] even in
                self?.plainFieldsChanged(even: even) == true
            }
            pageProbe?.packClassHead = { [weak self] id, even, number, width, marks, measurement in
                guard let self else { throw BarenError("Running head outside its document") }
                return try self.packRunningPage(id: id ?? self.changedRegularFieldID(), even: even, page: number, width: width,
                                                marks: marks, measurement: measurement)
            }
        }
    }

    @inline(never)
    private func consumePendingPageEvents() throws {
        // The first character of an implicit paragraph inserts paragraph
        // glue, which may itself trigger shipout before the next expansion.
        flushText()
        while pageProbeIndex < events.count {
            if case .outputParameter(.customRoutine(nil), _) = events[pageProbeIndex] {
                restoreExplicitOutputTailToStandardLayout()
            }
            let transitions = try consumeDetachedPageEvent(events[pageProbeIndex])
            pageProbeIndex += 1
            try applyStandardOutputTransitions(transitions)
        }
    }

    @inline(never)
    private func synchronizeProbedPage() throws {
        if state.customOutputAt == nil { restoreExplicitOutputTailToStandardLayout() }
        if observesFloatQueues { updateFloatQueueMacros(probedFloatQueues) }
        let shipouts = probedColumnShipouts
        if lastColumnShipout != shipouts {
            lastColumnShipout = shipouts
            updateOutputColumnDimensions()
            assign(.control("if@firstcolumn"), .alias(.control(pageProbe!.isFirstColumn ? "iftrue" : "iffalse")), global: true)
        }
        if dviOutput.hasPendingMaterial, let media = probedFirstMedia {
            try validateFirstPageDVI(width: media.width, height: media.height)
        }
    }

    // On a plain or empty page a one-off title style can still install
    // a boxed footer or an outer folio. Inspect the assignment tokens
    // without executing them to choose a renderer. The next
    // override can replace it before this page is ever shipped.
    private func hasLiveFooterOverride(_ setup: TeXToken) -> Bool {
        guard !inTwoColumns, !engineProfile.isJapanese, state.classHeadID == nil,
              state.pageStyle == .plain || state.pageStyle == .empty,
              !usesBuiltinDocumentClass, isOriginalPrimitive(controlToken("let")),
              isOriginalPrimitive(controlToken("def")), isOriginalPrimitive(controlToken("hbox")),
              let program = standardOutputMacroSymbols(getMeaning(setup)) else { return false }
        var rest = program[...]
        while rest.first == .control("let") {
            rest = rest.dropFirst()
            guard rest.first == .control("@oddhead") || rest.first == .control("@evenhead"),
                  rest.dropFirst().first == .control("@empty") else { return false }
            rest = rest.dropFirst(2)
        }
        guard rest.starts(with: [.control("def"), .control("@oddfoot"), .character("{", 1)]) else { return false }
        rest = rest.dropFirst(3)
        // Keep the bundled profile's ordinary folio renderer. A one-off
        // raisebox needs the live dimensions and the contents of the box.
        if fontProfile == .bundled && rest.first != .control("raisebox") { return false }
        // A raised box can also supply the entire field. Only select the
        // live path here. Its shift, optional dimensions and contents must
        // be evaluated at shipout, after any further style changes.
        if rest.first != .control("hbox") && rest.first != .control("raisebox") {
            if rest.first == .control("reset@font") { rest = rest.dropFirst() }
            if rest.first == .control("small") || rest.first == .control("footnotesize") {
                rest = rest.dropFirst()
            }
            guard rest.starts(with: [.control("hfil"), .control("thepage"), .character("}", 2)]) else { return false }
        }
        var depth = 1
        while let token = rest.popFirst() {
            if token.category == 1 { depth += 1 }
            if token.category == 2 {
                depth -= 1
                if depth == 0 {
                    return rest.isEmpty || rest.elementsEqual([.control("let"), .control("@evenfoot"), .control("@oddfoot")])
                }
            }
        }
        return false
    }

    // A class can redefine the pending style, or change the column
    // arrangement, between selection and shipout. Check both times.
    func supportsLivePageMaterial(override command: String?) -> Bool {
        if supportsLiveRunningProfile { return true }
        guard let command, state.customOutputAt == nil else { return false }
        return hasLiveFooterOverride(controlToken(command))
    }

    func selectPageStyle(once: Bool) throws {
        let name = try textArg()
        let setup = controlToken("ps@" + name)
        // Classes can name the same style with \let; \thispagestyle honors
        // the alias without replacing the ordinary head and foot definitions.
        let first = try once && hasIndexedFirstPageStyle("ps@" + name)
        let style = first ? .plain : PageStyle(rawValue: name) ?? [PageStyle.plain, .empty, .headings].first {
            getMeaning(setup) != nil && sameMeaning(setup, controlToken("ps@" + $0.rawValue))
        }
        guard let style else {
            guard case .macro? = getMeaning(setup) else { throw fail("Unsupported page style: " + name) }
            let liveFields = (state.classHeadID ?? 0) < 0
            if once, liveFields || ((!inTwoColumns || engineProfile.isJapanese)
                    && (state.customOutputAt != nil || hasLiveFooterOverride(setup))),
               let id = try liveHeadingOverrideID("ps@" + name) {
                // A live one-page override is a command,
                // not preformatted running text. Resolve it at physical
                // output, in the same group as its two fields.
                emit(.classRunningHead(id, once: true))
                return
            }
            if once {
                // Keep the control itself for a late check. A class may
                // redefine this style between selection and shipout.
                try push([controlToken("begingroup"), setup, controlToken("baren@checkonceempty"),
                          setup, controlToken("endgroup")])
            } else {
                try push([setup, controlToken("baren@checkempty")])
            }
            return
        }
        if document && style == .headings {
            try selectSlantedRunningFont()
        }
        if once {
            let command = "ps@" + name
            let reset = try hasClassTopSkipReset(command, style: style)
            guard !first || reset else {
                throw fail("Changed helper in a first-page class style")
            }
            // A class may use "empty" for a title page with corner
            // marks or a running hook. Keep the selected control (even
            // an alias) live until both columns are ready.
            if style == .empty, !reset, engineProfile.isJapanese || inTwoColumns, (state.classHeadID ?? 0) < 0,
               try !hasKernelMeaning(setup, named: "ps@empty"),
               let id = try liveHeadingOverrideID(command) {
                emit(.classRunningHead(id, once: true))
                return
            }
            // A one-page headings program can introduce its own footer even
            // if the persistent page style has no running fields at all.
            if style == .plain, !reset, let id = state.classHeadID, id == liveRegularFieldID {
                let override = try livePageOverrideID(command)
                emit(.classRunningHead(override, once: true))
                return
            }
            let live = style == .headings ? try liveHeadingOverrideID(command) : nil
            emit(.namedPageStyleOverride(style, command: command, resetsTopSkip: reset, liveHeadID: live))
            if style == .plain {
                let fields = try reset ? plainStyleMeasurement(command) : [setup]
                try push([controlToken("begingroup")] + fields
                    + [controlToken("baren@checkoncefolio"), controlToken("endgroup")])
            }
        }
        else {
            if style == .headings {
                guard getMeaning(setup) != nil else { throw fail("The class has no headings page style") }
                try push([setup, controlToken("baren@checkheads")])
            } else {
                // The chosen class defines these heads and feet. Classes also
                // inspect them before shipout to select the first-page style.
                try push(style == .plain ? [setup, controlToken("baren@checkplainfolio")] : [setup])
            }
            state.classHeadID = nil
            state.pageStyle = style
            emit(.pageStyle(style))
        }
    }

    /// Read the active centered folio after the class has installed its page
    /// style. A class may select a size outside the fill glue or inside braces
    /// around the number. Both are local font declarations in the output box.
    func selectCenteredFolioFont(once: Bool) throws {
        let odd = controlToken("@oddfoot"), even = controlToken("@evenfoot")
        let duplex = sameMeaning(controlToken("if@twoside"), controlToken("iftrue"))
        let headNames = duplex ? ["@oddhead","@evenhead"] : ["@oddhead"]
        let emptyHeads = headNames.allSatisfy { name in
            guard case .macro(let head)? = getMeaning(controlToken(name)) else { return false }
            return head.body.isEmpty
        }
        if emptyHeads, let prefix = try outerFolioPrefix(odd: odd, even: even, duplex: duplex) {
            recordPlainFolio(.outer(prefix), once: once)
            return
        }
        guard emptyHeads, !duplex || sameMeaning(odd, even), case .macro(let foot)? = getMeaning(odd),
              let selectors = centeredFolioFontCommands(try foot.body.tokens(in: self)) else {
            // A class can install running heads directly after selecting
            // plain. In that case the current controls supply both fields.
            if selectLiveRunningPage(once: once, overridesPlain: true) { return }
            recordPlainFolio(.unsupported(String(describing: fail("Unsupported plain page head or footer template"))), once: once)
            return
        }
        if selectors.allSatisfy({ ["reset@font","normalfont"].contains($0.symbol.name ?? "") }) {
            recordPlainFolio(.normal, once: once)
            return
        }
        try push([controlToken("begingroup"), controlToken("normalfont")] + selectors +
                 [controlToken(once ? "baren@onceplainfont" : "baren@plainfont"), controlToken("endgroup")])
    }

    // The proceedings format puts the current mark at one margin and a
    // named folio at the other. A duplex verso reverses these two fields.
    private func outerFolioPrefix(odd: TeXToken, even: TeXToken, duplex: Bool) throws -> String? {
        guard case .macro(let recto)? = getMeaning(odd) else { return nil }
        let body = recto.body
        guard body.count >= 4, body[0].symbol.name == "rightmark", body[1].symbol.name == "hfil",
              body.last?.symbol.name == "thepage" else { return nil }
        let label = Array(body[2..<body.count - 1])
        if duplex {
            guard case .macro(let verso)? = getMeaning(even),
                  verso.body.map(\.symbol) == label.map(\.symbol) + [.control("thepage"), .control("hfil"), .control("leftmark")] else { return nil }
        }
        var text = ""
        try scanText(label) { value, _ in text += value }
        return text
    }

    func recordPlainFolio(_ value: PlainFolio, once: Bool, fromFontGroup: Bool = false) {
        if !once {
            state.plainFolio = value
            var definitions: [String: TeXMeaning] = [:]
            for name in ["@oddhead", "@evenhead", "@oddfoot", "@evenfoot"] {
                definitions[name] = getMeaning(controlToken(name))
            }
            state.plainFieldDefinitions = definitions
            // The temporary font group supplies the style to its caller. A
            // surrounding document group still restores the previous style.
            if fromFontGroup, !saved.isEmpty {
                saved[saved.count - 1].plainFolio = value
                saved[saved.count - 1].plainFieldDefinitions = definitions
            }
        }
        emitPlainFolio(value, once: once)
    }

    // A class may replace a field after pagestyle has already selected a
    // compact folio. Compare the active side only, in the output group.
    // A one-page override bypasses both fields of the persistent style.
    private func plainFieldsChanged(even: Bool) -> Bool {
        guard let previous = state.plainFieldDefinitions else { return false }
        return (even ? ["@evenhead", "@evenfoot"] : ["@oddhead", "@oddfoot"]).contains { name in
            let field = controlToken(name)
            return !sameMeaning(previous[name], getMeaning(field), leftSymbol: field.symbol, rightSymbol: field.symbol)
        }
    }

    func changedRegularFieldID() throws -> Int {
        guard supportsLiveRunningProfile, !inTwoColumns else {
            throw fail("Changed running fields require a live single-column page")
        }
        // The equation reset is executed while packing only the indexed
        // fields. A late replacement must not inspect the caller's values
        // or run side effects before the standard output check rejects it.
        if try localParagraphReset() != nil {
            throw fail("A live array paragraph reset with nonstandard running material is unsupported")
        }
        if let id = liveRegularFieldID { return id }
        guard liveRunningPageStyleCount < 256 else { throw fail("Too many live running page styles") }
        liveRunningPageStyleCount += 1
        liveRegularFieldID = -liveRunningPageStyleCount
        return -liveRunningPageStyleCount
    }

    func emitPlainFolio(_ value: PlainFolio, once: Bool) {
        if case .outer(let prefix) = value { emit(.outerFolioPrefix(prefix, once: once)) }
        else { emit(.outerFolioPrefix(nil, once: once)) }
        switch value {
        case .normal, .outer:
            emit(.plainFooterSize(nil, once: once))
            emit(.plainRunningFont(nil, once: once))
            emit(.plainFolioError(nil, once: once))
        case let .selected(size, face):
            emit(.plainFooterSize(size, once: once))
            emit(.plainRunningFont(face, once: once))
            emit(.plainFolioError(nil, once: once))
        case .unsupported(let reason):
            emit(.plainFolioError(reason, once: once))
        }
    }

    private func centeredFolioFontCommands(_ input: [TeXToken]) -> [TeXToken]? {
        let tokens = input.filter { $0.symbol.category != 10 }
        let fills = ["hfil", "hfill"]
        guard let first = tokens.firstIndex(where: { fills.contains($0.symbol.name ?? "") }),
              first + 1 < tokens.count, tokens.last?.symbol == tokens[first].symbol else { return nil }
        let center = keyValue(Array(tokens[(first + 1)..<(tokens.count - 1)]))
        guard center.last?.symbol.name == "thepage" else { return nil }
        let commands = Array(tokens[..<first]) + center.dropLast()
        let allowed = ["reset@font","normalfont","tiny","scriptsize","footnotesize","small","normalsize","large","Large","LARGE","huge","Huge",
                       "rmfamily","sffamily","ttfamily","mdseries","bfseries","upshape","itshape","slshape","scshape"]
        return commands.allSatisfy { allowed.contains($0.symbol.name ?? "") } ? commands : nil
    }

    // The headings adapter recognizes the standard odd/even head construction.
    // An arbitrary class-defined box program must not silently turn into this layout.
    var emptyRunningMaterial: Bool {
        let duplex = sameMeaning(controlToken("if@twoside"), controlToken("iftrue"))
        let names = duplex ? ["@oddhead", "@oddfoot", "@evenhead", "@evenfoot"] : ["@oddhead", "@oddfoot"]
        return names.allSatisfy { name in
            guard case .macro(let macro)? = getMeaning(controlToken(name)) else { return false }
            return macro.prefix.isEmpty && macro.delimiters.isEmpty && macro.optionalFirst == nil
                && macro.documentArguments == nil && macro.body.isEmpty
        }
    }

    func selectEmptyPageStyle(onePageCommand command: String? = nil) throws {
        let once = command != nil
        if !emptyRunningMaterial {
            if try selectClassRunningHead(once: once) { return }
            if selectLiveRunningPage(once: once) { return }
            let reason = String(describing: fail("Unsupported page style head or footer template"))
            if once {
                emit(.thisPageStyle(.headings))
                emit(.onceHeadError(reason))
            } else {
                state.classHeadID = nil
                state.pageStyle = .headings
                state.unsupportedHead = reason
                emit(.pageStyle(.headings))
                emit(.runningHeadError(reason))
            }
            return
        }
        if let command {
            emit(.namedPageStyleOverride(.empty, command: command, resetsTopSkip: false))
        } else {
            state.classHeadID = nil
            state.pageStyle = .empty
            emit(.pageStyle(.empty))
        }
    }

    // Field patterns adapted from amsclass.dtx, LPPL-1.3c-or-later.
    // See Notices/LaTeX-command-format.md. Pack the live macros, including
    // their mark selection and folios, after the style has been selected.
    func hasIndexedRunningHeads() throws -> Bool {
        let even = try Self.standardOutputFontSymbols(
            #"\setTrue{runhead}\normalfont\scriptsize\rlap{\thepage}\hfil"#
            + #"\def\thanks{\protect\thanks@warning}\leftmark{}{}\hfil"#)
        let odd = try Self.standardOutputFontSymbols(
            #"\setTrue{runhead}\normalfont\scriptsize\hfil"#
            + #"\def\thanks{\protect\thanks@warning}\rightmark{}{}\hfil\llap{\thepage}"#)
        return standardOutputMacroSymbols(getMeaning(controlToken("@oddhead"))) == odd
            && standardOutputMacroSymbols(getMeaning(controlToken("@evenhead"))) == even
            && standardOutputMacroSymbols(getMeaning(controlToken("@oddfoot"))) == []
            && standardOutputMacroSymbols(getMeaning(controlToken("@evenfoot"))) == []
    }

    func checkRunningHeads() throws {
        if emptyRunningMaterial {
            try selectEmptyPageStyle()
            return
        }
        let duplex = sameMeaning(controlToken("if@twoside"), controlToken("iftrue"))
        if try selectClassRunningHead(once: false) { return }
        if try hasIndexedRunningHeads(), selectLiveRunningPage(once: false) { return }
        // The compact headings adapter paints a head only. A class can
        // instead place the folio in a separate foot, often inside a box
        // whose width and contents depend on the page being shipped.
        if hasSeparateRunningFoot(duplex: duplex) {
            if !selectLiveRunningPage(once: false, overridesPlain: true) {
                state.unsupportedHead = String(describing: fail("Unsupported running head with a separate footer"))
                emit(.runningHeadError(state.unsupportedHead))
            }
            return
        }
        // Only shipped pages which use these heads need them.
        state.unsupportedHead = compactHeadingsError(duplex: duplex)
        // Compact headings have no way to execute class hooks. When a pair of
        // columns shares the header, run its actual fields at physical output.
        if inTwoColumns, state.unsupportedHead != nil, selectLiveRunningPage(once: false) { return }
        emit(.runningHeadError(state.unsupportedHead))
    }

    private func hasSeparateRunningFoot(duplex: Bool) -> Bool {
        let feet = duplex ? ["@oddfoot", "@evenfoot"] : ["@oddfoot"]
        return feet.contains { !standardOutputRelax($0) && standardOutputMacroSymbols(getMeaning(controlToken($0))) != [] }
    }

    // Two columns and non-CM profiles use the compact adapter. Validate
    // the actual one-page program at output so that dormant overrides are
    // inert and an unrepresented field cannot disappear.
    func checkHeadOnlyFields(_ context: StandardOutputPageContext) throws {
        let transition = context.transition
        let command = transition.styleOverride.flatMap { $0.style == .headings ? $0.command : nil }
        guard transition.headOnlyStyle != nil || command != nil else { return }
        if let command {
            try executeStandardOutputActions([controlToken("begingroup")])
            try installLivePageOverride(command, outputDepth: context.outputGroupDepth)
        }
        let duplex = sameMeaning(controlToken("if@twoside"), controlToken("iftrue"))
        guard !hasSeparateRunningFoot(duplex: duplex) else {
            throw fail("A separate footer was added to a header-only page style")
        }
        if case .program(let id) = transition.headOnlyStyle {
            // The journal adapter packs the program saved at selection.
            // A later field assignment would leave that program stale.
            guard classHeadPrograms.indices.contains(id) else { throw fail("Missing saved running head") }
            let selected = classHeadPrograms[id]
            guard standardOutputMacroSymbols(getMeaning(controlToken("@oddhead"))) == selected.0.map(\.symbol),
                  !duplex || standardOutputMacroSymbols(getMeaning(controlToken("@evenhead"))) == selected.1.map(\.symbol) else {
                throw fail("A saved running head changed before shipout")
            }
        } else if let reason = compactHeadingsError(duplex: duplex) { throw BarenError(reason) }
        if command != nil { try executeStandardOutputActions([controlToken("endgroup")]) }
    }

    private func compactHeadingsError(duplex: Bool) -> String? {
        var heads = [("@oddhead", ["slshape","rightmark","hfil","thepage"])]
        if duplex { heads.append(("@evenhead", ["thepage","hfil","slshape","leftmark"])) }
        for (name, expected) in heads {
            guard let body = standardOutputMacroSymbols(getMeaning(controlToken(name))) else {
                return String(describing: fail("Unsupported running head: " + name))
            }
            let content = body.filter { ![1, 2, 10].contains($0.category ?? -1) }
            guard content.map({ $0.name ?? "" }) == expected else {
                return String(describing: fail("Unsupported running head template: " + name))
            }
        }
        return nil
    }

    // A class may spell decimal numbering as the primitive \the applied
    // directly to count zero. Preserve diagnostics for all other expansions.
    static func updateDefinedPageFormat(in state: inout TeXState, changed: TeXSymbol) {
        let target = TeXSymbol.control("thepage")
        guard case .macro(let macro)? = state.definitions[target],
              macro.prefix.isEmpty, macro.delimiters.isEmpty,
              macro.body.map(\.symbol) == [.control("the"), .control("c@page")] else {
            if changed == target { state.pageFormat = nil }
            return
        }
        if state.definitions[.control("the")] == nil,
           case .countRegister(0)? = state.definitions[.control("c@page")] {
            state.pageFormat = .arabic
        } else {
            state.pageFormat = nil
        }
    }

    func installNumberFormat(_ format: PageNumberFormat) {
        let tokens: [TeXToken]
        if format == .gobble { tokens = [] }
        else {
            tokens = [controlToken(format.rawValue), TeXToken(symbol: .character("{",1), point: point)]
                + symbolList("page",point)
                + [TeXToken(symbol: .character("}",2), point: point)]
        }
        setTokenMacro("thepage", tokens, global: true)
        state.pageFormat = format
        for i in saved.indices { saved[i].pageFormat = format }
        emit(.pageNumberFormat(format))
    }

    func selectPageNumberFormat() throws {
        guard pageProfileActive else { throw fail("Page numbering requires a document class") }
        let name = try textArg()
        guard let format = PageNumberFormat(rawValue: name) else { throw fail("Unsupported page numbering: " + name) }
        installNumberFormat(format)
        try writeCount(0, value: 1, global: true)
    }

}
