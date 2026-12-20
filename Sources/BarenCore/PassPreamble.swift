// One checkpoint for the lifetime of a multi-pass compilation. It cannot
// be installed in a different document, invocation, engine or Reader layout.
// Only the first pass can save one. Later passes keep their own auxiliary
// input, image validation cache, progress sink, job deadline and pass number.
final class PassPreamble {
    let recording: ProjectInputs
    private let reads: InputDependencies
    private let ownsRecorder: Bool
    var clock: EngineClock?
    private var snapshot: EngineJob?
    private var recorded: RecordedInputs?

    init(_ project: ProjectInputs) {
        // An editor's recorder already spans all passes. Copy its trace
        // at the boundary, so later reads cannot change the prefix.
        if case let .recording(_, observed) = project {
            ownsRecorder = false
            reads = observed
            recording = project
        } else {
            ownsRecorder = true
            reads = InputDependencies()
            recording = .recording(project, reads)
        }
    }

    func capture(_ job: EngineJob) {
        // A recorder created for this checkpoint need not retain the
        // body's images and files. An editor's recorder must stay live.
        defer { if ownsRecorder { reads.invalidate() } }
        guard reads.cacheable, job.canSavePreamble, clock == EngineClock.start() else { return }
        let saved = EngineJob(project: .memory([:]), fontProfile: job.fontProfile,
                              engineProfile: job.engineProfile)
        saved.copyPreamble(from: job)
        recorded = RecordedInputs(reads)
        snapshot = saved
    }

    func restore(_ job: EngineJob) throws -> Bool {
        guard let saved = snapshot, let inputs = recorded, clock == EngineClock.start() else { return false }
        try JobDeadline.check()
        guard !inputs.overlaps(job.io.inherited),
              !job.io.inherited.keys.contains(where: { saved.io.pathSpellings[$0] != nil }),
              try inputs.match(job.project), clock == EngineClock.start() else { return false }
        try JobDeadline.check()
        job.copyPreamble(from: saved)
        return true
    }
}

private extension EngineJob {
    var canSavePreamble: Bool {
        // Only at a top-level interpreter boundary. Never unwind a file,
        // option, group, suspended scan, alignment or output callback here.
        guard preamble, beginningDocument, !document, !documentInitializationStarted, !done,
              !didFinishContents, interaction == nil, saved.isEmpty, groups.isEmpty,
              afterGroupTokens.isEmpty, afterAssignmentToken == nil, assignmentPrefixes.isEmpty,
              !inWriteExpansion, !inMathMode, innerMathList == nil, conditions.isEmpty,
              csNameDepth == 0, restrictedScanDepth == 0, expansionDepth == 0,
              dimensionBranchDepth == nil, integerScanDepth == 0, quantityExpressionDepth == 0,
              state.definitions.pickupProbe == nil, nfssBodyAcquisition == nil,
              loadingFontFamilies.isEmpty, temporaryAlphabetStarts.isEmpty,
              loader.stack.isEmpty, loader.pendingFiles.isEmpty, loader.returningFiles.isEmpty,
              loader.filenameContexts.isEmpty, loader.physicalInputs.isEmpty,
              loader.fileContexts.isEmpty, loader.keyProcessingDepth == 0, keyContexts.isEmpty,
              environmentStack.isEmpty, inputContext.streamDepth == 0,
              frames.count <= 16, frames.first?.reader?.file == io.entry,
              frames.dropFirst().allSatisfy({ $0.reader == nil }),
              frames.allSatisfy({ $0.canResumePreamble }), io.canResumeBeforeOutput else { return false }
        guard !isPackingRunningHead, runningPagePacking == nil, pending.isEmpty,
              primitiveAlignmentEntry == nil, tabularCellDepth == nil, !tabularCellHasMaterial,
              horizontalBoxGroups.isEmpty, verticalBoxLevels.isEmpty, measuredGroups.isEmpty,
              storedBoxGroups.isEmpty, paragraphEntries.isEmpty, packedVerticalAdjustments.isEmpty,
              !explicitOutput.hasPending, !explicitOutput.building, !balancedColumnActive,
              stripHandoff == nil, activeOutputMarks == nil, localShipoutPageDepth == nil,
              standardOutputPageContext == nil, standardOutputDimensions == nil,
              !isApplyingPageCounterActions, !livePageActionPending, !checkingInsertionPlacement,
              !isPackingStandardOutputLayer, !isPackingHyperrefPageAnchor, !isMeasuringNativeColumn,
              !isRunningNativeCustomOutput, !appendingToHeldColumn, nativeCustomStandardOutput == nil,
              customClearPageSelection == nil, shipoutLayers.isEmpty, shipoutBoxes == nil,
              lastColumnShipout == 0, renderedDocument == nil, pageProbe?.canResumePreamble != false,
              !appliedReaderPageFrame, readerDirectShipoutOrigin == nil, manuscriptPaperBeforeReaderFrame == nil,
              pdfImages.count == 0, pdfImages.assets.isEmpty, pdfImages.validatedScanlineBytes == 0,
              savedPosition.xSP == 0, savedPosition.ySP == 0 else { return false }
        // Retain at most one bounded prefix. InputDependencies caps
        // file data separately. Larger jobs use the ordinary interpreter
        // and repeated opens still count against the input budget.
        return events.count <= 4096 &&
            expansion.allocated <= 4_000_000 && outputBytes <= 256 * 1024
    }

