// A selected native page becomes real TeX box255 before its custom output
// token list runs. Physical pages are only those explicitly shipped by it.
extension EngineJob {
    func applyNativeCustomOutput(_ column: NativeColumnMaterial) throws -> NativeCustomOutput {
        let source = state.customOutputAt ?? point
        guard column.unsupportedReasons.isEmpty else {
            throw fail("Incomplete native column material: " + column.unsupportedReasons.joined(separator: "; "), at: source)
        }
        guard !isRunningNativeCustomOutput, !isMeasuringNativeColumn,
              !isPackingStandardOutputLayer, !isApplyingPageCounterActions,
              explicitOutput.activeDimensions == nil, !explicitOutput.hasPending,
              standardOutputDimensions == nil, !inMathMode,
              pending.isEmpty, verticalBoxLevels.isEmpty, !inTwoColumns,
              state.globalDefinitions == 0, saved.count < 512 else {
            throw fail("Nested or pending material in a custom native output handoff is unsupported", at: source)
        }
        guard explicitOutput.deadCycles < state.maxDeadCycles else {
            throw fail("Output loop: " + String(explicitOutput.deadCycles) + " consecutive dead cycles", at: source)
        }
        guard state.boxes[255] == nil else { throw fail("Output box 255 is not void before page output", at: source) }
        guard let program = state.tokenLists[Self.outputRegister], program.first?.symbol.category == 1 else {
            throw fail("A custom output routine must contain a balanced group", at: source)
        }
        for id in Set(column.deferredOperations) {
            guard io.pending[id] != nil || io.storedWrites[id] != nil else {
                throw fail("Missing native column stream operation", at: source)
            }
        }
        let inText = column.inTextFloatRegisters
        let release = try expectedInTextRelease(inText)
        let oldLayout = pageProbe
        let oldIndex = pageProbeIndex
        let firstEvent = events.count
        let oldGeometry = explicitGeometry
        let oldSpanningDirty = spanningSettingsDirty
        let oldState = state
        let oldHyphenCharacters = fontHyphenCharacters
        let oldMarks = activeOutputMarks
        let scopeDepth = saved.count
        pageProbe = column.measurementLayout
        pageProbeIndex = firstEvent
        nativeCustomStandardOutput = column.standardFrameLayout.map {
            NativeCustomStandardOutputContext(frame: $0, state: oldState)
        }
        isRunningNativeCustomOutput = true
        defer {
            events.removeSubrange(firstEvent..<events.count)
            pageProbe = oldLayout
            pageProbeIndex = oldIndex
            explicitGeometry = oldGeometry
            spanningSettingsDirty = oldSpanningDirty
            activeOutputMarks = oldMarks
            explicitOutput.activeDimensions = nil
            explicitOutput.tracksListTail = false
            explicitOutput.lastExamined = ExplicitOutputListTail()
            pageDiscardList.removeAll(keepingCapacity: true)
            isRunningNativeCustomOutput = false
            nativeCustomStandardOutput = nil
        }
        // Ownership moves once to box255 and the queued float registers.
        // Copying it creates fresh pending operations at each actual shipout.
        for id in Set(column.deferredOperations) {
            if let operation = io.takePending(id) { io.storedWrites[id] = operation }
        }
        var measurement = pageProbe!
        func emptyWrite() throws -> PackedVerticalNode {
            let id = try self.queueOperation(.init(operation: .write(-1, []), point: source), stored: true)
            return .deferredIO(id, savesPosition: false, source)
        }
        let nodes = try column.install(in: &measurement, allocateID: allocateBoxID,
                                       packFloat: packNativeFloatBox, emptyWrite: emptyWrite)
        try beginWaitingColumn(column, in: &measurement, emptyWrite: emptyWrite, at: source)
        var floatRegisters: [Int] = []
        if let queues = column.floatQueues {
            nativeCustomStandardOutput?.acceptsFloatPages = true
            let boxes: [StoredHorizontalBox]
            if let selection = customClearPageSelection, selection.active {
                guard selection.selected, column.outputPenalty == -10_001,
                      queues.inPlacementOrder.map(\.register.number) == selection.items.map(\.register.number) else {
                    throw fail("The waiting registers do not match the selected clear-page queue", at: source)
                }
                try validateCustomWaitingQueues(selection, beforeSelection: false, at: source)
                boxes = selection.boxes
                floatRegisters = selection.items.map(\.register.number)
            } else {
                boxes = try column.installFloats(queues.inPlacementOrder, in: &measurement, allocateID: allocateBoxID,
                                                 packFloat: packNativeFloatBox, emptyWrite: emptyWrite)
                floatRegisters = try exposeDeferredFloats(queues, boxes: boxes)
            }
            let packed = try boxes.flatMap { try measurement.nativeColumnDestinations(in: $0) }
            guard packed == column.destinations else {
                throw fail("The deferred float destinations do not match the packed boxes", at: source)
            }
            // Withhold each source definition once, not again on every
            // physical page when the selection loop splits a queue.
            withholdColumnDestinations(column.destinations)
        }
        pageProbe = measurement
        let original = try packVerticalNodes(nodes, to: .to(column.goal), maxDepth: column.maximumDepth, at: source)
        if column.floatQueues == nil {
            guard let probe = pageProbe, try probe.nativeColumnDestinations(in: original) == column.destinations else {
                throw fail("The selected column's destinations do not match the packed box", at: source)
            }
            withholdColumnDestinations(column.destinations)
        }
        storeBox(original, in: 255, global: true)
        explicitOutput.activeDimensions = column.entry.dimensions
        explicitOutput.marks = column.entry.marks
        activeOutputMarks = column.entry.marks
        explicitOutput.deadCycles += 1
        try writeIntegerParameter("outputpenalty", column.entry.penalty, global: true)
        try push(program)
        let returned = try packVerticalBox(.output)
        try advanceNativeCustomOutputProbe()
        guard state.boxes[255] == nil else {
            throw fail("Output routine did not use all of box 255", at: source)
        }
        if !floatRegisters.isEmpty {
            guard ["@deferlist", "@toplist", "@botlist"].allSatisfy({ sameMeaning(controlToken($0), controlToken("@empty")) }),
                  floatRegisters.allSatisfy({ state.boxes[$0] == nil }),
                  nativeCustomStandardOutput?.used == true else {
                throw fail("Deferred floats were not consumed by the clear-page output routine", at: source)
            }
            if let selection = customClearPageSelection, selection.active {
                try validateReleasedWaitingRegisters(selection, at: source)
                selection.consumed = true
            }
        }
        if !column.waitingFloats.isEmpty {
            guard let selection = customClearPageSelection, selection.checks == 2,
                  nativeCustomStandardOutput?.used == true, returned.verticalList?.isEmpty == true else {
                throw fail("Waiting floats require a complete text column and next-column selection", at: source)
            }
            try validateCustomWaitingQueues(selection, beforeSelection: false, at: source)
            selection.selected = true
        } else if nativeCustomStandardOutput?.enteredColumn == true, column.floatQueues == nil {
            try requireEmptyCustomTextQueues(at: source)
        }
        try checkInTextRelease(release, registers: inText)
        // Later allocations in the document must not invalidate a batch
        // that has already met all of its shipout and release obligations.
        retireReleasedClassFloats()
        try validateWithheldColumnDestinations()
        guard saved.count == scopeDepth, !inMathMode, state.globalDefinitions == 0,
              afterAssignmentToken == nil else {
            throw fail("Unbalanced groups or pending assignment in a custom native output routine", at: source)
        }
        // Nonpainting nodes return ahead of the unprocessed contribution
        // suffix. They must neither create a page nor execute their writes
        // until an actual subsequent physical page ships.
        let returnedList = returned.verticalList ?? []
        let hasReturnedMaterial = returnedList.contains { node in
            switch node {
            case .box, .rule, .glue, .kern, .penalty, .previousDepth, .destination: return true
            default: return false
            }
        }
        let returnedMaterial = try hasReturnedMaterial
            ? prepareReturnedOutputMaterial(returnedList, at: source) : []
        var prefix: [(LayoutMark, SourcePoint)] = []
        for node in hasReturnedMaterial ? [] : returnedList {
            switch node {
            case let .mark(mark, point): prefix.append((.pageMark(.tex(mark)), point))
            case let .deferredIO(id, savesPosition, point):
                let copies = try copyStoredOperations([id], stored: false)
                guard let copy = copies[id] else { throw fail("Missing returned output operation", at: point) }
                prefix.append((savesPosition ? .savePosition(copy) : .write(copy), point))
            case let .color(color, point): prefix.append((.color(color), point))
            case .destination: throw fail("Returning a destination from a custom output routine is unsupported")
            case let .positionedSpecial(value, point): prefix.append((.positionedSpecial(value), point))
            case .pageSpecial(let value): prefix.append((value.mark, value.source))
            case .pgfDeclaration(let special): prefix.append((.pgf(special), special.source))
            default:
                // Returning a box, glue or penalty can reenter output before
                // the suspended paragraph resumes. Do not silently flatten it.
                throw fail("Returned material from a custom native output routine is unsupported", at: source)
            }
        }
        var supportedDimensions: Set<String> = ["vsize", "maxdepth"]
        if try checkClassFloatReturn(returnedList, from: oldState) {
            supportedDimensions.insert("@textfloatsheight")
        }
        if column.floatQueues != nil || nativeCustomStandardOutput?.enteredColumn == true {
            guard !column.waitingFloats.isEmpty || state.dimensions["@colroom"] == state.dimensions["@colht"] else {
                throw fail("The output routine did not restore the column room", at: source)
            }
            // The single-column @opcol program resets these allocation
            // registers globally. They remain live for the next placement.
            supportedDimensions.formUnion(["@colroom", "@toproom", "@botroom", "@mparbottom", "@textfloatsheight"])
        }
        let font = state.font
        let originalFont = oldState.font
        guard state.dimensions.filter({ !supportedDimensions.contains($0.key) })
                == oldState.dimensions.filter({ !supportedDimensions.contains($0.key) }),
              preservesOuterGlues(from: oldState), state.paragraph == oldState.paragraph,
              state.pagePenalties == oldState.pagePenalties,
              state.explicitPDFMedia.width == oldState.explicitPDFMedia.width,
              state.explicitPDFMedia.height == oldState.explicitPDFMedia.height,
              state.raggedBottom == oldState.raggedBottom,
              state.pageStyle == oldState.pageStyle, state.classHeadID == oldState.classHeadID,
              state.plainFolio == oldState.plainFolio, state.pageFormat == oldState.pageFormat,
              state.holdingInserts == oldState.holdingInserts,
              font.isNull == originalFont.isNull, font.face == originalFont.face,
              font.explicitFields == originalFont.explicitFields,
              font.sizeSP == originalFont.sizeSP, font.baselineSP == originalFont.baselineSP,
              font.spreadSP == originalFont.spreadSP, font.selectedRequestSP == originalFont.selectedRequestSP,
              font.declaredSizeSP == originalFont.declaredSizeSP, font.pending == originalFont.pending,
              font.selections == originalFont.selections,
              font.acquisitionAdjustmentPending == originalFont.acquisitionAdjustmentPending,
              font.verifiedTimesSmallCapsShape == originalFont.verifiedTimesSmallCapsShape,
              state.spaceFactorCodes == oldState.spaceFactorCodes,
              fontHyphenCharacters == oldHyphenCharacters else {
            throw fail("Persistent layout changes in a custom native output routine are unsupported", at: source)
        }
        guard var material = pageProbe else { throw fail("Missing custom native output layout", at: source) }
        let contributionSuffix = try hasReturnedMaterial
            ? prepareNativeContributionSuffix(column, in: &material, at: source) : nil
        return NativeCustomOutput(pages: try material.nativeCustomOutputPages(), returnedPrefix: prefix, material: material,
            pageNumber: material.pageNumber, maximumDepth: state.dimensions["maxdepth", default: 0],
            verticalPageSize: state.dimensions["vsize", default: 0], customOutputAt: state.customOutputAt,
            standardFrameLayout: nativeCustomStandardOutput?.used == true ? nativeCustomStandardOutput?.frame : nil,
            returnedMaterial: returnedMaterial, contributionSuffix: contributionSuffix)
    }

