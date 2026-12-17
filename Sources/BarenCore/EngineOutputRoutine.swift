// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
public enum OutputParameterAssignment: Sendable {
    case customRoutine(SourcePoint?)
    case verticalPageSize(Int64)
    case columnHeight(Int64)
    case columnRoom(Int64)
    case synchronizeFloatQuotas
    case remainingFloatCount(FloatQuota, Int64)
    case floatDefaults(top: Int64, bottom: Int64, total: Int64, resetCurrent: Bool)
    case currentPageGoal(Int64)
    case currentPageShrink(Int64, includingContributions: Bool)
    case holdingInserts(Int64)
    case marks(TeXMarkSnapshot)
    case detachedPendingMarks
}

extension EngineJob {
    // The pinned LaTeX format's initial output token list (ltoutput.dtx).
    // REVTeX inspects and copies this before installing its own routine.
    static let formatOutputRoutine: Result<[TeXToken], Error> = Result {
        let source = #"""
        {%
          \let \par \@@par
          \ifnum \outputpenalty<-\@M
            \@specialoutput
          \else
            \@makecol
            \@opcol
            \@startcolumn
            \@whilesw \if@fcolmade \fi
              {%
               \@opcol\@startcolumn}%
          \fi
          \ifnum \outputpenalty>-\@Miv
            \ifdim \@colroom<1.5\baselineskip
              \ifdim \@colroom<\textheight
                \@latex@warning@no@line {Text page \thepage\space
                                       contains only floats}%
                \@emptycol
              \else
                \global \vsize \@colroom
              \fi
            \else
              \global \vsize \@colroom
            \fi
          \else
            \global \vsize \maxdimen
          \fi
        }%
        """#
        var categories = TeXCategories()
        categories["@"] = 11
        let reader = TeXReader(file: "<LaTeX output routine>", text: source)
        var tokens: [TeXToken] = []
        while let token = try reader.next(categories: categories) { tokens.append(token) }
        return tokens
    }
}

// The contribution list is separate from the current page. Unboxing, glue,
// kerns and marks alone do not run TeX's page builder; boxes, penalties and
// paragraph boundaries do. A trailing kern waits until its successor is known.
struct ExplicitOutputListTail {
    var glue: TeXGlue?
    var kern: Int64 = 0
    var penalty: Int64 = 0

    init(_ node: PackedVerticalNode? = nil) {
        switch node {
        case .glue(let value, _)?: glue = value
        case .kern(let value)?: kern = value
        case .penalty(let value)?: penalty = value
        default: break
        }
    }
}

struct ExplicitOutputState {
    var packingDirectShipoutBox = false
    var contributions: [PackedVerticalNode] = []
    var page: [PackedVerticalNode] = []
    var hasBox = false
    var goal: Int64 = 0
    var maxDepth: Int64 = 0
    var total: Int64 = 0
    var depth: Int64 = 0
    var flex = PageFlex()
    var bestBreak: (index: Int, cost: Int64)?
    // A native handoff reconstructs earlier break costs using the final
    // goal and the original node glue. A later goal change or a prior
    // override of the page shrink can make that reconstruction lossy.
    var shrinkOverridden = false
    var hasUnreplayableBreak = false
    var deadCycles: Int64 = 0
    var activeDimensions: StandardOutputDimensions?
    var marks = TeXMarkSnapshot()
    var building = false
    var clearingEmptyPage = false
    // A native page can hand its genuinely empty clear-page tail to this
    // builder without redefining the document's output token register.
    var capturesNativeEmptyPage = false
    // TeX updates last_glue/last_kern/last_penalty before processing a node,
    // including a discarded leading node or a kern whose successor is absent.
    var tracksListTail = false
    var lastExamined = ExplicitOutputListTail()
    var hasPending: Bool { !contributions.isEmpty || !page.isEmpty }
}

struct ExplicitPageHandoff {
    var page: [PackedVerticalNode]
    var contributions: [PackedVerticalNode]
    var previousDepth: Int64
    var topSkip: TeXGlue
    var goal: Int64
    var shrink: Int64
    var maxDepth: Int64
}

struct StandardOutputDimensions {
    var goal: Int64
    var total: Int64
    var shrink: Int64 = 0
}

struct StandardOutputEntry {
    var number: Int64
    var marks: TeXMarkSnapshot
    var firstColumn: Bool
    var penalty: Int64
    var dimensions: StandardOutputDimensions
    var hasFloatingMaterial = false
    var hasLiveColumnFields = false
}

// An entry callback or live paired columns keep assignments across @makecol,
// running material and the subsequent page-counter reset. The common path
// without a pending token does not allocate another saved state.
struct StandardOutputEntryScope {
    var depth: Int
    var eventStart: Int
    var oldPage: Int64?
    var oldMarks: TeXMarkSnapshot?
    var oldDimensions: StandardOutputDimensions?
}

struct StandardOutputTransition {
    var penalty: Int64?
    var ships: Bool
    var writes: [ShippedTeXOperation]
    var columnDimensions: (height: Int64, room: Int64)? = nil
    var floatQuotas: FloatQuotas? = nil
    var verticalSizeOverride: Int64? = nil
    var clearsHeadingNoBreak = false
    var pageCounterStep: (number: Int64, marks: TeXMarkSnapshot, firstColumn: Bool)? = nil
    var pageDimensions: StandardOutputDimensions? = nil
    var isFirstPhysicalPage = false
    var physicalPageIndex: Int? = nil
    // The actual rendered style, after thispagestyle and folio overrides.
    var standardFontLocalHookStyle: PageStyle? = nil
    // Paragraph-state callbacks preserve an already selected page color;
    // omitting font hooks still needs the stricter color-free condition above.
    var standardParagraphResetStyle: PageStyle? = nil
    // Only a regular empty style reads the document's current fields.
    // Inserted blank versos and one-page overrides have their own program.
    var usesLiveEmptyFields = false
    enum HeadOnlyStyle { case compact, program(Int) }
    var headOnlyStyle: HeadOnlyStyle? = nil
    var runningFieldReset: RunningFieldReset? = nil
    var runningParagraphTarget: RunningParagraphProgram? = nil
    var styleOverride: (style: PageStyle, command: String, resetsTopSkip: Bool)? = nil
    var overrideFolioSize: Int64? = nil
    var directShipout = false
}

extension EngineJob {
    func synchronizeOutputParameters() throws {
        if pageProfileActive, explicitOutput.activeDimensions == nil, io.shippingPage == nil {
            try advanceLayoutProbe()
        }
    }

    func applyStandardOutputTransitions(_ transitions: [StandardOutputTransition]) throws {
        for transition in transitions {
            let oldDimensions = standardOutputDimensions
            if let dimensions = transition.pageDimensions { standardOutputDimensions = dimensions }
            defer { standardOutputDimensions = oldDimensions }
            if let penalty = transition.penalty {
                guard explicitOutput.deadCycles < state.maxDeadCycles else {
                    throw fail("Output loop: " + String(explicitOutput.deadCycles) + " consecutive dead cycles")
                }
                explicitOutput.deadCycles += 1
                state.outputPenalty = penalty
                for index in saved.indices { saved[index].outputPenalty = penalty }
            }
            if transition.ships {
                if let step = transition.pageCounterStep, tracksColumnShipouts {
                    assign(.control("if@firstcolumn"), .alias(.control(step.firstColumn ? "iftrue" : "iffalse")), global: true)
                }
                if transition.directShipout {
                    defer { explicitOutput.deadCycles = 0 }
                    try applyShippedIO(transition.writes)
                } else if livePageActionPending {
                    livePageActionPending = false
                    try runStandardOutputPage(transition, expandedAction: true)
                    if let step = transition.pageCounterStep { io.shippingPage = step.number + 1 }
                } else { try runStandardOutputPage(transition) }
                if afterAssignmentToken != nil {
                    throw fail("Pending afterassignment during standard page output is unsupported")
                }
            }
            // The kernel assigns vsize after @opcol has expanded delayed
            // writes, and also after a float-only output cycle. Keep the
            // column values at that point instead of reading a later page.
            if transition.clearsHeadingNoBreak {
                guard try hasKernelMeaning(controlToken("@nobreakfalse"), named: "@nobreakfalse") else {
                    throw fail("A redefined @nobreakfalse during here-float placement is unsupported")
                }
                // @nobreakfalse is global, but the associated everypar
                // assignment belongs to the short-lived output group.
                assign(.control("if@nobreak"), .alias(.control("iffalse")), global: true)
            }
            if let quotas = transition.floatQuotas { publishFloatQuotas(quotas) }
            if let dimensions = transition.columnDimensions {
                updateOutputColumnDimensions(dimensions, verticalSize: transition.verticalSizeOverride)
            }
            if transition.penalty != nil || (transition.ships && !transition.directShipout) {
                // Standard output closes an output group too. Discards from
                // an earlier explicit list must not survive that page into a
                // later custom routine. Merely switching output tokens does
                // not clear the list; processing the output cycle does.
                pageDiscardList.removeAll(keepingCapacity: true)
            }
        }
    }

    func validateFirstPhysicalShipoutHook() throws {
        guard !firstPhysicalShipoutHookChecked else { return }
        let name = "shipout/firstpage"
        let registered = namedHooks[name] ?? DocumentHook()
        guard registered.phase != .completed else { return }
        let reversed = registered.declaredReversed ?? false
        let labels = try orderedLabels(registered.names, for: name, reversed: reversed)
        let contributions = registered.contributions(labels: labels, reversed: reversed) + registered.nextContributions
        dviHeaderFiles = usesHDvipsPackage
            ? try runHDvipsFirstPage(contributions)
            : try standardDVIHeaders(contributions)
        // A normal hook remains available for later manual invocations, but
        // its next-use contributions have been consumed by this invocation.
        namedHooks[name]?.nextContributions.removeAll()
        firstPhysicalShipoutHookChecked = true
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

    func beginStandardOutputEntry(_ entry: StandardOutputEntry) throws -> StandardOutputEntryScope? {
        if entry.penalty == -10_001 { try validateNativeClearPageHelpers() }
        guard state.globalDefinitions == 0 else {
            throw fail("Standard-output entry actions with nonzero globaldefs are unsupported")
        }
        try applyStandardOutputTransitions([StandardOutputTransition(penalty: entry.penalty, ships: false,
            writes: [], pageDimensions: entry.dimensions)])
        let livePair = engineProfile.isJapanese && entry.hasLiveColumnFields
        guard afterAssignmentToken != nil || livePair else { return nil }
        guard afterAssignmentToken == nil || !entry.hasFloatingMaterial else {
            throw fail("Pending afterassignment with floating material is unsupported")
        }
        guard !isApplyingPageCounterActions, saved.count < 512 else {
            throw fail("Recursive or over-nested standard-output entry actions are unsupported")
        }
        let scope = StandardOutputEntryScope(depth: saved.count, eventStart: events.count,
            oldPage: io.shippingPage, oldMarks: activeOutputMarks, oldDimensions: standardOutputDimensions)
        io.shippingPage = entry.number
        activeOutputMarks = entry.marks
        standardOutputDimensions = entry.dimensions
        if tracksColumnShipouts {
            assign(.control("if@firstcolumn"), .alias(.control(entry.firstColumn ? "iftrue" : "iffalse")), global: true)
        }
        beginGroup(.output, semi: false)
        isApplyingPageCounterActions = true
        defer { isApplyingPageCounterActions = false }
        do {
            // This is the first actual assignment in the pinned output list.
            // Executing it consumes afterassignment through the ordinary
            // primitive path, before maxdepth is restored or c@page advances.
            let program = [controlToken("let"), controlToken("par"), controlToken("@@par")]
            var checkedEvents = scope.eventStart
            try scanArgument(program) {
                while let token = try nextExpanded(ordinaryExecution: true) {
                    // The output routine starts in internal vertical mode;
                    // ordinary spaces do not start a paragraph there.
                    if token.symbol.category == 10 { continue }
                    try execute(token)
                    for event in events[checkedEvents...] {
                        if consumeNonpaintingBoxPack(event) { continue }
                        if case .textBoundary = event { continue }
                        throw fail("Layout or delayed I/O in standard-output entry actions is unsupported")
                    }
                    checkedEvents = events.count
                    if !pending.isEmpty { throw fail("Text in standard-output entry actions is unsupported") }
                }
            }
            guard saved.count == scope.depth + 1, groups.last?.kind == .output else {
                throw fail("Unbalanced standard-output entry action group")
            }
            guard state.globalDefinitions == 0 else {
                // Changing globaldefs here alters the scope of the kernel's
                // remaining global assignments, including maxdepth and page.
                throw fail("Standard-output entry actions with nonzero globaldefs are unsupported")
            }
            guard afterAssignmentToken == nil else {
                // The next kernel assignment sets outputbox from box255.
                // Its box register effects are not modeled by this adapter.
                throw fail("Chained afterassignment during standard page output is unsupported")
            }
            // Entry actions run before the clear-page helpers. Recheck their
            // current meanings rather than trusting the snapshot taken before
            // afterassignment ran: its callback can replace a live helper.
            if entry.penalty == -10_001 { try validateNativeClearPageHelpers() }
        } catch {
            discardStandardOutputEntry(scope)
            throw error
        }
        return scope
    }

    func finishStandardOutputEntry(_ scope: StandardOutputEntryScope) throws {
        guard saved.count == scope.depth + 1, groups.last?.kind == .output else {
            discardStandardOutputEntry(scope)
            throw fail("Unbalanced standard-output entry action group")
        }
        discardStandardOutputEntry(scope)
    }

    func discardStandardOutputEntry(_ scope: StandardOutputEntryScope) {
        // TeX discards aftergroup tokens attached to the outer output group.
        // Inner groups still execute theirs via the ordinary endGroup path.
        // All supported effects here are state-only; global assignments have
        // already updated saved states and survive this restoration.
        while saved.count > scope.depth {
            state = saved.removeLast()
            _ = groups.popLast()
            afterGroupTokens.removeValue(forKey: saved.count + 1)
        }
        io.shippingPage = scope.oldPage
        activeOutputMarks = scope.oldMarks
        standardOutputDimensions = scope.oldDimensions
        events.removeSubrange(scope.eventStart..<events.count)
    }

    func captureExplicitOutput(_ nodes: [PackedVerticalNode], at source: SourcePoint) throws -> Bool {
        guard state.customOutputAt != nil || explicitOutput.capturesNativeEmptyPage,
              explicitOutput.activeDimensions == nil,
              pageProbe?.canCaptureExplicitOutput == true else { return false }
        guard explicitOutput.contributions.count + explicitOutput.page.count + nodes.count <= 65_536 else {
            throw EngineDiagnostic(point: source, reason: "Custom output contribution limit exceeded")
        }
        if !explicitOutput.hasPending { explicitOutput.marks = pageProbe?.currentTeXMarks ?? TeXMarkSnapshot() }
        let earlier = pageProbe?.takeExplicitOutputMarks() ?? []
        if !earlier.isEmpty {
            explicitOutput.contributions += earlier.map { .mark($0, source) }
            emit(.outputParameter(.detachedPendingMarks, global: false))
        }
        explicitOutput.contributions += nodes
        if !explicitOutput.contributions.isEmpty { explicitOutput.tracksListTail = true }
        return true
    }

    func captureExplicitOutputBox(_ box: StoredHorizontalBox, at source: SourcePoint) throws -> Bool {
        guard state.customOutputAt != nil, explicitOutput.activeDimensions == nil,
              !scanningInternalVerticalList, !inRestrictedHorizontalBox else { return false }
        try advanceLayoutProbe()
        guard pageProbe?.canCaptureExplicitOutput == true,
              let previousDepth = pageProbe?.currentPreviousDepth else { return false }
        // box_end appends interline glue and the complete child before it
        // runs build_page. In contrast, unvbox splices existing nodes and
        // does not alter the enclosing vertical list's previous depth.
        var nodes: [PackedVerticalNode] = []
        if previousDepth > -1000 * 65536 {
            let baseline = glue(.parameter("baselineskip"))
            let gap = baseline.widthSP - previousDepth - box.height
            let spacing = gap < state.dimensions["lineskiplimit", default: 0]
                ? glue(.parameter("lineskip"))
                : TeXGlue(widthSP: gap, stretch: baseline.stretch, shrink: baseline.shrink)
            nodes.append(.glue(spacing))
        }
        nodes.append(.box(box))
        guard try captureExplicitOutput(nodes, at: source) else { return false }
        emit(.setPreviousDepth(box.depth, source))
        _ = try buildExplicitOutput(at: source)
        return true
    }

    func takeExplicitPageForLayout(paragraphFailure: EngineDiagnostic? = nil) throws -> ExplicitPageHandoff {
        try advanceLayoutProbe()
        // Replay the page with its captured parameters, then restore the
        // currently assigned ones. Changing topskip/vsize/maxdepth after the
        // first box must not alter the page already under construction.
        guard explicitOutput.activeDimensions == nil, !inRestrictedHorizontalBox,
              !scanningInternalVerticalList,
              explicitOutput.hasBox,
              pageProbe?.canCaptureExplicitOutput == true,
              let previousDepth = pageProbe?.currentPreviousDepth,
              let firstIndex = explicitOutput.page.firstIndex(where: { if case .box = $0 { return true }; return false }),
              firstIndex > 0,
              case .glue(let top, nil) = explicitOutput.page[firstIndex - 1],
              case .box(let first) = explicitOutput.page[firstIndex] else {
            throw paragraphFailure ?? fail("Restoring standard output with a pending custom page is unsupported")
        }
        for node in explicitOutput.page.prefix(firstIndex - 1) {
            switch node {
            case .mark, .deferredIO, .color, .positionedSpecial, .pageSpecial, .pgfDeclaration: break
            default: throw paragraphFailure ?? fail("Restoring standard output with an unsupported custom-page prefix")
            }
        }
        // Glue/kerns/whatsits use the existing native pending-material
        // path. A still-unprocessed box list has different build_page timing.
        for node in explicitOutput.contributions {
            switch node {
            case .glue, .kern, .mark, .deferredIO, .color, .positionedSpecial, .pageSpecial, .pgfDeclaration: break
            default: throw fail("Restoring standard output with unprocessed custom page boxes is unsupported")
            }
        }
        var page = explicitOutput.page
        page.remove(at: firstIndex - 1)
        let result = ExplicitPageHandoff(page: page,
            contributions: explicitOutput.contributions, previousDepth: previousDepth,
            topSkip: TeXGlue(widthSP: first.height + top.widthSP, stretch: top.stretch, shrink: top.shrink),
            goal: explicitOutput.goal, shrink: explicitOutput.flex.shrink, maxDepth: explicitOutput.maxDepth)
        explicitOutput.page.removeAll(keepingCapacity: true)
        explicitOutput.contributions.removeAll(keepingCapacity: true)
        explicitOutput.hasBox = false
        explicitOutput.total = 0
        explicitOutput.depth = 0
        explicitOutput.flex = PageFlex()
        explicitOutput.bestBreak = nil
        explicitOutput.shrinkOverridden = false
        explicitOutput.hasUnreplayableBreak = false
        explicitOutput.tracksListTail = false
        explicitOutput.lastExamined = ExplicitOutputListTail()
        return result
    }

    func appendResumedExplicitPage(_ handoff: ExplicitPageHandoff, at source: SourcePoint) throws {
        emit(.outputParameter(.verticalPageSize(handoff.goal), global: false))
        emit(.dimension("maxdepth", handoff.maxDepth))
        emit(.verticalGlue("topskip", handoff.topSkip))
        // The callback can still be installed. Its boxes are already part
        // of the page; replaying must not feed them back into capture.
        try appendUnboxedVerticalNodes(handoff.page, restoringPreviousDepth: handoff.previousDepth,
                                       at: source, captureOutput: false)
        emit(.outputParameter(.currentPageShrink(handoff.shrink, includingContributions: true), global: true))
        emit(.outputParameter(.verticalPageSize(state.dimensions["vsize", default: 0]), global: false))
        emit(.dimension("maxdepth", state.dimensions["maxdepth", default: 0]))
        emit(.verticalGlue("topskip", glue(.parameter("topskip"))))
        try appendUnboxedVerticalNodes(handoff.contributions, restoringPreviousDepth: handoff.previousDepth, at: source)
    }

    var explicitOutputListTail: ExplicitOutputListTail? {
        guard explicitOutput.tracksListTail, explicitOutput.activeDimensions == nil,
              !inMathMode, !scanningInternalVerticalList, !inRestrictedHorizontalBox,
              pageProbe?.currentPreviousDepth != nil else { return nil }
        // scan_something_internal uses the current contribution tail when it
        // exists. Only an empty contribution list reads the builder's cache.
        if let node = explicitOutput.contributions.last { return ExplicitOutputListTail(node) }
        return explicitOutput.lastExamined
    }

    func restoreExplicitOutputTailToStandardLayout() {
        guard explicitOutput.tracksListTail, !explicitOutput.hasPending,
              explicitOutput.activeDimensions == nil else { return }
        // The ordinary layout already owns subsequent vertical list changes.
        // Seed its lastskip before relinquishing this builder's cache; merely
        // forgetting the cache would lose a discarded trailing glue.
        pageProbe?.restoreExplicitOutputLastSkip(explicitOutput.lastExamined.glue)
        explicitOutput.tracksListTail = false
        explicitOutput.lastExamined = ExplicitOutputListTail()
    }

    func queueExplicitOutputNode(_ node: PackedVerticalNode, at source: SourcePoint) throws -> Bool {
        // Capture before the first box even when saving is currently off.
        // TeX reads savingvdiscards when the page builder processes the node,
        // so an intervening assignment can change whether it is retained.
        if !explicitOutput.hasPending && !explicitOutput.tracksListTail,
           state.customOutputAt != nil,
           explicitOutput.activeDimensions == nil, !scanningInternalVerticalList, !inRestrictedHorizontalBox {
            try advanceLayoutProbe()
            if pageProbe?.canCaptureExplicitOutput == true {
                return try captureExplicitOutput([node], at: source)
            }
        }
        guard (explicitOutput.hasPending || (explicitOutput.tracksListTail && state.customOutputAt != nil)), explicitOutput.activeDimensions == nil,
              !scanningInternalVerticalList, !inRestrictedHorizontalBox else { return false }
        // A completed custom page may be followed by \noindent or
        // \leavevmode before its first character. Those mode events must be
        // applied before deciding where a kern belongs.
        try advanceLayoutProbe()
        guard pageProbe?.currentPreviousDepth != nil else { return false }
        guard explicitOutput.contributions.count + explicitOutput.page.count < 65_536 else {
            throw EngineDiagnostic(point: source, reason: "Custom output contribution limit exceeded")
        }
        explicitOutput.contributions.append(node)
        return true
    }

    func rejectPendingOutputMutation(at source: SourcePoint) throws {
        if explicitOutput.hasPending, explicitOutput.activeDimensions == nil,
           !scanningInternalVerticalList, !inRestrictedHorizontalBox {
            throw EngineDiagnostic(point: source, reason: "Removing pending custom output nodes is unsupported")
        }
    }

    func buildExplicitOutput(at source: SourcePoint, adding node: PackedVerticalNode? = nil) throws -> Bool {
        if let node, !explicitOutput.hasPending && !explicitOutput.tracksListTail,
           state.customOutputAt != nil,
           explicitOutput.activeDimensions == nil, !scanningInternalVerticalList, !inRestrictedHorizontalBox {
            try advanceLayoutProbe()
            if pageProbe?.canCaptureExplicitOutput == true {
                _ = try captureExplicitOutput([node], at: source)
                return try buildExplicitOutput(at: source)
            }
        }
        guard (explicitOutput.hasPending || (explicitOutput.tracksListTail && state.customOutputAt != nil && node != nil)), explicitOutput.activeDimensions == nil,
              !scanningInternalVerticalList, !inRestrictedHorizontalBox else { return false }
        guard state.customOutputAt != nil || explicitOutput.capturesNativeEmptyPage else {
            throw EngineDiagnostic(point: source, reason: "Restoring standard output with a pending custom page is unsupported")
        }
        if node != nil {
            // A penalty in an ordinary horizontal paragraph belongs to that
            // paragraph, even if the preceding custom page left a tail cache.
            try advanceLayoutProbe()
            guard pageProbe?.currentPreviousDepth != nil else { return false }
        }
        guard !explicitOutput.building else { return false }
        explicitOutput.building = true
        defer { explicitOutput.building = false }
        var work = explicitOutput.contributions
        explicitOutput.contributions = []
        if let node { work.append(node) }
        guard work.count + explicitOutput.page.count <= 65_536 else { throw fail("Custom output contribution limit exceeded") }
        // The next contribution is at the array's end. Consuming a node and
        // prepending a returned list do not shift the unprocessed suffix, and
        // consumed nodes no longer count toward the live material limit.
        work.reverse()
        while let item = work.popLast() {
            try spend()
            explicitOutput.lastExamined = ExplicitOutputListTail(item)
            var returned: [PackedVerticalNode]?
            switch item {
            case .box(let box):
                if !explicitOutput.hasBox {
                    let skip = beginExplicitOutputPage(firstHeight: box.height)
                    guard work.count + explicitOutput.page.count + 2 <= 65_536 else { throw fail("Custom output contribution limit exceeded") }
                    // topskip is a real glue node ahead of the first box. A
                    // preceding mark can make it a legal breakpoint.
                    work.append(item)
                    work.append(.glue(skip))
                    continue
                }
                explicitOutput.total += explicitOutput.depth + box.height
                explicitOutput.depth = box.depth
                clampExplicitOutputDepth()
                explicitOutput.page.append(item)
            case let .rule(_, height, depth, _):
                // Width is resolved by vpack only after the page cut.
                if !explicitOutput.hasBox {
                    let skip = beginExplicitOutputPage(firstHeight: height)
                    guard work.count + explicitOutput.page.count + 2 <= 65_536 else { throw fail("Custom output contribution limit exceeded") }
                    work.append(item)
                    work.append(.glue(skip))
                    continue
                }
                explicitOutput.total += explicitOutput.depth + height
                explicitOutput.depth = depth
                clampExplicitOutputDepth()
                explicitOutput.page.append(item)
            case .glue(let glue, _):
                if explicitOutput.hasBox {
                    if explicitOutputPrecedesBreak {
                        returned = try considerExplicitOutputBreak(penalty: 0, current: item, at: source)
                    }
                    if returned == nil {
                        try explicitOutput.flex.add(glue)
                        explicitOutput.total += explicitOutput.depth + glue.widthSP
                        explicitOutput.depth = 0
                        explicitOutput.page.append(item)
                    }
                } else {
                    try savePageDiscard(item)
                }
            case .kern(let value):
                if explicitOutput.hasBox {
                    if work.isEmpty {
                        // build_page cannot decide whether this kern precedes
                        // a legal glue breakpoint until another node arrives.
                        explicitOutput.contributions.append(item)
                        return true
                    }
                    if case .glue? = work.last {
                        returned = try considerExplicitOutputBreak(penalty: 0, current: item, at: source)
                    }
                    if returned == nil {
                        explicitOutput.total += explicitOutput.depth + value
                        explicitOutput.depth = 0
                        explicitOutput.page.append(item)
                    }
                } else {
                    try savePageDiscard(item)
                }
            case .destination:
                throw fail("A destination in a custom output page is unsupported")
            case .mark, .deferredIO, .color, .positionedSpecial, .pageSpecial, .pgfDeclaration:
                explicitOutput.page.append(item)
            case .previousDepth:
                throw EngineDiagnostic(point: source, reason: "Deferred depth changes in custom output pages are unsupported")
            case .penalty(let value):
                guard explicitOutput.hasBox else {
                    try savePageDiscard(item)
                    continue
                }
                returned = try considerExplicitOutputBreak(penalty: value, current: item, at: source)
                if returned == nil { explicitOutput.page.append(item) }
            }
            if let returned {
                guard work.count + explicitOutput.page.count + returned.count <= 65_536 else { throw fail("Custom output contribution limit exceeded") }
                work.append(contentsOf: returned.reversed())
            }
        }
        // A callback may restore the standard output routine and leave
        // declarations ahead of the next page in the returned material.
        if state.customOutputAt == nil { restoreUnboxedPageSpecials() }
        return true
    }

    private func beginExplicitOutputPage(firstHeight: Int64) -> TeXGlue {
        explicitOutput.hasBox = true
        explicitOutput.goal = state.dimensions["vsize", default: 0]
        explicitOutput.maxDepth = state.dimensions["maxdepth", default: 0]
        let requested = glue(.parameter("topskip"))
        let skip = TeXGlue(widthSP: max(0, requested.widthSP - firstHeight),
                          stretch: requested.stretch, shrink: requested.shrink)
        explicitOutput.total = 0
        explicitOutput.depth = 0
        explicitOutput.flex = PageFlex()
        explicitOutput.bestBreak = nil
        explicitOutput.shrinkOverridden = false
        explicitOutput.hasUnreplayableBreak = false
        return skip
    }

    private var explicitOutputPrecedesBreak: Bool {
        switch explicitOutput.page.last {
        case .box?, .rule?, .mark?, .deferredIO?, .color?, .positionedSpecial?, .pageSpecial?, .pgfDeclaration?: return true
        default: return false
        }
    }

    private func considerExplicitOutputBreak(penalty: Int64, current: PackedVerticalNode,
                                            at source: SourcePoint) throws -> [PackedVerticalNode]? {
        guard penalty < PageBreakCost.forbidden else { return nil }
        if explicitOutput.shrinkOverridden { explicitOutput.hasUnreplayableBreak = true }
        let cost = PageBreakCost.score(total: explicitOutput.total, goal: explicitOutput.goal,
                                       flex: explicitOutput.flex, penalty: penalty)
        if cost <= (explicitOutput.bestBreak?.cost ?? PageBreakCost.awful) {
            explicitOutput.bestBreak = (explicitOutput.page.count, cost)
        }
        guard cost == PageBreakCost.awful || penalty <= -PageBreakCost.forbidden,
              let chosen = explicitOutput.bestBreak else { return nil }
        // The current node has not entered the page yet. A better earlier
        // candidate returns its own breakpoint and everything after it to
        // the contribution list, before the still-unexamined input.
        var remainder = Array(explicitOutput.page.dropFirst(chosen.index)) + [current]
        let outputPenalty: Int64
        if case .penalty(let value) = remainder[0] {
            outputPenalty = value
            remainder[0] = .penalty(PageBreakCost.forbidden)
        } else { outputPenalty = PageBreakCost.forbidden }
        explicitOutput.page.removeSubrange(chosen.index...)
        let returned = try runExplicitOutput(penalty: outputPenalty, at: source)
        return returned + remainder
    }

    private func clampExplicitOutputDepth() {
        if explicitOutput.depth > explicitOutput.maxDepth {
            explicitOutput.total += explicitOutput.depth - explicitOutput.maxDepth
            explicitOutput.depth = explicitOutput.maxDepth
        }
    }

    private func runExplicitOutput(penalty: Int64, at source: SourcePoint) throws -> [PackedVerticalNode] {
        try synchronizeOutputParameters()
        guard explicitOutput.deadCycles < state.maxDeadCycles else {
            throw EngineDiagnostic(point: source, reason: "Output loop: " + String(explicitOutput.deadCycles) + " consecutive dead cycles")
        }
        guard state.boxes[255] == nil else { throw fail("Output box 255 is not void before page output") }
        guard let program = state.tokenLists[Self.outputRegister], program.first?.symbol.category == 1 else {
            throw fail("A custom output routine must contain a balanced group")
        }
        let list = explicitOutput.page
        let box = try packVerticalNodes(list, to: .to(explicitOutput.goal), maxDepth: explicitOutput.maxDepth, at: source)
        storeBox(box, in: 255, global: true)
        explicitOutput.marks.advance(list.compactMap { if case .mark(let mark, _) = $0 { return mark }; return nil })
        explicitOutput.activeDimensions = StandardOutputDimensions(goal: explicitOutput.goal,
            total: explicitOutput.total, shrink: explicitOutput.flex.shrink)
        let previousMarks = activeOutputMarks
        activeOutputMarks = explicitOutput.marks
        explicitOutput.page.removeAll(keepingCapacity: true)
        explicitOutput.hasBox = false
        explicitOutput.total = 0
        explicitOutput.depth = 0
        explicitOutput.flex = PageFlex()
        explicitOutput.bestBreak = nil
        explicitOutput.shrinkOverridden = false
        explicitOutput.hasUnreplayableBreak = false
        explicitOutput.lastExamined = ExplicitOutputListTail()
        explicitOutput.deadCycles += 1
        // fire_up uses geq_word_define, including across a caller's group.
        try writeIntegerParameter("outputpenalty", penalty, global: true)
        defer {
            activeOutputMarks = previousMarks
            explicitOutput.activeDimensions = nil
            // e-TeX frees unused page discards when the output group ends.
            pageDiscardList.removeAll(keepingCapacity: true)
        }
        try push(program)
        let material = try packVerticalBox(.output)
        guard state.boxes[255] == nil else {
            throw EngineDiagnostic(point: source, reason: "Output routine did not use all of box 255")
        }
        emit(.outputParameter(.marks(explicitOutput.marks), global: true))
        return material.verticalList ?? []
    }

    // A list containing only page declarations has no box, top skip or
    // captured page dimensions. Move it back to the ordinary vertical list
    // when the callback changes or clearpage is about to pack its empty box.
    // The declarations may still be discarded by that next output routine.
    func restoreUnboxedPageSpecials() {
        guard explicitOutput.hasPending, !explicitOutput.hasBox,
              explicitOutput.activeDimensions == nil, !explicitOutput.clearingEmptyPage,
              !scanningInternalVerticalList, !inRestrictedHorizontalBox else { return }
        let nodes = explicitOutput.page + explicitOutput.contributions
        guard nodes.allSatisfy({ if case .pageSpecial = $0 { return true }; return false }) else { return }
        explicitOutput.page.removeAll(keepingCapacity: true)
        explicitOutput.contributions.removeAll(keepingCapacity: true)
        explicitOutput.tracksListTail = false
        explicitOutput.lastExamined = ExplicitOutputListTail()
        for case .pageSpecial(let value) in nodes { emit(value.event) }
    }

    func prepareExplicitOutputText(at source: SourcePoint, startingParagraph: Bool = false) throws {
        guard explicitOutput.tracksListTail, explicitOutput.activeDimensions == nil,
              !scanningInternalVerticalList, !inRestrictedHorizontalBox else { return }
        _ = try buildExplicitOutput(at: source)
        // A paragraph must be broken by the native page builder. Transfer
        // an already-built prefix before emitting the indent or everypar.
        // Retain the custom routine for the eventual cut, including copies
        // and discarded pages. A trailing undecided kern is not a built page.
        let unsupported = EngineDiagnostic(point: source, reason: "Paragraphs on a pending custom output page are unsupported")
        if startingParagraph, explicitOutput.hasBox, explicitOutput.contributions.isEmpty,
           !explicitOutput.hasUnreplayableBreak,
           document, pageProfileActive, !usesBuiltinDocumentClass, !inTwoColumns,
           state.customOutputAt != nil, state.savingVDiscards == 0, pageDiscardList.isEmpty,
           !explicitOutput.building, !explicitOutput.clearingEmptyPage,
           !explicitOutput.capturesNativeEmptyPage {
            let prefix = try takeExplicitPageForLayout(paragraphFailure: unsupported)
            try appendResumedExplicitPage(prefix, at: source)
            return
        }
        guard !explicitOutput.hasBox && explicitOutput.contributions.isEmpty else {
            throw unsupported
        }
        // A mark preceding the next box belongs to that next page, even if
        // the forced-output sequence has otherwise emptied its contribution list.
        for node in explicitOutput.page {
            switch node {
            case let .mark(mark, point): emit(.primitiveMark(mark, point))
            case let .color(instruction, point): emit(.colorSpecial(instruction, point))
            case .positionedSpecial(let value, let source): emit(.positionedSpecial(value, source))
            case .pageSpecial(let value): emit(value.event)
            case .pgfDeclaration(let special): emit(.pgfSpecial(special, special.source))
            default: throw fail("Unprocessed custom output material")
            }
        }
        explicitOutput.page.removeAll(keepingCapacity: true)
        explicitOutput.tracksListTail = false
        explicitOutput.lastExamined = ExplicitOutputListTail()
    }
}
