#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

public enum TeXEngine {
    package static func evaluate(entry: String, files: [String: String], engineProfile: BarenEngineProfile = .standard) throws -> EngineResult {
        let job = EngineJob(project: try ProjectInputs(files: files), engineProfile: engineProfile, outputProduct: .events)
        return try job.run(entry)
    }

    #if !os(WASI)
    package static func evaluate(entry: String, root: URL, engineProfile: BarenEngineProfile = .standard) throws -> EngineResult {
        let job = EngineJob(project: .directory(root.standardizedFileURL.resolvingSymlinksInPath()),
                            engineProfile: engineProfile, outputProduct: .events)
        return try job.run(entry)
    }
    #endif
}

struct TeXMacro {
    var prefix: [TeXToken]
    // Delimiter following each numbered argument. An empty delimiter takes a
    // single non-space token or one balanced group.
    var delimiters: [[TeXToken]]
    var body: TeXMacroBody {
        didSet {
            isDocumentCommandWrapper = false
            readsReferenceRecord = false
            usesKernelErrorHandler = false
            kernelDisplayOpener = nil
            mathVersionProgram = nil
            appendUnexpandedTokenCount = nil
            literalAppendBodyIsSafe = false
            conditionalEdges = nil
            branchLiterals = nil
            hasLongLiteralBody = false
            groupIndex = nil
            fixedList = nil
            lookahead = nil
        }
    }
    var optionalFirst: [TeXToken]?
    var isLong = false
    var isProtected = false
    var isOuter = false
    var documentArguments: [DocumentArgument]?
    // Mandatory-only wrappers also delegate to a separate " code" command.
    var isDocumentCommandWrapper = false
    // Follows copies of the format's expandable label readers, not their names.
    var readsReferenceRecord = false
    // Only unchanged copies can use the source-aware native error route.
    var usesKernelErrorHandler = false
    // A let copies the format meaning. Replacing the body clears its role.
    enum KernelDisplayOpener { case command, implementation }
    var kernelDisplayOpener: KernelDisplayOpener?
    // Like the other body indexes, this follows value copies and is
    // invalidated when the tokens change. It does not affect meaning.
    var mathVersionProgram: NFSSMathVersion?
    // TeX match tokens retain the character used to declare each parameter.
    // An empty array denotes the usual all-# spelling without allocating it.
    var parameterMarkers: [TeXSymbol] = []
    // Set only by the ordinary-execution append lowering. A value means that
    // literal parameter pairs are already in the form produced by unexpanded.
    // This cache is not part of TeX meaning and follows value/group copies.
    var appendUnexpandedTokenCount: Int?
    // A balanced, parameter-free body can be copied directly into a later
    // literal append definition. This is a value cache, never TeX meaning.
    var literalAppendBodyIsSafe = false
    // The first and last unchanged tokens can bound a conditional scan.
    private(set) var conditionalEdges: ConditionalEdges?
    // Only the fixed body was inspected. Neither a parameter value nor the
    // current meaning of any control sequence is part of this index.
    private(set) var branchLiterals: [Int: Int]?
    private(set) var hasLongLiteralBody = false
    private(set) var groupIndex: MacroGroupIndex?
    private(set) var fixedList: FixedListDelimiters?
    private(set) var lookahead: LookaheadProgram?

    init(prefix: [TeXToken], delimiters: [[TeXToken]], body: [TeXToken], optionalFirst: [TeXToken]?,
         isLong: Bool = false, isProtected: Bool = false, isOuter: Bool = false,
         documentArguments: [DocumentArgument]? = nil, parameterMarkers: [TeXSymbol] = []) {
        self.prefix = prefix
        self.delimiters = delimiters
        self.body = TeXMacroBody(body)
        self.optionalFirst = optionalFirst
        self.isLong = isLong
        self.isProtected = isProtected
        self.isOuter = isOuter
        self.documentArguments = documentArguments
        self.parameterMarkers = parameterMarkers
    }

    mutating func editBody(in job: EngineJob, _ edit: (inout [TeXToken]) -> Void) throws {
        var tokens = try body.tokens(in: job)
        edit(&tokens)
        body = TeXMacroBody(tokens)
    }

    mutating func validateDefinition(in job: EngineJob, indexLiterals: Bool = true) throws {
        let tokens = try body.tokens(in: job)
        let groups = MacroGroupIndex.Builder(count: tokens.count, indexNames: indexLiterals)
        let checked = try job.validateBody(tokens, parameters: delimiters.count,
                                           indexLiterals: indexLiterals, groups: groups)
        branchLiterals = checked.branches
        hasLongLiteralBody = checked.longLiteral
        conditionalEdges = groups?.conditionalEdges()
        groupIndex = groups?.finish()
        fixedList = FixedListDelimiters(tokens)
        lookahead = tokens.count == 20 ? LookaheadProgram(tokens) : nil
    }
}

enum TeXMeaning {
    case textFont(FontInstance)
    case japaneseFont(JapaneseFontSelection)
    case characterConstant(Int)
    case mathCharacterConstant(Int)
    case japaneseCharacterConstant(Int)
    case dimensionRegister(Int)
    case countRegister(Int)
    case skipRegister(Int)
    case muSkipRegister(Int)
    case tokenRegister(Int)
    // Copies of a meaning can share the immutable macro payload. Pattern
    // matching still returns a value, so redefining a copy stays local.
    indirect case macro(TeXMacro)
    case alias(TeXSymbol)
    // A let of a noexpanded control has relax's command, but TeX's
    // no_expand_flag makes this meaning distinct in an ifx comparison.
    case noexpandRelax
    case undefined
}

struct TeXState {
    var xeInputNormalization: Int64 = 0
    var boxes: [Int: StoredHorizontalBox] = [:]
    var counts: [Int: Int64] = [:]
    // Any direct edit invalidates learned boundaries. Only defineSymbol
    // may preserve the stamp after comparing the old and new branch roles.
    var branchMeanings: BranchMeanings?
    // Keep the observer independent of oldValue so a unique table can mutate in place.
    var definitions = TeXDefinitions() {
        didSet { branchMeanings = nil }
    }
    // A lookup of an absent csname creates relax without an explicit TeX
    // assignment. Keep that origin scoped with the corresponding definition.
    var implicitlyCreatedControls: Set<TeXSymbol> = []
    // Only completed native font acquisition may authorize an omitted cache
    // selector during output. Equal user assignments do not retain that origin.
    var nativeNFSSFontCaches: Set<TeXSymbol> = []
    var classOnlyKeys: Set<String> = []
    var keysPassedToPackages: Set<String> = []
    var formatKeys: [String: [String: FormatKey]] = [:]
    var loadKeysByDeclarationModule: [String: Set<String>] = [:]
    var categories = TeXCategories()
    var japaneseHorizontalFont: JapaneseFontSelection?
    var japaneseVerticalFont: JapaneseFontSelection?
    var autoMixedSpacing = false
    var japaneseLatinSpacingCodes: [Int: Int] = [:]
    var japaneseSpacingCodes: [Int: Int] = [:]
    var autoJapaneseSpacing = false
    var japaneseBreakCodes: [Int: JapaneseBreakPenalty] = [:]
    var japaneseWidowPenalty = 0
    var japaneseDigits = UpTeXCharacters.digits
    var clock = EngineClock()
    var pdfCreationTime: PDFCreationTime?
    var explicitPDFMedia = PDFMediaRegisters()
    var pdfIntegerParameters = PDFTeXIntegerParameters()
    var magnification: Int64 = 1000
    var globalDefinitions: Int64 = 0
    var tracingLostChars: Int64 = 2
    var delimiterFactor: Int64 = MathParameters.standard.delimiterFactor
    var font = FontRequest()
    var pageFormat: PageNumberFormat? = .arabic
    var pagePenalties = PagePenalties()
    var paragraph = ParagraphParameters()
    var uppercaseCodes: [Int: Int] = [:]
    var wideCaseCodes = XeTeXCaseOverrides()
    var xeClasses = XeCharacterClasses()
    var xeInterTokens = XeInterCharacterTokens()
    var xeInterTokenState: Int64 = 0
    var japaneseMathFamily = -1
    var mathFamily = -1
    var localMathTextFontZero: FontInstance?
    var mathVersion = "normal"
    var mathCodes: [Int: Int] = [:]
    var delCodes: [Int: Int] = [:]
    var spaceFactorCodes = TeXSpaceFactorCodes()
    var indentAfterHeading = true
    var raggedBottom = false
    var pageStyle: PageStyle = .empty
    var classHeadID: Int?
    var plainFolio: PlainFolio = .normal
    var plainFieldDefinitions: [String: TeXMeaning]?
    var unsupportedHead: String?
    var customOutputAt: SourcePoint?
    var lineNumberOutputAt: SourcePoint?
    var holdingInserts: Int64 = 0
    var savingVDiscards: Int64 = 0
    var outputPenalty: Int64 = 0
    var maxDeadCycles: Int64 = 100
    var endLineCharacter = 13
    var newLineCharacter = 10
    var escapeCharacter = 92
    var interactionMode = 3
    var numberedDimensions: [Int: Int64] = [:]
    var dimensions: [String: Int64] = [:]
    var geometryAssignments: Set<String> = []
    var tokenLists: [Int: [TeXToken]] = [:]
    var glues: [GlueRegister: TeXGlue] = [:]
}

final class EngineJob {
    var interaction: ExpansionInteraction?
    let project: ProjectInputs
    let experimentalLuaChunk: ExperimentalLuaChunk?
    let experimentalLuaFilter: ExperimentalLuaLineFilter?
    // Internal reader opt-in. No public profile enables this route.
    let xeInput: XeTeXInputSession?
    private(set) var xeCharacterFormat: XeCharacterFormat?
    private(set) var controlNames: TeXControlNames
    var usesXeTokens: Bool { controlNames == .xeTeX }
    var xeRun = XeCharacterRun()
    let io = TeXFileState()
    var refs = ReferenceState()
    var fontDeclarations = NFSSFontDeclarations()
    var selectedLatinFonts = NFSSPhysicalSelections()
    var nfssFonts = NFSSFontInventory()
    var fontIdentifiers = FontIdentifiers()
    var pdfLastMatch: [ArraySlice<UInt8>?] = []
    var nfssBodyAcquisition: NFSSBodyAcquisition?
    var verifiedUnboundBodyPrimitives = false
    var fontHyphenCharacters: [FontInstance: Int] = [:]
    var emittedFontHyphenation: [TextFace: Bool] = [:]
    var declaredMathSizes: [Int64: NFSSMathSizes] = [:]
    var loadingFontFamilies: Set<String> = []
    var normalRunningSize: Int64 = 655360
    var normalRunningRequestSP: Int64 = 655360
    var standardOutputFontSnapshot: StandardOutputFontSnapshot?
    var normalRunningFrenchSpacing = false
    var mathFonts = MathFontState()
    var pickupProofs: [TeXSymbol: MathPickupProof] = [:]
    var lastPickupInputs: MathPickupInputs?
    var temporaryAlphabetStarts: [String: Int] = [:]
    var classHeadPrograms: [([TeXToken], [TeXToken])] = []
    var liveRunningPageStyleCount = 0
    // Ordinary fields share a late-bound ID. Indexed journal heads use
    // their own first-page reset and are not interchangeable with this ID.
    var liveRegularFieldID: Int?
    var livePageOverrides: [Int: String] = [:]
    // A document build consumes its finished pages directly. Only an
    // event result needs the helper's returned columns for later replay.
    enum OutputProduct { case events, document }
    let outputProduct: OutputProduct
    var renderedDocument: PageDocument?
    var point = SourcePoint(file: "<input>", line: 1, column: 1)
    var state = TeXState()
    var lastBoxPacking = BoxPackingObservation.known(0) {
        didSet { boxPackingRevision &+= 1 }
    }
    private(set) var boxPackingRevision: UInt64 = 0
    var mathPackingRevision: UInt64?
    var emittedJapaneseParameters: JapaneseSpacingParameters?
    var localJapaneseCodes: [Int: Set<JapaneseCodeIndex>] = [:]
    var saved: [TeXState] = []
    // e-TeX's group type is observable in a macro. Some kernel helpers
    // finish their temporary boxes with a synthetic endgroup token, so keep
    // the terminator separate from the type reported to the document.
    enum GroupKind: Int {
        case simple = 1, hbox = 2, adjustedHBox = 3, vbox = 4, vtop = 5, alignment = 6, noAlign = 7
        case output = 8, math = 9, discretionary = 10, insertion = 11, vcenter = 12, mathChoice = 13, semiSimple = 14, mathShift = 15, mathLeft = 16
    }
    var groups: [(kind: GroupKind, semi: Bool, localEnvironmentName: Bool)] = []

    func beginGroup(_ kind: GroupKind, semi: Bool) {
        saved.append(state)
        if usesXeTokens || state.categories.readsLuaScalars { state.wideCaseCodes.beginScope() }
        if usesXeTokens {
            state.xeClasses.beginScope()
            state.xeInterTokens.beginScope()
        }
        groups.append((kind, semi, false))
    }
    var didFinishContents = false
    var beginningDocument = false
    var passCheckpoint: PassPreamble?
    var definitionFormat: DefinitionFormat?
    var documentInitializationStarted = false
    var frames: [TeXFrame] = []
    var inputContext = TeXInputContext()
    var events: [EngineEvent] = []

    enum PageBreakOrigin: Equatable {
        case standalone
        case clearLead(isDouble: Bool, usesCustomSelection: Bool)
        case columnSwitch(toTwo: Bool)
    }

#if DEBUG
    struct PageBreakEmission: Equatable {
        let eventIndex: Int
        let origin: PageBreakOrigin
    }

    // Opt-in emission trace for tests. Indices describe the array at the
    // time of emission, not its final contents after event truncation.
    var pageBreakEmissions: [PageBreakEmission]?
#endif
    var messages: [String] = []
    var splitMarks = TeXMarkSnapshot()
    // Discard lists belong to the job, not to the save stack. Taking either
    // list consumes it even when the command runs inside a local group.
    var splitDiscardList: [PackedVerticalNode] = []
    var pageDiscardList: [PackedVerticalNode] = []
    var activeOutputMarks: TeXMarkSnapshot?
    private var missingFontWarnings = 0
    private var nullFontEvents = 0
    var inputs: [String] { io.inputs }
    var environmentStack: [(name: String, depth: Int, rebuilt: Bool)] = []
    var loader = LaTeXLoader()
    var keyContexts: [FormatKeyContext] = []
    var restrictedScanDepth = 0
    var assignmentPrefixes: AssignmentPrefixes = []
    // Monotonic for this job. Once an outer meaning has existed, restored or
    // aliased definitions still take the usual check.
    private(set) var hasDefinedOuterMacro = false
    var afterGroupTokens: [Int: [TeXToken]] = [:]
    var afterAssignmentToken: TeXToken?
    var paragraphEntries: [ParagraphEntry] = []
    // Glyph registrations are global to this job, independent of TeX groups
    // and globaldefs. They do not consume the afterassignment token.
    var pdfGlyphToUnicodeMappings: [String: PDFGlyphUnicodeMapping] = [:]
    private(set) var inputBudget = TeXInputBudget()
    enum Branch { case scanning, thenBranch, caseBranch, elseBranch }
    struct ConditionalFrame {
        let type: Int
        var branch = Branch.scanning
    }
    var conditions: [ConditionalFrame] = []
    var csNameDepth = 0
    // A packed running head shares the current meanings, but has no parent
    // output-routine save stack to which persistent effects can be committed.
    var isPackingRunningHead = false
    var runningPagePacking: RunningPagePacking?
    var isPackingRunningPageMaterial: Bool { runningPagePacking != nil }
    var pdfResources = PDFPageResources()
    var pdfImages = PDFImageStore()
    var pdfCatalogView: DocumentView?
    var pdfPageLabels: [PDFPageLabel]?
    var pdfDestinationFeatures: PDFDestinationFeatures = []
    var duplicateMathDestinations = 0
    var preamble = false
    var preambleOnly: [TeXSymbol] = []
    var hookRegistry = HookRegistry()
    var dviOutput = DVIOutputState()
    var document = false
    var floatConstruction = FloatConstruction()
    var classFloats: ClassFloatBatch?
    var localFloatGlue: [Int: Set<Int>] = [:]
    var done = false
    var branchJumps: [BranchAddress: BranchJump] = [:]
    var execution = ExecutionSteps()
    static let cancellationInterval = ExecutionSteps.pollInterval
    static let conditionalNestingLimit = 512
    var expansion = ExpansionBudget()
    var macroBodyCache = MacroBodyCache()
    var outputBytes = 0
    var pending = ""
    var pendingPoint: SourcePoint?
    var expansionDepth = 0
    var inWriteExpansion = false
    var inMathMode = false
    var mathLastKernSP: Int64 = 0
    var mathLastSkip: ScannedMathGlue?
    // A boxed sublist temporarily leaves math mode but inherits the surrounding
    // upTeX math direction. Nil identifies a list outside every formula.
    var innerMathList: Bool?
    var storedBoxGroups: [Int: (register: Int, global: Bool)] = [:]
    var verticalBoxLevels: [InternalVerticalMode] = []
    // Compact tables have their own count, shared across cells. A
    // paragraph-level formula is scanned before layout sees the math
    // shift, so its count starts unset and inherits the paragraph's.
    // A real nested vbox takes precedence over either kind of list.
    var pendingLineCounts: [(level: Int, lines: Int?)] = []
    var pendingLineCountIndex: Int? {
        guard let index = pendingLineCounts.indices.last,
              pendingLineCounts[index].level == verticalBoxLevels.count else { return nil }
        return index
    }
    enum AlignmentEntryLookahead { case fresh, rejected }
    var alignmentEntryLookahead: AlignmentEntryLookahead?
    var remainingVerticalLeaderCost = 65_536
    var packedVerticalAdjustments: [Int: [PackedVerticalNode]] = [:]
    var inRestrictedHorizontalBox: Bool {
        let vertical = verticalBoxLevels.last?.group ?? 0
        return horizontalBoxGroups.keys.contains { $0 > vertical } || measuredGroups.keys.contains { $0 > vertical }
            || groups.dropFirst(vertical).contains { $0.kind == .discretionary }
    }
    var scanningInternalVerticalList: Bool {
        verticalBoxLevels.last?.paragraph == false && !inRestrictedHorizontalBox
    }
    var storesBoxWrites: Bool { !verticalBoxLevels.isEmpty || !storedBoxGroups.isEmpty }
    var nextStoredBoxID = 0
    var knownBoxMaterials: [Int: StoredHorizontalBox] = [:]
    var measuredGroups: [Int: BoxMeasurement] = [:]
    var fixedMagnification: Int64?
    var savedPosition = TeXSavedPosition()
    var quantityExpressionDepth = 0
    var dimensionBranchDepth: Int?
    var integerScanDepth = 0
    var pageProfileActive = false
    var usesBuiltinDocumentClass = false
    var tracksColumnTopGlue = false
    var primitiveAlignmentEntry: PrimitiveAlignmentEntry?
    var nextAlignmentIdentifier: UInt32 = 1
    var tabularCellDepth: Int?
    var tabularCellHasMaterial = false
    struct HorizontalBoxContext { let leader: LeaderAlignment? }

