#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

public enum TeXEngine {
    public static func evaluate(entry: String, files: [String: String], engineProfile: BarenEngineProfile = .standard) throws -> EngineResult {
        let job = EngineJob(project: try ProjectInputs(files: files), engineProfile: engineProfile)
        return try job.run(entry)
    }

    #if !os(WASI)
    public static func evaluate(entry: String, root: URL, engineProfile: BarenEngineProfile = .standard) throws -> EngineResult {
        let job = EngineJob(project: .directory(root.standardizedFileURL.resolvingSymlinksInPath()), engineProfile: engineProfile)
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
            mathVersionProgram = nil
            appendUnexpandedTokenCount = nil
            literalAppendBodyIsSafe = false
            conditionalEdges = nil
            branchLiterals = nil
            groupIndex = nil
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
    private(set) var groupIndex: MacroGroupIndex?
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
        branchLiterals = try job.validateBody(tokens, parameters: delimiters.count,
                                              indexLiterals: indexLiterals, groups: groups)
        conditionalEdges = groups?.conditionalEdges()
        groupIndex = groups?.finish()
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
    case macro(TeXMacro)
    case alias(TeXSymbol)
    // A let of a noexpanded control has relax's command, but TeX's
    // no_expand_flag makes this meaning distinct in an ifx comparison.
    case noexpandRelax
    case undefined
}

struct TeXState {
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
    var explSyntax: ([Int], Int)?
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
    var japaneseMathFamily = -1
    var mathFamily = -1
    var localMathTextFontZero: FontInstance?
    var mathVersion = "normal"
    var mathCodes: [Int: Int] = [:]
    var delCodes: [Int: Int] = [:]
    var spaceFactorCodes: [UInt32: Int] = [:]
    var indentAfterHeading = true
    var raggedBottom = false
    var pageStyle: PageStyle = .empty
    var classHeadID: Int?
    var plainFolio: PlainFolio = .normal
    var plainFieldDefinitions: [String: TeXMeaning]?
    var unsupportedHead: String?
    var customOutputAt: SourcePoint?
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
    let io = TeXFileState()
    var refs = ReferenceState()
    var latinFamilySetupTokens: [String: [TeXToken]] = [:]
    var latinFontAdjustments: Set<String> = []
    var selectedLatinFonts: [NFSSSelectionKey: NFSSPhysicalFont] = [:]
    var acquiredBodyFonts: [String: FontInstance] = [:]
    var knownNFSSPhysicalFonts: Set<FontInstance> = []
    var fontIdentifiers = FontIdentifiers()
    var pdfLastMatch: [ArraySlice<UInt8>?] = []
    var bodyAcquisitionHyphenPolicies: [String: Bool] = [:]
    var nfssBodyAcquisition: NFSSBodyAcquisition?
    var fontHyphenCharacters: [FontInstance: Int] = [:]
    var emittedFontHyphenation: [BarenFontFace: Bool] = [:]
    var declaredMathSizes: [Int64: NFSSMathSizes] = [:]
    var fontShapeSpecifications: [String: String] = [:]
    var loadingFontFamilies: Set<String> = []
    var normalRunningSize: Int64 = 655360
    var normalRunningRequestSP: Int64 = 655360
    var standardOutputFontSnapshot: StandardOutputFontSnapshot?
    var normalRunningFrenchSpacing = false
    // A version request is local. NFSS changes the physical family registers
    // globally only when glb@settings executes (also on group restoration).
    var appliedMathVersion = "normal"
    var installedVersionProgram: NFSSMathVersion?
    var mathVersionDefaults: NFSSMathVersion?
    var mathVersionNames = ["normal", "bold"]
    // Declared symbol families have one index in every version. Dynamically
    // allocated selectors instead draw from their own version's counter.
    var versionAlphabets: [String: [String: Int]] = [:]
    var temporaryAlphabetStarts: [String: Int] = [:]
    var lastRecordedMathSizes: NFSSMathSizes?
    var lastMathFontSettings: (size: Int64, parameters: MathParameters)?
    var symbolFaces = EngineJob.defaultSymbolFaces
    var boldSymbolFaces = [0: "OT1/cmr/bx/n", 1: "OML/cmm/b/it", 2: "OMS/cmsy/b/n", 3: "OMX/cmex/m/n"]
    var alphabetFaces: [String: [String: String]] = [:]
    var alphabetFamilies: [String: Int] = [:]
    var alphabetCommands: Set<String> = []
    var classHeadPrograms: [([TeXToken], [TeXToken])] = []
    var liveRunningPageStyleCount = 0
    // Ordinary fields share a late-bound ID. Indexed journal heads use
    // their own first-page reset and are not interchangeable with this ID.
    var liveStyleWithPlainID: Int?
    var livePageOverrides: [Int: String] = [:]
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
        groups.append((kind, semi, false))
    }
    var didFinishContents = false
    var beginningDocument = false
    var documentInitializationStarted = false
    var frames: [TeXFrame] = []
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
    var inputs: [String] = []
    var environmentStack: [(name: String, depth: Int)] = []
    var loader = LaTeXLoader()
    var keyContexts: [FormatKeyContext] = []
    var restrictedScanDepth = 0
    var outerNext = false
    // Monotonic for this job. Once an outer meaning has existed, restored or
    // aliased definitions still take the usual check.
    private(set) var hasDefinedOuterMacro = false
    var protectedNext = false
    var afterGroupTokens: [Int: [TeXToken]] = [:]
    var afterAssignmentToken: TeXToken?
    // Glyph registrations are global to this job, independent of TeX groups
    // and globaldefs. They do not consume the afterassignment token.
    var pdfGlyphToUnicodeMappings: [String: PDFGlyphUnicodeMapping] = [:]
    var longNext = false
    var seenInputs: Set<String> = []
    // File metadata and stream reads are dependencies, but neither runs
    // a driver nor earns expansion steps. Count each actual source once,
    // even if it was previously queried by name.
    private(set) var loadedTeXSources: Set<String> = []
    enum Branch { case scanning, thenBranch, caseBranch, elseBranch }
    struct ConditionalFrame {
        let type: Int
        var branch = Branch.scanning
    }
    var conditions: [ConditionalFrame] = []
    var csNameDepth = 0
    var globalNext = false
    // A packed running head shares the current meanings, but has no parent
    // output-routine save stack to which persistent effects can be committed.
    var isPackingRunningHead = false
    var isPackingRunningPageMaterial = false
    var runningPageFieldDepth: Int?
    var runningPageStrutRegisters: Set<Int> = []
    var runningPageColorDepth: Int?
    var runningPageBaselineRegister: Int?
    var runningPageResetAssignment: String?
    var runningPageResetTargets: Set<String> = []
    var pdfResources = PDFPageResources()
    var pdfImages = PDFImageStore()
    var pdfCatalogView: DocumentView?
    var pdfDestinationFeatures: PDFDestinationFeatures = []
    var preamble = false
    var preambleOnly: [TeXSymbol] = []
    var hookRules: [String: [HookLabelPair: HookOrderRule]] = [:]
    var hookOrderingCache: [String: CachedHookOrder] = [:]
    var namedHooks = ["label": DocumentHook(reversed: false, argumentCount: 1),
                      "selectfont": DocumentHook(reversed: false, argumentCount: 0),
                      "expand@font@defaults": DocumentHook(reversed: false, argumentCount: 0),
                      "bfseries": DocumentHook(reversed: false, argumentCount: 0),
                      "bfseries/defaults": DocumentHook(reversed: false, argumentCount: 0),
                      "mdseries": DocumentHook(reversed: false, argumentCount: 0),
                      "mdseries/defaults": DocumentHook(reversed: false, argumentCount: 0),
                      "shipout": DocumentHook(reversed: false, argumentCount: 0),
                      "shipout/before": DocumentHook(reversed: false, argumentCount: 0),
                      "shipout/foreground": DocumentHook(reversed: false, argumentCount: 0),
                      "shipout/background": DocumentHook(reversed: false, argumentCount: 0),
                      "shipout/after": DocumentHook(reversed: false, argumentCount: 0)]
    var firstPageDVIMaterial: [TeXToken] = []
    var firstPageDVIPaper: PDFMediaRegisters?
    var dviHeaderFiles: [String] = []
    var hdvipsPaper: PDFMediaRegisters?
    var hdvipsFirstPage: DVIHyperrefSpecial?
    var hdvipsPagePatches: [HDvipsPagePatch] = []
    var dviPGFPrologs: [Int] = []
    var dviHatches: [Int: (firstPage: Int, cell: HatchPattern)] = [:]
    var firstPhysicalShipoutHookChecked = false
    var documentHooks: [DocumentHookKind: DocumentHook] = [:]
    var document = false
    var currentFloat: ActiveFloat?
    var classFloats: ClassFloatBatch?
    // The enclosing @dblfloat / end@dblfloat pair selects the queue.
    // A class may replace either inner dispatcher and still delegate to
    // the saved @xfloat, which must not silently open a one-column box.
    var pendingSpanningFloat = false
    var localFloatGlue: [Int: Set<Int>] = [:]
    var done = false
    var branchJumps: [BranchAddress: BranchJump] = [:]
    var steps = 0
    static let cancellationInterval = 1024
    static let conditionalNestingLimit = 512
    var cancellationCheckAt = EngineJob.cancellationInterval
    var allocated = 0
    var macroBodyCache = MacroBodyCache()
    var sourceBytes = 0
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
    var horizontalBoxGroups: [Int: HorizontalBoxContext] = [:]
    var readerPageFrame: ReaderPageFrame?
    var appliedReaderPageFrame = false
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
    var observesFloatQueues = false
    var lastFloatQueues = FloatQueueOccupancy()
    var pageProbe: ParagraphLayout?
    var explicitOutput = ExplicitOutputState()
    // Read-only state while the detached layout builder delivers a page.
    // Output expansion must never create another builder for the same job.
    var standardOutputDimensions: StandardOutputDimensions?
    var pageProbeIndex = 0
    var localPageUpdates: Set<Int> = []
    var localFloatQuotaWrites: [Int: Set<FloatQuota>] = [:]
    var localFloatDefaults: Set<Int> = []
    var localShipoutPageDepth: Int?
    var counterChildren: [String: Set<String>] = [:]
    var pageChildRegisters: Set<Int> = []
    var isApplyingPageCounterActions = false
    var standardOutputPageContext: StandardOutputPageContext?
    var livePageActionPending = false
    // A nonpainting shipout layer has its own box-measurement layout. It
    // must never advance the suspended document page builder.
    var isPackingStandardOutputLayer = false
    var isPackingHDvipsPageAnchor = false
    // The outer page is detached while a captured native column is packed
    // and its live helper executes in a separate measurement layout.
    var isMeasuringNativeColumn = false
    // A custom routine executes against a detached physical-output layout.
    var nativeCustomStandardOutput: NativeCustomStandardOutputContext?
    var customClearPageSelection: CustomClearPageSelection?
    var isRunningNativeCustomOutput = false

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
    var checkedTimesProtrusionMetricSizes: Set<Int64> = []
    var checkedDistributionStockTimesMetric = false
    var firstLaTeXCaseConversionForTimes: EngineDiagnostic?
    var usedActiveTimesProtrusionEdge = false
    let fontProfile: BarenFontProfile

