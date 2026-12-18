// A selected native page becomes real TeX box255 before its custom output
// token list runs. Physical pages are only those explicitly shipped by it.
extension EngineJob {
    func applyNativeCustomOutput(_ column: NativeColumnMaterial) throws -> NativeCustomOutput {
        let source = state.customOutputAt ?? state.lineNumberOutputAt ?? point
        guard column.unsupportedReasons.isEmpty else {
            throw fail("Incomplete native column material: " + column.unsupportedReasons.joined(separator: "; "), at: source)
        }
        guard !isRunningNativeCustomOutput, !isMeasuringNativeColumn,
              !isPackingStandardOutputLayer, !isApplyingPageCounterActions,
              explicitOutput.activeDimensions == nil, !explicitOutput.hasPending,
              standardOutputDimensions == nil, !inMathMode,
              pending.isEmpty, verticalBoxLevels.isEmpty, !inTwoColumns || column.heldLineDepth != nil,
              state.globalDefinitions == 0, saved.count < 512 else {
            throw fail("Nested or pending material in a custom native output handoff is unsupported", at: source)
        }
        guard explicitOutput.deadCycles < state.maxDeadCycles else {
            throw fail("Output loop: " + String(explicitOutput.deadCycles) + " consecutive dead cycles", at: source)
        }
        guard state.boxes[255] == nil else { throw fail("Output box 255 is not void before page output", at: source) }
        guard var program = state.tokenLists[Self.outputRegister], program.first?.symbol.category == 1 else {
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
        let oldHyphenation = outputFontHyphenation
        let oldMarks = activeOutputMarks
        let scopeDepth = saved.count
        pageProbe = column.layouts.measurement
        pageProbeIndex = firstEvent
        nativeCustomStandardOutput = column.layouts.standardFrame.map {
            NativeCustomStandardOutputContext(frame: $0.wrappedValue, state: oldState)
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
            appendingToHeldColumn = false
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
        if let depth = column.heldLineDepth {
            guard nodes.isEmpty, column.deferredOperations.isEmpty, column.destinations.isEmpty else {
                throw fail("A held line-number column cannot transfer material twice", at: source)
            }
            program = try lineNumberProgram(program, penalty: column.outputPenalty, depth: depth, at: source)
            appendingToHeldColumn = true
        } else {
            let original = try packVerticalNodes(nodes, to: .to(column.goal), maxDepth: column.maximumDepth, at: source)
            if column.floatQueues == nil {
                guard let probe = pageProbe, try probe.nativeColumnDestinations(in: original) == column.destinations else {
                    throw fail("The selected column's destinations do not match the packed box", at: source)
                }
                withholdColumnDestinations(column.destinations)
            }
            storeBox(original, in: 255, global: true)
        }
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
        // Prepare each returned operation once, preserving its source and ID.
        let returnedList = returned.verticalList ?? []
        if column.heldLineDepth != nil {
            guard state.lineNumberOutputAt == oldState.lineNumberOutputAt,
                  state.customOutputAt == nil, state.holdingInserts == oldState.holdingInserts,
                  state.dimensions["maxdepth"] == oldState.dimensions["maxdepth"],
                  state.dimensions["vsize"] == oldState.dimensions["vsize"] else {
                throw fail("The line-number routine did not return its column unchanged", at: source)
            }
        }
        let prepared = try prepareReturnedOutputMaterial(returnedList, at: source)
        var supportedDimensions: Set<String> = ["vsize", "maxdepth"]
        let followupClear = explicitOutput.followupFloatClear == source
            && column.outputPenalty < -10_000 && nativeCustomStandardOutput?.used == false
            && classFloats == nil
        explicitOutput.followupFloatClear = nil
        let releasingClearedColumn = hasReservedClassColumn && hasClearedFloatLimits(oldState)
        supportedDimensions.formUnion(try checkClassFloatReturn(returnedList, from: oldState))
        if (hasReservedClassColumn || followupClear) && hasClearedFloatLimits(state) {
            supportedDimensions.formUnion(["@toproom", "@botroom", "@dbltoproom", "@fpmin", "@textmin"])
        } else if releasingClearedColumn && !hasReservedClassColumn {
            try checkRestoredClassLimits(from: oldState)
            explicitOutput.followupFloatClear = source
            supportedDimensions.formUnion(["@botroom", "@dbltoproom", "@fpmin"])
        }
        if column.floatQueues != nil || nativeCustomStandardOutput?.enteredColumn == true {
            guard !column.waitingFloats.isEmpty || state.dimensions["@colroom"] == state.dimensions["@colht"] else {
                throw fail("The output routine did not restore the column room", at: source)
            }
            // The single-column @opcol program resets these allocation
            // registers globally. They remain live for the next placement.
            supportedDimensions.formUnion(["@colroom", "@toproom", "@botroom", "@mparbottom", "@textfloatsheight"])
        }
        guard state.dimensions.filter({ !supportedDimensions.contains($0.key) })
                == oldState.dimensions.filter({ !supportedDimensions.contains($0.key) }),
              preservesOuterGlues(from: oldState), state.paragraph == oldState.paragraph,
              state.pagePenalties == oldState.pagePenalties,
              state.explicitPDFMedia.width == oldState.explicitPDFMedia.width,
              state.explicitPDFMedia.height == oldState.explicitPDFMedia.height,
              state.raggedBottom == oldState.raggedBottom,
              state.pageStyle == oldState.pageStyle, state.classHeadID == oldState.classHeadID,
              state.plainFolio == oldState.plainFolio, state.pageFormat == oldState.pageFormat,
              state.font.hasSameNativeOutputState(as: oldState.font),
              state.spaceFactorCodes == oldState.spaceFactorCodes,
              outputFontHyphenation.preserves(oldHyphenation) else {
            throw fail("Persistent layout changes in a custom native output routine are unsupported", at: source)
        }
        guard var material = pageProbe else { throw fail("Missing custom native output layout", at: source) }
        let result = try prepared.finish {
            try prepareNativeContributionSuffix(column, in: &material, at: source)
        }
        return NativeCustomOutput(pages: try material.nativeCustomOutputPages(), returned: result, material: material,
            pageNumber: material.pageNumber, maximumDepth: state.dimensions["maxdepth", default: 0],
            verticalPageSize: state.dimensions["vsize", default: 0],
            holdingInserts: state.holdingInserts, customOutputAt: state.customOutputAt,
            standardFrameLayout: nativeCustomStandardOutput?.used == true ? nativeCustomStandardOutput?.frame : nil)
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
                 .fontHyphenation, .textFontParameter, .spaceFactorCodes, .outputParameter, .floatGlue,
                 .pageNumber, .restorePageCounter, .pdfMedia, .directShipout:
                break
            case .pageNumberFormat:
                // A protected write locally relaxes the page representation
                // and restores it before the deferred write ships. The caller
                // still checks the output group's final format against entry.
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