    // Only set during the driver's tests in a column rule. The surrounding
    // output groups are synthetic and must never supply a nesting depth.
    enum ColumnColorContext { case footnote, intercolumn }
    var columnColorContext: ColumnColorContext?
    var initialHorizontalGlue: TeXGlue? {
        guard columnColorContext == .intercolumn, events.isEmpty, inRestrictedHorizontalBox else { return nil }
        return FixedGlue.hfil.value
    }
    var horizontalBoxGroups: [Int: HorizontalBoxContext] = [:]
    var readerPageFrame: ReaderPageFrame?
    var appliedReaderPageFrame = false
    var pendingReaderMarginChange: EngineDiagnostic?
    var readerColumnWidthOverridden = false
    var readerDirectShipoutOrigin: (x: Int64, y: Int64)?
    var manuscriptPaperBeforeReaderFrame: (width: Int64, height: Int64)?
    var usesColumnGeometry = false
    var tracksColumnShipouts = false
    var spanningSettingsDirty = false
    var localSpanningSettings: Set<Int> = []
    var lastColumnShipout = 0
    // Only live assignments at begin-document select the page frame. A
    // dimension measured inside a closed group cannot change that decision.
    var explicitGeometry: Set<String> {
        get { state.geometryAssignments }
        set { state.geometryAssignments = newValue }
    }

    func recordGeometryAssignment(_ name: String, global: Bool) {
        guard !document else { return }
        switch name {
        case "paperwidth", "paperheight", "textwidth", "textheight", "oddsidemargin",
             "evensidemargin", "leftmargin", "topmargin", "parskip":
            state.geometryAssignments.insert(name)
            if global {
                for i in saved.indices { saved[i].geometryAssignments.insert(name) }
            }
        default: break
        }
    }
    var tracksFootnoteShipouts = false
    var checkingInsertionPlacement = false
    var observesFloatQueues = false
    var lastFloatQueues = FloatQueueOccupancy()

    // The layout properties read after every expansion step, whether or not
    // an event reached the builder in between.
    private struct PageProbeObservation {
        var columnShipouts: Int
        var floatQueues: FloatQueueOccupancy
    }

    // Own one slot per live probe. Values saved for a box, a running field
    // or a nested output remain independent ParagraphLayout snapshots.
    // Even testing the inline optional can copy the entire layout, so its
    // presence and the last observation are kept beside it. Every write
    // discards both. They are never carried over to another slot.
    private final class PageProbeSlot {
        private var storage: ParagraphLayout?
        private var installed: Bool?
        private var observation: PageProbeObservation?

        var layout: ParagraphLayout? {
            _read { yield storage }
            _modify {
                installed = nil
                observation = nil
                yield &storage
            }
        }

        var isInstalled: Bool {
            if let installed { return installed }
            let present = storage != nil
            installed = present
            return present
        }

        // Project from the optional in place. Reading storage! by value
        // can copy the entire page even when a probe has no events.
        func observe() -> PageProbeObservation {
            if let observation { return observation }
            let current = Self.project(&storage!)
            observation = current
            return current
        }

        func firstShippedMedia() -> (width: Int64, height: Int64)? { Self.media(&storage!) }

        private static func media(_ layout: inout ParagraphLayout) -> (width: Int64, height: Int64)? {
            layout.firstShippedMedia
        }

        private static func project(_ layout: inout ParagraphLayout) -> PageProbeObservation {
            PageProbeObservation(columnShipouts: layout.columnShipouts, floatQueues: layout.floatQueueOccupancy)
        }
    }
    private var pageProbeSlot: PageProbeSlot?
    private var attachedProbe: PageProbeSlot {
        if let slot = pageProbeSlot { return slot }
        let slot = PageProbeSlot()
        pageProbeSlot = slot
        return slot
    }
    var pageProbe: ParagraphLayout? {
        _read { yield attachedProbe.layout }
        _modify { yield &attachedProbe.layout }
    }

    // Each access ends before a write, shipout or callback can re-enter.
    var hasPageProbe: Bool { pageProbeSlot?.isInstalled ?? false }
    var probedColumnShipouts: Int { attachedProbe.observe().columnShipouts }
    var probedFloatQueues: FloatQueueOccupancy { attachedProbe.observe().floatQueues }
    var probedFirstMedia: (width: Int64, height: Int64)? { attachedProbe.firstShippedMedia() }

    // The output routine can re-enter the job while consume has exclusive
    // access to this layout. Detach the slot, not every field of the layout.
    // A temporary probe installed by the callback gets a distinct slot.
    private func withDetachedProbe<T>(_ body: (PageProbeSlot) throws -> T) rethrows -> T {
        let slot = attachedProbe
        pageProbeSlot = nil
        defer { pageProbeSlot = slot }
        return try body(slot)
    }

    func consumeDetachedPageEvent(_ event: EngineEvent) throws -> [StandardOutputTransition] {
        try withDetachedProbe { slot in
            try slot.layout!.consume(event)
            return slot.layout!.takeStandardOutputTransitions()
        }
    }

    // A nested output measurement drains its transitions separately.
    func consumeDetachedMeasurementEvent(_ event: EngineEvent) throws {
        try withDetachedProbe { try $0.layout!.consume(event) }
    }

    var explicitOutput = ExplicitOutputState()
    // Read-only state while the detached layout builder delivers a page.
    // Output expansion must never create another builder for the same job.
    var standardOutputDimensions: StandardOutputDimensions?
    var balancedColumnActive = false
    var stripHandoff: StripHandoff?
    var stripKeepsEmptyColumn = false
    var changedDiscardSaving = false
    var heldColumnAccess: Int?
    var pageProbeIndex = 0
    var localPageUpdates: Set<Int> = []
    var localFloatQuotaWrites: [Int: Set<FloatQuota>] = [:]
    var localFloatDefaults: Set<Int> = []
    var localShipoutPageDepth: Int?
    // Keys are the actual c@ control symbols. XeTeX can distinguish
    // parent and child names with canonically equivalent spellings.
    var counterChildren: [TeXSymbol: Set<TeXSymbol>] = [:]
    var pageChildRegisters: Set<Int> = []
    var isApplyingPageCounterActions = false
    var standardOutputPageContext: StandardOutputPageContext?
    var livePageActionPending = false
    var detachedOutputBox: (register: Int, box: RunningOutputBox, includesWrapper: Bool)?
    var observedOutputBox: (register: Int, box: RunningOutputBox)? {
        guard let value = detachedOutputBox, value.includesWrapper || isPackingRunningPageMaterial else { return nil }
        return (value.register, value.box)
    }
    // A nonpainting shipout layer has its own box-measurement layout. It
    // must never advance the suspended document page builder.
    var shipoutLayers: [Int: StandardShipoutLayers] = [:]
    var shipoutBoxes: ShipoutBoxTransfer?
    var isPackingStandardOutputLayer = false
    var isPackingHyperrefPageAnchor = false
    // The outer page is detached while a captured native column is packed
    // and its live helper executes in a separate measurement layout.
    var isMeasuringNativeColumn = false
    // A custom routine executes against a detached physical-output layout.
    var nativeCustomStandardOutput: NativeCustomStandardOutputContext?
    var customClearPageSelection: CustomClearPageSelection?
    var isRunningNativeCustomOutput = false
    var appendingToHeldColumn = false

    static let layoutDefaults: [String: Int64] = [
        "paperwidth": 360, "paperheight": 220, "textwidth": 300, "textheight": 155,
        "leftmargin": 25, "topmargin": 45, "baselineskip": 13, "parskip": 4, "lineskip": 1, "lineskiplimit": 0, "parindent": 0, "fontsize": 10, "footskip": 0, "maxdepth": 4, "topskip": 10
    ]

    // Every job starts from the same immutable format tables. Swift's value
    // semantics isolate assignments and group restoration after the first write.
    static let initialState: TeXState = EngineJob(project: .memory([:]), bootstrap: true).state

    let engineProfile: BarenEngineProfile
    var jobPDFTime = PDFCreationTime.start()
    var fontParameters: [FontInstance: [Int: Int64]] = [:]
    var fontProtrusionCodes: [FontProtrusionCode: Int64] = [:]
    var expansionCodes: [ExpansionCharacter: Int] = [:]
    var expansionFonts: [FontInstance: FontExpansion] = [:]
    var checkedStockT1Metrics: Set<FontInstance> = []
    var checkedDistributionT1Metrics: Set<String> = []
    var firstLaTeXCaseConversionForT1: EngineDiagnostic?
    var usedActiveT1ProtrusionEdge = false
    let fontProfile: BarenFontProfile

    init(project: ProjectInputs, bootstrap: Bool = false, fontProfile: BarenFontProfile = .bundled,
         engineProfile: BarenEngineProfile = .standard, outputProduct: OutputProduct = .document,
         xeInput: XeTeXInputSession? = nil, xeCharacterFormat: XeCharacterFormat = .plain,
         experimentalLuaChunk: ExperimentalLuaChunk? = nil,
         experimentalLuaFilter: ExperimentalLuaLineFilter? = nil) {
        self.experimentalLuaChunk = experimentalLuaChunk
        self.experimentalLuaFilter = experimentalLuaFilter
        self.xeInput = xeInput
        self.xeCharacterFormat = xeInput == nil ? nil : xeCharacterFormat
        // The cached plain format already defines an outer form feed.
        // Its definition did not pass through this job's assign().
        hasDefinedOuterMacro = self.xeCharacterFormat == .plain
        controlNames = xeInput == nil ? .ordinary : .xeTeX
        self.outputProduct = outputProduct
        self.engineProfile = engineProfile
        self.fontProfile = fontProfile
        self.project = project
        hookRegistry.controlNames = controlNames
        if !bootstrap {
            state = Self.initialState
            state.categories.profile = engineProfile
            return
        }
        state.dimensions = Self.layoutDefaults.mapValues { $0 * 65_536 }
        state.dimensions["emergencystretch"] = 0
        state.dimensions["hangindent"] = 0
        state.dimensions["p@"] = 65_536
        state.dimensions["z@"] = 0
        state.dimensions["overfullrule"] = 0
        state.dimensions["splitmaxdepth"] = 1_073_741_823
        state.dimensions["boxmaxdepth"] = 1_073_741_823
        state.dimensions["nulldelimiterspace"] = MathParameters.standard.nullDelimiterSpaceSP
        state.dimensions["delimitershortfall"] = MathParameters.standard.delimiterShortfallSP
        state.dimensions["scriptspace"] = MathParameters.standard.scriptSpaceSP
        state.dimensions["mathsurround"] = 0
        installFormatRegisters()
        state.definitions[.control("l@english")] = .characterConstant(0)
        state.definitions[.control("l@italian")] = .characterConstant(1)
        state.dimensions["hoffset"] = 0
        state.dimensions["voffset"] = 0
        state.dimensions["hsize"] = 0
        // Before the document sets its text block the LaTeX output
        // routine already runs, e.g. during a class's first onecolumn.
        for name in ["vsize", "@colht", "@colroom"] { state.dimensions[name] = 1000 * 65536 }
        for name in ["CurrentOption", "@currname", "@currext", "@currpath", "@currnamestack", "@kernel@currpathstack"] { setTokenMacro(name, []) }
    }

    var inputLineNumber: Int { inputContext.lineNumber(in: frames) }

    func fail(_ message: String, at origin: SourcePoint? = nil) -> EngineDiagnostic {
        EngineDiagnostic(point: origin ?? point, reason: message, inputStack: inputContext.locations(in: frames))
    }
    // Keep the operation's typed requirement alongside the original
    // diagnostic text when attaching an input location and stack.
    func fail(_ error: BarenError, at origin: SourcePoint? = nil) -> EngineDiagnostic {
        var diagnostic = fail(error.description, at: origin)
        diagnostic.requirement = error.requirement
        return diagnostic
    }
    static let baseStepLimit = TeXInputBudget.baseStepLimit
    static let maximumStepLimit = TeXInputBudget.maximumStepLimit
    private static let outputLimit = 4_194_304

    // The final PDF aux input runs in a child TeX group, but shares the
    // job limits. Copy the counters in both directions on successful replay.
    func copyExecutionBudget(from job: EngineJob) {
        execution = job.execution
        inputBudget = job.inputBudget
    }

    // Copy the semantic scan cache together with the definitions it describes.
    // A child must not enable shortcuts that would omit a saved outer meaning.
    func inheritTeXState(from parent: EngineJob) {
        // A closed expansion (e.g. in a header) inherits name lookup,
        // without advancing any of the caller's physical input cursors.
        controlNames = parent.controlNames
        xeCharacterFormat = parent.xeCharacterFormat
        hookRegistry.controlNames = controlNames
        state = parent.state
        if usesXeTokens || state.categories.readsLuaScalars { state.wideCaseCodes.beginScope() }
        if usesXeTokens {
            state.xeClasses.beginScope()
            state.xeInterTokens.beginScope()
        }
        mathFonts = parent.mathFonts
        lastBoxPacking = parent.lastBoxPacking
        savedPosition = parent.savedPosition
        fontHyphenCharacters = parent.fontHyphenCharacters
        nfssFonts = parent.nfssFonts
        fontIdentifiers = parent.fontIdentifiers
        expansionCodes = parent.expansionCodes
        expansionFonts = parent.expansionFonts
        pdfLastMatch = parent.pdfLastMatch
        hasDefinedOuterMacro = hasDefinedOuterMacro || parent.hasDefinedOuterMacro
    }

    // A completed output or aux group updates pass-wide state even
    // when its local assignments are discarded. A TFM first loaded by
    // the child must travel with the parent for portable replay.
    func adoptFontStateAndMatches(from child: EngineJob) throws {
        if !child.nfssFonts.externalMetrics.isEmpty {
            var budget = inputBudget
            let additions = child.nfssFonts.externalMetrics.filter { nfssFonts.externalMetrics[$0.key] == nil }
            for name in additions.keys.sorted() {
                try checkVirtualPathSpelling(name + ".tfm")
            }
            // Child interpreters have independent budgets. Charge the
            // parent once per new input before publishing any of them.
            guard budget.charge(additions.values.reduce(0) { $0 + $1.input.file.byteCount }, for: .data) else {
                throw fail(TeXInputBudget.Use.data.failure)
            }
            inputBudget = budget
            for (name, loaded) in additions {
                let path = name + ".tfm"
                io.capture?.record(loaded.input, as: path)
                io.pathSpellings[path] = path
                nfssFonts.externalMetrics[name] = loaded
            }
        }
        // Auxiliary and running-page interpreters do not replay their
        // layout events. A change here would desynchronize the paragraph.
        guard child.expansionFonts == expansionFonts, child.expansionCodes == expansionCodes else {
            throw fail("Font expansion changes outside the page event stream are unsupported")
        }
        fontIdentifiers = child.fontIdentifiers
        pdfLastMatch = child.pdfLastMatch
    }

    func spend(_ n: Int = 1) throws {
        guard try execution.charge(n, limit: inputBudget.stepLimit) else {
            throw fail("TeX execution limit exceeded")
        }
    }

    func push(_ tokens: [TeXToken], separateReturn: Bool = false) throws {
        try installTokenFrame(tokens, newlyAllocated: tokens.count, separateReturn: separateReturn)
        // Backing up a token also backs up its contribution to align_state.
        // Fresh macro/token-list expansions use pushExpansion or the shared
        // frame installer, even if their stored tokens were read in this cell.
        if let entry = primitiveAlignmentEntry, !entry.replaysTerminator,
           entry.active, inputContext.streamDepth == entry.stream {
            for token in tokens where token.alignmentRead == entry.identifier {
                if token.symbol.category == 1 { entry.braces -= 1 }
                if token.symbol.category == 2 { entry.braces += 1 }
            }
        }
    }

    func pushExpansion(_ tokens: [TeXToken]) throws {
        try installTokenFrame(tokens, newlyAllocated: tokens.count)
    }

    func undoAlignmentBraceRead(_ token: TeXToken) {
        // A character-code constant consumes its brace as a number, not as
        // alignment input (TeX, section 442). A hash-brace macro delimiter
        // likewise contributes only the fresh brace in its replacement.
        // Never undo a different entry's read or an implicit brace alias.
        if let entry = primitiveAlignmentEntry, !entry.replaysTerminator,
           entry.active, inputContext.streamDepth == entry.stream,
           token.alignmentRead == entry.identifier {
            if token.symbol.category == 1 { entry.braces -= 1 }
            if token.symbol.category == 2 { entry.braces += 1 }
        }
    }