    init(project: ProjectInputs, bootstrap: Bool = false, fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard) {
        self.engineProfile = engineProfile
        self.fontProfile = fontProfile
        self.project = project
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

    // A bounded token-list scan cannot consume its caller's next token, but
    // TeX still exposes the caller's input line to quantities and diagnostics.
    var suspendedInputs: [[TeXFrame]] = []
    private var lastFilePosition: SourcePoint?

    private func inputPosition(_ frame: TeXFrame) -> SourcePoint? {
        guard let reader = frame.reader else { return nil }
        if frame.emittedEOF {
            return SourcePoint(file: reader.file, line: reader.nextPhysicalLine, column: 1)
        }
        return reader.lastInputPoint
    }

    var inputLineNumber: Int {
        for frame in frames.reversed() {
            if let current = inputPosition(frame) { return current.line }
        }
        for stack in suspendedInputs.reversed() {
            for frame in stack.reversed() {
                if let current = inputPosition(frame) { return current.line }
            }
        }
        return lastFilePosition?.line ?? 0
    }

    private func inputLocations() -> [SourcePoint] {
        var locations = frames.reversed().compactMap(inputPosition)
        for stack in suspendedInputs.reversed() {
            locations += stack.reversed().compactMap(inputPosition)
        }
        if locations.isEmpty, let lastFilePosition { locations.append(lastFilePosition) }
        return locations
    }

    func fail(_ message: String, at origin: SourcePoint? = nil) -> EngineDiagnostic {
        EngineDiagnostic(point: origin ?? point, reason: message, inputStack: inputLocations())
    }
    // Original key and argument helpers need more token reads than native
    // adapters. Keep a useful baseline for short macro-heavy documents while
    // retaining the existing absolute ceiling. Large packages earn additional
    // credit from distinct source bytes only; re-input cannot buy more steps.
    static let baseStepLimit = 4_000_000
    static let maximumStepLimit = 8_000_000
    private var uniqueSourceBytes = 0
    private var stepLimit = EngineJob.baseStepLimit
    private static let outputLimit = 4_194_304

    // Copy the semantic scan cache together with the definitions it describes.
    // A child must not enable shortcuts that would omit a saved outer meaning.
    func inheritTeXState(from parent: EngineJob) {
        state = parent.state
        appliedMathVersion = parent.appliedMathVersion
        installedVersionProgram = parent.installedVersionProgram
        mathVersionDefaults = parent.mathVersionDefaults
        mathVersionNames = parent.mathVersionNames
        versionAlphabets = parent.versionAlphabets
        symbolFaces = parent.symbolFaces
        boldSymbolFaces = parent.boldSymbolFaces
        alphabetFaces = parent.alphabetFaces
        alphabetFamilies = parent.alphabetFamilies
        alphabetCommands = parent.alphabetCommands
        lastMathFontSettings = parent.lastMathFontSettings
        lastRecordedMathSizes = parent.lastRecordedMathSizes
        lastBoxPacking = parent.lastBoxPacking
        savedPosition = parent.savedPosition
        fontHyphenCharacters = parent.fontHyphenCharacters
        acquiredBodyFonts = parent.acquiredBodyFonts
        knownNFSSPhysicalFonts = parent.knownNFSSPhysicalFonts
        fontIdentifiers = parent.fontIdentifiers
        pdfLastMatch = parent.pdfLastMatch
        bodyAcquisitionHyphenPolicies = parent.bodyAcquisitionHyphenPolicies
        hasDefinedOuterMacro = hasDefinedOuterMacro || parent.hasDefinedOuterMacro
    }

    // These two tables belong to this compilation pass. A completed output
    // or aux group updates them even when its local assignments are discarded.
    func adoptFontIdentifiersAndMatches(from child: EngineJob) {
        fontIdentifiers = child.fontIdentifiers
        pdfLastMatch = child.pdfLastMatch
    }

    func spend(_ n: Int = 1) throws {
        steps += n
        if steps >= stepLimit { throw fail("TeX execution limit exceeded") }
        if steps >= cancellationCheckAt {
            try JobDeadline.check()
            cancellationCheckAt = steps + Self.cancellationInterval
        }
    }
    // A bounded literal operation checks cancellation and spends one step
    // before advancing. Keep the next poll at its original token distance.
    // The interval also determines source positions for later text batches.
    func preservePollDistance(afterReading count: Int) {
        assert(count > 0 && count <= Self.cancellationInterval)
        cancellationCheckAt -= count - 1
        if cancellationCheckAt <= steps { cancellationCheckAt += Self.cancellationInterval }
    }

    func push(_ tokens: [TeXToken]) throws {
        try installTokenFrame(tokens, newlyAllocated: tokens.count)
        // Backing up a token also backs up its contribution to align_state.
        // Fresh macro/token-list expansions use pushExpansion or the shared
        // frame installer, even if their stored tokens were read in this cell.
        if let entry = primitiveAlignmentEntry, !entry.replaysTerminator,
           entry.active, suspendedInputs.count == entry.stream {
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
           entry.active, suspendedInputs.count == entry.stream,
           token.alignmentRead == entry.identifier {
            if token.symbol.category == 1 { entry.braces -= 1 }
            if token.symbol.category == 2 { entry.braces += 1 }
        }
    }

    private func installTokenFrame(_ tokens: [TeXToken], newlyAllocated: Int) throws {
        if tokens.isEmpty { return }
        try installTokenFrame(TeXFrame(tokens), newlyAllocated: newlyAllocated)
    }

    private func installTokenFrame(_ frame: TeXFrame, newlyAllocated: Int) throws {
        if frame.tokenCount == 0 { return }
        // TeX releases a consumed macro replacement before installing the next
        // one. A loop with a tail call needs no additional return frame.
        while frames.last?.canFinishBeforeExpansion == true { frames.removeLast() }
        allocated += newlyAllocated
        guard allocated <= 5_000_000, frames.count < 512 else { throw fail("TeX expansion limit exceeded") }
        frames.append(frame)
    }

    // A raw read normally pops exhausted frames before fetching its token.
    // Let bounded readers see the next frame's metadata first. Charge each
    // return as usual and leave every observable completion on raw().
    func returnEmptyTokenFrames() throws {
        while frames.last?.canFinishBeforeExpansion == true {
            try spend()
            frames.removeLast()
        }
    }

    func raw(stopAtLoaderEnd: Bool = false, ordinaryExecution: Bool = false) throws -> TeXToken? {
        while let top = frames.last {
            try spend()
            if let reader = top.reader {
                if var token = try reader.next(categories: state.categories, endLineCharacter: state.endLineCharacter) {
                    point = token.point
                    if let entry = primitiveAlignmentEntry, try switchAlignmentTemplate(&token, entry: entry) { continue }
                    return try checkOuter(token, ordinaryExecution: ordinaryExecution)
                }
                if !reader.terminalLine && !top.emittedEOF && !reader.forceEOF {
                    top.emittedEOF = true
                    if let tokens = state.tokenLists[Self.everyEOFRegister], !tokens.isEmpty {
                        try push(tokens)
                        continue
                    }
                }
                if top.requiresInputReturnAssignments, afterAssignmentToken != nil {
                    throw fail("Pending afterassignment at a LaTeX input return boundary is unsupported")
                }
                if top.endsLoader {
                    if stopAtLoaderEnd { return nil }
                    if !top.emittedLoaderBoundary {
                        top.emittedLoaderBoundary = true
                        return TeXToken(symbol: .loaderBoundary, point: point)
                    }
                    if let file = loader.stack.last, !file.startedEndHook {
                        file.startedEndHook = true
                        try push([controlToken("baren@fileafter"), controlToken("baren@finishloadedfile")])
                        frames.last?.endsOptionBody = true
                        continue
                    }
                    // The surrounding upstream file-loader performs further
                    // assignments after the after-hooks. A pending callback
                    // must not leak into the caller's next unrelated assignment.
                    guard afterAssignmentToken == nil else {
                        throw fail("Pending afterassignment at a file completion boundary is unsupported")
                    }
                    try finishLoadedFile()
                }
                lastFilePosition = inputPosition(top)
                if let old = top.restoreAt { state.categories["@"] = old }
            } else if let execution = top.optionExecution {
                if try advanceOption(execution) { continue }
            } else if top.cursor < top.tokenCount {
                var token = top.token(at: top.cursor); top.cursor += 1
                point = token.point
                if let entry = primitiveAlignmentEntry, try switchAlignmentTemplate(&token, entry: entry) { continue }
                return try checkOuter(token, ordinaryExecution: ordinaryExecution)
            }
            if top.endsOptionBody {
                top.endsOptionBody = false
                return TeXToken(symbol: .loaderBoundary, point: point)
            }
            frames.removeLast()
            if top.startsAlignmentEntry, let entry = primitiveAlignmentEntry {
                entry.begin(group: alignmentGroupDepth, scan: restrictedScanDepth, stream: suspendedInputs.count)
            }
            if let kind = top.completesDocumentHook {
                try finishDocumentHook(kind)
                if done { return nil }
            }
        }
        return nil
    }
    func checkOuter(_ token: TeXToken, ordinaryExecution: Bool = false) throws -> TeXToken {
        // Native acquisition has no TeX-level extraction tail. A callback may
        // execute up to this boundary, but observing its private token would
        // expose different input from define@newfont. Reject before any
        // scanner, peek, expansion operand, or macro argument can inspect it.
        if nfssBodyAcquisition != nil,
           token.symbol.name == "baren@nfssbodyloaded" || token.symbol.name == "baren@nfssbodyselected"
            || primitiveName(token) == "baren@nfssbodyloaded" || primitiveName(token) == "baren@nfssbodyselected" {
            guard ordinaryExecution, restrictedScanDepth == 0 else {
                throw fail("Inspecting an NFSS body acquisition continuation is unsupported")
            }
            if let name = token.symbol.name,
               name == "baren@nfssbodyloaded" || name == "baren@nfssbodyselected" {
                guard !token.protected, primitiveName(token) == name else {
                    throw fail("A redefined NFSS body acquisition continuation is unsupported")
                }
            }
        }
        if token.alignmentEnd, restrictedScanDepth > 0 {
            throw fail("Forbidden alignment template end while scanning")
        }
        if hasDefinedOuterMacro, restrictedScanDepth > 0, !token.protected, case .macro(let macro)? = getMeaning(token), macro.isOuter {
            throw fail("Forbidden outer control sequence while scanning: " + token.symbol.notation)
        }
        return token
    }
    func take(_ what: String, ordinaryExecution: Bool = false) throws -> TeXToken {
        guard let token = try raw(ordinaryExecution: ordinaryExecution) else { throw fail("Unexpected end of input while reading " + what) }
        if token.symbol == .loaderBoundary { throw fail("Incomplete " + what + " at loader boundary") }
        return token
    }

    enum OperandPairUse { case ordinary, letAssignment, definitionHead }

    // Validate both positions before trying a paired read. The cancellation
    // schedule can change how we read the pair, never its execution cost.
    private func operandPair(_ use: OperandPairUse) -> (TeXFrame, TeXToken, TeXToken)? {
        guard primitiveAlignmentEntry == nil, nfssBodyAcquisition == nil,
              !hasDefinedOuterMacro || restrictedScanDepth == 0,
              steps + 2 < stepLimit,
              let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
              frame.cursor <= frame.tokenCount - 2 else { return nil }
        let first = frame.token(at: frame.cursor)
        guard !first.alignmentEnd, first.spelling == .single, first.symbol != .loaderBoundary else { return nil }
        let second = frame.token(at: frame.cursor + 1)
        guard !second.alignmentEnd, second.spelling == .single, second.symbol != .loaderBoundary else { return nil }
        // Check the assignment target before consuming its next token.
        // A definition's second token begins a restricted scan. Fuse only
        // a literal opening brace; this character cannot have an outer meaning.
        if use != .ordinary {
            switch first.symbol {
            case .control, .active: break
            default: return nil
            }
            guard second.symbol.category != 10 else { return nil }
            if use == .definitionHead, second.symbol.category != 1 { return nil }
        }
        return (frame, first, second)
    }

    // Fast path. A poll or a hard limit still requires individual reads.
    func takeOperandPair(_ use: OperandPairUse = .ordinary) throws -> (TeXToken, TeXToken)? {
        guard steps + 2 < cancellationCheckAt,
              let (frame, first, second) = operandPair(use) else { return nil }
        try spend()
        frame.cursor += 2
        point = second.point
        preservePollDistance(afterReading: 2)
        return (first, second)
    }

    func scanOperandPair(_ use: OperandPairUse = .ordinary) throws -> (TeXToken, TeXToken)? {
        if steps + 2 < cancellationCheckAt { return try takeOperandPair(use) }
        guard operandPair(use) != nil else { return nil }
        // The ordinary reader checks the deadline at the exact operand. Only
        // after both reads succeed, account for one scanner operation and
        // retain the distance to the next poll. A hard limit never enters here.
        let first = try take("first operand")
        let second = try take("second operand")
        steps -= 1
        cancellationCheckAt -= 1
        return (first, second)
    }

    func nonspace(_ what: String) throws -> TeXToken {
        var t = try take(what)
        while t.symbol.category == 10 { t = try take(what) }
        return t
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
        if nfssBodyAcquisition == nil, !hasDefinedOuterMacro, primitiveAlignmentEntry == nil,
           let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
           let length = frame.verifiedGroupLength(allowParagraph: allowParagraph),
           length + prefix.count < 250_000 {
            verified = (frame, frame.cursor + length)
        }
        while true {
            try returnEmptyTokenFrames()
            // A group opened on a caller (often via expandafter) may
            // encounter an untouched replacement after returning an empty
            // frame. Its validated body and every substitution are balanced,
            // so copying it preserves the current depth. A partially consumed
            // frame has no such guarantee. The caller owns the closing token.
            if let frame = frames.last, frame.cursor == 0, let whole = frame.verifiedGroups,
               frame.reader == nil, frame.optionExecution == nil,
               nfssBodyAcquisition == nil, !hasDefinedOuterMacro, primitiveAlignmentEntry == nil,
               allowParagraph || whole.paragraphFree, frame.tokenCount + list.count < 250_000 {
                verified = (frame, frame.tokenCount)
            }
            // A prior argument reader established the balance of this exact
            // array. Copy it without repeating per-token brace dispatch. Live
            // meaning checks, input actions and boundary diagnostics continue
            // through the ordinary scanner whenever they can be observable.
            if nfssBodyAcquisition == nil, !hasDefinedOuterMacro, primitiveAlignmentEntry == nil,
               let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
               let segment = frame.balancedArguments[frame.cursor],
               allowParagraph || segment.paragraphFree,
               list.count + segment.tokens.count < 250_000 {
                if depth == 1 { literal.delimiters?.bulk(frame, count: segment.tokens.count, at: list.count) }
                literal.append(segment.tokens.count, from: frame)
                var copied = 0
                while copied < segment.tokens.count {
                    try JobDeadline.check()
                    // One bulk copy is actual interpreter work. Token budget
                    // accounting still belongs to replacement construction.
                    try spend()
                    let end = min(copied + Self.cancellationInterval, segment.tokens.count)
                    list.append(contentsOf: segment.tokens[copied..<end])
                    frame.cursor += end - copied
                    point = segment.tokens[end - 1].point
                    copied = end
                }
                continue
            }
            if let verified, verified.frame === frames.last, verified.frame.cursor < verified.end,
               verified.frame.balancedArguments[verified.frame.cursor] == nil {
                // The argument path above keeps its existing copy charge.
                // Copy only the literal material between arguments. Leave
                // the enclosing close and all return actions to the ordinary scanner.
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
                preservePollDistance(afterReading: frame.cursor - start)
                continue
            }
            // A plain token frame has no read actions before its end. Keep the
            // frame while scanning its next run instead of resolving the input
            // stack and copying the current source point for every token.
            // Stop before all observable checks: the ordinary reader still
            // owns outer meanings, alignment, deadlines, limits and boundaries.
            if nfssBodyAcquisition == nil, !hasDefinedOuterMacro, primitiveAlignmentEntry == nil,
               let frame = frames.last, frame.reader == nil, frame.optionExecution == nil {
                let start = frame.cursor
                let count = min(frame.nextBalancedArgumentStart(after: start) - start,
                                cancellationCheckAt - steps - 1,
                                stepLimit - steps - 1, 249_999 - list.count)
                var cursor = start
                while cursor < start + count {
                    let token = frame.token(at: cursor)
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
                        steps += cursor - start
                        point = token.point
                        return list
                    }
                    if depth == 1 { literal.delimiters?.observe(token, at: list.count) }
                    literal.append(token)
                    list.append(storing ? token.storedToken : token)
                }
                if cursor > start {
                    frame.cursor = cursor
                    steps += cursor - start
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
    // Both an alphabetic constant and an unbraced macro parameter consume
    // one input token. A compact ordinary UTF-8 spelling may have 2–4.
    func singleInputToken(_ token: TeXToken) throws -> TeXToken {
        guard let parts = splitInputSpelling(token) else { return token }
        try push(parts.tail)
        return parts.head
    }

    private func splitInputSpelling(_ token: TeXToken) -> (head: TeXToken, tail: [TeXToken])? {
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

    private func argument(allowParagraph: Bool, literal: inout ArgumentSpelling) throws -> [TeXToken] {
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        var first = try nonspace("argument")
        if let entry = primitiveAlignmentEntry, entry.replaysTerminator,
           try switchAlignmentTemplate(&first, entry: entry, startingArgument: true) {
            first = try nonspace("argument")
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

    func readFile(_ name: String, makeAtLetter: Bool = false, conditional: Bool = false) throws {
        let input: ResolvedInput
        do {
            let preferred = conditional ? preferredConditionalInputPath(name) : nil
            guard let file = try preferred.flatMap({ try virtualSource($0, conditional: true) })
                ?? virtualSource(name, conditional: conditional) else {
                throw BarenError("Cannot read input: " + name)
            }
            input = file
        }
        catch let error as BarenError { throw fail(error.description) }
        let path = input.path
        guard !frames.contains(where: { $0.reader?.file == path }) else { throw fail("Recursive input: " + path) }
        guard frames.count < 512 else { throw fail("Input stack limit exceeded") }
        let byteCount = input.file.byteCount
        sourceBytes += byteCount
        guard sourceBytes <= ProjectInputs.jobLimit else { throw fail("Job input limit exceeded") }
        recordInput(path)
        if loadedTeXSources.insert(path).inserted {
            uniqueSourceBytes += byteCount
            stepLimit = Self.baseStepLimit + min(Self.maximumStepLimit - Self.baseStepLimit,
                                                max(0, uniqueSourceBytes - 262_144) * 4)
        }
        let previous = makeAtLetter ? state.categories["@"] : nil
        if makeAtLetter { state.categories["@"] = 11 }
        // Opening an empty real file installs one empty line. An empty
        // scantokens input reaches everyeof immediately without this line.
        let source = input.file.forTeX()
        let reader = TeXReader(file: path, text: source.text.isEmpty ? "\n" : source.text,
                               octets: source.rawOctets, physicalOctets: !source.rawOctets.isEmpty)
        frames.append(TeXFrame(reader, restoreAt: previous))
    }

    func run(_ entry: String) throws -> EngineResult {
        do { return try runDocument(entry) }
        catch let error as EngineDiagnostic where error.inputStack.isEmpty {
            throw fail(error.reason, at: error.point)
        }
    }

    private var synchronizesControlInput: Bool {
        (pageProfileActive && !preamble) || !io.pending.isEmpty || !firstPageDVIMaterial.isEmpty ||
            tracksColumnShipouts || observesFloatQueues || tracksFootnoteShipouts ||
            tracksColumnTopGlue || !classHeadPrograms.isEmpty
    }

    private func runDocument(_ entry: String) throws -> EngineResult {
        try JobDeadline.check()
        io.entry = try ProjectInputs.relativePath(entry)
        try installKernelConditionals()
        try JobDeadline.check()
        try readFile(entry)
        while !done, let token = try raw(ordinaryExecution: true) {
            if afterAssignmentToken != nil || state.tokenLists[12]?.isEmpty == false || explicitOutput.tracksListTail,
               try startEveryPar(before: token, hook: state.tokenLists[12] ?? []) { continue }
            // These three catcodes cannot expand or denote an assignment.
            // Frozen relax and prefixed tokens retain their normal semantics.
            if case let .character(scalar, category) = token.symbol, (10...12).contains(category),
               !token.frozenRelax, !globalNext, !longNext, !protectedNext, !outerNext {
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
                if !preamble, !state.font.isNull, category != 10 || (state.tokenLists[12]?.isEmpty ?? true), let frame = frames.last {
                    while true {
                        let untilPoll = cancellationCheckAt - steps
                        let limit = min(untilPoll, stepLimit - steps - 1, Self.outputLimit - outputBytes)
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
            if try executeLiteralMacroAppend(token) { continue }
            if try executeTokenRegisterAppend(token) { continue }
            if try expandOne(token, ordinaryExecution: true) { continue }
            try execute(token)
        }
        guard pdfResources.resolved else {
            throw fail("Unresolved PDF page resource object")
        }
        guard !explicitOutput.hasPending else { throw fail("Unprocessed custom output material at end of document") }
        guard nfssBodyAcquisition == nil else { throw fail("Unfinished NFSS body acquisition") }
        guard saved.isEmpty else { throw fail("Unclosed group") }
        guard conditions.isEmpty else { throw fail("Unclosed conditional") }
        guard !globalNext && !longNext && !protectedNext && !outerNext else { throw fail("Incomplete assignment prefix") }
        try checkClassFloats()
        guard !pendingSpanningFloat else { throw fail("Unclosed spanning float") }
        guard currentFloat == nil else { throw fail("Missing float submission after \\@endfloatbox") }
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
        if pageProfileActive || !io.pending.isEmpty || !firstPageDVIMaterial.isEmpty || tracksFootnoteShipouts || tracksColumnTopGlue || !classHeadPrograms.isEmpty {
            try synchronizeFileIO()
            let document = try finishPendingPages(&result)
            if let first = document.pages.first, !firstPageDVIMaterial.isEmpty {
                try validateFirstPageDVI(width: first.widthSP, height: first.heightSP)
            }
            // Writes shipped on the final page append to the diagnostic stream.
            let warnings = Array(document.messages.dropFirst(result.messages.count))
            result.messages = messages
            renderedDocument = PageDocument(version: document.version, units: document.units, producer: document.producer,
                                            pages: document.pages, inputs: inputs, messages: messages + warnings,
                                            dviHeaderFiles: dviHeaderFiles.isEmpty ? nil : dviHeaderFiles,
                                            dviPGFPrologs: dviPGFPrologs.isEmpty ? nil : dviPGFPrologs)
        }
        if !didFinishContents { try finishContents() }
        result.firstLaTeXCaseConversionForTimes = firstLaTeXCaseConversionForTimes
        result.pdfGlyphToUnicodeMappings = pdfGlyphToUnicodeMappings
        result.pdfGenerateUnicode = state.pdfIntegerParameters.generateUnicode == 1 ? nil : state.pdfIntegerParameters.generateUnicode
        result.dviHeaderFiles = dviHeaderFiles
        result.dviPGFPrologs = dviPGFPrologs
        return result
    }

    // The detached last builder must not share a stack frame with the
    // entire document run, which can itself enter the page builder.
    @inline(never)
    private func finishPendingPages(_ result: inout EngineResult) throws -> PageDocument {
        guard var builder = pageProbe else { throw fail("Missing pending output page builder") }
        pageProbe = nil
        let document = try builder.build(result, fromEvent: pageProbeIndex)
        result.packedRunningHeads = builder.packedRunningHeads
        result.packedColumnTopGlues = builder.packedColumnTopGlues
        result.packedFootnoteSeparators = builder.packedFootnoteSeparators
        try applyStandardOutputTransitions(builder.takeStandardOutputTransitions())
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
        if symbol.encoding == .ts1, case .computerModern(let name) = state.font.face,
           NewTXFonts.termes.contains(name) {
            // TS1 selects its own shape and multiplier at the NFSS request,
            // independently of the current text TFM's physical size.
            guard try textValue([controlToken("f@encoding")]) == "OT1",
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
                applyingGlobalDefinitions: Bool = true) {
        let global = applyingGlobalDefinitions ? assignmentIsGlobal(requestedGlobal) : requestedGlobal
        if isPackingRunningPageMaterial, global, let name = target.name,
           runningPageResetTargets.contains(name), runningPageResetAssignment == nil {
            // A global assignment of an equal outer meaning still changes the
            // physical frame's reset meaning. Do not infer absence of effects
            // from comparing only the state before and after the field box.
            runningPageResetAssignment = name
        }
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
        state.defineSymbol(target, as: value, conditionalCode: conditionalCode)
        if state.implicitlyCreatedControls.contains(target) { state.implicitlyCreatedControls.remove(target) }
        if state.nativeNFSSFontCaches.contains(target) { state.nativeNFSSFontCaches.remove(target) }
        if global {
            for i in saved.indices {
                saved[i].defineSymbol(target, as: value, conditionalCode: conditionalCode)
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
                            spelling: rawUTF8 && scalar.value >= 128 ? .utf8Scalar : .single)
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
        guard expansionDepth < 64 else { throw fail("Expansion nesting limit exceeded") }
        expansionDepth += 1
        let outerPoint = point
        suspendedInputs.append(frames)
        let oldDepth = restrictedScanDepth
        if use != .ordinary { restrictedScanDepth += 1 }
        defer { restrictedScanDepth = oldDepth }
        frames = []
        defer { frames = suspendedInputs.removeLast(); point = outerPoint; expansionDepth -= 1 }
        try push(tokens)
        return try expandedListBody(use: use, balanced: false)
    }

    // In an edef the end of the replacement text is determined as TeX
    // expands its input. An expansion may supply a brace to a nested scanner.
    func expandedListBody(use: ExpandedListUse, balanced: Bool) throws -> [TeXToken] {
        var nesting = balanced ? 1 : 0
        var result: [TeXToken] = []
        while true {
            try returnEmptyTokenFrames()
            // A literal name proves single-byte characters of categories
            // 10...12 without protection, controls or alignment actions.
            // Copy their tokens, not the spelling: source positions and
            // categories still belong to each original character. Case
            // scanning and the first token past the limit stay on raw().
            if use != .caseConversion, primitiveAlignmentEntry == nil, nfssBodyAcquisition == nil,
               let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
               let count = frame.literalName?.utf8.count,
               count >= 2, count <= Self.cancellationInterval, count + result.count <= 250_000 {
                try JobDeadline.check()
                try spend()
                let old = frame.cursor
                point = frame.appendGroupSlice(until: old + count, to: &result)
                preservePollDistance(afterReading: frame.cursor - old)
                continue
            }
            guard var t = try raw() else { break }
            if t.symbol == .loaderBoundary { throw fail("Incomplete expanded token list at loader boundary") }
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
            } else if try expandOne(t) { continue }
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
        let parsed = try expandList(tokens)
        for t in parsed {
            if let x = t.symbol.literal, let cat = t.symbol.category, ([10,11,12].contains(cat) || cat >= 16 || (filename && x == "_" && cat == 8)) { consume(x, false) }
            else if case .control(let name) = t.symbol, ["%", "#", "$", "_", "&", "{", "}", " "].contains(name) { consume(name, name == " ") }
            else if t.symbol.category != 1 && t.symbol.category != 2 { throw fail("Expected text, found " + t.symbol.notation) }
        }
    }
    func textValue(_ tokens: [TeXToken]) throws -> String {
        var result = ""
        try scanText(tokens) { text, _ in result += text }
        return result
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
                    ? argument(allowParagraph: m.isLong, literal: &literal)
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
           !globalNext, !outerNext, !longNext, !protectedNext, afterAssignmentToken == nil,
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
                    preservePollDistance(afterReading: reads - 2)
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
                    preservePollDistance(afterReading: 17 - choice.tests)
                    if choice.tests == 2 { try spend() }
                    try installTokenFrame(choice.frame, newlyAllocated: 0)
                    return
                }
            }
        }
        // Validation proved the entire body contains no parameter marker.
        // Still scan all arguments, including unused ones, before sharing it.
        if m.branchLiterals != nil {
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
            let splice = TeXTokenSplice(prefix: body[..<marker], argument: argument[...],
                                       suffix: body[(marker + 2)...])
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
            if matched == 0, let frame = frames.last, frame.reader == nil,
               frame.optionExecution == nil, primitiveAlignmentEntry == nil, nfssBodyAcquisition == nil {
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
                            preservePollDistance(afterReading: frame.cursor - old)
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
                            preservePollDistance(afterReading: frame.cursor - old)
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
                    preservePollDistance(afterReading: frame.cursor - start)
                    continue
                }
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

    func getMeaning(_ t: TeXToken) -> TeXMeaning? {
        if t.alignmentEnd { return nil }
        if t.frozenRelax { return .alias(.control("relax")) }
        if case .character = t.symbol { return nil }
        if case .fontIdentifier(_, let font) = t.symbol {
            return font.map(TeXMeaning.textFont) ?? .alias(.control("nullfont"))
        }
        if let definition = state.definitions[t.symbol] { return definition }
        return hidesImplicitLink(t.symbol) ? .undefined : nil
    }

    func expandOne(_ t: TeXToken, deferBranchAt depth: Int? = nil, ordinaryExecution: Bool = false) throws -> Bool {
        if t.protected || t.frozenRelax || t.alignmentEnd { return false }
        if case .character = t.symbol { return false }
        guard expansionDepth < 64 else { throw fail("Expansion nesting limit exceeded") }
        expansionDepth += 1
        defer { expansionDepth -= 1 }
        if let meaning = getMeaning(t) {
            switch meaning {
            case .noexpandRelax, .textFont, .japaneseFont, .mathCharacterConstant, .characterConstant, .japaneseCharacterConstant, .dimensionRegister, .countRegister, .skipRegister, .muSkipRegister, .tokenRegister: return false
            case .macro(let m):
                // Preserve the normal list writer for a copy of the
                // kernel macro too. Patched copies run their actual body.
                if ordinaryExecution, m.isLong, m.delimiters.count == 2,
                   m.body.first?.symbol == .control("protected@write"),
                   try hasKernelMeaning(t, named: "addtocontents") {
                    try push([TeXToken(symbol: .control("baren@addtocontents"), point: t.point)])
                    return true
                }
                if ordinaryExecution, try executeUnexpandedMacroAppend(t, macro: m) { return true }
                do {
                    if ordinaryExecution, try executeTokenListDefinition(t, macro: m) { return true }
                    if ordinaryExecution, try executeTokenRegisterAssignment(t, macro: m) { return true }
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
                if t.symbol == .control("["), !m.body.isEmpty { frames.last?.displayDelimiterSite = t.point }
                return true
            case .undefined:
                try recover(fail("Undefined control sequence " + t.symbol.notation))
                return true
            case .alias(let original):
                return try expandPrimitive(original, at: t.point, deferBranchAt: depth, input: t.symbol)
            }
        }
        if try expandPrimitive(t.symbol, at: t.point, deferBranchAt: depth) { return true }
        if interaction != nil, t.symbol != .loaderBoundary, !isDefined(t.symbol) {
            try recover(fail("Undefined control sequence " + t.symbol.notation))
            return true
        }
        return false
    }
    func expandPrimitive(_ symbol: TeXSymbol, at p: SourcePoint, deferBranchAt depth: Int?, input: TeXSymbol? = nil) throws -> Bool {
        guard let name = symbol.name else { return false }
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
            try evaluateCondition(name, type: type, depth: depth)
            return true
        }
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
        case "baren@strcase", "baren@strcasef", "baren@strcasevf":
            try stringCase(variable: name == "baren@strcasevf", fallback: name != "baren@strcase")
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
            if !tokens.isEmpty { try observeLaTeXCaseConversionForTimes(at: p) }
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
                let path = io.convertedEPS[input.path]?.source ?? input.path
                if io.captureInputs {
                    if let previous = io.fileTimes[path], previous != time {
                        throw fail("Input modification time changed: " + path)
                    }
                    io.fileTimes[path] = time
                }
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
                try push(symbolList(String(file.file.byteCount), p))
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
        case "ptexrevision" where engineProfile == .pTeX, "uptexrevision" where engineProfile == .pTeX:
            try push(symbolList(name == "ptexrevision" ? ".1" : ".30", p)); return true
        case "pdftexrevision" where engineProfile.usesPDFTeXPrimitives:
            try push(symbolList("26", p)); return true
        case "eTeXrevision":
            try push(symbolList(".6", p)); return true
        case "jobname":
            try push(symbolList(String(io.auxPath.dropLast(4)), p,
                                rawUTF8: engineProfile.usesPDFTeXPrimitives)); return true
        case "noexpand":
            let oldDepth = restrictedScanDepth
            restrictedScanDepth = 0
            defer { restrictedScanDepth = oldDepth }
            // Keep the one-read marker on its own frame. It cannot enter
            // a verified replacement or a bulk-copied argument segment.
            var t = try take("noexpand operand")
            switch t.symbol {
            case .control, .active: t.protected = true
            default: break
            }
            try push([t]); return true
        case "expandafter":
            let (first, next) = try scanOperandPair() ??
                (take("expandafter first operand"), take("expandafter second operand"))
            guard expansionDepth < 64 else { throw fail("expandafter nesting limit exceeded") }
            expansionDepth += 1
            defer { expansionDepth -= 1 }
            if try !expandOne(next, deferBranchAt: depth) {
                if !next.protected, !next.frozenRelax, !isDefined(next.symbol) {
                    try recover(fail("Undefined control sequence " + next.symbol.notation, at: next.point))
                } else { try putBackExpanded(next) }
            }
            try putBackExpanded(first); return true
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
            switch fontIdentifiers.printed(token.symbol) {
            case .loaderBoundary: throw fail("Incomplete string operand at loader boundary")
            case .active(let c), .character(let c, _): spelling = String(c)
            case .control(let name), .fontIdentifier(let name, _):
                let prefix = (0...255).contains(state.escapeCharacter)
                    ? String(Unicode.Scalar(state.escapeCharacter)!) : ""
                // TeX prints the null control sequence as \csname\endcsname.
                spelling = name.isEmpty ? prefix + "csname" + prefix + "endcsname" : prefix + name
            }
            try push(spelledCharacters(spelling, of: token, at: p)); return true
        case "csname":
            let key = try scanControlName(deferBranchAt: depth)
            if !isDefined(key.symbol) {
                // An explicit let-to-undefined leaves an entry and must not
                // regain implicit origin when csname subsequently creates relax.
                let wasAbsent = state.definitions[key.symbol] == nil
                assign(key.symbol, .alias(.control("relax")), global: false, applyingGlobalDefinitions: false)
                if wasAbsent { state.implicitlyCreatedControls.insert(key.symbol) }
            }
            try push([key]); return true
        case "MakeUppercase", "MakeLowercase":
            let tokens = try expandList(argument(), use: .caseConversion)
            if !tokens.isEmpty { try observeLaTeXCaseConversionForTimes(at: p) }
            try pushExpansion(casedHeadTokens(tokens, uppercase: name == "MakeUppercase")); return true
        case "unless":
            let token = try take("conditional after unless")
            guard let test = primitiveName(token), test != "ifcase", let type = conditionalCode(test) else {
                throw fail("Expected a conditional other than ifcase after unless")
            }
            try evaluateCondition(test, type: -type, depth: depth)
            return true
        case "or":
            guard conditions.last?.branch == .caseBranch else { throw fail("Unexpected or") }
            try skipBranch(stopAtElse: false); return true
        case "else":
            guard let active = conditions.last?.branch, active != .elseBranch else { throw fail("Unexpected else") }
            try skipBranch(stopAtElse: false); return true
        case "fi":
            guard conditions.popLast() != nil else { throw fail("Unexpected fi") }
            return true
        case "arabic", "roman", "Roman", "alph", "Alph", "@arabic", "@roman", "@Roman", "@alph", "@Alph":
            try expandCounterRepresentation(name,at:p,depth:depth); return true
        case "value":
            let target = TeXSymbol.control("c@" + (try textArg()))
            if !isDefined(target) { assign(target,.alias(.control("relax")),global:false, applyingGlobalDefinitions: false) }
            try push([TeXToken(symbol:target,point:p)]); return true
        case "baren@unexposedfloatlist":
            throw fail("Box registers of a pending float list are unsupported: " + (try textArg()))
        case "topmark", "firstmark", "botmark", "splitfirstmark", "splitbotmark",
             "topmarks", "firstmarks", "botmarks", "splitfirstmarks", "splitbotmarks":
            try pushExpansion(readMarkValue(name, deferBranchAt: depth))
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
                let next = cancellationCheckAt
                try spend()
                cancellationCheckAt = next == Int.max ? next : next + 1
                frame.indexShortRegisterText()
            }
            return true
        default: return false
        }
    }
    func scanControlName(deferBranchAt depth: Int?) throws -> TeXToken {
        csNameDepth += 1
        defer { csNameDepth -= 1 }
        let origin = point
        var name = ""
        var multibyte = false
        while true {
            try returnEmptyTokenFrames()
            // Use only bytes verified during definition or argument scanning.
            // Only the original endcsname may finish a verified literal
            // span in the same frame. Live aliases and input boundaries
            // remain on the single-token reader.
            if let frame = frames.last, let literal = frame.literalName,
               literal.utf8.count <= Self.cancellationInterval,
               frame.reader == nil, frame.optionExecution == nil,
               primitiveAlignmentEntry == nil, nfssBodyAcquisition == nil {
                try JobDeadline.check()
                try spend()
                let count = literal.utf8.count
                name.append(literal)
                let next = frame.cursor + count
                if next < frame.tokenCount, count < Self.cancellationInterval,
                   !hasDefinedOuterMacro, steps + 1 < stepLimit {
                    let end = frame.token(at: next)
                    if end.symbol == .control("endcsname"), !end.protected, !end.storedAfterNoexpand, !end.frozenRelax,
                       !end.alignmentEnd, end.alignmentRead == 0, end.spelling == .single,
                       isOriginalPrimitive(end) {
                        frame.cursor = next + 1
                        point = end.point
                        preservePollDistance(afterReading: count + 1)
                        break
                    }
                }
                frame.cursor = next
                point = frame.token(at: next - 1).point
                preservePollDistance(afterReading: count)
                continue
            }
            let token = try take("endcsname")
            if primitiveName(token) == "endcsname" { break }
            if try expandOne(token, deferBranchAt: depth) { continue }
            guard let character = token.symbol.literal else { throw fail("Invalid csname token") }
            if token.spelling == .utf8Scalar { multibyte = true }
            name += character
        }
        return TeXToken(symbol: .control(name), point: origin, spelling: multibyte ? .utf8ControlName : .single)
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
        let probe = try branchesToSkip == 0 ? startBranchProbe(stopAtElse: stopAtElse) : nil
        var remaining = branchesToSkip
        var nesting = 0
        while true {
            try returnEmptyTokenFrames()
            // An indexed run contains no control, active token, brace, loader
            // marker or alignment action. Jump directly to its final token.
            // Keep all live meanings (including aliases of if/else/or/fi)
            // and all input-frame transitions on the ordinary reader.
            if let frame = frames.last,
               let count = frame.branchLiteralLengths?[frame.cursor]
                   ?? frame.literalName?.utf8.count,
               count <= Self.cancellationInterval,
               frame.reader == nil, frame.optionExecution == nil,
               primitiveAlignmentEntry == nil, nfssBodyAcquisition == nil {
                try JobDeadline.check()
                // One bounded cursor jump replaces count calls to raw().
                // No per-token scan or copy occurs during the jump.
                try spend()
                preservePollDistance(afterReading: count)
                frame.cursor += count
                point = frame.token(at: frame.cursor - 1).point
                continue
            }
            let t = try take("end of conditional from " + branchOrigin.file + ":" + String(branchOrigin.line))
            if let name = primitiveName(t), conditionalCode(name) != nil {
                nesting += 1
                continue
            }
            switch primitiveName(t) {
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
        if hidesImplicitLink(s) { return false }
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
            return x.isLong == y.isLong && x.isOuter == y.isOuter && x.isProtected == y.isProtected && symbols(x.prefix) == symbols(y.prefix) && symbols(macroBodyForMeaning(x.body)) == symbols(macroBodyForMeaning(y.body))
                && x.parameterMarkers == y.parameterMarkers
                && x.delimiters.map(symbols) == y.delimiters.map(symbols)
                && x.optionalFirst.map(symbols) == y.optionalFirst.map(symbols)
                && x.isDocumentCommandWrapper == y.isDocumentCommandWrapper
                && x.documentArguments == y.documentArguments
        }
        if case .macro(_)? = left { return false }
        if case .macro(_)? = right { return false }
        func original(_ m: TeXMeaning?, _ symbol: TeXSymbol) -> TeXSymbol {
            if case .alias(let original)? = m { return original }; return symbol
        }
        return original(left,leftSymbol).formatCharacterMeaning == original(right,rightSymbol).formatCharacterMeaning
    }
}
