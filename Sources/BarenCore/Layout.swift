import BarenParagraph
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

private let sp: Int64 = 65_536

// Scale the bounded printable-ASCII profile once per selected size. Line
// layout needs glyph height and depth as well as the horizontal advance.
private struct FaceKey: Hashable {
    let font: BarenFontFace
    let size: Int64
}

private struct ScaledFace {
    let font: BarenFontFace
    struct Glyph {
        let width: Int64
        let height: Int64
        let depth: Int64
    }
    let size: Int64
    let space: Int64
    let extraSpace: Int64
    let spaceStretch: Int64
    let spaceShrink: Int64
    let glyphs: [Glyph?]

    init(_ metrics: TeXFontMetrics, size: Int64, font: BarenFontFace = .regular) {
        self.font = font
        self.size = size
        let glue = metrics.interwordGlue(at: size)
        self.extraSpace = metrics.extraSpace(at: size) ?? 0
        self.space = glue?.space ?? 0
        self.spaceStretch = glue?.stretch ?? 0
        self.spaceShrink = glue?.shrink ?? 0
        self.glyphs = (UInt8(32)...126).map { slot in
            guard let w = metrics.width(of: slot, at: size),
                  let h = metrics.height(of: slot, at: size),
                  let d = metrics.depth(of: slot, at: size) else { return nil }
            return Glyph(width: w, height: h, depth: d)
        }
    }
}

private struct WordLanguage: Equatable {
    var id = 0
    var leftMinimum = 2
    var rightMinimum = 3
    init() {}
    init(_ parameters: ParagraphParameters) {
        id = parameters.languageID
        leftMinimum = Int(min(63, max(1, parameters.leftHyphenMinimum)))
        rightMinimum = Int(min(63, max(1, parameters.rightHyphenMinimum)))
    }
}

private struct PackedSpan: Sendable {
    let count: Int
    let height: Int64
    let depth: Int64
    let raw: Word?
    let material: Int?
    let boxHeight: Int64?
    let boxDepth: Int64?
    let shift: Int64
    // Offsets are relative to this packed box. Nested boxes own their rules;
    // only direct children inherit this box's later height/depth edits.
    let runningRules: [Int: (height: Int64?, depth: Int64?)]
    // A box in a discretionary replacement is still one box for tail
    // observations, but TeX does not let lastbox detach it from that list.
    var isDiscretionaryReplacement = false
}

// A dormant page builder must not reserve inline space for every
// optional box, float, and column. The payload is immutable while
// shared. Replacing or clearing the slot affects only this builder.
@propertyWrapper
private enum PendingMaterial<Value> {
    case empty
    indirect case held(Value)

    init() { self = .empty }

    var wrappedValue: Value? {
        get {
            if case let .held(value) = self { return value }
            return nil
        }
        set { self = newValue.map(Self.held) ?? .empty }
    }
}

extension PendingMaterial: Sendable where Value: Sendable {}

// A following glue node can introduce a paragraph breakpoint and move a
// kern or mathoff width to the discardable side of that breakpoint. Keep
// just the information needed to undo the split if \unskip removes the glue.
private enum GlueBreakOrigin {
    case word
    indirect case explicitKern(Fragment)
    case mathSurround(InlineFormula)
    case afterDiscretionary
    case leadingKern
    case mathOff(hadWidth: Bool, wasEmpty: Bool)
}

private struct Word: Sendable {
    var glueBreakOrigin: GlueBreakOrigin?
    var verticalAdjustments: [Int] = []
    // A nested box stays indivisible when the enclosing hbox is unpacked.
    // The fragment range also preserves dimensions explicitly assigned to it.
    var packedSpans: [Int: PackedSpan] = [:]
    // Only the vbox that owns a running rule can change its painted
    // width. Its balancing kern and stored advance remain as packed.
    var runningWidths: [Int: (height: Int64, depth: Int64)] = [:]
    // Only the insertion's own list can be unboxed during column packing.
    // A node index identifies its first rendered fragment without guessing
    // from y coordinates, which may repeat or decrease after a kern.
    var insertionStarts: [Int: Int] = [:]
    // Prefix extents belong to this list, never to a copied/unboxed fragment.
    // A directly appended leader can then be removed without rescanning it.
    var leaderPrefixExtents: [Int: (height: Int64, depth: Int64)] = [:]
    var boxNestingDepth = 0
    var japaneseBoundary: JapaneseParagraphBoundary?
    var independentlyRoundedJapaneseGlue = false
    var lineBreakExtra: TeXGlue?
    var lineBreakStarred = false
    var endsWithExplicitPenalty = false
    var endsWithMathPenalty = false
    var retainedJapaneseTail: JapaneseParagraphTail?
    var hasUnboxedJapanese = false
    var sealsJapaneseBox = false
    var prefixWidth: Int64? = nil
    var discretionaryStart: DiscretionaryStartWidths? = nil
    var hyphenAdjustment: Int64? = nil
    var breakPenalty: Int64 = 0
    // The shaped fragment remains intact when copying and rejoining words.
    @PendingMaterial var hyphenAtBreak: Fragment?
    var discretionary: DiscretionaryLists?
    var emptyDiscardableSegment = false
    var trailingMathOffAfterDiscretionary: Int64?
    var leadingEndsInKern = false
    var fragments: [Fragment] = []
    var additionalLeading: [TeXGlue] = []
    // Some older paragraph paths encode kern or math boundary nodes in the
    // same array as glue. Do not claim an unpackable list after that loss.
    var hasUnretainedLeadingMaterial = false
    var gapBefore: Int64 = 0
    var gapStretch: Int64 = 0
    var gapShrink: Int64 = 0
    // Even an interword glue with all dimensions zero is a real node.
    // Retain its presence when a paragraph line is later unpacked.
    var hasLeadingInterwordGlue = false
    var isAutomaticHyphen = false
    var language = WordLanguage()

    var isDiscardableAtLineStart: Bool {
        discretionary == nil && (emptyDiscardableSegment || (fragments.count == 1 && fragments[0].formula?.discardableTail == true))
    }

    mutating func takeClosingMathSurround() -> Int64 {
        guard let last = fragments.last, !last.endsJapaneseBox,
              let formula = last.formula, formula.closingSurround != 0 else { return 0 }
        let amount = formula.closingSurround
        let index = fragments.count - 1
        fragments[index].width -= amount
        fragments[index].formula = InlineFormula(formula.box, surround: formula.surround, discardableTail: formula.discardableTail)
        width -= amount
        return amount
    }

    var leadingGlue: TeXGlue {
        TeXGlue(widthSP: gapBefore, stretch: .init(amountSP: gapStretch), shrink: .init(amountSP: gapShrink))
    }
    var hasLeadingGap: Bool { hasLeadingInterwordGlue || leadingGlue != TeXGlue() }
    var trailingGlue: TeXGlue? {
        if let last = fragments.last { return last.flexGlue }
        if leadingEndsInKern { return nil }
        return additionalLeading.last ?? (hasLeadingGap ? leadingGlue : nil)
    }
    var height: Int64 = 0
    var depth: Int64 = 0
    var width: Int64 = 0
}

private extension PackedSpan {
    func remappingWrites(_ replacements: [Int: Int]) -> PackedSpan {
        guard !replacements.isEmpty else { return self }
        return PackedSpan(count: count, height: height, depth: depth, raw: raw?.remappingWrites(replacements), material: material,
                          boxHeight: boxHeight, boxDepth: boxDepth, shift: shift, runningRules: runningRules,
                          isDiscretionaryReplacement: isDiscretionaryReplacement)
    }
}

private extension Word {
    mutating func retainTrailingBreak(from original: Word, isFinalPiece: Bool) {
        // A penalty after the word does not prevent a discretionary break
        // inside its letters. It still follows the final reconstructed
        // piece, including a forced break and its vertical adjustment.
        breakPenalty = isFinalPiece ? original.breakPenalty : 0
        endsWithExplicitPenalty = isFinalPiece && original.endsWithExplicitPenalty
        lineBreakExtra = isFinalPiece ? original.lineBreakExtra : nil
        lineBreakStarred = isFinalPiece && original.lineBreakStarred
    }

    func remappingWrites(_ replacements: [Int: Int]) -> Word {
        guard !replacements.isEmpty else { return self }
        var copy = self
        for index in copy.fragments.indices {
            copy.fragments[index].remapDeferredOperations(replacements)
        }
        for (index, span) in packedSpans { copy.packedSpans[index] = span.remappingWrites(replacements) }
        return copy
    }
}

private struct OpenHorizontalBox {
    let width: HorizontalBoxWidth
    var alignmentAdjustment: LineGlueAdjustment?
    var rawBox: Word?
    var isDiscretionaryList = false
    var countsUpTeXNodes = false
    var packedNodes: [Int: Int] = [:]
    let outerWord: Word
    var measurement: (spaceFactor: Int, ignoresSpaces: Bool, lastGlue: TeXGlue?)? = nil
    let wasHorizontal: Bool
    let source: SourcePoint
}

// Fragment offsets in packed boxes refer to their original child list.
// Walk it iteratively so a nested box gets its own DVI push and pop. A
// flattened interval would let its last character change the next H.S.
private struct DVIBoxCursor {
    private struct Level {
        let tag: DVIBoxIdentity
        let start: Int
        let end: Int
        let children: [Int: PackedSpan]
    }
    private var active: [Level] = []

    mutating func box(at index: Int, in word: Word) throws -> DVIBoxIdentity? {
        while let top = active.last, index >= top.end { active.removeLast() }
        while true {
            let parent = active.last
            let spans = parent?.children ?? word.packedSpans
            guard let span = spans[index - (parent?.start ?? 0)], !span.isDiscretionaryReplacement else {
                return parent?.tag
            }
            guard span.count > 0,
                  index + span.count <= (parent?.end ?? word.fragments.count) else {
                throw BarenError("Unsupported nested DVI box structure")
            }
            active.append(Level(tag: DVIBoxIdentity(parent: parent?.tag), start: index, end: index + span.count,
                                children: span.raw?.packedSpans ?? [:]))
        }
    }
}

// Box lists built in a running field normally die with its measurement
// layout. A global strut retains packed descendants as well as the raw
// nodes for unboxing. Retain only reachable material created on this page.
struct RunningBoxContents: Sendable {
    fileprivate var packed: [Int: Word] = [:]
    fileprivate var raw: [Int: Word] = [:]
}

// The painted line and its native packet must describe the same order.
// Keep the existing indirect LayoutMark payloads: neither a footnote nor a
// float needs to be copied into a second, independently ordered list.
private struct PaintedLineMigrations {
    struct Event {
        let mark: LayoutMark
        let marksBefore: Int
    }

    private(set) var events: [Event] = []
    private var lineStart: Int?
    private(set) var hasFloats = false

    mutating func beginLine() { lineStart = events.count }
    mutating func endLine() { lineStart = nil }

    mutating func append(_ mark: LayoutMark, marksBefore: Int) {
        switch mark {
        case .float: hasFloats = true
        case .footnote: break
        case .pageMark:
            // Vertical page marks are not part of the next horizontal line.
            guard lineStart != nil else { return }
        default: return
        }
        events.append(Event(mark: mark, marksBefore: marksBefore))
    }

    var nativeMarks: [LayoutMark] {
        guard let lineStart, lineStart < events.count else { return [] }
        return events[lineStart...].map(\.mark)
    }
}

struct ParagraphLayout {
    var observeBoxPacking: ((BoxPackingObservation) -> Void)?
    let metrics: TeXFontMetrics
    var fontProfile: BarenFontProfile = .bundled
    private var trackDVIBoxes = false
    private var japaneseOutput = false

    // A preamble may start the builder before package selection is final.
    mutating func startDVIBoxTracking() { trackDVIBoxes = true }
    private var nextTextStartsFragment = false
    private var pendingLiteralHyphen = false
    private var pendingDisplacement = false
    private var japaneseParagraphSettingsWereUsed = false
    private var japaneseParagraphSettings = JapaneseSpacing(latinCodes: [:], japaneseCodes: [:])
    private var pdfMedia = PDFMediaRegisters()
    private var paperWidth = 360 * sp
    private var paperHeight = 220 * sp
    private var textWidth = 300 * sp
    private var columnWidth: Int64?
    private var columnRule: Int64 = 0
    private var measure: Int64 { columnWidth ?? textWidth }
    private var bodyColumnHeight: Int64 { textHeight - (columnHeading?.height ?? 0) - spanningReserve }
    // The room remaining after reservations is independent of both
    // textheight and a manual vsize (the current page builder's goal).
    private var assignedColumnHeight: Int64?
    private var packedColumnHeight: Int64 { assignedColumnHeight ?? bodyColumnHeight }
    private var roomBeforeReservations: Int64?
    private var currentColumnRoom: Int64 {
        (roomBeforeReservations ?? bodyColumnHeight) - topReserve - bottomReserve
    }
    var outputColumnDimensions: (height: Int64, room: Int64) {
        enclosingLayouts.last?.outputColumnDimensions ?? (packedColumnHeight, currentColumnRoom)
    }
    // LaTeX saves the completed left column until its partner is ready.
    // Both columns' deferred writes are expanded only at physical shipout.
    @PendingMaterial private var firstColumn: (page: BarenPage, writes: [Int], marks: [ColumnMark], hasFloatingMaterial: Bool)?
    var isFirstColumn: Bool { enclosingLayouts.last?.isFirstColumn ?? (firstColumn == nil) }
    private var completedColumns = 0
    var columnShipouts: Int { enclosingLayouts.last?.columnShipouts ?? completedColumns }
    private var textHeight = 155 * sp
    private var maxDepth = 4 * sp
    private var activeMaxDepth = 4 * sp
    var makeFootnoteSeparator: ((Int64, TeXMarkSnapshot) throws -> FootnoteSeparator)?
    private var columnFootnotes: [ColumnFootnote] = []
    private var lineMigrations = PaintedLineMigrations()
    private var footnoteReserve: Int64 = 0
    private var footnoteSkip: TeXGlue? { columnFootnotes.first?.skip }
    private var packedFootnoteTop: Int64?
    private var packedInsertionGlue: (set: PageGlueSet, prefix: PageFlex)?
    private var packedSeparator = FootnoteSeparator()
    private(set) var packedFootnoteSeparators: [FootnoteSeparator] = []
    private var replayedSeparators = 0
    // TeX still reserves space for insertions while choosing the break. A
    // positive holdinginserts leaves their nodes in box 255 at output time.
    // The stock routine sees an empty footins box; shipout skips those nodes.
    private var placesFootnotes: Bool { holdingInserts <= 0 && !columnFootnotes.isEmpty }
    private var outputFootnoteSkip: TeXGlue? { placesFootnotes ? packedSeparator.skip ?? footnoteSkip : nil }
    private var outputFootnoteHeight: Int64 {
        guard placesFootnotes, let last = columnFootnotes.last else { return 0 }
        let lastDepth = bottomFloats.isEmpty || japaneseOutput ? min(last.unboxedDepth, activeMaxDepth) : 0
        return footnoteReserve - (footnoteSkip?.widthSP ?? 0) + (outputFootnoteSkip?.widthSP ?? 0) + packedSeparator.height - lastDepth
    }
    private var pageGoal = 155 * sp
    // Assigning pageshrink changes the page-builder accumulator, never the
    // actual node glue retained for packing. A new page discards this offset.
    private var pageShrinkAdjustment: Int64 = 0
    private var columnPackingGoal = 155 * sp
    // vsize controls the next page's break goal. Once the first box has
    // entered the page, later assignments leave its frozen goal unchanged.
    private var verticalPageSize: Int64?
    private var columnMargins: (odd: Int64, even: Int64)?
    private var left = 25 * sp
    private var top = 45 * sp
    private var lineSkip = sp
    private var lineSkipLimit: Int64 = 0
    private var leading = 13 * sp
    private var penalties = PagePenalties()
    private var paragraphParameters = ParagraphParameters()
    private var boxes: [PageBox] = []
    private var candidates: [PageBreakPoint] = []
    private var bestCandidate: Int?
    private var bestCost = PageBreakCost.awful
    private var glueBreakAllowed = false
    // TeX still exposes a glue node that the page builder discarded at the
    // top of a page. Only retained glue may be removed from pending geometry.
    // Glue from an outer vertical skip stays on TeX's contribution
    // list until the page builder is triggered. A following unskip can
    // remove it without offering a break or changing the held depth.
    private var pendingSourceSkips: [TeXGlue] = []
    private var observedVerticalGlue: TeXGlue?
    private var observedVerticalNodeType: Int? = -1
    private var observedVerticalPenalty: Int64?

    // The page builder remembers the last contribution examined, even if
    // it was dropped at the top of the page. A returned custom list may
    // have additional material that has not been modeled as a source node.
    var standardVerticalPenalty: Int64? {
        guard !horizontalMode, pendingNativeSourceTail == nil, nativeOutputReturnGeneration == 0,
              let type = observedVerticalNodeType, type != -1 else { return nil }
        return type == 13 ? observedVerticalPenalty : 0
    }
    private var observedVerticalBoxMaterial: Int?
    // A kern becomes a legal breakpoint only when the next node is glue;
    // that breakpoint precedes the kern and excludes its held depth.
    private var pendingBreakBeforeKern: (amount: Int64, outputDepth: Int64)?
    var currentLastNodeType: Int? {
        guard !horizontalMode else { return nil }
        if !pendingSourceSkips.isEmpty { return 11 }
        if let tail = pendingNativeSourceTail {
            switch tail {
            case .addVerticalGlue, .verticalLeaders: return 11
            case .verticalKern: return 12
            case .primitiveMark, .runningMark, .formattedRunningMark: return 5
            case .penalty: return 13
            case .appendStoredBox(_, _, _, _, _, let snapshot, _):
                guard let box = snapshot?.box else { return nil }
                return box.representedVerticalNodeType ?? (box.verticalList == nil ? 1 : 2)
            default: return 9
            }
        }
        return observedVerticalNodeType
    }
    var currentLastNodeBoxMaterial: Int? {
        horizontalMode || !pendingSourceSkips.isEmpty || pendingNativeSourceTail != nil ? nil : observedVerticalBoxMaterial
    }

    private mutating func observeVerticalNode(_ type: Int?, material: Int? = nil, penalty: Int64? = nil) {
        // TeX's vpack counts the preceding child's depth into the height
        // on glue or kern, even if its width is zero. Remember the box
        // boundary, not the last node type: marks, writes and penalties
        // leave that reset intact. A later box supplies a fresh depth.
        if (type == 11 || type == 12), measuredBoxDepth == 0, openFloat?.zeroDepthThrough != nil {
            let boundary = boxes.count
            openFloat?.zeroDepthThrough = boundary
        }
        observedVerticalPenalty = type == 13 ? penalty : nil
        if type != 12 { pendingBreakBeforeKern = nil }
        if type == 1 || type == 3 { processedNativeSourceSpacing = false }
        observedVerticalNodeType = type
        observedVerticalBoxMaterial = material
    }
    // Starting a paragraph contributes parskip before entering horizontal
    // mode. An empty paragraph leaves that glue on the page builder's list,
    // where unskip cannot retrieve it even when lastskip reports zero.
    private var hasUnremovableParagraphGlue = false
    private var lastVerticalGlue: TeXGlue? {
        didSet {
            observedVerticalGlue = lastVerticalGlue
            hasUnremovableParagraphGlue = false
        }
    }
    private var pendingVerticalWidth: Int64 = 0
    private var pendingOutputDepth: Int64 = 0
    private var pendingVerticalFlex = PageFlex()
    // Trailing glue remains on the contribution list until a box, penalty,
    // or paragraph boundary runs build_page. Reads do not process it.
    private var contributedSpacing: (width: Int64, shrink: Int64) = (0, 0)

    // The physical list still needs the original glue for packing. A
    // register read sees only the prefix TeX has moved to its current page.
    private mutating func contributeSpacing(holdLastKern: Bool = false) {
        var width = pendingVerticalWidth + pendingOutputDepth
        if holdLastKern, let kern = pendingBreakBeforeKern {
            // A trailing kern needs one node of lookahead. In particular
            // a vertical \par itself appends no node to the list.
            width = pendingVerticalWidth - kern.amount + kern.outputDepth
        }
        contributedSpacing = (width, pendingVerticalFlex.shrink)
    }

    // TeX contributes parskip when horizontal mode begins. Keep that exact
    // glue until the paragraph's first line (or its empty end) materializes;
    // a later assignment to parskip must not replace the existing node.
    private var activeParagraphGlue: TeXGlue?
    private var pageGlues: [String: TeXGlue] = [:]
    private var runningMarks: [Int: [ColumnMark]] = [:]
    private var texMarks = TeXMarkSnapshot()
    private var firstColumnHeadMarks: TeXMarkSnapshot?
    var currentTeXMarks: TeXMarkSnapshot { enclosingLayouts.last?.currentTeXMarks ?? texMarks }
    private var lastRunningMark = RunningMark(left: RunningHeadText(), right: RunningHeadText())
    private var headSeparation: Int64 = 0
    private var twoSided = false
    private var topSpacing: Int64?
    private var pendingMarks: [LayoutMark] = []
    private var clearPageWritePending = false
    private var standardOutputTransitions: [StandardOutputTransition] = []
    // The engine consumes complete physical-page effects before layout can
    // build a later page from the same paragraph or float flush.
    var applyPhysicalOutput: (([StandardOutputTransition]) throws -> TeXGlue?)?
    var beginStandardOutput: ((StandardOutputEntry) throws -> Void)?
    var endStandardOutput: ((Int?) throws -> TeXGlue?)?
    var abortStandardOutput: (() -> Void)?
    var needsNativeColumnOutput: ((FloatQueueOccupancy) throws -> Bool)?
    var needsLiveColumnStart: (() throws -> Bool)?
    var applyNativeColumnOutput: ((NativeColumnMaterial, (NativeColumnOutput) throws -> Void) throws -> Void)?
    var applyNativeCustomOutput: ((NativeColumnMaterial) throws -> NativeCustomOutput)?
    private var returnedOutputContributions: [NativeOutputContribution] = []
    private var returnedOutputContributionIndex = 0
    private var nativeOutputReturnGeneration = 0
    // append_glue, append_kern and make_mark do not call build_page. Keep
    // source glue and its following nonpainting contributions separate from
    // a native custom page until a real box/penalty/paragraph trigger.
    private var pendingNativeSourceContributions: [EngineEvent] = []
    private var pendingNativeSourceIndex = 0
    private var drainingNativeSourceContributions = false
    private var processedNativeSourceSpacing = false
    private var pendingNativeSourceTail: EngineEvent? {
        pendingNativeSourceIndex < pendingNativeSourceContributions.count
            ? pendingNativeSourceContributions.last : nil
    }
    var hasPendingNativeSourceContributions: Bool {
        !horizontalMode && pendingNativeSourceTail != nil
    }
    var canQueueNativeBreakList: Bool {
        recordsNativeColumnNodes && customOutputAt != nil && !horizontalMode && !boxes.isEmpty
            && horizontalBoxes.isEmpty && measuredBoxDepth == 0 && enclosingLayouts.isEmpty
            && !drainingNativeSourceContributions && !replayingReturnedOutput
            && (pendingNativeSourceTail == nil || hasPendingNativeSplice) && pendingSourceSkips.isEmpty
    }
    private(set) var hasPendingNativeSplice = false

    mutating func queueNativeSplice(_ slice: ArraySlice<EngineEvent>) throws {
        guard canQueueNativeBreakList || hasPendingNativeSplice else {
            throw BarenError("No current custom page for native source splice")
        }
        for event in slice {
            switch event {
            case .appendStoredBox, .primitiveMark, .penalty, .addVerticalGlue, .verticalKern:
                try appendPendingNativeSource(event)
            default: throw BarenError("Unsupported native source splice event")
            }
        }
        hasPendingNativeSplice = true
    }

    var nativeSourcePageTotalBoundary: String? {
        if let outer = enclosingLayouts.last { return outer.nativeSourcePageTotalBoundary }
        return processedNativeSourceSpacing && !needPage && !boxes.isEmpty
            && pendingVerticalWidth + pendingOutputDepth != 0
            ? "Page-total observation after deferred native source spacing is unsupported" : nil
    }
    private var replayingReturnedOutput = false
    @PendingMaterial private var returnedOutputBreak: (point: PageBreakPoint, dimensions: StandardOutputDimensions)?
    // @makecol restores maxdepth before either column is handed to @opcol.
    // Return the engine's current saved register so subsequent lines from
    // this same paragraph use it without waiting for another input event.
    var restoreStandardOutputMaximumDepth: ((FloatQueueOccupancy) throws -> Int64)?
    private var pendingIO: [Int: [Int]] = [:]
    // A vertical whatsit can fall between two glues rather than on a line's
    // baseline. Its own cumulative glue prefix determines the final offset.
    private var verticalIOFlex: [Int: PageFlex] = [:]

    mutating func takeStandardOutputTransitions() -> [StandardOutputTransition] {
        let records = standardOutputTransitions
        standardOutputTransitions.removeAll(keepingCapacity: false)
        return records
    }
    private var paragraphSkip = 4 * sp
    private var face: ScaledFace
    private var size: Int64 { face.size }
    private var fontParameters: [FontInstance: [Int: Int64]] = [:]
    private var fontProtrusionCodes: [FontProtrusionCode: Int64] = [:]
    var observeActiveTimesProtrusionEdge: ((Int64, SourcePoint) throws -> Void)?
    private var firstLaTeXCaseConversionForTimes: EngineDiagnostic?
    private var faces: [FaceKey: ScaledFace]
    private var previousDepthOverride: Int64?
    var currentPageDimensions: StandardOutputDimensions {
        if let outer = enclosingLayouts.last { return outer.currentPageDimensions }
        guard !needPage, let last = boxes.last else {
            return StandardOutputDimensions(goal: columnFootnotes.isEmpty ? 1_073_741_823 : bodyColumnHeight - footnoteReserve,
                total: 0, shrink: columnFootnotes.isEmpty ? 0 : currentPageShrink)
        }
        // Once the first glue or kern is contributed, page_total includes
        // the depth TeX had held separately after the last box.
        let spacing = activeParagraphGlue.map {
            pendingVerticalWidth + min(last.depth, activeMaxDepth) + $0.widthSP
        } ?? contributedSpacing.width
        return StandardOutputDimensions(goal: pageGoal, total: total(at: last) + spacing, shrink: currentPageShrink)
    }

    private var currentPageShrink: Int64 {
        (boxes.last?.cumulativeFlex.shrink ?? 0) + contributedSpacing.shrink
            + (activeParagraphGlue?.shrink.amountSP ?? 0)
            + (footnoteSkip?.shrink.amountSP ?? 0) + pageShrinkAdjustment
    }

    var pageGoalAssignmentBoundary: String? {
        if let outer = enclosingLayouts.last { return outer.pageGoalAssignmentBoundary }
        // A leading insertion can freeze TeX's page goal before the first
        // ordinary box. That separate freeze is not modeled by this adapter.
        return boxes.isEmpty && !columnFootnotes.isEmpty
            ? "Page-goal assignment to an insertion-only native page is not supported" : nil
    }

    var canCaptureExplicitOutput: Bool {
        // The full-width argument to \twocolumn is an inner vertical list.
        // Its boxes must not enter the outer custom output page builder.
        capturingColumnHeading == nil
            && !horizontalMode && boxes.isEmpty && (needPage || !hasBody) && topFloats.isEmpty
            && bottomFloats.isEmpty && columnFootnotes.isEmpty
            && pendingNativeSourceTail == nil
            && pendingMarks.allSatisfy { if case .pageMark(.tex) = $0 { return true }; return false }
    }

    var canCaptureEmptyCustomClearPage: Bool { emptyCustomClearPageBlocker == nil }

    // The compact built-in class does not initialize the LaTeX column boxes.
    // Its native empty flush may preserve the existing output-state updates,
    // but may not borrow a class's empty-vbox adapter or consume pending nodes.
    // Stored TeX boxes are not page material until they are inserted.
    var canFlushEmptyBuiltinPage: Bool {
        needPage && enclosingLayouts.isEmpty && pendingMarks.isEmpty
            && canCaptureEmptyCustomClearPage
    }

    var emptyCustomClearPageBlocker: String? { clearPageBlocker(allowDeferred: false) }

    var canTransferDeferredFloats: Bool {
        needPage && columnWidth == nil && enclosingLayouts.isEmpty
            && !(topFloats.isEmpty && bottomFloats.isEmpty && deferredFloats.isEmpty)
            && (topFloats + bottomFloats + deferredFloats).allSatisfy { !$0.placement.spanning && $0.nativeBox != nil }
            && !lineMigrations.hasFloats && inTextKinds.isEmpty && clearPageBlocker(allowDeferred: true) == nil
    }

    private var marginFloatDestinations: [String] {
        (topFloats + bottomFloats).flatMap { $0.material.anchors.map(\.id) }
    }

    var deferredFloatDestinations: [String] {
        (topFloats + bottomFloats + deferredFloats).flatMap { $0.material.anchors.map(\.id) }
    }

    var deferredFloatTransferProblem: EngineDiagnostic? {
        for item in topFloats + bottomFloats + deferredFloats {
            if let native = item.nativeBox,
               let reason = NativeColumnMaterial.unsupportedNodes([.inTextFloat(native)]).first {
                return EngineDiagnostic(point: item.source, reason: "Incomplete native column material: " + reason)
            }
        }
        return nil
    }

    private func clearPageBlocker(allowDeferred: Bool) -> String? {
        if pendingNativeSourceTail != nil { return "pending native source contributions" }
        if horizontalMode || !boxes.isEmpty || (!needPage && hasBody) { return "paragraph or page boxes" }
        if (!allowDeferred && (!topFloats.isEmpty || !bottomFloats.isEmpty || !deferredFloats.isEmpty)) || !spanningTop.isEmpty
            || !columnFootnotes.isEmpty || openFloat != nil { return "floating material or insertions" }
        if firstColumn != nil || columnHeading != nil || capturingColumnHeading != nil { return "column material" }
        for mark in pendingMarks {
            switch mark {
            case .pageMark(.tex), .write, .savePosition, .color, .positionedSpecial: continue
            case .pgf(let special):
                if case .object = special.body { continue }
                return "a PGF special; pending nodes: " + emptyCustomOutputPendingKinds
            case .dviPaper, .documentView: continue
            case .anchor, .leadingDestination: return "a destination anchor; pending nodes: " + emptyCustomOutputPendingKinds
            default: return "a layout mark; pending nodes: " + emptyCustomOutputPendingKinds
            }
        }
        return nil
    }

    private var emptyCustomOutputPendingKinds: String {
        var order: [String] = [], counts: [String: Int] = [:]
        for mark in pendingMarks {
            let kind: String
            switch mark {
            case .pageMark(.tex): kind = "TeX mark"
            case .write: kind = "stream operation"
            case .savePosition: kind = "saved position"
            case .color: kind = "color"
            case .pgf: kind = "PGF"
            case .dviPaper: kind = "paper"
            case .documentView: kind = "document view"
            case .anchor, .leadingDestination: kind = "anchor"
            default: kind = "layout mark"
            }
            if counts[kind] == nil { order.append(kind) }
            counts[kind, default: 0] += 1
        }
        return order.map { $0 + " (" + String(counts[$0, default: 0]) + ")" }.joined(separator: ", ")
    }

    // Before the first page box, pendingMarks owns the vertical marks.
    // The native column list is a second view of those same operations.
    // A transfer to box 255 moves both views. Leaving the recorded marks
    // behind can make a later float replay a write from a clearpage.
    private mutating func detachPendingMarks() {
        guard !pendingMarks.isEmpty else { return }
        if boxes.isEmpty, needPage || pages.isEmpty {
            // Empty-column transfers validate the entire pending prefix.
            // A carried prefix can also have non-discardable native nodes.
            // Keep insertions and destinations under their own ownership.
            nativeColumnNodes.removeAll { node in
                guard case .mark(let mark, _) = node else { return false }
                switch mark {
                case .pageMark(.tex), .write, .savePosition, .color, .positionedSpecial,
                     .pgf, .dviPaper, .documentView: return true
                default: return false
                }
            }
        }
        pendingMarks.removeAll(keepingCapacity: true)
    }

    mutating func takeEmptyCustomOutputPrefix(at source: SourcePoint) throws -> [PackedVerticalNode] {
        var nodes: [PackedVerticalNode] = []
        for mark in pendingMarks {
            switch mark {
            case .pageMark(.tex(let value)): nodes.append(.mark(value, source))
            case .write(let id): nodes.append(.deferredIO(id, savesPosition: false, source))
            case .savePosition(let id): nodes.append(.deferredIO(id, savesPosition: true, source))
            case .positionedSpecial(let value): nodes.append(.positionedSpecial(value, source))
            case .dviPaper(let paper): nodes.append(.pageSpecial(.paper(paper)))
            case .documentView(let view): nodes.append(.pageSpecial(.view(view)))
            case .color(let instruction): nodes.append(.color(instruction, source))
            case .pgf(let special):
                guard case .object = special.body else { throw BarenError("Unsupported PGF node in an empty custom-output prefix") }
                nodes.append(.pgfDeclaration(special))
            default: throw BarenError("Unsupported mark in an empty custom-output prefix")
            }
        }
        detachPendingMarks()
        return nodes
    }

    mutating func takeExplicitOutputMarks() -> [TeXPageMark] {
        let values = pendingMarks.compactMap { if case .pageMark(.tex(let value)) = $0 { return value }; return nil }
        detachPendingMarks()
        return values
    }

    private(set) var previousParagraphLines = 0

    var currentPreviousDepth: Int64? {
        horizontalMode ? nil : previousDepthOverride ?? previousLine?.depth ?? (-1000 * sp)
    }
    // The display occupies line prev_graf + 2 in TeX's one-based
    // paragraph shape. Both the scanner and the replay consume this line.
    var currentDisplayLine: LineMeasure {
        paragraphParameters.lineSettings.lineMeasure(at: previousParagraphLines + 1,
            width: paragraphParameters.paragraphMeasureSP ?? measure)
    }
    private var displayAlignmentIndent: Int64?
    private var displayParagraph: (horizontal: Bool, width: Int64?, line: LineMeasure)?
    private var previousLine: (baseline: Int64, depth: Int64, paragraphSkip: Int64)?
    private var paragraphIndent: Int64 = 0
    private var centered = false
    private var listSpacing: [TeXGlue] = []
    private var storedBoxes: [Int: Word] = [
        -1: Word(), StoredHorizontalBox.emptyVerticalMaterial: Word()
    ]
    private var rawStoredBoxes: [Int: Word] = [:]
    private var storedFragmentCount = 0
    private(set) var measuredWrites: [Int] = []
    private(set) var measuredRawWrites: [Int] = []
    private(set) var measuredDiscretionaryNodes: Int?
    private var measuredBoxDepth = 0
    private(set) var measuredBox: (width: Int64, height: Int64, depth: Int64)?
    private(set) var lastTakenHorizontalBox: (box: StoredHorizontalBox, originalMaterial: Int?)?
    private var horizontalBoxes: [OpenHorizontalBox] = []
    private var packedParagraphPenalties: [Int64] = []
    private var packedParagraphLines: [Word]?
    private var rawPackedParagraphLines: [Word?] = []
    private var packedParagraphSource: SourcePoint?
    private var packingLine: Word?
    // The horizontal marker owns no paint or dimensions. Its penalties move
    // once, after the actual containing line has entered the page builder.
    private var outerParagraphAdjustments: [Int: [OuterAdjustmentNode]] = [:]
    // Adjustments and deferred marks use their own path; mixing them with
    // floating material or insertions is still rejected before painting.
    private enum OuterLineMigration {
        case adjustment(Int, SourcePoint)
        case mark(LayoutMark, SourcePoint)
    }
    private var extractsOuterLineMigrations = false
    private var outerLineMigrations: [OuterLineMigration] = []
    // Retain the same resolved fragments that are painted, without running
    // mark/write migration a second time. This is distinct from the inner
    // paragraph path, which packs fragments instead of painting them.
    var captureNativeParagraphLine: ((NativeParagraphLineMaterial) throws -> Void)?
    var captureNativeColumnLines: ((NativeColumnLineSlice) throws -> Void)?
    var captureNativeColumnMaterial: ((NativeColumnMaterial) throws -> Void)?
    private var nativeColumnLines: [NativeParagraphLineMaterial] = []
    private var nativeColumnNodes: [NativeColumnNode] = []
    private var flushingOuterVerticalBox = false
    @PendingMaterial private var nativeOuterBoxRaw: Word?
    @PendingMaterial private var nativeOuterStoredBox: NativeStoredBoxMaterial?
    private var nativeFramePrefix: PageCut?
    private var capturedNativeLine: Word?
    private var capturedNativeLineOrigin: Int64 = 0
    private var retainsFloatNodes = false
    private var capturesNativeLines: Bool {
        captureNativeParagraphLine != nil || captureNativeColumnLines != nil || captureNativeColumnMaterial != nil
            || applyNativeColumnOutput != nil || applyNativeCustomOutput != nil || retainsFloatNodes
    }
    private var recordsNativeColumnNodes: Bool {
        measuredBoxDepth == 0 && (retainsFloatNodes || (enclosingLayouts.isEmpty &&
            (captureNativeColumnMaterial != nil || applyNativeColumnOutput != nil || applyNativeCustomOutput != nil)))
    }
    private(set) var measuredParagraphLines: [StoredHorizontalBox] = []
    private var leaderPacking = HorizontalLeaderPacking()
    private var holdHeadingBreak = false
    private var tabular: TextTabular?
    private var compactHandout = false
    private var chapterHeading = false

    private func chapterSpace(_ glue: TeXGlue) -> TeXGlue {
        // Keep stretchable glue, intentional negative gaps and all body spacing.
        guard compactHandout, chapterHeading, glue.widthSP > footerSize / 4,
              glue.stretch.amountSP == 0, glue.shrink.amountSP == 0 else { return glue }
        return TeXGlue(widthSP: footerSize / 4)
    }

    private var runInHeading = false
    private var textRole: String { activeSection != nil || chapterHeading || runInHeading ? "heading" : "body" }
    @PendingMaterial private var activeSection: SectionLayout?
    private var suppressNextIndent = false
    private var ignoreFollowingSpaces = false
    private var spaceFactor = 1000
    private var lastHorizontalGlue: TeXGlue?
    var currentLastSkip: TeXGlue {
        if !horizontalMode, let pending = pendingSourceSkips.last { return pending }
        if !horizontalMode, let tail = pendingNativeSourceTail {
            if let glue = tail.verticalSkipGlue { return glue }
            return TeXGlue()
        }
        return (horizontalMode ? lastHorizontalGlue : observedVerticalGlue) ?? TeXGlue()
    }

    mutating func restoreExplicitOutputLastSkip(_ glue: TeXGlue?) {
        if !enclosingLayouts.isEmpty {
            enclosingLayouts[enclosingLayouts.count - 1].restoreExplicitOutputLastSkip(glue)
        } else {
            lastVerticalGlue = nil
            observedVerticalGlue = glue
        }
    }
    private var hasTrailingParagraphPenalty: Bool {
        guard horizontalBoxes.isEmpty, word.fragments.isEmpty, lastHorizontalGlue == nil,
              !word.leadingEndsInKern, word.additionalLeading.isEmpty, !word.hasLeadingGap,
              let last = words.last else { return false }
        return last.endsWithExplicitPenalty && last.discretionary == nil && last.hyphenAtBreak == nil
    }
    var currentLastPenalty: Int64? {
        if !horizontalMode, !pendingSourceSkips.isEmpty { return 0 }
        if !horizontalMode, let tail = pendingNativeSourceTail {
            if case .penalty(let value, _) = tail { return value }
            return 0
        }
        guard horizontalMode else { return nil }
        // A packed span is one box node; its final internal fragment is not
        // the enclosing list's tail, even when that fragment is a penalty.
        if word.packedSpans.contains(where: { $0.key + $0.value.count == word.fragments.count }) { return 0 }
        if let last = word.fragments.last { return last.horizontalPenalty ?? 0 }
        return hasTrailingParagraphPenalty ? words.last!.breakPenalty : 0
    }
    var currentLastKern: Int64? {
        if !horizontalMode, !pendingSourceSkips.isEmpty { return 0 }
        if !horizontalMode, let tail = pendingNativeSourceTail {
            if case .verticalKern(let amount) = tail { return amount }
            return 0
        }
        guard horizontalMode else { return nil }
        if word.packedSpans.contains(where: { $0.key + $0.value.count == word.fragments.count }) { return 0 }
        if let last = word.fragments.last {
            if last.explicitKern { return last.width }
            if !last.needsStockMeasurement, let slot = last.stockTail?.slot,
               let stock = try? StockTextFace.select(last.font, at: last.size) {
                return (try? stock.rightBoundaryKern(after: slot, at: last.size)) ?? 0
            }
            return 0
        }
        return word.leadingEndsInKern ? word.additionalLeading.last?.widthSP ?? 0 : 0
    }
    private var spaceFactorCodes: [UInt32: Int] = [:]
    private var frenchRunningHeads = false
    var makeColumnTopGlue: ((Int64, TeXMarkSnapshot) throws -> TeXGlue)?
    private(set) var packedColumnTopGlues: [TeXGlue] = []
    private var replayedColumnTops = 0
    private var columnTopGlue = TeXGlue()
    private var raggedBottom = false
    // A repeated pTeX direction command is legal at the head of a list.
    // Inspect the live list so a removed kern and a zero-width node differ.
    var atHorizontalBoxStart: Bool {
        horizontalMode && !horizontalBoxes.isEmpty && word.fragments.isEmpty
            && !word.hasLeadingGap && word.additionalLeading.isEmpty && !word.leadingEndsInKern
            && word.verticalAdjustments.isEmpty && word.packedSpans.isEmpty && lastHorizontalGlue == nil
    }
    var atPageStart: Bool {
        canCaptureExplicitOutput && pendingMarks.isEmpty && enclosingLayouts.isEmpty
    }

    var currentSpaceFactor: Int? { horizontalMode ? spaceFactor : nil }
    private var horizontalMode = false
    private var resumesAfterDisplay = false
    private var header = ""
    private var classDocument = false
    private var footerSize: Int64 = 10 * sp
    private var firstBaselineOffset: Int64 = 0
    private var usesTopSkip = false
    private var footSkip: Int64 = 0
    var changedPlainFields: ((Bool) -> Bool)?
    // A nil program requests the late fields of an already selected plain style.
    var packClassHead: ((Int?, Bool, Int64, Int64, TeXMarkSnapshot, ParagraphLayout?) throws -> RunningPageMaterial)?
    private(set) var packedRunningHeads: [Int: RunningPageMaterial] = [:]
    private var classHead: Int?
    private var onceHeadError: String?
    private var onceClassHead: Int?
    // A change of column count on an empty page can carry an override
    // across the switch. Select a layout when consuming the page, while
    // retaining the command for validation in a compact two-column frame.
    private var effectiveOnceHead: Int? {
        if onceStyleCommand?.style == .headings && columnWidth != nil { return nil }
        return onceClassHead
    }
    private var hasChangedPlainFields: Bool {
        guard onceStyle == nil, pageStyle == .plain, plainFolioError == nil else { return false }
        return changedPlainFields?(twoSided && pageNumber.isMultiple(of: 2)) == true
    }
    var hasLivePageOverride: Bool {
        (onceStyle == .headings && (effectiveOnceHead ?? 0) < 0) || hasChangedPlainFields
    }
    private var pageStyle: PageStyle = .empty
    private var onceStyle: PageStyle?
    private var onceStyleCommand: (style: PageStyle, command: String, resetsTopSkip: Bool)?
    private var unsupportedHead: String?
    private var customOutputAt: SourcePoint?
    private var holdingInserts: Int64 = 0
    private var nonhyphenatingFonts: Set<BarenFontFace> = []
    private var normalRunningFont: BarenFontFace = .regular
    private var slantedRunningFont: BarenFontFace = .slanted
    private var slantedRunningSize: Int64?
    private var outerFolioPrefix: String?
    private var onceOuterFolioPrefix: String?
    private var plainRunningFont: BarenFontFace?
    private var plainSize: Int64?
    private var plainFolioError: String?
    private var pageStyleInk: RGBComponents?
    private var oncePlainRunningFont: BarenFontFace?
    private var oncePlainSize: Int64?
    private var oncePlainFolioError: String?
    private var pageFormat: PageNumberFormat? = .arabic
    private(set) var pageNumber: Int64 = 1
    private var savedPageNumbers: [Int: Int64] = [:]
    private(set) var shippedPages = 0
    private var nativeCustomPhysicalPageOffset = 0
    var physicalShipoutCount: Int { nativeCustomPhysicalPageOffset + shippedPages }
    var firstShippedMedia: (width: Int64, height: Int64)? {
        guard shippedPages > 0, let first = pages.first else { return nil }
        return (first.widthSP, first.heightSP)
    }
    /// Driver markers still belong to each physical page at this point.
    /// In particular, unshipped boxes and a pending column must stay out.
    var shippedPDFPages: ArraySlice<BarenPage>? {
        guard nativeCustomPhysicalPageOffset == 0, shippedPages <= pages.count else { return nil }
        return pages.prefix(shippedPages)
    }
    private var pages: [BarenPage] = []
    private var cursor: Int64 = 0
    private var exceptions: [Int: [String: [Int]]] = [:]
    private var currentWordLanguage = WordLanguage()
    private var words: [Word] = []
    private var word = Word()
    private var warnings: [String] = []
    private var anchorNames: Set<String> = []
    func ownsDestination(_ name: String) -> Bool {
        anchorNames.contains(name) || enclosingLayouts.contains { $0.anchorNames.contains(name) }
    }
    private var enclosingLayouts: [ParagraphLayout] = []
    @PendingMaterial private var openFloat: (FloatPlacement, SourcePoint, zeroDepthThrough: Int?, innerNodeCount: Int?)?
    @PendingMaterial private var packedFloat: TypesetFloat?
    func pendingFloatBox(register: Int) -> (NativeFloatBox, Int)? {
        guard let float = packedFloat, float.placement.register?.number == register,
              let box = float.nativeBox, let count = float.innerNodeCount else { return nil }
        return (box, count)
    }

    func floatDimension(_ part: BoxDimension, register: Int) throws -> Int64 {
        guard let box = packedFloat, box.placement.register?.number == register else {
            throw BarenError("Missing packed float register")
        }
        switch part {
        case .width: return box.naturalWidth
        case .height: return box.height
        case .depth: return 0 // The final zero skip includes depth in the natural height.
        }
    }
    private var capturingColumnHeading: SourcePoint?
    @PendingMaterial private var columnHeading: (page: BarenPage, height: Int64, writes: [Int], marks: [ColumnMark])?
    private var deferredFloats: [TypesetFloat] = []
    var requireStockFloatOutput: ((Bool, Bool, SourcePoint) throws -> Void)?
    var admitInTextFloatRegister: ((NativeFloatRegister, [NativeFloatRegister]) throws -> Void)?
    var releaseStockFloatRegisters: (([NativeFloatRegister], [NativeFloatRegister]) throws -> Void)?
    var deferStockFloatRegister: ((NativeFloatRegister, SourcePoint) throws -> Void)?
    private var inTextRegisters: [NativeFloatRegister] = []
    private var spanningTop: [TypesetFloat] = []
    var floatQueueOccupancy: FloatQueueOccupancy {
        enclosingLayouts.last?.floatQueueOccupancy ?? FloatQueueOccupancy(
            top: !topFloats.isEmpty, bottom: !bottomFloats.isEmpty, spanningTop: !spanningTop.isEmpty)
    }
    private var spanningReserve: Int64 = 0
    private var spanningLimits: FloatColumnLimits?
    private var reconsiderSpanningFloats = false
    private var inTextKinds: [Int64] = []
    private var inTextFloatHeight: Int64 = 0
    private var floatGlues: [Int: TeXGlue] = [:]
    private var topFloats: [TypesetFloat] = []
    private var bottomFloats: [TypesetFloat] = []
    private var hasFloatingMaterial: Bool {
        !inTextKinds.isEmpty || hasUnplacedFloats
    }
    private var hasUnplacedFloats: Bool {
        openFloat != nil || !deferredFloats.isEmpty || !spanningTop.isEmpty
            || lineMigrations.hasFloats
            || !topFloats.isEmpty || !bottomFloats.isEmpty
            || firstColumn?.hasFloatingMaterial == true
    }
    private var topReserve: Int64 = 0
    private var bottomReserve: Int64 = 0
    private var columnLimits: FloatColumnLimits?
    private var consumedFloatQuotas = FloatQuotas()
    private var nextLimits: FloatColumnLimits?
    private var reconsiderFloats = false
    private var lastBodyDepth: Int64 = 0
    private var needPage = true
    private var hasBody = false

    private static let bundledStart: Result<ParagraphLayout, Error> = Result {
        ParagraphLayout(metrics: try EngineJob.fixedFontMetrics.get())
    }

    static func bundled() throws -> ParagraphLayout { try bundledStart.get() }

    static func start(profile: BarenFontProfile, compactHandout: Bool = false, trackDVIBoxes: Bool = false,
                      japaneseOutput: Bool = false) throws -> ParagraphLayout {
        var layout = try profile == .bundled
            ? bundled()
            : ParagraphLayout(metrics: StockTextFace.select(.regular, at: 10 * sp).metrics)
        layout.fontProfile = profile
        layout.trackDVIBoxes = trackDVIBoxes
        layout.japaneseOutput = japaneseOutput
        layout.compactHandout = compactHandout
        return layout
    }

    private func textMetrics(for face: BarenFontFace, at size: Int64) throws -> TeXFontMetrics {
        if fontProfile == .computerModern { return try StockTextFace.select(face, at: size).metrics }
        return try EngineJob.metrics(for: face, regular: metrics)
    }

    init(metrics: TeXFontMetrics) {
        self.metrics = metrics
        let initial = ScaledFace(metrics, size: 10 * sp)
        face = initial
        faces = [FaceKey(font: .regular, size: initial.size): initial]
    }

    private mutating func selectSize(_ size: Int64, font: BarenFontFace? = nil) throws {
        guard size > 0, size < 1 << 27 else {
            throw BarenError("Font size outside the bundled TFM range")
        }
        let family = font ?? face.font
        if face.size == size && face.font == family { return }
        let key = FaceKey(font: family, size: size)
        if let cached = faces[key] { face = cached; return }
        let selectedMetrics = try textMetrics(for: family, at: size)
        face = ScaledFace(selectedMetrics, size: size, font: family)
        // A document may calculate a distinct size for every token.
        if faces.count < 32 { faces[key] = face }
    }

    mutating func build(_ engine: EngineResult, fromEvent: Int = 0) throws -> PageDocument {
        firstLaTeXCaseConversionForTimes = engine.firstLaTeXCaseConversionForTimes
        if packClassHead == nil { packedRunningHeads = engine.packedRunningHeads }
        if makeColumnTopGlue == nil { packedColumnTopGlues = engine.packedColumnTopGlues }
        if makeFootnoteSeparator == nil { packedFootnoteSeparators = engine.packedFootnoteSeparators }
        for event in engine.events[fromEvent...] { try consume(event) }
        guard packedFloat == nil else { throw BarenError("Unsubmitted \\@endfloatbox material") }
        try drainSourceSkips()
        try flush()
        if pages.isEmpty && !classDocument { try ensurePage() }
        try finishPage()
        guard pendingNativeSourceTail == nil else {
            throw BarenError("Unprocessed native source contributions at document completion")
        }
        try flushFloatPages()
        if fontProfile == .computerModern {
            var glyphBudget = 250_000
            for i in pages.indices { pages[i] = try expandStockText(in: pages[i], budget: &glyphBudget) }
        }
        var colors = DVIColorStack()
        for index in pages.indices { try colors.apply(to: &pages[index]) }
        // Use the driver indices immediately, before any page or path can be reordered.
        let imagePaths = try PGFDriver.resolve(&pages)
        try PageRotation.resolve(&pages, imagePaths: imagePaths)
        for page in pages {
            for run in page.runs {
                if let slot = run.texSlot, slot <= 32 { recordMissingVirtualGlyph(slot, face: run.fontFace, source: run.source) }
            }
        }
        return PageDocument(version: 1, units: "sp", producer: "baren-swift",
                            pages: pages, inputs: engine.inputs, messages: engine.messages + warnings,
                            dviHeaderFiles: engine.dviHeaderFiles.isEmpty ? nil : engine.dviHeaderFiles,
                            dviPGFPrologs: engine.dviPGFPrologs.isEmpty ? nil : engine.dviPGFPrologs,
                            pdfGlyphToUnicodeMappings: engine.pdfGlyphToUnicodeMappings.isEmpty ? nil : engine.pdfGlyphToUnicodeMappings,
                            pdfGenerateUnicode: engine.pdfGenerateUnicode)
    }

    private mutating func recordMissingVirtualGlyph(_ slot: UInt8, face: BarenFontFace?, source: SourcePoint?) {
        guard slot <= 32, case .psnfss(let physical) = face, let name = physical.missingGlyph(slot),
              warnings.count < 100 else { return }
        let whereSeen = source.map { " at " + $0.file + ":" + String($0.line) } ?? ""
        let message = "Missing glyph " + name + " in " + physical.rawValue + whereSeen + " (upstream VF draws a rule)"
        if !warnings.contains(message) { warnings.append(message) }
    }

    private func expandStockText(in page: BarenPage, budget: inout Int) throws -> BarenPage {
        var result = page
        result.runs = []
        var starts: [Int] = []
        for run in page.runs {
            starts.append(result.runs.count)
            if run.japaneseFont != nil || run.texFont != nil || run.role == "math" {
                guard budget > 0 else { throw BarenError("Stock font glyph limit exceeded") }
                budget -= 1
                result.runs.append(run)
                continue
            }
            let face = try StockTextFace.select(run.fontFace ?? .regular, at: run.sizeSP)
            let shaped = try face.shape(run.text, at: run.sizeSP, limit: budget)
            budget -= shaped.glyphs.count
            var offset: Int64 = 0
            for glyph in shaped.glyphs {
                let delta = (run.quarterTurns ?? .zero).vector(offset, 0)
                result.runs.append(GlyphRun(text: glyph.logicalText(in: face.name), xSP: run.xSP + delta.x, ySP: run.ySP + delta.y, sizeSP: run.sizeSP,
                    advanceSP: glyph.width, role: run.role, link: run.link, source: run.source,
                    fontFace: run.fontFace, texFont: face.name, texSlot: glyph.slot, fillRGB: run.fillRGB, fillRGBComponents: run.fillRGBComponents, quarterTurns: run.quarterTurns, dviBox: run.dviBox))
                offset += glyph.width + glyph.kernAfter
            }
        }
        starts.append(result.runs.count)
        if let order = page.paintOrder {
            result.paintOrder = order.flatMap { step -> [PaintStep] in
                if step.kind != "run" { return [step] }
                return (starts[step.index]..<starts[step.index+1]).map { PaintStep(kind: "run", index: $0) }
            }
        }
        return result
    }

    private func baselineDistance(previousDepth: Int64, height: Int64) -> Int64 {
        let combined = previousDepth + height
        return leading - combined < lineSkipLimit ? combined + lineSkip : leading
    }

    private func nextBaselineDistance(depth: Int64, height: Int64) -> Int64 {
        guard let override = previousDepthOverride else { return baselineDistance(previousDepth: depth, height: height) }
        if override <= -1000 * sp { return depth + height }
        return depth - override + baselineDistance(previousDepth: override, height: height)
    }

    /// A pending source list can absorb a removal or vertical event
    /// before it reaches ordinary dispatch and the packing observer.
    private mutating func shouldDispatch(_ event: EngineEvent) throws -> Bool {
        if pendingLiteralHyphen {
            // Consecutive source tokens can still form an en/em dash. Non-text
            // events close the current character list before taking effect.
            switch event {
            case .text, .link: break
            default: try finishLiteralHyphen()
            }
        }
        if let open = horizontalBoxes.last {
            if open.isDiscretionaryList {
                switch event {
                case .penalty, .discretionaryHyphen, .discretionary, .inlineMath, .emptySpecial, .hyperrefSpecial, .colorSpecial, .pgfSpecial, .dviPaperSpecial, .documentViewSpecial, .deferredIO, .anchor, .inlineAnchor:
                    throw EngineDiagnostic(point: open.source, reason: "Improper discretionary list")
                default: break
                }
            }
            switch event {
            case .pageBreak, .clearToOddPage, .clearToOddPageWithEmptyVerso, .addVerticalGlue, .verticalLeaders, .coalescingVerticalGlue, .addParagraphPenalty,
                 .nonDiscardableSpace, .beginSection, .beginCenter, .endCenter, .heading, .header,
                 .displayMath, .spacedDisplayMath, .configuredDisplayMath, .beginDisplayMath, .beginDisplayAlignment, .startDisplayAlignmentRows, .endDisplayAlignment:
                throw EngineDiagnostic(point: open.source, reason: "Vertical material inside a horizontal box is unsupported")
            default: break
            }
        }
        if measuredBoxDepth > 0 {
            switch event {
            // Page assignments change the live counter without adding
            // material to the box. The same depth-based save and restore
            // applies while measuring an hbox as during ordinary execution.
            // Formatting changes follow the engine's assignment and restore
            // events too, even when the box is later discarded.
            case .pageNumber, .restorePageCounter, .pageNumberFormat, .spanningFloatLimits, .japaneseParagraphSettings, .japaneseSpacingParameters, .japaneseCodeChange, .packCurrentJapaneseBox, .prepareJapaneseBox, .inhibitJapaneseGlue, .japaneseGlyph, .categorizedJapaneseGlyph, .text, .textBoundary, .literalSpace, .nullSpace, .missingCharacter, .encodedText, .ot1Text, .link, .inlineRule, .verticalRule, .horizontalRuleLeader, .inlineMath, .paragraph, .indent, .fontFace, .fontSelection, .fontHyphenation, .textFontParameter, .fontProtrusionCode, .dimension, .pdfMedia, .outputParameter,
                 .verticalGlue, .emptySpecial, .hyperrefSpecial, .colorSpecial, .pgfSpecial, .dviPaperSpecial, .documentViewSpecial, .deferredIO, .inlineAnchor, .anchor, .setSpaceFactor, .spaceFactorCodes, .controlSpace, .italicCorrection, .fontCommandItalicCorrection,
                 .removeLastGlue, .removeLastPenalty, .removeLastKern, .textLineBreak, .adjustedTextLineBreak, .removeParagraphIndent, .takeLastHorizontalBox, .unpackHorizontalBox, .discretionaryHyphen, .beginDiscretionaryList, .discretionary, .penalty, .emptyBox, .horizontalGap, .horizontalKern, .horizontalGlue, .leaveVerticalMode, .beginHorizontalBox, .alignmentGlueSetting,
                 .beginTabular, .beginTextTabular, .tabularCellBreak, .tabularRowBreak, .tabularInterrow, .endTabular,
                 .endHorizontalBox, .endHorizontalLeader, .completedNaturalBoxPack, .beginBoxMeasurement, .endBoxMeasurement, .storeMeasuredBox, .beginPackedParagraph, .packedVerticalAdjustment, .outerParagraphAdjustment, .outerParagraphMaterial, .appendStoredBox, .positionedRegisterBoxes, .pagePenalties, .paragraphParameters:
                break
            default: throw BarenError("Unsupported operation while measuring material in a horizontal box")
            }
        }

        try JobDeadline.check()
        // Measuring a box uses a separate horizontal list. Preserve the
        // outer tail and let the inner list handle its own removals.
        if !pendingSourceSkips.isEmpty, measuredBoxDepth == 0 {
            switch event {
            case .removeLastGlue:
                pendingSourceSkips.removeLast()
                return false
            case .removeLastPenalty, .removeLastKern:
                return false
            case .text(let text, _) where text.utf8.allSatisfy({ $0 == 32 }):
                break
            // These change parameters or start a measurement. None adds
            // material to the current vertical list or runs build_page.
            case .beginBoxMeasurement, .completedNaturalBoxPack, .nullSpace(false, _),
                 .changeFollowingIndent, .addVerticalGlue, .textBoundary,
                 .afterHeading, .fontSelection, .fontFace,
                 .paragraphParameters, .dimension, .verticalGlue, .setPreviousDepth, .fontHyphenation,
                 .normalRunningFont, .textFontParameter, .fontProtrusionCode:
                break
            default:
                try drainSourceSkips()
            }
        }
        if !horizontalMode, !drainingNativeSourceContributions, pendingNativeSourceTail != nil {
            switch event {
            case .verticalKern, .primitiveMark, .runningMark, .formattedRunningMark,
                 .emptySpecial, .hyperrefSpecial, .colorSpecial, .pgfSpecial, .dviPaperSpecial, .documentViewSpecial,
                 .deferredIO, .inlineAnchor, .anchor:
                try appendPendingNativeSource(event)
                return false
            case .horizontalKern(let amount, _):
                try appendPendingNativeSource(.verticalKern(amount))
                return false
            case .removeLastGlue:
                if pendingNativeSourceTail?.verticalSkipGlue != nil {
                    pendingNativeSourceContributions.removeLast()
                    if pendingNativeSourceContributions.isEmpty { pendingNativeSourceIndex = 0 }
                }
                return false
            case .removeLastPenalty:
                if case .penalty? = pendingNativeSourceTail {
                    pendingNativeSourceContributions.removeLast()
                    if pendingNativeSourceContributions.isEmpty { hasPendingNativeSplice = false }
                }
                return false
            case .beginFloat where pendingNativeSourceContributions[pendingNativeSourceIndex...]
                .allSatisfy({ $0.verticalSkipGlue != nil }):
                try drainPendingNativeSourceContributions()
                guard pendingNativeSourceTail == nil else {
                    throw BarenError("A float cannot start before pending native source glue")
                }
            case .nonDiscardableSpace, .directShipout, .beginCenter, .endCenter,
                 .beginSection, .endSection, .heading, .header,
                 .displayMath, .spacedDisplayMath, .configuredDisplayMath, .beginDisplayMath,
                 .beginDisplayAlignment, .startDisplayAlignmentRows, .endDisplayAlignment,
                 .beginColumnHeading, .endColumnHeading, .columnFootnote, .leadingFootnote,
                 .beginFloat, .endFloatBody, .endFloatInner, .packFloatBox, .handoffFloat, .endFloat:
                throw BarenError("This vertical operation with pending native source contributions is unsupported")
            default: break
            }
        }
        return true
    }

    mutating func consume(_ event: EngineEvent) throws {
        if packedFloat != nil, measuredBoxDepth == 0 {
            switch event {
            case .endFloat, .handoffFloat, .textBoundary, .beginBoxMeasurement: break
            default:
                throw BarenError("Unsupported material between \\@endfloatbox and float submission")
            }
        }
        guard try shouldDispatch(event) else { return }
        defer {
            switch event {
            case .inlineMath, .endTabular, .endDisplayAlignment:
                observeBoxPacking?(.unavailable("math or alignment packing"))
            default: break
            }
        }
        // Keep dispatch exhaustive, but keep temporaries on the stack only
        // for the operation in progress. Nested events also pass through
        // the checks and packing observation above on small worker stacks.
        switch event {
        case .completedNaturalBoxPack, .floatGlue, .spanningFloatLimits, .floatColumnLimits, .beginFloat,
             .endFloatBody, .endFloatInner, .packFloatBox, .handoffFloat, .endFloat, .flushFloats, .raggedBottom, .directShipout, .spaceFactorCodes, .verticalKern,
             .setPreviousDepth, .setSpaceFactor, .unpackHorizontalBox, .takeLastHorizontalBox,
             .removeParagraphIndent:
            try consumeVerticalState(event)
        case .removeLastPenalty, .removeLastKern, .removeLastGlue:
            try consumeTailRemoval(event)
        case .controlSpace, .nullSpace, .missingCharacter, .literalSpace, .japaneseParagraphSettings,
             .japaneseSpacingParameters, .japaneseCodeChange, .packCurrentJapaneseBox, .prepareJapaneseBox,
             .inhibitJapaneseGlue, .japaneseGlyph, .categorizedJapaneseGlyph, .encodedText, .ot1Text, .text,
             .link, .indent, .paragraph:
            try consumeText(event)
        case .pageStyleInk, .pageStyleRGBInk, .emptySpecial, .hyperrefSpecial, .colorSpecial, .pgfSpecial,
             .dviPaperSpecial, .documentViewSpecial, .deferredIO, .inlineAnchor, .outputParameter,
             .runningHeadError, .outerFolioPrefix, .plainFolioError, .plainFooterSize, .plainRunningFont,
             .runningHeadingGeometry, .primitiveMark, .runningMark, .formattedRunningMark:
            try consumeSpecialsAndMarks(event)
        case .emptyBox, .centered, .beginCenter, .endCenter, .beginTabular, .beginTextTabular, .tabularCellBreak,
             .tabularInterrow, .tabularRowBreak, .endTabular, .chapterHeading, .runInHeading,
             .changeFollowingIndent, .afterHeading:
            try consumeBlockAndTable(event)
        case .clearToOddPage, .clearToOddPageWithEmptyVerso, .nonDiscardableSpace, .addVerticalGlue,
             .verticalLeaders, .verticalGlue, .paragraphParameters, .pagePenalties, .hyphenationExceptions,
             .languageHyphenationExceptions:
            try consumePageSpacing(event)
        case .discretionary, .discretionaryHyphen, .textLineBreak, .adjustedTextLineBreak, .penalty:
            try consumeBreakOpportunity(event)
        case .pageBreak:
            try consumePageBreak()
        case .classDocument, .normalFontSize, .textFontParameter, .fontProtrusionCode, .fontHyphenation,
             .normalRunningFont, .slantedRunningFont, .sizedSlantedRunningFont, .beginColumnHeading,
             .endColumnHeading, .columnWidth, .columnSeparatorRule, .columnMargins, .textAreaTopOffset,
             .pageNumber, .pageNumberFormat, .pageStyle, .thisPageStyle, .namedPageStyleOverride, .onceHeadError,
             .leadingFootnote, .columnFootnote, .classRunningHead, .restorePageCounter, .pdfMedia, .dimension,
             .fontFace, .fontSelection, .header, .textBoundary:
            try consumePageAndFontSettings(event)
        case .horizontalRuleLeader, .verticalRule, .inlineRule, .inlineMath, .beginDisplayMath,
             .beginDisplayAlignment, .startDisplayAlignmentRows, .endDisplayAlignment, .configuredDisplayMath,
             .displayMath, .spacedDisplayMath:
            try consumeRuleAndMath(event)
        case .leaveVerticalMode, .italicCorrection, .fontCommandItalicCorrection, .horizontalKern,
             .horizontalGlue:
            try consumeHorizontalSpacing(event)
        case .beginBoxMeasurement, .beginDiscretionaryList:
            try consumeBoxMeasurement(event)
        case .positionedRegisterBoxes, .appendStoredBox:
            try consumeStoredMaterial(event)
        case .beginPackedParagraph, .storePackedParagraph, .packedVerticalAdjustment, .outerParagraphAdjustment,
             .outerParagraphMaterial, .endBoxMeasurement, .storeMeasuredBox, .beginHorizontalBox,
             .alignmentGlueSetting, .endHorizontalBox, .endHorizontalLeader, .coalescingVerticalGlue,
             .addParagraphPenalty, .horizontalGap, .beginSection, .endSection, .heading, .anchor:
            try consumePackingAndHeadings(event)
        }
    }

    private mutating func consumeVerticalState(_ event: EngineEvent) throws {
        switch event {
        case .completedNaturalBoxPack: observeBoxPacking?(.known(0))
        case let .floatGlue(index, glue): floatGlues[index] = glue
        case let .spanningFloatLimits(limits):
            try updateSpanningLimits(limits)
        case let .floatColumnLimits(limits):
            if columnLimits == nil { columnLimits = limits }
            nextLimits = limits
        case let .beginFloat(placement, point): try beginFloat(placement, point)
        case .endFloatBody:
            guard let job = openFloat, job.zeroDepthThrough == nil else { throw BarenError("Unexpected float body end") }
            try flush()
            openFloat = (job.0, job.1, boxes.count, nil)
            if retainsFloatNodes { nativeColumnNodes.append(.glue(TeXGlue())) }
        case .endFloatInner:
            guard let job = openFloat, job.zeroDepthThrough != nil, job.innerNodeCount == nil,
                  !horizontalMode else { throw BarenError("Unexpected inner float box end") }
            openFloat = (job.0, job.1, job.zeroDepthThrough, nativeColumnNodes.count)
            previousDepthOverride = 0
        case .packFloatBox: try packFloatBox()
        case .handoffFloat(let index):
            guard packedFloat?.placement.register?.number == index else {
                throw BarenError("No closed float for the class output routine")
            }
            packedFloat = nil
        case .endFloat(let noBreak): try endFloat(noBreak: noBreak)
        case .flushFloats:
            try clearStandardOutput()
            // LaTeX's final -10001 penalty runs the output routine again,
            // even when it only clears the queues and ships no further page.
            texMarks.advance(EmptyCollection<TeXPageMark>())
            clearPageWritePending = true
            if recordsNativeColumnNodes { nativeColumnNodes.append(.emptyWrite) }
        case .raggedBottom(let value): raggedBottom = value
        case .directShipout(let box): try shipExplicitBox(box)
        case .spaceFactorCodes(let values): spaceFactorCodes = values
        case .verticalKern(let amount):
            guard !horizontalMode else { throw BarenError("A vertical kern requires vertical mode") }
            lastVerticalGlue = nil
            observeVerticalNode(12)
            if !boxes.isEmpty || openFloat != nil || capturingColumnHeading != nil {
                pendingBreakBeforeKern = (amount, pendingOutputDepth)
                if recordsNativeColumnNodes { nativeColumnNodes.append(.kern(amount)) }
                pendingVerticalWidth += amount
                pendingOutputDepth = min(boxes.last?.depth ?? 0, activeMaxDepth)
                glueBreakAllowed = true
            }
        case let .setPreviousDepth(value, point):
            guard !horizontalMode else { throw EngineDiagnostic(point: point, reason: "Previous depth is defined only in vertical mode") }
            previousDepthOverride = value
        case .setSpaceFactor(let value, let point):
            guard horizontalMode else { throw EngineDiagnostic(point: point, reason: "Space factor is defined only in horizontal mode") }
            spaceFactor = value
        case let .unpackHorizontalBox(id, writes, point):
            try unpackHorizontalBox(id, writes: writes, at: point)
        case let .takeLastHorizontalBox(id, point):
            try takeLastHorizontalBox(id, at: point)
        case .removeParagraphIndent:
            if let last = word.fragments.last, last.paragraphIndent {
                word.width -= last.width
                word.fragments.removeLast()
            }
        default: throw BarenError("Unexpected layout event in consumeVerticalState")
        }
    }

    private mutating func consumeTailRemoval(_ event: EngineEvent) throws {
        switch event {
        case .removeLastPenalty(let point):
            guard horizontalMode else { throw EngineDiagnostic(point: point, reason: "Removing a penalty from the outer vertical page builder is unsupported") }
            // A terminal box stays intact: unpenalty never enters its list.
            if word.packedSpans.contains(where: { $0.key + $0.value.count == word.fragments.count }) { break }
            if word.fragments.last?.horizontalPenalty != nil {
                word.fragments.removeLast()
                lastHorizontalGlue = word.trailingGlue
            // Removing a retained hbox tail must not also remove an older
            // paragraph penalty after an unhbox empties the current word.
            } else if hasTrailingParagraphPenalty {
                word = words.removeLast()
                word.endsWithExplicitPenalty = false
                word.breakPenalty = 0
                word.lineBreakExtra = nil
                word.lineBreakStarred = false
                if word.emptyDiscardableSegment {
                    word.emptyDiscardableSegment = false
                    word.fragments.removeAll()
                }
                lastHorizontalGlue = word.trailingGlue
            }
        case .removeLastKern(let point):
            guard horizontalMode else {
                throw EngineDiagnostic(point: point, reason: "Removing a kern from the outer vertical page builder is unsupported")
            }
            try settleStockGlyphs()
            // A nested hbox is one node; its internal tail is never exposed.
            if word.packedSpans.contains(where: { $0.key + $0.value.count == word.fragments.count }) { break }
            if let last = word.fragments.last, last.explicitKern {
                word.fragments.removeLast()
                word.width -= last.width
                lastHorizontalGlue = word.packedSpans.contains(where: { $0.key + $0.value.count == word.fragments.count })
                    ? nil : word.trailingGlue
                nextTextStartsFragment = true
            } else if word.fragments.isEmpty, word.leadingEndsInKern {
                throw EngineDiagnostic(point: point, reason: "Removing unretained horizontal kern material is unsupported")
            } else if let last = word.fragments.last, !last.needsStockMeasurement,
                      let slot = last.stockTail?.slot,
                      let stock = try? StockTextFace.select(last.font, at: last.size),
                      let boundary = stock.metrics.rightBoundaryCharacter,
                      case .kern? = stock.metrics.pairAction(after: slot, before: boundary) {
                // A zero-dimensional kern is still a node. In particular,
                // a small font size can round a nonzero TFM kern to 0 sp.
                throw EngineDiagnostic(point: point, reason: "Removing a font boundary kern from a horizontal list is unsupported")
            }
        case .removeLastGlue(let point):
            if !horizontalMode {
                // TeX does nothing when the vertical tail is not glue. Keep
                // the page geometry and previous depth intact in that case.
                // Observed glue includes a zero-width or discarded top skip;
                // neither may silently become a no-op merely because this
                // builder has no retained width available to remove.
                guard observedVerticalGlue == nil && !hasUnremovableParagraphGlue else {
                    throw EngineDiagnostic(point: point, reason: "Removing vertical glue with unskip is unsupported")
                }
                break
            }
            if let last = word.fragments.last, last.flexGlue != nil {
                let prefix = word.leaderPrefixExtents.removeValue(forKey: word.fragments.count - 1)
                word.width -= last.width
                word.fragments.removeLast()
                if last.japaneseSpacingAdjustment && !last.automaticJapaneseGlue,
                   word.fragments.last?.japanese != nil, word.fragments.last?.endsJapaneseBox == false {
                    // Unboxing exposes the actual JFM node. Removing it
                    // must also suppress its regeneration on the next pack.
                    word.fragments[word.fragments.count - 1].suppressesTrailingJFM = true
                }
                if let prefix {
                    word.height = prefix.height
                    word.depth = prefix.depth
                } else if last.verticalRule != nil || last.leader != nil {
                    let height = (last.verticalRule?.height ?? last.leader?.height ?? 0) - last.shiftedBaselineSP
                    let depth = (last.verticalRule?.depth ?? last.leader?.depth ?? 0) + last.shiftedBaselineSP
                    // Removing a shorter leader cannot change either maximum.
                    // Zero dimensions also cannot lower the nonnegative extent.
                    if (height > 0 && height >= word.height) || (depth > 0 && depth >= word.depth) {
                        try recomputeHorizontalExtents()
                    }
                }
            } else if word.fragments.isEmpty, lastHorizontalGlue != nil {
                if !word.additionalLeading.isEmpty { word.additionalLeading.removeLast() }
                else {
                    word.gapBefore = 0; word.gapStretch = 0; word.gapShrink = 0
                    word.hasLeadingInterwordGlue = false
                }
                if horizontalBoxes.isEmpty { try undoRemovedGlueBreak() }
            } else if !horizontalBoxes.isEmpty, let last = word.fragments.last,
                      !last.endsJapaneseBox, let glyph = last.japanese,
                      case .glue? = try glyph.font.pairAdjustment(from: glyph.code, to: 0) {
                // pTeX has already appended the trailing JFM glue when
                // \unskip arrives. We compute it later during packing.
                // Suppress only this side of the pair, retaining the
                // character for automatic mixed-script spacing.
                word.fragments[word.fragments.count - 1].suppressesTrailingJFM = true
            }
            lastHorizontalGlue = word.trailingGlue
        default: throw BarenError("Unexpected layout event in consumeTailRemoval")
        }
    }

    private mutating func consumeText(_ event: EngineEvent) throws {
        switch event {
        case .controlSpace(let source):
            if !horizontalMode { try consume(.leaveVerticalMode(source)) }
            try appendInterwordSpace(at: source, factor: 1000)
        case let .nullSpace(control, source):
            if control && !horizontalMode { try consume(.leaveVerticalMode(source)) }
            if horizontalMode && (control || !ignoreFollowingSpaces) {
                try appendInterwordSpace(at: source, factor: control ? 1000 : spaceFactor, nullFont: true)
            }
        case let .missingCharacter(scalar, source):
            if !horizontalMode { try consume(.leaveVerticalMode(source)) }
            let sfcode = spaceFactorCodes[scalar.value] ?? defaultSpaceFactorCode(scalar.value)
            if sfcode != 0 { spaceFactor = sfcode > 1000 && spaceFactor < 1000 ? 1000 : sfcode }
            ignoreFollowingSpaces = false
            nextTextStartsFragment = true
        case .literalSpace(let source):
            try add(" ", source: source, link: nil, literalSpace: true)
        case .japaneseParagraphSettings(let settings):
            japaneseParagraphSettings = settings
            japaneseParagraphSettingsWereUsed = true
        case .japaneseSpacingParameters(let parameters):
            japaneseParagraphSettings.betweenJapanese = parameters.betweenJapanese
            japaneseParagraphSettings.betweenScripts = parameters.betweenScripts
            japaneseParagraphSettings.widowPenalty = parameters.widowPenalty
        case .japaneseCodeChange(let change):
            switch change {
            case let .latin(index, value): japaneseParagraphSettings.latinCodes[index] = value
            case let .japanese(index, value): japaneseParagraphSettings.japaneseCodes[index] = value
            case let .penalty(index, before, amount):
                japaneseParagraphSettings.breakCodes[index] = amount.map { JapaneseBreakPenalty(before: before, amount: $0) }
            }
        case .packCurrentJapaneseBox: try prepareJapaneseBox(japaneseParagraphSettings)
        case .prepareJapaneseBox(let settings): try prepareJapaneseBox(settings)
        case .inhibitJapaneseGlue(let point):
            // The primitive contributes no material to an empty vertical list.
            if horizontalMode && (!word.fragments.isEmpty || !words.isEmpty || !horizontalBoxes.isEmpty),
               word.fragments.last?.inhibitsJapaneseGlue != true {
                word.fragments.append(Fragment(inhibitsJapaneseGlue: true, text: "", source: point, link: nil, size: size, width: 0))
            }
        case let .japaneseGlyph(scalar, face, point):
            try appendJapanese(scalar, font: face, category: UpTeXCharacters.block(Int(scalar.value)).initial, at: point)
        case let .categorizedJapaneseGlyph(scalar, face, category, point):
            try appendJapanese(scalar, font: face, category: category, at: point)
        case let .encodedText(encoding, slot, text, source):
            let symbol = EncodedTextSymbol(slot: slot, text: text, encoding: encoding)
            try appendEncodedGlyph(symbol.glyph(face: face.font, at: size), at: source)
        case let .ot1Text(accent, source):
            try appendEncodedGlyph(accent.glyph(face: face.font, at: size), at: source)
        case let .text(text, source):
            try add(text, source: source, link: nil)
        case let .link(url, label, source):
            guard safeLink(url) else { throw BarenError("Unsupported link at \(source.file):\(source.line): \(url)") }
            try add(label, source: source, link: url)
        case let .indent(insertBox, point):
            // In horizontal mode \noindent does nothing, while \indent appends
            // another indent box at the current position.
            if !horizontalMode { try startParagraph() }
            horizontalMode = true
            if insertBox { appendIndentBox(at: point) }
        case .paragraph:
            guard tabular == nil else { throw BarenError("Paragraphs inside a tabular cell are unsupported") }
            if !horizontalBoxes.isEmpty { return } // TeX ignores \par in restricted horizontal mode.
            try drainPendingNativeSourceContributions()
            // A paragraph command in outer vertical mode runs build_page
            // even if there is no line to flush (for example after a skip).
            if !horizontalMode { contributeSpacing(holdLastKern: true) }
            try flush()
            horizontalMode = false
            if resumesAfterDisplay {
                previousLine?.paragraphSkip += paragraphSkip
                resumesAfterDisplay = false
            }
        default: throw BarenError("Unexpected layout event in consumeText")
        }
    }

    private mutating func consumeSpecialsAndMarks(_ event: EngineEvent) throws {
        switch event {
        case .pageStyleInk(let ink): pageStyleInk = RGBComponents(packed: ink)
        case .pageStyleRGBInk(let ink): pageStyleInk = ink
        case .emptySpecial(let source):
            addMark(.positionedSpecial(.empty), source: source)
        case .hyperrefSpecial(let value):
            addMark(.positionedSpecial(.hyperref(value)), source: value.source)
        case let .colorSpecial(instruction, source):
            addMark(.color(instruction), source: source)
        case let .pgfSpecial(instruction, source):
            if case .pdfImage(let image) = instruction.body {
                try settleStockGlyphs(tailOnly: true)
                appendPendingDisplacement(at: source)
                var box = MathBox(widthSP: image.width, ascentSP: image.height)
                box.addRule(MathRule(xSP: 0, ySP: 0, widthSP: 0, heightSP: 0, pgf: instruction))
                word.fragments.append(Fragment(formula: InlineFormula(box, surround: 0), text: "",
                                               source: source, link: nil, size: size, width: image.width))
                word.width += image.width
                word.height = max(word.height, image.height)
                lastHorizontalGlue = nil
                ignoreFollowingSpaces = false
            } else {
                addMark(.pgf(instruction), source: source)
            }
        case let .dviPaperSpecial(instruction, source):
            addMark(.dviPaper(instruction), source: source)
        case let .documentViewSpecial(instruction, source):
            addMark(.documentView(instruction), source: source)
        case let .deferredIO(id, savesPosition):
            addMark(savesPosition ? .savePosition(id) : .write(id), source: SourcePoint(file: "", line: 0, column: 0))
        case let .inlineAnchor(id, source):
            if measuredBoxDepth > 0 { addMark(.anchor(id), source: source); break }
            guard !id.isEmpty, anchorNames.insert(id).inserted else {
                throw BarenError("Empty or duplicate anchor at \(source.file):\(source.line)")
            }
            addMark(.anchor(id), source: source)
        case let .outputParameter(change, global): try setOutputParameter(change, global: global)
        case .runningHeadError(let reason): unsupportedHead = reason
        case let .outerFolioPrefix(value, once):
            if once { onceOuterFolioPrefix = value } else { outerFolioPrefix = value }
        case let .plainFolioError(value, once):
            if once { oncePlainFolioError = value } else { plainFolioError = value }
        case let .plainFooterSize(value, once):
            if once { oncePlainSize = value } else { plainSize = value }
        case let .plainRunningFont(face, once):
            if once { oncePlainRunningFont = face } else { plainRunningFont = face }
        case let .runningHeadingGeometry(separation, duplex):
            headSeparation = separation
            twoSided = duplex
        case let .primitiveMark(mark, point):
            addMark(.pageMark(.tex(mark)), source: point)
        case let .runningMark(left, right, point):
            let mark = RunningMark(left: left.map { RunningHeadText(text: $0) }, right: RunningHeadText(text: right))
            addMark(.pageMark(.running(mark)), source: point)
        case let .formattedRunningMark(left, right, point):
            addMark(.pageMark(.running(RunningMark(left: left, right: right))), source: point)
        default: throw BarenError("Unexpected layout event in consumeSpecialsAndMarks")
        }
    }

    private mutating func consumeBlockAndTable(_ event: EngineEvent) throws {
        switch event {
        case let .emptyBox(point):
            observeBoxPacking?(.known(0))
            if horizontalMode { lastHorizontalGlue = nil; appendGap(0, at: point) }
            else {
                try drainPendingNativeSourceContributions()
                try ensurePage()
                let start = currentCut()
                let flex = try nextFlex(height: 0, paragraph: false)
                if let prev = previousLine { cursor = prev.baseline + nextBaselineDistance(depth: prev.depth, height: 0) }
                else { cursor = firstBaseline(height: 0) }
                cursor += pendingVerticalWidth
                pendingVerticalWidth = 0
                pendingOutputDepth = 0
                lastVerticalGlue = nil
                observeVerticalNode(1)
                pendingVerticalFlex = PageFlex()
                contributedSpacing = (0, 0)
                boxes.append(PageBox(start: start, baseline: cursor, height: 0, depth: 0, cumulativeFlex: flex, widthContribution: 0))
                previousDepthOverride = nil
                previousLine = (cursor, 0, 0)
                hasBody = true
                glueBreakAllowed = true
            }
        case let .centered(value): centered = value
        case let .beginCenter(top, extra, atTop):
            // For the built-in class, decide whether to add partopsep from
            // the mode before the flush and keep glue orders.
            let fromVertical = !horizontalMode
            try flush()
            guard let spacing = fromVertical ? top.adding(extra) : top else {
                throw BarenError("Vertical glue arithmetic overflow")
            }
            listSpacing.append(spacing)
            // The first list item after a heading takes the kernel's nbitem
            // path; its topsep must not replace the heading's after-skip.
            horizontalMode = false
            try drainPendingNativeSourceContributions()
            if !holdHeadingBreak && !atTop {
                try addVerticalSpace(spacing)
            }
        case .endCenter:
            guard let spacing = listSpacing.popLast() else { throw BarenError("Closing an unopened center environment") }
            try flush()
            horizontalMode = false
            try drainPendingNativeSourceContributions()
            try addVerticalSpace(spacing)
        case let .beginTabular(padding, height, depth, point):
            let shape = MathArrayFormat(columns: ["c"], colSep: padding, strutHeight: height,
                                        strutDepth: depth, verticalAlignment: "t")
            try beginTextTabular(TextTabularFormat(alignment: shape, axis: 0), at: point)
        case let .beginTextTabular(format, point): try beginTextTabular(format, at: point)
        case let .tabularCellBreak(point): try captureTabularCell(at: point)
        case let .tabularInterrow(nodes, point):
            try settleStockGlyphs()
            guard tabular != nil, tabular!.cells.isEmpty, word.fragments.isEmpty else {
                throw EngineDiagnostic(point: point, reason: "Misplaced noalign inside a tabular row")
            }
            try tabular!.insertBetweenRows(nodes)
        case let .tabularRowBreak(extra, point):
            try captureTabularCell(at: point)
            try tabular?.finishRow(extra: extra)
        case let .endTabular(point):
            guard tabular != nil else { throw EngineDiagnostic(point: point, reason: "Closing an unopened tabular") }
            if !tabular!.cells.isEmpty || !word.fragments.isEmpty {
                try captureTabularCell(at: point)
                try tabular!.finishRow(extra: nil)
            }
            let packed = try tabular!.pack(size: size)
            tabular = nil
            word = Word(sealsJapaneseBox: japaneseParagraphSettingsWereUsed,
                        fragments: packed.fragments, height: packed.height, depth: packed.depth, width: packed.width)
            try closeHorizontalBox(leaderGlue: nil)
            ignoreFollowingSpaces = false
        case let .chapterHeading(active): chapterHeading = active
        case let .runInHeading(active): runInHeading = active
        case let .changeFollowingIndent(allow):
            if holdHeadingBreak { suppressNextIndent = !allow }
        case let .afterHeading(indent):
            suppressNextIndent = !indent
            holdHeadingBreak = true
            ignoreFollowingSpaces = true
        default: throw BarenError("Unexpected layout event in consumeBlockAndTable")
        }
    }

    private mutating func consumePageSpacing(_ event: EngineEvent) throws {
        switch event {
        case .clearToOddPage, .clearToOddPageWithEmptyVerso:
            cancelHeadingIndentSuppression()
            try flush()
            horizontalMode = false
            try finishPage()
            try clearStandardOutput()
            clearPageWritePending = true
            if recordsNativeColumnNodes { nativeColumnNodes.append(.emptyWrite) }
            if pageNumber.isMultiple(of: 2) {
                if case .clearToOddPageWithEmptyVerso = event { onceStyle = .empty; onceStyleCommand = nil }
                try ensurePage()
                try shipPage(at: pages.count - 1)
                try completePendingSheet()
                clearPageHistory()
                needPage = true
                previousLine = nil
            }
        case let .nonDiscardableSpace(requested):
            let glue = chapterSpace(requested)
            try flush()
            horizontalMode = false
            if recordsNativeColumnNodes { nativeColumnNodes.append(.unsupported("Starred vertical space has no native column rule handoff")) }
            if boxes.isEmpty, classDocument, openFloat == nil, capturingColumnHeading == nil {
                // \@vspacer starts the main vertical list with a rule of height
                // zero. Its topskip and the following skip are distinct glue
                // nodes. Keep both prefixes, even if no text precedes a
                // destination or the skip itself has zero natural width.
                try ensurePage()
                let start = currentCut()
                cursor = firstBaseline(height: 0)
                boxes.append(PageBox(start: start, baseline: cursor, height: 0, depth: 0,
                                     cumulativeFlex: try topFlex(), widthContribution: 0))
                previousLine = (cursor, 0, 0)
                hasBody = true
                glueBreakAllowed = false
                try insertVerticalGlue(glue)
                try insertVerticalGlue(TeXGlue(widthSP: 0))
            } else if boxes.isEmpty {
                topSpacing = (topSpacing ?? 0) + glue.widthSP
            } else {
                // In vertical mode the starred kernel form inserts a zero-height
                // rule followed by a no-break penalty before the requested skip.
                glueBreakAllowed = false
                try insertVerticalGlue(glue)
            }
        case let .addVerticalGlue(requested):
            try contributeVerticalGlue(chapterSpace(requested), leader: nil)
        case let .verticalLeaders(glue, leader):
            try contributeVerticalGlue(glue, leader: leader)
        case let .verticalGlue(name, glue):
            pageGlues[name] = glue
            try setDimension(name, glue.widthSP)
        case let .paragraphParameters(values): paragraphParameters = values
        case let .pagePenalties(values): penalties = values
        case let .hyphenationExceptions(updates):
            exceptions[0, default: [:]].merge(updates) { _, replacement in replacement }
        case let .languageHyphenationExceptions(language, updates):
            exceptions[language, default: [:]].merge(updates) { _, replacement in replacement }
        default: throw BarenError("Unexpected layout event in consumePageSpacing")
        }
    }

    private mutating func consumeBreakOpportunity(_ event: EngineEvent) throws {
        switch event {
        case let .discretionary(lists, point):
            if !horizontalMode { try consume(.leaveVerticalMode(point)) }
            lastHorizontalGlue = nil
            if horizontalBoxes.isEmpty {
                appendPendingDisplacement(at: point)
                pendingDisplacement = lists.appendsDisplacement
                word.discretionary = lists
                try horizontalPenalty(0, point: point)
            } else {
                // Even an empty discretionary is a node. Keep it between the
                // preceding tail and the replacement so lastkern, unskip and
                // unpenalty cannot inspect or remove material through it.
                appendGap(0, at: point)
                if let id = lists.replacement, let replacement = storedBoxes[id] {
                    let first = word.fragments.count
                    for (start, var span) in replacement.packedSpans {
                        span.isDiscretionaryReplacement = true
                        word.packedSpans[first + start] = span
                    }
                    word.boxNestingDepth = max(word.boxNestingDepth, replacement.boxNestingDepth)
                    word.fragments += replacement.fragments
                    word.width += replacement.width
                    word.height = max(word.height, replacement.height)
                    word.depth = max(word.depth, replacement.depth)
                }
            }
            nextTextStartsFragment = true
        case let .discretionaryHyphen(point):
            lastHorizontalGlue = nil
            // The empty replacement occupies no width, but its discretionary
            // node still blocks tail-sensitive operations in a packed box.
            if !horizontalBoxes.isEmpty { appendGap(0, at: point); break }
            if !horizontalMode {
                try startParagraph()
                horizontalMode = true
                if paragraphIndent != 0 { appendIndentBox(at: point) }
            }
            guard let glyph = face.glyphs[Int(45 - 32)] else { throw BarenError("Missing discretionary hyphen") }
            word.hyphenAtBreak = Fragment(font: face.font, text: "-", source: point, link: nil, size: size, width: glyph.width)
            try horizontalPenalty(0, point: point)
        case let .textLineBreak(starred, extra, point), let .adjustedTextLineBreak(starred, extra, point):
            guard horizontalMode else { throw EngineDiagnostic(point: point, reason: "There's no line here to end") }
            if (starred || extra != nil) && (!horizontalBoxes.isEmpty || packedParagraphLines != nil) {
                throw EngineDiagnostic(point: point, reason: "A vertical adjustment inside a packed box is unsupported")
            }
            if case .textLineBreak = event { try consume(.removeLastGlue(point)) }
            try consume(.penalty(10_000, point))
            try consume(.horizontalGlue(TeXGlue(stretch: .init(amountSP: 65_536, order: 1)), point))
            try consume(.penalty(-10_000, point))
            if horizontalBoxes.isEmpty, !words.isEmpty {
                words[words.count - 1].lineBreakExtra = extra
                words[words.count - 1].lineBreakStarred = starred
            }
        case let .penalty(value, point):
            if horizontalMode { lastHorizontalGlue = nil } else { lastVerticalGlue = nil }
            if !horizontalBoxes.isEmpty {
                word.fragments.append(Fragment(horizontalPenalty: value, text: "", source: point, link: nil, size: size, width: 0))
                break
            }
            if horizontalMode {
                try horizontalPenalty(value, point: point)
            } else if compactHandout && chapterHeading && value == PageBreakCost.forbidden {
                // A chapter number and wrapped title can exceed an entire handout slot.
                // Keep them together if possible; permit a last-resort break between paragraphs.
                try insertVerticalPenalty(PageBreakCost.forbidden - 1)
            } else {
                try insertVerticalPenalty(value)
            }
        default: throw BarenError("Unexpected layout event in consumeBreakOpportunity")
        }
    }

    private mutating func consumePageBreak() throws {
        cancelHeadingIndentSuppression()
        try flush()
        horizontalMode = false
        let penalty = try finishPage()
        // newpage ends in a penalty even when the page builder had no
        // material to ship. Its non-glue tail replaces any empty
        // paragraph skip or discarded top glue observed beforehand.
        lastVerticalGlue = nil
        observeVerticalNode(13, penalty: penalty)
    }

    private mutating func consumePageAndFontSettings(_ event: EngineEvent) throws {
        switch event {
        case .classDocument:
            classDocument = true
            // The standard LaTeX output routine restores punctuation space factors
            // using the period's preamble sfcode before it typesets the heads.
            frenchRunningHeads = (spaceFactorCodes[46] ?? defaultSpaceFactorCode(46)) == 1000
        case let .normalFontSize(value): footerSize = value
        case let .textFontParameter(name, size, number, value):
            let key = FontInstance(name: name, size: size)
            setFontParameter(value, number: number, for: key)
        case let .fontProtrusionCode(name, size, slot, right, code):
            setFontProtrusionCode(code, for: FontProtrusionCode(name: name, size: size, slot: slot, right: right))
        case let .fontHyphenation(face, allowed):
            if allowed { nonhyphenatingFonts.remove(face) } else { nonhyphenatingFonts.insert(face) }
        case let .normalRunningFont(face): normalRunningFont = face
        case let .slantedRunningFont(face):
            slantedRunningFont = face
            slantedRunningSize = nil
        case let .sizedSlantedRunningFont(face, sizeSP):
            slantedRunningFont = face
            slantedRunningSize = sizeSP
        case let .beginColumnHeading(point):
            guard capturingColumnHeading == nil, openFloat == nil, enclosingLayouts.isEmpty else {
                throw EngineDiagnostic(point: point, reason: "Nested full-width column heading")
            }
            self = try internalVerticalBox(width: textWidth)
            capturingColumnHeading = point
        case .endColumnHeading: try finishColumnHeading()
        case let .columnWidth(width): columnWidth = width
        case let .columnSeparatorRule(width): columnRule = width
        case let .columnMargins(odd, even): columnMargins = (odd, even); left = odd
        case let .textAreaTopOffset(value):
            firstBaselineOffset = value
            usesTopSkip = true
        case let .pageNumber(value, localDepth):
            assignPageNumber(value, localDepth: localDepth)
        case let .pageNumberFormat(format): pageFormat = format
        case let .pageStyle(style): pageStyle = style; classHead = nil
        case let .thisPageStyle(style):
            onceStyle = style; onceStyleCommand = nil; onceClassHead = nil; onceHeadError = nil
        case let .namedPageStyleOverride(style, command, reset, live):
            onceStyle = style; onceStyleCommand = (style, command, reset)
            onceClassHead = live; onceHeadError = nil
        case let .onceHeadError(reason): onceHeadError = reason
        case let .leadingFootnote(page, height, depth, skip, source):
            try admitVerticalFootnote(ColumnFootnote(page: page, height: height, depth: depth, skip: skip,
                                                     limit: 1_073_741_823, writes: [], source: source))
        case let .columnFootnote(note):
            guard openFloat == nil, capturingColumnHeading == nil else {
                throw EngineDiagnostic(point: note.source, reason: "A footnote inside floating or boxed material is unsupported")
            }
            if horizontalMode {
                var migrated = note
                migrated.migratedFromLine = true
                addMark(.footnote(migrated), source: note.source)
            } else {
                try admitVerticalFootnote(note)
            }
        case let .classRunningHead(id, once):
            if once { onceStyle = .headings; onceStyleCommand = nil; onceClassHead = id }
            else { pageStyle = .headings; classHead = id }
        case let .restorePageCounter(depth):
            if let old = savedPageNumbers.removeValue(forKey: depth) { pageNumber = old }
        case let .pdfMedia(axis, value, global):
            setPDFMedia(axis: axis, value: value, global: global)
        case let .dimension(name, value):
            // Paragraph and baseline dimensions can change locally while an
            // inline minipage is built. The surrounding line is still open.
            if horizontalBoxes.isEmpty, !["textwidth", "parskip", "parindent", "maxdepth", "lineskiplimit", "lineskip", "baselineskip"].contains(name) { try flush() }
            try setDimension(name, value)
        case let .fontFace(family):
            let physical = fontProfile == .computerModern && !family.hasDeclaredSize ? StockTextFace.canonicalSize(size) : size
            try selectSize(physical, font: family)
        case let .fontSelection(sizeSP, baselineSP):
            try selectSize(sizeSP)
            leading = baselineSP
        case let .header(text):
            try flush()
            header = text
        case .textBoundary:
            try settleStockGlyphs(tailOnly: true)
            nextTextStartsFragment = true
        default: throw BarenError("Unexpected layout event in consumePageAndFontSettings")
        }
    }

    private mutating func consumeRuleAndMath(_ event: EngineEvent) throws {
        switch event {
        case let .horizontalRuleLeader(height, depth, glue, point):
            guard !horizontalBoxes.isEmpty else {
                throw EngineDiagnostic(point: point, reason: "Rule leaders outside a restricted horizontal box are unsupported")
            }
            try settleStockGlyphs(tailOnly: true)
            appendPendingDisplacement(at: point)
            word.leaderPrefixExtents[word.fragments.count] = (word.height, word.depth)
            word.fragments.append(Fragment(verticalRule: (height, depth), flexGlue: glue, text: "", source: point,
                                           link: nil, size: size, width: glue.widthSP))
            word.width += glue.widthSP
            word.height = max(word.height, height ?? 0)
            word.depth = max(word.depth, depth ?? 0)
            lastHorizontalGlue = glue
            ignoreFollowingSpaces = false
        case let .verticalRule(width, height, depth, point):
            if !horizontalMode { try consume(.leaveVerticalMode(point)) }
            appendPendingDisplacement(at: point)
            lastHorizontalGlue = nil
            spaceFactor = 1000
            ignoreFollowingSpaces = false
            word.fragments.append(Fragment(verticalRule: (height, depth), text: "", source: point, link: nil,
                                           size: size, width: width))
            word.width += width
            word.height = max(word.height, height ?? 0)
            word.depth = max(word.depth, depth ?? 0)
        case let .inlineRule(requested, height, raise, point):
            let width = requested ?? 0
            if !horizontalMode { try consume(.leaveVerticalMode(point)) }
            lastHorizontalGlue = nil
            spaceFactor = 1000
            ignoreFollowingSpaces = false
            let top = height + raise
            var box = MathBox(widthSP: width, ascentSP: max(0, top), descentSP: max(0, -raise))
            // A running outer rule keeps its exact place among color, link
            // and write nodes while its page and width are still unknown.
            if (width > 0 || requested == nil) && height > 0 {
                box.addRule(MathRule(xSP: 0, ySP: -top, widthSP: width, heightSP: height))
            }
            word.fragments.append(Fragment(formula: InlineFormula(box, surround: 0), text: "", source: point,
                                           link: nil, size: size, width: width))
            word.width += width
            word.height = max(word.height, box.ascentSP)
            word.depth = max(word.depth, box.descentSP)
        case let .inlineMath(sourceText, point, parameters):
            try appendInlineMath(sourceText, at: point, parameters: parameters)
        case let .beginDisplayMath(implicitParagraph, bracketWidth, point):
            guard displayParagraph == nil else { throw EngineDiagnostic(point: point, reason: "Nested display paragraph") }
            if !horizontalMode, implicitParagraph {
                // An outer vertical $$ first opens an indented, empty paragraph.
                // The kernel's vertical-mode \[ instead suppresses interline
                // glue and puts an invisible .6\linewidth box in that paragraph.
                if bracketWidth != nil { previousDepthOverride = -1000 * sp }
                try consume(.indent(true, point))
                if let bracketWidth { appendGap(bracketWidth, at: point) }
            }
            let wasHorizontal = horizontalMode
            let width = try flush(beforeDisplay: true)
            displayParagraph = (wasHorizontal, width, currentDisplayLine)
        case let .beginDisplayAlignment(_, indent, point):
            guard displayAlignmentIndent == nil else { throw EngineDiagnostic(point: point, reason: "Nested display alignment") }
            // TeX starts an empty indented paragraph when $$ is encountered
            // in vertical mode. Display alignments always use the full skips.
            if let prepared = displayParagraph {
                displayParagraph = nil
                if !prepared.horizontal {
                    try consume(.indent(true, point))
                    try flush(beforeDisplay: true)
                }
            } else {
                if !horizontalMode { try consume(.indent(true, point)) }
                try flush(beforeDisplay: true)
            }
            horizontalMode = false
            displayAlignmentIndent = indent
        case let .startDisplayAlignmentRows(skips, indent, point):
            guard displayAlignmentIndent != nil else { throw EngineDiagnostic(point: point, reason: "Missing prepared display alignment") }
            displayAlignmentIndent = indent
            try insertVerticalPenalty(penalties.beforeDisplay)
            if let above = skips.above { try insertVerticalGlue(above) }
        case let .endDisplayAlignment(skips, point):
            guard displayAlignmentIndent != nil else { throw EngineDiagnostic(point: point, reason: "Missing display alignment") }
            displayAlignmentIndent = nil
            try insertVerticalPenalty(penalties.afterDisplay)
            if let below = skips.below { try insertVerticalGlue(below) }
            horizontalMode = true
            resumesAfterDisplay = true
            previousParagraphLines += 3
            previousLine?.paragraphSkip = 0
        case let .configuredDisplayMath(sourceText, point, skips, parameters):
            try placeMath(sourceText, at: point, skips: skips, parameters: parameters)
            observeBoxPacking?(.unavailable("display math packing"))
        case let .displayMath(sourceText, point):
            try placeMath(sourceText, at: point)
            observeBoxPacking?(.unavailable("display math packing"))
        case let .spacedDisplayMath(sourceText, point, skips):
            try placeMath(sourceText, at: point, skips: skips)
            observeBoxPacking?(.unavailable("display math packing"))
        default: throw BarenError("Unexpected layout event in consumeRuleAndMath")
        }
    }

    private mutating func consumeHorizontalSpacing(_ event: EngineEvent) throws {
        switch event {
        case let .leaveVerticalMode(point):
            if !horizontalMode {
                try startParagraph()
                horizontalMode = true
                if !suppressNextIndent && (paragraphIndent != 0 || japaneseParagraphSettingsWereUsed) { appendIndentBox(at: point) }
                suppressNextIndent = false
            }
        case let .italicCorrection(point): try insertItalicCorrection(at: point, fontCommand: false)
        case let .fontCommandItalicCorrection(point): try insertItalicCorrection(at: point, fontCommand: true)
        case let .horizontalKern(width, point):
            lastHorizontalGlue = nil
            guard horizontalMode else { try consume(.verticalKern(width)); break }
            if horizontalBoxes.isEmpty && word.fragments.isEmpty && !words.isEmpty {
                guard word.additionalLeading.count < 8192 else { throw BarenError("Too many adjacent horizontal kerns") }
                word.additionalLeading.append(TeXGlue(widthSP: width))
                word.hasUnretainedLeadingMaterial = true
                word.leadingEndsInKern = true
            } else {
                appendGap(width, at: point)
                word.fragments[word.fragments.count - 1].explicitKern = true
            }
        case let .horizontalGlue(glue, point):
            if !horizontalMode { try consume(.leaveVerticalMode(point)) }
            appendPendingDisplacement(at: point)
            try appendHorizontalGlue(glue, at: point)
            lastHorizontalGlue = glue
            ignoreFollowingSpaces = false
        default: throw BarenError("Unexpected layout event in consumeHorizontalSpacing")
        }
    }

    private mutating func consumeBoxMeasurement(_ event: EngineEvent) throws {
        switch event {
        case let .beginBoxMeasurement(point), let .beginDiscretionaryList(_, point):
            let discretionary: Bool
            let upTeX: Bool
            if case let .beginDiscretionaryList(up, _) = event { discretionary = true; upTeX = up }
            else { discretionary = false; upTeX = false }
            horizontalBoxes.append(OpenHorizontalBox(width: .natural, isDiscretionaryList: discretionary, countsUpTeXNodes: upTeX, outerWord: word,
                measurement: (spaceFactor, ignoreFollowingSpaces, lastHorizontalGlue), wasHorizontal: horizontalMode, source: point))
            measuredBoxDepth += 1
            lastHorizontalGlue = nil
            word = Word()
            horizontalMode = true
            spaceFactor = 1000
            ignoreFollowingSpaces = false
        default: throw BarenError("Unexpected layout event in consumeBoxMeasurement")
        }
    }

    private mutating func consumeStoredMaterial(_ event: EngineEvent) throws {
        switch event {
        case let .positionedRegisterBoxes(parts, width, height, depth, point):
            let wasHorizontal = horizontalMode
            if !wasHorizontal { try prepareOuterBoxBaselineGlue() }
            let previousHeight = word.height, previousDepth = word.depth
            let firstFragment = word.fragments.count
            horizontalMode = true
            for part in parts {
                if let node = part.insertionNode { word.insertionStarts[node] = word.fragments.count }
                if part.horizontalShift != 0 { appendGap(part.horizontalShift, at: point) }
                let start = word.fragments.count
                try consume(.appendStoredBox(id: part.material, width: part.width, height: part.height,
                                             depth: part.depth, writes: part.writes, point))
                if part.takesEnclosingWidth {
                    guard word.fragments.count == start + 1, word.fragments[start].formula != nil else {
                        throw EngineDiagnostic(point: point, reason: "Invalid running rule in a vertical box")
                    }
                    word.runningWidths[start] = (part.height, part.depth)
                }
                for i in start..<word.fragments.count {
                    if part.suppressLeaderWrites {
                        // The carrier is zero-width. Keep the packed span,
                        // but remove this copy's write, including math writes.
                        if case .write = word.fragments[i].mark { word.fragments[i].mark = nil }
                        word.fragments[i].suppressDeferredMathWrites()
                    }
                    word.fragments[i].shiftedBaselineSP += part.shift
                }
                appendGap(-part.width - part.horizontalShift, at: point)
            }
            appendGap(width, at: point)
            if parts.count == 1, let part = parts.first, part.boxNode {
                let runningRules = word.packedSpans[firstFragment]?.runningRules ?? [:]
                recordPackedSpan(from: firstFragment, height: height, depth: depth,
                                 raw: rawStoredBoxes[part.material]?.remappingWrites(part.writes), material: part.material,
                                 boxHeight: part.height, boxDepth: part.depth, shift: part.lastboxShift, runningRules: runningRules)
            } else {
                recordPackedSpan(from: firstFragment, height: height, depth: depth)
            }
            word.height = max(previousHeight, height)
            word.depth = max(previousDepth, depth)
            if !wasHorizontal {
                horizontalMode = false
                let oldStoredBox = nativeOuterStoredBox
                if parts.count == 1, let part = parts.first, part.boxNode,
                   part.lastboxShift == 0, let snapshot = part.snapshot {
                    nativeOuterStoredBox = NativeStoredBoxMaterial(box: snapshot.box,
                        pendingOperations: Array(part.writes.values), source: point, writeMapping: part.writes)
                }
                defer { nativeOuterStoredBox = oldStoredBox }
                try flushVerticalBox()
                if parts.count == 1, let part = parts.first, part.boxNode {
                    observeVerticalNode(1, material: part.material)
                } else { observeVerticalNode(nil) }
            }
        case let .appendStoredBox(id, width, height, depth, writes, snapshot, point):
            appendPendingDisplacement(at: point)
            guard let content = storedBoxes[id] ?? (StoredHorizontalBox.isCompactStrutMaterial(id) ? Word() : nil) else {
                throw EngineDiagnostic(point: point, reason: "Missing stored horizontal material")
            }
            guard content.fragments.count <= 1_000_000 - word.fragments.count else {
                throw EngineDiagnostic(point: point, reason: "Horizontal box material limit exceeded")
            }
            let wasHorizontal = horizontalMode
            if !wasHorizontal { try prepareOuterBoxBaselineGlue() }
            if !wasHorizontal, let indent = displayAlignmentIndent, indent != 0 {
                appendGap(indent, at: point)
            }
            spaceFactor = 1000
            lastHorizontalGlue = nil
            if measuredBoxDepth == 0 {
                for fragment in content.fragments {
                    if let formula = fragment.formula { try registerMathDestinations(formula.box, at: point) }
                    if case .anchor(let id) = fragment.mark, id.isEmpty || !anchorNames.insert(id).inserted {
                        throw EngineDiagnostic(point: point, reason: "Empty or duplicate anchor in a stored box")
                    }
                }
            }
            if content.fragments.first?.packedJapaneseLength == content.fragments.count, wasHorizontal, horizontalBoxes.isEmpty {
                try beginJapaneseSegment(before: content.fragments.japaneseBoxStart() ?? .boundary, rightSealed: true)
            }
            let firstFragment = word.fragments.count
            if writes.isEmpty {
                word.fragments += content.fragments
            } else {
                for var fragment in content.fragments {
                    fragment.remapDeferredOperations(writes)
                    word.fragments.append(fragment)
                }
            }
            word.width += content.width
            if width != content.width || content.fragments.isEmpty { appendGap(width - content.width, at: point) }
            for i in firstFragment..<word.fragments.count where word.fragments[i].verticalRule != nil {
                word.fragments[i].resolveRule(height: height, depth: depth)
            }
            for (index, spec) in content.runningWidths {
                word.fragments[firstFragment + index].resolveRunningWidth(width, spec)
            }
            let runningRules = content.packedSpans[0].flatMap { $0.count == content.fragments.count ? $0.runningRules : nil } ?? [:]
            recordPackedSpan(from: firstFragment, height: height, depth: depth, raw: rawStoredBoxes[id]?.remappingWrites(writes),
                             material: id, runningRules: runningRules)
            recordPackedDiscretionaryNode(from: firstFragment)
            word.height = max(word.height, height)
            word.depth = max(word.depth, depth)
            if !wasHorizontal {
                let oldRaw = nativeOuterBoxRaw
                let oldStoredBox = nativeOuterStoredBox
                nativeOuterBoxRaw = rawStoredBoxes[id]?.remappingWrites(writes)
                nativeOuterStoredBox = snapshot.map {
                    NativeStoredBoxMaterial(box: $0.box, pendingOperations: Array(writes.values), source: point,
                                            shift: displayAlignmentIndent ?? 0, writeMapping: writes)
                }
                defer { nativeOuterBoxRaw = oldRaw; nativeOuterStoredBox = oldStoredBox }
                try flushVerticalBox()
                observeVerticalNode(1, material: id)
            }
        default: throw BarenError("Unexpected layout event in consumeStoredMaterial")
        }
    }

    private mutating func consumePackingAndHeadings(_ event: EngineEvent) throws {
        switch event {
        case .beginPackedParagraph(let point): try beginPackedParagraph(at: point)
        case .storePackedParagraph(let firstID): try endPackedParagraph(firstID: firstID)
        case let .packedVerticalAdjustment(id, point):
            guard packedParagraphLines != nil, horizontalMode, horizontalBoxes.isEmpty else {
                throw EngineDiagnostic(point: point, reason: "Vertical adjustments outside a packed paragraph are unsupported")
            }
            word.fragments.append(Fragment(verticalAdjustment: id, text: "", source: point, link: nil, size: size, width: 0))
            lastHorizontalGlue = nil
            nextTextStartsFragment = true
        case let .outerParagraphAdjustment(id, penalties, point):
            try appendOuterAdjustment(id, penalties.map(OuterAdjustmentNode.penalty), at: point)
        case let .outerParagraphMaterial(id, material, point):
            try appendOuterAdjustment(id, material, at: point)
        case .endBoxMeasurement: try endBoxMeasurement(storeAs: nil)
        case .storeMeasuredBox(let id): try endBoxMeasurement(storeAs: id)
        case let .beginHorizontalBox(width, leader, point):
            appendPendingDisplacement(at: point)
            lastHorizontalGlue = nil
            guard !leader || horizontalMode else { throw EngineDiagnostic(point: point, reason: "Vertical leaders are unsupported") }
            horizontalBoxes.append(OpenHorizontalBox(width: width, outerWord: word, wasHorizontal: horizontalMode, source: point))
            word = Word()
            spaceFactor = 1000
            horizontalMode = true
            ignoreFollowingSpaces = false
        case let .alignmentGlueSetting(target, natural, skips):
            guard !horizontalBoxes.isEmpty else { throw BarenError("Missing row box for alignment glue") }
            var elasticity = LineElasticity()
            for glue in skips { elasticity.add(glue) }
            horizontalBoxes[horizontalBoxes.count - 1].alignmentAdjustment = LineGlueAdjustment(shortfallSP: target - natural, elasticity: elasticity)
        case .endHorizontalBox(let glue): try closeHorizontalBox(leaderGlue: glue)
        case let .endHorizontalLeader(glue, alignment):
            try closeHorizontalBox(leaderGlue: glue, alignment: alignment)
        case let .coalescingVerticalGlue(glue):
            try flush()
            horizontalMode = false
            if pendingNativeSourceTail != nil, !drainingNativeSourceContributions {
                try coalescePendingNativeSourceGlue(glue)
            } else { try addVerticalSpace(glue) }
        case let .addParagraphPenalty(value):
            try flush()
            horizontalMode = false
            try drainPendingNativeSourceContributions()
            if !holdHeadingBreak { try insertParagraphPenalty(value) }
        case let .horizontalGap(amount, point):
            lastHorizontalGlue = nil
            appendGap(amount, at: point)
        case let .beginSection(section):
            try flush()
            horizontalMode = false
            if !holdHeadingBreak {
                // A displayed section starts with addpenalty followed by
                // addvspace. Preserve the preceding skip across the break
                // before comparing it with the class's requested space.
                try insertParagraphPenalty(section.penalty)
                try addVerticalSpace(section.before)
            } else if compactHandout {
                // A stacked title and section may start separate handout pages.
                try insertVerticalPenalty(0)
            }
            activeSection = section
        case .endSection:
            guard activeSection != nil else { throw BarenError("Section closing marker without an opening section") }
            try flush()
            horizontalMode = false
            activeSection = nil
            ignoreFollowingSpaces = true
        case let .heading(label, source):
            try flush()
            let saved = size
            try selectSize(saved * 13 / 10)
            try startParagraph()
            horizontalMode = true
            try add(label, source: source, link: nil)
            try flush(role: "heading")
            try selectSize(saved)
        case let .anchor(id, source):
            if measuredBoxDepth > 0 { addMark(.anchor(id), source: source); break }
            guard !id.isEmpty, anchorNames.insert(id).inserted else {
                throw BarenError("Empty or duplicate anchor at \(source.file):\(source.line)")
            }
            if horizontalMode {
                addMark(.anchor(id), source: source)
            } else {
                try flush()
                try placeVerticalDestination(id, at: source)
            }
        default: throw BarenError("Unexpected layout event in consumePackingAndHeadings")
        }
    }

    private mutating func placeVerticalDestination(_ id: String, at source: SourcePoint) throws {
        // A destination before the first box is a whatsit, not a reason to
        // ship a blank sheet. Defer the physical mark until a page exists.
        if needPage, classDocument {
            if recordsNativeColumnNodes { nativeColumnNodes.append(.mark(.anchor(id), source)) }
            pendingMarks.append(.leadingDestination(id, afterTopSpace: topSpacing))
            lastVerticalGlue = nil
            observeVerticalNode(9)
            return
        }
        try ensurePage()
        // A vertical PDF destination is laid down at the bottom of the
        // accumulated vertical list, before the next line's baseline glue.
        let bottom = boxes.last.map { $0.baseline + $0.depth } ?? (top - firstBaselineOffset)
        if recordsNativeColumnNodes { nativeColumnNodes.append(.mark(.anchor(id), source)) }
        placeMark(.anchor(id), at: left, y: bottom + pendingVerticalWidth)
        // Intervening stretch or shrink belongs to the vertical destination,
        // even when the preceding line did not move.
        pages[pages.count - 1].rules[pages[pages.count - 1].rules.count - 1].positionedSpecialVerticalFlex =
            (boxes.last?.cumulativeFlex ?? PageFlex()) + pendingVerticalFlex
        observeVerticalNode(9)
    }

    private mutating func registerMathDestinations(_ box: MathBox, at point: SourcePoint) throws {
        guard measuredBoxDepth == 0 else { return }
        for id in box.destinationIDs {
            guard !id.isEmpty, anchorNames.insert(id).inserted else {
                throw EngineDiagnostic(point: point, reason: "Empty or duplicate anchor in a math box")
            }
        }
    }

    private mutating func appendInlineMath(_ source: String, at point: SourcePoint, parameters: MathParameters) throws {
        if horizontalBoxes.isEmpty { pendingDisplacement = false }
        lastHorizontalGlue = nil
        ignoreFollowingSpaces = false
        spaceFactor = 1000
        if !horizontalMode {
            try startParagraph()
            if !suppressNextIndent && (paragraphIndent != 0 || japaneseParagraphSettingsWereUsed) { appendIndentBox(at: point) }
            suppressNextIndent = false
            horizontalMode = true
        }
        if japaneseParagraphSettingsWereUsed { try beginJapaneseSegment(before: .math) }
        let inParagraph = horizontalBoxes.isEmpty && measuredBoxDepth == 0
        let segments: [InlineMathSegment]
        do {
            segments = try DisplayMath.inlineSegments(source, sizeSP: size, metrics: metrics,
                                                       parameters: parameters, inParagraph: inParagraph)
        } catch let error as BarenError { throw EngineDiagnostic(point: point, reason: error.description) }
        for (index, segment) in segments.enumerated() {
            var opening = index == 0 ? parameters.surroundSP : 0
            var closing = index == segments.count - 1 ? parameters.surroundSP : 0
            let canDiscard = inParagraph && word.fragments.isEmpty && !words.isEmpty
            // At the start of a continuation, TeX discards mathon, explicit
            // kerns and glue, and the automatic atom spacing after a penalty.
            if canDiscard {
                if opening != 0 { word.additionalLeading.append(TeXGlue(widthSP: opening)); opening = 0 }
                word.additionalLeading += segment.leading
                if !segment.hasNucleus, index == segments.count - 1, words.last?.discretionary != nil {
                    word.trailingMathOffAfterDiscretionary = closing
                }
                if !segment.hasNucleus && closing != 0 {
                    word.additionalLeading.append(TeXGlue(widthSP: closing))
                    closing = 0
                }
            } else if !segment.leading.isEmpty {
                if opening != 0 { appendGap(opening, at: point); opening = 0 }
                for glue in segment.leading {
                    word.fragments.append(Fragment(isInlineMathBoundary: true, flexGlue: glue, text: "", source: point,
                                                   link: nil, size: size, width: glue.widthSP))
                    word.width += glue.widthSP
                }
            }
            try registerMathDestinations(segment.box, at: point)
            appendFormulaBox(segment.box, opening: opening, closing: closing, at: point,
                             discardableTail: !segment.hasNucleus && canDiscard, sealed: !inParagraph,
                             singleCharacter: segment.singleCharacter)
            if segment.penalty != nil || segment.discretionary != nil {
                word.breakPenalty = segment.penalty ?? 0
                word.discretionary = segment.discretionary
                word.endsWithMathPenalty = true
                try finishWord()
            }
        }
    }

    private mutating func appendFormulaBox(_ box: MathBox, opening: Int64, closing: Int64, at point: SourcePoint,
                                           discardableTail: Bool, sealed: Bool, singleCharacter: Bool) {
        let width = box.widthSP + opening + closing
        let formula = InlineFormula(box, surround: opening, closingSurround: sealed ? 0 : closing, discardableTail: discardableTail)
        word.fragments.append(Fragment(isInlineMathBoundary: true, singleMathCharacter: singleCharacter,
                                       formula: formula, text: "", source: point,
                                       link: nil, size: size, width: width))
        word.width += width
        word.height = max(word.height, box.ascentSP)
        word.depth = max(word.depth, box.descentSP)
    }

    /// A break before glue immediately following math zeroes the mathoff
    /// node's width. Between words on the same line this surround is retained.
    private mutating func detachClosingMathSurround() -> Int64 {
        guard horizontalBoxes.isEmpty && measuredBoxDepth == 0 else { return 0 }
        return word.takeClosingMathSurround()
    }

    private mutating func drawMath(_ math: MathBox, x origin: Int64, baseline: Int64, at point: SourcePoint) {
        let page = pages.count - 1
        if !math.rules.isEmpty || math.paintOrder.contains(where: { $0.isColor }) { pages[page].trackPaintOrder() }
        let glyphBase = pages[page].runs.count
        let ruleBase = pages[page].rules.count
        for part in math.runs {
            pages[page].runs.append(GlyphRun(
                text: part.text, xSP: origin + part.xSP, ySP: baseline + part.ySP,
                sizeSP: part.sizeSP, advanceSP: part.advanceSP, role: "math", link: nil, source: point,
                texFont: part.texFont, texSlot: part.texSlot,
                japaneseFont: part.japaneseFont, inkOffsetSP: part.inkOffsetSP,
                japaneseDVICharacter: part.japaneseDVICharacter, outlineSizeSP: part.outlineSizeSP
            ))
        }
        if pages[page].paintOrder != nil {
            pages[page].paintOrder?.append(contentsOf: math.paintOrder.map {
                $0.rebased(runs: glyphBase, rules: ruleBase)
            })
        }
        for part in math.rules {
            pages[page].rules.append(PageRule(
                xSP: origin + part.xSP, ySP: baseline + part.ySP,
                widthSP: part.widthSP, heightSP: part.heightSP, pgf: part.pgf, dviPaper: part.dviPaper, documentView: part.documentView, dviEmptySpecial: part.dviEmptySpecial, dviHyperref: part.dviHyperref, rotationAnchorID: part.rotationAnchorID,
                deferredIO: part.deferredIO, savesPosition: part.savesPosition
            ))
        }
        for destination in math.destinations {
            pages[page].anchors.append(destination.offset(byX: origin, y: baseline))
        }
        pendingIO[page, default: []].append(contentsOf: math.deferredOperationIDs)
    }

    private mutating func placeMath(_ source: String, at point: SourcePoint, skips: DisplaySkips? = nil,
                                    parameters: MathParameters = .standard) throws {
        let startedInHorizontalMode: Bool
        let lastWidth: Int64?
        let line: LineMeasure
        if let prepared = displayParagraph {
            line = prepared.line
            startedInHorizontalMode = prepared.horizontal
            lastWidth = prepared.width
            displayParagraph = nil
        } else {
            startedInHorizontalMode = horizontalMode
            lastWidth = try flush(beforeDisplay: true)
            line = currentDisplayLine
        }
        try insertVerticalPenalty(penalties.beforeDisplay)
        if skips == nil, recordsNativeColumnNodes {
            // The compact, unspaced display path has no TeX display glues
            // or implicit paragraph to transfer into a real output routine.
            nativeColumnNodes.append(.unsupported("Unspaced display has no native column handoff"))
        }
        var math: MathBox
        do { math = try DisplayMath.displayList(source, sizeSP: size, metrics: metrics, parameters: parameters) }
        catch let error as BarenError { throw EngineDiagnostic(point: point, reason: error.description) }
        try ensurePage()
        let lowerLimit = min(paperHeight, top - firstBaselineOffset + textHeight)
        let displayMeasure = parameters.displayWidthOverrideSP ?? line.widthSP
        let displayIndent = parameters.displayIndentOverrideSP ?? line.indentSP
        let displayLeft = left + displayIndent
        var tag: MathBox?
        var separateTag = false
        if let number = parameters.equationNumber {
            var tagParameters = parameters
            tagParameters.scannedGlues = number.scannedGlues
            tag = try DisplayMath.typeset(number.source, sizeSP: size, metrics: metrics,
                                          presentation: .inline, parameters: tagParameters)
        }
        let tagWidth = tag?.widthSP ?? 0
        let reserved = tag == nil ? 0 : tagWidth + (metrics.quad(at: size) ?? size)
        var target: Int64?
        var residualOverfull = false
        if math.widthSP + reserved > displayMeasure {
            let shrink = math.inlineGlues.reduce(Int64(0)) { $0 + ($1.glue.shrink.order == 0 ? $1.glue.shrink.amountSP : 0) }
            let infinite = (1...3).contains { order in
                math.inlineGlues.reduce(Int64(0)) { $0 + ($1.glue.shrink.order == order ? $1.glue.shrink.amountSP : 0) } != 0
            }
            if tagWidth != 0 && (math.widthSP - shrink + reserved <= displayMeasure || infinite) {
                target = displayMeasure - reserved
            } else {
                separateTag = tag != nil
                if math.widthSP > displayMeasure { target = displayMeasure }
            }
        }
        if tag != nil && tagWidth == 0 { separateTag = true }
        if let target {
            var elasticity = LineElasticity()
            for space in math.inlineGlues { elasticity.add(space.glue) }
            var adjustment = LineGlueAdjustment(shortfallSP: target - math.widthSP, elasticity: elasticity)
            var fragment = Fragment(formula: InlineFormula(math, surround: 0), text: "", source: point,
                                    link: nil, size: size, width: math.widthSP)
            try fragment.packInlineMath(using: &adjustment)
            math = fragment.formula!.box
            residualOverfull = math.widthSP > target
            // hpack's declared width remains the requested measure even when
            // finite shrink is exhausted and some ink protrudes beyond it.
            math.widthSP = target
        }
        let available = displayMeasure - math.widthSP
        var offset = skips == nil ? available / 2 : (available + 1) / 2
        var displayOffset = offset
        let leftTag = parameters.equationNumber?.left == true
        if let tag, !separateTag {
            if offset < 2 * tag.widthSP {
                offset = (displayMeasure - math.widthSP - tag.widthSP + 1) / 2
                if math.startsWithGlue { offset = 0 }
            }
            if leftTag { offset = available - offset }
            var row = MathBox()
            // The right-numbered row retains its shift separately from
            // its natural width, which \lastbox can observe.
            displayOffset = leftTag ? 0 : offset
            if leftTag { row.place(tag, x: 0, y: 0) }
            row.place(math, x: offset - displayOffset, y: 0)
            if !leftTag { row.place(tag, x: displayMeasure - displayOffset - tag.widthSP, y: 0) }
            math = row
        }
        let firstHeight = separateTag && leftTag ? tag!.ascentSP : math.ascentSP
        var baseline = cursor + firstHeight
        var below: TeXGlue?
        if let skips {
            let quad = metrics.quad(at: size) ?? 0
            // An empty horizontal list has TeX's -max_dimen pre-display size.
            let emptyHorizontalList = startedInHorizontalMode && lastWidth == nil
            let bracketLine = startedInHorizontalMode ? nil : parameters.verticalBracketWidthSP
            let precedingWidth = lastWidth ?? bracketLine.map { $0 + paragraphIndent } ?? paragraphIndent
            let short = parameters.equationNumber?.left != true && (emptyHorizontalList || displayIndent + offset > precedingWidth + 2 * quad)
            let aboveGlue = separateTag && leftTag ? nil : ((short ? skips.aboveShort : skips.above) ?? TeXGlue())
            let above = aboveGlue?.widthSP ?? 0
            if hasBody, let aboveGlue {
                try pendingVerticalFlex.add(aboveGlue)
                if recordsNativeColumnNodes { nativeColumnNodes.append(.glue(aboveGlue)) }
            }
            below = (short ? skips.belowShort : skips.below) ?? TeXGlue()
            if (lastWidth != nil || emptyHorizontalList), let prev = previousLine {
                let pending = lastWidth == nil ? prev.paragraphSkip : 0
                baseline = prev.baseline + pending + above
                    + baselineDistance(previousDepth: prev.depth, height: firstHeight)
            } else if emptyHorizontalList || lastWidth != nil {
                // An empty horizontal list or a pre-display break leaves the
                // formula as the first real box on this page.
                baseline = firstBaseline(height: firstHeight)
            } else {
                // A display encountered in vertical mode first opens a paragraph.
                // Its zero-height indent box consumes a line even when parindent is zero.
                var emptyBaseline = cursor
                if let prev = previousLine {
                    // LaTeX's vertical-mode \[ inserts \nointerlineskip
                    // followed by an invisible box .6\linewidth wide.
                    let distance = bracketLine == nil ? baselineDistance(previousDepth: prev.depth, height: 0) : prev.depth
                    emptyBaseline = prev.baseline + prev.paragraphSkip + distance
                }
                baseline = emptyBaseline + above + baselineDistance(previousDepth: 0, height: firstHeight)
            }
        }
        baseline += pendingVerticalWidth
        if separateTag && leftTag, let tag {
            try appendDisplayMathBox(tag, x: displayLeft, baseline: baseline,
                                     precedingPenalty: penalties.beforeDisplay, at: point)
            try insertVerticalPenalty(10_000)
            baseline += baselineDistance(previousDepth: tag.descentSP, height: math.ascentSP)
        }
        if residualOverfull || math.widthSP > measure || baseline + math.descentSP > lowerLimit {
            warnings.append("Overfull display math at " + point.file + ":" + String(point.line))
        }
        try appendDisplayMathBox(math, x: displayLeft + displayOffset, baseline: baseline,
                                 precedingPenalty: separateTag && leftTag ? 10_000 : penalties.beforeDisplay, at: point)
        var lastDepth = math.descentSP
        if separateTag && !leftTag, let tag {
            try insertVerticalPenalty(10_000)
            baseline += baselineDistance(previousDepth: math.descentSP, height: tag.ascentSP)
            try appendDisplayMathBox(tag, x: displayLeft + displayMeasure - tag.widthSP, baseline: baseline,
                                     precedingPenalty: 10_000, at: point)
            lastDepth = tag.descentSP
            below = nil
        }
        horizontalMode = true
        resumesAfterDisplay = skips != nil
        if resumesAfterDisplay { previousParagraphLines += 3 }
        previousLine = resumesAfterDisplay ? (baseline, lastDepth, 0) : nil
        cursor = baseline + lastDepth + max(0, leading) + (resumesAfterDisplay ? 0 : paragraphSkip)
        try insertVerticalPenalty(penalties.afterDisplay)
        if let below { try insertVerticalGlue(below) }
    }

    private mutating func appendDisplayMathBox(_ math: MathBox, x: Int64, baseline: Int64,
                                               precedingPenalty: Int64, at point: SourcePoint) throws {
        try registerMathDestinations(math, at: point)
        let boxStart = currentCut()
        let flex = try nextFlex(height: math.ascentSP, paragraph: false)
        pendingVerticalWidth = 0
        pendingOutputDepth = 0
        lastVerticalGlue = nil
        pendingVerticalFlex = PageFlex()
        contributedSpacing = (0, 0)
        if recordsNativeColumnNodes {
            appendNativeInterlineGlue(height: math.ascentSP, previousDepth: boxes.last?.depth)
            // Keep the original math and its deferred operations together.
            // No reconstruction from the painted page is involved.
            var line = Word()
            let formula = InlineFormula(math, surround: 0, closingSurround: 0, discardableTail: false)
            line.fragments.append(Fragment(formula: formula, text: "", source: point,
                                         link: nil, size: size, width: math.widthSP))
            line.width = math.widthSP
            try deliverNativeLine(line, measure: LineMeasure(indentSP: x - left, widthSP: math.widthSP),
                                  height: math.ascentSP, depth: math.descentSP, penalty: precedingPenalty,
                                  source: point, display: (x, baseline))
        }
        drawMath(math, x: x, baseline: baseline, at: point)
        boxes.append(PageBox(start: boxStart, baseline: baseline, height: math.ascentSP,
                             depth: math.descentSP, cumulativeFlex: flex,
                             widthContribution: x - left + math.widthSP))
        hasBody = true
    }

    private func safeLink(_ text: String) -> Bool {
        if text.hasPrefix("#") { return text.count > 1 }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
        return (["http", "https"].contains(scheme) && url.host != nil) || scheme == "mailto"
    }

    private mutating func setDimension(_ name: String, _ value: Int64) throws {
        // NFSS assigns the requested baseline before applying linespread.
        // This observable intermediate value can exceed the final page size.
        let limit: Int64 = (name == "lineskiplimit" || name == "baselineskip") ? 1_073_741_823 : 4_000 * sp
        guard (value >= 0 || ["parindent","parskip","topskip","baselineskip","lineskip","lineskiplimit"].contains(name)),
              value >= -limit, value <= limit else { throw BarenError("Layout dimension out of range: \(name)") }
        switch name {
        case "paperwidth", "paperheight":
            if !pages.isEmpty && !needPage { throw BarenError("Change paper size before a new page") }
            if name == "paperwidth" { paperWidth = value } else { paperHeight = value }
        case "textwidth": textWidth = value
        case "textheight": textHeight = value
        case "maxdepth": maxDepth = value
        case "topskip":
            usesTopSkip = true
            top += value - firstBaselineOffset
            firstBaselineOffset = value
        case "leftmargin": left = value
        case "topmargin": top = value
        case "lineskip": lineSkip = value
        case "lineskiplimit": lineSkipLimit = value
        case "baselineskip": leading = value
        case "footskip": footSkip = value
        case "parskip": paragraphSkip = value
        case "parindent": paragraphIndent = value
        case "fontsize": try selectSize(value)
        default: throw BarenError("Unsupported layout dimension: \(name)")
        }
    }

    private func validate() throws {
        guard measure > 0, size > 0, textHeight > 0,
              left + textWidth <= paperWidth, top < paperHeight else {
            throw BarenError("Invalid paper, margins, type size, or text measure")
        }
    }

    private mutating func assignPageNumber(_ value: Int64, localDepth: Int?) {
        if let localDepth {
            if savedPageNumbers[localDepth] == nil { savedPageNumbers[localDepth] = pageNumber }
        } else { savedPageNumbers.removeAll(keepingCapacity: true) }
        pageNumber = value
    }

    private func firstBaseline(height: Int64) -> Int64 {
        if usesTopSkip { return top - firstBaselineOffset + max(firstBaselineOffset, height) }
        return max(top, height)
    }

    private mutating func addMark(_ mark: LayoutMark, source: SourcePoint) {
        // A float's closing space hook skips immediately following spaces
        // only. A write or another whatsit ends that scan, even if it leaves
        // no ink before the next interword glue.
        if horizontalMode, case .float? = word.fragments.last?.mark { ignoreFollowingSpaces = false }
        if recordsNativeColumnNodes, !horizontalMode { nativeColumnNodes.append(.mark(mark, source)) }
        if horizontalMode { lastHorizontalGlue = nil } else { lastVerticalGlue = nil }
        if !horizontalMode {
            switch mark {
            case .pageMark: observeVerticalNode(5)
            case .footnote: observeVerticalNode(4)
            case .float: observeVerticalNode(nil)
            default: observeVerticalNode(9)
            }
        }
        if horizontalMode {
            word.fragments.append(Fragment(mark: mark, text: "", source: source, link: nil, size: size, width: 0))
        } else if needPage || pages.isEmpty {
            pendingMarks.append(mark)
        } else {
            if let id = mark.deferredOperationID {
                let bottom = boxes.last.map { $0.baseline + $0.depth } ?? (top - firstBaselineOffset)
                verticalIOFlex[id] = (boxes.last?.cumulativeFlex ?? PageFlex()) + pendingVerticalFlex
                placeMark(mark, at: left, y: bottom + pendingVerticalWidth)
            } else if case .positionedSpecial = mark {
                let bottom = boxes.last.map { $0.baseline + $0.depth } ?? (top - firstBaselineOffset)
                placeMark(mark, at: left, y: bottom + pendingVerticalWidth)
                pages[pages.count - 1].rules[pages[pages.count - 1].rules.count - 1].positionedSpecialVerticalFlex =
                    (boxes.last?.cumulativeFlex ?? PageFlex()) + pendingVerticalFlex
            } else if openFloat != nil, case .anchor = mark {
                // A float packs a natural vertical list. A label following
                // its caption sits below the entire last box and any glue.
                let bottom = boxes.last.map { $0.baseline + $0.depth } ?? (top - firstBaselineOffset)
                placeMark(mark, at: left, y: bottom + pendingVerticalWidth)
            } else {
                placeMark(mark, at: left, y: previousLine?.baseline ?? cursor)
            }
            if boxes.isEmpty, usesTopSkip, openFloat == nil, capturingColumnHeading == nil,
               candidates.count == 1, candidates[0].cut.footnotes > 0 {
                // A write or mark between the insertion and the first box
                // belongs to the same prefix and does not change its cost.
                candidates[0].cut = currentCut()
            }
            glueBreakAllowed = true
        }
    }

    private mutating func placeMark(_ mark: LayoutMark, at x: Int64, y: Int64) {
        let page = pages.count - 1
        switch mark {
        case .positionedSpecial(let value):
            pages[page].trackPaintOrder()
            let index = pages[page].rules.count
            pages[page].paintOrder?.append(PaintStep(kind: "rule", index: index))
            pages[page].rules.append(PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0, dviEmptySpecial: value.emptyMarker, dviHyperref: value.hyperrefMarker))
        case .color(let instruction):
            pages[page].appendColor(instruction)
        case .pgf(let special):
            pages[page].trackPaintOrder()
            let index = pages[page].rules.count
            pages[page].paintOrder?.append(PaintStep(kind: "rule", index: index))
            pages[page].rules.append(PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0, pgf: special))
        case .dviPaper(let special):
            pages[page].trackPaintOrder()
            let index = pages[page].rules.count
            pages[page].paintOrder?.append(PaintStep(kind: "rule", index: index))
            pages[page].rules.append(PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0, dviPaper: special))
        case .documentView(let special):
            pages[page].trackPaintOrder()
            let index = pages[page].rules.count
            pages[page].paintOrder?.append(PaintStep(kind: "rule", index: index))
            pages[page].rules.append(PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0, documentView: special))
        case .footnote:
            lineMigrations.append(mark, marksBefore: runningMarks[page]?.count ?? 0)
            observeVerticalNode(4)
        case .float:
            lineMigrations.append(mark, marksBefore: runningMarks[page]?.count ?? 0)
        case .pageMark(let value):
            lineMigrations.append(mark, marksBefore: runningMarks[page]?.count ?? 0)
            runningMarks[page, default: []].append(value)
            observeVerticalNode(5)
        case .write(let id), .savePosition(let id):
            pendingIO[page, default: []].append(id)
            pages[page].trackPaintOrder()
            let index = pages[page].rules.count
            pages[page].paintOrder?.append(PaintStep(kind: "rule", index: index))
            let savesPosition: Bool
            if case .savePosition = mark { savesPosition = true } else { savesPosition = false }
            pages[page].rules.append(PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0,
                                              deferredIO: id, savesPosition: savesPosition))
        case .anchor(let id), .leadingDestination(let id, _):
            pages[page].anchors.append(PageAnchor(id: id, xSP: x, ySP: y))
            // Record chronology immediately: a later page break can return
            // to a cut saved before this anchor. Only the final exported
            // order may be omitted when no other operation needed it.
            pages[page].trackPaintOrder(forAnchorsOnly: true)
            let index = pages[page].rules.count
            pages[page].paintOrder?.append(PaintStep(kind: "rule", index: index))
            pages[page].rules.append(PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0, rotationAnchorID: id))
        }
    }

    private func currentCut() -> PageCut {
        let page = pages.count - 1
        return PageCut(boxes: boxes.count, runs: pages[page].runs.count,
                       rules: pages[page].rules.count, painted: pages[page].paintCount, anchors: pages[page].anchors.count,
                       writes: pendingIO[page]?.count ?? 0, marks: runningMarks[page]?.count ?? 0, footnotes: columnFootnotes.count,
                       nativeLines: nativeColumnLines.count, nativeNodes: nativeColumnNodes.count)
    }

    private mutating func admitVerticalFootnote(_ note: ColumnFootnote) throws {
        try ensurePage()
        lastVerticalGlue = nil
        glueBreakAllowed = true
        try admitFootnote(note)
        observeVerticalNode(4)
        // Only a fresh contribution is known to precede the first box.
        // Replay reserves carried notes before rebasing the lines that
        // precede them, so its temporarily empty box list is not evidence.
        guard boxes.isEmpty, usesTopSkip, openFloat == nil, capturingColumnHeading == nil else { return }
        let point = PageBreakPoint(cut: currentCut(), penalty: 0, atGlue: true)
        // The page has just one topskip. Its provisional cut after a mark
        // or another note must not compete with the final cut.
        if candidates.isEmpty {
            remember(point)
        } else {
            guard candidates.count == 1, candidates[0].atGlue, candidates[0].cut.boxes == 0 else {
                throw BarenError("Unexpected break before a leading footnote")
            }
            candidates[0] = point
            bestCost = score(point)
            bestCandidate = 0
        }
    }

    private mutating func admitFootnote(_ note: ColumnFootnote) throws {
        let height = note.height + note.depth
        while true {
            let first = columnFootnotes.isEmpty
            if first, note.skip.shrink.order != 0, note.skip.shrink.amountSP != 0 {
                throw EngineDiagnostic(point: note.source, reason: "Infinite shrink in insertion glue")
            }
            let added = height + (first ? note.skip.widthSP : 0)
            let classHeight = footnoteReserve - (footnoteSkip?.widthSP ?? 0) + height
            let available = needPage ? bodyColumnHeight - footnoteReserve : pageGoal
            let used = boxes.last.map { total(at: $0) + min($0.depth, activeMaxDepth) + pendingVerticalWidth } ?? 0
            let shrink = (boxes.last?.cumulativeFlex.shrink ?? 0) + pendingVerticalFlex.shrink
                + (footnoteSkip ?? note.skip).shrink.amountSP + pageShrinkAdjustment
            guard columnFootnotes.last?.splitAfterBox == nil else {
                throw EngineDiagnostic(point: note.source, reason: "Footnote insertion requires splitting or deferral to another column")
            }
            // A lone hbox has no cut before the end. TeX retains it, marks
            // the insertion class as split and lets the next legal break
            // compete with earlier ones. A following skip can add shrink.
            // With a nonpositive natural height TeX accepts the note
            // directly, even if the body has already exceeded the goal.
            let fits = height <= 0 || added <= available - used + shrink
            let wholeLine = first && note.migratedFromLine && !boxes.isEmpty
                && used > available + shrink && holdingInserts <= 0 && columnWidth == nil
                && customOutputAt == nil && note.isLoneHorizontalBox
            if classHeight <= note.limit && (fits || wholeLine) {
                var admitted = note
                admitted.splitAfterBox = fits ? nil : boxes.count
                admitted.tentativeBreak = nil
                columnFootnotes.append(admitted)
                footnoteReserve += added
                if !needPage {
                    pageGoal -= added
                    columnPackingGoal -= added
                }
                return
            }
            // \insert can find an interior breakpoint before the page
            // builder has selected a column break. Reserve only the prefix.
            // If an earlier break wins, the caller carries the original
            // insertion intact. Never publish that prefix as a complete note.
            if !needPage, note.migratedFromLine, !note.singleBox, height <= bodyColumnHeight,
               classHeight <= note.limit, holdingInserts <= 0, customOutputAt == nil,
               let bestCandidate, bestCost < PageBreakCost.awful,
               candidates[bestCandidate].cut.footnotes == columnFootnotes.count,
               candidates[bestCandidate].cut.boxes > 0, candidates[bestCandidate].cut.boxes < boxes.count,
               let nodes = note.material?.box.verticalList {
                let skip = first ? note.skip.widthSP : 0
                let split = try VerticalBreak.select(nodes, target: available - used - skip, maxDepth: note.splitMaxDepth)
                let delta = skip + split.heightAndDepth
                var admitted = note
                admitted.splitAfterBox = boxes.count
                admitted.tentativeBreak = split
                columnFootnotes.append(admitted)
                footnoteReserve += delta
                pageGoal -= delta
                columnPackingGoal -= delta
                return
            }
            // A complete note can travel with its line when the builder has a
            // legal earlier break. Re-evaluate against the new column's goal,
            // existing insertions and glue after the carried lines are rebased.
            guard note.singleBox, classHeight <= note.limit, height <= bodyColumnHeight, let bestCandidate,
                  candidates[bestCandidate].cut.boxes > 0, candidates[bestCandidate].cut.boxes < boxes.count else {
                throw EngineDiagnostic(point: note.source, reason: "Footnote insertion requires splitting or deferral to another column")
            }
            try ship(at: candidates[bestCandidate])
        }
    }

    private func reservedByNotes(_ notes: ArraySlice<ColumnFootnote>) -> Int64 {
        notes.reduce(notes.first?.skip.widthSP ?? 0) { $0 + $1.reservedHeight }
    }

    private func topFlex() throws -> PageFlex {
        var flex = PageFlex()
        if let glue = pageGlues["topskip"] { try flex.add(glue) }
        return flex
    }

    private func nextFlex(height: Int64, paragraph: Bool) throws -> PageFlex {
        guard let last = boxes.last else { return try topFlex() }
        var flex = last.cumulativeFlex + pendingVerticalFlex
        if paragraph, !flushingOuterVerticalBox,
           let glue = activeParagraphGlue ?? pageGlues["parskip"] { try flex.add(glue) }
        if let override = previousDepthOverride, override <= -1000 * sp { return flex }
        let usesLineSkip = leading - (previousDepthOverride ?? last.depth) - height < lineSkipLimit
        if let glue = pageGlues[usesLineSkip ? "lineskip" : "baselineskip"] { try flex.add(glue) }
        return flex
    }

    private mutating func appendPendingNativeSource(_ event: EngineEvent) throws {
        guard pendingNativeSourceContributions.count - pendingNativeSourceIndex < 65_536 else {
            throw BarenError("Native source contribution limit exceeded")
        }
        pendingNativeSourceContributions.append(event)
    }

    private mutating func coalescePendingNativeSourceGlue(_ glue: TeXGlue) throws {
        guard let last = pendingNativeSourceTail?.verticalSkipGlue, last.widthSP != 0 else {
            try appendPendingNativeSource(.addVerticalGlue(glue))
            return
        }
        var replacement = glue
        if glue.widthSP <= last.widthSP {
            guard glue.widthSP < 0, last.widthSP > 0 else { return }
            guard let combined = last.adding(glue) else { throw BarenError("Vertical glue arithmetic overflow") }
            replacement = combined
        }
        // The kernel's @xaddvskip appends cancellation and replacement
        // nodes. Keep the old node: unskip can expose either predecessor
        // before a real page-builder trigger processes this contribution.
        let cancellation = TeXGlue(widthSP: -last.widthSP,
            stretch: .init(amountSP: -last.stretch.amountSP, order: last.stretch.order),
            shrink: .init(amountSP: -last.shrink.amountSP, order: last.shrink.order))
        try appendPendingNativeSource(.addVerticalGlue(cancellation))
        try appendPendingNativeSource(.addVerticalGlue(replacement))
    }

    private mutating func drainPendingNativeSourceContributions() throws {
        guard pendingNativeSourceTail != nil, !drainingNativeSourceContributions,
              !horizontalMode, horizontalBoxes.isEmpty, measuredBoxDepth == 0, enclosingLayouts.isEmpty else { return }
        drainingNativeSourceContributions = true
        defer { drainingNativeSourceContributions = false }
        while pendingNativeSourceIndex < pendingNativeSourceContributions.count {
            try JobDeadline.check()
            let event = pendingNativeSourceContributions[pendingNativeSourceIndex]
            pendingNativeSourceIndex += 1
            if case .appendStoredBox = event {
                // These boxes were already interline-spaced in a vbox.
                // Restore the live outer depth, including intervening source
                // assignments, rather than using the last inner box's depth.
                let outer = currentPreviousDepth
                previousDepthOverride = -1000 * sp
                try consume(event)
                previousDepthOverride = outer
            } else {
                try consume(event)
            }
            switch event {
            case .addVerticalGlue, .verticalLeaders, .verticalKern: processedNativeSourceSpacing = true
            default: break
            }
        }
        hasPendingNativeSplice = false
        pendingNativeSourceContributions.removeAll(keepingCapacity: true)
        pendingNativeSourceIndex = 0
    }

    private mutating func contributeVerticalGlue(_ glue: TeXGlue, leader: VerticalLeader?) throws {
        try flush()
        horizontalMode = false
        if !drainingNativeSourceContributions, !replayingReturnedOutput,
           recordsNativeColumnNodes, customOutputAt != nil || pendingNativeSourceTail != nil {
            try appendPendingNativeSource(.verticalSkip(glue, leader: leader))
        } else if leader == nil, customOutputAt == nil, !drainingNativeSourceContributions,
                  !replayingReturnedOutput, enclosingLayouts.isEmpty, measuredBoxDepth == 0,
                  openFloat == nil, capturingColumnHeading == nil {
            pendingSourceSkips.append(glue)
        } else { try insertVerticalGlue(glue, leader: leader) }
    }

    private mutating func drainSourceSkips() throws {
        guard !pendingSourceSkips.isEmpty else { return }
        let pending = pendingSourceSkips
        pendingSourceSkips.removeAll()
        for glue in pending {
            try JobDeadline.check()
            try insertVerticalGlue(glue)
        }
    }

    mutating func insertVerticalGlue(_ glue: TeXGlue, leader: VerticalLeader? = nil) throws {
        if let leader, !recordsNativeColumnNodes || columnWidth != nil || openFloat != nil
            || capturingColumnHeading != nil || applyNativeColumnOutput == nil {
            throw EngineDiagnostic(point: leader.source, reason: "Vertical leaders require a packed box or a live single column")
        }
        if glueBreakAllowed { try considerBreak(0, atGlue: true) }
        glueBreakAllowed = false
        observeVerticalNode(11)
        guard !boxes.isEmpty || openFloat != nil || capturingColumnHeading != nil else {
            lastVerticalGlue = nil
            observedVerticalGlue = glue
            return
        }
        lastVerticalGlue = glue
        if recordsNativeColumnNodes { nativeColumnNodes.append(.glue(glue, leader: leader)) }
        pendingVerticalWidth += glue.widthSP
        pendingOutputDepth = min(boxes.last?.depth ?? 0, activeMaxDepth)
        try pendingVerticalFlex.add(glue)
    }

    // A class can add space after already-emitted vertical glue. Only the
    // most recent skip participates in the maximum.
    private mutating func addVerticalSpace(_ glue: TeXGlue) throws {
        var replacement = glue
        if let last = observedVerticalGlue, last.widthSP != 0 {
            if glue.widthSP <= last.widthSP {
                guard glue.widthSP < 0, last.widthSP > 0 else { return }
                guard let combined = last.adding(glue) else { throw BarenError("Vertical glue arithmetic overflow") }
                replacement = combined
            }
            if let retained = lastVerticalGlue {
                var oldFlex = PageFlex()
                try oldFlex.add(retained)
                pendingVerticalFlex = pendingVerticalFlex - oldFlex
                pendingVerticalWidth -= retained.widthSP
                if recordsNativeColumnNodes {
                    if case .glue(_, .some)? = nativeColumnNodes.last {
                        // Keep the leader and cancel its glue separately.
                        nativeColumnNodes.append(.glue(negatedVerticalGlue(retained)))
                    } else if case .glue? = nativeColumnNodes.last { nativeColumnNodes.removeLast() }
                    else { nativeColumnNodes.append(.unsupported("Coalesced vertical glue has no original tail node")) }
                }
            }
        }
        try insertVerticalGlue(replacement)
    }

    // \addpenalty preserves the last skip and cancels both it and the
    // outstanding depth before the penalty. A cut keeps the cancellation,
    // while the replacement glues disappear at the next page top.
    private mutating func insertParagraphPenalty(_ penalty: Int64, ignoringDepth: Bool = false) throws {
        guard let skip = lastVerticalGlue, skip.widthSP != 0 else {
            try insertVerticalPenalty(penalty)
            return
        }
        let previous = previousDepthOverride ?? previousLine?.depth ?? -1000 * sp
        let depth = ignoringDepth || previous == -1000 * sp ? 0 : min(previous, maxDepth)
        guard let cancel = skip.adding(TeXGlue(widthSP: depth)) else {
            throw BarenError("Vertical glue arithmetic overflow")
        }
        try insertVerticalGlue(negatedVerticalGlue(cancel))
        try insertVerticalPenalty(penalty)
        if depth != 0 { try insertVerticalGlue(TeXGlue(widthSP: depth)) }
        try insertVerticalGlue(skip)
    }

    private mutating func appendOuterAdjustment(_ id: Int, _ material: [OuterAdjustmentNode],
                                                at point: SourcePoint) throws {
        guard packedParagraphLines == nil, horizontalMode, horizontalBoxes.isEmpty,
              enclosingLayouts.isEmpty, measuredBoxDepth == 0, columnWidth == nil,
              columnHeading == nil, capturingColumnHeading == nil,
              !hasFloatingMaterial, columnFootnotes.isEmpty else {
            throw EngineDiagnostic(point: point, reason: "Outer paragraph vertical adjustments require a single unframed column without insertions")
        }
        guard outerParagraphAdjustments[id] == nil else {
            throw EngineDiagnostic(point: point, reason: "Duplicate outer paragraph vertical adjustment")
        }
        outerParagraphAdjustments[id] = material
        word.fragments.append(Fragment(verticalAdjustment: id, text: "", source: point, link: nil, size: size, width: 0))
        lastHorizontalGlue = nil
        nextTextStartsFragment = true
    }

    mutating func insertVerticalPenalty(_ penalty: Int64) throws {
        try drainPendingNativeSourceContributions()
        contributeSpacing()
        // A float or full-width introduction is a natural vertical box.
        // Preserve its penalty nodes without firing the outer page builder.
        let selectedHere = try enclosingLayouts.isEmpty && considerBreak(penalty, hasNativePenaltyNode: true)
        if recordsNativeColumnNodes, !boxes.isEmpty {
            nativeColumnNodes.append(.penalty(selectedHere ? PageBreakCost.forbidden : penalty))
        }
        glueBreakAllowed = false
        // TeX replaces a chosen breakpoint with an infinite penalty
        // before it returns that node to the contribution list.
        observeVerticalNode(13, penalty: selectedHere ? PageBreakCost.forbidden : penalty)
    }

    // LaTeX's explicit newpage family terminates the no-break state even
    // when no paragraph has started after the displayed heading.
    private mutating func cancelHeadingIndentSuppression() {
        if holdHeadingBreak {
            suppressNextIndent = false
            holdHeadingBreak = false
        }
    }

    private mutating func startParagraph() throws {
        try drainPendingNativeSourceContributions()
        contributeSpacing()
        previousParagraphLines = 0
        currentWordLanguage = WordLanguage(paragraphParameters)
        if !resumesAfterDisplay { previousLine?.paragraphSkip = paragraphSkip }
        holdHeadingBreak = false
        spaceFactor = 1000
        if glueBreakAllowed { try considerBreak(0, atGlue: true) }
        activeParagraphGlue = !boxes.isEmpty && !resumesAfterDisplay
            ? pageGlues["parskip"] ?? TeXGlue(widthSP: paragraphSkip) : nil
        if let glue = activeParagraphGlue {
            // Starting the paragraph already contributes this glue. Reject
            // infinite shrink before any in-paragraph dimension can read it.
            var contributed = PageFlex()
            try contributed.add(glue)
        }
        if recordsNativeColumnNodes, !boxes.isEmpty {
            nativeColumnNodes.append(.glue(pageGlues["parskip"] ?? TeXGlue(widthSP: paragraphSkip)))
        }
        glueBreakAllowed = false
        hasUnremovableParagraphGlue = true
        observeVerticalNode(11)
    }

    private func total(at box: PageBox) -> Int64 {
        // The held-over depth is excluded from page_total up to maxdepth.
        box.baseline - (top - firstBaselineOffset) + max(0, box.depth - activeMaxDepth)
    }

    private func score(_ point: PageBreakPoint) -> Int64 {
        // TeX can break at topskip after marks or write whatsits, before
        // the first box/rule has contributed any height to the page.
        let notes = columnFootnotes.prefix(point.cut.footnotes)
        let goal = pageGoal + (notes.count == columnFootnotes.count ? 0 : footnoteReserve - reservedByNotes(notes))
        var flex = point.trailingFlex
        flex.shrink += pageShrinkAdjustment
        if let skip = notes.first?.skip {
            // The insertion glue joins the page builder's stretch and shrink
            // totals when the first note is accepted in this column.
            switch skip.stretch.order {
            case 1: flex.fil += skip.stretch.amountSP
            case 2: flex.fill += skip.stretch.amountSP
            case 3: flex.filll += skip.stretch.amountSP
            default: flex.stretch += skip.stretch.amountSP
            }
            flex.shrink += skip.shrink.amountSP
        }
        let insertionPenalty = notes.last?.insertionPenalty ?? 0
        if point.cut.boxes == 0 {
            return PageBreakCost.score(total: point.trailingWidth, goal: goal,
                                       flex: flex, penalty: point.penalty, insertionPenalty: insertionPenalty)
        }
        let box = boxes[point.cut.boxes - 1]
        return PageBreakCost.score(total: total(at: box) + point.widthFromBaseline, goal: goal,
                                   flex: box.cumulativeFlex + flex, penalty: point.penalty, insertionPenalty: insertionPenalty)
    }

    private mutating func remember(_ point: PageBreakPoint) -> Int64 {
        let cost = score(point)
        candidates.append(point)
        if cost <= bestCost { bestCost = cost; bestCandidate = candidates.count - 1 }
        return cost
    }

    @discardableResult
    private mutating func considerBreak(_ penalty: Int64, atGlue: Bool = false,
        hasNativePenaltyNode: Bool = false) throws -> Bool {
        while true {
            try JobDeadline.check()
            guard penalty < PageBreakCost.forbidden, !boxes.isEmpty else { return false }
            if penalty < -PageBreakCost.forbidden, let note = columnFootnotes.last, note.splitAfterBox != nil {
                throw EngineDiagnostic(point: note.source, reason: "Special output penalty after a split insertion is unsupported")
            }
            let generation = nativeOutputReturnGeneration
            var width = pendingVerticalWidth
            let flex = pendingVerticalFlex
            var cut = currentCut()
            var depth = pendingOutputDepth
            if atGlue, let kern = pendingBreakBeforeKern {
                width -= kern.amount
                depth = kern.outputDepth
                if recordsNativeColumnNodes, case .kern? = nativeColumnNodes.last { cut.nativeNodes -= 1 }
            }
            let point = PageBreakPoint(cut: cut, penalty: penalty, trailingWidth: width,
                                      trailingFlex: flex, atGlue: atGlue, contributedDepth: depth,
                                      hasNativePenaltyNode: hasNativePenaltyNode && recordsNativeColumnNodes)
            let cost = remember(point)
            guard cost == PageBreakCost.awful || penalty <= -PageBreakCost.forbidden,
                  let bestCandidate else { return false }
            let selectedHere = bestCandidate == candidates.count - 1 && !atGlue
            if replayingReturnedOutput {
                returnedOutputBreak = (candidates[bestCandidate], outputDimensions(at: point))
                return selectedHere
            }
            let selectedOnReplay = try ship(at: candidates[bestCandidate], observedAt: point,
                                            trackingTailPenalty: hasNativePenaltyNode && !selectedHere)
            if selectedOnReplay { return true }
            // A source node has not been appended yet. If output inserted
            // material ahead of it, build_page examines that same node again
            // after the returned prefix and composed suffix. A selected real
            // penalty has already become inf_penalty and is not reconsidered.
            if selectedHere || generation == nativeOutputReturnGeneration || (atGlue && !glueBreakAllowed) {
                return selectedHere
            }
        }
    }

    @discardableResult
    private mutating func finishPage() throws -> Int64? {
        try drainPendingNativeSourceContributions()
        // LaTeX's newpage appends vfil followed by a forced break. Its glue
        // offers an ordinary breakpoint before the remaining page is ejected.
        if glueBreakAllowed { try considerBreak(0, atGlue: true) }
        if !needPage, shippedPages < pages.count {
            // LaTeX's newpage subtracts positive prevdepth before vfil
            // transfers the page's held depth into page_total. Ordinary
            // penalties do not perform that cancellation.
            let previous = previousDepthOverride ?? boxes.last?.outerPreviousDepth ?? 0
            let cancelledDepth = previous > 0 ? min(previous, maxDepth) : 0
            let outputDepth = min(boxes.last?.depth ?? 0, activeMaxDepth) - cancelledDepth
            let end = PageBreakPoint(cut: currentCut(), penalty: -10_000, bottomFill: true,
                                     trailingWidth: pendingVerticalWidth, trailingFlex: pendingVerticalFlex,
                                     contributedDepth: outputDepth)
            guard !boxes.isEmpty else { try ship(at: end, observedAt: end); return PageBreakCost.forbidden }
            _ = remember(end)
            guard let bestCandidate else { return nil }
            let selectedHere = bestCandidate == candidates.count - 1
            let selectedOnReplay = try ship(at: candidates[bestCandidate], observedAt: end,
                                            trackingTailPenalty: !selectedHere)
            return selectedHere || selectedOnReplay ? PageBreakCost.forbidden : nil
        }
        return -PageBreakCost.forbidden
    }

    private mutating func clearPageHistory() {
        processedNativeSourceSpacing = false
        pageShrinkAdjustment = 0
        contributedSpacing = (0, 0)
        activeParagraphGlue = nil
        boxes.removeAll(keepingCapacity: true)
        nativeColumnLines.removeAll(keepingCapacity: true)
        nativeColumnNodes.removeAll(keepingCapacity: true)
        candidates.removeAll(keepingCapacity: true)
        bestCandidate = nil
        bestCost = PageBreakCost.awful
        pendingVerticalWidth = 0
        pendingOutputDepth = 0
        lastVerticalGlue = nil
        pendingBreakBeforeKern = nil
        pendingVerticalFlex = PageFlex()
        glueBreakAllowed = false
    }

    // A top float precedes the text. With no material below the text,
    // makecol still subtracts the held depth of its final box. Footnotes
    // or a bottom float instead consume that depth before their own glue.
    // Use the same body height to adjust the lines and place the floats.
    private func packedBodyHeight(_ last: PageBox?, at point: PageBreakPoint?, ifEmpty: Int64) -> Int64 {
        if let last, !placesFootnotes && bottomFloats.isEmpty {
            return total(at: last) + (point?.widthFromBaseline ?? 0)
        }
        let body = last.map { $0.baseline + $0.depth - (top - firstBaselineOffset) } ?? ifEmpty
        let cancelledDepth = point?.bottomFill == true && placesFootnotes
            ? min(max(0, previousDepthOverride ?? last?.outerPreviousDepth ?? 0), maxDepth) : 0
        return body + (point?.trailingWidth ?? 0) - cancelledDepth
    }

    // A stock whole insertion can exhaust the room before any body arrives.
    // Makecol then unboxes the genuinely empty body, rather than retaining a
    // positive clearpage frame calculated with the insertion's original skip.
    // Retain break scoring; this is only the placement of a proven sole note.
    private func stockEmptyFootnoteBody(at point: PageBreakPoint) -> Int64 {
        guard classDocument, usesTopSkip, !japaneseOutput, columnWidth == nil,
              placesFootnotes, point.cut.boxes == 0, point.cut.footnotes == 1,
              let frame = nativeFramePrefix,
              point.cut.runs == frame.runs, point.cut.rules == frame.rules, point.cut.painted == frame.painted,
              point.cut.writes == frame.writes, point.cut.marks == frame.marks, point.cut.anchors == frame.anchors,
              point.trailingWidth == 0, point.contributedDepth == 0,
              !hasUnplacedFloats, inTextKinds.isEmpty,
              columnFootnotes.count == 1, let note = columnFootnotes.first,
              !note.migratedFromLine, note.isLoneHorizontalBox, note.writes.isEmpty,
              note.splitAfterBox == nil, note.tentativeBreak == nil,
              let origin = note.stockCarryOrigin, origin.precedingSheet == shippedPages,
              let observed = packedSeparator.stockCarryPacking, observed.origin == origin,
              observed.frozenGoal == pageGoal, pageGoal > 0, pageGoal == columnPackingGoal,
              packedSeparator.insertionRegister == origin.register,
              let liveSkip = packedSeparator.skip, liveSkip == observed.skipAtReadmission,
              liveSkip.stretch.amountSP == 0, liveSkip.shrink.amountSP == 0,
              note.skip.widthSP >= 0, liveSkip.widthSP > note.skip.widthSP else { return pageGoal }
        let (increase, overflow) = liveSkip.widthSP.subtractingReportingOverflow(note.skip.widthSP)
        return !overflow && increase > pageGoal ? 0 : pageGoal
    }

    // Resolve after the chosen cut (and any vertical glue movement). The
    // carried suffix keeps its slots until its own enclosing list closes.
    @discardableResult
    private mutating func resolveOuterRules(in count: Int, on page: Int, minimum: Int64 = 0) throws -> Int64 {
        let selected = boxes.prefix(count)
        let width = selected.reduce(minimum) { max($0, $1.widthContribution ?? 0) }
        var invisible = Set<Int>()
        for box in selected where box.widthContribution == nil {
            // Each flattened rule is the only fragment in a stored box.
            // Earlier color/position events precede currentCut(), and the
            // measured rule itself has no leading whatsit.
            let index = box.start.rules
            guard pages[page].rules.indices.contains(index) else {
                throw BarenError("Missing outer rule in selected vertical material")
            }
            let rule = pages[page].rules[index]
            guard rule.widthSP == 0, rule.heightSP > 0, rule.heightSP == box.height + box.depth else {
                throw BarenError("Mismatched outer rule in selected vertical material")
            }
            if width == 0 {
                invisible.insert(index)
            } else {
                pages[page].rules[index] = PageRule(xSP: rule.xSP, ySP: rule.ySP, widthSP: width,
                    heightSP: rule.heightSP, fillRGB: rule.fillRGB,
                    fillRGBComponents: rule.fillRGBComponents, dviBox: rule.dviBox)
            }
        }
        // A vbox containing only running rules has zero width. Keep its
        // vertical extent but drop the reserved slots, including in the
        // paint order when other nonpainting specials share the page.
        if !invisible.isEmpty {
            var indices: [Int: Int] = [:]
            var retained: [PageRule] = []
            for (index, rule) in pages[page].rules.enumerated() where !invisible.contains(index) {
                indices[index] = retained.count
                retained.append(rule)
            }
            pages[page].rules = retained
            pages[page].paintOrder = pages[page].paintOrder?.compactMap { step in
                guard step.kind == "rule" else { return step }
                return indices[step.index].map { PaintStep(kind: "rule", index: $0) }
            }
        }
        return width
    }

    // Standard output unboxes \footins. Its top-level glue shares the
    // column's rounding accumulator with the body, skip and earlier notes.
    // Repaint only affected insertions, retaining the original operations.
    private mutating func resolveInsertions(to width: Int64) throws {
        var prefix = packedInsertionGlue?.prefix ?? PageFlex()
        let initial = try packedInsertionGlue?.set.offset(prefix) ?? 0
        for index in columnFootnotes.indices {
            guard let insertion = columnFootnotes[index].insertion else { continue }
            let stored = storedBoxes[insertion.box.material]
            var offsets: [Int: Int64] = [:]
            if let packing = packedInsertionGlue, let nodes = insertion.box.verticalList {
                var previous: Int64 = 0
                for (i, node) in nodes.enumerated() {
                    let current = try packing.set.offset(prefix) - initial
                    if case .glue(let glue, let leader) = node {
                        try prefix.add(glue)
                        if leader != nil, try packing.set.offset(prefix) - initial != current {
                            throw BarenError("A leader in adjusted insertion glue requires retiling")
                        }
                    }
                    guard current != previous, let start = stored?.insertionStarts[i] else { continue }
                    offsets[start] = current
                    previous = current
                }
            }
            let changesWidth = insertion.box.width != width && stored?.runningWidths.isEmpty == false
            if changesWidth || !offsets.isEmpty {
                columnFootnotes[index].page = try insertion.page(in: self, width: width, offsets: offsets)
            }
        }
    }

    private mutating func packPage(at point: PageBreakPoint, withBottomFill: Bool) throws {
        packedInsertionGlue = nil
        let cut = point.cut
        if let makeColumnTopGlue {
            columnTopGlue = try makeColumnTopGlue(pageNumber, texMarks)
            packedColumnTopGlues.append(columnTopGlue)
        } else if replayedColumnTops < packedColumnTopGlues.count {
            columnTopGlue = packedColumnTopGlues[replayedColumnTops]
            replayedColumnTops += 1
        } else { columnTopGlue = TeXGlue() }
        let boxCount = cut.boxes
        guard boxCount > 0 || !columnFootnotes.isEmpty else { return }
        if placesFootnotes {
            if let makeFootnoteSeparator {
                packedSeparator = try makeFootnoteSeparator(measure, texMarks)
                if point.cut.boxes == 0, point.cut.footnotes == 1, columnFootnotes.count == 1,
                   let note = columnFootnotes.first, let origin = note.stockCarryOrigin,
                   let skip = note.stockCarrySkip {
                    packedSeparator.stockCarryPacking = StockFootnoteCarryPacking(
                        origin: origin, frozenGoal: pageGoal, skipAtReadmission: skip)
                }
                packedFootnoteSeparators.append(packedSeparator)
            } else if replayedSeparators < packedFootnoteSeparators.count {
                packedSeparator = packedFootnoteSeparators[replayedSeparators]
                replayedSeparators += 1
            } else {
                // Older callers supplied a leading insertion only for classes
                // whose separator was known to be empty.
                packedSeparator = FootnoteSeparator()
            }
        }
        let last = boxCount > 0 ? boxes[boxCount - 1] : nil
        let base = (last?.cumulativeFlex ?? PageFlex()) + point.trailingFlex
        var bodyFlex = base
        if withBottomFill { bodyFlex.fil += sp }
        if let skip = outputFootnoteSkip { try bodyFlex.add(skip) }
        var all = bodyFlex
        if placesFootnotes {
            for note in columnFootnotes { try note.addUnboxedGlue(to: &all) }
        }
        if raggedBottom { all.fil += 7 }
        var topFlex = PageFlex()
        try topFlex.add(columnTopGlue)
        all = all + topFlex
        var beforeBody = topFlex
        // LaTeX packs the chosen body to colht even when a manual vsize
        // assignment made TeX choose an earlier breakpoint.
        let packingGoal = assignedColumnHeight ?? (columnPackingGoal + (holdingInserts > 0 ? footnoteReserve : 0))
        var delta = packingGoal - (last.map(total(at:)) ?? 0) - point.widthFromBaseline - columnTopGlue.widthSP
        if placesFootnotes || !topFloats.isEmpty || !bottomFloats.isEmpty {
            let above = try FloatListMetrics(topFloats, active: floatGlues)
            let below = try FloatListMetrics(bottomFloats, active: floatGlues)
            let origin = top - firstBaselineOffset
            // LaTeX's clearpage wraps an otherwise empty body to the frozen
            // page goal before ejecting a column containing only insertions.
            let body = packedBodyHeight(last, at: point, ifEmpty: stockEmptyFootnoteBody(at: point))
            delta = packedColumnHeight - columnTopGlue.widthSP - body - above.height - below.height - outputFootnoteHeight
            all = all + above.flex + below.flex
            beforeBody = topFlex + above.flex
            if let skip = outputFootnoteSkip {
                // pLaTeX combines floats and inserts \@textbottom before
                // unboxing \footins. LaTeX appends both after the notes.
                var prefix = topFlex + above.flex + bodyFlex
                if japaneseOutput {
                    prefix = prefix + below.flex
                    if raggedBottom { prefix.fil += 7 }
                }
                let margins = japaneseOutput ? above.height + below.height : 0
                let set = PageGlueSet(delta: delta, flex: all)
                packedFootnoteTop = try origin + columnTopGlue.widthSP + body + margins + skip.widthSP + set.offset(prefix)
                if delta != 0 { packedInsertionGlue = (set, prefix) }
            }
        }
        guard delta != 0 || columnTopGlue.widthSP != 0 else { return }
        let adjustment = PageGlueSet(delta: delta, flex: all)
        let page = pages.count - 1
        for i in 0..<boxCount {
            let dy = try columnTopGlue.widthSP + adjustment.offset(beforeBody + boxes[i].cumulativeFlex)
            if dy == 0 { continue }
            let start = boxes[i].start
            let end = i + 1 < boxCount ? boxes[i + 1].start : cut
            for k in start.runs..<end.runs { pages[page].runs[k] = pages[page].runs[k].offset(byX: 0, y: dy) }
            for k in start.rules..<end.rules {
                if pages[page].rules[k].positionedSpecialVerticalFlex != nil { continue }
                if let id = pages[page].rules[k].deferredIO, verticalIOFlex[id] != nil { continue }
                pages[page].rules[k] = pages[page].rules[k].offset(byX: 0, y: dy)
            }
            for k in start.anchors..<end.anchors { pages[page].anchors[k] = pages[page].anchors[k].offset(byX: 0, y: dy) }
        }
        for k in 0..<cut.rules {
            let rule = pages[page].rules[k]
            guard let prefix = rule.positionedSpecialVerticalFlex ?? rule.deferredIO.flatMap({ verticalIOFlex[$0] }) else { continue }
            let dy = try columnTopGlue.widthSP + adjustment.offset(beforeBody + prefix)
            pages[page].rules[k] = pages[page].rules[k].offset(byX: 0, y: dy)
        }
    }

    private func outputDimensions(at observed: PageBreakPoint? = nil) -> StandardOutputDimensions {
        let count = observed?.cut.boxes ?? boxes.count
        let accumulated = count == 0 ? 0 : total(at: boxes[count - 1])
        return StandardOutputDimensions(goal: pageGoal,
            total: accumulated + (observed?.trailingWidth ?? pendingVerticalWidth)
                + (observed?.contributedDepth ?? pendingOutputDepth),
            shrink: (count == 0 ? 0 : boxes[count - 1].cumulativeFlex.shrink)
                + (observed?.trailingFlex.shrink ?? pendingVerticalFlex.shrink)
                + (footnoteSkip?.shrink.amountSP ?? 0) + pageShrinkAdjustment)
    }

    @discardableResult
    private mutating func ship(at point: PageBreakPoint, observedAt: PageBreakPoint? = nil,
                               trackingTailPenalty: Bool = false) throws -> Bool {
        // When the overflowing node loses to an earlier break, shipOne
        // reconsiders the suffix before the next token. It can still select
        // the original penalty there, rewriting its value to inf_penalty.
        let origin = trackingTailPenalty ? PageBreakPoint.PenaltyOrigin() : nil
        if let origin { candidates[candidates.count - 1].penaltyOrigin = origin }
        var selected = false
        var next: (point: PageBreakPoint, dimensions: StandardOutputDimensions)? = (point, outputDimensions(at: observedAt))
        while let current = next {
            if let origin, current.point.penaltyOrigin === origin { selected = true }
            next = try shipOne(at: current.point, dimensions: current.dimensions)
            if next == nil { next = try replayReturnedOutputContributions() }
        }
        return selected
    }

    // These snapshots include the full paragraph builder. Keep their
    // construction off the ordinary shipout stack, even in release builds.
    @inline(never)
    private func selectedColumnMaterial(at point: PageBreakPoint, dimensions: StandardOutputDimensions,
                                        useLiveColumn: Bool, useCustomOutput: Bool) throws -> NativeColumnMaterial {
        let cut = point.cut
        let index = pages.count - 1
        var originalNodes = Array(nativeColumnNodes.prefix(cut.nativeNodes))
        let transfersNotes = useLiveColumn && !useCustomOutput && placesFootnotes
        if transfersNotes {
            // Each insertion migrated from a line must belong to the selected
            // prefix. Direct vertical insertions have no line mark. Neither is
            // part of box 255 after TeX has extracted the insertion list.
            let ids = columnFootnotes.compactMap { $0.material?.box.id }
            guard Set(ids).count == cut.footnotes, cut.footnotes == columnFootnotes.count else {
                throw BarenError("The selected footnotes require distinct original insertion boxes")
            }
            let migrated = columnFootnotes.filter(\.migratedFromLine).compactMap { $0.material?.box.id }
            var cursor = migrated.makeIterator()
            try originalNodes.removeAll { node in
                guard case .mark(.footnote(let note), _) = node else { return false }
                guard let original = note.material, cursor.next() == original.box.id else {
                    throw EngineDiagnostic(point: note.source, reason: "A migrated footnote has no selected insertion")
                }
                return true
            }
            guard cursor.next() == nil else {
                throw BarenError("The selected column lost a migrated footnote mark")
            }
        }
        if point.bottomFill {
            let previous = previousDepthOverride ?? (cut.boxes > 0 ? boxes[cut.boxes - 1].outerPreviousDepth : 0)
            if previous > 0 { originalNodes.append(.glue(TeXGlue(widthSP: -min(previous, maxDepth)))) }
            originalNodes.append(.glue(TeXGlue(stretch: .init(amountSP: sp, order: 1))))
        }
        let representedBoxes = originalNodes.reduce(0) { count, node in
            switch node {
            case .line, .box, .inTextFloat, .emptyVBox: return count + 1
            default: return count
            }
        }
        if representedBoxes != cut.boxes {
            originalNodes.append(.unsupported("The selected native column contains an unrepresented outer box"))
        }
        if originalNodes.contains(where: { if case .inTextFloat = $0 { return true }; return false }),
           NativeColumnMaterial.operations(in: originalNodes) != Array((pendingIO[index] ?? []).prefix(cut.writes)) {
            originalNodes.append(.unsupported("The selected column's in-text float writes do not match the page"))
        }
        if !inTextRegisters.isEmpty {
            let selected = originalNodes.compactMap { node -> Int? in
                if case .inTextFloat(let box) = node { return box.register.number }
                return nil
            }
            if selected != inTextRegisters.map(\.number) {
                originalNodes.append(.unsupported("An in-text float outside the selected column is unsupported"))
            }
        }
        // Transfer only the selected source destinations to the output
        // routine. Material after the cut is still pending.
        let destinations = pages[index].anchors.prefix(cut.anchors).dropFirst(nativeFramePrefix?.anchors ?? 0).map(\.id)
        if useCustomOutput, (nativeFramePrefix?.anchors ?? 0) != 0 {
            originalNodes.append(.unsupported("A destination in the custom page frame is unsupported"))
        }
        var contributionSuffix = useCustomOutput ? Array(nativeColumnNodes.dropFirst(cut.nativeNodes)) : []
        if useCustomOutput, point.bottomFill {
            // A synthetic \newpage still ends with a selected forced
            // penalty. After fire_up it follows any returned material
            // and prevents a second break at the next paragraph's glue.
            contributionSuffix.append(.penalty(PageBreakCost.forbidden))
        }
        if point.hasNativePenaltyNode, !point.atGlue,
           case .penalty(let value)? = contributionSuffix.first, value == point.penalty {
            // An earlier remembered penalty may be selected only after
            // later material overflows. It rejoins the contribution list
            // with inf_penalty, just like a currently selected penalty.
            contributionSuffix[0] = .penalty(PageBreakCost.forbidden)
        }
        // The margin queues move into this output group. Waiting boxes
        // are only borrowed: the next column still owns their original
        // operations. Never expose a partial selection of either group.
        var margins: NativeFloatQueues?
        var waiting: [NativeFloatBox] = []
        let customWaiting = useCustomOutput && point.bottomFill && topFloats.isEmpty && bottomFloats.isEmpty
        if (useLiveColumn && !useCustomOutput) || customWaiting, hasUnplacedFloats, columnWidth == nil,
           openFloat == nil, !lineMigrations.hasFloats, spanningTop.isEmpty, firstColumn == nil,
           columnFootnotes.isEmpty || transfersNotes {
            func register(_ item: TypesetFloat) throws -> NativeFloatBox {
                guard !item.placement.spanning, let box = item.nativeBox else {
                    throw EngineDiagnostic(point: item.source, reason: "A float has no single-column register")
                }
                return box
            }
            if !topFloats.isEmpty || !bottomFloats.isEmpty {
                margins = try NativeFloatQueues(top: topFloats.map(register),
                    bottom: bottomFloats.map(register), deferred: [])
            }
            waiting = try deferredFloats.map(register)
        }
        return NativeColumnMaterial(nodes: originalNodes, destinations: destinations, goal: pageGoal,
            maximumDepth: activeMaxDepth, outputPenalty: point.atGlue ? PageBreakCost.forbidden : point.penalty,
            selectedBoxCount: cut.boxes, hasFloatingMaterial: hasUnplacedFloats
                || (!columnFootnotes.isEmpty && !transfersNotes),
            entry: StandardOutputEntry(number: pageNumber, marks: texMarks, firstColumn: isFirstColumn,
                penalty: point.atGlue ? PageBreakCost.forbidden : point.penalty, dimensions: dimensions,
                hasFloatingMaterial: hasUnplacedFloats || !columnFootnotes.isEmpty),
            hasLivePageOverride: hasLivePageOverride,
            measurementLayout: try nativeColumnMeasurementLayout(),
            standardFrameLayout: useCustomOutput ? try nativeStandardOutputFrameLayout() : nil,
            contributionSuffix: contributionSuffix, suffixBoxCount: boxes.count - cut.boxes,
            suffixDeferredOperations: useCustomOutput ? Array((pendingIO[index] ?? []).dropFirst(cut.writes)) : [],
            floatQueues: margins, marginDestinations: margins == nil ? [] : marginFloatDestinations,
            footnotes: transfersNotes ? columnFootnotes : [], waitingFloats: waiting,
            waitingDestinations: waiting.isEmpty ? [] : deferredFloats.flatMap { $0.material.anchors.map(\.id) })
    }

    private mutating func prepareSelectedColumn(at point: PageBreakPoint) throws
        -> (carriedNotes: [ColumnFootnote], useLiveColumn: Bool, useCustomOutput: Bool) {
        let cut = point.cut
        let index = pages.count - 1
        if let selected = columnFootnotes.prefix(cut.footnotes).last, selected.tentativeBreak != nil {
            throw EngineDiagnostic(point: selected.source, reason: "Footnote insertion requires splitting or deferral to another column")
        }
        let carriedNotes = Array(columnFootnotes.dropFirst(cut.footnotes))
        if !carriedNotes.isEmpty {
            columnFootnotes.removeLast(carriedNotes.count)
            let remainingReserve = reservedByNotes(columnFootnotes[...])
            pageGoal += footnoteReserve - remainingReserve
            columnPackingGoal += footnoteReserve - remainingReserve
            footnoteReserve = remainingReserve
        }
        advanceTeXMarks((runningMarks[index] ?? []).prefix(cut.marks))
        if let captureNativeColumnLines {
            try captureNativeColumnLines(NativeColumnLineSlice(lines: Array(nativeColumnLines.prefix(cut.nativeLines)),
                selectedBoxCount: cut.boxes, goal: pageGoal, maximumDepth: activeMaxDepth,
                outputPenalty: point.atGlue ? PageBreakCost.forbidden : point.penalty,
                hasFloatingMaterial: hasFloatingMaterial || !columnFootnotes.isEmpty))
        }
        // Leaders require the final box glue ratio and the enclosing
        // origin. No tiles are painted on the provisional source page.
        let mustPackLeaders = nativeColumnNodes.prefix(cut.nativeNodes).contains {
            if case .glue(_, .some) = $0 { return true }
            return false
        }
        let useLiveColumn = try (needsNativeColumnOutput?(floatQueueOccupancy) ?? false)
            // A two-column page owns a single header and footer. Keep
            // both halves on the normal pairing path until physical output.
            || mustPackLeaders || (columnWidth == nil && hasLivePageOverride)
        let useCustomOutput = try (customOutputAt != nil || needsLiveColumnStart?() == true) && applyNativeCustomOutput != nil
        return (carriedNotes, useLiveColumn, useCustomOutput)
    }

    private mutating func shipOne(at point: PageBreakPoint, dimensions: StandardOutputDimensions)
        throws -> (point: PageBreakPoint, dimensions: StandardOutputDimensions)? {
        let (carriedNotes, useLiveColumn, useCustomOutput) = try prepareSelectedColumn(at: point)
        if captureNativeColumnMaterial != nil || useLiveColumn || useCustomOutput {
            let column = try selectedColumnMaterial(at: point, dimensions: dimensions,
                useLiveColumn: useLiveColumn, useCustomOutput: useCustomOutput)
            try captureNativeColumnMaterial?(column)
            if useCustomOutput, let applyNativeCustomOutput {
                guard columnWidth == nil, columnHeading == nil, capturingColumnHeading == nil else {
                    throw BarenError("A custom native output handoff requires a single unframed column")
                }
                let output = try applyNativeCustomOutput(column)
                return try completeSelectedColumn(at: point, dimensions: dimensions,
                    carriedNotes: carriedNotes, customOutput: output)
            }
            if useLiveColumn, let applyNativeColumnOutput {
                if let customOutputAt {
                    throw EngineDiagnostic(point: customOutputAt, reason: "Custom TeX output routine is not supported at page output")
                }
                guard columnWidth == nil, columnHeading == nil, capturingColumnHeading == nil else {
                    throw BarenError("A native column helper requires a single unframed column")
                }
                var next: (point: PageBreakPoint, dimensions: StandardOutputDimensions)?
                try applyNativeColumnOutput(column) { output in
                    next = try completeSelectedColumn(at: point, dimensions: dimensions,
                        carriedNotes: carriedNotes, nativeOutput: output)
                }
                return next
            }
        }
        try startStandardOutput(at: point, dimensions: dimensions)
        var outputCompleted = false
        defer { if !outputCompleted { abortStandardOutput?() } }
        try packPage(at: point, withBottomFill: point.bottomFill)
        let next = try completeSelectedColumn(at: point, dimensions: dimensions, carriedNotes: carriedNotes)
        outputCompleted = true
        return next
    }

    private mutating func installNativeColumn(_ nativeOutput: NativeColumnOutput, at index: Int) throws {
        guard let prefix = nativeFramePrefix else { throw BarenError("Missing native page frame prefix") }
        pages[index].runs.removeSubrange(prefix.runs...)
        pages[index].rules.removeSubrange(prefix.rules...)
        // Names on the provisional column are reservations only. A
        // dropped box must not satisfy a later link. Keep the frame and
        // the contribution suffix reserved while validating the result.
        for anchor in pages[index].anchors.dropFirst(prefix.anchors) {
            anchorNames.remove(anchor.id)
        }
        anchorNames.subtract(marginFloatDestinations)
        for anchor in nativeOutput.page.anchors {
            guard !anchor.id.isEmpty, anchorNames.insert(anchor.id).inserted else {
                throw BarenError("Empty or duplicate destination in the returned native column: " + anchor.id)
            }
        }
        pages[index].anchors.removeSubrange(prefix.anchors...)
        pages[index].paintOrder?.removeSubrange(prefix.painted...)
        pages[index].appendContents(of: nativeOutput.page, x: left,
            y: top - firstBaselineOffset + nativeOutput.height)
        pendingIO[index] = nativeOutput.writes
        // The returned output box now owns the only physical occurrences.
        // Stock shipout must not append the provisional notes a second time.
        columnFootnotes.removeAll(keepingCapacity: true)
        footnoteReserve = 0
        adoptNativeColumnMaterial(nativeOutput.material)
        try setDimension("maxdepth", nativeOutput.maximumDepth)
    }

    private mutating func installCustomOutput(_ customOutput: NativeCustomOutput, at index: Int,
        previousDepth savedPreviousDepth: Int64) throws {
        guard index == shippedPages, pages.count == shippedPages + 1 else {
            throw BarenError("A custom native output handoff has an unexpected pending physical page")
        }
        for anchor in pages[index].anchors { anchorNames.remove(anchor.id) }
        for page in customOutput.pages {
            for anchor in page.anchors {
                guard !anchor.id.isEmpty, anchorNames.insert(anchor.id).inserted else {
                    throw BarenError("Empty or duplicate destination in custom native output: " + anchor.id)
                }
            }
        }
        // The routine owns box255 and its writes. Never ship the painted
        // source page as well, even when the routine deliberately ships none.
        pages.removeLast()
        pendingIO.removeValue(forKey: index)
        runningMarks.removeValue(forKey: index)
        guard pages.count + customOutput.pages.count <= 4096 else { throw BarenError("Page limit exceeded") }
        pages.append(contentsOf: customOutput.pages)
        shippedPages += customOutput.pages.count
        adoptNativeColumnMaterial(customOutput.material)
        if let frame = customOutput.standardFrameLayout { adoptNativeStandardOutputFrameState(frame) }
        pageNumber = customOutput.pageNumber
        savedPageNumbers = customOutput.material.savedPageNumbers
        try setDimension("maxdepth", customOutput.maximumDepth)
        verticalPageSize = customOutput.verticalPageSize
        customOutputAt = customOutput.customOutputAt
        // The live make-column program already returned the registers.
        // Do not release them again or charge their height to a later page.
        resetInTextFloats()
        // fire_up changes the page list, not the surrounding vertical
        // nest's prev_depth. The routine has its own internal sentinel.
        previousDepthOverride = savedPreviousDepth
    }

    private mutating func completeSelectedColumn(at point: PageBreakPoint, dimensions: StandardOutputDimensions,
        carriedNotes: [ColumnFootnote], nativeOutput: NativeColumnOutput? = nil,
        customOutput: NativeCustomOutput? = nil)
        throws -> (point: PageBreakPoint, dimensions: StandardOutputDimensions)? {
        let cut = point.cut
        let index = pages.count - 1
        // Save every suffix using the original cut before the helper's box
        // changes any glyph, rule, paint or delayed-operation counts.
        let remainingBoxes = Array(boxes.dropFirst(cut.boxes))
        let remainingNativeLines = Array(nativeColumnLines.dropFirst(cut.nativeLines))
        let remainingNativeNodes = Array(nativeColumnNodes.dropFirst(cut.nativeNodes))
        let remainingPoints = candidates.filter { $0.cut.boxes > cut.boxes }
        let remainingRuns = Array(pages[index].runs.dropFirst(cut.runs))
        let remainingRules = Array(pages[index].rules.dropFirst(cut.rules))
        let remainingOrder = pages[index].paintOrder.map { Array($0.dropFirst(cut.painted)) }
        let remainingAnchorOnlyOrder = pages[index].anchorOnlyPaintOrder
        pages[index].paintOrder?.removeSubrange(cut.painted...)
        let remainingAnchors = Array(pages[index].anchors.dropFirst(cut.anchors))
        let remainingMarks = Array((runningMarks[index] ?? []).dropFirst(cut.marks))
        runningMarks[index]?.removeSubrange(cut.marks...)
        let remainingWrites = Array((pendingIO[index] ?? []).dropFirst(cut.writes))
        if let customOutput, !customOutput.returnedMaterial.isEmpty {
            // The engine has rebuilt the complete suffix from original
            // nodes, retaining each pending operation. Discard the old paint
            // only after that ownership handoff has succeeded.
            guard let suffix = customOutput.contributionSuffix, carriedNotes.isEmpty else {
                throw BarenError("Incomplete native contribution suffix after custom output")
            }
            var rebuilt: [String] = []
            for node in suffix {
                switch node {
                case .box(let box, _, _): rebuilt += try customOutput.material.nativeColumnDestinations(in: box)
                case .mark(.anchor(let id), _): rebuilt.append(id)
                default: break
                }
            }
            guard rebuilt == remainingAnchors.map(\.id) else {
                throw BarenError("The rebuilt contribution suffix lost or reordered a destination")
            }
            // Replay registers these names at their new positions.
            anchorNames.subtract(rebuilt)
            guard customOutput.verticalPageSize > 0 else {
                throw BarenError("Returned native output material requires a positive page goal")
            }
        }
        pages[index].runs.removeSubrange(cut.runs...)
        pages[index].rules.removeSubrange(cut.rules...)
        pages[index].anchors.removeSubrange(cut.anchors...)
        pendingIO[index]?.removeSubrange(cut.writes...)
        // Native output packs the original rule nodes itself. Only the
        // stock painter consumes the provisional ink for this column.
        if nativeOutput == nil && customOutput == nil {
            // The standard routine unboxes the body and insertions, and
            // appends the selected margin floats as boxes. They all count
            // toward the final width, without resizing a float's contents.
            var minimum = topFloats.reduce(Int64(0)) { max($0, $1.naturalWidth) }
            minimum = bottomFloats.reduce(minimum) { max($0, $1.naturalWidth) }
            if placesFootnotes {
                minimum = max(minimum, packedSeparator.fixedWidth)
                for note in columnFootnotes { minimum = max(minimum, note.insertion?.box.width ?? measure) }
            }
            let width = try resolveOuterRules(in: cut.boxes, on: index, minimum: minimum)
            if placesFootnotes {
                packedSeparator.resolveWidth(width)
                try resolveInsertions(to: width)
            }
        }
        let savedVerticalWidth = pendingVerticalWidth
        let savedOutputDepth = pendingOutputDepth
        let savedVerticalFlex = pendingVerticalFlex
        let savedSpacing = contributedSpacing
        let savedProcessedNativeSourceSpacing = processedNativeSourceSpacing
        let savedPrevious = previousLine
        let savedPreviousDepth = previousDepthOverride ?? previousLine?.depth ?? (-1000 * sp)
        let savedCursor = cursor
        let savedGlueBreak = glueBreakAllowed
        let savedBreakBeforeKern = pendingBreakBeforeKern
        let previousLeft = left
        let previousTop = top
        var carryOrigin: StockFootnoteCarryOrigin?
        if nativeOutput == nil, customOutput == nil, cut.boxes > 0, cut.footnotes == 0,
           remainingBoxes.isEmpty, remainingWrites.isEmpty, remainingMarks.isEmpty, remainingAnchors.isEmpty,
           remainingRuns.isEmpty, remainingRules.isEmpty, (remainingOrder?.isEmpty ?? true),
           classDocument, usesTopSkip, !japaneseOutput, columnWidth == nil, enclosingLayouts.isEmpty,
           !hasUnplacedFloats, inTextKinds.isEmpty, holdingInserts <= 0,
           carriedNotes.count == 1, let note = carriedNotes.first, !note.migratedFromLine,
           note.isLoneHorizontalBox, note.writes.isEmpty, note.splitAfterBox == nil,
           note.tentativeBreak == nil, let material = note.material {
            carryOrigin = StockFootnoteCarryOrigin(register: material.register, boxID: material.box.id,
                precedingSheet: shippedPages + 1, precedingBoxes: cut.boxes,
                precedingPenalty: point.atGlue ? PageBreakCost.forbidden : point.penalty)
        }
        var carryGlue: TeXGlue?
        if let nativeOutput { try installNativeColumn(nativeOutput, at: index) }
        if let customOutput {
            try installCustomOutput(customOutput, at: index, previousDepth: savedPreviousDepth)
        } else {
            carryGlue = try shipPage(at: index, breakPoint: point,
                dimensions: nativeOutput?.pageDimensions ?? dimensions, outputStarted: true,
                nativeColumnDimensions: nativeOutput.map { ($0.height, $0.depth) },
                carriedInsertionRegister: carryOrigin?.register)
        }
        if carryOrigin?.precedingSheet != shippedPages { carryOrigin = nil; carryGlue = nil }
        return try resumeColumn()

        // Rebuilding a carried list is separate from shipping the page. Keep
        // its temporaries off the stack while the output routine is running.
        func resumeColumn() throws -> (point: PageBreakPoint, dimensions: StandardOutputDimensions)? {
            // An empty contribution list discards the page-local baseline below.
            // The surrounding vertical nest still owns its depth until another box,
            // rule or explicit assignment changes it. Unvbox only splices nodes.
            if remainingBoxes.isEmpty { previousDepthOverride = savedPreviousDepth }
            clearPageHistory()
            needPage = true
            if let customOutput, !customOutput.returnedMaterial.isEmpty {
                nativeOutputReturnGeneration += 1
                let retainedSuffix = customOutput.contributionSuffix ?? []
                for id in remainingWrites { verticalIOFlex.removeValue(forKey: id) }
                let pending = returnedOutputContributions.count - returnedOutputContributionIndex
                guard customOutput.returnedMaterial.count + retainedSuffix.count <= 65_536 - pending else {
                    throw BarenError("Returned native output material limit exceeded")
                }
                returnedOutputContributions = customOutput.returnedMaterial + retainedSuffix
                    + returnedOutputContributions.dropFirst(returnedOutputContributionIndex)
                returnedOutputContributionIndex = 0
                previousLine = nil
                return nil
            }
            let customPrefix = customOutput?.returnedPrefix ?? []
            pendingMarks.insert(contentsOf: customPrefix.map { $0.0 }, at: 0)
            if recordsNativeColumnNodes {
                nativeColumnNodes = customPrefix.map { .mark($0.0, $0.1) }
            }
            guard !remainingBoxes.isEmpty || !remainingWrites.isEmpty || !remainingMarks.isEmpty
                    || !remainingAnchors.isEmpty || !remainingRuns.isEmpty || !remainingRules.isEmpty
                    || !(remainingOrder?.isEmpty ?? true) || !carriedNotes.isEmpty else {
                previousLine = nil
                return nil
            }
            // Whatsits alone do not start a new page. Keep a carried prefix on
            // the contribution list until an actual box arrives; a later glue,
            // clearpage, or end of input must not manufacture an empty sheet.
            if remainingBoxes.isEmpty, carriedNotes.isEmpty, remainingRuns.isEmpty,
               remainingRules.allSatisfy({ $0.positionedSpecial != nil || $0.deferredIO != nil || $0.pgf != nil || $0.dviPaper != nil || $0.documentView != nil || $0.rotationAnchorID != nil }) {
                let order = remainingOrder ?? remainingRules.indices.map { PaintStep(kind: "rule", index: cut.rules + $0) }
                var prefix: [LayoutMark] = []
                for step in order {
                    switch step.kind {
                    case "rule":
                        let rule = remainingRules[step.index - cut.rules]
                        if let id = rule.deferredIO {
                            prefix.append(rule.savesPosition ? .savePosition(id) : .write(id))
                            verticalIOFlex.removeValue(forKey: id)
                        } else if let value = rule.positionedSpecial { prefix.append(.positionedSpecial(value)) }
                        else if let special = rule.pgf { prefix.append(.pgf(special)) }
                        else if let special = rule.dviPaper { prefix.append(.dviPaper(special)) }
                        else if let special = rule.documentView { prefix.append(.documentView(special)) }
                        else if let id = rule.rotationAnchorID { prefix.append(.anchor(id)) }
                    case "colorPush": prefix.append(.color(step.ink.map(DVIColorSpecial.pushRGB) ?? .push(step.index)))
                    case "colorPop": prefix.append(.color(.pop))
                    case "colorSet": prefix.append(.color(step.ink.map(DVIColorSpecial.setRGB) ?? .set(step.index)))
                    case "postScriptBlack": prefix.append(.color(.postScriptBlack))
                    case "ignoredPostScriptBlack": prefix.append(.color(.ignoredPostScriptBlack))
                    case "postScriptRGB":
                        prefix.append(.color(step.ink.map(DVIColorSpecial.postScriptComponents) ?? .postScriptRGB(step.index)))
                    case "ignoredPostScriptRGB":
                        prefix.append(.color(step.ink.map(DVIColorSpecial.ignoredPostScriptComponents) ?? .ignoredPostScriptRGB(step.index)))
                    default: throw BarenError("Unsupported painting operation in a carried vertical prefix")
                    }
                }
                let markedAnchors = Set(remainingRules.compactMap(\.rotationAnchorID))
                prefix.append(contentsOf: remainingAnchors.filter { !markedAnchors.contains($0.id) }.map { .anchor($0.id) })
                prefix.append(contentsOf: remainingMarks.map { .pageMark($0) })
                pendingMarks.insert(contentsOf: prefix, at: customPrefix.count)
                nativeColumnNodes += remainingNativeNodes.filter { !$0.discardableAtPageTop }
                previousLine = nil
                return nil
            }
            for var note in carriedNotes {
                // Replay identifies the owner but cannot invent a skip read.
                // An unproven transfer also clears any previous authority.
                note.stockCarryOrigin = carryOrigin
                note.stockCarrySkip = carryGlue
                try admitFootnote(note)
            }
            try ensurePage()
            let next = pages.count - 1
            let pagePrefix = currentCut()
            let first = remainingBoxes.first
            let horizontalOffset = left - previousLeft
            // A cut before topskip moves all the original vertical material,
            // including non-discardable leading space, to the following page.
            let offset = cut.boxes == 0 ? top - previousTop
                : first.map { firstBaseline(height: $0.height) - $0.baseline } ?? 0
            nativeColumnLines = remainingNativeLines.map { $0.offset(x: horizontalOffset, y: offset, page: next) }
            var nativePrefixDelta = recordsNativeColumnNodes ? customPrefix.count : 0
            if recordsNativeColumnNodes {
                var beforeFirstBox = cut.boxes > 0
                for node in remainingNativeNodes {
                    if beforeFirstBox, node.discardableAtPageTop { nativePrefixDelta -= 1; continue }
                    if case .line(let line) = node {
                        if beforeFirstBox {
                            nativeColumnNodes.append(.glue(nativeTopSkip(height: line.height)))
                            nativePrefixDelta += 1
                            beforeFirstBox = false
                        }
                        nativeColumnNodes.append(.line(line.offset(x: horizontalOffset, y: offset, page: next)))
                    } else if case .box(let material) = node {
                        if beforeFirstBox {
                            nativeColumnNodes.append(.glue(nativeTopSkip(height: material.box.height)))
                            nativePrefixDelta += 1
                            beforeFirstBox = false
                        }
                        nativeColumnNodes.append(node)
                    } else if case .inTextFloat(let box) = node {
                        if beforeFirstBox {
                            nativeColumnNodes.append(.glue(nativeTopSkip(height: box.height)))
                            nativePrefixDelta += 1
                            beforeFirstBox = false
                        }
                        nativeColumnNodes.append(node)
                    } else { nativeColumnNodes.append(node) }
                }
            }
            if let remainingOrder {
                pages[next].trackPaintOrder(forAnchorsOnly: remainingAnchorOnlyOrder)
                let ruleOffset = pages[next].rules.count - cut.rules
                let runOffset = pages[next].runs.count - cut.runs
                pages[next].paintOrder?.append(contentsOf: remainingOrder.map {
                    $0.rebased(runs: runOffset, rules: ruleOffset)
                })
            }
            pages[next].runs.append(contentsOf: remainingRuns.map { $0.offset(byX: horizontalOffset, y: offset) })
            // Whatsits before the first carried box precede the new topskip.
            // TeX discards intervening leading glue while retaining those nodes;
            // moving them relative to the old box baseline would retain that glue.
            let leadingRules = first.map { max(0, $0.start.rules - cut.rules) } ?? remainingRules.count
            var leadingVerticalIDs: Set<Int> = []
            for (position, rule) in remainingRules.enumerated() {
                if position < leadingRules, rule.positionedSpecialVerticalFlex != nil {
                    var placed = rule.offset(byX: horizontalOffset, y: top - firstBaselineOffset - rule.ySP)
                    placed.positionedSpecialVerticalFlex = PageFlex()
                    pages[next].rules.append(placed)
                } else if position < leadingRules, let id = rule.deferredIO, verticalIOFlex[id] != nil {
                    pages[next].rules.append(rule.offset(byX: horizontalOffset, y: top - firstBaselineOffset - rule.ySP))
                    verticalIOFlex[id] = PageFlex()
                    leadingVerticalIDs.insert(id)
                } else { pages[next].rules.append(rule.offset(byX: horizontalOffset, y: offset)) }
            }
            if cut.boxes > 0, let first {
                let newFirstFlex = try topFlex()
                let firstCarriedRule = pages[next].rules.count - remainingRules.count
                for position in min(leadingRules, remainingRules.count)..<remainingRules.count {
                    let index = firstCarriedRule + position
                    if let prefix = pages[next].rules[index].positionedSpecialVerticalFlex {
                        pages[next].rules[index].positionedSpecialVerticalFlex = prefix - first.cumulativeFlex + newFirstFlex
                    }
                }
                for rule in remainingRules {
                    if let id = rule.deferredIO, !leadingVerticalIDs.contains(id), let prefix = verticalIOFlex[id] {
                        verticalIOFlex[id] = prefix - first.cumulativeFlex + newFirstFlex
                    }
                }
            }
            pages[next].anchors.append(contentsOf: remainingAnchors.map { $0.offset(byX: horizontalOffset, y: offset) })
            pendingIO[next, default: []].append(contentsOf: remainingWrites)
            runningMarks[next, default: []].append(contentsOf: remainingMarks)
            if let first {
                let firstFlex = try cut.boxes == 0 ? first.cumulativeFlex : topFlex()
                for var box in remainingBoxes {
                    box.start = box.start.rebased(from: cut, adding: pagePrefix, nativePrefixDelta: nativePrefixDelta)
                    box.cumulativeFlex = box.cumulativeFlex - first.cumulativeFlex + firstFlex
                    box.baseline += offset
                    boxes.append(box)
                }
                hasBody = true
                previousLine = savedPrevious
                previousLine?.baseline += offset
                cursor = savedCursor + offset
                glueBreakAllowed = savedGlueBreak
                pendingVerticalWidth = savedVerticalWidth
                pendingOutputDepth = savedOutputDepth
                pendingBreakBeforeKern = savedBreakBeforeKern
                pendingVerticalFlex = savedVerticalFlex
                contributedSpacing = savedSpacing
                processedNativeSourceSpacing = savedProcessedNativeSourceSpacing
                // The fresh column reserved the whole note before its lines
                // were rebased. Measure its caller in the new frame before
                // replaying any breakpoints that include this insertion.
                if let note = carriedNotes.first, let original = note.splitAfterBox {
                    let position = original - cut.boxes
                    guard position > 0, position <= boxes.count, columnFootnotes.count == 1 else {
                        throw EngineDiagnostic(point: note.source, reason: "Missing line for a carried insertion")
                    }
                    let line = boxes[position - 1]
                    let used = total(at: line) + min(line.depth, activeMaxDepth)
                    let shrink = line.cumulativeFlex.shrink + note.skip.shrink.amountSP + pageShrinkAdjustment
                    let needsSplit = note.height + note.depth > 0 && used > pageGoal + shrink
                    if needsSplit, note.tentativeBreak != nil {
                        throw EngineDiagnostic(point: note.source, reason: "Footnote insertion requires splitting or deferral to another column")
                    }
                    columnFootnotes[0].splitAfterBox = needsSplit ? position : nil
                }
                var next: (point: PageBreakPoint, dimensions: StandardOutputDimensions)?
                for var candidate in remainingPoints {
                    candidate.cut = candidate.cut.rebased(from: cut, adding: pagePrefix, nativePrefixDelta: nativePrefixDelta)
                    let cost = remember(candidate)
                    // TeX contributes material after the chosen break back to
                    // the builder. A forced or overfull breakpoint can fire again
                    // before the next token (including a page counter read).
                    if next == nil, cost == PageBreakCost.awful || candidate.penalty <= -PageBreakCost.forbidden,
                       let bestCandidate {
                        next = (candidates[bestCandidate], outputDimensions(at: candidate))
                    }
                }
                return next
            }
            return nil
        }
    }

    private func runningText(_ mark: RunningHeadText, atRight right: Bool, font: BarenFontFace, size footerSize: Int64,
                             baseline y: Int64, role: String) throws -> [GlyphRun] {
        if let reason = mark.legacyDiagnostic { throw BarenError(reason) }
        var runs: [GlyphRun] = []
        let string = mark.text
        let fontMetrics = try textMetrics(for: font, at: footerSize)
        let tuned = try spacingParameters(for: font, at: footerSize)
        let stock = try fontProfile == .computerModern ? StockTextFace.select(font, at: footerSize) : nil
        let items = string.split(separator: " ", omittingEmptySubsequences: false)
        var words: [(text: String, advance: Int64, space: Int64)] = []
        var sf = 1000
        for (index, item) in items.enumerated() {
            let text = String(item)
            let advance = try stock?.shape(text, at: footerSize).width ?? text.utf8.reduce(Int64(0)) {
                $0 + (fontMetrics.width(of: $1, at: footerSize) ?? 0)
            }
            if stock != nil {
                for code in text.unicodeScalars {
                    let value: Int
                    switch code.value {
                    case 33, 44, 46, 58, 59, 63:
                        value = frenchRunningHeads ? 1000 : defaultSpaceFactorCode(code.value)
                    default:
                        value = spaceFactorCodes[code.value] ?? defaultSpaceFactorCode(code.value)
                    }
                    if value != 0 { sf = value > 1000 && sf < 1000 ? 1000 : value }
                }
            }
            let gap = (tuned?[2] ?? fontMetrics.interwordGlue(at: footerSize)?.space ?? 0)
                    + (sf >= 2000 && !mark.controlSpaces.contains(index) ? tuned?[7] ?? fontMetrics.extraSpace(at: footerSize) ?? 0 : 0)
            words.append((text, advance, gap))
        }
        let width: Int64
        if stock != nil {
            width = words.reduce(0) { $0 + $1.advance + $1.space } - (words.last?.space ?? 0)
        } else {
            width = try string.utf8.reduce(Int64(0)) { sum, slot in
                guard let advance = fontMetrics.width(of: slot, at: footerSize) else { throw BarenError("Missing running-head glyph") }
                return sum + advance
            }
        }
        var x = right ? left + textWidth - width : left
        for word in words {
            if !word.text.isEmpty {
                runs.append(GlyphRun(text: word.text, xSP: x, ySP: y, sizeSP: footerSize,
                    advanceSP: word.advance, role: role, link: nil, source: nil, fontFace: font == .regular ? nil : font,
                    glyphOffsetsSP: try glyphOffsets(word.text, at: footerSize, font: font)))
            }
            x += word.advance + word.space
        }
        return runs
    }

    private mutating func setOutputParameter(_ change: OutputParameterAssignment, global: Bool) throws {
        switch change {
        case .customRoutine(let point): customOutputAt = point
        case .verticalPageSize(let value):
            // Inner vertical lists are boxes, not independent TeX pages.
            if enclosingLayouts.isEmpty { verticalPageSize = value }
        case .columnHeight(let value):
            if enclosingLayouts.isEmpty { assignedColumnHeight = value }
        case .columnRoom(let value):
            if enclosingLayouts.isEmpty { roomBeforeReservations = value + topReserve + bottomReserve }
        case .synchronizeFloatQuotas:
            if enclosingLayouts.isEmpty { try prepareFloatColumn() }
        case let .floatDefaults(top, bottom, total, resetCurrent):
            if enclosingLayouts.isEmpty {
                nextLimits?.topCount = top
                nextLimits?.bottomCount = bottom
                nextLimits?.totalCount = total
                if resetCurrent {
                    columnLimits?.topCount = top
                    columnLimits?.bottomCount = bottom
                    columnLimits?.totalCount = total
                }
            }
        case .remainingFloatCount(let quota, let value):
            if enclosingLayouts.isEmpty {
                // Admission compares counts with cumulative limits. Preserve
                // already placed floats; only change additional capacity.
                let count = admittedFloatCount
                switch quota {
                case .top: columnLimits?.topCount = Int64(topFloats.count) + value
                case .bottom: columnLimits?.bottomCount = Int64(bottomFloats.count) + value
                case .total: columnLimits?.totalCount = Int64(count) + value
                }
            }
        case .currentPageGoal(let value):
            if enclosingLayouts.isEmpty, !boxes.isEmpty || !columnFootnotes.isEmpty { pageGoal = value }
        case let .currentPageShrink(value, includingContributions):
            if enclosingLayouts.isEmpty, !boxes.isEmpty || !columnFootnotes.isEmpty {
                if includingContributions { contributeSpacing() }
                pageShrinkAdjustment += value - currentPageShrink
            }
        case .holdingInserts(let value): holdingInserts = value
        case .marks(let value): texMarks = value
        case .detachedPendingMarks: detachPendingMarks()
        }
        if global {
            for index in enclosingLayouts.indices {
                try enclosingLayouts[index].setOutputParameter(change, global: true)
            }
        }
    }

    private mutating func advanceTeXMarks<S: Sequence>(_ marks: S) where S.Element == ColumnMark {
        texMarks.advance(marks.lazy.compactMap { if case .tex(let value) = $0 { return value }; return nil })
    }

    private mutating func startStandardOutput(at point: PageBreakPoint? = nil,
                                              dimensions: StandardOutputDimensions, penalty: Int64? = nil) throws {
        let value = penalty ?? point.map { $0.atGlue ? PageBreakCost.forbidden : $0.penalty } ?? -10_000
        if let beginStandardOutput {
            try beginStandardOutput(StandardOutputEntry(number: pageNumber, marks: texMarks,
                firstColumn: isFirstColumn, penalty: value, dimensions: dimensions,
                hasFloatingMaterial: hasFloatingMaterial,
                hasLiveColumnFields: columnWidth != nil && ((classHead ?? 0) < 0 || (effectiveOnceHead ?? 0) < 0)))
        } else {
            standardOutputTransitions.append(StandardOutputTransition(penalty: value, ships: false,
                writes: [], pageDimensions: dimensions))
        }
    }

    @discardableResult
    private mutating func finishStandardOutput(closeEntry: Bool = true,
                                               carriedInsertionRegister: Int? = nil) throws -> TeXGlue? {
        if let applyPhysicalOutput {
            if let skip = try applyPhysicalOutput(takeStandardOutputTransitions()) {
                pageGlues["topskip"] = skip
                try setDimension("topskip", skip.widthSP)
            }
        } else if standardOutputTransitions.contains(where: { $0.styleOverride?.resetsTopSkip == true }) {
            throw BarenError("A one-page top skip reset requires the live physical output builder")
        }
        if closeEntry { return try endStandardOutput?(carriedInsertionRegister) }
        return nil
    }

    func runningBoxContents(_ roots: [Int], allocated: Range<Int>,
                            materials: [Int: StoredHorizontalBox]) throws -> RunningBoxContents {
        var result = RunningBoxContents()
        var pending = roots
        while let id = pending.popLast() {
            // Earlier material is already present in the enclosing layout.
            guard allocated.contains(id), result.packed[id] == nil else { continue }
            guard let content = storedBoxes[id] else { throw BarenError("Missing running strut material") }
            result.packed[id] = content
            let raw = rawStoredBoxes[id]
            result.raw[id] = raw
            // lastbox can recover a packed child after an unhbox. Likewise
            // its original vbox list must remain usable by unvbox.
            for span in content.packedSpans.values { if let child = span.material { pending.append(child) } }
            if let raw {
                for span in raw.packedSpans.values { if let child = span.material { pending.append(child) } }
            }
            for node in materials[id]?.verticalList ?? [] {
                if case .box(let child) = node { pending.append(child.material) }
            }
        }
        return result
    }

    private mutating func installRunningBoxes(_ contents: RunningBoxContents) throws {
        for (id, box) in contents.packed {
            guard storedBoxes[id] == nil, rawStoredBoxes[id] == nil else {
                throw BarenError("Running box material identity already in use")
            }
            let raw = contents.raw[id]
            storedFragmentCount += box.fragments.count + (raw?.fragments.count ?? 0)
            guard storedFragmentCount <= 1_000_000 else { throw BarenError("Stored box material limit exceeded") }
            storedBoxes[id] = box
            rawStoredBoxes[id] = raw
        }
    }

    // Construct the measurement layout only on the live class-header path.
    @inline(never)
    private mutating func prepareClassHead(at index: Int, id: Int?, verso: Bool, marks: TeXMarkSnapshot) throws {
        if let packClassHead {
            packedRunningHeads[index] = try packClassHead(id, verso, pageNumber, textWidth, marks,
                (id ?? -1) < 0 ? nativeColumnMeasurementLayout() : nil)
        }
    }

    @inline(never)
    private mutating func composeRunningMaterial(at index: Int, writes: inout [Int], marks: [ColumnMark], outputMarks: TeXMarkSnapshot,
                                                 nativeColumnDimensions: (height: Int64, depth: Int64)?) throws {
        // The legacy text view is derived at its consumer. Recording it as
        // another mark would add a synthetic node to the native column and
        // make a real paired TeX mark appear to lack its token material.
        let headings: [RunningMark] = marks.compactMap {
            switch $0 {
            case .running(let value): return value
            case .tex(let value): return value.legacyRunningMark
            }
        }
        let firstRight = headings.first?.right ?? lastRunningMark.right
        for mark in headings { lastRunningMark = RunningMark(left: mark.left ?? lastRunningMark.left, right: mark.right) }
        let program = (onceStyle ?? pageStyle) == .headings ? (onceStyle == nil ? classHead : effectiveOnceHead) : nil
        // A replay has no live macro environment. Adopt exactly the stored
        // frame from the first pass, including any writes in field order.
        let replayPlain = packClassHead == nil && onceStyle == nil && pageStyle == .plain && packedRunningHeads[index] != nil
        if program != nil || hasChangedPlainFields || replayPlain {
            let verso = twoSided && pageNumber.isMultiple(of: 2)
            try prepareClassHead(at: index, id: program, verso: verso, marks: outputMarks)
            guard let running = packedRunningHeads[index] else { throw BarenError("Missing running head for shipped page") }
            var composed = BarenPage(widthSP: paperWidth, heightSP: paperHeight)
            if let ink = pageStyleInk { composed.appendColor(.pushRGB(ink)) }
            composed.appendContents(of: running.header, x: left, y: top - firstBaselineOffset - headSeparation)
            if pageStyleInk != nil { composed.appendColor(.pop) }
            composed.appendContents(of: pages[index], x: 0, y: 0)
            if let footer = running.footer {
                if let ink = pageStyleInk { composed.appendColor(.pushRGB(ink)) }
                let baseline = top - firstBaselineOffset + (nativeColumnDimensions?.height ?? textHeight)
                    + max(footSkip, (nativeColumnDimensions?.depth ?? 0) + running.footerHeight)
                composed.appendContents(of: footer, x: left, y: baseline)
                if pageStyleInk != nil { composed.appendColor(.pop) }
            }
            // The field lists were measured separately and the current
            // page is already packed. Both the live and replay layouts
            // must use these font dimensions from here on.
            if let boxes = running.globalBoxes { try installRunningBoxes(boxes) }
            for (font, changes) in running.spacingUpdates {
                for (number, value) in changes { setFontParameter(value, number: number, for: font) }
            }
            writes = running.headerWrites + writes + running.footerWrites
            pages[index] = composed
        } else if (onceStyle ?? pageStyle) == .headings {
            if let reason = onceStyle == nil ? unsupportedHead : onceHeadError ?? unsupportedHead { throw BarenError(reason) }
            let isVerso = twoSided && pageNumber.isMultiple(of: 2)
            guard let pageFormat else { throw BarenError("Custom page number in running head") }
            let folio = try pageFormat.label(pageNumber)
            let text = isVerso ? lastRunningMark.left ?? RunningHeadText() : firstRight
            var heads: [GlyphRun] = []
            let y = top - firstBaselineOffset - headSeparation
            let fields = [(RunningHeadText(text: folio), normalRunningFont, footerSize, !isVerso),
                          (text, slantedRunningFont, slantedRunningSize ?? footerSize, isVerso)]
            for (mark, font, size, right) in fields where !mark.isEmpty {
                heads += try runningText(mark, atRight: right, font: font, size: size, baseline: y, role: "header")
            }
            pages[index].prependRuns(heads.sorted { $0.xSP < $1.xSP }, ink: pageStyleInk)
        } else if (onceStyle ?? pageStyle) == .plain {
            if let ink = pageStyleInk { pages[index].appendColor(.pushRGB(ink)) }
            defer { if pageStyleInk != nil { pages[index].appendColor(.pop) } }
            if let reason = onceStyle == .plain ? oncePlainFolioError : plainFolioError { throw BarenError(reason) }
            let footerSize = (onceStyle == .plain ? oncePlainSize : plainSize) ?? self.footerSize
            let font = (onceStyle == .plain ? oncePlainRunningFont : plainRunningFont) ?? normalRunningFont
            guard let pageFormat else { throw BarenError("Custom page-number expansion in plain footer is unsupported") }
            let text = try pageFormat.label(pageNumber)
            if let prefix = onceStyle == .plain ? onceOuterFolioPrefix : outerFolioPrefix {
                let verso = twoSided && pageNumber.isMultiple(of: 2)
                let mark = verso ? lastRunningMark.left ?? RunningHeadText() : firstRight
                let folio = RunningHeadText(text: prefix + text)
                let metrics = try textMetrics(for: font, at: footerSize)
                let height = (mark.text + folio.text).utf8.compactMap { metrics.height(of: $0, at: footerSize) }.max() ?? 0
                let baseline = top - firstBaselineOffset + (nativeColumnDimensions?.height ?? textHeight)
                    + max(footSkip, (nativeColumnDimensions?.depth ?? 0) + height)
                let fields = verso ? [(folio, false), (mark, true)] : [(mark, false), (folio, true)]
                for (field, right) in fields where !field.isEmpty {
                    for run in try runningText(field, atRight: right, font: font, size: footerSize, baseline: baseline, role: "footer") {
                        pages[index].appendRun(run)
                    }
                }
            } else if !text.isEmpty {
                let width = try widthOf(text, at: footerSize, font: font)
                let folioMetrics = try textMetrics(for: font, at: footerSize)
                let height = text.utf8.compactMap { folioMetrics.height(of: $0, at: footerSize) }.max() ?? 0
                let run = GlyphRun(text: text, xSP: left + (textWidth - width + 1) / 2,
                    ySP: top - firstBaselineOffset + (nativeColumnDimensions?.height ?? textHeight)
                        + max(footSkip, (nativeColumnDimensions?.depth ?? 0) + height), sizeSP: footerSize,
                    advanceSP: width, role: "footer", link: nil, source: nil, fontFace: font == .regular ? nil : font,
                    glyphOffsetsSP: try glyphOffsets(text, at: footerSize, font: font))
                pages[index].appendRun(run)
            }
        }
    }

    @discardableResult
    private mutating func shipPage(at index: Int, breakPoint: PageBreakPoint? = nil,
                                  fullWidthFloatPage: Bool = false, dimensions: StandardOutputDimensions? = nil,
                                  outputStarted: Bool = false, floatOnly: Bool = false,
                                  nativeColumnDimensions: (height: Int64, depth: Int64)? = nil,
                                  resolvedMarks: TeXMarkSnapshot? = nil,
                                  carriedInsertionRegister: Int? = nil) throws -> TeXGlue? {
        // Native page/frame adapters do not yet expose all of their TeX
        // packaging operations. An observer must not see the previous line
        // or an unrelated explicit box as the result of standard output.
        observeBoxPacking?(.unavailable("standard column packaging"))
        // The triggering contribution can lie past the chosen cut. Capture
        // its page_total before packing or rebasing the carried lines.
        let observed = dimensions ?? outputDimensions()
        if let resolvedMarks { texMarks = resolvedMarks }
        else if breakPoint == nil { advanceTeXMarks(runningMarks[index] ?? []) }
        if let customOutputAt {
            throw EngineDiagnostic(point: customOutputAt, reason: "Custom TeX output routine is not supported at page output")
        }
        var outputCompleted = false
        defer { if !outputCompleted && !floatOnly { abortStandardOutput?() } }
        if !fullWidthFloatPage {
            // The standard output routine globally resets vsize to colroom.
            verticalPageSize = nil
        }
        if !floatOnly && !outputStarted { try startStandardOutput(at: breakPoint, dimensions: observed) }
        if hasBody, nativeColumnDimensions == nil, japaneseOutput {
            try placeMarginalFloats(at: index, breakPoint: breakPoint)
        }
        if placesFootnotes {
            guard var y = packedFootnoteTop else { throw BarenError("Missing footnote packing position") }
            pages[index].appendContents(of: packedSeparator.page, x: left, y: y)
            y += packedSeparator.height
            for note in columnFootnotes {
                y += note.height
                pendingIO[index, default: []].append(contentsOf: note.writes)
                pages[index].appendContents(of: note.page, x: left, y: y)
                y += note.depth
            }
        }
        if !floatOnly, nativeColumnDimensions == nil, let releaseStockFloatRegisters {
            let margins = (topFloats + bottomFloats).compactMap(\.placement.register)
            try releaseStockFloatRegisters(inTextRegisters + margins, inTextRegisters)
        }
        let placedQueues = floatQueueOccupancy
        if hasBody, nativeColumnDimensions == nil, !japaneseOutput {
            try placeMarginalFloats(at: index, breakPoint: breakPoint)
        }
        // Float-only columns use @makefcolumn, not @makecol. They retain
        // the surrounding output entry and do not reset maxdepth.
        if !floatOnly, nativeColumnDimensions == nil, let restoreStandardOutputMaximumDepth {
            try setDimension("maxdepth", restoreStandardOutputMaximumDepth(placedQueues))
        }
        columnFootnotes.removeAll(keepingCapacity: true)
        footnoteReserve = 0
        packedFootnoteTop = nil
        packedInsertionGlue = nil
        if var material = try takePageMaterial(at: index, fullWidthFloatPage: fullWidthFloatPage, floatOnly: floatOnly) {
            // The stock single column has zero depth. A changed colht sets
            // the height of its output box, independently of the frozen vsize.
            let stockHeight = !floatOnly && columnWidth == nil ? assignedColumnHeight : nil
            try composeRunningMaterial(at: index, writes: &material.writes, marks: material.marks, outputMarks: material.outputMarks,
                nativeColumnDimensions: nativeColumnDimensions ?? stockHeight.map { ($0, 0) })
            try recordPhysicalPage(at: index, writes: material.writes, outputMarks: material.outputMarks,
                                   observed: observed, fullWidthFloatPage: fullWidthFloatPage)
        }
        let carryGlue = try finishStandardOutput(closeEntry: !floatOnly,
                                                   carriedInsertionRegister: carriedInsertionRegister)
        outputCompleted = true
        return carryGlue
    }

    // A first column retains its own writes and marks. Only a complete
    // physical page is allowed to run the header and shipout steps.
    private mutating func takePageMaterial(at index: Int, fullWidthFloatPage: Bool, floatOnly: Bool) throws
        -> (writes: [Int], marks: [ColumnMark], outputMarks: TeXMarkSnapshot)? {
        var writes = pendingIO.removeValue(forKey: index) ?? []
        var marks = runningMarks.removeValue(forKey: index) ?? []
        var outputMarks = texMarks
        if let columnWidth, !fullWidthFloatPage {
            completedColumns += 1
            guard var first = firstColumn else {
                firstColumnHeadMarks = texMarks
                let containsFloats = floatOnly || hasFloatingMaterial
                firstColumn = (pages.removeLast(), writes, marks, containsFloats)
                resetColumnFloats()
                standardOutputTransitions.append(StandardOutputTransition(penalty: nil, ships: false, writes: [],
                    columnDimensions: outputColumnDimensions, floatQuotas: initialFloatQuotas))
                return nil
            }
            firstColumn = nil
            // LaTeX's @outputdblcol restores the first column's top/first
            // class-zero marks for @outputpage when splitfirstmark is not
            // empty. The intrinsic marks outside that output group still
            // belong to the second column; do not overwrite texMarks.
            let firstColumnMark = first.marks.compactMap { item -> TeXPageMark? in
                if case .tex(let mark) = item, mark.number == 0 { return mark }
                return nil
            }.first
            if let firstColumnMark, !firstColumnMark.tokens.isEmpty, let savedMarks = firstColumnHeadMarks {
                outputMarks.top[0] = savedMarks.top[0]
                outputMarks.first[0] = firstColumnMark.tokens
            }
            firstColumnHeadMarks = nil
            let gap = textWidth - 2 * columnWidth
            let headingHeight = (columnHeading?.height ?? 0) + spanningReserve
            if columnRule > 0, textHeight > headingHeight {
                first.page.trackPaintOrder()
                first.page.paintOrder?.append(PaintStep(kind: "rule", index: first.page.rules.count))
                first.page.rules.append(PageRule(xSP: left + columnWidth + max(0, gap - columnRule + 1) / 2,
                    ySP: top - firstBaselineOffset, widthSP: columnRule, heightSP: textHeight - headingHeight))
            }
            first.page.appendContents(of: pages[index], x: columnWidth + max(gap, columnRule), y: 0)
            writes = first.writes + writes
            marks = first.marks + marks
            if let heading = columnHeading {
                var page = BarenPage(widthSP: paperWidth, heightSP: paperHeight)
                page.appendContents(of: heading.page, x: left, y: top - firstBaselineOffset)
                page.appendContents(of: first.page, x: 0, y: heading.height)
                pages[index] = page
                writes = heading.writes + writes
                marks = heading.marks + marks
                columnHeading = nil
            } else if !spanningTop.isEmpty {
                let topMaterial = try spanningTopMaterial()
                var page = BarenPage(widthSP: paperWidth, heightSP: paperHeight)
                page.appendContents(of: topMaterial.page, x: left, y: top - firstBaselineOffset)
                page.appendContents(of: first.page, x: 0, y: topMaterial.bodyOffset)
                pages[index] = page
                writes = spanningTop.flatMap(\.writes) + writes
                spanningTop.removeAll(keepingCapacity: true)
                spanningReserve = 0
            } else {
                pages[index] = first.page
            }
        }
        return (writes, marks, outputMarks)
    }

    private mutating func recordPhysicalPage(at index: Int, writes: [Int], outputMarks: TeXMarkSnapshot,
                                             observed: StandardOutputDimensions, fullWidthFloatPage: Bool) throws {
        let locations = try pages[index].takeDeferredLocations()
        var occurrences: [Int: Int] = [:]
        let shipped = writes.map { id -> ShippedTeXOperation in
            let occurrence = occurrences[id, default: 0]
            occurrences[id] = occurrence + 1
            let position = locations[id].flatMap { $0.indices.contains(occurrence) ? $0[occurrence] : nil }
            return ShippedTeXOperation(id: id, page: pageNumber, marks: outputMarks,
                                       xSP: position?.x, ySP: position?.y)
        }
        let effectiveStyle = onceStyle ?? (packedRunningHeads[index] == nil ? pageStyle : .headings)
        let paragraphResetStyle: PageStyle?
        if effectiveStyle == .empty {
            paragraphResetStyle = .empty
        } else if effectiveStyle == .plain, pageFormat == .arabic,
                  (onceStyle == .plain ? oncePlainSize : plainSize) == nil,
                  (onceStyle == .plain ? oncePlainRunningFont : plainRunningFont) == nil,
                  (onceStyle == .plain ? onceOuterFolioPrefix : outerFolioPrefix) == nil,
                  (onceStyle == .plain ? oncePlainFolioError : plainFolioError) == nil {
            paragraphResetStyle = .plain
        } else { paragraphResetStyle = nil }
        let localFontHookStyle = pageStyleInk == nil ? paragraphResetStyle : nil
        let headOnly: StandardOutputTransition.HeadOnlyStyle?
        if onceStyle == nil && pageStyle == .headings {
            if let id = classHead { headOnly = id >= 0 ? .program(id) : nil }
            else { headOnly = .compact }
        } else { headOnly = nil }
        observeBoxPacking?(.unavailable("standard physical page packing"))
        standardOutputTransitions.append(StandardOutputTransition(penalty: nil, ships: true,
            writes: shipped,
            pageCounterStep: (number: pageNumber, marks: outputMarks, firstColumn: isFirstColumn),
            pageDimensions: observed, isFirstPhysicalPage: shippedPages == 0, physicalPageIndex: physicalShipoutCount,
            standardFontLocalHookStyle: localFontHookStyle,
            standardParagraphResetStyle: paragraphResetStyle,
            usesLiveEmptyFields: onceStyle == nil && pageStyle == .empty,
            headOnlyStyle: headOnly,
            runningFieldReset: effectiveStyle == .headings ? packedRunningHeads[index]?.fieldReset : nil,
            runningParagraphTarget: effectiveStyle == .headings ? packedRunningHeads[index]?.paragraphTarget : nil,
            styleOverride: effectiveOnceHead == nil ? onceStyleCommand : nil,
            overrideFolioSize: onceStyle == .plain && pageFormat == .arabic ? oncePlainSize : nil))
        guard pageNumber < 2_147_483_647 else { throw BarenError("Page counter overflow at shipout") }
        assignPageNumber(pageNumber + 1, localDepth: nil)
        onceStyle = nil
        onceStyleCommand = nil
        onceClassHead = nil
        onceOuterFolioPrefix = nil
        oncePlainSize = nil
        oncePlainRunningFont = nil
        oncePlainFolioError = nil
        // TeX consults driver registers at physical shipout, after both columns.
        pages[index].mediaWidthSP = pdfMedia.width
        pages[index].mediaHeightSP = pdfMedia.height
        shippedPages += 1
        // A direct double-width float page bypasses the ordinary @opcol
        // path. Its previously established top/bottom column limits survive.
        if !fullWidthFloatPage {
            reconsiderSpanningFloats = columnWidth != nil
            resetColumnFloats()
            standardOutputTransitions.append(StandardOutputTransition(penalty: nil, ships: false, writes: [],
                columnDimensions: outputColumnDimensions, floatQuotas: initialFloatQuotas))
        }
    }

    var pendingFloatReservations: Bool {
        enclosingLayouts.last?.pendingFloatReservations ?? (reconsiderFloats && (reconsiderSpanningFloats || !deferredFloats.isEmpty))
    }

    private var admittedFloatCount: Int {
        topFloats.count + bottomFloats.count + inTextKinds.count
    }

    private var initialFloatQuotas: FloatQuotas? {
        guard let limits = columnLimits else { return nil }
        return FloatQuotas(top: limits.topCount, bottom: limits.bottomCount, total: limits.totalCount)
    }

    // Only the registers actually decremented by a placement are globally
    // assigned. A forced (!) placement raises a spent quota to one first.
    private mutating func consumeFloatQuota(_ margin: FloatQuota? = nil) {
        guard var limits = columnLimits else { return }
        if margin == .top {
            limits.topCount = max(limits.topCount, Int64(topFloats.count))
            consumedFloatQuotas.top = limits.topCount - Int64(topFloats.count)
        }
        if margin == .bottom {
            limits.bottomCount = max(limits.bottomCount, Int64(bottomFloats.count))
            consumedFloatQuotas.bottom = limits.bottomCount - Int64(bottomFloats.count)
        }
        limits.totalCount = max(limits.totalCount, Int64(admittedFloatCount))
        consumedFloatQuotas.total = limits.totalCount - Int64(admittedFloatCount)
        columnLimits = limits
    }

    // LaTeX's @flsetnum lifts exactly zero, not a negative count. The
    // cumulative limit is raised upon actual admission, never on a probe.
    private func hasFloatSlot(_ used: Int, limit: Int64, forced: Bool) -> Bool {
        used < limit || (forced && used == limit)
    }

    private mutating func resetColumnFloats() {
        consumedFloatQuotas = FloatQuotas()
        assignedColumnHeight = nil
        roomBeforeReservations = nil
        columnLimits = columnWidth == nil ? nextLimits : nextLimits?.forColumn(height: bodyColumnHeight)
        topFloats.removeAll(keepingCapacity: true)
        bottomFloats.removeAll(keepingCapacity: true)
        resetInTextFloats()
        topReserve = 0
        bottomReserve = 0
        reconsiderFloats = true
    }

    private mutating func resetInTextFloats() {
        inTextKinds.removeAll(keepingCapacity: true)
        inTextRegisters.removeAll(keepingCapacity: true)
        inTextFloatHeight = 0
    }

    private mutating func ensurePage(preparingFloats: Bool = true) throws {
        if preparingFloats { try prepareFloatColumn() }
        try validate()
        guard needPage || pages.isEmpty else { return }
        if let margins = columnMargins { left = pageNumber.isMultiple(of: 2) ? margins.even : margins.odd }
        guard pages.count < 4096 else { throw BarenError("Page limit exceeded") }
        pages.append(BarenPage(widthSP: paperWidth, heightSP: paperHeight))
        let defaultGoal = min(bodyColumnHeight, paperHeight - (top - firstBaselineOffset))
        columnPackingGoal = defaultGoal - topReserve - bottomReserve - footnoteReserve
        pageGoal = verticalPageSize.map { $0 - footnoteReserve } ?? columnPackingGoal
        activeMaxDepth = maxDepth
        cursor = top
        previousLine = nil
        needPage = false
        hasBody = false
        if !header.isEmpty {
            let width = try widthOf(header, at: 9 * sp)
            let run = GlyphRun(text: header, xSP: left, ySP: min(18 * sp, top),
                               sizeSP: 9 * sp, advanceSP: width, role: "header", link: nil, source: nil, glyphOffsetsSP: try glyphOffsets(header, at: 9 * sp))
            pages[pages.count - 1].appendRun(run)
        }
        nativeFramePrefix = currentCut()
        // The output routine contributes a zero-height write after clearpage
        // (also used by onecolumn). Like a real deferred write it can precede
        // a legal break at topskip, even on a page with no visible text.
        if !pendingMarks.isEmpty || clearPageWritePending {
            for mark in pendingMarks {
                if let id = mark.deferredOperationID {
                    verticalIOFlex[id] = PageFlex()
                    placeMark(mark, at: left, y: top - firstBaselineOffset)
                } else if case .positionedSpecial = mark {
                    placeMark(mark, at: left, y: top - firstBaselineOffset)
                    pages[pages.count - 1].rules[pages[pages.count - 1].rules.count - 1].positionedSpecialVerticalFlex = PageFlex()
                } else if case .leadingDestination(_, let spacing) = mark {
                    // A starred leading skip has already inserted a zero-height
                    // rule and topskip before the destination.
                    placeMark(mark, at: left, y: top + (spacing ?? -firstBaselineOffset))
                    pages[pages.count - 1].rules[pages[pages.count - 1].rules.count - 1].positionedSpecialVerticalFlex = PageFlex()
                } else { placeMark(mark, at: left, y: top) }
            }
            pendingMarks.removeAll(keepingCapacity: true)
            clearPageWritePending = false
            if usesTopSkip && openFloat == nil && capturingColumnHeading == nil {
                let point = PageBreakPoint(cut: currentCut(), penalty: 0, atGlue: true)
                if remember(point) == PageBreakCost.awful {
                    // A negative vsize can force the legal breakpoint after
                    // leading whatsits, before the first visible box enters.
                    // Standard output resets vsize before that box resumes.
                    try ship(at: point)
                    try ensurePage(preparingFloats: preparingFloats)
                }
            }
        }
    }

    private func glyphOffsets(_ text: String, at size: Int64, font: BarenFontFace = .regular) throws -> [Int64]? {
        guard fontProfile == .bundled, text.utf8.count > 1 else { return nil }
        let cached = face.font == font && face.size == size ? face : faces[FaceKey(font: font, size: size)]
        let fallback = try cached == nil ? textMetrics(for: font, at: size) : nil
        var cursor: Int64 = 0
        var offsets: [Int64] = []
        offsets.reserveCapacity(text.utf8.count)
        for slot in text.utf8 {
            guard (32...126).contains(slot),
                  let width = cached?.glyphs[Int(slot) - 32]?.width ?? fallback?.width(of: slot, at: size) else {
                throw BarenError("Missing printable-ASCII glyph position")
            }
            offsets.append(cursor)
            cursor += width
        }
        return offsets
    }

    private func widthOf(_ text: String, at size: Int64, font: BarenFontFace = .regular, source: SourcePoint? = nil) throws -> Int64 {
        if fontProfile == .computerModern {
            return try StockTextFace.select(font, at: size).shape(text, at: size).width
        }
        var total: Int64 = 0
        for scalar in text.unicodeScalars {
            guard scalar.value >= 32, scalar.value <= 126,
                  let width = metrics.width(of: UInt8(scalar.value), at: size) else {
                let reason = "Glyph U+" + String(scalar.value, radix: 16, uppercase: true)
                    + " is outside the bundled printable ASCII font profile"
                if let source { throw EngineDiagnostic(point: source, reason: reason) }
                throw BarenError(reason)
            }
            total += width
        }
        return total
    }

    // Only settled output slots determine box dimensions. An OT1 ligature
    // can replace a tall punctuation mark with a shorter, descending glyph.
    private mutating func settleStockGlyphs(tailOnly: Bool = false) throws {
        guard fontProfile == .computerModern else { return }
        if !tailOnly { word.leaderPrefixExtents.removeAll() }
        // Execution boundaries can occur after every character. Only the tail
        // can still accept characters, so do not rescan all preceding fragments
        // at each boundary. Box/word finalization retains the complete pass.
        let start = tailOnly ? max(0, word.fragments.count - 1) : 0
        for i in start..<word.fragments.count where word.fragments[i].needsStockMeasurement {
            let fragment = word.fragments[i]
            let stock = try StockTextFace.select(fragment.font, at: fragment.size)
            let shaped = try stock.shape(fragment.text, at: fragment.size)
            // Incremental measurement leaves the last lig/kern program open.
            // Finalizing the run must include its right-boundary kern in both
            // the packed fragment and the containing box/paragraph width.
            let adjustment = shaped.width - fragment.width
            word.fragments[i].width = shaped.width
            word.width += adjustment
            for glyph in shaped.glyphs {
                word.height = max(word.height, stock.metrics.height(of: glyph.slot, at: fragment.size) ?? 0)
                word.depth = max(word.depth, stock.metrics.depth(of: glyph.slot, at: fragment.size) ?? 0)
            }
            word.fragments[i].needsStockMeasurement = false
        }
    }

    private mutating func finishWord() throws {
        if !word.fragments.isEmpty {
            try settleStockGlyphs()
            guard words.count < 8192 else { throw BarenError("Paragraph exceeds 8192 words") }
            words.append(word)
            word = Word()
        }
    }

    // Only words following real interword glue enter TeX's automatic
    // hyphenation pass. Explicit discretionary breaks remain independent.
    private mutating func insertDiscretionaries(usePatterns: Bool) throws {
        var resulting: [Word] = []
        func lower(_ byte: UInt8) -> Int {
            paragraphParameters.lowercaseCodes[Int(byte)] ?? EngineJob.defaultCaseCode(Int(byte), upper: false)
        }
        for unsplit in words {
            // Adjustments after a letter run do not suppress its hyphenation,
            // even when punctuation follows. They stay on the final piece's
            // line. Preserve a shaping boundary before that punctuation.
            var original = unsplit
            var trailingAdjustments: [Fragment] = []
            var separatesPunctuation = false
            if original.fragments.contains(where: { $0.verticalAdjustment != nil }) {
                let letters = original.fragments.flatMap { Array($0.text.utf8) }.prefix { lower($0) != 0 }.count
                var offset = 0
                var cutsLetters = false
                for fragment in original.fragments {
                    if fragment.verticalAdjustment != nil {
                        cutsLetters = cutsLetters || offset < letters
                        separatesPunctuation = separatesPunctuation || offset == letters
                    }
                    offset += fragment.text.utf8.count
                }
                if !cutsLetters {
                    trailingAdjustments = original.fragments.filter { $0.verticalAdjustment != nil }
                    original.fragments.removeAll { $0.verticalAdjustment != nil }
                }
            }
            // TeX stops collecting letters at an explicit kern or a change
            // of font instance. Later character nodes can still follow a
            // hyphenatable prefix. Keep them in their own fonts.
            var suffixAfterLetters = ArraySlice<Fragment>()
            if fontProfile == .computerModern, original.fragments.count > 1, trailingAdjustments.isEmpty,
               let head = original.fragments.first,
               let boundary = original.fragments.firstIndex(where: {
                   $0.explicitKern || $0.font != head.font || $0.size != head.size
               }), boundary > 0,
               original.fragments[boundary...].allSatisfy({ fragment in
                   fragment.explicitKern || (!fragment.text.isEmpty && fragment.encodedGlyph == nil
                       && fragment.text.utf8.allSatisfy { $0 < 128 })
               }) {
                suffixAfterLetters = original.fragments[boundary...]
                original.fragments.removeSubrange(boundary...)
            }
            guard (original.hasLeadingInterwordGlue || original.gapBefore > 0 || !original.additionalLeading.isEmpty),
                  original.hyphenAtBreak == nil, original.discretionary == nil,
                  original.breakPenalty == 0 || original.endsWithExplicitPenalty,
                  original.packedSpans.isEmpty,
                  let first = original.fragments.first, !first.text.isEmpty, !nonhyphenatingFonts.contains(first.font),
                  original.fragments.allSatisfy({ !$0.text.isEmpty && $0.font == first.font && $0.size == first.size
                      && $0.text.unicodeScalars.allSatisfy { $0.value < 128 } }),
                  original.fragments.reduce(0, { $0 + $1.text.utf8.count }) <= 128 else {
                resulting.append(unsplit)
                continue
            }
            let bytes = original.fragments.flatMap { Array($0.text.utf8) }
            // TeX stops collecting letters at the first nonletter. Further
            // character nodes in the same run do not invalidate that prefix.
            let alphabetic = bytes.prefix { lower($0) != 0 }
            let language = original.language
            guard let initial = alphabetic.first, alphabetic.count <= 63,
                  paragraphParameters.uppercaseHyphenation > 0 || lower(initial) == Int(initial) else {
                resulting.append(unsplit)
                continue
            }
            let name = String(String.UnicodeScalarView(alphabetic.compactMap { Unicode.Scalar(lower($0)) }))
            let positions: [Int]
            if let explicit = exceptions[language.id]?[name] {
                positions = explicit.filter { $0 >= language.leftMinimum && $0 + language.rightMinimum <= alphabetic.count }
            } else if usePatterns && (language.id == 0 || language.id == 1) && alphabetic.count >= language.leftMinimum + language.rightMinimum {
                let patterns = language.id == 1 ? TeXHyphenator.italian : TeXHyphenator.americanEnglish
                positions = patterns.positions(in: name, leftMinimum: language.leftMinimum, rightMinimum: language.rightMinimum)
            } else { positions = [] }
            var cuts = Set(positions)
            let stock = try fontProfile == .computerModern ? StockTextFace.select(first.font, at: first.size) : nil
            if let stock, !cuts.isEmpty,
               original.fragments.allSatisfy({ $0.link == first.link && $0.role == first.role
                   && $0.shiftedBaselineSP == first.shiftedBaselineSP }) {
                // Groups do not survive as TeX list nodes. On a hyphenating
                // pass their same-font letters are reconstructed together,
                // including ligatures that cross the former group boundary.
                let reconstructed = reconstitutedHyphenationWord(original, letters: alphabetic.count,
                                                                  separatesPunctuation: separatesPunctuation)
                var pieces = try stockDiscretionaries(reconstructed, bytes: bytes, positions: cuts.sorted(), face: stock)
                if !pieces.isEmpty {
                    pieces[pieces.count - 1].fragments += trailingAdjustments
                    if !suffixAfterLetters.isEmpty {
                        try appendHyphenationSuffix(suffixAfterLetters, to: &pieces[pieces.count - 1])
                    }
                }
                guard resulting.count + pieces.count <= 8192 else { throw BarenError("Paragraph exceeds 8192 breakpoints") }
                resulting.append(contentsOf: pieces)
                continue
            }
            guard suffixAfterLetters.isEmpty else { resulting.append(unsplit); continue }
            if let stock, !cuts.isEmpty {
                let text = String(decoding: bytes, as: UTF8.self)
                let full = try stock.shape(text, at: first.size).glyphs
                var boundary = 0
                var allowed = Set<Int>()
                for glyph in full {
                    boundary += glyph.text.utf8.count
                    if glyph.kernAfter == 0 { allowed.insert(boundary) }
                }
                cuts.formIntersection(allowed)
            }
            guard !cuts.isEmpty else { resulting.append(unsplit); continue }
            let key = FaceKey(font: first.font, size: first.size)
            let selected = try faces[key] ?? ScaledFace(textMetrics(for: first.font, at: first.size), size: first.size, font: first.font)
            guard let hyphen = selected.glyphs[45 - 32] else { throw BarenError("Missing discretionary hyphen") }
            var piece = Word(additionalLeading: original.additionalLeading, gapBefore: original.gapBefore, gapStretch: original.gapStretch, gapShrink: original.gapShrink)
            var offset = 0
            for fragment in original.fragments {
                var slice = fragment
                slice.text = ""; slice.width = 0; slice.stockTail = nil
                for byte in fragment.text.utf8 {
                    guard (32...126).contains(byte), let glyph = selected.glyphs[Int(byte) - 32] else {
                        throw BarenError("Unsupported glyph in a hyphenation exception")
                    }
                    slice.text.unicodeScalars.append(Unicode.Scalar(byte))
                    let advance = try stock?.measure(String(Unicode.Scalar(byte)), at: first.size, tail: &slice.stockTail) ?? glyph.width
                    slice.width += advance
                    piece.width += advance
                    piece.height = max(piece.height, glyph.height)
                    piece.depth = max(piece.depth, glyph.depth)
                    offset += 1
                    if cuts.contains(offset) {
                        piece.fragments.append(slice)
                        piece.hyphenAtBreak = Fragment(role: fragment.role, font: fragment.font, text: "-", source: fragment.source,
                                                       link: fragment.link, size: fragment.size, width: hyphen.width)
                        piece.isAutomaticHyphen = true
                        resulting.append(piece)
                        guard resulting.count < 8192 else { throw BarenError("Paragraph exceeds 8192 breakpoints") }
                        piece = Word()
                        slice.text = ""; slice.width = 0; slice.stockTail = nil
                    }
                }
                if !slice.text.isEmpty {
                    if let stock, let tail = slice.stockTail {
                        let kern = try stock.rightBoundaryKern(after: tail.slot, at: first.size)
                        slice.width += kern
                        piece.width += kern
                    }
                    piece.fragments.append(slice)
                }
            }
            piece.fragments += trailingAdjustments
            piece.retainTrailingBreak(from: original, isFinalPiece: true)
            resulting.append(piece)
        }
        guard resulting.count <= 8192 else { throw BarenError("Paragraph exceeds 8192 breakpoints") }
        words = resulting
    }

    // This suffix is present in both the broken and unbroken alternatives,
    // always on the last piece. Its width cancels in the suffix correction.
    private func appendHyphenationSuffix(_ suffix: ArraySlice<Fragment>, to piece: inout Word) throws {
        for fragment in suffix {
            piece.fragments.append(fragment)
            piece.width += fragment.width
            if let width = piece.prefixWidth { piece.prefixWidth = width + fragment.width }
            guard !fragment.text.isEmpty else { continue }
            let face = try StockTextFace.select(fragment.font, at: fragment.size)
            for glyph in try face.shape(fragment.text, at: fragment.size).glyphs {
                let height = face.metrics.height(of: glyph.slot, at: fragment.size) ?? 0
                let depth = face.metrics.depth(of: glyph.slot, at: fragment.size) ?? 0
                piece.height = max(piece.height, height - fragment.shiftedBaselineSP)
                piece.depth = max(piece.depth, depth + fragment.shiftedBaselineSP)
            }
        }
    }

    private func reconstitutedHyphenationWord(_ original: Word, letters: Int,
                                            separatesPunctuation: Bool = false) -> Word {
        guard original.fragments.count > 1 else { return original }
        var result = original
        var joined = original.fragments[0]
        joined.text = ""
        joined.origins = []
        joined.stockTail = nil
        joined.needsStockMeasurement = false
        var offset = 0
        var count = 0
        for fragment in original.fragments {
            // TeX also uses the following glyph as right-hand lig/kern
            // context. If the letters end exactly at a group boundary,
            // retain the next original run with them (e.g. staff{'}).
            // Stop before any later punctuation boundary so ' {} ' never
            // becomes a double-quote ligature as a side effect.
            guard offset <= letters else { break }
            if separatesPunctuation, count > 0, offset == letters { break }
            if offset > 0 { joined.origins.append((offset: offset, point: fragment.source)) }
            joined.origins += fragment.origins.map { (offset: offset + $0.offset, point: $0.point) }
            joined.text += fragment.text
            offset += fragment.text.utf8.count
            count += 1
        }
        // Keep later punctuation boundaries outside the right-hand context:
        // efficient'{}' still contains two separate quotation glyphs.
        result.fragments = [joined] + original.fragments.dropFirst(count)
        return result
    }

    /// The unbroken spelling, the spelling before a hyphen, and the spelling
    /// starting on the next line can have different physical glyphs. Use the
    /// TFM to measure each alternative, including two cuts within one word.
    private func stockDiscretionaries(_ original: Word, bytes: [UInt8], positions: [Int],
                                      face: StockTextFace) throws -> [Word] {
        let source = original.fragments[0]
        let stops = [0] + positions + [bytes.count]
        func fragments(_ a: Int, _ b: Int, hyphen: Bool = false) throws -> [Fragment] {
            var result: [Fragment] = []
            var offset = 0
            for originalFragment in original.fragments {
                let text = Array(originalFragment.text.utf8)
                let start = max(stops[a] - offset, 0)
                let end = min(stops[b] - offset, text.count)
                if start < end {
                    var part = originalFragment
                    part.text = String(decoding: text[start..<end], as: UTF8.self)
                    part.source = originalFragment.origin(at: start)
                    part.origins = originalFragment.origins.filter { start < $0.offset && $0.offset < end }
                        .map { (offset: $0.offset - start, point: $0.point) }
                    part.stockTail = nil
                    part.needsStockMeasurement = false
                    result.append(part)
                }
                offset += text.count
            }
            if hyphen, !result.isEmpty { result[result.count - 1].text += "-" }
            for index in result.indices {
                // Preserve suffix boundaries and their TFM boundary kerns.
                result[index].width = try face.shape(result[index].text, at: source.size).width
            }
            return result
        }
        func width(_ a: Int, _ b: Int, hyphen: Bool = false) throws -> Int64 {
            // Ordinary words and reconstructed letter runs share the common
            // one-fragment path. Avoid allocating source maps for every width
            // candidate in the paragraph breaker's quadratic alternatives.
            if original.fragments.count == 1 {
                var text = String(decoding: bytes[stops[a]..<stops[b]], as: UTF8.self)
                if hyphen { text += "-" }
                return try face.shape(text, at: source.size).width
            }
            return try fragments(a, b, hyphen: hyphen).reduce(0) { $0 + $1.width }
        }
        let prefix = try stops.indices.map { try width(0, $0) }
        let last = stops.count-1
        let before = try stops.indices.map { i in
            try i > 0 && i < last ? width(0, i, hyphen: true) - prefix[i] : 0
        }
        var pieces: [Word] = []
        for i in 0..<last {
            var part = i == 0 ? original : Word()
            part.retainTrailingBreak(from: original, isFinalPiece: i + 1 == last)
            part.fragments = try fragments(i, i+1)
            part.width = part.fragments.reduce(0) { $0 + $1.width }
            part.prefixWidth = prefix[i+1]-prefix[i]
            if i > 0 {
                let suffix = try width(i, last) - (prefix[last]-prefix[i])
                var interior: [Int64] = []
                for e in (i+1)..<last {
                    interior.append(try width(i, e, hyphen: true) - (prefix[e]-prefix[i]) - before[e])
                }
                if suffix != 0 || interior.contains(where: { $0 != 0 }) {
                    part.discretionaryStart = DiscretionaryStartWidths(suffixCorrectionSP: suffix, interiorCorrectionsSP: interior)
                }
            }
            let shaped = try part.fragments.flatMap { try face.shape($0.text, at: source.size).glyphs }
            part.height = shaped.compactMap { face.metrics.height(of: $0.slot, at: source.size) }.max() ?? 0
            part.depth = shaped.compactMap { face.metrics.depth(of: $0.slot, at: source.size) }.max() ?? 0
            if i+1 < last {
                var hyphen = part.fragments.last!
                hyphen.text = "-"
                hyphen.width = try face.shape("-", at: source.size).width
                part.hyphenAtBreak = hyphen
                part.hyphenAdjustment = before[i+1]
                part.isAutomaticHyphen = true
            }
            pieces.append(part)
        }
        return pieces
    }

    private mutating func beginTextTabular(_ format: TextTabularFormat, at point: SourcePoint) throws {
        guard tabular == nil else { throw EngineDiagnostic(point: point, reason: "Nested tabular is unsupported") }
        if !horizontalMode { try consume(.leaveVerticalMode(point)) }
        try consume(.beginHorizontalBox(.natural, leader: false, point))
        tabular = TextTabular(format, at: point)
        ignoreFollowingSpaces = true
    }

    private mutating func captureTabularCell(at point: SourcePoint) throws {
        guard tabular != nil else { throw EngineDiagnostic(point: point, reason: "Cell break outside a tabular") }
        try settleStockGlyphs()
        // \unskip removes the template's initial 1sp glue in an empty
        // entry. If the user supplied trailing glue, it removes that instead.
        let leadingSkip: Int64 = word.fragments.isEmpty ? 0 : 1
        if let trailing = word.fragments.last, trailing.flexGlue != nil {
            try consume(.removeLastGlue(point))
        }
        if japaneseParagraphSettingsWereUsed { try prepareJapaneseBox(japaneseParagraphSettings) }
        try tabular!.addCell(TextTableCell(fragments: word.fragments, width: word.width + leadingSkip,
                                           height: word.height, depth: word.depth, leadingSkipSP: leadingSkip))
        word = Word()
        spaceFactor = 1000
        lastHorizontalGlue = nil
        nextTextStartsFragment = true
        ignoreFollowingSpaces = true
    }

    private mutating func recordPackedSpan(from start: Int, height: Int64, depth: Int64, raw: Word? = nil, material: Int? = nil,
                                          boxHeight: Int64? = nil, boxDepth: Int64? = nil, shift: Int64 = 0,
                                          runningRules: [Int: (height: Int64?, depth: Int64?)] = [:],
                                          isDiscretionaryReplacement: Bool = false) {
        let count = word.fragments.count - start
        if count > 0 { word.packedSpans[start] = PackedSpan(count: count, height: height, depth: depth, raw: raw, material: material,
                                                        boxHeight: boxHeight, boxDepth: boxDepth, shift: shift, runningRules: runningRules,
                                                        isDiscretionaryReplacement: isDiscretionaryReplacement) }
        if count > 0 { word.boxNestingDepth = max(word.boxNestingDepth, (raw?.boxNestingDepth ?? 0) + 1) }
    }

    // Detach one terminal box node, preserving both its packed appearance and
    // the original list used by a later unbox. Never search past glue or kerns.
    private mutating func takeLastHorizontalBox(_ id: Int, at point: SourcePoint) throws {
        lastTakenHorizontalBox = nil
        guard horizontalMode else { throw EngineDiagnostic(point: point, reason: "Removing the last box in vertical mode is unsupported") }
        try settleStockGlyphs()
        guard let last = word.fragments.last else { return }
        let candidate = word.packedSpans.filter { $0.key + $0.value.count == word.fragments.count }.min { $0.key < $1.key }
        let start: Int, raw: Word?, material: Int?
        var content = Word()
        if let (index, span) = candidate {
            guard !span.isDiscretionaryReplacement else { return }
            start = index
            raw = span.raw
            material = span.material
            content.fragments = Array(word.fragments[start...])
            if span.shift != 0 {
                for index in content.fragments.indices { content.fragments[index].shiftedBaselineSP -= span.shift }
            }
            content.width = content.fragments.reduce(0) { $0 + $1.width }
            content.height = span.boxHeight ?? span.height
            content.depth = span.boxDepth ?? span.depth
            for (offset, spec) in span.runningRules where content.fragments.indices.contains(offset) {
                content.fragments[offset].verticalRule = spec
                content.fragments[offset].formula = nil
            }
            content.packedSpans[0] = PackedSpan(count: content.fragments.count, height: content.height, depth: content.depth,
                                               raw: raw, material: material, boxHeight: nil, boxDepth: nil, shift: 0,
                                               runningRules: span.runningRules)
        } else if last.paragraphIndent {
            start = word.fragments.count - 1
            raw = Word()
            material = nil
            content.fragments = [last]
            content.width = last.width
        } else { return }
        storedFragmentCount += content.fragments.count + (raw?.fragments.count ?? 0)
        guard storedFragmentCount <= 1_000_000 else { throw EngineDiagnostic(point: point, reason: "Stored box material limit exceeded") }
        storedBoxes[id] = content
        rawStoredBoxes[id] = raw
        let writes = content.fragments.flatMap(\.deferredOperationIDs)
        lastTakenHorizontalBox = (StoredHorizontalBox(id: id, material: id, writes: writes,
                                                       rawWrites: raw?.fragments.flatMap(\.storedOperationIDs) ?? [], width: content.width,
                                                       height: content.height, depth: content.depth), material)
        word.fragments.removeSubrange(start...)
        word.packedSpans = word.packedSpans.filter { $0.key < start }
        word.leaderPrefixExtents = word.leaderPrefixExtents.filter { $0.key < start }
        word.width -= content.width
        try recomputeHorizontalExtents()
        nextTextStartsFragment = true
        lastHorizontalGlue = word.trailingGlue
    }

    private mutating func recomputeHorizontalExtents() throws {
        word.leaderPrefixExtents.removeAll()
        word.height = 0
        word.depth = 0
        word.boxNestingDepth = 0
        var index = 0
        while index < word.fragments.count {
            if let span = word.packedSpans[index] {
                word.height = max(word.height, span.height)
                word.depth = max(word.depth, span.depth)
                word.boxNestingDepth = max(word.boxNestingDepth, (span.raw?.boxNestingDepth ?? 0) + 1)
                index += span.count
                continue
            }
            let fragment = word.fragments[index]
            var height: Int64 = 0, depth: Int64 = 0
            if let glyph = fragment.encodedGlyph { height = glyph.height; depth = glyph.depth }
            else if let japanese = fragment.japanese {
                let metric = try japanese.font.metrics().dimensions(of: japanese.font.metricCode(japanese.code), at: japanese.font.sizeSP)
                height = metric.heightSP; depth = metric.depthSP
            } else if let leader = fragment.leader { height = leader.height; depth = leader.depth }
            else if let box = fragment.formula?.box { height = box.ascentSP; depth = box.descentSP }
            else if let rule = fragment.verticalRule { height = rule.height ?? 0; depth = rule.depth ?? 0 }
            else if !fragment.text.isEmpty {
                let tfm = try textMetrics(for: fragment.font, at: fragment.size)
                let slots = try fontProfile == .computerModern
                    ? StockTextFace.select(fragment.font, at: fragment.size).shape(fragment.text, at: fragment.size).glyphs.map(\.slot)
                    : Array(fragment.text.utf8)
                for slot in slots {
                    height = max(height, tfm.height(of: slot, at: fragment.size) ?? 0)
                    depth = max(depth, tfm.depth(of: slot, at: fragment.size) ?? 0)
                }
            }
            word.height = max(word.height, height - fragment.shiftedBaselineSP)
            word.depth = max(word.depth, depth + fragment.shiftedBaselineSP)
            index += 1
        }
    }

    private mutating func unpackHorizontalBox(_ id: Int, writes: [Int: Int], at point: SourcePoint) throws {
        guard let content = rawStoredBoxes[id] else {
            if id == -1 { return }
            throw EngineDiagnostic(point: point, reason: "Missing unpacked horizontal box material")
        }
        guard content.fragments.count <= 1_000_000 - word.fragments.count else {
            throw EngineDiagnostic(point: point, reason: "Horizontal box material limit exceeded")
        }
        if !horizontalMode { try consume(.leaveVerticalMode(point)) }
        if horizontalBoxes.isEmpty {
            // The line breaker must be able to break and stretch at the original
            // glue nodes even when the source hbox had a specified final width.
            var index = 0
            while index < content.fragments.count {
                if let span = content.packedSpans[index] {
                    let first = word.fragments.count
                    for var part in content.fragments[index ..< index + span.count] {
                        part.remapDeferredOperations(writes)
                        word.fragments.append(part)
                        word.width += part.width
                    }
                    recordPackedSpan(from: first, height: span.height, depth: span.depth, raw: span.raw?.remappingWrites(writes), material: span.material,
                                     boxHeight: span.boxHeight, boxDepth: span.boxDepth, shift: span.shift, runningRules: span.runningRules,
                                     isDiscretionaryReplacement: span.isDiscretionaryReplacement)
                    word.height = max(word.height, span.height)
                    word.depth = max(word.depth, span.depth)
                    lastHorizontalGlue = nil
                    index += span.count
                    continue
                }
                var fragment = content.fragments[index]
                index += 1
                fragment.remapDeferredOperations(writes)
                if let penalty = fragment.horizontalPenalty {
                    // Unboxing exposes the original node to the paragraph;
                    // forced and permitted breaks must re-enter its breaker.
                    try consume(.penalty(penalty, fragment.source))
                    continue
                }
                if fragment.flexGlue != nil, fragment.verticalRule != nil {
                    throw EngineDiagnostic(point: point, reason: "Unpacking rule leaders into a paragraph is unsupported")
                }
                if let glue = fragment.flexGlue, fragment.leader == nil {
                    try appendHorizontalGlue(glue, at: fragment.source)
                    lastHorizontalGlue = glue
                    continue
                }
                if let leader = fragment.leader {
                    word.leaderPrefixExtents[word.fragments.count] = (word.height, word.depth)
                    word.fragments.append(fragment)
                    word.width += fragment.width
                    word.height = max(word.height, leader.height - fragment.shiftedBaselineSP)
                    word.depth = max(word.depth, leader.depth + fragment.shiftedBaselineSP)
                    lastHorizontalGlue = fragment.flexGlue
                    continue
                }
                guard fragment.japanese == nil, !fragment.endsJapaneseBox else {
                    throw EngineDiagnostic(point: point, reason: "Unpacking Japanese material into a paragraph is unsupported")
                }
                var height: Int64 = 0, depth: Int64 = 0
                if let glyph = fragment.encodedGlyph { height = glyph.height; depth = glyph.depth }
                else if let box = fragment.formula?.box { height = box.ascentSP; depth = box.descentSP }
                else if let rule = fragment.verticalRule { height = rule.height ?? 0; depth = rule.depth ?? 0 }
                else if !fragment.text.isEmpty {
                    let tfm = try textMetrics(for: fragment.font, at: fragment.size)
                    let slots = try fontProfile == .computerModern
                        ? StockTextFace.select(fragment.font, at: fragment.size).shape(fragment.text, at: fragment.size).glyphs.map(\.slot)
                        : Array(fragment.text.utf8)
                    for slot in slots {
                        height = max(height, tfm.height(of: slot, at: fragment.size) ?? 0)
                        depth = max(depth, tfm.depth(of: slot, at: fragment.size) ?? 0)
                    }
                }
                word.fragments.append(fragment)
                word.width += fragment.width
                word.height = max(word.height, height - fragment.shiftedBaselineSP)
                word.depth = max(word.depth, depth + fragment.shiftedBaselineSP)
                lastHorizontalGlue = nil
            }
        } else {
            let first = word.fragments.count
            for (start, span) in content.packedSpans { word.packedSpans[first + start] = span.remappingWrites(writes) }
            word.boxNestingDepth = max(word.boxNestingDepth, content.boxNestingDepth)
            for (index, original) in content.fragments.enumerated() {
                var fragment = original
                fragment.remapDeferredOperations(writes)
                // Unboxing splices an already processed list. Only glyphs
                // outside that list can start a new JFM boundary program.
                if fragment.japanese != nil {
                    if index == 0 || content.fragments[index - 1].japaneseSpacingAdjustment {
                        fragment.suppressesLeadingJFM = true
                    }
                    if index == content.fragments.count - 1 && !fragment.endsJapaneseBox {
                        fragment.suppressesTrailingJFM = true
                    }
                }
                word.fragments.append(fragment)
            }
            word.width += content.width
            word.height = max(word.height, content.height)
            word.depth = max(word.depth, content.depth)
            lastHorizontalGlue = word.packedSpans.contains(where: { $0.key + $0.value.count == word.fragments.count })
                ? nil : word.trailingGlue
        }
        nextTextStartsFragment = true
        ignoreFollowingSpaces = false
    }

    private mutating func endBoxMeasurement(storeAs id: Int?) throws {
        guard let open = horizontalBoxes.popLast(), let old = open.measurement else {
            throw BarenError("Unbalanced horizontal box measurement")
        }
        measuredBoxDepth -= 1
        try settleStockGlyphs()
        measuredDiscretionaryNodes = open.isDiscretionaryList ? try countDiscretionaryNodes(in: word, open: open) : nil
        measuredBox = (word.width, word.height, word.depth)
        if let id {
            storedFragmentCount += word.fragments.count
            guard storedFragmentCount <= 1_000_000 else { throw EngineDiagnostic(point: open.source, reason: "Stored box material limit exceeded") }
            if word.sealsJapaneseBox, !word.fragments.isEmpty {
                word.fragments[0].packedJapaneseLength = word.fragments.count
                word.fragments[word.fragments.count - 1].packedJapaneseTailLength = word.fragments.count
            }
            if let raw = open.rawBox {
                storedFragmentCount += raw.fragments.count
                guard storedFragmentCount <= 1_000_000 else { throw EngineDiagnostic(point: open.source, reason: "Stored box material limit exceeded") }
                rawStoredBoxes[id] = raw
            }
            storedBoxes[id] = word
            measuredWrites = word.fragments.flatMap(\.deferredOperationIDs)
            measuredRawWrites = open.rawBox?.fragments.flatMap(\.storedOperationIDs) ?? []
        }
        word = open.outerWord
        horizontalMode = open.wasHorizontal
        spaceFactor = old.spaceFactor
        ignoreFollowingSpaces = old.ignoresSpaces
        lastHorizontalGlue = old.lastGlue
    }

    // Flattened hbox fragments remain one TeX node in a replacement list.
    private mutating func recordPackedDiscretionaryNode(from start: Int) {
        guard horizontalBoxes.last?.isDiscretionaryList == true else { return }
        horizontalBoxes[horizontalBoxes.count - 1].packedNodes[start] = word.fragments.count
    }

    private func countDiscretionaryNodes(in list: Word, open: OpenHorizontalBox) throws -> Int {
        var count = 0, i = 0
        var needsInitialDisplacement = open.countsUpTeXNodes
        while i < list.fragments.count {
            if let end = open.packedNodes[i] {
                count += 1
                i = end
                continue
            }
            let part = list.fragments[i]
            guard part.flexGlue == nil && part.mark == nil && part.leader == nil else {
                throw EngineDiagnostic(point: open.source, reason: "Improper discretionary list")
            }
            if needsInitialDisplacement, !part.text.isEmpty || part.encodedGlyph != nil || part.japanese != nil {
                count += 1
                needsInitialDisplacement = false
            }
            if part.text.isEmpty || part.encodedGlyph != nil || part.japanese != nil {
                count += open.countsUpTeXNodes && part.japanese != nil ? 2 : 1
            } else if fontProfile == .computerModern {
                let stock = try StockTextFace.select(part.font, at: part.size)
                let glyphs = try stock.shape(part.text, at: part.size).glyphs
                count += glyphs.reduce(0) { $0 + ($1.kernAfter == 0 ? 1 : 2) }
            } else { count += part.text.utf8.count }
            i += 1
        }
        return count
    }

    func verticalLeaderWeight(_ box: StoredHorizontalBox, at source: SourcePoint) throws -> Int {
        guard let word = storedBoxes[box.material]
            ?? (StoredHorizontalBox.isCompactStrutMaterial(box.material) ? Word() : nil) else {
            throw EngineDiagnostic(point: source, reason: "Missing vertical leader box")
        }
        guard box.trailingAdjustments.isEmpty else {
            throw EngineDiagnostic(point: source, reason: "An adjustment in vertical leaders is unsupported")
        }
        var weight = 1
        for fragment in word.fragments {
            switch fragment.mark {
            case nil, .write, .savePosition, .dviPaper, .documentView: break
            default: throw EngineDiagnostic(point: source, reason: "A mark or anchor in vertical leaders is unsupported")
            }
            guard fragment.link == nil, fragment.formula?.box.destinations.isEmpty != false,
                  fragment.formula?.box.rules.contains(where: {
                      $0.rotationAnchorID != nil || $0.dviEmptySpecial != nil || $0.dviHyperref != nil
                  }) != true else {
                throw EngineDiagnostic(point: source, reason: "A link, special or destination in vertical leaders is unsupported")
            }
            if let formula = fragment.formula {
                weight += max(1, formula.box.runs.count + formula.box.rules.count)
            } else { weight += max(1, fragment.text.utf8.count) }
        }
        return weight
    }

    func nativeColumnDestinations(in box: StoredHorizontalBox) throws -> [String] {
        guard let word = storedBoxes[box.material] else {
            if StoredHorizontalBox.isCompactStrutMaterial(box.material) { return [] }
            throw BarenError("Missing packed material for native column destinations")
        }
        return word.fragments.flatMap { fragment -> [String] in
            if case .anchor(let name) = fragment.mark { return [name] }
            return fragment.formula?.box.destinationIDs ?? []
        }
    }

    func storedBoxPage(_ stored: StoredHorizontalBox, role: String, allowNavigation: Bool = false,
                       destinationsAtWrites: [Int: String] = [:], mathCapture: Bool = false,
                       verticalOffsets: [Int: Int64] = [:]) throws -> BarenPage {
        guard let word = storedBoxes[stored.material]
            ?? (StoredHorizontalBox.isCompactStrutMaterial(stored.material) ? Word() : nil) else {
            throw BarenError("Missing packed math material")
        }
        var output = self
        output.cursor = stored.contentOffset
        output.packingLine = nil
        output.pages = [BarenPage(widthSP: 0, heightSP: 0)]
        var x: Int64 = 0
        let allowAnchors = role == "footnote" || allowNavigation || mathCapture
        var movement: Int64 = 0
        for (index, element) in word.fragments.enumerated() {
            if !verticalOffsets.isEmpty, let offset = verticalOffsets[index] { movement = offset }
            var fragment = element
            fragment.shiftedBaselineSP += movement
            if let spec = word.runningWidths[index] { fragment.resolveRunningWidth(stored.width, spec) }
            fragment.recoverMathDestinations(destinationsAtWrites)
            if !allowAnchors, fragment.formula?.box.destinations.isEmpty == false {
                throw BarenError("A math destination in this packed output field is unsupported")
            }
            fragment.resolveRule(height: stored.height, depth: stored.depth)
            if case .write(let id) = fragment.mark, let name = destinationsAtWrites[id] {
                output.placeMark(.anchor(name), at: x, y: output.cursor + fragment.shiftedBaselineSP)
            }
            switch fragment.mark {
            case .positionedSpecial, .color, .pgf, .dviPaper, .documentView, .write, .savePosition:
                try output.drawFragment(fragment, at: x, role: role)
                continue
            default: break
            }
            if role == "footnote", fragment.mark?.deferredOperationID != nil { continue }
            if allowAnchors, case .anchor = fragment.mark {
                try output.drawFragment(fragment, at: x, role: role)
                continue
            }
            guard fragment.mark == nil, role == "footnote" || allowNavigation || fragment.link == nil else {
                throw BarenError("A link, mark or write inside a math box is unsupported")
            }
            try output.drawFragment(fragment, at: x, role: role)
            x += fragment.width
        }
        var page = output.pages[0]
        if fontProfile == .computerModern {
            var budget = 32768
            page = try expandStockText(in: page, budget: &budget)
        }
        return page
    }

    func mathBox(_ stored: StoredHorizontalBox) throws -> MathBox {
        let page = try storedBoxPage(stored, role: "body", mathCapture: true)
        var box = MathBox(widthSP: stored.width, ascentSP: stored.height, descentSP: stored.depth)
        box.runs = page.runs.map {
            MathRun(text: $0.text, xSP: $0.xSP, ySP: $0.ySP, sizeSP: $0.sizeSP,
                    advanceSP: $0.advanceSP, texFont: $0.texFont, texSlot: $0.texSlot,
                    japaneseFont: $0.japaneseFont, inkOffsetSP: $0.inkOffsetSP,
                    japaneseDVICharacter: $0.japaneseDVICharacter, outlineSizeSP: $0.outlineSizeSP)
        }
        box.rules = page.rules.map { MathRule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP, pgf: $0.pgf, dviPaper: $0.dviPaper, documentView: $0.documentView, dviEmptySpecial: $0.dviEmptySpecial, dviHyperref: $0.dviHyperref, deferredIO: $0.deferredIO, savesPosition: $0.savesPosition, rotationAnchorID: $0.rotationAnchorID) }
        box.paintOrder = page.paintOrder ?? box.runs.indices.map { PaintStep(kind: "run", index: $0) }
        guard box.destinationIDs == page.anchors.map(\.id), page.runs.allSatisfy({ $0.link == nil }) else {
            throw BarenError("Unrepresentable navigation in a packed math box")
        }
        return box
    }

    private mutating func closeHorizontalBox(leaderGlue: TeXGlue?, alignment: LeaderAlignment = .aligned) throws {
        nextTextStartsFragment = true
        guard let open = horizontalBoxes.popLast() else { throw BarenError("Closing an unopened horizontal box") }
        spaceFactor = 1000
        lastHorizontalGlue = leaderGlue
        try settleStockGlyphs()
        guard word.boxNestingDepth < 512 else {
            throw EngineDiagnostic(point: open.source, reason: "Stored horizontal box nesting limit exceeded (512 levels)")
        }
        if word.boxNestingDepth >= 64, word.fragments.contains(where: { $0.mark?.deferredOperationID != nil }) {
            throw EngineDiagnostic(point: open.source, reason: "Stored horizontal box nesting with deferred writes exceeds 64 levels")
        }
        let natural = word.width
        let target: Int64
        switch open.width {
        case .natural: target = natural
        case .to(let width): target = width
        case .spread(let delta): target = natural + delta
        }
        var elasticity = LineElasticity()
        for fragment in word.fragments { fragment.addElasticity(to: &elasticity) }
        let boxAdjustment = open.alignmentAdjustment ?? LineGlueAdjustment(shortfallSP: target - natural, elasticity: elasticity)
        if open.alignmentAdjustment == nil {
            observeBoxPacking?(.known(try elasticity.packingBadness(shortfallSP: target - natural, hasNodes: !word.fragments.isEmpty)))
        } else {
            observeBoxPacking?(.unavailable("alignment row packing"))
        }
        var adjustment = boxAdjustment
        var content = word
        let rawContent = content
        var runningRules: [Int: (height: Int64?, depth: Int64?)] = [:]
        var directIndex = 0
        while directIndex < content.fragments.count {
            if let nested = content.packedSpans[directIndex] { directIndex += nested.count; continue }
            if let spec = content.fragments[directIndex].verticalRule { runningRules[directIndex] = spec }
            directIndex += 1
        }
        word = open.outerWord
        if !open.wasHorizontal {
            horizontalMode = false
            try prepareOuterBoxBaselineGlue()
        }
        var used: Int64 = 0
        let storesOuterBox = horizontalBoxes.last?.measurement != nil && horizontalBoxes.last?.isDiscretionaryList == false
        if storesOuterBox { horizontalBoxes[horizontalBoxes.count - 1].rawBox = content }
        for index in content.fragments.indices {
            if let glue = content.fragments[index].flexGlue {
                // pTeX ships implicit kanji spacing with its own rounding
                // for each occurrence. Ordinary glue accumulates its rounding.
                if content.fragments[index].automaticJapaneseGlue {
                    var single = boxAdjustment
                    content.fragments[index].width = try single.width(of: glue)
                } else { content.fragments[index].width = try adjustment.width(of: glue) }
                content.fragments[index].flexGlue = nil
            }
            if !storesOuterBox { content.fragments[index].resolveRule(height: content.height, depth: content.depth) }
            try content.fragments[index].packInlineMath(using: &adjustment)
            used += content.fragments[index].width
        }
        if let glue = leaderGlue {
            guard !content.fragments.contains(where: { $0.leader != nil }) else {
                throw EngineDiagnostic(point: open.source, reason: "Nested leaders are unsupported")
            }
            let leader = HorizontalLeader(alignment: alignment, width: target, height: content.height, depth: content.depth, fragments: content.fragments)
            word.leaderPrefixExtents[word.fragments.count] = (word.height, word.depth)
            word.fragments.append(Fragment(leader: leader, flexGlue: glue, text: "", source: open.source, link: nil, size: size, width: glue.widthSP))
            word.width += glue.widthSP
            word.height = max(word.height, content.height)
            word.depth = max(word.depth, content.depth)
            return
        }
        if content.fragments.contains(where: { $0.leader != nil }) {
            let expanded = try leaderPacking.expandBox(content.fragments, size: size)
            content.fragments = expanded.fragments
            runningRules = Dictionary(uniqueKeysWithValues: runningRules.map { (expanded.originalIndices[$0.key]!, $0.value) })
        }
        // An empty box has no character edge, but its placeholder still
        // records the box span and any specified width.
        if target != used || content.fragments.isEmpty {
            content.fragments.append(Fragment(japaneseBoxPadding: true, text: "", source: open.source, link: nil,
                                              size: size, width: target - used))
        }
        if content.sealsJapaneseBox {
            content.fragments[0].packedJapaneseLength = content.fragments.count
            content.fragments[content.fragments.count - 1].packedJapaneseTailLength = content.fragments.count
            if open.wasHorizontal, horizontalBoxes.isEmpty {
                try beginJapaneseSegment(before: content.fragments.japaneseBoxStart() ?? .boundary, rightSealed: true)
            }
        }
        let firstFragment = word.fragments.count
        word.fragments += content.fragments
        recordPackedSpan(from: firstFragment, height: content.height, depth: content.depth, raw: rawContent, runningRules: runningRules)
        recordPackedDiscretionaryNode(from: firstFragment)
        word.width += target
        word.height = max(word.height, content.height)
        word.depth = max(word.depth, content.depth)
        if !open.wasHorizontal {
            let oldRaw = nativeOuterBoxRaw
            nativeOuterBoxRaw = rawContent
            defer { nativeOuterBoxRaw = oldRaw }
            try flushVerticalBox()
            horizontalMode = false
        }
    }

    private mutating func drawLeader(_ leader: HorizontalLeader, from start: Int64, width: Int64, role: String, point: SourcePoint) throws {
        let parts = try leaderPacking.expand(leader, from: start, width: width, origin: left, point: point, size: size)
        var x = start
        for fragment in parts {
            try drawFragment(fragment, at: x, role: role)
            x += fragment.width
        }
    }

    private mutating func drawFragment(_ fragment: Fragment, at x: Int64, role: String) throws {
        if let adjustment = fragment.verticalAdjustment {
            if packingLine != nil {
                packingLine!.verticalAdjustments.append(adjustment)
            } else {
                guard extractsOuterLineMigrations, outerParagraphAdjustments[adjustment] != nil else {
                    throw EngineDiagnostic(point: fragment.source, reason: "Unextracted vertical adjustment in packed material")
                }
                outerLineMigrations.append(.adjustment(adjustment, fragment.source))
            }
            return
        }
        if extractsOuterLineMigrations, case .pageMark? = fragment.mark {
            // Marks and adjustment lists share one migration order. A mark
            // following a forced adjustment belongs to the next page.
            outerLineMigrations.append(.mark(fragment.mark!, fragment.source))
            return
        }
        if packingLine != nil {
            let gap = x - packingLine!.width
            if gap != 0 {
                packingLine!.fragments.append(Fragment(text: "", source: fragment.source, link: nil, size: size, width: gap))
            }
            var fixed = fragment
            fixed.flexGlue = nil
            packingLine!.fragments.append(fixed)
            packingLine!.width = x + fixed.width
            return
        }
        if capturedNativeLine != nil {
            switch fragment.mark {
            case .footnote?, .float?, .pageMark?:
                // placeMark records the migration once, outside the line box.
                break
            default:
                let localX = x - capturedNativeLineOrigin
                let gap = localX - capturedNativeLine!.width
                if gap != 0 {
                    capturedNativeLine!.fragments.append(Fragment(text: "", source: fragment.source,
                        link: nil, size: size, width: gap))
                }
                var fixed = fragment
                fixed.flexGlue = nil
                capturedNativeLine!.fragments.append(fixed)
                capturedNativeLine!.width = localX + fixed.width
            }
        }
        let outerBaseline = cursor
        cursor += fragment.shiftedBaselineSP
        defer { cursor = outerBaseline }
        if let mark = fragment.mark { placeMark(mark, at: x, y: cursor); return }
        if let formula = fragment.formula {
            drawMath(formula.box, x: x + formula.surround, baseline: cursor, at: fragment.source)
            return
        }
        if let glyph = fragment.japanese {
            guard let offset = glyph.font.inkOffset(for: glyph.code) else {
                throw EngineDiagnostic(point: fragment.source, reason: "No verified Japanese VF packet and outline for U+" + String(glyph.code, radix: 16, uppercase: true))
            }
            pages[pages.count - 1].appendRun(GlyphRun(text: String(Unicode.Scalar(glyph.code)!), xSP: x, ySP: cursor,
                sizeSP: glyph.font.sizeSP, advanceSP: fragment.width, role: role == "body" ? fragment.role : role, link: fragment.link,
                source: fragment.source, japaneseFont: glyph.font.name, inkOffsetSP: offset,
                japaneseDVICharacter: glyph.font.usesJIS ? glyph.font.metricCode(glyph.code) : nil,
                outlineSizeSP: glyph.font.outlineSizeSP))
            return
        }
        if let glyph = fragment.encodedGlyph {
            let overprintRun = glyph.overprint.map { mark in
                GlyphRun(text: "", xSP: x + mark.x, ySP: cursor + mark.y,
                    sizeSP: mark.size ?? fragment.size, advanceSP: mark.width, role: role == "body" ? fragment.role : role,
                    link: fragment.link, source: fragment.source, fontFace: fragment.font == .regular ? nil : fragment.font,
                    texFont: mark.font ?? glyph.font, texSlot: mark.slot)
            }
            if let overprintRun, glyph.overprint?.afterBase != true { pages[pages.count-1].appendRun(overprintRun) }
            pages[pages.count-1].appendRun(GlyphRun(text: glyph.text, xSP: x + glyph.originX, ySP: cursor, sizeSP: fragment.size,
                advanceSP: glyph.paintWidth ?? glyph.width, role: role == "body" ? fragment.role : role, link: fragment.link,
                source: fragment.source, fontFace: fragment.font == .regular ? nil : fragment.font,
                texFont: glyph.font, texSlot: glyph.slot))
            if let overprintRun, glyph.overprint?.afterBase == true { pages[pages.count-1].appendRun(overprintRun) }
            return
        }
        guard !fragment.text.isEmpty else { return }
        if fontProfile == .computerModern && !fragment.origins.isEmpty {
            let stock = try StockTextFace.select(fragment.font, at: fragment.size)
            let glyphs = try stock.shape(fragment.text, at: fragment.size).glyphs
            var position = x, offset = 0, span = 0, origin = fragment.source
            for glyph in glyphs {
                while span < fragment.origins.count, fragment.origins[span].offset <= offset {
                    origin = fragment.origins[span].point
                    span += 1
                }
                pages[pages.count-1].appendRun(GlyphRun(text: glyph.logicalText(in: stock.name), xSP: position, ySP: cursor,
                    sizeSP: fragment.size, advanceSP: glyph.width, role: role == "body" ? fragment.role : role,
                    link: fragment.link, source: origin, fontFace: fragment.font == .regular ? nil : fragment.font,
                    texFont: stock.name, texSlot: glyph.slot))
                position += glyph.width + glyph.kernAfter
                offset += glyph.text.utf8.count
            }
            return
        }
        let run = GlyphRun(text: fragment.text, xSP: x, ySP: cursor, sizeSP: fragment.size,
                           advanceSP: fragment.width, role: role == "body" ? fragment.role : role, link: fragment.link,
                           source: fragment.source, fontFace: fragment.font == .regular ? nil : fragment.font,
                           glyphOffsetsSP: try glyphOffsets(fragment.text, at: fragment.size, font: fragment.font))
        pages[pages.count - 1].appendRun(run)
    }

    private mutating func prepareOuterBoxBaselineGlue() throws {
        try drainPendingNativeSourceContributions()
        // append_to_vlist inserts baselineskip before an outer box. A
        // preceding box or whatsit makes that glue a legal page break, also
        // outside display alignments. Keep any preceding whatsit on the
        // selected page instead of moving it across an earlier glue cut.
        guard !boxes.isEmpty, glueBreakAllowed,
              (previousDepthOverride ?? previousLine?.depth ?? 0) > -1000 * sp else { return }
        try considerBreak(0, atGlue: true)
        glueBreakAllowed = false
    }

    private mutating func flushVerticalBox() throws {
        let savedParameters = paragraphParameters
        paragraphParameters.usesLineSettings = false
        let savedSkip = paragraphSkip
        let savedCentered = centered
        let wasFlushingOuterVerticalBox = flushingOuterVerticalBox
        flushingOuterVerticalBox = true
        paragraphSkip = 0
        centered = false
        previousLine?.paragraphSkip = 0
        defer {
            paragraphParameters = savedParameters; paragraphSkip = savedSkip; centered = savedCentered
            flushingOuterVerticalBox = wasFlushingOuterVerticalBox
        }
        try flush()
    }

    // Undo only a breakpoint introduced for the glue just removed. Earlier
    // explicit penalties and discretionary nodes are independent.
    private mutating func undoRemovedGlueBreak() throws {
        guard let origin = word.glueBreakOrigin, !word.hasLeadingInterwordGlue,
              word.retainedJapaneseTail == nil else { return }
        let prefixCount: Int
        switch origin {
        case .explicitKern, .mathSurround, .leadingKern, .mathOff(true, _): prefixCount = 1
        default: prefixCount = 0
        }
        guard word.additionalLeading.count == prefixCount else { return }
        guard var prior = words.popLast() else { throw BarenError("Missing paragraph node before removed glue") }
        switch origin {
        case .word: break
        case .explicitKern(let kern):
            prior.fragments.append(kern)
            prior.width += kern.width
        case .mathSurround(let formula):
            let tail = prior.fragments.count - 1
            guard tail >= 0, prior.fragments[tail].formula != nil else {
                throw BarenError("Missing math boundary before removed glue")
            }
            prior.fragments[tail].formula = formula
            prior.fragments[tail].width += formula.closingSurround
            prior.width += formula.closingSurround
        case .afterDiscretionary, .leadingKern:
            // Remove only the zero-width marker inserted for this glue.
            guard prior.emptyDiscardableSegment, !prior.fragments.isEmpty else {
                throw BarenError("Missing discardable boundary before removed glue")
            }
            prior.fragments.removeLast()
            prior.emptyDiscardableSegment = false
            if case .leadingKern = origin { prior.additionalLeading += word.additionalLeading }
        case .mathOff(_, let wasEmpty):
            // A real mathoff fragment may be discardable at a break. It is
            // not the empty segment synthesized for a following penalty.
            prior.emptyDiscardableSegment = wasEmpty
            prior.additionalLeading += word.additionalLeading
        }
        word = prior
        // TeX already finished shaping the preceding characters.
        nextTextStartsFragment = true
    }

    // TeX can break before glue following a box/character, or before an
    // explicit kern immediately followed by glue. The chosen breakpoint
    // discards the complete run of following glue. Glue after \nobreak stays
    // in the line and still contributes stretch/shrink (standard TOCs).
    private mutating func prepareForHorizontalGlue(at point: SourcePoint) throws {
        if horizontalBoxes.isEmpty, word.fragments.isEmpty, word.leadingEndsInKern, let kern = word.additionalLeading.popLast() {
            appendGap(0, at: point)
            word.emptyDiscardableSegment = true
            try finishWord()
            word.glueBreakOrigin = .leadingKern
            word.additionalLeading.append(kern)
            word.hasUnretainedLeadingMaterial = true
        } else if horizontalBoxes.isEmpty, word.isDiscardableAtLineStart, let closing = word.trailingMathOffAfterDiscretionary {
            // mathoff permits a second break before following glue. Its width
            // disappears at that break and is otherwise kept between nodes.
            if closing != 0 { word.additionalLeading.removeLast() }
            let wasEmpty = word.emptyDiscardableSegment
            word.emptyDiscardableSegment = true
            try finishWord()
            word.glueBreakOrigin = .mathOff(hadWidth: closing != 0, wasEmpty: wasEmpty)
            if closing != 0 { word.additionalLeading.append(TeXGlue(widthSP: closing)) }
        } else if horizontalBoxes.isEmpty, word.fragments.isEmpty, word.additionalLeading.isEmpty,
                  !word.hasLeadingGap, words.last?.discretionary != nil {
            appendGap(0, at: point)
            word.emptyDiscardableSegment = true
            try finishWord()
            word.glueBreakOrigin = .afterDiscretionary
        }
    }

    private mutating func appendHorizontalGlue(_ glue: TeXGlue, at point: SourcePoint) throws {
        try prepareForHorizontalGlue(at: point)
        if horizontalBoxes.isEmpty {
            if word.isDiscardableAtLineStart || (word.fragments.isEmpty && !words.isEmpty) {
                guard word.additionalLeading.count < 8192 else { throw BarenError("Too many adjacent horizontal glue nodes") }
                word.additionalLeading.append(glue)
                return
            }
            if let last = word.fragments.last, last.flexGlue == nil {
                let closing = detachClosingMathSurround()
                let kern = last.explicitKern ? word.fragments.removeLast().width : nil
                if let kern { word.width -= kern }
                if !word.fragments.isEmpty {
                    try finishWord()
                    word.glueBreakOrigin = .word
                    if closing != 0, let formula = last.formula {
                        word.glueBreakOrigin = .mathSurround(formula)
                        word.additionalLeading.append(TeXGlue(widthSP: closing))
                    }
                    if let kern {
                        word.glueBreakOrigin = .explicitKern(last)
                        word.additionalLeading.append(TeXGlue(widthSP: kern))
                        word.hasUnretainedLeadingMaterial = true
                    }
                    word.additionalLeading.append(glue)
                    return
                }
                if let kern {
                    appendGap(kern, at: point)
                    word.hasUnretainedLeadingMaterial = true
                }
            } else if word.fragments.isEmpty, !word.additionalLeading.isEmpty || word.gapBefore != 0 {
                guard word.additionalLeading.count < 8192 else { throw BarenError("Too many adjacent horizontal glue nodes") }
                word.additionalLeading.append(glue)
                return
            }
        }
        word.fragments.append(Fragment(flexGlue: glue, text: "", source: point, link: nil, size: size, width: glue.widthSP))
        word.width += glue.widthSP
    }

    // In e-upTeX the displacement appended by an explicit discretionary
    // stays after ordinary spaces, explicit penalties and kerns. The next
    // Latin character cancels it. Explicit skips and boxes preserve it.
    private mutating func appendPendingDisplacement(at point: SourcePoint) {
        guard pendingDisplacement, horizontalBoxes.isEmpty else { return }
        pendingDisplacement = false
        appendGap(0, at: point)
    }

    private mutating func appendGap(_ amount: Int64, at source: SourcePoint) {
        word.fragments.append(Fragment(text: "", source: source, link: nil, size: size, width: amount))
        word.width += amount
    }

    private mutating func horizontalPenalty(_ value: Int64, point: SourcePoint) throws {
        if word.fragments.isEmpty {
            // Adjacent glue and explicit penalties remain distinct breakpoints.
            word.emptyDiscardableSegment = word.discretionary == nil && word.hyphenAtBreak == nil
            word.fragments.append(Fragment(text: "", source: point, link: nil, size: size, width: 0))
        }
        word.breakPenalty = value
        word.endsWithExplicitPenalty = true
        try finishWord()
    }

    private mutating func insertItalicCorrection(at point: SourcePoint, fontCommand: Bool) throws {
        func kern(after last: Fragment) throws -> Fragment? {
            let amount: Int64?
            if let slot = last.stockTail?.slot ?? last.text.utf8.last {
                amount = try textMetrics(for: last.font, at: last.size).italicCorrection(of: slot, at: last.size)
            } else { amount = last.encodedGlyph?.ot1ItalicCorrection }
            return amount.map { Fragment(explicitKern: true, text: "", source: point, link: nil, size: size, width: $0) }
        }
        // LaTeX's sw@slant removes and restores one trailing glue node and
        // one nonzero penalty. A primitive italic correction inspects the tail directly.
        if fontCommand, word.fragments.isEmpty, !words.isEmpty,
           (lastHorizontalGlue?.widthSP ?? 0) != 0 || words.last?.endsWithExplicitPenalty == true,
           word.additionalLeading.count + (word.hasLeadingGap ? 1 : 0) <= 1 {
            let index = words.count - 1
            if words[index].endsWithExplicitPenalty, words[index].breakPenalty == 0 { return }
            if words[index].packedSpans.contains(where: { $0.key + $0.value.count == words[index].fragments.count }) { return }
            if let last = words[index].fragments.last, let correction = try kern(after: last) {
                // sw@slant reinserts the trailing glue *after* the correction.
                // Before ordinary glue, TeX breaks at the kern and drops it
                // together with that glue. Preserve the node for a later
                // unskip and retain the original width on unbroken lines.
                if case .word? = word.glueBreakOrigin, !words[index].endsWithExplicitPenalty,
                   let glue = lastHorizontalGlue, word.retainedJapaneseTail == nil {
                    word.gapBefore = 0
                    word.gapStretch = 0
                    word.gapShrink = 0
                    word.hasLeadingInterwordGlue = false
                    word.additionalLeading = [TeXGlue(widthSP: correction.width), glue]
                    word.hasUnretainedLeadingMaterial = true
                    word.glueBreakOrigin = .explicitKern(correction)
                } else {
                    words[index].fragments.append(correction)
                    words[index].width += correction.width
                }
            }
            return
        }
        let count = word.fragments.count
        var lift = fontCommand && (word.fragments.last?.flexGlue?.widthSP ?? 0) != 0 ? 1 : 0
        if fontCommand, count > lift, let penalty = word.fragments[count - lift - 1].horizontalPenalty, penalty != 0 {
            lift += 1
        }
        guard count > lift else { return }
        let end = count - lift
        guard !word.packedSpans.contains(where: { $0.key + $0.value.count == end }),
              let correction = try kern(after: word.fragments[end-1]) else { return }
        word.fragments.insert(correction, at: end)
        word.leaderPrefixExtents.removeAll()
        word.width += correction.width
    }

    private mutating func appendIndentBox(at source: SourcePoint) {
        lastHorizontalGlue = nil
        word.fragments.append(Fragment(paragraphIndent: true, text: "", source: source, link: nil, size: size, width: paragraphIndent))
        word.width += paragraphIndent
    }

    private mutating func shipExplicitBox(_ shipped: DirectShipoutBox) throws {
        guard enclosingLayouts.isEmpty, !horizontalMode, boxes.isEmpty,
              pages.count == shippedPages, columnFootnotes.isEmpty,
              firstColumn == nil, openFloat == nil, capturingColumnHeading == nil else {
            throw EngineDiagnostic(point: shipped.source,
                reason: "Direct shipout requires an empty outer native page")
        }
        guard pages.count < 4096 else { throw BarenError("Page limit exceeded") }
        let box = StoredHorizontalBox(id: shipped.material, material: shipped.material,
            writes: [], packedHeight: shipped.packedHeight,
            width: shipped.width, height: shipped.height, depth: shipped.depth)
        var content = try storedBoxPage(box, role: "body", allowNavigation: shipped.destinationsAtWrites != nil,
                                        destinationsAtWrites: shipped.destinationsAtWrites ?? [:])
        for index in content.rules.indices {
            if let id = content.rules[index].deferredIO {
                guard let replacement = shipped.writes[id] else {
                    throw BarenError("A directly shipped box contains an unowned stream operation")
                }
                content.rules[index].deferredIO = replacement
            }
        }
        var page = BarenPage(widthSP: paperWidth, heightSP: paperHeight)
        page.appendContents(of: content, x: shipped.x, y: shipped.y)
        page.mediaWidthSP = pdfMedia.width
        page.mediaHeightSP = pdfMedia.height
        let locations = try page.takeDeferredLocations()
        var occurrences: [Int: Int] = [:]
        let writes = shipped.writeOrder.map { id -> ShippedTeXOperation in
            let occurrence = occurrences[id, default: 0]
            occurrences[id] = occurrence + 1
            let position = locations[id].flatMap { $0.indices.contains(occurrence) ? $0[occurrence] : nil }
            return ShippedTeXOperation(id: id, page: pageNumber, marks: shipped.marks,
                xSP: position?.x, ySP: position?.y)
        }
        pages.append(page)
        shippedPages += 1
        standardOutputTransitions.append(StandardOutputTransition(penalty: nil, ships: true,
            writes: writes, directShipout: true))
    }

    // Font dimensions are global to the physical font instance. A paragraph
    // packed inside a float can suspend more than one enclosing layout.
    private mutating func setPDFMedia(axis: PDFMediaAxis, value: Int64?, global: Bool) {
        switch axis {
        case .width: pdfMedia.width = value
        case .height: pdfMedia.height = value
        }
        // A float or packed paragraph temporarily owns a separate layout.
        // TeX global assignments survive its return to the enclosing page.
        if global {
            for index in enclosingLayouts.indices {
                enclosingLayouts[index].setPDFMedia(axis: axis, value: value, global: true)
            }
        }
    }

    private mutating func setFontProtrusionCode(_ code: Int64, for key: FontProtrusionCode) {
        if code == 0 { fontProtrusionCodes.removeValue(forKey: key) }
        else { fontProtrusionCodes[key] = code }
        for i in enclosingLayouts.indices {
            enclosingLayouts[i].setFontProtrusionCode(code, for: key)
        }
    }

    private mutating func setFontParameter(_ value: Int64, number: Int, for instance: FontInstance) {
        fontParameters[instance, default: [:]][number] = value
        for i in enclosingLayouts.indices {
            enclosingLayouts[i].setFontParameter(value, number: number, for: instance)
        }
    }

    private func spacingParameters(for font: BarenFontFace, at size: Int64) throws -> [Int: Int64]? {
        guard !fontParameters.isEmpty else { return nil }
        let name: String
        if fontProfile == .computerModern { name = try StockTextFace.select(font, at: size).name }
        else {
            switch font {
            case .regular: name = "barenroman"
            case .bold: name = "barenbold"
            case .italic: name = "cmti10"
            case .slanted: name = "barenslanted"
            case .smallCaps: name = "cmcsc10"
            default: return nil
            }
        }
        return fontParameters[FontInstance(name: name, size: size)]
    }

    private mutating func appendInterwordSpace(at source: SourcePoint, factor: Int, nullFont: Bool = false) throws {
        try prepareForHorizontalGlue(at: source)
        var japaneseTail: TeXGlue?
        if horizontalBoxes.isEmpty, word.fragments.last?.endsJapaneseBox == false, let glyph = word.fragments.last?.japanese {
            japaneseTail = try japaneseMetricBoundary(glyph, atStart: false)
        }
        let sf = Int64(factor)
        let glue: TeXGlue
        if sf >= 2000 && paragraphParameters.sentenceSpace != TeXGlue() {
            glue = paragraphParameters.sentenceSpace
        } else {
            let base = paragraphParameters.space
            let specified = base != TeXGlue()
            let tuned: [Int: Int64]?
            if nullFont {
                let instance = FontInstance(name: "nullfont", size: 0)
                tuned = [2: 0, 3: 0, 4: 0, 7: 0].merging(fontParameters[instance] ?? [:]) { _, value in value }
            } else { tuned = try spacingParameters(for: face.font, at: size) }
            let natural = specified ? base.widthSP : tuned?[2] ?? face.space
            let stretch = specified ? base.stretch : TeXGluePart(amountSP: tuned?[3] ?? face.spaceStretch)
            let shrink = specified ? base.shrink : TeXGluePart(amountSP: tuned?[4] ?? face.spaceShrink)
            glue = TeXGlue(widthSP: natural + (sf >= 2000 ? tuned?[7] ?? face.extraSpace : 0),
                           stretch: .init(amountSP: stretch.amountSP * sf / 1000, order: stretch.order),
                           shrink: .init(amountSP: shrink.amountSP * 1000 / sf, order: shrink.order))
        }
        lastHorizontalGlue = glue
        // A space after an explicit kern (including italic correction) has
        // the same break and discard semantics as an explicit horizontal skip.
        if horizontalBoxes.isEmpty, word.fragments.last?.explicitKern == true {
            try appendHorizontalGlue(glue, at: source)
            return
        }
        // Explicit \noindent and \leavevmode enter horizontal mode before a
        // character is painted. Spaces at that point remain on the first line.
        let leadingSpace = words.isEmpty && horizontalMode && (word.fragments.isEmpty || word.fragments.last?.flexGlue != nil)
        if !horizontalBoxes.isEmpty || leadingSpace {
            word.fragments.append(Fragment(flexGlue: glue, text: "", source: source, link: nil, size: size, width: glue.widthSP))
            word.width += glue.widthSP
        } else {
            let formula = word.fragments.last?.formula
            let closing = detachClosingMathSurround()
            if !word.isDiscardableAtLineStart, !word.fragments.isEmpty {
                try finishWord()
                if closing != 0, let formula { word.glueBreakOrigin = .mathSurround(formula) }
                else { word.glueBreakOrigin = .word }
            }
            if !words.isEmpty {
                if closing != 0 { word.additionalLeading.append(TeXGlue(widthSP: closing)) }
                // When the JFM glue and a space are adjacent, TeX breaks
                // before the first glue, and discards them both on a new line.
                if let japaneseTail {
                    word.additionalLeading.append(japaneseTail)
                    word.retainedJapaneseTail = JapaneseParagraphTail(japaneseTail, at: source)
                }
                // Each zero glue is still a distinct node for \unskip.
                if glue.stretch.order == 0 && glue.shrink.order == 0 && word.additionalLeading.isEmpty && !word.hasLeadingGap {
                    word.gapBefore = glue.widthSP
                    word.gapStretch += glue.stretch.amountSP
                    word.gapShrink += glue.shrink.amountSP
                    word.hasLeadingInterwordGlue = true
                } else {
                    guard word.additionalLeading.count < 8192 else { throw BarenError("Too many adjacent horizontal glue nodes") }
                    word.additionalLeading.append(glue)
                }
            }
        }
    }

    // Keep each potential Japanese break as a normal line segment. Explicit
    // horizontal boxes still run through their own packing routine as one unit.
    private mutating func beginJapaneseSegment(before right: JapaneseSpacingEdge, rightSealed: Bool = false) throws {
        guard horizontalBoxes.isEmpty, measuredBoxDepth == 0 else { return }
        let inhibited = word.fragments.last?.inhibitsJapaneseGlue == true
        if inhibited { word.fragments.removeLast() }
        // Even a zero-width indent is a packed hbox. At paragraph start
        // the following glyph therefore sees a type-zero JFM boundary.
        if let indent = word.fragments.last, indent.paragraphIndent, case .japanese(let glyph) = right, !inhibited {
            if let glue = try japaneseMetricBoundary(glyph, atStart: true) {
                word.fragments.append(Fragment(flexGlue: glue, text: "", source: indent.source, link: nil, size: glyph.font.sizeSP, width: glue.widthSP))
                word.width += glue.widthSP
            }
            return
        }
        let hasLeading = word.gapBefore != 0 || word.gapStretch != 0 || word.gapShrink != 0 || !word.additionalLeading.isEmpty
        if word.fragments.isEmpty, hasLeading, !inhibited, !rightSealed, case .japanese(let glyph) = right,
           let adjustment = try glyph.font.pairAdjustment(from: 0, to: glyph.code) {
            // Both the interword glue and the following boundary glue are
            // discardable at a break. The latter keeps its own glue order.
            switch adjustment {
            case .kern(let width): word.additionalLeading.append(TeXGlue(widthSP: width))
            case .glue(let width, let stretch, let shrink):
                word.additionalLeading.append(TeXGlue(widthSP: width, stretch: .init(amountSP: stretch), shrink: .init(amountSP: shrink)))
            }
        }
        let prior = words.last
        let afterPenalty = word.fragments.isEmpty && !hasLeading && prior?.endsWithExplicitPenalty == true
        let followsDiscretionary = word.fragments.isEmpty && !hasLeading && prior?.discretionary != nil
        let preceding: [Fragment]
        if followsDiscretionary {
            // The Japanese spacing pass sees the last physical replacement
            // node. An empty replacement interrupts the surrounding word.
            guard let id = prior?.discretionary?.replacement else { return }
            preceding = storedBoxes[id]?.fragments ?? []
        } else { preceding = afterPenalty ? prior?.fragments ?? [] : word.fragments }
        guard let tail = preceding.last else { return }
        let leftSealed = tail.endsJapaneseBox
        let start = max(0, preceding.count - tail.packedJapaneseTailLength)
        let edge = leftSealed ? preceding.japaneseBoxEnd(from: start) : tail.spacingRightEdge
        guard let left = edge ?? (leftSealed ? .boundary : nil),
              left.isJapanese || right.isJapanese else { return }
        let post: Int
        if leftSealed { post = 0 }
        else if case .japanese(let glyph) = left { post = glyph.postPenalty }
        else { post = japaneseParagraphSettings.breakCodes[left.code]?.value(before: false) ?? 0 }
        let pre = rightSealed ? 0 : japaneseParagraphSettings.breakCodes[right.code]?.value(before: true) ?? 0
        let explicit = afterPenalty ? Int(prior?.breakPenalty ?? 0) : 0
        if followsDiscretionary {
            let source = tail.japaneseBoxPadding && preceding.count > 1 ? preceding[preceding.count - 2].source : tail.source
            appendGap(0, at: source)
            word.emptyDiscardableSegment = !pendingDisplacement
            pendingDisplacement = false
        }
        try finishWord()
        word.japaneseBoundary = JapaneseParagraphBoundary(left: left, right: right, penalty: explicit + post + pre,
                                                          leftSealed: leftSealed, rightSealed: rightSealed, inhibited: inhibited)
    }

    private mutating func adjustJapaneseParagraph() throws {
        for i in words.indices.dropFirst() {
            guard let boundary = words[i].japaneseBoundary else { continue }
            let adjustments = try japaneseParagraphSettings.adjustment(left: boundary.left, right: boundary.right,
                leftSealed: boundary.leftSealed, rightSealed: boundary.rightSealed, inhibited: boundary.inhibited)
            if case .math = boundary.left, !boundary.leftSealed, boundary.penalty == 0 {
                // On the mathoff breakpoint e-upTeX zeroes the closing
                // surround, including when no xkanjiskip was inserted.
                let closing = words[i - 1].takeClosingMathSurround()
                if closing != 0 { words[i].additionalLeading.insert(TeXGlue(widthSP: closing), at: 0) }
            }
            var breakable = true // e-upTeX permits a break even when automatic spacing is disabled.
            for item in adjustments {
                switch item {
                case .kern(let width):
                    words[i].gapBefore += width
                    breakable = false
                case .glue(let glue, let automatic):
                    breakable = true
                    if glue.stretch.order == 0 && glue.shrink.order == 0 && words[i].additionalLeading.isEmpty {
                        words[i].gapBefore += glue.widthSP
                        words[i].gapStretch += glue.stretch.amountSP
                        words[i].gapShrink += glue.shrink.amountSP
                        words[i].independentlyRoundedJapaneseGlue = automatic && boundary.penalty == 0
                            && !boundary.leftSealed && !boundary.rightSealed && !words[i - 1].endsWithExplicitPenalty
                            && boundary.left.isJapanese && boundary.right.isJapanese
                    } else { words[i].additionalLeading.append(glue) }
                }
            }
            words[i - 1].breakPenalty = Int64(breakable || boundary.penalty != 0 ? boundary.penalty : 10_000)
        }
        if japaneseParagraphSettings.widowPenalty != 0 { applyJapaneseWidowPenalty() }

    }

    private func japaneseMetricBoundary(_ glyph: JapaneseGlyph, atStart: Bool) throws -> TeXGlue? {
        let left = atStart ? 0 : glyph.code, right = atStart ? glyph.code : 0
        guard let adjustment = try glyph.font.pairAdjustment(from: left, to: right) else { return nil }
        switch adjustment {
        case .kern(let amount): return TeXGlue(widthSP: amount)
        case .glue(let width, let stretch, let shrink):
            return TeXGlue(widthSP: width, stretch: .init(amountSP: stretch), shrink: .init(amountSP: shrink))
        }
    }

    private mutating func applyJapaneseWidowPenalty() {
        var count = 0
        var lastCandidate: Int?
        var latinCount = 0
        var latinStart = 0
        for i in words.indices {
            if words[i].gapBefore != 0 && words[i].japaneseBoundary == nil { latinCount = 0 }
            var sealedCount = 0
            for fragment in words[i].fragments {
                if sealedCount == 0, fragment.packedJapaneseLength > 0 {
                    sealedCount = fragment.packedJapaneseLength
                    lastCandidate = nil
                    latinCount = 0
                }
                if sealedCount > 0 { sealedCount -= 1; continue }
                // A rule terminates the search even if it paints nothing
                // (for example the zero-width final strut of a footnote).
                if fragment.verticalRule != nil && fragment.flexGlue == nil {
                    lastCandidate = nil
                    latinCount = 0
                    continue
                }
                if let glyph = fragment.japanese {
                    if glyph.category == 16 || glyph.category == 17 {
                        count += 1
                        lastCandidate = latinCount == 1 ? latinStart : i
                    }
                    latinCount = 0
                } else if !fragment.text.isEmpty || fragment.encodedGlyph != nil || fragment.singleMathCharacter {
                    // Math boundaries do not consume the candidate. A lone
                    // math character can move it before the opening math.
                    let length = max(1, fragment.text.utf8.count)
                    count += length
                    if latinCount == 0 { latinStart = i }
                    latinCount += length
                    if latinCount > 1 { lastCandidate = nil }
                }
            }
        }
        guard count > 6, let i = lastCandidate, i > 0, words[i].japaneseBoundary != nil else { return }
        if let boundary = words[i].japaneseBoundary, case .math = boundary.left, !boundary.leftSealed,
           let last = words[i - 1].fragments.last, last.formula != nil {
            // The widow penalty precedes mathoff; the ordinary Japanese
            // breakpoint follows it. Both must be tried even at zero surround.
            let closing = words[i - 1].takeClosingMathSurround()
            var mathOff = Word()
            if closing != 0 { mathOff.additionalLeading = [TeXGlue(widthSP: closing)] }
            mathOff.fragments = [Fragment(isInlineMathBoundary: true,
                formula: InlineFormula(MathBox(), surround: 0, discardableTail: true),
                text: "", source: last.source, link: nil, size: last.size, width: 0)]
            mathOff.breakPenalty = words[i - 1].breakPenalty
            words[i - 1].breakPenalty = Int64(japaneseParagraphSettings.widowPenalty)
            words.insert(mathOff, at: i)
            return
        }
        words[i - 1].breakPenalty += Int64(japaneseParagraphSettings.widowPenalty)
        words[i].independentlyRoundedJapaneseGlue = false
    }

    private mutating func prepareJapaneseBox(_ settings: JapaneseSpacing) throws {
        word.sealsJapaneseBox = true
        guard word.fragments.contains(where: { $0.japanese != nil || $0.inhibitsJapaneseGlue }) else { return }
        let input = word.fragments
        var packed: [Fragment] = []
        var spans: [Int: PackedSpan] = [:]
        var previous: JapaneseSpacingEdge?
        var previousSealed = false, inhibited = false, acrossMark = false
        var index = 0
        while index < input.count {
            let first = input[index]
            if first.inhibitsJapaneseGlue { inhibited = true; index += 1; continue }
            let count = max(1, first.packedJapaneseLength)
            guard count <= input.count - index else { throw BarenError("Invalid packed Japanese box span") }
            let end = index + count
            let last = input[end - 1].japaneseBoxPadding && count > 1 ? input[end - 2] : input[end - 1]
            // A real node next to a Japanese glyph runs the JFM against
            // type zero, even when the node itself is zero-width. The open
            // ends of the list are different. Keep these internal edges
            // private so an enclosing box cannot see through the node.
            let separator = !first.japaneseSpacingAdjustment &&
                (first.explicitKern || first.horizontalPenalty != nil || first.verticalRule != nil || first.mark != nil
                 || (first.flexGlue != nil && !first.isInlineMathBoundary))
            let sealed = first.packedJapaneseLength > 0 || separator
            let edge = first.packedJapaneseLength > 0 ? input.japaneseBoxStart(from: index, to: end) : first.spacingLeftEdge
            // A whatsit separates JFM programs. The later mixed-script
            // pass can still insert xkanjiskip across consecutive whatsits.
            let prior = acrossMark && previous?.isJapanese == true && edge?.isJapanese == true ? .boundary : previous
            let before = packed.count
            if let left = prior ?? (previousSealed ? .boundary : nil), let right = edge ?? (sealed ? .boundary : nil) {
                let gaps = try settings.adjustment(left: left, right: right, leftSealed: previousSealed,
                                                   rightSealed: sealed || first.suppressesLeadingJFM, inhibited: inhibited)
                for adjustment in gaps {
                    var gap: Fragment
                    switch adjustment {
                    case .kern(let k):
                        gap = Fragment(explicitKern: true, text: "", source: first.source, link: nil, size: first.size, width: k)
                    case .glue(let glue, let automatic):
                        gap = Fragment(automaticJapaneseGlue: automatic, flexGlue: glue, text: "", source: first.source, link: nil, size: first.size, width: glue.widthSP)
                    }
                    // An unboxed list carries these nodes into the new
                    // list. They already account for its internal metrics.
                    gap.japaneseSpacingAdjustment = true
                    packed.append(gap)
                    word.width += gap.width
                }
            }
            // The stored list is also the source for unhbox and lastbox.
            // Its child ranges must follow inserted glue and removed markers.
            if !word.packedSpans.isEmpty {
                for i in index..<end {
                    if let span = word.packedSpans[i] { spans[packed.count + (i - index)] = span }
                }
            }
            acrossMark = first.mark != nil && first.packedJapaneseLength == 0 && before == packed.count
            packed.append(contentsOf: input[index..<end])
            if !acrossMark {
                previous = first.packedJapaneseLength > 0 ? input.japaneseBoxEnd(from: index, to: end) : last.spacingRightEdge
            }
            // If a trailing node is removed after unboxing, the exposed
            // JFM adjustment is a boundary for newly appended text.
            previousSealed = sealed || last.suppressesTrailingJFM || last.japaneseSpacingAdjustment
            inhibited = false
            index += count
        }
        // A final JFM boundary adjustment is a real zero-width node in
        // upTeX. It prevents an enclosing box from adding automatic kanjiskip.
        if !previousSealed, !inhibited, case .japanese(let last)? = previous,
           try last.font.pairAdjustment(from: last.code, to: 0) != nil,
           let tail = packed.last {
            packed.append(Fragment(suppressesTrailingJFM: true, text: "", source: tail.source, link: nil, size: tail.size, width: 0))
        }
        word.fragments = packed
        word.packedSpans = spans
        word.leaderPrefixExtents.removeAll()
    }

    private mutating func appendJapanese(_ scalar: Unicode.Scalar, font: JapaneseFontSelection, category: Int, at point: SourcePoint) throws {
        let metrics = try font.metrics()
        let code = Int(scalar.value)
        let dimensions = try metrics.dimensions(of: font.metricCode(code), at: font.sizeSP)
        let glyph = JapaneseGlyph(code: code, font: font, category: category,
                                  postPenalty: japaneseParagraphSettings.breakCodes[code]?.value(before: false) ?? 0)
        if !horizontalMode { try consume(.leaveVerticalMode(point)) }
        try beginJapaneseSegment(before: .japanese(glyph))
        if horizontalBoxes.isEmpty { pendingDisplacement = false }
        if horizontalBoxes.isEmpty && measuredBoxDepth == 0 { word.hasUnboxedJapanese = true }
        word.fragments.append(Fragment(japanese: glyph, role: textRole, text: "", source: point,
                                       link: nil, size: font.sizeSP, width: dimensions.widthSP))
        word.width += dimensions.widthSP
        word.height = max(word.height, dimensions.heightSP)
        word.depth = max(word.depth, dimensions.depthSP)
        lastHorizontalGlue = nil
        ignoreFollowingSpaces = false
        nextTextStartsFragment = true
        spaceFactor = 1000
    }

    private mutating func appendEncodedGlyph(_ glyph: EncodedTextGlyph, at point: SourcePoint) throws {
        if !horizontalMode { try consume(.leaveVerticalMode(point)) }
        if paragraphParameters.languageID != currentWordLanguage.id { currentWordLanguage = WordLanguage(paragraphParameters) }
        if word.fragments.isEmpty { word.language = currentWordLanguage }
        if japaneseParagraphSettingsWereUsed { try beginJapaneseSegment(before: .latin(Int(glyph.slot))) }
        let role = textRole
        // Euler numeric characters are ordinary character nodes. A raw slot
        // must retain its TFM kern with both literal text and another raw slot.
        if EulerRomanText.names.contains(glyph.font), !nextTextStartsFragment,
           let previous = word.fragments.last, previous.font == face.font,
           previous.size == size, previous.link == nil, previous.role == role,
           let left = previous.stockTail?.slot ?? previous.encodedGlyph?.followingKernSlot {
            let stock = try StockTextFace.select(face.font, at: size)
            if case .kern(let raw)? = stock.metrics.pairAction(after: left, before: glyph.slot) {
                guard let kern = TeXFontMetrics.scaleFixWord(raw, sizeSP: size) else { throw BarenError("Invalid Euler Roman kern") }
                appendGap(kern, at: point)
            }
        }
        word.fragments.append(Fragment(encodedGlyph: glyph, role: role, font: face.font, text: "",
                                       source: point, link: nil, size: glyph.explicitSize ?? size, width: glyph.width))
        word.width += glyph.width
        word.height = max(word.height, glyph.height)
        word.depth = max(word.depth, glyph.depth)
        ignoreFollowingSpaces = false
        lastHorizontalGlue = nil
        if glyph.spaceFactorMode != .character { spaceFactor = 1000 }
        if glyph.spaceFactorMode != .reset {
            let code = UInt32(glyph.slot)
            let sfcode = spaceFactorCodes[code] ?? defaultSpaceFactorCode(code)
            if sfcode != 0 { spaceFactor = sfcode > 1000 && spaceFactor < 1000 ? 1000 : sfcode }
        }
        nextTextStartsFragment = glyph.followingKernSlot == nil
    }

    private mutating func finishLiteralHyphen() throws {
        pendingLiteralHyphen = false
        word.discretionary = .empty
        try finishWord()
    }

    private mutating func add(_ text: String, source: SourcePoint, link: String?, literalSpace: Bool = false) throws {
        var piece = ""
        var width: Int64 = 0
        let active = face
        let role = textRole
        let stock = try fontProfile == .computerModern ? StockTextFace.select(active.font, at: active.size) : nil
        var newFragment = nextTextStartsFragment
        func appendPiece(to word: inout Word) throws {
            guard !piece.isEmpty else { return }
            // A group can select a different size in the middle of one word.
            if !newFragment, let last = word.fragments.last, !last.text.isEmpty, last.link == link, last.size == active.size, last.font == active.font, last.role == role,
               (stock != nil ? last.needsStockMeasurement : (last.source.file == source.file && last.source.line == source.line)) {
                let i = word.fragments.count - 1
                if stock != nil, (last.origins.last?.point ?? last.source) != source {
                    word.fragments[i].origins.append((offset: last.text.utf8.count, point: source))
                }
                word.fragments[i].text += piece
                if let stock {
                    width = try stock.measure(piece, at: active.size, tail: &word.fragments[i].stockTail)
                }
                word.fragments[i].width += width
            } else {
                var fragment = Fragment(role: role, font: active.font, text: piece, source: source, link: link,
                                        size: active.size, width: width)
                if let stock {
                    width = try stock.measure(piece, at: active.size, tail: &fragment.stockTail)
                    fragment.width = width
                    fragment.needsStockMeasurement = true
                }
                word.fragments.append(fragment)
            }
            word.width += width
            newFragment = false
            piece = ""
            width = 0
        }
        for scalar in text.unicodeScalars {
            // ASCII typesetting does not require a Unicode property table lookup.
            let corkSlot = active.font.isCork ? CorkText.slot(for: scalar) : nil
            let code = corkSlot.map(UInt32.init) ?? scalar.value
            if pendingLiteralHyphen {
                let previous = word.fragments.last
                if !newFragment, previous?.link == link, let tail = previous?.stockTail,
                   let byte = UInt8(exactly: code), case .ligature? = stock?.metrics.pairAction(after: tail.slot, before: byte) {
                    pendingLiteralHyphen = false
                } else { try finishLiteralHyphen() }
            }
            let whitespace = corkSlot == nil && (code < 128 ? code == 32 || (9...13).contains(code) : scalar.properties.isWhitespace)
            if whitespace && !literalSpace {
                if ignoreFollowingSpaces { continue }
                try appendPiece(to: &word)
                try appendInterwordSpace(at: source, factor: spaceFactor)
            } else {
                ignoreFollowingSpaces = false
                if horizontalBoxes.isEmpty { pendingDisplacement = false }
                if !horizontalMode {
                    try startParagraph()
                    horizontalMode = true
                    if !suppressNextIndent && (paragraphIndent != 0 || japaneseParagraphSettingsWereUsed) { appendIndentBox(at: source) }
                    suppressNextIndent = false
                }
                if paragraphParameters.languageID != currentWordLanguage.id { currentWordLanguage = WordLanguage(paragraphParameters) }
                if piece.isEmpty && japaneseParagraphSettingsWereUsed { try beginJapaneseSegment(before: .latin(Int(code))) }
                if piece.isEmpty && word.fragments.isEmpty { word.language = currentWordLanguage }
                let measured: ScaledFace.Glyph?
                if let slot = corkSlot, let metrics = stock?.metrics,
                   let w = metrics.width(of: slot, at: active.size),
                   let h = metrics.height(of: slot, at: active.size),
                   let d = metrics.depth(of: slot, at: active.size) {
                    measured = ScaledFace.Glyph(width: w, height: h, depth: d)
                } else if (32...126).contains(code) { measured = active.glyphs[Int(code) - 32] }
                else { measured = nil }
                guard let glyph = measured else {
                    throw EngineDiagnostic(point: source, reason: "Glyph U+" +
                        String(code, radix: 16, uppercase: true) + " is outside the bundled printable ASCII font profile")
                }
                lastHorizontalGlue = nil
                let sfcode = spaceFactorCodes[code] ?? defaultSpaceFactorCode(code)
                if sfcode != 0 { spaceFactor = sfcode > 1000 && spaceFactor < 1000 ? 1000 : sfcode }
                // The OT1 ring-over-A composite is rlap(mark) followed by
                // an ordinary A. Keep its logical text and overprint together,
                // but retain the original A-to-next-character TFM kern. A
                // group, font change, glue, rule, or explicit kern ends this
                // adjacency just as it does for an ordinary character run.
                if piece.isEmpty, !newFragment, let previous = word.fragments.last,
                   previous.font == active.font, previous.size == active.size,
                   previous.link == link, previous.role == role,
                   let left = previous.encodedGlyph?.followingKernSlot, let stock,
                   case .kern(let raw)? = stock.metrics.pairAction(after: left, before: UInt8(code)) {
                    guard let kern = TeXFontMetrics.scaleFixWord(raw, sizeSP: active.size) else {
                        throw BarenError("Invalid OT1 composite kern")
                    }
                    appendGap(kern, at: source)
                }
                piece.unicodeScalars.append(scalar)
                width += glyph.width
                if code == 45, stock != nil, horizontalBoxes.isEmpty, !nonhyphenatingFonts.contains(active.font) {
                    try appendPiece(to: &word)
                    pendingLiteralHyphen = true
                }
                if stock == nil {
                    word.height = max(word.height, glyph.height)
                    word.depth = max(word.depth, glyph.depth)
                }
            }
        }
        try appendPiece(to: &word)
        nextTextStartsFragment = newFragment
    }

    // Retain the unadjusted horizontal nodes before drawing turns glue into
    // absolute gaps. A later unhbox must be able to change the glue ratio,
    // inspect/remove the real tail, and detach a nested box with its own list.
    // Math conversion, discretionary alternatives, Japanese boundaries and
    // migrated vertical material require additional node metadata; those
    // packed lines keep their existing explicit unpacking boundary.
    private func unpackableParagraphLine(first: Int, end: Int) -> Word? {
        guard first < end,
              let point = words[first..<end].lazy.compactMap({ $0.fragments.first?.source }).first
                ?? packedParagraphSource else { return nil }
        var raw = Word()
        func appendGlue(_ glue: TeXGlue) {
            raw.fragments.append(Fragment(flexGlue: glue, text: "", source: point,
                                          link: nil, size: size, width: glue.widthSP))
            raw.width += glue.widthSP
        }
        let settings = paragraphParameters.lineSettings
        if settings.left != TeXGlue() { appendGlue(settings.left) }
        for i in first..<end {
            let original = words[i]
            // The old paragraph representation does not retain termination
            // surgery for a direct glue-only tail. Do not expose that glue
            // as though it survived TeX's paragraph-end replacement.
            if end == words.count, i + 1 == end, !original.endsWithExplicitPenalty,
               original.fragments.last?.flexGlue != nil,
               !original.packedSpans.contains(where: { $0.key + $0.value.count == original.fragments.count }) {
                return nil
            }
            guard !original.hasUnretainedLeadingMaterial, !original.leadingEndsInKern,
                  original.japaneseBoundary == nil, !original.hasUnboxedJapanese,
                  original.retainedJapaneseTail == nil, original.trailingMathOffAfterDiscretionary == nil,
                  original.verticalAdjustments.isEmpty, !original.endsWithMathPenalty else { return nil }
            if i > first {
                if original.hasLeadingGap {
                    appendGlue(original.leadingGlue)
                }
                for glue in original.additionalLeading { appendGlue(glue) }
            }
            raw.height = max(raw.height, original.height)
            raw.depth = max(raw.depth, original.depth)
            raw.boxNestingDepth = max(raw.boxNestingDepth, original.boxNestingDepth)
            var offset = 0
            while offset < original.fragments.count {
                if let span = original.packedSpans[offset] {
                    guard span.count > 0, offset + span.count <= original.fragments.count else { return nil }
                    raw.packedSpans[raw.fragments.count] = span
                    for fragment in original.fragments[offset ..< offset + span.count] {
                        raw.fragments.append(fragment)
                        raw.width += fragment.width
                    }
                    offset += span.count
                    continue
                }
                let fragment = original.fragments[offset]
                offset += 1
                guard fragment.verticalAdjustment == nil, fragment.japanese == nil,
                      !fragment.endsJapaneseBox, !fragment.isInlineMathBoundary,
                      fragment.formula == nil else { return nil }
                switch fragment.mark {
                case .footnote?, .float?, .pageMark?: return nil
                default: break
                }
                // Empty breaker segments are not TeX kern nodes. A real
                // zero-width kern, indent, glue, or whatsit must survive.
                if fragment.text.isEmpty, fragment.width == 0, !fragment.explicitKern,
                   !fragment.paragraphIndent, fragment.flexGlue == nil,
                   fragment.horizontalPenalty == nil, fragment.verticalRule == nil,
                   fragment.encodedGlyph == nil, fragment.leader == nil, fragment.mark == nil { continue }
                if let prefix = original.leaderPrefixExtents[offset - 1] {
                    raw.leaderPrefixExtents[raw.fragments.count] = prefix
                }
                raw.fragments.append(fragment)
                raw.width += fragment.width
            }
            // A selected penalty disappears at a line break. Penalties
            // inside the line and before the paragraph-end fill remain.
            if original.endsWithExplicitPenalty && (i + 1 < end || end == words.count) {
                raw.fragments.append(Fragment(horizontalPenalty: original.breakPenalty,
                    text: "", source: point, link: nil, size: size, width: 0))
            }
        }
        if end == words.count {
            raw.fragments.append(Fragment(horizontalPenalty: 10_000,
                text: "", source: point, link: nil, size: size, width: 0))
            appendGlue(settings.lastLineFill)
        }
        // TeX appends rightskip even when its width and elasticity are zero.
        appendGlue(settings.right)
        return raw
    }

    private mutating func finishParagraphWords(beforeDisplay: Bool) throws {
        if pendingLiteralHyphen { try finishLiteralHyphen() }
        pendingDisplacement = false
        // LaTeX's \para_end: removes one final glue before \tex_par:D.
        // A lone skip after \noindent therefore produces no line. Two
        // skips, an indent box, or an earlier penalty still leave material.
        if classDocument, horizontalMode, !beforeDisplay, !flushingOuterVerticalBox,
           horizontalBoxes.isEmpty, packedParagraphLines == nil,
           words.isEmpty, word.fragments.count == 1, !word.hasLeadingGap,
           word.additionalLeading.isEmpty, word.discretionary == nil,
           let only = word.fragments.first, only.flexGlue != nil, lastHorizontalGlue != nil {
            try consume(.removeLastGlue(only.source))
        }
        // A leader is still a glue node. TeX replaces the final paragraph
        // glue with its terminating fill, so an unretained tail tile must not
        // paint, contribute its height, or execute its nested whatsits.
        if horizontalBoxes.isEmpty, let tail = word.fragments.last,
           tail.leader != nil, tail.flexGlue != nil {
            try consume(.removeLastGlue(tail.source))
        }
        // A trailing literal space is removed by \par. The preceding JFM
        // boundary survives on the shipped line and participates in justification.
        if word.fragments.isEmpty, let tail = word.retainedJapaneseTail, !words.isEmpty {
            let glue = tail.glue, point = tail.source
            let i = words.count - 1
            words[i].fragments.append(Fragment(flexGlue: glue, text: "", source: point, link: nil, size: size, width: glue.widthSP))
            words[i].width += glue.widthSP
        }
        // File boundaries and control spaces can produce consecutive glue
        // tokens. Paragraph termination replaces just the final glue with its
        // infinite fill: earlier spaces still affect how this line is packed.
        if word.fragments.isEmpty, word.retainedJapaneseTail == nil, lastHorizontalGlue != nil,
           !word.additionalLeading.isEmpty, let source = words.last?.fragments.last?.source {
            word.additionalLeading.removeLast()
            if word.hasLeadingGap || !word.additionalLeading.isEmpty {
                appendGap(0, at: source)
            }
        }
        if word.fragments.isEmpty, let last = words.last, last.discretionary != nil, let point = last.fragments.last?.source {
            // The forced paragraph-end break follows the discretionary, even
            // if the source ends there and the next line only has a post-list.
            appendGap(0, at: point)
        }
        try finishWord()
    }

    private struct RomanMarginPacking {
        let left: Int64
        let right: Int64
        let shortfall: Int64
        let elasticity: LineElasticity

        var adjustment: LineGlueAdjustment { LineGlueAdjustment(shortfallSP: shortfall, elasticity: elasticity) }
    }

    private func selectRomanMarginBreaks(beforeDisplay: Bool, precedingLines: Int)
        throws -> (breaks: ParagraphBreaks, glyphMargins: [LineScoringMargin]?) {
        let settings = paragraphParameters.lineSettings
        guard paragraphParameters.protrusionLevel > 0, !beforeDisplay, !centered,
              !flushingOuterVerticalBox, measuredBoxDepth == 0,
              enclosingLayouts.isEmpty, packedParagraphLines == nil, openFloat == nil, capturingColumnHeading == nil,
              settings.shape.isEmpty, settings.hangingIndentSP == 0, settings.looseness == 0,
              !words[0].hasLeadingGap, words[0].additionalLeading.isEmpty,
              words.allSatisfy({ word in
                  word.packedSpans.isEmpty && word.discretionary == nil && word.hyphenAtBreak == nil &&
                      word.verticalAdjustments.isEmpty && !word.endsWithExplicitPenalty && !word.endsWithMathPenalty &&
                      !word.hasUnretainedLeadingMaterial && !word.leadingEndsInKern && !word.isDiscardableAtLineStart &&
                      word.additionalLeading.isEmpty && !word.fragments.isEmpty &&
                      word.fragments.allSatisfy { fragment in
                          fragment.formula == nil && fragment.encodedGlyph == nil && fragment.japanese == nil &&
                              fragment.mark == nil && fragment.link == nil && fragment.flexGlue == nil &&
                              fragment.verticalRule == nil && fragment.leader == nil && !fragment.explicitKern &&
                              !fragment.paragraphIndent && fragment.shiftedBaselineSP == 0 && !fragment.text.isEmpty
                      }
              }) else {
            throw BarenError("Margin protrusion requires ordinary unindented roman paragraph material")
        }
        var plain = settings
        plain.precedingLines = precedingLines
        let measure = paragraphParameters.paragraphMeasureSP ?? self.measure
        let unsupported = BarenError("Margin protrusion with discretionary, emergency, or overfull line breaking is unsupported")
        guard plain.pretolerance >= 0 else { throw unsupported }
        let segments = lineSegments()
        if paragraphParameters.protrusionLevel == 1 {
            guard let selected = try TeXLineBreaker.firstPass(segments, measureSP: measure, settings: plain) else {
                throw unsupported
            }
            return (selected, nil)
        }
        // No shaping or word traversal in the score loop. All words in
        // this profile have concrete, unchanged glyph edges at any break.
        let glyphMargins = try words.map { word in
            try JobDeadline.check()
            if word.fragments.count == 1 {
                return try romanGlyphMargins(word.fragments[0], before: true, after: true)
            }
            let left = try romanGlyphMargins(word.fragments.first!, before: true, after: false).leftSP
            let right = try romanGlyphMargins(word.fragments.last!, before: false, after: true).rightSP
            return LineScoringMargin(leftSP: left, rightSP: right)
        }
        guard let selected = try TeXLineBreaker.firstPass(segments, measureSP: measure,
                                                          settings: plain, scoringMargins: glyphMargins) else {
            throw unsupported
        }
        return (selected, glyphMargins)
    }

    private func romanGlyphMargins(_ fragment: Fragment, before: Bool, after: Bool) throws -> LineScoringMargin {
        let font = try StockTextFace.select(fragment.font, at: fragment.size)
        // The shaped slot belongs to the TeX font, even when it is virtual.
        // Cork ligatures and high bytes need not have the same glyph IDs in
        // the VF's paint font; those IDs never index the protrusion table.
        let shaped = try font.shape(fragment.text, at: fragment.size)
        guard FontProtrusionCode.supports(font.name), let quad = font.metrics.quad(at: fragment.size), quad >= 0,
              let first = shaped.glyphs.first?.slot, let last = shaped.glyphs.last?.slot else {
            throw EngineDiagnostic(point: fragment.source, reason: "Unsupported margin protrusion edge in font " +
                                   font.name + ": expected OT1 upright Computer Modern roman or stock T1 Times ptmr8t")
        }
        if font.name == PSNFSSTimesFace.ptmr8t.rawValue {
            if let diagnostic = firstLaTeXCaseConversionForTimes { throw diagnostic }
            guard let observeActiveTimesProtrusionEdge else {
                throw EngineDiagnostic(point: fragment.source, reason: "Stock T1 Times margin protrusion requires its document metric observation")
            }
            try observeActiveTimesProtrusionEdge(fragment.size, fragment.source)
        }
        func amount(_ slot: UInt8, right: Bool) -> Int64 {
            let key = FontProtrusionCode(name: font.name, size: fragment.size, slot: slot, right: right)
            return FontProtrusionCode.amount(quad: quad, code: fontProtrusionCodes[key, default: 0])
        }
        return LineScoringMargin(leftSP: before ? amount(first, right: false) : 0,
                                 rightSP: after ? amount(last, right: true) : 0)
    }

    private func packRomanMargins(_ lines: [BrokenLine], glyphMargins: [LineScoringMargin]?) throws -> [RomanMarginPacking] {
        let settings = paragraphParameters.lineSettings
        var start = 0
        return try lines.map { line in
            try JobDeadline.check()
            // Unlike scoring, final line packing uses the actual right
            // glyph before parfillskip even when that glue is nonzero.
            let left = try glyphMargins?[start].leftSP
                ?? romanGlyphMargins(words[start].fragments.first!, before: true, after: false).leftSP
            let right = try glyphMargins?[line.end - 1].rightSP
                ?? romanGlyphMargins(words[line.end - 1].fragments.last!, before: false, after: true).rightSP
            var flex = LineElasticity()
            flex.add(settings.left)
            flex.add(settings.right)
            var natural = settings.left.widthSP + settings.right.widthSP - left - right
            for i in start..<line.end {
                natural += words[i].width
                if i > start {
                    natural += words[i].leadingGlue.widthSP
                    flex.add(words[i].leadingGlue)
                }
            }
            if line.end == words.count {
                natural += settings.lastLineFill.widthSP
                flex.add(settings.lastLineFill)
            }
            start = line.end
            return RomanMarginPacking(left: left, right: right, shortfall: line.measure.widthSP - natural, elasticity: flex)
        }
    }

    @discardableResult
    private mutating func flush(role: String = "body", beforeDisplay: Bool = false) throws -> Int64? {
        try finishParagraphWords(beforeDisplay: beforeDisplay)
        guard !words.isEmpty else {
            if let glue = activeParagraphGlue {
                // An empty paragraph leaves its already contributed parskip
                // on the page; retain its geometry and accumulator exactly.
                pendingVerticalWidth += glue.widthSP
                pendingOutputDepth = min(boxes.last?.depth ?? 0, activeMaxDepth)
                try pendingVerticalFlex.add(glue)
                contributeSpacing()
                previousLine?.paragraphSkip = 0
                activeParagraphGlue = nil
            }
            return nil
        }
        let beginsNewParagraph = !resumesAfterDisplay
        resumesAfterDisplay = false
        horizontalMode = false
        try validate()
        let adjusted: ParagraphBreaks?
        let japanese = japaneseParagraphSettingsWereUsed && words.contains { $0.hasUnboxedJapanese || $0.japaneseBoundary != nil }
        if japanese { try adjustJapaneseParagraph() }
        // With no stored codes there are no margin kerns at any level.
        // Preserve the entire unmodified path, including the default breaker.
        let activeProtrusion = paragraphParameters.protrusionLevel > 0 && !fontProtrusionCodes.isEmpty
        let marginPacking: [RomanMarginPacking]
        if activeProtrusion {
            let (breaks, glyphMargins) = try selectRomanMarginBreaks(beforeDisplay: beforeDisplay,
                                                                    precedingLines: beginsNewParagraph ? 0 : previousParagraphLines)
            adjusted = breaks
            marginPacking = try packRomanMargins(breaks.lines, glyphMargins: glyphMargins)
        } else {
            marginPacking = []
            if japanese || paragraphParameters.usesLineSettings || words.contains(where: {
                $0.endsWithMathPenalty || $0.discretionary != nil || !$0.additionalLeading.isEmpty || $0.fragments.contains(where: \.hasElasticity)
            }) {
                adjusted = try chooseTeXBreaks(precedingLines: beginsNewParagraph ? 0 : previousParagraphLines)
            } else {
                if !exceptions.isEmpty { try insertDiscretionaries(usePatterns: false) }
                adjusted = nil
            }
        }
        let selected = try adjusted?.lines.map(\.end) ?? Self.breakLines(words, measure: measure, hyphenPenalty: penalties.hyphen)
        // The ordinary breaker can replace discretionary alternatives and
        // fold their spelling back together. Those lines remain printable,
        // but their full TeX node lists are not yet available for unpacking.
        let hasUnretainedDiscretionaries = packedParagraphLines != nil && words.contains {
            $0.discretionary != nil || $0.hyphenAtBreak != nil || $0.isAutomaticHyphen
        }
        let ends = try coalesceUnbrokenPieces(at: selected)
        // A packed outer box (including an alignment row) goes through
        // this painter without contributing another paragraph line.
        if !flushingOuterVerticalBox { previousParagraphLines += ends.count }
        if words.contains(where: { $0.discretionary != nil }) { realizeDiscretionaries(at: ends) }
        // post_line_break packages every selected line before it contributes
        // that vertical list to build_page. Later line drawing must not undo
        // an observation made by a custom output routine between those lines.
        if !flushingOuterVerticalBox, let finalEnd = ends.last {
            let finalStart = ends.count > 1 ? ends[ends.count - 2] : 0
            var first = finalStart
            if finalStart > 0 {
                while first < finalEnd && words[first].isDiscardableAtLineStart { first += 1 }
            }
            let settings = paragraphParameters.lineSettings
            var elasticity = LineElasticity()
            var natural = settings.left.widthSP + settings.right.widthSP + settings.lastLineFill.widthSP
            elasticity.add(settings.left)
            elasticity.add(settings.right)
            elasticity.add(settings.lastLineFill)
            for i in first..<finalEnd {
                natural += words[i].width
                if i > first {
                    natural += words[i].gapBefore
                    elasticity.add(words[i].leadingGlue)
                    for glue in words[i].additionalLeading {
                        natural += glue.widthSP
                        elasticity.add(glue)
                    }
                }
                for fragment in words[i].fragments { fragment.addElasticity(to: &elasticity) }
            }
            let width = adjusted?.lines.last?.measure.widthSP ?? measure
            if let packed = marginPacking.last {
                observeBoxPacking?(.known(try packed.elasticity.packingBadness(shortfallSP: packed.shortfall, hasNodes: true)))
            } else {
                observeBoxPacking?(.known(try elasticity.packingBadness(shortfallSP: width - natural, hasNodes: true)))
            }
        }
        let hasOuterAdjustments = packedParagraphLines == nil && words.contains { word in
            word.fragments.contains { fragment in
                fragment.verticalAdjustment.map { outerParagraphAdjustments[$0] != nil } ?? false
            }
        }
        if hasOuterAdjustments {
            guard !hasFloatingMaterial, columnFootnotes.isEmpty,
                  !words.contains(where: { word in word.fragments.contains(where: { fragment in
                      switch fragment.mark { case .footnote?, .float?: return true; default: return false }
                  }) }) else {
                throw BarenError("Outer paragraph vertical adjustments with floating material or insertions are unsupported")
            }
        }
        extractsOuterLineMigrations = hasOuterAdjustments
        defer {
            extractsOuterLineMigrations = false
            outerLineMigrations.removeAll(keepingCapacity: true)
        }
        // Breaking or migrating a line may run the output routine. Finish
        // each step before allocating the next step's local material.
        func breakBeforeLine(_ number: Int, start: Int) throws -> Int64 {
            var verticalPenalty: Int64 = 0
            if number > 0 {
                var penalty = penalties.interline
                if compactHandout && chapterHeading && penalty == PageBreakCost.forbidden {
                    // A wrapped chapter title can be taller than a small handout slot.
                    // Leave room for the class's club/widow additions so this remains
                    // a costly but legal break, rather than exceeding 10,000 again.
                    penalty = 9_000
                }
                if words[start - 1].hyphenAtBreak != nil || words[start - 1].discretionary != nil { penalty += penalties.broken }
                if number == 1 { penalty += penalties.club }
                if number == ends.count - 1 { penalty += beforeDisplay ? penalties.displayWidow : penalties.widow }
                verticalPenalty = penalty
                var selectedHere = false
                // A migrated penalty or glue can already separate the line
                // from its next baseline skip. Only a preceding box permits
                // a new glue breakpoint when there is no interline penalty.
                if penalty != 0 || (glueBreakAllowed && !words[start - 1].lineBreakStarred && words[start - 1].lineBreakExtra == nil) {
                    selectedHere = try considerBreak(penalty, atGlue: penalty == 0, hasNativePenaltyNode: penalty != 0)
                }
                if recordsNativeColumnNodes, penalty != 0, !boxes.isEmpty {
                    nativeColumnNodes.append(.penalty(selectedHere ? PageBreakCost.forbidden : penalty))
                }
            }
            return verticalPenalty
        }

        typealias PreparedLine = (words: ArraySlice<Word>, outerBox: StoredHorizontalBox?, height: Int64, depth: Int64)
        func prepareLine(start: Int, end: Int) throws -> PreparedLine {
            let line = words[start..<end]
            // A contributed box has exact TeX dimensions, including negative
            // register edits. Word extents describe painted fragments and
            // clamp against zero; using them would invent baseline glue.
            let outerBox = flushingOuterVerticalBox ? nativeOuterStoredBox?.box : nil
            let height = outerBox?.height ?? (line.lazy.map(\.height).max() ?? 0)
            let depth = outerBox?.depth ?? (line.lazy.map(\.depth).max() ?? 0)
            if let prev = previousLine, !needPage {
                // TeX appends all lines using the baseline skip in force at
                // paragraph end. In a tight line it inserts 1 pt of line glue.
                let distance = nextBaselineDistance(depth: prev.depth, height: height)
                cursor = prev.baseline + prev.paragraphSkip + distance
            }
            try ensurePage()
            if !hasBody {
                // TeX's first baseline is at topskip, unless the first
                // box itself is taller. Its ink must fit above its baseline.
                // A starred leading space inserts a zero-height rule. In a fresh
                // internal vertical list its restored prevdepth suppresses interline glue.
                let afterSpace = openFloat != nil || capturingColumnHeading != nil
                    ? height : baselineDistance(previousDepth: 0, height: height)
                cursor = topSpacing.map { top + $0 + afterSpace } ?? firstBaseline(height: height)
                topSpacing = nil
                if cursor > min(top - firstBaselineOffset + textHeight, paperHeight - depth), warnings.count < 100 {
                    warnings.append("Overfull first line vertically on page " + String(pages.count))
                }
            }
            cursor += pendingVerticalWidth
            return (line, outerBox, height, depth)
        }

        func paintLine(_ number: Int, start: Int, end: Int, verticalPenalty: Int64,
                       prepared: PreparedLine) throws -> Int64 {
            let (line, outerBox, height, depth) = prepared
            let boxStart = currentCut()
            let flex = try nextFlex(height: height, paragraph: number == 0 && beginsNewParagraph)
            if number == 0 { activeParagraphGlue = nil }
            pendingVerticalWidth = 0
            pendingOutputDepth = 0
            lastVerticalGlue = nil
            observeVerticalNode(1)
            pendingVerticalFlex = PageFlex()
            contributedSpacing = (0, 0)
            let margins = activeProtrusion ? marginPacking[number] : nil
            var adjustment = margins?.adjustment ?? adjusted?.lines[number].adjustment
            let lineMeasure = adjusted?.lines[number].measure ?? LineMeasure(indentSP: 0, widthSP: measure)
            if packedParagraphLines != nil { packingLine = Word() }
            if capturesNativeLines,
               packedParagraphLines == nil, enclosingLayouts.isEmpty || retainsFloatNodes,
               !flushingOuterVerticalBox || nativeOuterBoxRaw != nil || nativeOuterStoredBox != nil {
                if !flushingOuterVerticalBox || nativeOuterStoredBox == nil {
                    capturedNativeLine = Word()
                    capturedNativeLineOrigin = left + lineMeasure.indentSP
                }
                if recordsNativeColumnNodes {
                    appendNativeInterlineGlue(height: height, previousDepth: previousLine?.depth)
                }
            }
            lineMigrations.beginLine()
            defer { lineMigrations.endLine() }
            var x = left + lineMeasure.indentSP + (try adjustment?.width(of: paragraphParameters.lineSettings.left) ?? 0)
            x -= margins?.left ?? 0
            var first = start
            if start > 0 {
                while first < end && words[first].isDiscardableAtLineStart { first += 1 }
            }
            let rawLine = packedParagraphLines != nil && !hasUnretainedDiscretionaries
                ? unpackableParagraphLine(first: first, end: end) : nil
            if centered {
                var width: Int64 = 0
                for i in first..<end {
                    width += words[i].width
                    if i > first {
                        width += words[i].gapBefore
                        for glue in words[i].additionalLeading { width += glue.widthSP }
                    }
                }
                x += (measure - width + 1) / 2
            }
            for i in first..<end {
                if i > first {
                    if words[i].independentlyRoundedJapaneseGlue {
                        var single = adjusted?.lines[number].adjustment
                        x += try single?.width(of: words[i].leadingGlue) ?? words[i].gapBefore
                    } else { x += try adjustment?.width(of: words[i].leadingGlue) ?? words[i].gapBefore }
                    for glue in words[i].additionalLeading { x += try adjustment?.width(of: glue) ?? glue.widthSP }
                }
                var cursor = DVIBoxCursor()
                let track = trackDVIBoxes && packingLine == nil && !words[i].packedSpans.isEmpty
                for (index, original) in words[i].fragments.enumerated() {
                    let tag = track ? try cursor.box(at: index, in: words[i]) : nil
                    let runStart = tag == nil ? 0 : (pages.last?.runs.count ?? 0)
                    let ruleStart = tag == nil ? 0 : (pages.last?.rules.count ?? 0)
                    var fragment = original
                    fragment.resolveRule(height: height, depth: depth)
                    if fragment.formula != nil, var live = adjustment {
                        try fragment.packInlineMath(using: &live)
                        adjustment = live
                    }
                    let width = try fragment.flexGlue.flatMap { try adjustment?.width(of: $0) } ?? fragment.width
                    if let leader = fragment.leader { try drawLeader(leader, from: x, width: width, role: role, point: fragment.source) }
                    else { try drawFragment(fragment, at: x, role: role) }
                    if let tag, let page = pages.indices.last {
                        for r in runStart..<pages[page].runs.count { pages[page].runs[r].dviBox = tag }
                        for r in ruleStart..<pages[page].rules.count { pages[page].rules[r].dviBox = tag }
                    }
                    x += width
                }
            }
            if end < words.count, let hyphen = words[end - 1].hyphenAtBreak {
                if packedParagraphLines != nil { try drawFragment(hyphen, at: x, role: role) }
                if capturedNativeLine != nil {
                    // The ordinary path emits this glyph directly, so retain
                    // it here without calling drawFragment and painting twice.
                    let localX = x - capturedNativeLineOrigin
                    let gap = localX - capturedNativeLine!.width
                    if gap != 0 {
                        capturedNativeLine!.fragments.append(Fragment(text: "", source: hyphen.source,
                            link: nil, size: size, width: gap))
                    }
                    capturedNativeLine!.fragments.append(hyphen)
                    capturedNativeLine!.width = localX + hyphen.width
                }
                let run = GlyphRun(text: hyphen.text, xSP: x, ySP: cursor, sizeSP: hyphen.size,
                                   advanceSP: hyphen.width, role: role, link: hyphen.link, source: hyphen.source,
                                   fontFace: hyphen.font == .regular ? nil : hyphen.font)
                pages[pages.count - 1].appendRun(run)
                x += hyphen.width
            }
            if var packed = packingLine {
                let width = lineMeasure.indentSP + lineMeasure.widthSP
                if width != packed.width, let point = packed.fragments.last?.source ?? packedParagraphSource {
                    packed.fragments.append(Fragment(text: "", source: point, link: nil, size: size, width: width - packed.width))
                }
                packed.width = width
                packed.height = height
                packed.depth = depth
                packedParagraphLines?.append(packed)
                rawPackedParagraphLines.append(rawLine)
                packedParagraphPenalties.append(verticalPenalty)
                packingLine = nil
            }
            if let captured = capturedNativeLine {
                capturedNativeLine = nil
                let actualMeasure = flushingOuterVerticalBox ? LineMeasure(indentSP: 0, widthSP: captured.width) : lineMeasure
                try deliverNativeLine(captured, measure: actualMeasure, height: height, depth: depth,
                                      penalty: verticalPenalty, raw: nativeOuterBoxRaw, marginPacked: activeProtrusion,
                                      source: line.lazy.compactMap { $0.fragments.first?.source }.first)
            }
            if recordsNativeColumnNodes, flushingOuterVerticalBox, let material = nativeOuterStoredBox {
                guard ends.count == 1 else {
                    throw BarenError("A stored outer box was split into multiple native lines")
                }
                nativeColumnNodes.append(.box(material))
            }
            if let margins {
                x -= margins.right
                if end == words.count { x += try adjustment?.width(of: paragraphParameters.lineSettings.lastLineFill) ?? 0 }
                x += try adjustment?.width(of: paragraphParameters.lineSettings.right) ?? 0
            }
            let lastWidth = x - left
            let excess = x - left - lineMeasure.indentSP - lineMeasure.widthSP
            if excess > 0 && warnings.count < 100 {
                warnings.append("Overfull line on page \(pages.count), \(excess) sp")
            }
            let extent: Int64
            if let outerBox {
                extent = outerBox.width + outerBox.horizontalShift + (nativeOuterStoredBox?.shift ?? 0)
            } else {
                extent = flushingOuterVerticalBox ? lastWidth : lineMeasure.indentSP + lineMeasure.widthSP
            }
            let running = outerBox?.hasRunningRuleWidth == true && height + depth > 0
            boxes.append(PageBox(start: boxStart, baseline: cursor, height: height, depth: depth,
                                 cumulativeFlex: flex, widthContribution: running ? nil : extent))
            glueBreakAllowed = true
            hasBody = true
            previousDepthOverride = nil
            previousLine = (cursor, depth, 0)
            lastBodyDepth = depth
            cursor += max(0, leading)
            return lastWidth
        }

        func migrateLine(endingAt end: Int) throws {
            // Preserve the stock admission phases for now. Read the mark
            // boundary before a note can ship and rebase the current page.
            let events = lineMigrations.events
            let markCount = lineMigrations.hasFloats ? (runningMarks[pages.count - 1]?.count ?? 0) : 0
            // Footnote placement may rebase a page and replay retained marks.
            // Preserve the tail selected by this line's actual migration order.
            let migratedTail = observedVerticalNodeType
            let migratedBoxMaterial = observedVerticalBoxMaterial
            let migratedPenalty = observedVerticalPenalty
            for event in events {
                if case let .footnote(note) = event.mark { try admitFootnote(note) }
            }
            observeVerticalNode(migratedTail, material: migratedBoxMaterial, penalty: migratedPenalty)
            // Pending floats are visible during the entire note pass, but
            // are no longer pending when the first float is admitted.
            lineMigrations = PaintedLineMigrations()
            for event in events {
                if case let .float(box) = event.mark {
                    try admitFloat(box, verticalCall: false, laterMarks: markCount - event.marksBefore)
                }
            }
            // TeX migrates adjustment lists after the containing line, in
            // their original order with marks. A forced penalty may ship the
            // page here; later lines are still in `words` and remain intact.
            let migrations = outerLineMigrations
            outerLineMigrations.removeAll(keepingCapacity: true)
            for migration in migrations {
                switch migration {
                case let .adjustment(id, point):
                    guard let nodes = outerParagraphAdjustments.removeValue(forKey: id) else {
                        throw EngineDiagnostic(point: point, reason: "Missing outer paragraph vertical adjustment")
                    }
                    for node in nodes {
                        switch node {
                        case let .glue(glue):
                            try insertVerticalGlue(glue)
                            // The paragraph's build_page includes glue
                            // migrated with its final line. Unlike a standalone
                            // vertical skip it is visible to the next read,
                            // even if no following penalty consumes it.
                            contributeSpacing()
                        case let .mark(mark, source):
                            addMark(.pageMark(.tex(mark)), source: source)
                        case let .spacer(snapshot):
                            let box = snapshot.box
                            // Even an empty hbox has a synthetic gap after packing.
                            // Check its raw list so a zero-width overprint cannot slip through.
                            guard box.verticalList != nil || rawStoredBoxes[box.material]?.fragments.isEmpty == true else {
                                throw EngineDiagnostic(point: point, reason: "Nonempty outer adjustment spacers are unsupported")
                            }
                            let previous = previousDepthOverride ?? previousLine?.depth ?? -1000 * sp
                            try appendReturnedOutputBox(box, writes: [:], at: point)
                            previousDepthOverride = previous
                        case let .zeroHeightRule(id):
                            // The adjustment does not change prev_depth
                            // for the next baseline in the paragraph.
                            let previous = previousDepthOverride ?? previousLine?.depth ?? -1000 * sp
                            let rule = StoredHorizontalBox(id: id, mathDirection: false, material: id, writes: [],
                                representedVerticalNodeType: 3, hasRunningRuleWidth: true,
                                width: 0, height: 0, depth: 0)
                            try appendReturnedOutputBox(rule, writes: [:], at: point)
                            previousDepthOverride = previous
                        case let .penalty(penalty):
                            // LaTeX reserves values below -10000 for its special
                            // output protocol (holdpg, clearpage and insertions).
                            // A custom routine owns their meaning. An earlier
                            // adjustment can globally restore the standard
                            // routine, so check its current value here.
                            if penalty < -10_000, customOutputAt == nil, !boxes.isEmpty {
                                throw EngineDiagnostic(point: point,
                                    reason: "LaTeX special output penalties in an outer paragraph vertical adjustment are unsupported")
                            }
                            lastVerticalGlue = nil
                            try insertVerticalPenalty(penalty)
                        }
                    }
                case let .mark(mark, point): addMark(mark, source: point)
                }
            }
            let breakWord = words[end - 1]
            if breakWord.lineBreakStarred { try insertVerticalPenalty(10_000) }
            if let extra = breakWord.lineBreakExtra { try insertVerticalGlue(extra) }
        }

        var start = 0
        var lastWidth: Int64 = 0
        for (number, end) in ends.enumerated() {
            let penalty = try breakBeforeLine(number, start: start)
            let line = try prepareLine(start: start, end: end)
            lastWidth = try paintLine(number, start: start, end: end, verticalPenalty: penalty, prepared: line)
            try migrateLine(endingAt: end)
            start = end
        }
        previousLine?.paragraphSkip = paragraphSkip
        cursor += paragraphSkip
        word = Word()
        words.removeAll(keepingCapacity: true)
        return lastWidth
    }

    // Keep a whole unbroken word in one searchable SVG/PDF text run. Only
    // join pieces of the same original text fragment; retain macro origins,
    // links and font changes at their boundaries.
    private mutating func coalesceUnbrokenPieces(at ends: [Int]) throws -> [Int] {
        guard words.contains(where: { $0.isAutomaticHyphen }) else { return ends }
        var merged: [Word] = []
        var lineEnds: [Int] = []
        var start = 0
        for end in ends {
            for i in start..<end {
                let next = words[i]
                guard i > start && words[i-1].isAutomaticHyphen else { merged.append(next); continue }
                var current = merged.removeLast()
                for (partIndex, part) in next.fragments.enumerated() {
                    if let last = current.fragments.last, !last.text.isEmpty, !part.text.isEmpty,
                       (fontProfile == .computerModern && next.prefixWidth != nil
                        ? partIndex == 0 : last.source == part.source),
                       last.link == part.link, last.font == part.font,
                       last.size == part.size, last.role == part.role {
                        let n = current.fragments.count-1
                        if fontProfile == .computerModern {
                            let offset = current.fragments[n].text.utf8.count
                            if (last.origins.last?.point ?? last.source) != part.source {
                                current.fragments[n].origins.append((offset: offset, point: part.source))
                            }
                            current.fragments[n].origins += part.origins.map { (offset: offset+$0.offset, point: $0.point) }
                        }
                        current.fragments[n].text += part.text
                        current.fragments[n].width += part.width
                    } else { current.fragments.append(part) }
                }
                if fontProfile == .computerModern {
                    current.width = 0
                    for n in current.fragments.indices {
                        var fragment = current.fragments[n]
                        if !fragment.text.isEmpty {
                            let selected = try StockTextFace.select(fragment.font, at: fragment.size)
                            fragment.width = try selected.shape(fragment.text, at: fragment.size).width
                            current.fragments[n] = fragment
                        }
                        current.width += fragment.width
                    }
                } else { current.width += next.width }
                current.height = max(current.height, next.height)
                current.depth = max(current.depth, next.depth)
                current.isAutomaticHyphen = next.isAutomaticHyphen
                current.hyphenAtBreak = next.hyphenAtBreak
                current.lineBreakExtra = next.lineBreakExtra
                current.lineBreakStarred = next.lineBreakStarred
                current.breakPenalty = next.breakPenalty
                current.endsWithExplicitPenalty = next.endsWithExplicitPenalty
                merged.append(current)
            }
            lineEnds.append(merged.count)
            start = end
        }
        words = merged
        return lineEnds
    }

    // Materialise only the alternatives selected by the paragraph breaker.
    // Kept material supplies line height/depth as well as advance and ink.
    private mutating func realizeDiscretionaries(at ends: [Int]) {
        let breaks = Set(ends.dropLast())
        for i in words.indices {
            if i > 0, breaks.contains(i), let id = words[i - 1].discretionary?.after, let post = storedBoxes[id] {
                // A nonempty post-list precedes the original continuation, so
                // leading glue that would otherwise be discarded is retained.
                let point = words[i].fragments[0].source
                let glues = [words[i].leadingGlue] + words[i].additionalLeading
                let retained = glues.map { Fragment(flexGlue: $0, text: "", source: point, link: nil, size: size, width: $0.widthSP) }
                words[i].fragments = post.fragments + retained + words[i].fragments
                words[i].width += post.width + glues.reduce(0) { $0 + $1.widthSP }
                words[i].height = max(words[i].height, post.height)
                words[i].depth = max(words[i].depth, post.depth)
                words[i].emptyDiscardableSegment = false
            }
            guard let disc = words[i].discretionary,
                  let id = breaks.contains(i + 1) ? disc.before : disc.replacement,
                  let part = storedBoxes[id] else { continue }
            words[i].fragments += part.fragments
            words[i].width += part.width
            words[i].height = max(words[i].height, part.height)
            words[i].depth = max(words[i].depth, part.depth)
        }
    }

    private func lineSegments() -> [LineSegment] {
        words.map { word in
            var internalGlue = LineElasticity()
            for fragment in word.fragments { fragment.addElasticity(to: &internalGlue) }
            var natural = word.prefixWidth ?? word.width
            var penalty = word.hyphenAtBreak == nil ? word.breakPenalty : penalties.hyphen
            var preWidth = word.hyphenAdjustment ?? word.hyphenAtBreak?.width
            var postWidth: Int64?
            if let lists = word.discretionary {
                let replacement = lists.replacement.flatMap { storedBoxes[$0]?.width } ?? 0
                natural += replacement
                preWidth = (lists.before.flatMap { storedBoxes[$0]?.width } ?? 0) - replacement
                postWidth = lists.after.flatMap { storedBoxes[$0]?.width }
                penalty = lists.before == nil ? penalties.explicitHyphen : penalties.hyphen
            }
            return LineSegment(widthSP: natural, leading: word.leadingGlue, internalGlue: internalGlue, additionalLeading: word.additionalLeading,
                               penalty: penalty, hyphenWidthSP: preWidth, postBreakWidthSP: postWidth, automaticHyphen: word.isAutomaticHyphen,
                               discretionaryStart: word.discretionaryStart, discardableAtLineStart: word.isDiscardableAtLineStart)
        }
    }

    private mutating func chooseTeXBreaks(precedingLines: Int) throws -> ParagraphBreaks {
        var settings = paragraphParameters.lineSettings
        settings.precedingLines = precedingLines
        let width = paragraphParameters.paragraphMeasureSP ?? measure
        if settings.pretolerance >= 0,
           let plain = try TeXLineBreaker.firstPass(lineSegments(), measureSP: width, settings: settings) { return plain }
        try insertDiscretionaries(usePatterns: true)
        settings.pretolerance = -1
        return try TeXLineBreaker.breakLines(lineSegments(), measureSP: width, settings: settings)
    }

    // Minimum squared unused width, no final-line penalty. Overlong single words
    // remain visible with diagnostics. This is a bounded ragged-right profile.
    private static func breakLines(_ words: [Word], measure: Int64, hyphenPenalty: Int64) throws -> [Int] {
        guard !words.isEmpty else { return [] }
        // The quadratic scan needs four scalars. Reading fragments and source
        // positions in this loop drags several cache lines through each candidate.
        struct Candidate {
            let width, gap, penalty, hyphenWidth: Int64
        }
        let candidates = words.map { word in
            Candidate(width: word.width, gap: word.gapBefore,
                      penalty: word.hyphenAtBreak == nil ? word.breakPenalty : hyphenPenalty,
                      hyphenWidth: word.hyphenAtBreak?.width ?? 0)
        }
        var cost = Array(repeating: Double.infinity, count: words.count + 1)
        var next = Array(repeating: 0, count: words.count)
        cost[words.count] = 0
        for i in words.indices.reversed() {
            try JobDeadline.check()
            var occupied: Int64 = 0
            var found = false
            for j in i..<min(words.count, i + 512) {
                let point = candidates[j]
                let breakPenalty = point.penalty
                occupied += point.width + (j == i ? 0 : point.gap)
                if occupied > measure, found { break }
                let final = j + 1 == words.count
                if !final, breakPenalty >= PageBreakCost.forbidden { continue }
                let width = occupied + (final ? 0 : point.hyphenWidth)
                let rest = Double(measure - width) / Double(sp)
                let overflow = width > measure
                var demerits = overflow ? 1.0e12 + rest * rest : (final ? 0 : rest * rest)
                if !final, abs(breakPenalty) < PageBreakCost.forbidden {
                    // TeX adds p squared for a discouraged horizontal break
                    // and subtracts it for an encouraged one.
                    demerits += Double(breakPenalty * abs(breakPenalty))
                }
                let candidate = demerits + cost[j + 1]
                if candidate <= cost[i] { cost[i] = candidate; next[i] = j + 1 }
                found = true
                if !final, breakPenalty <= -PageBreakCost.forbidden { break }
            }
            if next[i] == 0 { throw BarenError("Unbreakable paragraph segment exceeds 512 words") }
        }
        var result: [Int] = []
        var i = 0
        while i < words.count { i = next[i]; result.append(i) }
        return result
    }
}

extension ParagraphLayout {
    // A native-column helper uses the same EngineJob, but must not consume
    // its suspended outer page while executing real TeX box primitives.
    var isMeasuringNativeColumnBox: Bool {
        measuredBoxDepth > 0 || packedParagraphLines != nil || !enclosingLayouts.isEmpty
    }

    // Drain output returns before the suspended input token or paragraph
    // continues. A forced break is handed back to ship's loop, so a routine
    // that returns its own box cannot recurse on the Swift call stack.
    private mutating func replayReturnedOutputContributions() throws
        -> (point: PageBreakPoint, dimensions: StandardOutputDimensions)? {
        guard returnedOutputContributionIndex < returnedOutputContributions.count else { return nil }
        let wasHorizontal = horizontalMode
        let previousReplay = replayingReturnedOutput
        horizontalMode = false
        replayingReturnedOutput = true
        returnedOutputBreak = nil
        defer { horizontalMode = wasHorizontal; replayingReturnedOutput = previousReplay }
        while returnedOutputContributionIndex < returnedOutputContributions.count {
            try JobDeadline.check()
            let node = returnedOutputContributions[returnedOutputContributionIndex]
            returnedOutputContributionIndex += 1
            switch node {
            case let .box(box, writes, source):
                try appendReturnedOutputBox(box, writes: writes, at: source)
            case .glue(let glue, let leader): try insertVerticalGlue(glue, leader: leader)
            case .kern(let amount):
                lastVerticalGlue = nil
                observeVerticalNode(12)
                if !boxes.isEmpty {
                    pendingBreakBeforeKern = (amount, pendingOutputDepth)
                    if recordsNativeColumnNodes { nativeColumnNodes.append(.kern(amount)) }
                    pendingVerticalWidth += amount
                    pendingOutputDepth = min(boxes.last?.depth ?? 0, activeMaxDepth)
                    glueBreakAllowed = true
                }
            case .penalty(let value): try insertVerticalPenalty(value)
            case let .mark(.anchor(name), source):
                guard !name.isEmpty, anchorNames.insert(name).inserted else {
                    throw EngineDiagnostic(point: source, reason: "Empty or duplicate destination in returned output")
                }
                try placeVerticalDestination(name, at: source)
            case let .mark(mark, source): addMark(mark, source: source)
            }
            if let next = returnedOutputBreak {
                returnedOutputBreak = nil
                return next
            }
        }
        returnedOutputContributions.removeAll(keepingCapacity: true)
        returnedOutputContributionIndex = 0
        // The source glue or penalty which fired output still follows
        // this material. It provides lookahead for a returned final kern.
        contributeSpacing()
        return nil
    }

    private mutating func appendReturnedOutputBox(_ box: StoredHorizontalBox,
        writes: [Int: Int], at source: SourcePoint) throws {
        try ensurePage()
        let first = boxes.isEmpty
        let baseline = first ? firstBaseline(height: box.height)
            : boxes.last!.baseline + boxes.last!.depth + pendingVerticalWidth + box.height
        let flex = try first ? topFlex() : boxes.last!.cumulativeFlex + pendingVerticalFlex
        let start = currentCut()
        let running = box.hasRunningRuleWidth && box.height + box.depth > 0
        var content: BarenPage
        if running {
            // An output routine can unbox its page and return the rule
            // ahead of untouched source contributions. Its provisional vbox
            // has zero width, so reserve ink directly at the new baseline.
            guard box.representedVerticalNodeType == 3, box.writes.isEmpty else {
                throw EngineDiagnostic(point: source, reason: "Invalid returned horizontal rule")
            }
            content = BarenPage(widthSP: 0, heightSP: 0)
            content.rules.append(PageRule(xSP: 0, ySP: -box.height,
                                          widthSP: 0, heightSP: box.height + box.depth))
        } else {
            content = try storedBoxPage(box, role: "body", allowNavigation: true)
        }
        for anchor in content.anchors {
            guard !anchor.id.isEmpty, anchorNames.insert(anchor.id).inserted else {
                throw EngineDiagnostic(point: source, reason: "Empty or duplicate destination in a returned output box")
            }
        }
        for index in content.rules.indices {
            if let id = content.rules[index].deferredIO {
                guard let replacement = writes[id] else {
                    throw EngineDiagnostic(point: source, reason: "A returned output box contains an unowned stream operation")
                }
                content.rules[index].deferredIO = replacement
            }
        }
        let page = pages.count - 1
        pages[page].appendContents(of: content, x: left + box.horizontalShift, y: baseline)
        let operations = try box.writes.map { id -> Int in
            guard let replacement = writes[id] else {
                throw EngineDiagnostic(point: source, reason: "Missing returned output box operation")
            }
            return replacement
        }
        pendingIO[page, default: []].append(contentsOf: operations)
        if recordsNativeColumnNodes {
            if first { nativeColumnNodes.append(.glue(nativeTopSkip(height: box.height))) }
            nativeColumnNodes.append(.box(NativeStoredBoxMaterial(box: box,
                pendingOperations: operations, source: source, writeMapping: writes)))
        }
        boxes.append(PageBox(start: start, baseline: baseline, height: box.height, depth: box.depth,
                             cumulativeFlex: flex, widthContribution: running ? nil : box.width + box.horizontalShift))
        pendingVerticalWidth = 0
        pendingOutputDepth = 0
        lastVerticalGlue = nil
        pendingVerticalFlex = PageFlex()
        contributedSpacing = (0, 0)
        hasBody = true
        glueBreakAllowed = true
        previousLine = (baseline, box.depth, 0)
        cursor = baseline + max(0, leading)
        lastBodyDepth = box.depth
        observeVerticalNode(box.representedVerticalNodeType ?? 1, material: box.material)
    }

    private func nativeColumnMeasurementLayout() throws -> ParagraphLayout {
        var child = try internalVerticalBox(width: measure)
        child.enclosingLayouts.removeAll()
        child.leading = leading
        child.lineSkip = lineSkip
        child.lineSkipLimit = lineSkipLimit
        child.paragraphIndent = paragraphIndent
        child.paragraphSkip = paragraphSkip
        // Box measurement retains its own text width, but a direct shipout
        // from a custom output routine needs the actual physical paper.
        child.paperWidth = paperWidth
        child.paperHeight = paperHeight
        child.pdfMedia = pdfMedia
        child.savedPageNumbers = savedPageNumbers
        child.nativeCustomPhysicalPageOffset = physicalShipoutCount
        return child
    }

    // A fresh layout carries only the physical frame and running-material
    // state. It never retains the suspended page, contribution list or output
    // callbacks. Box material is adopted from the live executor at shipout.
    private func nativeStandardOutputFrameLayout() throws -> ParagraphLayout {
        var frame = try nativeColumnMeasurementLayout()
        frame.textWidth = textWidth
        frame.textHeight = textHeight
        frame.columnMargins = columnMargins
        frame.left = left
        frame.top = top
        frame.firstBaselineOffset = firstBaselineOffset
        frame.footSkip = footSkip
        frame.headSeparation = headSeparation
        frame.twoSided = twoSided
        frame.footerSize = footerSize
        frame.header = header
        frame.frenchRunningHeads = frenchRunningHeads
        frame.classDocument = classDocument
        frame.usesTopSkip = usesTopSkip
        frame.classHead = classHead
        frame.onceClassHead = onceClassHead
        frame.pageStyle = pageStyle
        frame.onceStyle = onceStyle
        frame.onceStyleCommand = onceStyleCommand
        frame.unsupportedHead = unsupportedHead
        frame.onceHeadError = onceHeadError
        frame.normalRunningFont = normalRunningFont
        frame.slantedRunningFont = slantedRunningFont
        frame.slantedRunningSize = slantedRunningSize
        frame.outerFolioPrefix = outerFolioPrefix
        frame.onceOuterFolioPrefix = onceOuterFolioPrefix
        frame.plainRunningFont = plainRunningFont
        frame.plainSize = plainSize
        frame.plainFolioError = plainFolioError
        frame.pageStyleInk = pageStyleInk
        frame.oncePlainRunningFont = oncePlainRunningFont
        frame.oncePlainSize = oncePlainSize
        frame.oncePlainFolioError = oncePlainFolioError
        frame.pageFormat = pageFormat
        frame.lastRunningMark = lastRunningMark
        frame.changedPlainFields = changedPlainFields
        frame.packClassHead = packClassHead
        return frame
    }

    private mutating func adoptNativeStandardOutputFrameState(_ frame: ParagraphLayout) {
        lastRunningMark = frame.lastRunningMark
        onceStyle = frame.onceStyle
        onceStyleCommand = frame.onceStyleCommand
        onceClassHead = frame.onceClassHead
        onceOuterFolioPrefix = frame.onceOuterFolioPrefix
        oncePlainSize = frame.oncePlainSize
        oncePlainRunningFont = frame.oncePlainRunningFont
        oncePlainFolioError = frame.oncePlainFolioError
    }

    mutating func composeNativeCustomStandardPage(_ box: StoredHorizontalBox?,
        material: ParagraphLayout, writes: [Int], replacements: [Int: Int],
        allowNavigation: Bool, destinationsAtWrites: [Int: String],
        number: Int64, marks: TeXMarkSnapshot, dimensions: StandardOutputDimensions,
        physicalCount: Int) throws -> (BarenPage, StandardOutputTransition) {
        guard pages.isEmpty, columnWidth == nil, enclosingLayouts.isEmpty else {
            throw BarenError("Invalid detached standard physical frame")
        }
        // This connection transports TeX mark snapshots. Legacy preformatted
        // running strings cannot be reconstructed from a discarded source
        // page, nor replayed after @outputpage aliases firstmark to botmark.
        let style = onceStyle ?? pageStyle
        if style == .headings, (onceStyle == nil ? classHead : effectiveOnceHead) == nil {
            throw BarenError("Legacy running marks inside custom standard output are unsupported")
        }
        if style == .plain, (onceStyle == .plain ? onceOuterFolioPrefix : outerFolioPrefix) != nil {
            throw BarenError("Legacy running marks inside custom standard output are unsupported")
        }
        adoptNativeColumnMaterial(material)
        pageNumber = number
        shippedPages = physicalCount
        nativeCustomPhysicalPageOffset = 0
        texMarks = marks
        needPage = true
        try ensurePage(preparingFloats: false)
        if let box {
            var body = try storedBoxPage(box, role: "body", allowNavigation: allowNavigation,
                                         destinationsAtWrites: destinationsAtWrites)
            for index in body.rules.indices {
                if let id = body.rules[index].deferredIO {
                    guard let replacement = replacements[id] else {
                        throw BarenError("A standard output box contains an unowned stream operation")
                    }
                    body.rules[index].deferredIO = replacement
                }
            }
            pages[0].appendContents(of: body, x: left, y: top - firstBaselineOffset + box.height)
        }
        pendingIO[0] = writes
        // The packed body already owns all marks and skips. No native page
        // builder is started and no @makecol or wrapper is run a second time.
        try shipPage(at: 0, dimensions: dimensions, outputStarted: true,
                     nativeColumnDimensions: (box?.height ?? 0, box?.depth ?? 0),
                     resolvedMarks: marks)
        let transitions = takeStandardOutputTransitions()
        guard let transition = transitions.first(where: \.ships),
              transitions.filter(\.ships).count == 1 else {
            throw BarenError("Detached standard frame did not produce exactly one physical page")
        }
        let page = pages.removeLast()
        shippedPages = 0
        needPage = true
        return (page, transition)
    }

    mutating func appendNativeCustomStandardPage(_ page: BarenPage, number: Int64) throws {
        guard pages.count == shippedPages, canCaptureExplicitOutput, pages.count < 4096 else {
            throw BarenError("Unprocessed material before a custom standard physical page")
        }
        pages.append(page)
        shippedPages += 1
        assignPageNumber(number, localDepth: nil)
    }

    func nativeCustomOutputPages() throws -> [BarenPage] {
        guard pages.count == shippedPages, canCaptureExplicitOutput else {
            throw BarenError("Unprocessed physical material in a custom native output handoff")
        }
        return pages
    }

    private mutating func adoptNativeColumnMaterial(_ measured: ParagraphLayout) {
        storedBoxes = measured.storedBoxes
        rawStoredBoxes = measured.rawStoredBoxes
        storedFragmentCount = measured.storedFragmentCount
        faces = measured.faces
        fontParameters = measured.fontParameters
    }

    // The final clearpage penalty fires with a real empty vbox in box 255.
    // The float vboxes belong to the defer list, never to that empty box.
    // Transfer both lists before entering the live helper. No provisional
    // paint or delayed operation from the native placer may ship as well.
    mutating func transferDeferredFloatOutput(write: Int, box: StoredHorizontalBox, at source: SourcePoint) throws {
        guard canTransferDeferredFloats, let applyNativeCustomOutput else {
            throw EngineDiagnostic(point: source, reason: "Cannot transfer the pending float column")
        }
        if let problem = deferredFloatTransferProblem { throw problem }
        let queues = NativeFloatQueues(top: topFloats.compactMap(\.nativeBox),
                                      bottom: bottomFloats.compactMap(\.nativeBox),
                                      deferred: deferredFloats.compactMap(\.nativeBox))
        let skip = nativeTopSkip(height: box.height)
        let goal = verticalPageSize ?? bodyColumnHeight
        let dimensions = try StandardOutputDimensions(goal: goal, total: skip.widthSP + box.height,
                                                      shrink: topFlex().shrink)
        texMarks.advance(pendingMarks.compactMap { if case .pageMark(.tex(let m)) = $0 { return m }; return nil })
        var nodes = pendingMarks.map { NativeColumnNode.mark($0, source) }
        nodes += [.mark(.write(write), source), .glue(skip),
                  .box(NativeStoredBoxMaterial(box: box, pendingOperations: [], source: source))]
        // Check the retained nodes against the actual provisional paint in
        // the same order in which the registers are exposed to @doclearpage.
        let destinations = deferredFloatDestinations
        let column = NativeColumnMaterial(nodes: nodes, destinations: destinations, goal: goal,
            maximumDepth: activeMaxDepth, outputPenalty: -10_001, selectedBoxCount: 1, hasFloatingMaterial: true,
            entry: StandardOutputEntry(number: pageNumber, marks: texMarks, firstColumn: true,
                penalty: -10_001, dimensions: dimensions, hasFloatingMaterial: true),
            hasLivePageOverride: hasLivePageOverride,
            measurementLayout: try nativeColumnMeasurementLayout(),
            standardFrameLayout: try nativeStandardOutputFrameLayout(), floatQueues: queues)
        detachPendingMarks()
        resetColumnFloats()
        deferredFloats.removeAll(keepingCapacity: true)
        let output = try applyNativeCustomOutput(column)
        guard output.returnedMaterial.isEmpty, output.customOutputAt == customOutputAt,
              let frame = output.standardFrameLayout, !output.pages.isEmpty else {
            throw EngineDiagnostic(point: source, reason: "Unsupported returned material in deferred float output")
        }
        guard pages.count + output.pages.count <= 4096 else { throw BarenError("Page limit exceeded") }
        // The helper may have moved, discarded or duplicated any box.
        // Only destinations on physical pages belong to this document.
        anchorNames.subtract(destinations)
        for page in output.pages {
            for anchor in page.anchors {
                guard !anchor.id.isEmpty, anchorNames.insert(anchor.id).inserted else {
                    throw EngineDiagnostic(point: source,
                        reason: "Empty or duplicate destination in deferred float output: " + anchor.id)
                }
            }
        }
        pages += output.pages
        shippedPages += output.pages.count
        adoptNativeColumnMaterial(output.material)
        adoptNativeStandardOutputFrameState(frame)
        pageNumber = output.pageNumber
        savedPageNumbers = output.material.savedPageNumbers
        try setDimension("maxdepth", output.maximumDepth)
        verticalPageSize = output.verticalPageSize
        clearPageHistory()
        previousDepthOverride = 0
        for (mark, point) in output.returnedPrefix { addMark(mark, source: point) }
    }

    private mutating func deliverNativeLine(_ original: Word, measure: LineMeasure,
                                            height: Int64, depth: Int64, penalty: Int64, raw: Word? = nil,
                                            marginPacked: Bool = false, source fallbackSource: SourcePoint? = nil,
                                            display: (x: Int64, baseline: Int64)? = nil) throws {
        guard capturesNativeLines else { return }
        let capturedNativeLineMigrations = lineMigrations.nativeMarks
        if display != nil, !capturedNativeLineMigrations.isEmpty {
            throw BarenError("A display cannot inherit migrations from an undelivered paragraph line")
        }
        // A mark-only paragraph still contributes an empty line box after
        // its marks migrate. Keep the source of that original horizontal
        // list instead of treating its empty painted contents as missing.
        guard let source = original.fragments.first?.source ?? fallbackSource else {
            throw BarenError("A captured native line has no source material")
        }
        var line = original
        if line.width != measure.widthSP {
            line.fragments.append(Fragment(text: "", source: source, link: nil,
                                           size: size, width: measure.widthSP - line.width))
        }
        line.width = measure.widthSP
        line.height = height
        line.depth = depth
        let writes = line.fragments.flatMap(\.deferredOperationIDs)
        let profile = fontProfile
        let snapshotFaces = faces
        let snapshotParameters = fontParameters
        let packet = NativeParagraphLineMaterial(width: line.width, height: height, depth: depth,
            shift: measure.indentSP, source: source, precedingPenalty: penalty,
            deferredOperations: writes, migrations: capturedNativeLineMigrations,
            originX: display?.x ?? capturedNativeLineOrigin, baseline: display?.baseline ?? cursor,
            pageIndex: pages.count - 1) { [line, raw] id, destination in
                guard !marginPacked else {
                    throw EngineDiagnostic(point: source, reason: "Reusing native line material with margin protrusion is unsupported")
                }
                guard id >= 0, destination.storedBoxes[id] == nil, destination.rawStoredBoxes[id] == nil else {
                    throw EngineDiagnostic(point: source, reason: "Native paragraph line material ID is already in use")
                }
                guard destination.fontProfile == profile else {
                    throw EngineDiagnostic(point: source, reason: "Native paragraph line font profile does not match its measurement layout")
                }
                let retainedFragments = line.fragments.count + (raw?.fragments.count ?? 0)
                guard retainedFragments <= 1_000_000 - destination.storedFragmentCount else {
                    throw EngineDiagnostic(point: source, reason: "Stored box material limit exceeded")
                }
                destination.faces.merge(snapshotFaces) { current, _ in current }
                destination.fontParameters.merge(snapshotParameters) { _, original in original }
                destination.storedBoxes[id] = line
                destination.rawStoredBoxes[id] = raw
                destination.storedFragmentCount += retainedFragments
                return StoredHorizontalBox(id: id, material: id, writes: writes,
                    rawWrites: raw?.fragments.flatMap(\.deferredOperationIDs) ?? [],
                    precedingPenalty: penalty, width: line.width, height: height, depth: depth)
            }
        if captureNativeColumnLines != nil { nativeColumnLines.append(packet) }
        if recordsNativeColumnNodes {
            nativeColumnNodes.append(.line(packet))
            for mark in capturedNativeLineMigrations {
                // admitFloat will insert its actual box at the placement
                // point, or keep it on a separately guarded queue.
                if case .float = mark { continue }
                nativeColumnNodes.append(.mark(mark, source))
            }
        }
        try captureNativeParagraphLine?(packet)
    }

    private mutating func appendNativeInterlineGlue(height: Int64, previousDepth: Int64?) {
        guard !boxes.isEmpty else {
            if !retainsFloatNodes { nativeColumnNodes.append(.glue(nativeTopSkip(height: height))) }
            return
        }
        let depth = previousDepthOverride ?? previousDepth ?? 0
        guard depth > -1000 * sp else { return }
        let natural = leading - depth - height
        let useLineSkip = natural < lineSkipLimit
        let glue = pageGlues[useLineSkip ? "lineskip" : "baselineskip"]
            ?? TeXGlue(widthSP: useLineSkip ? lineSkip : leading)
        nativeColumnNodes.append(.glue(TeXGlue(widthSP: useLineSkip ? glue.widthSP : natural,
                                               stretch: glue.stretch, shrink: glue.shrink)))
    }

    private func nativeTopSkip(height: Int64) -> TeXGlue {
        let skip = pageGlues["topskip"] ?? TeXGlue(widthSP: usesTopSkip ? firstBaselineOffset : top)
        return TeXGlue(widthSP: max(0, skip.widthSP - height), stretch: skip.stretch, shrink: skip.shrink)
    }

    // Paragraphs in an internal vertical list use the same breaker, Japanese
    // boundary processing, font metrics and glue settings as the outer page.
    // Preserve their line boxes separately so unboxing never rebreaks text.
    private mutating func beginPackedParagraph(at source: SourcePoint) throws {
        let width = paragraphParameters.paragraphMeasureSP ?? measure
        guard width > 0 else { throw EngineDiagnostic(point: source, reason: "A packed paragraph requires a positive measure") }
        var child = try internalVerticalBox(width: width)
        child.packedParagraphLines = []
        child.rawPackedParagraphLines = []
        child.packedParagraphSource = source
        child.classDocument = classDocument
        child.paperHeight = 16_383 * sp
        child.textHeight = child.paperHeight
        child.usesTopSkip = false
        child.leading = leading
        child.lineSkip = lineSkip
        child.lineSkipLimit = lineSkipLimit
        child.paragraphIndent = paragraphIndent
        child.centered = centered
        self = child
    }

    private mutating func endPackedParagraph(firstID: Int) throws {
        try flush()
        guard let lines = packedParagraphLines, var enclosing = enclosingLayouts.popLast() else {
            throw BarenError("Unbalanced paragraph capture in a vertical box")
        }
        guard rawPackedParagraphLines.count == lines.count else {
            throw BarenError("Packed paragraph node lists do not match their line boxes")
        }
        guard shippedPages == 0 else { throw BarenError("Paragraph inside vertical box exceeds the permitted height") }
        enclosing.rawStoredBoxes = rawStoredBoxes
        enclosing.storedBoxes = storedBoxes
        enclosing.storedFragmentCount = storedFragmentCount
        // Paragraph capture is not a TeX group. A font switch (or the end
        // of one) inside it also selects the face for the next paragraph.
        enclosing.face = face
        enclosing.faces = faces
        enclosing.leading = leading
        enclosing.measuredParagraphLines = []
        for (index, line) in lines.enumerated() {
            let id = firstID + index
            let raw = rawPackedParagraphLines[index]
            enclosing.storedFragmentCount += line.fragments.count + (raw?.fragments.count ?? 0)
            guard enclosing.storedFragmentCount <= 1_000_000 else { throw BarenError("Stored box material limit exceeded") }
            enclosing.storedBoxes[id] = line
            enclosing.rawStoredBoxes[id] = raw
            let writes = line.fragments.flatMap(\.deferredOperationIDs)
            enclosing.measuredParagraphLines.append(StoredHorizontalBox(id: id, material: id, writes: writes,
                rawWrites: raw?.fragments.flatMap(\.storedOperationIDs) ?? [],
                precedingPenalty: packedParagraphPenalties[index], trailingAdjustments: line.verticalAdjustments,
                width: line.width, height: line.height, depth: line.depth))
        }
        self = enclosing
    }

    private mutating func beginFloat(_ placement: FloatPlacement, _ source: SourcePoint) throws {
        guard openFloat == nil else { throw EngineDiagnostic(point: source, reason: "Nested float") }
        try prepareFloatColumn()
        if !placement.spanning { nextLimits = placement.nextColumn }
        let retain = recordsNativeColumnNodes && !placement.spanning
        // A package may change columnwidth without changing the physical
        // frame. Use the same live width as the float's hsize assignment.
        let width = placement.boxWidth ?? (placement.spanning ? textWidth : measure)
        guard width > 0 else { throw EngineDiagnostic(point: source, reason: "Invalid float box width") }
        self = try internalVerticalBox(width: width)
        retainsFloatNodes = retain
        openFloat = (placement, source, nil, nil)
    }

    /// Both float bodies and full-width introductions are inner vertical lists.
    /// The page builder for the outer columns resumes after measuring the box.
    private func internalVerticalBox(width: Int64) throws -> ParagraphLayout {
        var child = try Self.start(profile: fontProfile, japaneseOutput: japaneseOutput)
        child.enclosingLayouts = [self]
        child.observeBoxPacking = observeBoxPacking
        child.classDocument = true
        child.textWidth = width
        child.paperWidth = width
        child.left = 0
        child.top = 0
        child.paperHeight = 4000 * sp
        child.textHeight = child.paperHeight
        child.usesTopSkip = true
        child.paragraphParameters = paragraphParameters
        child.pageGlues = pageGlues
        child.penalties = penalties
        child.exceptions = exceptions
        child.spaceFactorCodes = spaceFactorCodes
        child.rawStoredBoxes = rawStoredBoxes
        child.storedBoxes = storedBoxes
        child.storedFragmentCount = storedFragmentCount
        child.face = face
        child.faces = faces
        child.fontParameters = fontParameters
        child.fontProtrusionCodes = fontProtrusionCodes
        child.pageNumber = pageNumber
        child.japaneseParagraphSettings = japaneseParagraphSettings
        child.japaneseParagraphSettingsWereUsed = japaneseParagraphSettingsWereUsed
        child.nonhyphenatingFonts = nonhyphenatingFonts
        return child
    }

    private mutating func finishColumnHeading() throws {
        guard let point = capturingColumnHeading, var outer = enclosingLayouts.popLast() else {
            throw BarenError("Full-width column heading close without an opening")
        }
        try flush()
        if pages.isEmpty { try ensurePage() }
        guard pages.count == 1, shippedPages == 0 else {
            throw EngineDiagnostic(point: point, reason: "Full-width column heading exceeds its vertical box")
        }
        let height = (boxes.last.map { $0.baseline + $0.depth } ?? 0) + pendingVerticalWidth
        outer.rawStoredBoxes = rawStoredBoxes
        outer.storedBoxes = storedBoxes
        outer.storedFragmentCount = storedFragmentCount
        try resolveOuterRules(in: boxes.count, on: 0)
        outer.columnHeading = (pages[0], height, pendingIO[0] ?? [], runningMarks[0] ?? [])
        for anchor in pages[0].anchors {
            guard outer.anchorNames.insert(anchor.id).inserted else { throw BarenError("Duplicate anchor in full-width column heading: " + anchor.id) }
        }
        // The full-width introduction ends a naturally packed vbox before
        // any resulting outer-page output is allowed to run.
        observeBoxPacking?(.known(0))
        if outer.bodyColumnHeight < outer.leading * 5 / 2 {
            if outer.warnings.count < 100 { outer.warnings.append("Full-width column heading too tall on page " + String(outer.pageNumber)) }
            try outer.completePendingSheet()
        }
        self = outer
    }

    private mutating func packFloatBox() throws {
        guard let (placement, source, _, innerNodeCount) = openFloat, !enclosingLayouts.isEmpty else {
            throw BarenError("Float close without matching beginning")
        }
        try flush()
        if pages.isEmpty { try ensurePage() }
        guard pages.count == 1, shippedPages == 0 else {
            throw EngineDiagnostic(point: source, reason: "Float exceeds the vertical box extent")
        }
        // The kernel's zero skip precedes both the final class action and
        // outer aftergroup tokens. A later line or rule can restore depth.
        // The admission code only handles depth zero. Do not silently
        // fold this depth into the height visible through the register.
        let zeroDepthThrough = openFloat?.zeroDepthThrough
        if let zeroDepthThrough, boxes.count > zeroDepthThrough, let last = boxes.last, last.depth != 0 {
            throw EngineDiagnostic(point: source, reason: "Nonzero depth in late float material is unsupported")
        }
        let height = (boxes.last.map { $0.baseline + $0.depth } ?? 0) + pendingVerticalWidth
        var enclosing = enclosingLayouts.removeLast()
        // Register scopes live in EngineJob. Its monotonically assigned material
        // IDs remain unique when a global box survives this inner vertical list.
        enclosing.rawStoredBoxes = rawStoredBoxes
        enclosing.storedBoxes = storedBoxes
        enclosing.storedFragmentCount = storedFragmentCount
        guard height <= enclosing.textHeight else {
            throw EngineDiagnostic(point: source, reason: "Float exceeds the column height")
        }
        guard enclosing.anchorNames.isDisjoint(with: anchorNames) else {
            throw EngineDiagnostic(point: source, reason: "Duplicate float anchor")
        }
        enclosing.anchorNames.formUnion(anchorNames)
        enclosing.warnings += warnings
        let naturalWidth = try resolveOuterRules(in: boxes.count, on: 0)
        var box = TypesetFloat(material: pages[0], height: height, placement: placement, noBreak: false,
                               writes: pendingIO[0] ?? [], source: source, naturalWidth: naturalWidth)
        if retainsFloatNodes, let register = placement.register {
            let count = nativeColumnNodes.reduce(0) { n, node in
                switch node {
                case .line, .box: return n + 1
                default: return n
                }
            }
            if count != boxes.count {
                nativeColumnNodes.append(.unsupported("The in-text float contains an unrepresented child box"))
            }
            // Older event streams did not emit the body boundary.
            if zeroDepthThrough == nil { nativeColumnNodes.append(.glue(TeXGlue())) }
            box.innerNodeCount = innerNodeCount
            box.nativeBox = NativeFloatBox(children: nativeColumnNodes, height: height,
                source: source, operations: box.writes, register: register)
        }
        let waiting = enclosing.deferredFloats.count + enclosing.topFloats.count + enclosing.bottomFloats.count
        guard waiting < 1024 else { throw BarenError("Too many pending floats") }
        // @endfloatbox closes an actual natural vbox. A following special
        // output may change the observation again while admitting the float.
        observeBoxPacking?(.known(0))
        enclosing.packedFloat = box
        self = enclosing
    }

    private mutating func endFloat(noBreak: Bool) throws {
        // Old event streams represented closure and submission by one event.
        if packedFloat == nil { try packFloatBox() }
        guard var box = packedFloat else { throw BarenError("Missing closed float") }
        packedFloat = nil
        box.noBreak = noBreak
        if horizontalMode {
            let followsSpace = lastHorizontalGlue != nil
            addMark(.float(box), source: box.source)
            if followsSpace { ignoreFollowingSpaces = true }
        } else {
            try admitFloat(box, verticalCall: true)
        }
    }

    private func negatedVerticalGlue(_ glue: TeXGlue) -> TeXGlue {
        TeXGlue(widthSP: -glue.widthSP,
            stretch: .init(amountSP: -glue.stretch.amountSP, order: glue.stretch.order),
            shrink: .init(amountSP: -glue.shrink.amountSP, order: glue.shrink.order))
    }

    // Special output assigns vsize from colroom before the held material
    // reaches build_page again. A manually shortened vsize only governs the
    // initial cut, never a fresh penalty following an admitted here-float.
    private mutating func restoreFloatColumnGoal() {
        verticalPageSize = roomBeforeReservations == nil ? nil : currentColumnRoom
        guard !needPage else { return }
        if roomBeforeReservations != nil { columnPackingGoal = currentColumnRoom - footnoteReserve }
        pageGoal = columnPackingGoal
        bestCandidate = nil
        bestCost = PageBreakCost.awful
        for (i, candidate) in candidates.enumerated() {
            let cost = score(candidate)
            if cost <= bestCost { bestCost = cost; bestCandidate = i }
        }
    }

    // LaTeX (ltfloat.dtx, end@float) contributes two special penalties.
    // The first holds the current page. The second returns its original
    // list and places the float. Each
    // output advances TeX's mark registers. With no page box the first
    // penalty is discarded, so the dummy box triggers just one output.
    private mutating func advanceFloatMarks(laterMarks: Int) {
        if needPage || pages.isEmpty {
            texMarks.advance(pendingMarks.compactMap { if case .pageMark(.tex(let m)) = $0 { return m }; return nil })
            return
        }
        let held = (runningMarks[pages.count - 1] ?? []).dropLast(max(0, laterMarks))
        advanceTeXMarks(held)
        // An insertion by itself freezes page parameters but still
        // discards the initial penalty until a box has contributed.
        if !boxes.isEmpty {
            texMarks.advance(EmptyCollection<TeXPageMark>())
        }
    }

    private mutating func admitFloat(_ box: TypesetFloat, verticalCall: Bool, laterMarks: Int = 0) throws {
        observeVerticalNode(nil)
        // The float's special penalty can fire an earlier ordinary break
        // and carry the caller to a column where its note fits. Do not
        // queue a synthetic zero penalty for replay: if the note still
        // needs a split it could wrongly ship before the float is placed.
        while let note = columnFootnotes.last, let position = note.splitAfterBox {
            let probe = PageBreakPoint(cut: currentCut(), penalty: 0, trailingWidth: pendingVerticalWidth,
                                       trailingFlex: pendingVerticalFlex, contributedDepth: pendingOutputDepth)
            guard score(probe) == PageBreakCost.awful, let bestCandidate, bestCost < PageBreakCost.awful,
                  candidates[bestCandidate].cut.boxes > 0, candidates[bestCandidate].cut.boxes < position,
                  candidates[bestCandidate].cut.footnotes == 0 else {
                throw EngineDiagnostic(point: note.source, reason: "Float placement after a split insertion is unsupported")
            }
            try ship(at: candidates[bestCandidate], observedAt: probe)
            try prepareFloatColumn()
        }
        // A migrated float contributes its special penalty after the line.
        // As for a vertical call, an overfull page may have to break before
        // deciding which column owns this box and its pending operations.
        if let last = boxes.last, total(at: last) + pendingVerticalWidth > pageGoal {
            try considerBreak(0)
            try prepareFloatColumn()
        }
        // With a held page the first special penalty set vsize to
        // maxdimen. With no boxes that penalty was discarded.
        let specialGoal: Int64 = !boxes.isEmpty
            ? 1_073_741_823 : verticalPageSize ?? (bodyColumnHeight - topReserve - bottomReserve)
        advanceFloatMarks(laterMarks: laterMarks)
        let p = box.placement
        if p.spanning {
            deferredFloats.append(box)
            try recordFloatPlacement()
            return
        }
        let flexible = p.options.contains("!")
        let preceding = boxes.last
        let priorBottom = preceding.map { $0.baseline + $0.depth } ?? top - firstBaselineOffset
        let natural = priorBottom - (top - firstBaselineOffset) + pendingVerticalWidth
        let minimumText = columnWidth == nil ? p.minimumText : bodyColumnHeight * p.minimumTextRatio / 65536
        let used = max(natural, inTextFloatHeight + (flexible ? 0 : minimumText))
        let limits = columnLimits ?? p.nextColumn
        let blocked = deferredFloats.contains { $0.placement.type == p.type }
        let atBottom = bottomFloats.contains { $0.placement.type == p.type }
        let liveStart = try needsLiveColumnStart?() == true
        if customOutputAt != nil || liveStart, applyNativeCustomOutput != nil {
            guard let requireStockFloatOutput, p.register != nil, columnFootnotes.isEmpty else {
                throw EngineDiagnostic(point: box.source, reason: "Custom float placement requires a single-column register without pending insertions")
            }
            try requireStockFloatOutput(preceding != nil, verticalCall, box.source)
        }
        if p.register != nil {
            // A nonempty page is first held by the kernel. The following
            // dummy box triggers the placement output even at page top.
            if preceding != nil {
                standardOutputTransitions.append(StandardOutputTransition(penalty: -10_004, ships: false, writes: []))
            }
            standardOutputTransitions.append(StandardOutputTransition(penalty: verticalCall ? -10_003 : -10_002,
                                                                      ships: false, writes: []))
        }
        let count = admittedFloatCount
        let available = currentColumnRoom - footnoteReserve
        if blocked || !hasFloatSlot(count, limit: limits.totalCount, forced: flexible) {
            if let register = p.register { try deferStockFloatRegister?(register, box.source) }
            deferredFloats.append(box)
            try finishMarginPlacement(goal: specialGoal, noBreak: holdHeadingBreak || box.noBreak)
            return
        }
        guard p.options.contains("h"), !atBottom,
              used + p.inTextSep.widthSP + box.height < available else {
            let afterHereTest = p.options.contains("h") && !atBottom ? used + p.inTextSep.widthSP : used
            if !reserveAtMargin(box, used: afterHereTest, mayMoveHereToTop: false) {
                if let register = p.register { try deferStockFloatRegister?(register, box.source) }
                deferredFloats.append(box)
            }
            try finishMarginPlacement(goal: specialGoal, noBreak: holdHeadingBreak || box.noBreak)
            return
        }

        try ensurePage()
        let page = pages.count - 1
        let gap = hasBody ? p.inTextSep.widthSP : max(0, firstBaselineOffset - box.height)
        let y = priorBottom + pendingVerticalWidth + gap
        let cut = currentCut()
        if recordsNativeColumnNodes {
            if hasBody {
                appendFloatPenalty(noBreak: holdHeadingBreak || box.noBreak)
                nativeColumnNodes.append(.glue(p.inTextSep))
            } else {
                nativeColumnNodes.append(.glue(nativeTopSkip(height: box.height)))
            }
            if let native = box.nativeBox { nativeColumnNodes.append(.inTextFloat(native)) }
            else { nativeColumnNodes.append(.unsupported("Missing original in-text float material")) }
        }
        var flex = (preceding?.cumulativeFlex ?? PageFlex()) + pendingVerticalFlex
        if hasBody { try flex.add(p.inTextSep) }
        pages[page].appendContents(of: box.material, x: left, y: y)
        pendingIO[page, default: []].append(contentsOf: box.writes)
        let bottom = y + box.height
        boxes.append(PageBox(start: cut, baseline: bottom, height: box.height, depth: 0,
                             cumulativeFlex: flex, widthContribution: box.naturalWidth,
                             preservedPreviousDepth: previousDepthOverride ?? preceding?.outerPreviousDepth ?? previousLine?.depth))
        hasBody = true
        // A here-float consumes the heading's no-break state just as the
        // kernel's addtocurcol does before appending the float box.
        cancelHeadingIndentSuppression()
        inTextKinds.append(p.type)
        consumeFloatQuota()
        if let register = p.register {
            try admitInTextFloatRegister?(register, inTextRegisters)
            inTextRegisters.append(register)
        }
        // The kernel adds the box and both intextsep skips to
        // @textfloatsheight before admitting the next float in this column.
        inTextFloatHeight += box.height + 2 * p.inTextSep.widthSP
        // The output routine inserts the box between lines but preserves the
        // outer paragraph's prevdepth, including across an explicit page break.
        previousLine = (bottom - lastBodyDepth, lastBodyDepth, verticalCall ? paragraphSkip : 0)
        // A legal penalty precedes the trailing in-text separation. If the
        // page breaks here, TeX discards that glue at the next page's top.
        pendingVerticalWidth = 0
        pendingOutputDepth = 0
        // The inserted float and its output cycle consume the old vertical
        // tail. A following addvspace cannot remove glue from before the box.
        lastVerticalGlue = nil
        pendingVerticalFlex = PageFlex()
        contributedSpacing = (0, 0)
        let crowded = needsEmptyColumn
        try recordFloatPlacement(crowdedGoal: crowded ? specialGoal : nil, clearsHeadingNoBreak: box.noBreak)
        let selectedHere = try considerBreak(penalties.interline, hasNativePenaltyNode: true)
        if recordsNativeColumnNodes, !boxes.isEmpty {
            nativeColumnNodes.append(.penalty(selectedHere ? PageBreakCost.forbidden : penalties.interline))
        }
        guard !needPage else { return }
        if recordsNativeColumnNodes {
            nativeColumnNodes.append(.glue(p.inTextSep))
            if verticalCall {
                let skip = pageGlues["parskip"] ?? TeXGlue(widthSP: paragraphSkip)
                nativeColumnNodes.append(.glue(negatedVerticalGlue(skip)))
            }
        }
        pendingVerticalWidth = p.inTextSep.widthSP - (verticalCall ? paragraphSkip : 0)
        pendingOutputDepth = min(boxes.last?.depth ?? 0, activeMaxDepth)
        pendingVerticalFlex = PageFlex()
        try pendingVerticalFlex.add(p.inTextSep)
        if verticalCall, let parSkipGlue = pageGlues["parskip"] {
            var cancellation = PageFlex()
            try cancellation.add(parSkipGlue)
            pendingVerticalFlex = pendingVerticalFlex - cancellation
        }
        // On return from the float output routine TeX runs the builder
        // before the caller can observe (or change) the page registers.
        contributeSpacing()
        // The penalty already provided this cut. Neither following glue node
        // introduces a second break that retains the in-text gap on page one.
        glueBreakAllowed = false
        cursor = bottom + p.inTextSep.widthSP
        if crowded, try ejectCrowdedFloatColumn(goal: specialGoal, afterHere: true) { try prepareFloatColumn() }
    }

    // The held list was unboxed in a fresh output group. Its prevdepth
    // is ignored, so addpenalty cancels just the last nonzero skip.
    private mutating func appendFloatPenalty(noBreak: Bool) {
        if !noBreak, case .glue(let skip, _)? = nativeColumnNodes.last, skip.widthSP != 0 {
            nativeColumnNodes.append(.glue(negatedVerticalGlue(skip)))
            nativeColumnNodes.append(.penalty(penalties.interline))
            nativeColumnNodes.append(.glue(skip))
        } else {
            nativeColumnNodes.append(.penalty(noBreak ? PageBreakCost.forbidden : penalties.interline))
        }
    }

    private mutating func reserveAtMargin(_ box: TypesetFloat, used: Int64, mayMoveHereToTop: Bool) -> Bool {
        let p = box.placement
        let limits = columnLimits ?? p.nextColumn
        let hereOnly = p.options.filter { $0 != "!" } == "h"
        let permitTop = p.options.contains("t") || (mayMoveHereToTop && hereOnly)
        let flexible = p.options.contains("!")
        let count = admittedFloatCount
        guard hasFloatSlot(count, limit: limits.totalCount, forced: flexible) else { return false }
        let topGap = topFloats.isEmpty ? p.textSep.widthSP : p.floatSep.widthSP
        let bottomGap = bottomFloats.isEmpty ? p.textSep.widthSP : p.floatSep.widthSP
        let available = currentColumnRoom - footnoteReserve
        let topAttempt = permitTop && hasFloatSlot(topFloats.count, limit: limits.topCount, forced: flexible)
        let required = used + box.height + (topAttempt ? topGap : 0)
        if topAttempt && !inTextKinds.contains(p.type) && !bottomFloats.contains(where: { $0.placement.type == p.type }),
           required < available, flexible || topReserve + box.height < limits.topLimit {
            topFloats.append(box)
            consumeFloatQuota(.top)
            topReserve += topGap + box.height
        } else if p.options.contains("b"), required + bottomGap < available,
                  hasFloatSlot(bottomFloats.count, limit: limits.bottomCount, forced: flexible),
                  flexible || bottomReserve + box.height < limits.bottomLimit {
            bottomFloats.append(box)
            consumeFloatQuota(.bottom)
            bottomReserve += bottomGap + box.height
        } else { return false }
        if !needPage {
            pageGoal = min(bodyColumnHeight, paperHeight - (top - firstBaselineOffset)) - topReserve - bottomReserve - footnoteReserve
            columnPackingGoal = pageGoal
            bestCandidate = nil
            bestCost = PageBreakCost.awful
            for (i, candidate) in candidates.enumerated() {
                let cost = score(candidate)
                if cost <= bestCost { bestCost = cost; bestCandidate = i }
            }
        }
        return true
    }

    private mutating func placeMarginalFloats(at page: Int, breakPoint: PageBreakPoint?) throws {
        let topBoxes = topFloats, bottomBoxes = bottomFloats
        guard !topBoxes.isEmpty || !bottomBoxes.isEmpty else { return }
        let body = pages[page]
        var placed = BarenPage(widthSP: body.widthSP, heightSP: body.heightSP)
        let above = try FloatListMetrics(topBoxes, active: floatGlues)
        let below = try FloatListMetrics(bottomBoxes, active: floatGlues)
        let last = breakPoint.flatMap { $0.cut.boxes > 0 ? boxes[$0.cut.boxes - 1] : nil }
        let pageTop = top - firstBaselineOffset
        let bodyHeight = packedBodyHeight(last, at: breakPoint, ifEmpty: 0)
        var bodyFlex = (last?.cumulativeFlex ?? PageFlex()) + (breakPoint?.trailingFlex ?? PageFlex())
        if breakPoint?.bottomFill == true { bodyFlex.fil += sp }
        var noteFlex = PageFlex()
        if let skip = outputFootnoteSkip {
            try noteFlex.add(skip)
            for note in columnFootnotes { try note.addUnboxedGlue(to: &noteFlex) }
        }
        var all = above.flex + bodyFlex + below.flex + noteFlex
        if raggedBottom { all.fil += 7 }
        var topFlex = PageFlex()
        try topFlex.add(columnTopGlue)
        all = all + topFlex
        let adjustment = PageGlueSet(delta: packedColumnHeight - columnTopGlue.widthSP - above.height
            - bodyHeight - outputFootnoteHeight - below.height, flex: all)

        var position = pageTop + columnTopGlue.widthSP, prefix = topFlex
        for (i, box) in topBoxes.enumerated() {
            if i > 0 { position += above.floatGap.widthSP; try prefix.add(above.floatGap) }
            placed.appendContents(of: box.material, x: left, y: try position + adjustment.offset(prefix))
            position += box.height
        }
        // The page packer has already applied the cumulative stretch to the body.
        placed.appendContents(of: body, x: 0, y: above.height)
        position = pageTop + columnTopGlue.widthSP + above.height + bodyHeight
        prefix = topFlex + above.flex + bodyFlex
        if !japaneseOutput {
            position += outputFootnoteHeight
            prefix = prefix + noteFlex
        }
        for (i, box) in bottomBoxes.enumerated() {
            let gap = i == 0 ? below.textGap : below.floatGap
            position += gap.widthSP
            try prefix.add(gap)
            placed.appendContents(of: box.material, x: left, y: try position + adjustment.offset(prefix))
            position += box.height
        }
        pendingIO[page] = topBoxes.flatMap(\.writes) + (pendingIO[page] ?? []) + bottomBoxes.flatMap(\.writes)
        pages[page] = placed
    }

    private mutating func updateSpanningLimits(_ limits: FloatColumnLimits) throws {
        // The kernel chooses floats as soon as the previous sheet ships.
        // Finish that decision before a later assignment changes the limits.
        try prepareSpanningPage()
        spanningLimits = limits
        if !enclosingLayouts.isEmpty {
            try enclosingLayouts[enclosingLayouts.count - 1].updateSpanningLimits(limits)
        }
    }

    // A spanning figure cannot use a column already under construction. At
    // the next physical page, the kernel tests a full-width float page first,
    // then admits top floats in order without overtaking a waiting sibling.
    private mutating func reserveSpanningFloats() {
        let waiting = deferredFloats
        deferredFloats.removeAll(keepingCapacity: true)
        var blocked: Set<Int64> = []
        for box in waiting {
            let p = box.placement
            let flexible = p.options.contains("!")
            let limits = spanningLimits ?? p.nextColumn
            let room = (flexible ? textHeight : limits.topLimit) - spanningReserve
            let permitsTop = p.options.contains("t") || p.options.filter { $0 != "!" } == "h"
            if p.spanning, permitsTop, !blocked.contains(p.type),
               flexible || spanningTop.count < limits.topCount, box.height < room {
                let gap = spanningTop.isEmpty ? (floatGlues[42] ?? p.textSep) : (floatGlues[41] ?? p.floatSep)
                spanningReserve += box.height + gap.widthSP
                spanningTop.append(box)
            } else {
                blocked.insert(p.type)
                deferredFloats.append(box)
            }
        }
    }

    private func spanningTopMaterial() throws -> (page: BarenPage, bodyOffset: Int64) {
        var result = BarenPage(widthSP: paperWidth, heightSP: paperHeight)
        var gaps: [TeXGlue] = []
        var flex = PageFlex()
        var natural: Int64 = 0
        for (i, box) in spanningTop.enumerated() {
            let gap = i == spanningTop.count - 1 ? (floatGlues[42] ?? box.placement.textSep)
                                                : (floatGlues[41] ?? box.placement.floatSep)
            gaps.append(gap)
            try flex.add(gap)
            natural += box.height + 1 + gap.widthSP
        }
        // Each full-width float carries a 1sp identifying depth. It does
        // not reduce the reserved column height, but participates when the
        // kernel packs the combined page and adjusts the inter-float glue.
        let adjustment = PageGlueSet(delta: spanningReserve - natural, flex: flex)
        var y: Int64 = 0
        var prefix = PageFlex()
        for (i, box) in spanningTop.enumerated() {
            result.appendContents(of: box.material, x: 0, y: try y + adjustment.offset(prefix))
            y += box.height + 1 + gaps[i].widthSP
            try prefix.add(gaps[i])
        }
        return (result, try y + adjustment.offset(prefix))
    }

    private mutating func prepareSpanningPage() throws {
        guard reconsiderSpanningFloats else { return }
        while let group = selectFloatPage(forced: false, spanning: true) {
            try shipFloatPage(group, spanning: true)
        }
        reconsiderSpanningFloats = false
        reserveSpanningFloats()
        columnLimits = nextLimits?.forColumn(height: bodyColumnHeight)
    }

    private mutating func prepareFloatColumn() throws {
        while reconsiderFloats {
            reconsiderFloats = false
            try prepareSpanningPage()
            while let group = selectFloatPage(forced: false) {
                try shipFloatPage(group)
                try prepareSpanningPage()
                reconsiderFloats = false
            }
            let waiting = deferredFloats
            deferredFloats.removeAll(keepingCapacity: true)
            for box in waiting {
                let minimumText = columnWidth == nil ? box.placement.minimumText : bodyColumnHeight * box.placement.minimumTextRatio / 65536
                let used = box.placement.options.contains("!") ? 0 : minimumText
                if box.placement.spanning || deferredFloats.contains(where: { $0.placement.type == box.placement.type })
                    || !reserveAtMargin(box, used: used, mayMoveHereToTop: true) { deferredFloats.append(box) }
            }
            // A room assignment in the source *after* the prior output
            // must not create a column before the next float is admitted.
            let placed = !topFloats.isEmpty || !bottomFloats.isEmpty
            if placed || !spanningTop.isEmpty || columnHeading != nil {
                if placed { try recordFloatPlacement() }
                try ejectCrowdedFloatColumn()
            }
        }
    }

    private var needsEmptyColumn: Bool {
        let room = currentColumnRoom
        return room < textHeight && room < leading * 3 / 2
    }

    // Publish reservations before a nested physical output can observe
    // them. A forced empty column leaves vsize at the special output goal.
    private mutating func recordFloatPlacement(crowdedGoal: Int64? = nil, clearsHeadingNoBreak: Bool = false) throws {
        if let crowdedGoal { pageGoal = crowdedGoal - footnoteReserve }
        else { restoreFloatColumnGoal() }
        standardOutputTransitions.append(StandardOutputTransition(penalty: nil, ships: false, writes: [],
            columnDimensions: outputColumnDimensions, floatQuotas: consumedFloatQuotas,
            verticalSizeOverride: crowdedGoal,
            clearsHeadingNoBreak: clearsHeadingNoBreak))
        consumedFloatQuotas = FloatQuotas()
        try finishStandardOutput(closeEntry: false)
    }

    private mutating func finishMarginPlacement(goal: Int64, noBreak: Bool) throws {
        try recordFloatPlacement(crowdedGoal: needsEmptyColumn ? goal : nil)
        if needsEmptyColumn {
            if recordsNativeColumnNodes, !boxes.isEmpty { appendFloatPenalty(noBreak: noBreak) }
            if try ejectCrowdedFloatColumn(goal: goal) { try prepareFloatColumn() }
        } else if !boxes.isEmpty {
            if noBreak { try insertVerticalPenalty(PageBreakCost.forbidden) }
            else { try insertParagraphPenalty(penalties.interline, ignoringDepth: true) }
        }
    }

    // @emptycol contributes an actual empty vbox followed by a forced
    // penalty. This can also happen when the last float was deferred.
    @discardableResult
    private mutating func ejectCrowdedFloatColumn(goal: Int64? = nil, afterHere: Bool = false) throws -> Bool {
        guard (needPage || goal != nil), needsEmptyColumn else { return false }
        try ensurePage(preparingFloats: false)
        if let goal { pageGoal = goal - footnoteReserve }
        let cut = currentCut()
        let baseline: Int64
        let flex: PageFlex
        if let last = boxes.last {
            // An actual here-box, unlike an unboxed held list, sets
            // prevdepth to zero before the kernel appends its empty vbox.
            if afterHere {
                let gap = leading < lineSkipLimit
                    ? pageGlues["lineskip"] ?? TeXGlue(widthSP: lineSkip)
                    : pageGlues["baselineskip"] ?? TeXGlue(widthSP: leading)
                if recordsNativeColumnNodes { nativeColumnNodes.append(.glue(gap)) }
                pendingVerticalWidth += gap.widthSP
                try pendingVerticalFlex.add(gap)
            }
            baseline = last.baseline + last.depth + pendingVerticalWidth
            flex = last.cumulativeFlex + pendingVerticalFlex
        } else {
            baseline = firstBaseline(height: 0)
            flex = try topFlex()
            if recordsNativeColumnNodes { nativeColumnNodes.append(.glue(nativeTopSkip(height: 0))) }
        }
        if recordsNativeColumnNodes { nativeColumnNodes.append(.emptyVBox) }
        boxes.append(PageBox(start: cut, baseline: baseline, height: 0, depth: 0, cumulativeFlex: flex, widthContribution: 0))
        pendingVerticalWidth = 0
        pendingVerticalFlex = PageFlex()
        pendingOutputDepth = 0
        contributedSpacing = (0, 0)
        hasBody = true
        if warnings.count < 100 { warnings.append("Text page " + String(pageNumber) + " contains only floats") }
        try ship(at: PageBreakPoint(cut: currentCut(), penalty: -10_000))
        return true
    }

    private mutating func flushFloatPages(inClearOutput: Bool = false) throws {
        // A forced ordinary float column may finish a physical sheet. The
        // kernel then tries double-column float pages and top placement before
        // forcing the next ordinary column. A lone left column gets a blank
        // right partner, after which the clearpage routine runs again.
        repeat {
            try prepareFloatColumn()
            deferredFloats = topFloats + bottomFloats + deferredFloats
            topFloats.removeAll(keepingCapacity: true)
            bottomFloats.removeAll(keepingCapacity: true)
            topReserve = 0
            bottomReserve = 0
            while let group = selectFloatPage(forced: true) {
                try shipFloatPage(group)
                try prepareSpanningPage()
            }
            if firstColumn != nil || columnHeading != nil {
                // @doclearpage returns an empty box and another clearpage
                // to the contribution list. Its output group ends before
                // that material starts the right-column output routine.
                if inClearOutput { try finishStandardOutput() }
                try completePendingSheet()
                if inClearOutput {
                    try clearStandardOutput()
                    return
                }
                continue
            }
            deferredFloats = spanningTop + deferredFloats
            spanningTop.removeAll(keepingCapacity: true)
            spanningReserve = 0
            while let group = selectFloatPage(forced: true, spanning: true) {
                try shipFloatPage(group, spanning: true)
            }
            if deferredFloats.first.map({ $0.height > textHeight }) == true {
                throw BarenError("Deferred float no longer fits the page height")
            }
        } while !deferredFloats.isEmpty || !spanningTop.isEmpty
    }

    private mutating func clearStandardOutput() throws {
        // The empty box and final penalty run even on an otherwise empty
        // page. The native clear operation cannot omit a custom callback.
        if let customOutputAt {
            throw EngineDiagnostic(point: customOutputAt,
                reason: "Custom TeX output routine at clearpage's empty-box output is unsupported")
        }
        // The kernel's clearpage adds an empty vbox before its final output
        // penalty. Its zero depth survives even when no physical page ships.
        previousDepthOverride = 0
        // clearpage contributes an empty box and penalty -10001 even when
        // no physical sheet remains. That output entry advances deadcycles,
        // consumes a pending afterassignment, and does not run @makecol.
        let dimensions = try StandardOutputDimensions(goal: verticalPageSize ?? bodyColumnHeight,
            total: max(0, firstBaselineOffset), shrink: topFlex().shrink)
        try startStandardOutput(dimensions: dimensions, penalty: -10_001)
        var outputCompleted = false
        defer { if !outputCompleted { abortStandardOutput?() } }
        try flushFloatPages(inClearOutput: true)
        try finishStandardOutput()
        outputCompleted = true
        observeVerticalNode(13, penalty: PageBreakCost.forbidden)
    }

    // A declaration preceding body material belongs to the next text
    // column, even if one or more float-only columns ship ahead of it.
    private mutating func takePendingPageDeclarations() -> [LayoutMark] {
        var declarations: [LayoutMark] = []
        var other: [LayoutMark] = []
        for mark in pendingMarks {
            switch mark {
            case .dviPaper, .documentView: declarations.append(mark)
            default: other.append(mark)
            }
        }
        if !declarations.isEmpty { pendingMarks = other }
        return declarations
    }

    private mutating func completePendingSheet() throws {
        if columnHeading != nil, firstColumn == nil, needPage {
            try ensurePage(preparingFloats: false)
            try shipPage(at: pages.count - 1)
            clearPageHistory()
            needPage = true
        }
        guard firstColumn != nil else { return }
        // A clearpage or end of document after a lone left column supplies an
        // empty right column. A newpage by itself only advances one column.
        pages.append(BarenPage(widthSP: paperWidth, heightSP: paperHeight))
        hasBody = false
        // A blank partner is still a text column. Its empty box consumes
        // leading declarations, unlike a column built only from floats.
        for mark in takePendingPageDeclarations() {
            placeMark(mark, at: left, y: top - firstBaselineOffset)
        }
        // The kernel completes the right column with an empty box. Its
        // zero height still admits topskip into the new column's page_total.
        let emptyColumn = try StandardOutputDimensions(goal: pageGoal, total: max(0, firstBaselineOffset),
            shrink: topFlex().shrink)
        try shipPage(at: pages.count - 1, dimensions: emptyColumn)
    }

    // Each rejected float prevents a later float of the same type from
    // overtaking it. A different type can still fill the remaining space.
    private func selectFloatPage(forced: Bool, spanning: Bool = false) -> [Int]? {
        var blocked: Set<Int64> = []
        for (start, first) in deferredFloats.enumerated() {
            let p = first.placement
            if p.spanning != spanning || first.height > (spanning ? textHeight : bodyColumnHeight)
                || blocked.contains(p.type) || (!forced && !p.options.contains("p")) {
                blocked.insert(p.type)
                continue
            }
            var group = [start], rejected = blocked
            var height = first.height
            for i in deferredFloats.indices.dropFirst(start + 1) {
                let candidate = deferredFloats[i], kind = candidate.placement.type
                let addition = (floatGlues[spanning ? 47 : 44] ?? p.separationGlue).widthSP + candidate.height
                if candidate.placement.spanning == spanning, !rejected.contains(kind), forced || candidate.placement.options.contains("p"),
                   height + addition <= (spanning ? textHeight : bodyColumnHeight) {
                    group.append(i)
                    height += addition
                } else { rejected.insert(kind) }
            }
            let limits = (spanning ? spanningLimits : columnLimits) ?? p.nextColumn
            if forced || height > limits.floatPageMinimum { return group }
            blocked.insert(p.type)
        }
        return nil
    }

    private mutating func shipFloatPage(_ selected: [Int], spanning: Bool = false) throws {
        let group = selected.map { deferredFloats[$0] }
        let p = group[0].placement
        let register = spanning ? 46 : 43
        let topGlue = floatGlues[register] ?? p.topGlue
        let separation = floatGlues[register + 1] ?? p.separationGlue
        let bottomGlue = floatGlues[register + 2] ?? p.bottomGlue
        var elasticity = LineElasticity()
        var natural = topGlue.widthSP + bottomGlue.widthSP
        elasticity.add(topGlue)
        elasticity.add(bottomGlue)
        for (i, box) in group.enumerated() {
            // The kernel marks a double-column float with a 1sp box depth.
            natural += box.height + (spanning ? 1 : 0)
            if i > 0 {
                natural += separation.widthSP
                elasticity.add(separation)
            }
        }
        let height = spanning ? textHeight : bodyColumnHeight
        var adjustment = LineGlueAdjustment(shortfallSP: height - natural, elasticity: elasticity)
        // A float page ships the selected boxes only. Page declarations on
        // the outer list stay ahead of the next body box. Those *in* the
        // float travel with its own material and must not be deferred.
        let bodyDeclarations = needPage || pages.isEmpty ? takePendingPageDeclarations() : []
        // A newly built float page drains the other pending marks. Return
        // the deferred prefix ahead of anything added during shipout.
        defer {
            if !bodyDeclarations.isEmpty { pendingMarks.insert(contentsOf: bodyDeclarations, at: 0) }
        }
        try ensurePage(preparingFloats: false)
        let page = pages.count - 1
        var y = try top - firstBaselineOffset + adjustment.width(of: topGlue)
        for (i, box) in group.enumerated() {
            if i > 0 { y += try adjustment.width(of: separation) }
            pages[page].appendContents(of: box.material, x: left, y: y)
            y += box.height + (spanning ? 1 : 0)
            pendingIO[page, default: []].append(contentsOf: box.writes)
        }
        try releaseStockFloatRegisters?(group.compactMap(\.placement.register), [])
        let taken = Set(selected)
        deferredFloats = deferredFloats.enumerated().compactMap { taken.contains($0.offset) ? nil : $0.element }
        try shipPage(at: page, fullWidthFloatPage: spanning, floatOnly: true)
        clearPageHistory()
        needPage = true
        previousLine = nil
    }
}