    private func installTokenFrame(_ tokens: [TeXToken], newlyAllocated: Int, separateReturn: Bool = false) throws {
        if tokens.isEmpty { return }
        try installTokenFrame(TeXFrame(tokens), newlyAllocated: newlyAllocated, separateReturn: separateReturn)
    }

    private func installTokenFrame(_ frame: TeXFrame, newlyAllocated: Int, separateReturn: Bool = false) throws {
        if frame.tokenCount == 0 { return }
        // TeX releases a consumed macro replacement before installing the next
        // one. A loop with a tail call needs no additional return frame.
        while frames.last?.canFinishBeforeExpansion == true { frames.removeLast() }
        // Even a non-tail call can end a reference field. Carry the
        // outstanding text returns on the next replacement, before
        // checking the limit. An unread suffix still needs its own
        // frame, as does a math field with a real box left to insert.
        if !separateReturn, let outer = frames.last, outer.isExhaustedExpansion,
           outer.referenceTails.last?.mathBox.isEmpty == true {
            frames.removeLast()
            swap(&frame.referenceTails, &outer.referenceTails)
        }
        try chargeExpansion(newlyAllocated)
        guard canPushInputFrame() else { throw fail("TeX expansion limit exceeded") }
        frames.append(frame)
    }

    func expect(_ token: TeXToken, _ cat: Int, _ name: String) throws {
        guard token.symbol.category == cat else { throw fail("Expected " + name) }
    }
    private func checkArgumentParagraph(_ token: TeXToken, allowed: Bool) throws {
        if !allowed && token.symbol == .control("par") {
            let diagnostic = fail("Paragraph ended before a non-long macro argument was complete")
            if interaction != nil { throw InterruptedMacroArgument(diagnostic: diagnostic, paragraph: token) }
            throw diagnostic
        }
    }

    // An argument can supply a name only if every token was already
    // inspected as inert ASCII, one byte per token. Never look ahead in the
    // input or rescan a copied group to fill a gap in this proof.
    private struct ArgumentSpelling {
        private var text: String?
        var view: ArgumentLiteralView?
        var delimiters: ArgumentDelimiters?
        // True only when the entire argument has been observed and no
        // parameter character needs doubling inside an unexpanded edef.
        // Losing a proof disables the bulk copy, never token inspection.
        private(set) var markerFree: Bool
        var canCapture: Bool { text != nil }

        init(capturing: Bool = false, checkingMarkers: Bool = false) {
            markerFree = checkingMarkers
            text = capturing ? "" : nil
        }

        mutating func append(_ token: TeXToken) {
            if markerFree, token.symbol.category == 6 { markerFree = false }
            guard let length = text?.utf8.count else { return }
            guard length < 64, let byte = token.indexableASCII else {
                text = nil
                return
            }
            text?.unicodeScalars.append(Unicode.Scalar(byte))
        }

        mutating func append(_ count: Int, from frame: TeXFrame) {
            if markerFree, !frame.markerFreeRange(count: count) { markerFree = false }
            guard let length = text?.utf8.count else { return }
            guard count <= 64 - length, let name = frame.literalName,
                  name.utf8.count >= count else {
                text = nil
                return
            }
            // A possible delimiter remains unread. Even when its category
            // differs, certify only the prefix actually copied by the reader.
            if count == name.utf8.count { text?.append(name) }
            else { text?.append(String(decoding: name.utf8.prefix(count), as: UTF8.self)) }
        }

        func complete(count: Int) -> String? {
            guard count >= 2, text?.utf8.count == count else { return nil }
            return text
        }
    }

    // A raw balanced scan preserves input metadata. Argument and definition
    // storage consumes any one-read suppression before later substitution.
    // An append prefix comes from a stored macro or token register. It has
    // already been scanned, so avoid walking that entire prefix again.
    func groupBody(allowParagraph: Bool = true, startingWith prefix: [TeXToken] = [],
                   storing: Bool = false) throws -> [TeXToken] {
        var literal = ArgumentSpelling()
        return try groupBody(allowParagraph: allowParagraph, startingWith: prefix, literal: &literal, storing: storing)
    }

    // A checked range is balanced, but in an NFSS callback even an
    // unexpanded token (or a live alias) can expose a private continuation.
    // Check a single bounded slice before copying. Keep longer ranges and
    // observable name lookups on the ordinary reader in source order.
    private func canReadGroup(_ frame: TeXFrame, count: Int) throws -> Bool {
        guard nfssBodyAcquisition != nil else { return true }
        guard count <= Self.cancellationInterval else { return false }
        try JobDeadline.check()
        for i in frame.cursor..<(frame.cursor + count) {
            let token = frame.token(at: i)
            if token.alignmentEnd || token.symbol == .loaderBoundary ||
                token.observesLastPage || isBodyContinuation(token) { return false }
        }
        return true
    }

    private func groupBody(allowParagraph: Bool, startingWith prefix: [TeXToken],
                           literal: inout ArgumentSpelling, storing: Bool = true) throws -> [TeXToken] {
        let oldDepth = restrictedScanDepth
        restrictedScanDepth = oldDepth + 1
        defer { restrictedScanDepth = oldDepth }
        if !prefix.isEmpty { literal = ArgumentSpelling() }
        var depth = 1, list = prefix
        var bodyStart = 0
        // Only at group entry can a literal opening in a verified body
        // certify the matching close. Never infer a range from later tokens.
        var verified: (frame: TeXFrame, end: Int)?
        if !hasDefinedOuterMacro, alignmentAllowsBatchRead,
           let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
           let length = frame.verifiedGroupLength(allowParagraph: allowParagraph),
           length + prefix.count < 250_000, try canReadGroup(frame, count: length) {
            verified = (frame, frame.cursor + length)
        }
        while true {
            try returnEmptyTokenFrames(for: .group)
            // A group opened on a caller (often via expandafter) may
            // encounter an untouched replacement after returning an empty
            // frame. Its validated body and every substitution are balanced,
            // so copying it preserves the current depth. A partially consumed
            // frame has no such guarantee. The caller owns the closing token.
            if let frame = frames.last, frame.cursor == 0, let whole = frame.verifiedGroups,
               frame.hasReadyToken,
               !hasDefinedOuterMacro, alignmentAllowsBatchRead,
               allowParagraph || whole.paragraphFree, frame.tokenCount + list.count < 250_000,
               try canReadGroup(frame, count: frame.tokenCount) {
                verified = (frame, frame.tokenCount)
            }
            // A prior argument reader established the balance of this exact
            // array. Copy it without repeating per-token brace dispatch. Live
            // meaning checks, input actions and boundary diagnostics continue
            // through the ordinary scanner whenever they can be observable.
            if !hasDefinedOuterMacro, alignmentAllowsBatchRead,
               let frame = frames.last, frame.hasReadyToken,
               let segment = frame.balancedArguments[frame.cursor],
               allowParagraph || segment.paragraphFree,
               list.count + segment.tokens.count < 250_000, try canReadGroup(frame, count: segment.tokens.count) {
                if depth == 1 { literal.delimiters?.bulk(frame, count: segment.tokens.count, at: list.count) }
                literal.append(segment.tokens.count, from: frame)
                // Forward a whole first argument by value. Additional tokens
                // detach it on write. Still charge and poll every interval.
                let forward = list.isEmpty
                var copied = 0
                while copied < segment.tokens.count {
                    try JobDeadline.check()
                    try spend()
                    let end = min(copied + Self.cancellationInterval, segment.tokens.count)
                    if !forward { list.append(contentsOf: segment.tokens[copied..<end]) }
                    frame.cursor += end - copied
                    point = segment.tokens[end - 1].point
                    copied = end
                }
                if forward { list = segment.tokens }
                continue
            }
            if let verified, verified.frame === frames.last, verified.frame.cursor < verified.end,
               verified.frame.balancedArguments[verified.frame.cursor] == nil {
                // The argument path above keeps its existing copy charge.
                // Copy only the literal material between arguments. The
                // final slice may also consume this group's own close.
                try JobDeadline.check()
                try spend()
                let frame = verified.frame, start = frame.cursor
                let limit = min(verified.end, start + Self.cancellationInterval,
                                frame.nextBalancedArgumentStart(after: start))
                // A verified group copy need not end at outer depth. The
                // first bulk operation ends observation (or inherits just
                // one balanced substitution). No later literal may extend
                // that prefix on the strength of the unchanged depth here.
                if depth == 1 { literal.delimiters?.bulk(frame, count: limit - start, at: list.count) }
                literal.append(limit - start, from: frame)
                point = frame.appendGroupSlice(until: limit, to: &list)
                if frame.cursor != limit { literal = ArgumentSpelling() }
                let copied = frame.cursor - start
                if frame.cursor == verified.end, try consumeVerifiedGroupClose(frame, after: copied) { return list }
                execution.preservePollDistance(afterReading: copied)
                continue
            }
            // Scan one physical run without re-entering raw() for each
            // literal. Keep argument metadata in lockstep with the caller.
            if let reader = frames.last?.reader, alignmentAllowsBatchRead {
                let limit = min(Self.cancellationInterval, 249_999 - list.count)
                if limit >= 2, execution.available(before: inputBudget.stepLimit) >= limit,
                   reader.hasGroupCharacter(state.categories) {
                    // A poll inside a run must not split its cost. Stop
                    // immediately before that character for the check,
                    // so cancellation exposes the same input position.
                    try spend()
                    let start = list.count
                    let count = reader.appendGroupCharacters(to: &list, categories: state.categories,
                                                             limit: min(limit, execution.untilPoll))
                    point = reader.lastInputPoint
                    if count == execution.untilPoll, count < limit, reader.hasGroupCharacter(state.categories) {
                        try JobDeadline.check()
                        _ = reader.appendGroupCharacters(to: &list, categories: state.categories, limit: limit - count)
                        point = reader.lastInputPoint
                    }
                    execution.preservePollDistance(afterReading: list.count - start)
                    for i in start..<list.count {
                        if depth == 1 { literal.delimiters?.observe(list[i], at: i) }
                        literal.append(list[i])
                    }
                    continue
                }
            }
            // A plain token frame has no read actions before its end. Keep the
            // frame while scanning its next run instead of resolving the input
            // stack and copying the current source point for every token.
            // Stop before all observable checks: the ordinary reader still
            // owns outer meanings, alignment, deadlines, limits and boundaries.
            if nfssBodyAcquisition == nil, !hasDefinedOuterMacro, alignmentAllowsBatchRead,
               let frame = frames.last, frame.hasReadyToken {
                let start = frame.cursor
                let room = min(frame.nextBalancedArgumentStart(after: start) - start, 249_999 - list.count)
                // Stop at argument boundaries so their own source and
                // delimiter proofs are still applied on the next iteration.
                if room >= 2, frame.token(at: start).indexableASCII != nil,
                   frame.token(at: start + 1).indexableASCII != nil,
                   try takeLiteralASCII(frame, maximum: room, append: { token, _ in
                       if depth == 1 { literal.delimiters?.observe(token, at: list.count) }
                       literal.append(token)
                       list.append(token)
                   }) { continue }
                let count = min(room, execution.beforeNextCheck(limit: inputBudget.stepLimit))
                var cursor = start
                while cursor < start + count {
                    let token = frame.token(at: cursor)
                    // Enter every new run at its first byte, even when
                    // the scalar scan would end midway through it at a poll.
                    if cursor > start, cursor + 1 < start + room, token.indexableASCII != nil,
                       frame.token(at: cursor + 1).indexableASCII != nil { break }
                    if token.alignmentEnd || token.symbol == .loaderBoundary ||
                       (!allowParagraph && token.symbol == .control("par")) { break }
                    switch token.symbol.category {
                    case 1:
                        if depth == 1 { bodyStart = list.count + 1 }
                        depth += 1
                    case 2:
                        depth -= 1
                        if depth == 1 { literal.delimiters?.group(bodyStart, closedAt: list.count) }
                    default: break
                    }
                    cursor += 1
                    if depth == 0 {
                        frame.cursor = cursor
                        try spend(cursor - start)
                        point = token.point
                        return list
                    }
                    if depth == 1 { literal.delimiters?.observe(token, at: list.count) }
                    literal.append(token)
                    list.append(storing ? token.storedToken : token)
                }
                if cursor > start {
                    frame.cursor = cursor
                    try spend(cursor - start)
                    point = frame.token(at: cursor - 1).point
                    continue
                }
            }
            let t = try take("balanced group")
            try checkArgumentParagraph(t, allowed: allowParagraph)
            switch t.symbol.category {
            case 1:
                if depth == 1 { bodyStart = list.count + 1 }
                depth += 1
            case 2:
                depth -= 1
                if depth == 1 { literal.delimiters?.group(bodyStart, closedAt: list.count) }
            default: break
            }
            if depth == 0 { return list }
            if depth == 1 { literal.delimiters?.observe(t, at: list.count) }
            literal.append(t)
            list.append(storing ? t.storedToken : t)
            guard list.count < 250_000 else { throw fail("TeX group is too large") }
        }
    }

    // Only read the matching close after the final copy of a verified
    // group. A whole replacement ends at tokenCount, so a caller's brace
    // still goes through the ordinary scanner.
    func consumeVerifiedGroupClose(_ frame: TeXFrame, after copied: Int) throws -> Bool {
        guard frame.cursor < frame.tokenCount, copied < Self.cancellationInterval,
              nfssBodyAcquisition == nil, execution.available(before: inputBudget.stepLimit) > 0 else { return false }
        let close = frame.token(at: frame.cursor)
        guard close.symbol.category == 2, !close.alignmentEnd else { return false }
        try consumeBatchTerminator(close, in: frame, after: copied)
        return true
    }

    // The scanner has already consumed and charged the verified interior.
    // A final token in the same frame may join that step if its ordinary
    // read has room in both the polling interval and the execution budget.
    func consumeBatchTerminator(_ token: TeXToken, in frame: TeXFrame, after copied: Int) throws {
        if execution.untilPoll == copied {
            // Poll at the ordinary terminator read, before advancing.
            execution.preservePollDistance(afterReading: copied)
            try spend()
            execution.combineOperandReads()
        } else {
            execution.preservePollDistance(afterReading: copied + 1)
        }
        point = token.point
        frame.cursor += 1
    }

    // Both an alphabetic constant and an unbraced macro parameter consume
    // one input token. A compact ordinary UTF-8 spelling may have 2–4.
    func singleInputToken(_ token: TeXToken) throws -> TeXToken {
        guard let parts = splitInputSpelling(token) else { return token }
        try push(parts.tail)
        return parts.head
    }

    func splitInputSpelling(_ token: TeXToken) -> (head: TeXToken, tail: [TeXToken])? {
        guard engineProfile.usesPDFTeXPrimitives, token.spelling == .utf8Scalar else { return nil }
        let scalar: Unicode.Scalar
        let control: Bool
        switch token.symbol {
        case .control(let name) where name.unicodeScalars.count == 1:
            scalar = name.unicodeScalars.first!
            control = true
        case .character(let value, _), .active(let value):
            scalar = value
            control = false
        default: return nil
        }
        let bytes = scalar.utf8
        let first = Unicode.Scalar(bytes.first!)
        var head = token
        head.symbol = control ? .control(String(first)) : .character(first, 12)
        head.spelling = .single
        let tail = bytes.dropFirst().map { TeXToken(symbol: .character(Unicode.Scalar($0), 12), point: token.point) }
        return (head, tail)
    }

    func argument(allowParagraph: Bool = true) throws -> [TeXToken] {
        var literal = ArgumentSpelling()
        return try argument(allowParagraph: allowParagraph, literal: &literal)
    }
    func unexpandedPayload(allowParagraph: Bool) throws -> (tokens: [TeXToken], markerFree: Bool) {
        var literal = ArgumentSpelling(checkingMarkers: true)
        let value = try argument(allowParagraph: allowParagraph, literal: &literal)
        return (value, literal.markerFree)
    }

    // Recognize empty and single-token arguments in one bounded read.
    // No frame changes, callbacks or observable restricted reads. Reserve
    // every original step so the ordinary scanner owns a hard stop.
    private func smallArgument(allowParagraph: Bool, literal: inout ArgumentSpelling) throws -> [TeXToken]? {
        guard let input = frames.last, input.hasReadyToken,
              primitiveAlignmentEntry == nil, nfssBodyAcquisition == nil, !hasDefinedOuterMacro else { return nil }
        let start = input.cursor
        let room = min(input.tokenCount - start, execution.available(before: inputBudget.stepLimit))
        guard room >= 2 else { return nil }
        let open = input.token(at: start)
        guard open.symbol.category == 1, !open.alignmentEnd else { return nil }
        let body = input.token(at: start + 1)
        guard !body.alignmentEnd, body.symbol != .loaderBoundary else { return nil }
        let empty = body.symbol.category == 2
        guard empty || (room >= 3 && body.symbol.category != 1 &&
                        (allowParagraph || body.symbol != .control("par"))) else { return nil }
        let close = empty ? body : input.token(at: start + 2)
        guard close.symbol.category == 2, !close.alignmentEnd else { return nil }
        let count = empty ? 2 : 3
        try spend()
        // Poll before the exact token the ordinary reader would take.
        // A successful read must cost the same for every polling offset.
        if execution.untilPoll < count {
            let read = execution.untilPoll
            input.cursor = start + read
            point = read == 1 ? open.point : body.point
            try execution.checkInteriorPoll(afterReading: read)
        }
        input.cursor = start + count
        point = close.point
        execution.preservePollDistance(afterReading: count)
        if empty { return [] }
        literal.delimiters?.observe(body, at: 0)
        literal.append(body)
        return [body.storedToken]
    }

    private func argumentStart(macroParameter: Bool) throws -> TeXToken {
        // An undelimited TeX macro argument skips only space_token.
        // Ucharcat can also produce a spacer whose code is not U+0020.
        guard macroParameter && usesXeTokens else { return try nonspace("argument") }
        var token = try take("argument")
        while token.symbol == .character(" ", 10) { token = try take("argument") }
        return token
    }