    @inline(never)
    func copyPreamble(from source: EngineJob) {
        // The root reader and frames are mutable, including their cursors.
        // They must be copied both on capture and on every restoration.
        frames = source.frames.map { $0.copyPreambleFrame() }
        io.restoreBeforeOutput(from: source.io)
        inputContext = source.inputContext
        point = source.point
        loader = source.loader
        state = source.state
        refs = source.refs
        preamble = source.preamble
        preambleOnly = source.preambleOnly
        beginningDocument = source.beginningDocument
        hookRegistry = source.hookRegistry
        counterChildren = source.counterChildren
        pageChildRegisters = source.pageChildRegisters
        splitMarks = source.splitMarks
        splitDiscardList = source.splitDiscardList
        pageDiscardList = source.pageDiscardList

        // Replayed input must cost the same number of tokens, bytes and
        // steps. Keep poll boundaries and charged materializations intact.
        execution = source.execution
        expansion = source.expansion
        macroBodyCache = source.macroBodyCache
        branchJumps = source.branchJumps
        outputBytes = source.outputBytes
        pendingPoint = source.pendingPoint
        restorePreambleCounters(from: source)
        messages = source.messages
        events = source.events

        fontDeclarations = source.fontDeclarations
        selectedLatinFonts = source.selectedLatinFonts
        nfssFonts = source.nfssFonts
        fontIdentifiers = source.fontIdentifiers
        verifiedUnboundBodyPrimitives = source.verifiedUnboundBodyPrimitives
        fontHyphenCharacters = source.fontHyphenCharacters
        emittedFontHyphenation = source.emittedFontHyphenation
        declaredMathSizes = source.declaredMathSizes
        normalRunningSize = source.normalRunningSize
        normalRunningRequestSP = source.normalRunningRequestSP
        standardOutputFontSnapshot = source.standardOutputFontSnapshot
        normalRunningFrenchSpacing = source.normalRunningFrenchSpacing
        mathFonts = source.mathFonts
        pickupProofs = source.pickupProofs
        lastPickupInputs = source.lastPickupInputs
        mathLastKernSP = source.mathLastKernSP
        mathLastSkip = source.mathLastSkip
        emittedJapaneseParameters = source.emittedJapaneseParameters
        localJapaneseCodes = source.localJapaneseCodes
        fontParameters = source.fontParameters
        fontProtrusionCodes = source.fontProtrusionCodes
        expansionCodes = source.expansionCodes
        expansionFonts = source.expansionFonts
        checkedStockT1Metrics = source.checkedStockT1Metrics
        checkedDistributionT1Metrics = source.checkedDistributionT1Metrics
        firstLaTeXCaseConversionForT1 = source.firstLaTeXCaseConversionForT1
        usedActiveT1ProtrusionEdge = source.usedActiveT1ProtrusionEdge

        pdfLastMatch = source.pdfLastMatch
        pdfResources = source.pdfResources
        pdfCatalogView = source.pdfCatalogView
        pdfDestinationFeatures = source.pdfDestinationFeatures
        pdfGlyphToUnicodeMappings = source.pdfGlyphToUnicodeMappings
        duplicateMathDestinations = source.duplicateMathDestinations
        dviOutput = source.dviOutput
        explicitOutput = source.explicitOutput
        pageProfileActive = source.pageProfileActive
        usesBuiltinDocumentClass = source.usesBuiltinDocumentClass
        classHeadPrograms = source.classHeadPrograms
        liveRunningPageStyleCount = source.liveRunningPageStyleCount
        liveRegularFieldID = source.liveRegularFieldID
        livePageOverrides = source.livePageOverrides
        remainingVerticalLeaderCost = source.remainingVerticalLeaderCost
        nextStoredBoxID = source.nextStoredBoxID
        knownBoxMaterials = source.knownBoxMaterials
        fixedMagnification = source.fixedMagnification
        nextAlignmentIdentifier = source.nextAlignmentIdentifier
        floatConstruction = source.floatConstruction
        classFloats = source.classFloats
        localFloatGlue = source.localFloatGlue
        usesColumnGeometry = source.usesColumnGeometry
        tracksColumnTopGlue = source.tracksColumnTopGlue
        tracksColumnShipouts = source.tracksColumnShipouts
        spanningSettingsDirty = source.spanningSettingsDirty
        localSpanningSettings = source.localSpanningSettings
        tracksFootnoteShipouts = source.tracksFootnoteShipouts
        observesFloatQueues = source.observesFloatQueues
        lastFloatQueues = source.lastFloatQueues
        localPageUpdates = source.localPageUpdates
        localFloatQuotaWrites = source.localFloatQuotaWrites
        localFloatDefaults = source.localFloatDefaults
        pageProbeIndex = source.pageProbeIndex
        if source.hasPageProbe {
            pageProbe = source.pageProbe
            bindPageProbe()
        }
    }
}