    // The suspended paragraph owns named layout parameters and the format's
    // skips through \@dblfpbot (48). A class can also allocate a length to
    // remember a measurement across shipouts. Its live value belongs to the
    // interpreter, just like a private count. Keep the insertion range out
    // of this exception, including any allocation made inside the routine.
    private func preservesOuterGlues(from before: TeXState) -> Bool {
        if state.glues == before.glues { return true }
        let last = min(before.counts[12, default: 0], state.counts[12, default: 0])
        let firstInsert = min(200, before.counts[20, default: 0], state.counts[20, default: 0])
        for key in Set(state.glues.keys).union(before.glues.keys) where state.glues[key] != before.glues[key] {
            guard case .numbered(let n) = key, n > 48, n <= last, n < firstInsert else { return false }
        }
        return true
    }

    func requireEmptyCustomTextQueues(at source: SourcePoint) throws {
        guard try hasKernelMeaning(controlToken("@empty"), named: "@empty"),
              ["@toplist", "@botlist", "@currlist", "@deferlist"].allSatisfy({
                  sameMeaning(controlToken($0), controlToken("@empty"))
              }) else {
            throw fail("A nonempty float queue at a custom text column is unsupported", at: source)
        }
    }

    func advanceNativeCustomOutputProbe() throws {
        flushText()
        while pageProbeIndex < events.count {
            let event = events[pageProbeIndex]
            switch event {
            case .textBoundary, .completedNaturalBoxPack, .beginBoxMeasurement, .beginPackedParagraph, .beginDiscretionaryList,
                 .dimension, .verticalGlue, .paragraphParameters, .pagePenalties, .fontFace, .fontSelection,
                 .fontHyphenation, .textFontParameter, .spaceFactorCodes, .outputParameter,
                 .pageNumber, .restorePageCounter, .pdfMedia, .directShipout:
                break
            case .hyphenationExceptions, .languageHyphenationExceptions:
                throw fail("Hyphenation table changes in a custom native output routine are unsupported")
            case .thisPageStyle, .namedPageStyleOverride, .onceHeadError, .classRunningHead(_, once: true),
                 .outerFolioPrefix(_, once: true), .plainFooterSize(_, once: true),
                 .plainRunningFont(_, once: true), .plainFolioError(_, once: true):
                // These are global one-shot layout changes even in a
                // measured hbox. They cannot disappear into box capture.
                throw fail("One-shot page style changes inside custom output are unsupported")
            default:
                guard pageProbe?.isMeasuringNativeColumnBox == true else {
                    throw fail("Outer layout material from a custom native output routine is unsupported")
                }
            }
            guard var builder = pageProbe else { throw fail("Missing custom native output layout") }
            pageProbe = nil
            do { try builder.consume(event) }
            catch { pageProbe = builder; throw error }
            pageProbe = builder
            if case .directShipout = event, let page = try builder.nativeCustomOutputPages().last {
                releaseColumnDestinations(on: page)
            }
            pageProbeIndex += 1
            // A write in the first copy must observe the output group's
            // current state before a second shipout or subsequent assignment.
            try applyStandardOutputTransitions(pageProbe!.takeStandardOutputTransitions())
        }
    }
}