    private func argument(allowParagraph: Bool, literal: inout ArgumentSpelling,
                          macroParameter: Bool = false) throws -> [TeXToken] {
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        if let value = try smallArgument(allowParagraph: allowParagraph, literal: &literal) { return value }
        var first = try argumentStart(macroParameter: macroParameter)
        if let entry = primitiveAlignmentEntry, entry.replaysTerminator,
           try switchAlignmentTemplate(&first, entry: entry, startingArgument: true) {
            first = try argumentStart(macroParameter: macroParameter)
        }
        try checkArgumentParagraph(first, allowed: allowParagraph)
        if first.symbol.category == 1 {
            // A mixed group can retain literal runs and nested group bounds only if it
            // was read unchanged from one token frame, through its closing
            // brace. Readers, template actions and frame changes opt out.
            // If outer macros exist, groupBody still checks them via take.
            guard literal.canCapture, let source = frames.last, source.reader == nil,
                  source.optionExecution == nil, primitiveAlignmentEntry == nil,
                  nfssBodyAcquisition == nil else {
                return try groupBody(allowParagraph: allowParagraph, startingWith: [], literal: &literal)
            }
            let start = source.cursor
            let value = try groupBody(allowParagraph: allowParagraph, startingWith: [], literal: &literal)
            if value.count >= 5, literal.complete(count: value.count) == nil,
               source === frames.last, source.cursor == start + value.count + 1 {
                literal.view = source.literalView(start: start, count: value.count)
            }
            return value
        }
        if first.symbol.category == 2 { throw fail("Unexpected end of group while scanning argument") }
        let token = try singleInputToken(first)
        // The literal proof observes the input before suppression is consumed.
        literal.append(token)
        return [token.storedToken]
    }
    func option() throws -> [TeXToken]? {
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        var t = try raw(stopAtLoaderEnd: true)
        while t?.symbol.category == 10 { t = try raw(stopAtLoaderEnd: true) }
        guard let first = t else { return nil }
        guard first.symbol.literal == "[" else { try putBackExpanded(first); return nil }
        var list: [TeXToken] = [], depth = 0
        while true {
            let next = try take("optional argument").storedToken
            if depth == 0 && next.symbol.literal == "]" { return list }
            if next.symbol.category == 1 { depth += 1 }
            if next.symbol.category == 2 { depth -= 1 }
            guard depth >= 0 else { throw fail("Unbalanced optional argument") }
            list.append(next)
        }
    }

    func chargeInput(_ count: Int, for use: TeXInputBudget.Use, at origin: SourcePoint? = nil) throws {
        guard inputBudget.charge(count, for: use) else { throw fail(use.failure, at: origin) }
    }

    func run(_ entry: String, resumingPreamble: Bool = false) throws -> EngineResult {
        do { return try runDocument(entry, resumingPreamble: resumingPreamble) }
        catch let error as EngineDiagnostic where error.inputStack.isEmpty {
            var diagnostic = fail(error.reason, at: error.point)
            diagnostic.requirement = error.requirement
            diagnostic.operation = error.operation
            diagnostic.missingInput = error.missingInput
            throw diagnostic
        }
    }

    private var synchronizesControlInput: Bool {
        (pageProfileActive && !preamble) || !io.pending.isEmpty || dviOutput.hasPendingMaterial ||
            tracksColumnShipouts || observesFloatQueues || tracksFootnoteShipouts ||
            tracksColumnTopGlue || !classHeadPrograms.isEmpty
    }

    private func runDocument(_ entry: String, resumingPreamble: Bool) throws -> EngineResult {
        try JobDeadline.check()
        if xeInput != nil {
            guard engineProfile == .standard else {
                throw fail("XeTeX input cannot be combined with a separate engine profile")
            }
            // A normal preamble has no snapshot of the physical input decoder.
            guard !resumingPreamble else { throw fail("Cannot resume a preamble with XeTeX input") }
            passCheckpoint = nil
        }
        if !resumingPreamble {
            io.entry = try ProjectInputs.relativePath(entry)
            try installKernelConditionals()
            try definitionFormat?.install(in: self)
            passCheckpoint?.clock = state.clock
            try JobDeadline.check()
            try readFile(entry, isEntry: true)
        }
        while !done, let token = try raw(ordinaryExecution: true) {
            if hookRegistry.startsParagraph || afterAssignmentToken != nil || state.tokenLists[12]?.isEmpty == false ||
                explicitOutput.tracksListTail || state.xeInterTokenState > 0,
               try startEveryPar(before: token, hook: state.tokenLists[12] ?? []) { continue }
            // These three catcodes cannot expand or denote an assignment.
            // Frozen relax and prefixed tokens retain their normal semantics.
            if case let .character(scalar, category) = token.symbol, (10...12).contains(category),
               !token.frozenRelax, assignmentPrefixes.isEmpty {
                if usesXeTokens, try processXeToken(token, meaning: nil) { continue }
                if CorkText.slot(for: scalar) != nil {
                    throw fail("Private-use input is not a T1 character slot", at: token.point)
                }
                if category != 10, token.spelling == .single, scalar.value <= 255,
                   !(33...126).contains(scalar.value),
                   try writeCorkSlot(Int(scalar.value), at: token.point) { continue }
                if scalar == " " && category != 10 {
                    try writeLiteralSpace(at: token.point)
                    continue
                }
                if scalar.value > 127, try queueUnicodeTextCommand(scalar, category: category, at: token.point) { continue }
                try writeScalar(scalar, at: token.point)
                // Regular tokens on one physical line have the same output
                // provenance. A deadline poll must not split this event or
                // re-enter the paragraph probe in the middle of a word.
                // The ordinary path still diagnoses step and output limits.
                // A skipped space in vertical mode must not consume the
                // character which starts a paragraph and triggers everypar.
                if !preamble, !state.font.isNull, state.xeInterTokenState <= 0,
                   category != 10 || (!hookRegistry.startsParagraph && (state.tokenLists[12]?.isEmpty ?? true)),
                   let frame = frames.last {
                    while true {
                        let untilPoll = execution.untilPoll
                        let limit = min(untilPoll, execution.available(before: inputBudget.stepLimit),
                                        Self.outputLimit - outputBytes)
                        guard let run = frame.appendLiteralRun(to: &pending, after: token.point,
                                                               categories: state.categories, limit: limit) else { break }
                        try spend(run.count)
                        outputBytes += run.count
                        point = run.last
                        if run.count < untilPoll { break }
                    }
                }
                continue
            }
            if synchronizesControlInput { try synchronizeFileIO() }
            if state.xeInterTokenState <= 0 {
                if try executeLiteralMacroAppend(token) { continue }
                if try executeTokenRegisterAppend(token) { continue }
            }
            if try expandOne(token, ordinaryExecution: true) { continue }
            try execute(token)
            if beginningDocument, let checkpoint = passCheckpoint {
                passCheckpoint = nil
                checkpoint.capture(self)
            }
        }
        if let pendingReaderMarginChange { throw pendingReaderMarginChange }
        guard pdfResources.resolved else {
            throw fail("Unresolved PDF page resource object")
        }
        guard !explicitOutput.hasPending else { throw fail("Unprocessed custom output material at end of document") }
        guard nfssBodyAcquisition == nil else { throw fail("Unfinished NFSS body acquisition") }
        guard saved.isEmpty else { throw fail("Unclosed group") }
        guard conditions.isEmpty else { throw fail("Unclosed conditional") }
        guard assignmentPrefixes.isEmpty else { throw fail("Incomplete assignment prefix") }
        guard paragraphEntries.isEmpty else { throw fail("Incomplete paragraph begin hook") }
        try checkClassFloats()
        guard !floatConstruction.awaitingSpanClose else { throw fail("Unclosed spanning float") }
        guard !floatConstruction.hasBox else { throw fail("Missing float submission after \\@endfloatbox") }
        guard !document else { throw fail("Missing end of document") }
        guard !preamble else { throw fail("Missing begin of document") }
        flushText()
        if state.magnification != 1000 || (fixedMagnification ?? 1000) != 1000 {
            let shipsMaterial = events.contains { event in
                switch event {
                case .text(let text, _): return text.contains { !$0.isWhitespace }
                case .literalSpace, .encodedText, .ot1Text, .link, .heading, .header, .inlineRule, .verticalRule, .horizontalRuleLeader, .inlineMath, .configuredDisplayMath, .displayMath, .spacedDisplayMath, .emptyBox,
                     .chapterHeading, .nonDiscardableSpace, .beginTabular, .beginHorizontalBox: return true
                default: return false
                }
            }
            if shipsMaterial {
                _ = try effectiveMagnification()
                throw fail("Non-default physical page magnification is not supported by the renderer")
            }
        }
        var result = EngineResult(events: events, inputs: inputs, messages: messages)
        if pageProfileActive || !io.pending.isEmpty || dviOutput.hasPendingMaterial || tracksFootnoteShipouts || tracksColumnTopGlue || !classHeadPrograms.isEmpty {
            try synchronizeFileIO()
            let document = try finishPendingPages(&result)
            if let first = document.pages.first, dviOutput.hasPendingMaterial {
                try validateFirstPageDVI(width: first.widthSP, height: first.heightSP)
            }
            // Writes shipped on the final page append to the diagnostic stream.
            let warnings = Array(document.messages.dropFirst(result.messages.count))
            result.messages = messages
            renderedDocument = PageDocument(version: document.version, units: document.units, producer: document.producer,
                                            pages: document.pages, inputs: inputs, messages: messages + warnings,
                                            dviHeaderFiles: dviOutput.headerFiles.isEmpty ? nil : dviOutput.headerFiles,
                                            dviPGFPrologs: dviOutput.pgfPrologs.isEmpty ? nil : dviOutput.pgfPrologs)
        }
        if !didFinishContents { try finishContents() }
        try writePhysicalPageRecordIfNeeded()
        if engineProfile == .dvi {
            let path = colorProloguePath
            try dviOutput.colorPrologue.finish(io.files[path], closed: !io.writers.values.contains(path))
        }
        result.firstLaTeXCaseConversionForT1 = firstLaTeXCaseConversionForT1
        result.pdfGlyphToUnicodeMappings = pdfGlyphToUnicodeMappings
        if !pdfResources.information.isEmpty { result.pdfInfo = pdfResources.information }
        if let metadata = pdfResources.metadata {
            guard metadata.installed else { throw fail("Unreferenced PDF metadata stream") }
            result.pdfMetadataXML = metadata.xml
        }
        result.pdfGenerateUnicode = state.pdfIntegerParameters.generateUnicode == 1 ? nil : state.pdfIntegerParameters.generateUnicode
        result.dviHeaderFiles = dviOutput.headerFiles
        result.dviPGFPrologs = dviOutput.pgfPrologs
        return result
    }

    // The detached last builder must not share a stack frame with the
    // entire document run, which can itself enter the page builder.
    @inline(never)
    private func finishPendingPages(_ result: inout EngineResult) throws -> PageDocument {
        guard var builder = pageProbe else { throw fail("Missing pending output page builder") }
        pageProbe = nil
        let document = try builder.build(result, fromEvent: pageProbeIndex) { pages in
            for (index, layers) in self.shipoutLayers {
                guard pages.indices.contains(index) else { throw self.fail("Missing shipout layer page") }
                try layers.compose(on: &pages[index])
            }
            self.shipoutLayers.removeAll()
        }
        result.pageOutput = builder.outputHistory.records
        try applyStandardOutputTransitions(builder.takeStandardOutputTransitions())
        guard stripHandoff == nil else { throw fail("An unfinished full-width strip cannot be discarded") }
        guard shipoutLayers.isEmpty else { throw fail("Unplaced physical shipout layer") }
        return document
    }

    func flushText() {
        if let p = pendingPoint, !pending.isEmpty { events.append(.text(pending, p)) }
        pending = ""; pendingPoint = nil
    }
    func emit(_ event: EngineEvent) {
        if case .normalRunningFont(let face) = event { snapshotStandardOutputFont(face: face) }
        flushText()
        events.append(event)
    }
    func emitPageBreak(_ origin: PageBreakOrigin) {
        emit(.pageBreak)
#if DEBUG
        // Emit flushes pending text first. Inspect the index only afterward;
        // observing uses no callback and cannot re-enter the page builder.
        pageBreakEmissions?.append(PageBreakEmission(eventIndex: events.count - 1, origin: origin))
#endif
    }

    func write(_ text: String, at p: SourcePoint) throws {
        if text.contains(where: { !$0.isWhitespace }) { try prepareExplicitOutputText(at: p) }
        if preamble && measuredGroups.isEmpty && !storesBoxWrites {
            if text.unicodeScalars.allSatisfy({ $0.properties.isWhitespace }) { return }
            throw fail("Text before begin of document")
        }
        if state.font.isNull {
            for c in text.unicodeScalars { try nullCharacter(c, at: p, space: c == " ") }
            return
        }
        try prepareOutput(bytes: text.utf8.count, at: p)
        pending.append(text)
    }
    func writeScalar(_ scalar: Unicode.Scalar, at p: SourcePoint) throws {
        if !scalar.properties.isWhitespace { try prepareExplicitOutputText(at: p) }
        if preamble && measuredGroups.isEmpty && !storesBoxWrites {
            if scalar.properties.isWhitespace { return }
            throw fail("Text before begin of document")
        }
        if state.font.isNull { try nullCharacter(scalar, at: p, space: scalar == " "); return }
        try prepareOutput(bytes: scalar.utf8.count, at: p)
        pending.unicodeScalars.append(scalar)
    }
    // A character token for slot 32 (or a chardef for 32) is a glyph.
    // Its font width and nonbreakable position survive into the page builder.
    func writeLiteralSpace(at point: SourcePoint) throws {
        if preamble && measuredGroups.isEmpty && !storesBoxWrites { throw fail("Text before begin of document") }
        if state.font.isNull { try nullCharacter(" ", at: point, space: false); return }
        try prepareOutput(bytes: 1, at: point)
        emit(.literalSpace(point))
    }

    func nullCharacter(_ scalar: Unicode.Scalar, at point: SourcePoint, space: Bool) throws {
        nullFontEvents += 1
        guard nullFontEvents <= 250_000 else { throw fail("Too much nullfont material", at: point) }
        if space { emit(.nullSpace(control: false, point)); return }
        if state.xeInterTokenState > 0 { xeRun.lostCharacter = true }
        let warning = "Missing character U+" + String(scalar.value, radix: 16, uppercase: true) + " in font nullfont"
        if state.tracingLostChars >= 3 { throw fail(warning, at: point) }
        if state.tracingLostChars > 0 && missingFontWarnings <= 1000 {
            messages.append(missingFontWarnings == 1000 ? "Further nullfont warnings suppressed" : warning)
            missingFontWarnings += 1
        }
        emit(.missingCharacter(scalar, point))
    }

    func writeEncodedSymbol(_ symbol: EncodedTextSymbol, at point: SourcePoint) throws {
        guard !state.font.isNull else { throw fail("Encoded symbol font selection from nullfont is unsupported", at: point) }
        if preamble && measuredGroups.isEmpty && !storesBoxWrites { throw fail("Text before begin of document") }
        // A custom NFSS declaration may use a Roman TFM for another
        // family or shape. The physical name alone cannot select TS1.
        if symbol.encoding == .ts1, case .computerModern(let name) = state.font.face,
           ECTextFonts.names.contains(name) {
            // A fixed-size shape can select a different physical size.
            // TS1 would instead be acquired at the logical NFSS request.
            guard state.font.selectedRequestSP == state.font.declaredSizeSP,
                  let companion = EncodedTextSymbol.ecCompanion(name),
                  try textValue([controlToken("f@encoding")]) == "T1",
                  try textValue([controlToken("f@family")]) == "cmr",
                  try textValue([controlToken("f@series")]) == companion.series,
                  try textValue([controlToken("f@shape")]) == companion.shape else {
                throw fail("Unavailable TS1 companion for " + name, at: point)
            }
        }
        var encoding = symbol.encoding
        if encoding == .ts1, let family = state.font.face.psnfssFamily {
            encoding = try psnfssCompanion(symbol, family: family, at: point)
        }
        if (encoding == .oml || encoding == .oms), !state.font.face.isCork,
           let family = state.font.face.psnfssFamily {
            // Resolve the live family substitution at the requested size.
            // For example a 13.7 pt Times face uses 14.4 pt CM symbols.
            guard try textField("encoding") == "OT1", try textField("family") == family else {
                throw fail("Unavailable NFSS text symbol request for " + family, at: point)
            }
            let descriptor = try [encoding == .oml ? "OML" : "OMS", family, textField("series"), textField("shape")]
                .joined(separator: "/")
            let requested = try sizeDimension([controlToken("f@size")])
            let font = try latinPhysicalFont(descriptor, at: requested)
            encoding = .psnfssMathSymbol(font: font.name, sizeSP: font.sizeSP)
        }
        if symbol.encoding == .ts1, case .computerModern(let name) = state.font.face,
           let expectedEncoding = NewTXFonts.termesEncoding(of: name) {
            // TS1 selects its own shape and multiplier at the NFSS request,
            // independently of the current text TFM's physical size.
            guard try textValue([controlToken("f@encoding")]) == expectedEncoding,
                  try textValue([controlToken("f@family")]) == "ntxtlf" else {
                throw fail("Unavailable TS1 companion for " + name, at: point)
            }
            let series = try textValue([controlToken("f@series")])
            let shape = try textValue([controlToken("f@shape")])
            let size = try sizeDimension([controlToken("f@size")])
            let font = try latinPhysicalFont("TS1/ntxtlf/" + series + "/" + shape, at: size)
            encoding = .newTXCompanion(font: font.name, sizeSP: font.sizeSP)
        }
        try prepareOutput(bytes: symbol.text.utf8.count, at: point)
        emit(.encodedText(encoding, slot: symbol.slot, text: symbol.text, point))
    }

    func prepareOutput(bytes: Int, at p: SourcePoint) throws {
        outputBytes += bytes
        guard outputBytes <= Self.outputLimit else { throw fail("Text output limit exceeded") }
        if pendingPoint?.file != p.file || pendingPoint?.line != p.line { flushText(); pendingPoint = p }
    }
    func assign(_ target: TeXSymbol, _ value: TeXMeaning, global requestedGlobal: Bool,
                applyingGlobalDefinitions: Bool = true, xeSlot: XeCharacterRun.Origin = .literal) {
        let global = applyingGlobalDefinitions ? assignmentIsGlobal(requestedGlobal) : requestedGlobal
        if case .active(let scalar) = target, (128...255).contains(scalar.value) {
            project.retainPhysicalEncoding()
        }
        state.definitions.pickupProbe?.approve(target, global: global, depth: saved.count)
        runningPagePacking?.recordMeaning(target, global: global)
        if tracksColumnShipouts, target == .control("dbltopfraction") || target == .control("dblfloatpagefraction") {
            markSpanningSettingsChanged(global: global)
        }
        if target == .control("@texttop"), case .macro = value { tracksColumnTopGlue = true }
        if case .macro(let macro) = value, macro.isOuter { hasDefinedOuterMacro = true }
        if target == .control("@currenvir"), !groups.isEmpty {
            // A collector may reopen its own group even when a parent
            // has the same name. Track assignment, not a change in value.
            if global {
                for i in groups.indices { groups[i].localEnvironmentName = false }
            } else {
                groups[groups.count - 1].localEnvironmentName = true
            }
        }
        let destination = TeXDefinitions.Destination(target, xeSlot: xeSlot)
        state.defineSymbol(destination, as: value, conditionalCode: conditionalCode)
        if state.implicitlyCreatedControls.contains(target) { state.implicitlyCreatedControls.remove(target) }
        if state.nativeNFSSFontCaches.contains(target) { state.nativeNFSSFontCaches.remove(target) }
        if global {
            for i in saved.indices {
                saved[i].defineSymbol(destination, as: value, conditionalCode: conditionalCode)
                if saved[i].implicitlyCreatedControls.contains(target) { saved[i].implicitlyCreatedControls.remove(target) }
                if saved[i].nativeNFSSFontCaches.contains(target) { saved[i].nativeNFSSFontCaches.remove(target) }
            }
        }
        if pageProfileActive && (target == .control("thepage") || target == .control("c@page") || target == .control("the")) {
            Self.updateDefinedPageFormat(in: &state, changed: target)
            if global { for i in saved.indices { Self.updateDefinedPageFormat(in: &saved[i], changed: target) } }
            emit(.pageNumberFormat(state.pageFormat))
        }
    }
    func symbolList(_ value: String, _ p: SourcePoint, rawUTF8: Bool = false) -> [TeXToken] {
        value.unicodeScalars.map { scalar in
            let category: Int
            if engineProfile == .pTeX, scalar.value >= 128, !rawUTF8,
               PTeXCharacters.internalCode(Int(scalar.value)) >= 0 {
                // pTeX keeps a Japanese token in the string produced by
                // meaning/string. jsclasses reads the EUC code back from it.
                category = state.categories.japaneseCategory(Int(scalar.value))
            } else { category = scalar == " " ? 10 : 12 }
            return TeXToken(symbol: .character(scalar, category), point: p,
                            spelling: rawUTF8 && !state.categories.readsLuaScalars && scalar.value >= 128 ? .utf8Scalar : .single)
        }
    }
    func spelledCharacters(_ value: String, of token: TeXToken, at point: SourcePoint) -> [TeXToken] {
        var result = symbolList(value, point, rawUTF8: token.spelling != .single)
        // An escape character is a TeX byte, including a non-ASCII escapechar.
        if token.symbol.name != nil, (0...255).contains(state.escapeCharacter), !result.isEmpty {
            result[0].spelling = .single
        }
        return result
    }
    func expandList(_ tokens: [TeXToken], use: ExpandedListUse = .ordinary) throws -> [TeXToken] {
        guard canNestExpansion() else { throw fail("Expansion nesting limit exceeded") }
        expansionDepth += 1
        let oldDepth = restrictedScanDepth
        if use != .ordinary { restrictedScanDepth += 1 }
        inputContext.suspend(&frames, at: point)
        defer {
            point = inputContext.resume(&frames)
            expansionDepth -= 1
            restrictedScanDepth = oldDepth
        }
        try push(tokens)
        return try expandedListBody(use: use, balanced: false)
    }

    // In an edef the end of the replacement text is determined as TeX
    // expands its input. An expansion may supply a brace to a nested scanner.
    func expandedListBody(use: ExpandedListUse, balanced: Bool) throws -> [TeXToken] {
        let oldCapture = refs.captureScanDepth
        if use == .macroReplacement { refs.captureScanDepth = restrictedScanDepth }
        defer { refs.captureScanDepth = oldCapture }
        var nesting = balanced ? 1 : 0
        var result: [TeXToken] = []
        while true {
            try returnEmptyTokenFrames(for: use == .caseConversion ? .any : .literal)
            // A literal name or a verified character-only replacement needs
            // no expansion or brace tracking. Copy the original tokens in
            // bounded slices, including their categories and source points.
            // Case conversion and the first token past the limit stay on raw().
            if use != .caseConversion, alignmentAllowsBatchRead,
               let frame = frames.last, frame.hasReadyToken,
               let count = frame.literalExpansionCount,
               count >= 2, count <= Self.cancellationInterval, count + result.count <= 250_000 {
                try JobDeadline.check()
                try spend()
                let old = frame.cursor
                point = frame.appendGroupSlice(until: old + count, to: &result)
                execution.preservePollDistance(afterReading: frame.cursor - old)
                continue
            }
            // Unindexed argument and mixed replacement frames can also
            // contain long spans of ordinary characters. Only use the
            // reader's inert ASCII fast path. Leave case conversion, the
            // token over the output limit and all frame actions to raw().
            if use != .caseConversion, let input = frames.last, input.hasReadyToken,
               input.token(at: input.cursor).indexableASCII != nil,
               try takeLiteralASCII(input, maximum: 250_000 - result.count, append: { token, _ in result.append(token) }) {
                continue
            }
            guard var t = try raw() else { break }
            if t.symbol == .loaderBoundary { throw fail("Incomplete expanded token list at loader boundary") }
            // In vertical mode an edef would expand the format's hidden
            // everypar setup. Do not save only the resulting noindent token.
            if !t.protected, t.symbol.name == "baren@raw@noindent", primitiveName(t) == "noindent" {
                throw fail("RawNoindent in an expanded token list is unsupported")
            }
            if !t.protected, primitiveName(t) == "baren@capturefixedtextfont"
                || (primitiveName(t) == "DeclareFixedFont" && !(engineProfile.isJapanese && pageProfileActive)) {
                throw fail("Fixed font capture in an expanded token list is unsupported")
            }
            if use != .ordinary && !t.protected, let command = primitiveName(t),
               command == "the" || command == "unexpanded" {
                if use == .macroReplacement, command == "unexpanded",
                   try transferUnexpandedMacroBody(to: &result) { continue }
                let list = try command == "the" ? theTokens(at: t.point) : generalText()
                for token in list {
                    // Macro bodies encode a literal parameter character as two
                    // markers. \\the inserts it verbatim, even before a digit.
                    if use == .macroReplacement && token.symbol.category == 6 { result.append(token) }
                    result.append(token)
                }
                guard result.count <= 250_000 else { throw fail("Expanded token list is too large") }
                continue
            }
            if use == .caseConversion, let end = caseMathEnd(for: t) {
                // The text layer leaves math unexpanded and unchanged. A
                // matching delimiter inside a braced math group is ordinary
                // content, as in the upstream token-list scanner.
                result.append(t)
                var mathDepth = 0
                while let next = try raw() {
                    if next.symbol == .loaderBoundary { throw fail("Incomplete case-conversion math at loader boundary") }
                    result.append(next)
                    if mathDepth == 0 && sameMeaning(next, end) { break }
                    if next.symbol.category == 1 { mathDepth += 1 }
                    if next.symbol.category == 2 { mathDepth -= 1 }
                    guard result.count <= 250_000 else { throw fail("Expanded token list is too large") }
                }
                continue
            }
            if use == .caseConversion && excludesCaseArgument(t) {
                result.append(t)
                // LaTeX's exclusion list protects the first braced argument.
                // A star or optional prefix is retained for the casing pass.
                while true {
                    let next = try take("braced argument of case-excluded command")
                    if next.symbol.category == 1 {
                        result += braceKeyArgument(try groupBody())
                        break
                    }
                    guard next.symbol.category != 2 else { throw fail("Missing braced argument of case-excluded command") }
                    result.append(next)
                    guard result.count <= 250_000 else { throw fail("Expanded token list is too large") }
                }
                guard result.count <= 250_000 else { throw fail("Expanded token list is too large") }
                continue
            }
            if use == .caseConversion && preservesCaseCommand(t) {
                // The inner case command determines the mapping inside its own argument.
            } else if use != .ordinary, case .macro(let macro)? = getMeaning(t), macro.isProtected {
                // An e-TeX protected control survives an expanded replacement or write.
            } else if try expandOne(t, listUse: use) { continue }
            if !t.protected && !isDefined(t.symbol) { throw fail("Undefined control sequence " + t.symbol.notation) }
            if balanced {
                if t.symbol.category == 1 { nesting += 1 }
                if t.symbol.category == 2 {
                    nesting -= 1
                    if nesting == 0 { return result }
                }
            }
            t.protected = false
            result.append(t)
            guard result.count <= 250_000 else { throw fail("Expanded token list is too large") }
        }
        if balanced { throw fail("Unexpected end of input while reading expanded replacement text") }
        return result
    }
    func scanText(_ tokens: [TeXToken], filename: Bool = false, consume: (String, Bool) -> Void) throws {
        try scanExpandedText(expandList(tokens), filename: filename, consume: consume)
    }
    func scanExpandedText(_ parsed: [TeXToken], filename: Bool = false, onRelax: (() -> Void)? = nil,
                          consume: (String, Bool) -> Void) throws {
        for t in parsed {
            if let x = t.symbol.literal, let cat = t.symbol.category, ([10,11,12].contains(cat) || cat >= 16 || (filename && x == "_" && cat == 8)) { consume(x, false) }
            else if case .control(let name) = t.symbol, ["%", "#", "$", "_", "&", "{", "}", " "].contains(name) { consume(name, name == " ") }
            else if let onRelax, primitiveName(t) == "relax" { onRelax() }
            else if t.symbol.category != 1 && t.symbol.category != 2 { throw fail("Expected text, found " + t.symbol.notation) }
        }
    }
    func textValue(_ tokens: [TeXToken]) throws -> String {
        var result = ""
        try scanText(tokens) { text, _ in result += text }
        return result
    }
    // Names, keys and file paths still use the strict scanner.
    func displayTextArgument() throws -> DisplayText {
        var segments = [String]()
        var part = ""
        try scanExpandedText(expandList(argument()), onRelax: {
            segments.append(part)
            part = ""
        }) { text, _ in part += text }
        segments.append(part)
        return DisplayText(segments)
    }

    func runningHeadArgument() throws -> RunningHeadText {
        var result = RunningHeadText()
        var separator = 0
        try scanText(argument()) { character, control in
            result.text += character
            if character == " " {
                if control { result.controlSpaces.insert(separator) }
                separator += 1
            }
        }
        return result
    }

    func textArg() throws -> String { try textValue(argument()) }

    /// Package and input filenames accept a literal subscript character. In
    /// ordinary document text the same token keeps its mathematical meaning.
    func filenameArgument() throws -> String { try filenameText(argument()) }

    func filenameText(_ tokens: [TeXToken]) throws -> String {
        var result = ""
        try scanText(tokens, filename: true) { text, _ in result += text }
        return result
    }

    func macroCall(_ m: TeXMacro, ordinaryExecution: Bool = false) throws {
        if m.readsReferenceRecord { refs.used = true }
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        if let specification = m.documentArguments {
            // The non-expandable argument grabber starts a group before
            // scanning. Pure expansion and the mandatory-only forwarding
            // path do not interrupt ligatures or font kerns.
            if ordinaryExecution, m.isProtected { textGroupBoundary() }
            let values = try readDocumentArguments(specification, expandable: !m.isProtected)
            try pushExpansion(replacingParameters(in: m.body.tokens(in: self), arguments: values))
            return
        }
        for t in m.prefix {
            let input = try take("macro prefix")
            guard input.symbol == t.symbol else { throw fail("Macro prefix does not match") }
            if input.symbol.category == 1 { undoAlignmentBraceRead(input) }
        }
        var args: [[TeXToken]] = []
        var balancedArguments: UInt16 = 0, paragraphFreeArguments: UInt16 = 0
        var captured = CapturedArgumentLiterals()
        var markerFree: UInt16 = 0
        for (i, delim) in m.delimiters.enumerated() {
            if i == 0, let fallback = m.optionalFirst {
                let value = try option() ?? fallback
                if !m.isLong {
                    for token in value { try checkArgumentParagraph(token, allowed: false) }
                }
                args.append(value)
            } else {
                // Track delimiter candidates independently of ASCII names.
                // Multi-token separators never certify a name, and a failed
                // candidate invalidates all provisional positions below.
                var literal = ArgumentSpelling(capturing: delim.count <= 1 && i < 16,
                                               checkingMarkers: delim.isEmpty && i < 16 && m.groupIndex != nil)
                if i < 16 { literal.delimiters = ArgumentDelimiters() }
                let value = try delim.isEmpty
                    ? argument(allowParagraph: m.isLong, literal: &literal, macroParameter: true)
                    : delimitedArgument(delim, allowParagraph: m.isLong, literal: &literal)
                args.append(value)
                if value.count >= 5, let proof = literal.delimiters, proof.limit >= 5 || !proof.nested.isEmpty {
                    captured.delimiters[i + 1] = proof
                }
                if literal.markerFree { markerFree |= UInt16(1) << i }
                if let name = literal.complete(count: value.count) {
                    captured.names[i + 1] = name
                } else if i < 16, let view = literal.view {
                    captured.views[i + 1] = view
                }
            }
            // Both readers establish balanced contents. A brace delimiter
            // can itself consume a grouping token, and optional fallbacks
            // may come from an internal caller rather than either reader.
            if i < 16, !(i == 0 && m.optionalFirst != nil),
               !delim.contains(where: { $0.symbol.category == 1 || $0.symbol.category == 2 }) {
                balancedArguments |= UInt16(1) << i
                // A partially matched paragraph delimiter can be retained
                // even by a non-long reader. Do not certify that case.
                if !m.isLong, !delim.contains(where: { $0.symbol == .control("par") }) {
                    paragraphFreeArguments |= UInt16(1) << i
                }
            }
        }
        if ordinaryExecution, let program = m.lookahead, let body = m.body.plain,
           m.prefix.isEmpty, m.optionalFirst == nil, !m.isOuter, !m.isProtected,
           assignmentPrefixes.isEmpty, afterAssignmentToken == nil,
           !hasDefinedOuterMacro, restrictedScanDepth == 1, primitiveAlignmentEntry == nil,
           tabularCellDepth == nil, nfssBodyAcquisition == nil, !synchronizesControlInput {
            try JobDeadline.check()
            switch program {
            case .prepare:
                if Self.cancellationInterval >= 256, m.delimiters.allSatisfy({ $0.isEmpty }),
                   let values = try preparedLookahead(body, args) {
                    // Each assignment still consumes work. Two pairs of braces
                    // and the two payloads are no longer copied and re-read.
                    try spend()
                    let reads = 12 + (args[1].isEmpty ? 0 : 1) + (args[2].isEmpty ? 0 : 1)
                    execution.preservePollDistance(afterReading: reads - 2)
                    try spend()
                    try spend()
                    // The two macros own the original argument arrays, and the tail
                    // borrows the fixed definition. No flat replacement was allocated.
                    try installTokenFrame(TeXFrame(TeXTokenSegments([body[17...]])), newlyAllocated: 0)
                    assign(body[1].symbol, values.test, global: false)
                    assign(body[6].symbol, .macro(values.yes), global: false)
                    assign(body[12].symbol, .macro(values.no), global: false)
                    point = body[16].point
                    return
                }
            case .select:
                if Self.cancellationInterval >= 16, args.isEmpty, let choice = selectedAssignment(body) {
                    try spend()
                    // Sixteen reads disappeared. Four remain on the frame.
                    execution.preservePollDistance(afterReading: 17 - choice.tests)
                    if choice.tests == 2 { try spend() }
                    try installTokenFrame(choice.frame, newlyAllocated: 0)
                    return
                }
            }
        }
        // Validation proved the entire body contains no parameter marker.
        // Still scan all arguments, including unused ones, before sharing it.
        if m.branchLiterals != nil || m.hasLongLiteralBody {
            try JobDeadline.check()
            try installTokenFrame(TeXFrame(fixedBodyOf: m), newlyAllocated: 0)
        } else if let segments = m.body.segments, m.appendUnexpandedTokenCount == segments.count {
            // No literal markers need decoding. The entire encoded body
            // is already a valid replacement frame.
            try JobDeadline.check()
            try installTokenFrame(TeXFrame(segments), newlyAllocated: 0)
        } else {
            try installMacroReplacement(m.body.tokens(in: self), arguments: args,
                balancedArguments: balancedArguments, paragraphFreeArguments: paragraphFreeArguments,
                argumentLiterals: captured)
        }
        frames.last?.bindConditionalEdges(of: m, arguments: args, literals: captured,
                                          controlProof: skippedControlProof)
        if let index = m.fixedList, let frame = frames.last, frame.cursor == 0,
           frame.tokens.count == index.count, frame.tokenCount == index.count {
            frame.fixedList = index
        }
        if let index = m.groupIndex, let frame = frames.last {
            frame.verifiedGroups = index.bind(args, balanced: balancedArguments,
                                              paragraphFree: paragraphFreeArguments, size: frame.tokenCount,
                                              markerFree: markerFree)
        }
    }

    func installMacroReplacement(_ body: [TeXToken], arguments: [[TeXToken]],
                                 balancedArguments: UInt16 = 0, paragraphFreeArguments: UInt16 = 0) throws {
        try installMacroReplacement(body, arguments: arguments, balancedArguments: balancedArguments,
                                    paragraphFreeArguments: paragraphFreeArguments, argumentLiterals: CapturedArgumentLiterals())
    }

    private func installMacroReplacement(_ body: [TeXToken], arguments: [[TeXToken]],
                                         balancedArguments: UInt16, paragraphFreeArguments: UInt16,
                                         argumentLiterals: CapturedArgumentLiterals) throws {
        try JobDeadline.check()
        func install(_ frame: TeXFrame, allocating count: Int = 0) throws {
            // Empty replacements leave the caller on top of the stack. Bind
            // only to this fresh frame, even if no tokens will be pushed.
            frame.bindArgumentLiterals(argumentLiterals)
            try installTokenFrame(frame, newlyAllocated: count)
        }
        // Argument scanning has already retained token categories, source
        // points and protection flags. A body consisting only of #n returns
        // exactly that scanned array; rebuilding it allocates no new meaning.
        if body.count == 2, body[0].symbol.category == 6,
           body[1].symbol.category != 6,
           let literal = body[1].symbol.literal, let index = Int(literal),
           index > 0, index <= arguments.count {
            let argument = arguments[index - 1]
            guard argument.count <= 250_000 else { throw fail("Macro invocation is too large") }
            let frame = TeXFrame(argument)
            frame.retainBalancedArgument(argument, index: index, offset: 0,
                balanced: balancedArguments, paragraphFree: paragraphFreeArguments)
            try install(frame)
            return
        }
        // Constant bodies may consume arguments without using them. Scanning
        // those arguments above still performs all prefix, delimiter, outer
        // and paragraph checks. Share the existing body only after that scan.
        guard let marker = body.firstIndex(where: { $0.symbol.category == 6 }) else {
            try installTokenFrame(body, newlyAllocated: 0)
            return
        }
        if marker + 1 < body.count,
           !body[(marker + 1)...].contains(where: { $0.symbol.category == 6 }),
           let literal = body[marker + 1].symbol.literal, let index = Int(literal),
           index > 0, index <= arguments.count {
            let argument = arguments[index - 1]
            // Match replacingParameters at its parameter insertion point.
            // Literal tokens after that point keep the existing body bound.
            guard marker + argument.count <= 250_000 else { throw fail("Macro invocation is too large") }
            let splice = TeXTokenSplice(body: body, marker: marker, argument: argument)
            let frame = TeXFrame(splice)
            frame.retainBalancedArgument(argument, index: index, offset: marker,
                balanced: balancedArguments, paragraphFree: paragraphFreeArguments)
            try install(frame)
            return
        }
        if let frame = try segmentedMacroReplacement(body, arguments: arguments,
            balancedArguments: balancedArguments, paragraphFreeArguments: paragraphFreeArguments) {
            try install(frame)
            return
        }
        // Small or highly fragmented replacements still allocate the entire
        // result and retain the corresponding cumulative token charge.
        // The ranges only certify arguments that a reader already scanned;
        // they do not certify literal body tokens or internal caller values.
        var segments: [Int: BalancedMacroArgument] = [:]
        let replacement = try replacingParameters(in: body, arguments: arguments,
            balancedArguments: balancedArguments, paragraphFreeArguments: paragraphFreeArguments,
            segments: &segments)
        let frame = TeXFrame(replacement)
        frame.balancedArguments = segments
        try install(frame, allocating: replacement.count)
    }

    // Scan inert characters in an unindexed token list without reentering
    // the full input reader. Do not cross frames or read a possible delimiter.
    // Leave enough headroom for all the individual reads near the hard limit.
    private func takeLiteralASCII(_ frame: TeXFrame, before delimiter: TeXSymbol? = nil,
                                  maximum: Int = EngineJob.cancellationInterval,
                                  append: (TeXToken, UInt8) -> Void) throws -> Bool {
        guard frame.hasReadyToken, alignmentAllowsBatchRead, nfssBodyAcquisition == nil else { return false }
        let start = frame.cursor
        let limit = min(maximum, Self.cancellationInterval, frame.tokenCount - start)
        guard limit >= 2, execution.available(before: inputBudget.stepLimit) >= limit else { return false }
        while frame.cursor - start < limit {
            let token = frame.token(at: frame.cursor)
            guard let byte = token.indexableASCII, token.symbol != delimiter else { break }
            let read = frame.cursor - start
            if read == 0 { try spend() }
            else if read == execution.untilPoll {
                point = frame.token(at: frame.cursor - 1).point
                try execution.checkInteriorPoll(afterReading: read)
            }
            append(token, byte)
            frame.cursor += 1
        }
        guard frame.cursor != start else { return false }
        point = frame.token(at: frame.cursor - 1).point
        execution.preservePollDistance(afterReading: frame.cursor - start)
        return true
    }

    func delimitedArgument(_ delimiter: [TeXToken], allowParagraph: Bool) throws -> [TeXToken] {
        var literal = ArgumentSpelling()
        return try delimitedArgument(delimiter, allowParagraph: allowParagraph, literal: &literal)
    }

    private func delimitedArgument(_ delimiter: [TeXToken], allowParagraph: Bool,
                                   literal: inout ArgumentSpelling) throws -> [TeXToken] {
        // Only prefixes of two or more tokens can have a nonempty proper
        // border. A one- or two-token delimiter needs no fallback table.
        var fallback: [Int] = []
        var matched = 0
        if delimiter.count > 2 {
            // A suffix of a failed partial match may already start the next
            // delimiter (e.g. aabab). Construct its prefix table only here.
            try spend(delimiter.count)
            fallback = [Int](repeating: 0, count: delimiter.count)
            for i in 1..<delimiter.count {
                let symbol = delimiter[i].symbol
                while matched > 0 && delimiter[matched].symbol != symbol { matched = fallback[matched - 1] }
                if delimiter[matched].symbol == symbol { matched += 1 }
                fallback[i] = matched
            }
        }
        matched = 0
        let argumentLimit = 250_000
        var found: [TeXToken] = []
        var depth = 0
        var groups = 0, bodyStart = 0
        while true {
            try returnEmptyTokenFrames()
            if matched == 0, depth == 0, let frame = frames.last, let fixed = frame.fixedList,
               !hasDefinedOuterMacro, alignmentAllowsBatchRead, frame.reader == nil,
               frame.optionExecution == nil, found.first?.symbol.category != 1 {
                let start = frame.cursor
                let count = fixed.positions.prefix(before: delimiter, in: frame.tokens, from: start) - start
                if count >= 5, count + found.count < argumentLimit, try canReadGroup(frame, count: count) {
                    try JobDeadline.check()
                    try spend()
                    if found.isEmpty { literal.delimiters?.inherit(fixed.positions, from: start, count: count) }
                    else { literal.delimiters?.bulk(frame, count: count, at: found.count) }
                    literal.append(count, from: frame)
                    point = frame.appendGroupSlice(until: start + count, to: &found)
                    execution.preservePollDistance(afterReading: count)
                    continue
                }
            }
            if matched == 0, let frame = frames.last, frame.reader == nil,
               frame.optionExecution == nil, alignmentAllowsBatchRead, nfssBodyAcquisition == nil {
                // A delimiter can only start at outer depth. The interior of a
                // verified literal group or a balanced substitution is opaque
                // here, including delimiters and nested parameter material.
                if depth > 0, !hasDefinedOuterMacro {
                    let start = frame.cursor
                    let segment = frame.balancedArguments[start]
                    if let count = segment?.tokens.count ?? frame.verifiedGroupLength(allowParagraph: allowParagraph),
                       count >= 4, count + found.count < argumentLimit,
                       allowParagraph || segment?.paragraphFree != false {
                        let end = start + count
                        while frame.cursor < end {
                            try JobDeadline.check()
                            try spend()
                            let old = frame.cursor
                            let stop = min(end, old + Self.cancellationInterval)
                            point = frame.appendGroupSlice(until: stop, to: &found)
                            execution.preservePollDistance(afterReading: frame.cursor - old)
                        }
                        continue
                    }
                }
                // Do not hide the number of outer groups if TeX could
                // strip a single enclosing pair from the result.
                if depth == 0, !hasDefinedOuterMacro {
                    let count = frame.delimiterPrefix(before: delimiter, after: found,
                                                      allowParagraph: allowParagraph, limit: argumentLimit,
                                                      capture: &literal.delimiters)
                    if count > 0 {
                        literal.append(count, from: frame)
                        let end = frame.cursor + count
                        while frame.cursor < end {
                            try JobDeadline.check()
                            try spend()
                            let old = frame.cursor
                            let stop = min(end, old + Self.cancellationInterval)
                            point = frame.appendGroupSlice(until: stop, to: &found)
                            execution.preservePollDistance(afterReading: frame.cursor - old)
                        }
                        continue
                    }
                }
                let count = frame.literalCount(before: delimiter[0].symbol, nested: depth > 0)
                if count >= 2, count + found.count < argumentLimit, count <= Self.cancellationInterval {
                    try JobDeadline.check()
                    try spend()
                    let start = frame.cursor
                    if depth == 0 { literal.delimiters?.bulk(frame, count: count, at: found.count) }
                    literal.append(count, from: frame)
                    point = frame.appendGroupSlice(until: start + count, to: &found)
                    if frame.cursor != start + count { literal = ArgumentSpelling() }
                    execution.preservePollDistance(afterReading: frame.cursor - start)
                    continue
                }
                // Observe each literal just as the scalar matcher does.
                // Inside braces, even the first delimiter symbol is inert.
                if try takeLiteralASCII(frame, before: depth == 0 ? delimiter[0].symbol : nil,
                                        maximum: argumentLimit - 1 - found.count, append: { token, _ in
                    if depth == 0 { literal.delimiters?.observe(token, at: found.count) }
                    literal.append(token)
                    found.append(token)
                }) { continue }
            }
            let token = try take("delimited macro argument")
            guard found.count < argumentLimit else { throw fail("Runaway delimited macro argument") }
            found.append(token.storedToken)
            if depth == 0 {
                // A failed candidate makes its pending tokens part of
                // the argument. They were never individually certified.
                if matched > 0, token.symbol != delimiter[matched].symbol { literal = ArgumentSpelling() }
                while matched > 0 && token.symbol != delimiter[matched].symbol {
                    matched = matched == 1 ? 0 : fallback[matched - 1]
                }
                if token.symbol == delimiter[matched].symbol {
                    matched += 1
                    if matched == delimiter.count {
                        found.removeLast(matched)
                        if token.symbol.category == 1 { undoAlignmentBraceRead(token) }
                        break
                    }
                    continue
                }
            }
            if depth == 0 { literal.delimiters?.observe(token, at: found.count - 1) }
            literal.append(token)
            // TeX treats a paragraph token already matched against a delimiter
            // as ordinary argument material if a later token breaks that match.
            try checkArgumentParagraph(token, allowed: allowParagraph)
            if token.symbol.category == 1 {
                if depth == 0 {
                    groups += 1
                    bodyStart = found.count
                }
                depth += 1
            } else if token.symbol.category == 2 {
                guard depth > 0 else { throw fail("Runaway delimited macro argument") }
                depth -= 1
                if depth == 0 { literal.delimiters?.group(bodyStart, closedAt: found.count - 1) }
            }
        }
        if groups == 1 && found.first?.symbol.category == 1 && found.last?.symbol.category == 2 {
            literal.delimiters = nil
            return Array(found.dropFirst().dropLast())
        }
        return found
    }

    func replacingParameters(in body: [TeXToken], arguments args: [[TeXToken]]) throws -> [TeXToken] {
        var segments: [Int: BalancedMacroArgument] = [:]
        return try replacingParameters(in: body, arguments: args, balancedArguments: 0,
            paragraphFreeArguments: 0, segments: &segments)
    }

    private func replacingParameters(in body: [TeXToken], arguments args: [[TeXToken]],
                                     balancedArguments: UInt16, paragraphFreeArguments: UInt16,
                                     segments: inout [Int: BalancedMacroArgument]) throws -> [TeXToken] {
        var result: [TeXToken] = [], i = 0
        while i < body.count {
            let t = body[i]; i += 1
            if t.symbol.category == 6 {
                guard i < body.count else { throw fail("Trailing parameter marker") }
                let key = body[i]; i += 1
                if key.symbol.category == 6 { result.append(key); continue }
                guard let s = key.symbol.literal, let n = Int(s), n > 0 && n <= args.count else {
                    throw fail("Invalid parameter in macro body")
                }
                guard result.count + args[n-1].count <= 250_000 else { throw fail("Macro invocation is too large") }
                if n <= 16, balancedArguments & (UInt16(1) << (n - 1)) != 0, args[n - 1].count > 1 {
                    segments[result.count] = BalancedMacroArgument(tokens: args[n - 1], parameter: UInt8(n),
                        paragraphFree: paragraphFreeArguments & (UInt16(1) << (n - 1)) != 0)
                }
                result.append(contentsOf: args[n-1])
            } else { result.append(t) }
        }
        return result
    }
    // The lightweight document interface offers link shortcuts. External
    // class and package code instead probes, defines or saves these names
    // before hyperref is loaded. A real definition always takes precedence.
    private func hidesImplicitLink(_ symbol: TeXSymbol) -> Bool {
        guard !loader.stack.isEmpty, !usesBuiltinDocumentClass else { return false }
        switch symbol {
        case .control("hyperlink"), .control("hypertarget"), .control("href"): return true
        default: return false
        }
    }

    func getMeaning(_ t: TeXToken, skipped: Bool = false) -> TeXMeaning? {
        if t.alignmentEnd { return nil }
        if t.frozenRelax { return .alias(.control("relax")) }
        if case .character = t.symbol { return nil }
        if case .fontIdentifier(_, let font) = t.symbol {
            return font.map(TeXMeaning.textFont) ?? .alias(.control("nullfont"))
        }
        if t.observesLastPage {
            refs.observedLastPage = true
        }
        if let definition = state.definitions.lookup(t, skipped: skipped) { return definition }
        return hidesImplicitLink(t.symbol) ? .undefined : nil
    }

    func expandOne(_ t: TeXToken, deferBranchAt depth: Int? = nil, ordinaryExecution: Bool = false,
                   listUse: ExpandedListUse? = nil) throws -> Bool {
        if t.protected || t.frozenRelax || t.alignmentEnd { return false }
        if case .character = t.symbol { return false }
        guard canNestExpansion() else { throw fail("Expansion nesting limit exceeded") }
        expansionDepth += 1
        defer { expansionDepth -= 1 }
        if let meaning = getMeaning(t) {
            switch meaning {
            case .noexpandRelax, .textFont, .japaneseFont, .mathCharacterConstant, .characterConstant, .japaneseCharacterConstant, .dimensionRegister, .countRegister, .skipRegister, .muSkipRegister, .tokenRegister: return false
            case .macro(let m):
                // A package can intercept all four arguments during expansion.
                // Otherwise leave the original token and raw message intact for
                // the Unicode and graphic diagnostics in the interpreter.
                if m.usesKernelErrorHandler,
                   try hasKernelMeaning(controlToken("GenericError"), named: "GenericError"),
                   try hasKernelMeaning(controlToken("GenericError "), named: "GenericError ") {
                    return false
                }
                // Preserve the normal list writer for a copy of the
                // kernel macro too. Patched copies run their actual body.
                if ordinaryExecution, m.isLong, m.delimiters.count == 2,
                   m.body.first?.symbol == .control("protected@write"),
                   try hasKernelMeaning(t, named: "addtocontents") {
                    try push([TeXToken(symbol: .control("baren@addtocontents"), point: t.point)])
                    return true
                }
                if ordinaryExecution, try executeUnexpandedMacroAppend(t, macro: m) {
                    state.definitions.pickupProbe?.reject()
                    return true
                }
                do {
                    if ordinaryExecution, try executeTokenListDefinition(t, macro: m) {
                        state.definitions.pickupProbe?.reject()
                        return true
                    }
                    if ordinaryExecution, try executeTokenRegisterAssignment(t, macro: m) {
                        state.definitions.pickupProbe?.reject()
                        return true
                    }
                    try macroCall(m, ordinaryExecution: ordinaryExecution)
                } catch let error as InterruptedMacroArgument {
                    // TeX abandons the incomplete call and rereads its par.
                    // An inserted recovery line runs before that reread.
                    try push([error.paragraph])
                    try recover(error.diagnostic)
                    return true
                }
                if ordinaryExecution, t.symbol == .control("@gnewline"), verticalBoxLevels.isEmpty,
                   !inRestrictedHorizontalBox, primitiveAlignmentEntry == nil, tabularCellDepth == nil,
                   try hasKernelMeaning(t, named: "@gnewline") {
                    frames.last?.kernelTextBreak = true
                }
                if let opener = m.kernelDisplayOpener {
                    // The robust command and its body can be saved or replaced
                    // independently. Only executing the kernel body supplies
                    // the vertical-mode prefix. Keep a wrapper's calling site.
                    let site = frames.last { $0.displayDelimiterSite != nil }?.displayDelimiterSite
                    frames.last?.displayDelimiterSite = site ?? t.point
                    frames.last?.kernelDisplayPrefix = opener == .implementation
                } else if t.symbol == .control("["), !m.body.isEmpty {
                    frames.last?.displayDelimiterSite = t.point
                }
                return true
            case .undefined:
                try recover(fail("Undefined control sequence " + t.symbol.notation))
                return true
            case .alias(let original):
                return try expandPrimitive(original, at: t.point, deferBranchAt: depth, listUse: listUse,
                                           ordinaryExecution: ordinaryExecution, input: t.symbol)
            }
        }
        if try expandPrimitive(t.symbol, at: t.point, deferBranchAt: depth, listUse: listUse,
                               ordinaryExecution: ordinaryExecution) { return true }
        if interaction != nil, t.symbol != .loaderBoundary, !isDefined(t.symbol) {
            try recover(fail("Undefined control sequence " + t.symbol.notation))
            return true
        }
        return false
    }
    func expandPrimitive(_ symbol: TeXSymbol, at p: SourcePoint, deferBranchAt depth: Int?,
                         listUse: ExpandedListUse?, ordinaryExecution: Bool, input: TeXSymbol? = nil) throws -> Bool {
        guard let name = symbol.primitiveSpelling else { return false }
        state.definitions.pickupProbe?.primitive(name, conditions: conditions.count)
        // A conditional can be waiting for a number while an inner \number
        // or \the expands. Leave its delimiter on the input until that
        // conditional has installed its branch, including through \let aliases.
        if (conditions.last?.branch == .scanning || depth == conditions.count), ["fi","else","or"].contains(name) {
            // TeX inserts a frozen relax when a branch delimiter is expanded
            // before its condition has finished scanning the operands.
            try push([TeXToken(symbol: .control("relax"), point: p, frozenRelax: true), TeXToken(symbol: input ?? symbol, point: p)])
            return true
        }
        if let type = conditionalCode(name) {
            try evaluateCondition(name, type: type, depth: depth, from: p.file)
            return true
        }
        // Keep frequently expanded TeX controls out of the much larger
        // dispatch for format helpers and engine-specific extensions.
        switch name {
        case "relax", "let", "def", "edef", "global", "endgroup", "begingroup", "hbox", "advance":
            // Frequent unexpandable controls still reach the interpreter.
            // This is after resolving the current meaning and its aliases.
            return false
        case "directlua":
            guard let execute = experimentalLuaChunk else {
                // A closed child inherits name lookup and scalar input but
                // cannot call Lua with a different job's register state.
                if state.categories.readsLuaScalars {
                    throw fail("Unsupported directlua execution context", at: p)
                }
                return false
            }
            // The braced form is expandable. Complete its side effects
            // now, including in an edef or as an expandafter operand.
            try runExperimentalLua(execute, at: p, mayRunTokens: ordinaryExecution && expansionDepth == 1)
            return true
        case "noexpand":
            let oldDepth = restrictedScanDepth
            restrictedScanDepth = 0
            defer { restrictedScanDepth = oldDepth }
            // Keep the one-read marker on its own frame. It cannot enter
            // a verified replacement or a bulk-copied argument segment.
            var t = try take("noexpand operand")
            switch t.symbol {
            case .control, .xeControl, .active: t.protected = true
            default: break
            }
            try push([t]); return true
        case "expandafter":
            let (first, next) = try scanOperandPair() ??
                (take("expandafter first operand"), take("expandafter second operand"))
            guard canNestExpansion() else { throw fail("expandafter nesting limit exceeded") }
            expansionDepth += 1
            defer { expansionDepth -= 1 }
            if try !expandOne(next, deferBranchAt: depth) {
                if !next.protected, !next.frozenRelax, !isDefined(next.symbol) {
                    try recover(fail("Undefined control sequence " + next.symbol.notation, at: next.point))
                } else { try putBackExpanded(next) }
            }
            try putBackExpanded(first); return true
        case "csname":
            let key = try scanControlName(deferBranchAt: depth)
            ensureControlName(key)
            try push([key]); return true
        case "or":
            guard conditions.last?.branch == .caseBranch else { throw fail("Unexpected or") }
            try skipBranch(stopAtElse: false); return true
        case "else":
            guard let active = conditions.last?.branch, active != .elseBranch else { throw fail("Unexpected else") }
            try skipBranch(stopAtElse: false); return true
        case "fi":
            guard conditions.popLast() != nil else { throw fail("Unexpected fi") }
            return true
        case "Uchar" where usesXeTokens, "Ucharcat" where usesXeTokens:
            let code = try integer(deferBranchAt: depth)
            // A surrogate is in XeTeX's numeric range but cannot be a
            // token in this job. Do not turn it into a replacement glyph.
            guard let scalar = Unicode.Scalar(code) else {
                throw fail("Invalid XeTeX Unicode scalar: \(code)", at: p)
            }
            let category: Int
            if name == "Ucharcat" {
                category = try integer(deferBranchAt: depth)
                switch category {
                case 1...4, 6...8, 10...13: break
                default: throw fail("Invalid XeTeX Ucharcat category: \(category)", at: p)
                }
            } else {
                category = scalar == " " ? 10 : 12
            }
            // This is a token, not input to the line reader. In particular,
            // a category-10 token can have a character code other than 32.
            let generated: TeXSymbol = category == 13 ? .active(scalar) : .character(scalar, category)
            try pushExpansion([TeXToken(symbol: generated, point: p)])
            return true
        case "number":
            try push(symbolList(String(try integer(deferBranchAt: depth)),p))
            return true
        case "the":
            let tokens = try theTokens(at: p, deferBranchAt: depth)
            guard !tokens.isEmpty else { return true }
            let frame = TeXFrame(tokens)
            try installTokenFrame(frame, newlyAllocated: tokens.count)
            if (3...64).contains(tokens.count) {
                try JobDeadline.check()
                // Charge this bounded inspection, which consumes no input.
                // Keep the next text-batch boundary at the same raw token.
                guard try execution.chargeInspection(limit: inputBudget.stepLimit) else {
                    throw fail("TeX execution limit exceeded")
                }
                frame.indexShortRegisterText()
            }
            return true
        default:
            return try expandExtendedPrimitive(name, at: p, deferBranchAt: depth, listUse: listUse)
        }
    }

    private func expandExtendedPrimitive(_ name: String, at p: SourcePoint, deferBranchAt depth: Int?,
                                         listUse: ExpandedListUse?) throws -> Bool {
        switch name {
        case "baren@nofloatregister":
            // Numeric scans must fail before consuming a register number.
            throw fail("This float has no inspectable box register", at: p)
        case "DeclareFixedFont" where !(engineProfile.isJapanese && pageProfileActive):
            try expandFixedTextFontDeclaration()
            return true
        case "jis", "kuten", "euc", "sjis", "ucs", "toucs", "tojis", "kansuji":
            guard engineProfile.isJapanese else { return false }
            try expandJapanese(name, at: p, depth: depth)
            return true
        case "fontname":
            let token = try expandedOperand("current font")
            if primitiveName(token) == "nullfont" { try push(symbolList("nullfont", p)); return true }
            if let register = primitiveName(token), ["textfont", "scriptfont", "scriptscriptfont"].contains(register) {
                var description = "nullfont"
                if let physical = try selectedMathFamily(register, depth: depth) {
                    description = physical.name
                    if physical.size != physical.metrics.designSizeSP { description += " at " + printScaled(physical.size) }
                }
                try push(symbolList(description, p))
                return true
            }
            if case .textFont(let font)? = getMeaning(token) {
                try push(symbolList(try physicalFontDescription(font), p))
                return true
            }
            if engineProfile.isJapanese {
                if case .japaneseFont(let font)? = getMeaning(token) {
                    try push(symbolList(japaneseFontDescription(font), p))
                    return true
                }
                let selector = primitiveName(token)
                if selector == "jfont" || selector == "tfont" {
                    let font = selector == "jfont" ? state.japaneseHorizontalFont : state.japaneseVerticalFont
                    try push(symbolList(font.map(japaneseFontDescription) ?? "nullfont", p))
                    return true
                }
            }
            guard primitiveName(token) == "font" else { throw fail("Fontname requires the selected text font") }
            try push(symbolList(try selectedFontName(), p))
            return true
        case "baren@fpparse":
            try expandFloatingPointLiteral()
            return true
        case "baren@fpdecimal":
            try expandFloatingPointDecimal()
            return true
        case "baren@clistsanitize":
            try expandExplClistSanitize()
            return true
        case "baren@zerointstep":
            try expandExplIntegerStepError()
            return true
        case "baren@clistwrap":
            try expandExplClistWrap()
            return true
        case "baren@badvariable":
            throw fail("Undefined expl3 variable: " + (try spellTokens(argument())))
        case "baren@keyvalerror":
            try expandExplKeyValueError()
            return true
        case "baren@keyexists":
            try expandFormatKeyExistence()
            return true
        case "baren@filelookup":
            try expandExplFileLookup()
            return true
        case "baren@filename":
            try expandExplFileName(deferBranchAt: depth)
            return true
        case "baren@trimspaces":
            let tokens = try argument()
            // The result of tl_trim_spaces:n stays unexpanded in an edef.
            let trimmed = tokens.drop(while: { $0.symbol == .character(" ", 10) })
            let last = trimmed.lastIndex(where: { $0.symbol != .character(" ", 10) })
            let result = last.map { Array(trimmed[...$0]) } ?? []
            try push([controlToken("unexpanded")] + braceKeyArgument(result))
            return true
        case "baren@strcase", "baren@strcasef", "baren@strcasetf", "baren@strcasevf":
            try stringCase(variable: name == "baren@strcasevf", success: name == "baren@strcasetf",
                           fallback: name != "baren@strcase")
            return true
        case "baren@strlowercase", "baren@struppercase", "baren@strcasefold":
            try expandStringCase(name == "baren@struppercase" ? .upper : name == "baren@strcasefold" ? .fold : .lower, at: p)
            return true
        case "baren@textcaseaux":
            let mode = try spellTokens(expandList(argument()))
            let options = try argument()
            guard options.allSatisfy({ $0.symbol.category == 10 }) else {
                throw fail("Locale options in text case conversion are unsupported")
            }
            guard ["upper", "lower", "uppercase", "lowercase"].contains(mode) else {
                throw fail("Unsupported text case conversion: " + mode)
            }
            let tokens = try expandList(argument(), use: .caseConversion)
            try observeLaTeXCaseConversionForT1(tokens, at: p)
            try pushExpansion(casedHeadTokens(tokens, uppercase: mode.hasPrefix("upper")))
            return true
        case "tabular", "endtabular":
            // Classes may prepend or append to these public kernel macros. A
            // direct call must keep its original source site for table errors.
            let command: String
            if pageProfileActive, !usesBuiltinDocumentClass, engineProfile.usesPDFTeXPrimitives, fontProfile == .computerModern {
                command = name == "tabular" ? "baren@formattabular" : "baren@endformattabular"
            } else {
                command = name == "tabular" ? "baren@begintabular" : "baren@endtabular"
            }
            try push([TeXToken(symbol: .control(command), point: p)])
            return true
        case "baren@propitem", "baren@propin":
            try lookupProperty(chooseBranch: name == "baren@propin")
            return true
        case "baren@streq", "baren@streqv":
            try selectStringBranch(variable: name == "baren@streqv")
            return true
        case "baren@boolexpr", "baren@dimcompare":
            let matches = try name == "baren@boolexpr" ? explBoolean() : explDimensionComparison()
            let selector = name == "baren@boolexpr"
                ? (matches ? "use_i:nn" : "use_ii:nn")
                : (matches ? "@firstoftwo" : "@secondoftwo")
            try push([controlToken(selector)])
            return true
        case "expanded":
            let result = try expandList(generalText(deferBranchAt: depth), use: .expandedText)
            try pushExpansion(result)
            return true
        case "IfBlankTF":
            let tokens = try argument()
            let name = tokens.allSatisfy { $0.symbol.category == 10 } ? "@firstoftwo" : "@secondoftwo"
            try push([controlToken(name)])
            return true
        case "baren@novalue", "baren@novaluepredicate":
            let missing = try argument().map(\.symbol) == Self.noValueSymbols
            let selected = name == "baren@novaluepredicate"
                ? (missing ? "c_true_bool" : "c_false_bool")
                : (missing ? "@firstoftwo" : "@secondoftwo")
            try push([controlToken(selected)])
            return true
        case "baren@ifdocumentcommand":
            let input = try argument()
            guard input.count == 1 else { throw fail("Expected a single command token") }
            if case .macro(let macro)? = getMeaning(input[0]), macro.isDocumentCommandWrapper {
                try push([controlToken("@firstoftwo")])
            } else {
                try push([controlToken("@secondoftwo")])
            }
            return true
        case "baren@documentbool":
            let arg = try argument()
            guard arg.count == 1 else { throw fail("Expected a document command Boolean") }
            if sameMeaning(arg[0], controlToken("c_true_bool")) { try push([controlToken("@firstoftwo")]) }
            else if sameMeaning(arg[0], controlToken("c_false_bool")) { try push([controlToken("@secondoftwo")]) }
            else { throw fail("Expected a document command Boolean") }
            return true
        case "baren@expNV":
            let callback = try nonspace("expl3 callback")
            let variable = try nonspace("expl3 variable")
            let value = try explVariableValue(variable)
            try push([callback] + braceKeyArgument(value))
            return true
        case "baren@expnnv":
            let callback = try nonspace("expl3 callback")
            let first = try argument(), second = try argument()
            let variable = controlToken(try textArg())
            let value = try explVariableValue(variable)
            try push([callback] + braceKeyArgument(first) + braceKeyArgument(second) + braceKeyArgument(value))
            return true
        case "scantokens":
            try scanPseudoInput(deferBranchAt: depth); return true
        case "pdfmatch" where engineProfile.usesPDFTeXPrimitives:
            let status = try pdfMatch(deferBranchAt: depth)
            try push(symbolList(String(status), p)); return true
        case "pdflastmatch" where engineProfile.usesPDFTeXPrimitives:
            try push(pdfMatchTokens(at: p, deferBranchAt: depth)); return true
        case "leftmarginkern" where supportsFontCharacterWidth, "rightmarginkern" where supportsFontCharacterWidth:
            let index = try boxIndex(deferBranchAt: depth, inspecting: true)
            guard let box = state.boxes[index], box.verticalList == nil else {
                throw fail("Margin kern requires a nonvoid horizontal box", at: p)
            }
            let amount = (name == "leftmarginkern" ? box.marginKerns?.left : box.marginKerns?.right) ?? 0
            try push(symbolList(amount == 0 ? "0pt" : printScaled(amount), p))
            return true
        case "strcmp" where usesXeTokens:
            let lhs = try xeStringOperand(deferBranchAt: depth)
            let rhs = try xeStringOperand(deferBranchAt: depth)
            let value = lhs == rhs ? 0 : lhs.lexicographicallyPrecedes(rhs) ? -1 : 1
            try push(symbolList(String(value), p)); return true
        case "pdfstrcmp" where engineProfile.usesPDFTeXPrimitives:
            let lhs = try pdfStringOperand(deferBranchAt: depth)
            let rhs = try pdfStringOperand(deferBranchAt: depth)
            let value = lhs == rhs ? 0 : lhs.lexicographicallyPrecedes(rhs) ? -1 : 1
            try push(symbolList(String(value), p)); return true
        case "pdffilemoddate" where engineProfile.usesPDFTeXPrimitives:
            if let input = try pdfFileInput(deferBranchAt: depth) {
                guard let time = input.modificationTime, let date = time.pdfString else {
                    throw fail("No modification time for virtual input: " + input.path)
                }
                let path = io.sourcePath(input.path)
                do { try io.capture?.observe(time, for: path) }
                catch let error as BarenError { throw fail(error) }
                if case let .recording(_, dependencies) = project {
                    if let previous = dependencies.fileTimes[path], previous != time {
                        dependencies.invalidate()
                    }
                    dependencies.fileTimes[path] = time
                }
                try push(symbolList(date, p))
            }
            return true
        case "pdffilesize" where engineProfile.usesPDFTeXPrimitives:
            if let file = try pdfFileInput(deferBranchAt: depth) {
                try push(symbolList(String(file.file.physicalByteCount), p))
            }
            return true
        case "pdfcreationdate":
            guard let date = state.pdfCreationTime?.pdfString else {
                throw fail("PDF creation date is outside the supported calendar range")
            }
            if case let .recording(_, dependencies) = project { dependencies.readPDFTime = true }
            try push(symbolList(date, p))
            return true
        case "detokenize":
            var characters: [TeXToken] = []
            try spellTokens(generalText(deferBranchAt: depth)) { part, spelling in
                for c in part.unicodeScalars {
                    characters.append(TeXToken(symbol: .character(c, c == " " ? 10 : 12), point: p,
                                               spelling: c.value >= 128 && spelling != .single ? .utf8Scalar : .single))
                }
            }
            try push(characters)
            return true
        case "unexpanded":
            try pushExpansion(generalText(deferBranchAt: depth)); return true
        case "ptexrevision" where engineProfile.isJapanese, "uptexrevision" where engineProfile.isJapanese:
            try push(symbolList(name == "ptexrevision" ? ".1" : ".30", p)); return true
        case "pdftexrevision" where engineProfile.usesPDFTeXPrimitives:
            try push(symbolList("26", p)); return true
        case "pdftexbanner" where engineProfile.usesPDFTeXPrimitives:
            // The same frozen format identity as pdftexversion/revision.
            // Expand to character tokens, independent of host OS and locale.
            let banner = "This is pdfTeX, Version 3.141592653-2.6-1.40.26 (TeX Live 2025/dev/Debian) kpathsea version 6.4.0/dev"
            try push(symbolList(banner, p)); return true
        case "eTeXrevision":
            try push(symbolList(".6", p)); return true
        case "XeTeXrevision" where usesXeTokens:
            // The input experiment targets XeTeX 0.999998 (TeX Live 2026).
            try push(symbolList(".999998", p)); return true
        case "jobname":
            try push(fileNameTokens(String(io.auxPath.dropLast(4)), at: p)); return true
        case "meaning":
            let oldDepth = restrictedScanDepth
            restrictedScanDepth = 0
            defer { restrictedScanDepth = oldDepth }
            let original = try take("meaning operand")
            try push(symbolList(meaning(of: original), p)); return true
        case "romannumeral":
            let roman = try PageNumberFormat.lowerRoman.label(Int64(integer(deferBranchAt: depth)))
            try push(symbolList(roman, p)); return true
        case "string":
            let token = try take("string operand")
            let spelling: String
            let prefix = controlEscape
            switch fontIdentifiers.printed(token.symbol) {
            case .loaderBoundary: throw fail("Incomplete string operand at loader boundary")
            case .active(let c), .character(let c, _): spelling = String(c)
            case .xeControl(let key): spelling = key.escaped(by: state.escapeCharacter)
            case .control(let name), .fontIdentifier(let name, _):
                // TeX prints the null control sequence as \csname\endcsname.
                spelling = name.isEmpty ? prefix + "csname" + prefix + "endcsname" : prefix + name
            }
            try push(spelledCharacters(spelling, of: token, at: p)); return true
        case "MakeUppercase", "MakeLowercase":
            let tokens = try expandList(argument(), use: .caseConversion)
            try observeLaTeXCaseConversionForT1(tokens, at: p)
            let converted = casedHeadTokens(tokens, uppercase: name == "MakeUppercase")
            // The kernel wraps the converted text in a group. Preserve both
            // shaping boundaries even through a number scanner or an edef.
            // String and diagnostic consumers must not acquire literal braces.
            switch listUse {
            case nil, .macroReplacement, .expandedText:
                let open = TeXToken(symbol: .character("{", 1), point: p)
                let close = TeXToken(symbol: .character("}", 2), point: p)
                try pushExpansion([open] + converted + [close])
            case .ordinary, .diagnostic, .caseConversion:
                try pushExpansion(converted)
            }
            return true
        case "unless":
            let token = try take("conditional after unless")
            guard let test = primitiveName(token), test != "ifcase", let type = conditionalCode(test) else {
                throw fail("Expected a conditional other than ifcase after unless")
            }
            try evaluateCondition(test, type: -type, depth: depth, from: p.file)
            return true
        case "arabic", "roman", "Roman", "@arabic", "@roman", "@Roman":
            try expandCounterRepresentation(name,at:p,depth:depth); return true
        case "value":
            let target = generatedControl("c@" + (try textArg()))
            if !isDefined(target) { assign(target,.alias(.control("relax")),global:false, applyingGlobalDefinitions: false) }
            try push([TeXToken(symbol:target,point:p)]); return true
        case "baren@unexposedfloatlist":
            throw fail("Box registers of a pending float list are unsupported: " + (try textArg()))
        case "topmark", "firstmark", "botmark", "splitfirstmark", "splitbotmark",
             "topmarks", "firstmarks", "botmarks", "splitfirstmarks", "splitbotmarks":
            try pushExpansion(readMarkValue(name, deferBranchAt: depth))
            return true
        default:
            guard engineProfile.usesPDFTeXPrimitives, let escape = PDFTeXEscape(rawValue: name) else { return false }
            let inputBytes = try pdfStringOperand(deferBranchAt: depth)
            try pushExpansion(escape.convert(inputBytes, in: self, at: p))
            return true
        }
    }
    // Names synthesized by \csname and LaTeX helper macros must agree
    // with the tokens read from this job's physical input.
    func generatedControl(_ spelling: String) -> TeXSymbol {
        controlNames.symbol(spelling)
    }

    var controlEscape: String {
        let code = state.escapeCharacter
        guard usesXeTokens || state.categories.readsLuaScalars || (0...255).contains(code),
              let value = Unicode.Scalar(code) else { return "" }
        return String(value)
    }

    // Only a real control name lookup creates a local relax. A predicate
    // such as \ifcsname must not install a definition.
    func ensureControlName(_ key: TeXToken) {
        if !isDefined(key.symbol) {
            // An explicit let-to-undefined leaves an entry and must not
            // regain implicit origin when csname subsequently creates relax.
            let wasAbsent = state.definitions[key.symbol] == nil
            assign(key.symbol, .alias(.control("relax")), global: false, applyingGlobalDefinitions: false)
            if wasAbsent { state.implicitlyCreatedControls.insert(key.symbol) }
        }
    }

    func scanControlName(deferBranchAt depth: Int?) throws -> TeXToken {
        csNameDepth += 1
        defer { csNameDepth -= 1 }
        let origin = point
        var name = ""
        var multibyte = false
        while true {
            try returnEmptyTokenFrames(for: .literal)
            // Use only bytes verified during definition or argument scanning.
            // Only the original endcsname may finish a verified literal
            // span in the same frame. Live aliases and input boundaries
            // remain on the single-token reader.
            if let frame = frames.last, frame.hasReadyToken, let literal = frame.literalName,
               literal.utf8.count <= Self.cancellationInterval,
               alignmentAllowsBatchRead {
                try JobDeadline.check()
                try spend()
                let count = literal.utf8.count
                name.append(literal)
                let next = frame.cursor + count
                if next < frame.tokenCount, count < Self.cancellationInterval,
                   !hasDefinedOuterMacro, execution.available(before: inputBudget.stepLimit) >= 1 {
                    let end = frame.token(at: next)
                    if end.symbol == .control("endcsname"), !end.protected, !end.storedAfterNoexpand, !end.frozenRelax,
                       !end.alignmentEnd, end.alignmentRead == 0, end.spelling == .single,
                       isOriginalPrimitive(end) {
                        frame.cursor = next + 1
                        point = end.point
                        execution.preservePollDistance(afterReading: count + 1)
                        break
                    }
                }
                frame.cursor = next
                point = frame.token(at: next - 1).point
                execution.preservePollDistance(afterReading: count)
                continue
            }
            // Without an index we can still read a bounded ASCII run.
            // Expansion and the terminator stay on the live reader.
            if let frame = frames.last, try takeLiteralASCII(frame, append: { _, byte in
                name.unicodeScalars.append(Unicode.Scalar(byte))
            }) { continue }
            let token = try take("endcsname")
            if primitiveName(token) == "endcsname" { break }
            if try expandOne(token, deferBranchAt: depth) { continue }
            guard let character = token.symbol.literal else { throw fail("Invalid csname token") }
            if token.spelling == .utf8Scalar { multibyte = true }
            name += character
        }
        let symbol = generatedControl(name)
        return TeXToken(symbol: symbol, point: origin, spelling: multibyte ? .utf8ControlName : .single)
    }
    // Scanning a number, a dimension or a character may open another
    // conditional before this one has chosen a branch (TeX's save_cond_ptr).
    func beginCondition(type: Int) throws -> Int {
        guard conditions.count < Self.conditionalNestingLimit else { throw fail("Conditional nesting limit exceeded") }
        let level = conditions.count
        conditions.append(ConditionalFrame(type: type))
        return level
    }

    func skipBranch(stopAtElse: Bool, branchesToSkip: Int64 = 0, owner: Int? = nil) throws {
        if let owner {
            while conditions.count > owner + 1 { try skipBranch(stopAtElse: false) }
        }
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        let branchOrigin = point
        // A counted ifcase scan must still observe every top-level or.
        try returnEmptyTokenFrames()
        let scan = try branchesToSkip == 0 ? startBranchScan(stopAtElse: stopAtElse) : .scan(nil)
        let probe: BranchProbe?
        switch scan {
        case .scan(let observation): probe = observation
        case .end: conditions.removeLast(); return
        case .otherwise: conditions[conditions.count-1].branch = .elseBranch; return
        }
        var remaining = branchesToSkip
        var nesting = 0
        while true {
            try returnEmptyTokenFrames(for: .literal)
            // An indexed run contains no control, active token, brace, loader
            // marker or alignment action. Jump directly to its final token.
            // Keep all live meanings (including aliases of if/else/or/fi)
            // and all input-frame transitions on the ordinary reader.
            if let frame = frames.last, frame.hasReadyToken,
               let count = frame.branchLiteralLengths?[frame.cursor]
                   ?? frame.literalName?.utf8.count,
               count <= Self.cancellationInterval,
               alignmentAllowsBatchRead {
                try JobDeadline.check()
                // One bounded cursor jump replaces count calls to raw().
                // No per-token scan or copy occurs during the jump.
                try spend()
                execution.preservePollDistance(afterReading: count)
                frame.cursor += count
                point = frame.token(at: frame.cursor - 1).point
                continue
            }
            // Literal characters have no conditional meaning. Leave all
            // control sequences (including live aliases) for the branch probe.
            if let frame = frames.last, try takeLiteralASCII(frame, append: { _, _ in }) { continue }
            let t = try take(describing: { "end of conditional from " + branchOrigin.file + ":" + String(branchOrigin.line) })
            let name = primitiveName(t, skipped: true)
            if let name, conditionalCode(name) != nil {
                nesting += 1
                continue
            }
            switch name {
            case "or" where nesting == 0 && remaining > 0:
                remaining -= 1
                if remaining == 0 { return }
            case "fi":
                if nesting == 0 {
                    rememberBranch(probe)
                    conditions.removeLast()
                    return
                }
                nesting -= 1
            case "else" where nesting == 0 && stopAtElse:
                rememberBranch(probe)
                conditions[conditions.count-1].branch = .elseBranch; return
            default: break
            }
        }
    }
    func isDefined(_ s: TeXSymbol) -> Bool {
        if case .fontIdentifier = s { return true }
        if let m = state.definitions[s] {
            if case .undefined = m { return false }
            return true
        }
        return isImplicitlyDefined(s)
    }

    // A read-only Lua query checks its own explicitly stored meaning before
    // consulting the same fallback as the ordinary TeX conditional.
    func isImplicitlyDefined(_ s: TeXSymbol) -> Bool {
        if case .xeControl = s { return false }
        if hidesImplicitLink(s) { return false }
        if s == .control("directlua"), experimentalLuaChunk != nil || state.categories.readsLuaScalars {
            return true
        }
        // The lightweight implicit section command is supplied by the Baren
        // document profile. A standard external class defines its own command.
        if s == .control("section"), pageProfileActive, loader.loaded["baren.cls"] == nil { return false }
        if let n = s.name { return engineProfile.hasJapanesePrimitive(n) || isBuiltin(n) || Self.glueParameterNames.contains(n) || isIntegerParameter(n) || state.dimensions[n] != nil }
        return s.literal != nil
    }
    func sameMeaning(_ a: TeXToken, _ b: TeXToken) -> Bool {
        if actsAsRelaxAfterNoexpand(a) || actsAsRelaxAfterNoexpand(b) {
            return sameMeaning(meaningForLet(a), meaningForLet(b), leftSymbol: a.symbol, rightSymbol: b.symbol)
        }
        if !isDefined(a.symbol) && !isDefined(b.symbol) { return true }
        return sameMeaning(getMeaning(a), getMeaning(b), leftSymbol: a.symbol, rightSymbol: b.symbol)
    }

    // Keep \ifx and checks against a frozen format definition on the same
    // comparison, including macro flags, parameter delimiters and token kinds.
    func sameMeaning(_ left: TeXMeaning?, _ right: TeXMeaning?,
                     leftSymbol: TeXSymbol, rightSymbol: TeXSymbol) -> Bool {
        if case .noexpandRelax? = left {
            if case .noexpandRelax? = right { return true }
            return false
        }
        if case .noexpandRelax? = right { return false }
        if case .textFont(let x)? = left {
            if case .textFont(let y)? = right { return x == y }; return false
        }
        if case .textFont? = right { return false }
        if case .japaneseFont(let x)? = left {
            if case .japaneseFont(let y)? = right { return x == y }; return false
        }
        if case .japaneseFont? = right { return false }
        if case .tokenRegister(let x)? = left {
            if case .tokenRegister(let y)? = right { return x == y }
            return false
        }
        if case .tokenRegister? = right { return false }
        if case .muSkipRegister(let x)? = left {
            if case .muSkipRegister(let y)? = right { return x == y }
            return false
        }
        if case .muSkipRegister? = right { return false }
        if case .skipRegister(let x)? = left {
            if case .skipRegister(let y)? = right { return x == y }
            return false
        }
        if case .skipRegister? = right { return false }
        if case .mathCharacterConstant(let x)? = left {
            if case .mathCharacterConstant(let y)? = right { return x == y }; return false
        }
        if case .mathCharacterConstant? = right { return false }
        if case .japaneseCharacterConstant(let x)? = left {
            if case .japaneseCharacterConstant(let y)? = right { return x == y }; return false
        }
        if case .japaneseCharacterConstant? = right { return false }
        if case .characterConstant(let x)? = left {
            if case .characterConstant(let y)? = right { return x == y }; return false
        }
        if case .characterConstant? = right { return false }
        if case .dimensionRegister(let x)? = left {
            if case .dimensionRegister(let y)? = right { return x == y }; return false
        }
        if case .dimensionRegister? = right { return false }
        if case .countRegister(let x)? = left {
            if case .countRegister(let y)? = right { return x == y }; return false
        }
        if case .countRegister? = right { return false }
        if case .macro(let x)? = left, case .macro(let y)? = right {
            func symbols(_ tokens: some Sequence<TeXToken>) -> [TeXSymbol] {
                var result: [TeXSymbol] = []
                for token in tokens {
                    if let parts = splitInputSpelling(token) {
                        result.append(parts.head.symbol)
                        result.append(contentsOf: parts.tail.map(\.symbol))
                    } else { result.append(token.symbol) }
                }
                return result
            }
            // A compact UTF-8 input token can denote several bytes. Fall
            // back to comparing the full normalized streams at such a token.
            func equal<T: Collection>(_ a: T, _ b: T) -> Bool where T.Element == TeXToken, T.Index == Int {
                var i = a.startIndex, j = b.startIndex
                while i != a.endIndex && j != b.endIndex {
                    let u = a[i], v = b[j]
                    if u.spelling == .utf8Scalar || v.spelling == .utf8Scalar {
                        return symbols(a) == symbols(b)
                    }
                    if u.symbol != v.symbol { return false }
                    a.formIndex(after: &i)
                    b.formIndex(after: &j)
                }
                return i == a.endIndex && j == b.endIndex
            }
            guard x.isLong == y.isLong, x.isOuter == y.isOuter, x.isProtected == y.isProtected,
                  x.parameterMarkers == y.parameterMarkers, x.delimiters.count == y.delimiters.count,
                  x.isDocumentCommandWrapper == y.isDocumentCommandWrapper, x.documentArguments == y.documentArguments,
                  equal(x.prefix, y.prefix),
                  x.body.sharesTokens(with: y.body) ||
                    equal(macroBodyForMeaning(x.body), macroBodyForMeaning(y.body)) else { return false }
            for i in x.delimiters.indices where !equal(x.delimiters[i], y.delimiters[i]) { return false }
            switch (x.optionalFirst, y.optionalFirst) {
            case (nil, nil): return true
            case (.some(let a), .some(let b)): return equal(a, b)
            default: return false
            }
        }
        if case .macro(_)? = left { return false }
        if case .macro(_)? = right { return false }
        func original(_ m: TeXMeaning?, _ symbol: TeXSymbol) -> TeXSymbol {
            if case .alias(let original)? = m { return original }; return symbol
        }
        return original(left,leftSymbol).formatCharacterMeaning == original(right,rightSymbol).formatCharacterMeaning
    }
}

extension EngineJob {
    // Keep private counters and the interpreter state they describe
    // together. The packing observer fires on assignment, so restore its
    // revision after restoring the last measured box.
    func restorePreambleCounters(from source: EngineJob, budget: TeXInputBudget?) {
        missingFontWarnings = source.missingFontWarnings
        nullFontEvents = source.nullFontEvents
        hasDefinedOuterMacro = source.hasDefinedOuterMacro
        inputBudget = budget ?? source.inputBudget
        lastBoxPacking = source.lastBoxPacking
        boxPackingRevision = source.boxPackingRevision
        mathPackingRevision = source.mathPackingRevision
    }
}

// Charge each file when opened, then only for decoded growth beyond its reservation.
extension EngineJob {
    func checkInputSession() throws {
        // An output expansion can inherit tokens without owning a decoder.
        // Never reopen that input through the ordinary byte-oriented path.
        guard !usesXeTokens || xeInput != nil else {
            throw fail("XeTeX file input requires the owning job")
        }
    }

    func openXeSource(_ input: ResolvedInput, in session: XeTeXInputSession,
                      asStream: Bool = false) throws -> XeTeXInputSession.File {
        do {
            return try session.open(input, budget: &inputBudget, asStream: asStream)
        } catch XeTeXInputSession.Failure.jobLimit {
            let use: TeXInputBudget.Use = asStream ? .data : .source(input.path)
            throw fail(use.failure)
        } catch let problem as XeTeXInput.Failure {
            throw EngineDiagnostic(point: SourcePoint(file: input.path, line: 1, column: 1),
                                   reason: "XeTeX input decoding failed: \(problem)")
        }
    }

    func nextXeLine(_ cursor: XeTeXInputSession.File) throws -> TeXReader? {
        try readXeLine(cursor).map { TeXReader(file: cursor.path, xeLine: $0) }
    }

    func readXeLine(_ cursor: XeTeXInputSession.File) throws -> XeTeXInput.Line? {
        let point = SourcePoint(file: cursor.path, line: cursor.input.nextLineNumber, column: 1)
        do {
            return try cursor.nextLine(budget: &inputBudget, normalization: state.xeInputNormalization,
                                         checkpoint: { try JobDeadline.check() })
        } catch XeTeXInputSession.Failure.jobLimit {
            throw fail(TeXInputBudget.Use.data.failure, at: point)
        } catch XeTeXInputSession.Failure.decodedLimit {
            throw EngineDiagnostic(point: point, reason: "XeTeX decoded input exceeds job budget")
        } catch let problem as XeTeXInput.Failure {
            throw EngineDiagnostic(point: point, reason: "XeTeX input decoding failed: \(problem)")
        }
    }
}
