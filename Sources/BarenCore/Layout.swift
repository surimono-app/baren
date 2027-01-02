// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

import BarenParagraph
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

let scaledPointsPerPoint: Int64 = 65_536
private let sp = scaledPointsPerPoint

// A header can be set just once and painted on thousands of pages.
// Keep the first run per page free, as for an unbroken header. Bound
// the extra runs before allocating them in either font profile.
struct HeaderRunBudget {
    private var remaining = 250_000

    mutating func charge(parts: Int) throws {
        guard parts > 1 else { return }
        guard parts - 1 <= remaining else { throw BarenError("Header run limit exceeded") }
        remaining -= parts - 1
    }
}

private struct OpenHorizontalBox {
    let width: HorizontalBoxWidth
    var alignmentAdjustment: LineGlueAdjustment?
    var rawBox: ParagraphWord?
    var isDiscretionaryList = false
    var countsUpTeXNodes = false
    var packedNodes: [Int: Int] = [:]
    let outerWord: ParagraphWord
    var measurement: (spaceFactor: Int, ignoresSpaces: Bool, lastGlue: TeXGlue?)? = nil
    let wasHorizontal: Bool
    let source: SourcePoint
}

// Box lists built in a running field normally die with its measurement
// layout. A global strut retains packed descendants as well as the raw
// nodes for unboxing. Retain only reachable material created on this page.
struct RunningBoxContents: Sendable {
    fileprivate var packed: LayoutBoxStore = [:]
    fileprivate var raw: LayoutBoxStore = [:]
}

// The active layout is detached during the callback. Let layers borrow
// the original material and publish only newly reachable global boxes.
final class ShipoutBoxTransfer {
    fileprivate let original: RunningBoxContents
    var additions: [RunningBoxContents] = []
    var pageStyleWrites: [(id: Int, source: SourcePoint)] = []

    // The layer builder is detached from the physical page list. Lend the
    // existing slice only for the lifetime of this synchronous callback.
    let physicalPages: ArraySlice<BarenPage>?

    fileprivate init(original: RunningBoxContents, physicalPages: ArraySlice<BarenPage>?) {
        self.original = original
        self.physicalPages = physicalPages
    }
}

struct ParagraphLayout {
    var observeBoxPacking: ((BoxPackingObservation) -> Void)?
    private var textFaces: LayoutTextMetrics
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
    private var pdfLinkMargin: Int64 = 0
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
        (roomBeforeReservations ?? bodyColumnHeight) - placedFloats.reservedHeight
    }
    var outputColumnDimensions: (height: Int64, room: Int64) {
        enclosingLayouts.last?.outputColumnDimensions ?? (packedColumnHeight, currentColumnRoom)
    }
    // LaTeX saves the completed left column until its partner is ready.
    // Both columns' deferred writes are expanded only at physical shipout.
    @PendingMaterial private var firstColumn: HeldPageColumn?
    var isFirstColumn: Bool { enclosingLayouts.last?.isFirstColumn ?? (firstColumn == nil) }
    private var completedColumns = 0
    var columnShipouts: Int { enclosingLayouts.last?.columnShipouts ?? completedColumns }
    private var textHeight = 155 * sp
    private var maxDepth = 4 * sp
    private var activeMaxDepth = 4 * sp
    var makeColumnRuleColor: (() throws -> DVIColorSpecial?)?
    var makeFootnoteSeparator: ((Int64, TeXMarkSnapshot, [ColumnFootnote]) throws -> FootnoteSeparator)?
    private var columnFootnotes: [ColumnFootnote] = []
    private var lineMigrations = PaintedLineMigrations()
    // The enlargement changes the current column's break and inner
    // packing goals. Its outer frame and nominal room remain unchanged.
    private var enlargement = ColumnEnlargement()
    private var enlargementRequests: [ColumnEnlargement.Request] = []
    private var insertions = InsertionTotals()
    private var footnoteReserve: Int64 { insertions.reserved }
    private var footnoteSkip: TeXGlue? { columnFootnotes.first?.skip }
    // TeX still reserves space for insertions while choosing the break. A
    // positive holdinginserts leaves their nodes in box 255 at output time.
    // The stock routine sees an empty footins box; shipout skips those nodes.
    private var placesFootnotes: Bool { holdingInserts <= 0 && !columnFootnotes.isEmpty }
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
    private var interline = InterlineSpacing()
    private var penalties = PagePenalties()
    private var paragraphParameters = ParagraphParameters()
    private var boxes: [PageBox] = []
    private var breakHistory = PageBreakHistory()
    private var bodyPosition = ColumnBodyPosition()
    private var verticalTail = VerticalContributionTail()

    // The page builder remembers the last contribution examined, even if
    // it was dropped at the top of the page. A returned custom list may
    // have additional material that has not been modeled as a source node.
    var standardVerticalTail: VerticalContributionTail.Node? {
        guard !horizontalMode, !nativeSource.hasPending, returnedOutput.generation == 0 else { return nil }
        return verticalTail.observed
    }

    var currentLastNodeType: Int? {
        horizontalMode ? nil : verticalTail.lastNodeType(native: nativeSource.tail)
    }

    var currentLastNodeBoxMaterial: Int? {
        horizontalMode ? nil : verticalTail.lastBoxMaterial(native: nativeSource.tail)
    }

    private mutating func observeVerticalNode(_ type: Int?, material: Int? = nil, penalty: Int64? = nil,
                                              kern: Int64? = nil) {
        observeVerticalNode(.init(type, material: material, penalty: penalty, kern: kern))
    }

    private mutating func observeVerticalNode(_ node: VerticalContributionTail.Node) {
        let type = node.type
        // TeX's vpack counts the preceding child's depth into the height
        // on glue or kern, even if its width is zero. Remember the box
        // boundary, not the last node type: marks, writes and penalties
        // leave that reset intact. A later box supplies a fresh depth.
        if (type == 11 || type == 12), measuredBoxDepth == 0, openFloat?.zeroDepthThrough != nil {
            let boundary = boxes.count
            openFloat?.zeroDepthThrough = boundary
        }
        verticalTail.observed = node
        if type != 12 { bodyPosition.spacing.endKernLookahead() }
        if type == 1 || type == 3 { bodyPosition.processedNativeSourceSpacing = false }
    }

    // TeX contributes parskip when horizontal mode begins. Keep that exact
    // glue until the paragraph's first line (or its empty end) materializes;
    // a later assignment to parskip must not replace the existing node.
    private var activeParagraphGlue: TeXGlue?
    private var pageGlues: [String: TeXGlue] = [:]
    private var runningMarks: [Int: [ColumnMark]] = [:]
    private var texMarks = TeXMarkSnapshot()
    var currentTeXMarks: TeXMarkSnapshot { enclosingLayouts.last?.currentTeXMarks ?? texMarks }
    private var lastRunningMark = RunningMark(left: RunningHeadText(), right: RunningHeadText())
    private var headSeparation: Int64 = 0
    private var twoSided = false
    private var topSpacing: Int64?
    private var pendingMarks: [LayoutMark] = []
    // A whatsit returned by an output routine belongs to the next
    // contribution list. It is not part of an intervening float box.
    private var returnedStyleWrites: [(id: Int, source: SourcePoint)] = []
    private var clearPageWritePending = false
    private var hasReturnedClearBox = false
    private var standardOutputTransitions: [StandardOutputTransition] = []
    // The engine consumes complete physical-page effects before layout can
    // build a later page from the same paragraph or float flush.
    var applyPhysicalOutput: (([StandardOutputTransition], ShipoutBoxTransfer) throws -> TeXGlue?)?
    var beginStandardOutput: ((StandardOutputEntry) throws -> Void)?
    var withFloatOutput: ((Int64, TeXMarkSnapshot, StandardOutputDimensions, RunningOutputBox?,
                           () throws -> Void) throws -> Void)?
    var endStandardOutput: ((Int?) throws -> FootnoteRegisters?)?
    var abortStandardOutput: (() -> Void)?
    var needsNativeColumnOutput: ((FloatQueueOccupancy) throws -> Bool)?
    var needsLiveColumnStart: (() throws -> Bool)?
    var applyNativeColumnOutput: ((NativeColumnMaterial, (NativeColumnOutput) throws -> ColumnContinuation.AfterOutput)
        throws -> ColumnContinuation.AfterOutput)?
    var applyNativeCustomOutput: ((NativeColumnMaterial) throws -> NativeCustomOutput)?
    private var returnedOutput = ReturnedOutputContributions()
    private var nativeSource = NativeSourceContributions()
    var hasPendingNativeSourceContributions: Bool {
        guard !horizontalMode else { return false }
        return nativeSource.hasPending
    }
    var nativeSpliceContext: NativeSpliceContext? {
        guard recordsNativeColumnNodes, customOutputAt != nil, !horizontalMode, !boxes.isEmpty,
              horizontalBoxes.isEmpty, measuredBoxDepth == 0, enclosingLayouts.isEmpty,
              !nativeSource.isDraining, !replayingReturnedOutput, !verticalTail.hasSourceSkips else { return nil }
        return nativeSource.spliceContext
    }
    var hasPendingNativeSplice: Bool { nativeSource.hasSplice }

    mutating func queueNativeSplice(_ slice: ArraySlice<EngineEvent>) throws {
        guard nativeSpliceContext != nil || nativeSource.hasSplice else {
            throw BarenError("No current custom page for native source splice")
        }
        try nativeSource.appendSplice(slice)
    }

    var nativeSourcePageTotalBoundary: String? {
        if let outer = enclosingLayouts.last { return outer.nativeSourcePageTotalBoundary }
        guard bodyPosition.processedNativeSourceSpacing, !needPage, !boxes.isEmpty,
              bodyPosition.spacing.width + bodyPosition.spacing.outputDepth != 0 else { return nil }
        return "Page-total observation after deferred native source spacing is unsupported"
    }
    private var replayingReturnedOutput = false
    // A selected cut can precede the contribution that triggered it.
    // Carry the observed dimensions through output and replay together.
    private typealias OutputBreak = (point: PageBreakPoint, dimensions: StandardOutputDimensions)
    @PendingMaterial private var returnedOutputBreak: OutputBreak?
    // @makecol restores maxdepth before either column is handed to @opcol.
    // Return the engine's current saved register so subsequent lines from
    // this same paragraph use it without waiting for another input event.
    var restoreStandardOutputMaximumDepth: ((FloatQueueOccupancy, Bool) throws -> Int64)?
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
    private var size: Int64 { textFaces.active.size }
    private var fontParameters: [FontInstance: [Int: Int64]] = [:]
    private var fontProtrusionCodes: [FontProtrusionCode: Int64] = [:]
    private var fontExpansion = FontExpansionTable()
    var observeActiveT1ProtrusionEdge: ((FontInstance, SourcePoint) throws -> Void)?
    private var firstLaTeXCaseConversionForT1: EngineDiagnostic?
    private var previousDepthOverride: Int64?
    // Page building accumulates a split cost and later floating penalties.
    // At fire_up TeX reuses this counter for the length of the hold list.
    var currentInsertionPenalties: Int64 {
        if let outer = enclosingLayouts.last { return outer.currentInsertionPenalties }
        return columnFootnotes.last?.insertionPenalty ?? 0
    }

    var currentPageDimensions: StandardOutputDimensions {
        if let outer = enclosingLayouts.last { return outer.currentPageDimensions }
        guard !needPage, let last = boxes.last else {
            // The first insertion freezes the goal even before a line.
            // It already excludes any admitted top and bottom floats.
            let goal = needPage ? bodyColumnHeight - footnoteReserve : pageGoal
            return StandardOutputDimensions(goal: columnFootnotes.isEmpty && enlargement.isEmpty ? 1_073_741_823 : goal,
                total: 0, flex: columnFootnotes.isEmpty ? PageFlex() : currentPageFlex)
        }
        // Once the first glue or kern is contributed, page_total includes
        // the depth TeX had held separately after the last box.
        let spacing = activeParagraphGlue.map {
            bodyPosition.spacing.width + min(last.depth, activeMaxDepth) + $0.widthSP
        } ?? bodyPosition.spacing.contributed.width
        return StandardOutputDimensions(goal: pageGoal, total: total(at: last) + spacing, flex: currentPageFlex)
    }

    private var currentPageShrink: Int64 { currentPageFlex.shrink }

    private var currentPageFlex: PageFlex {
        var flex = (boxes.last?.cumulativeFlex ?? PageFlex()) + bodyPosition.spacing.contributed.flex
        if let glue = activeParagraphGlue { flex.addValidated(glue) }
        flex.shrink += pageShrinkAdjustment
        return flex + insertions.flex
    }

    var pageGoalAssignmentBoundary: String? {
        if let outer = enclosingLayouts.last { return outer.pageGoalAssignmentBoundary }
        // A leading insertion can freeze TeX's page goal before the first
        // ordinary box. That separate freeze is not modeled by this adapter.
        return boxes.isEmpty && (!columnFootnotes.isEmpty || !enlargement.isEmpty)
            ? "Page-goal assignment to an insertion-only native page is not supported" : nil
    }

    var canCaptureExplicitOutput: Bool {
        // The full-width argument to \twocolumn is an inner vertical list.
        // Its boxes must not enter the outer custom output page builder.
        guard capturingColumnHeading == nil, !horizontalMode, boxes.isEmpty, needPage || !hasBody,
              !placedFloats.hasMargins, columnFootnotes.isEmpty, enlargement.isEmpty, !nativeSource.hasPending else { return false }
        return pendingMarks.allSatisfy { if case .pageMark(.tex) = $0 { return true }; return false }
    }

    // Unboxing appends after every pending node. Move them together only
    // when the entire prefix can be represented on an empty custom page.
    var canTransferPrefixBeforeUnboxing: Bool {
        !pendingMarks.isEmpty && !placedFloats.hasMargins && clearPageBlocker(allowDeferred: false) == nil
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

    var emptyCustomClearPageBlocker: String? {
        clearPageBlocker(allowDeferred: false, allowLeadingDestination: true)
    }

    private var pendingColumnFloats: PendingColumnFloats {
        PendingColumnFloats(top: placedFloats.top, bottom: placedFloats.bottom, deferred: deferredFloats)
    }

    var canTransferDeferredFloats: Bool {
        needPage && columnWidth == nil && enclosingLayouts.isEmpty && pendingColumnFloats.canTransfer
            && !lineMigrations.hasFloats && !placedFloats.hasInText && clearPageBlocker(allowDeferred: true) == nil
    }

    var deferredFloatDestinations: [String] { pendingColumnFloats.destinations }
    var deferredFloatTransferProblem: EngineDiagnostic? { pendingColumnFloats.transferProblem }

    private func clearPageBlocker(allowDeferred: Bool, allowLeadingDestination: Bool = false) -> String? {
        if nativeSource.hasPending { return "pending native source contributions" }
        if horizontalMode || !boxes.isEmpty || (!needPage && hasBody) { return "paragraph or page boxes" }
        if (!allowDeferred && !pendingColumnFloats.isEmpty) || !spanningTop.isEmpty
            || !columnFootnotes.isEmpty || openFloat != nil { return "floating material or insertions" }
        if firstColumn != nil || columnHeading != nil || capturingColumnHeading != nil { return "column material" }
        for mark in pendingMarks {
            switch mark {
            case .pageMark(.tex), .write, .savePosition, .color, .positionedSpecial: continue
            case .pgf(let special):
                if case .object = special.body { continue }
                return "a PGF special; pending nodes: " + emptyCustomOutputPendingKinds
            case .dviPaper, .documentView: continue
            // Only a prefix before the first box transfers both views
            // of this node. A retained top skip already has a position.
            case .leadingDestination(_, afterTopSpace: nil) where allowLeadingDestination && needPage: continue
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
        // The name belongs to the detached node until it reaches a
        // physical page. The output routine can return or discard it.
        if boxes.isEmpty, needPage || pages.isEmpty {
            var leading = Set<String>()
            for mark in pendingMarks {
                if case .leadingDestination(let name, afterTopSpace: nil) = mark {
                    leading.insert(name)
                    anchorNames.remove(name)
                }
            }
            // Empty-column transfers validate the entire pending prefix.
            // A carried prefix can also have non-discardable native nodes.
            // Keep insertions and unrelated destinations under their own ownership.
            nativeColumnNodes.removeAll { node in
                guard case .mark(let mark, _) = node else { return false }
                switch mark {
                case .pageMark(.tex), .write, .savePosition, .color, .positionedSpecial,
                     .pgf, .dviPaper, .documentView: return true
                case .anchor(let name): return leading.contains(name)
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
            case .leadingDestination(let name, afterTopSpace: nil):
                nodes.append(.destination(name, source, sourcePDFBox: true))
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
    private var assignedParagraphLines = false
    // A compact display omits TeX's empty line and display skips.
    // Preserve the 1.x measures of those paragraphs independently of
    // the logical line count observed through prevgraf.
    private var layoutLineCount = 0
    private var shapeLineCount: Int {
        assignedParagraphLines ? previousParagraphLines : layoutLineCount
    }

    private mutating func addParagraphLines(_ count: Int, measured: Bool = true) throws {
        let limit = Int(Int32.max) - count
        guard previousParagraphLines <= limit, !measured || layoutLineCount <= limit else {
            throw BarenError("Paragraph line count overflow")
        }
        previousParagraphLines += count
        if measured { layoutLineCount += count }
    }

    // Box operands can temporarily be in horizontal mode even when
    // the surrounding formula itself is the start of a new paragraph.
    var inlineParagraphLines: Int {
        (horizontalBoxes.first?.wasHorizontal ?? horizontalMode) ? previousParagraphLines : 0
    }

    var currentPreviousDepth: Int64? {
        horizontalMode ? nil : bodyPosition.previousDepth(override: previousDepthOverride)
    }
    // The display occupies line prev_graf + 2 in TeX's one-based
    // paragraph shape. Both the scanner and the replay consume this line.
    var currentDisplayLine: LineMeasure {
        paragraphParameters.lineSettings.lineMeasure(at: min(shapeLineCount, Int(Int32.max) - 1) + 1,
            width: paragraphParameters.paragraphMeasureSP ?? measure)
    }
    private var displayAlignmentIndent: Int64?
    private var displayParagraph: DisplayParagraph?
    private var paragraphIndent: Int64 = 0
    private var centered = false
    private var listSpacing: [TeXGlue] = []
    private var storedBoxes: LayoutBoxStore = [
        -1: ParagraphWord(), StoredHorizontalBox.emptyVerticalMaterial: ParagraphWord()
    ]
    private var rawStoredBoxes: LayoutBoxStore = [:]
    private var storedFragmentCount = 0
    private(set) var measuredWrites: [Int] = []
    private(set) var measuredRawWrites: [Int] = []
    private(set) var measuredDiscretionaryNodes: Int?
    private var measuredBoxDepth = 0
    private(set) var measuredBox: (width: Int64, height: Int64, depth: Int64)?
    private(set) var lastTakenHorizontalBox: (box: StoredHorizontalBox, originalMaterial: Int?)?
    private var horizontalBoxes: [OpenHorizontalBox] = []
    private var packedParagraph: PackedParagraph?
    private var outerAdjustments = OuterParagraphAdjustments()
    // Retain the same resolved fragments that are painted, without running
    // mark/write migration a second time. This is distinct from the inner
    // paragraph path, which packs fragments instead of painting them.
    var captureNativeParagraphLine: ((NativeParagraphLineMaterial) throws -> Void)?
    var captureNativeColumnLines: ((NativeColumnLineSlice) throws -> Void)?
    var captureNativeColumnMaterial: ((NativeColumnMaterial) throws -> Void)?
    private var nativeColumnLines: [NativeParagraphLineMaterial] = []
    private var nativeColumnNodes: [NativeColumnNode] = []
    private var stripPhase = StripColumnPhase.inactive
    // The switch that the package sets beside a crowded strip. It changes
    // the next column that contains only floats.
    private var stripKeepsFloatColumn = false
    // The empty pair below a split strip takes the room given to its upper
    // part. No first column was output, so the earlier heading marks stay.
    private var splitStripHeight: Int64?
    private var headMarks: PageHeadMarks?
    private var flushingOuterVerticalBox = false
    @PendingMaterial private var nativeOuterBoxRaw: ParagraphWord?
    @PendingMaterial private var nativeOuterStoredBox: NativeStoredBoxMaterial?
    private var nativeFramePrefix: PageCut?
    private var retainsFloatNodes = false
    private var capturesNativeLines: Bool {
        captureNativeParagraphLine != nil || captureNativeColumnLines != nil || captureNativeColumnMaterial != nil
            || applyNativeColumnOutput != nil || applyNativeCustomOutput != nil || retainsFloatNodes
            || stripPhase.tracksNodes || outputHistory.replaysBalancedPages
    }
    private var recordsNativeColumnNodes: Bool {
        measuredBoxDepth == 0 && (retainsFloatNodes || (enclosingLayouts.isEmpty &&
            (captureNativeColumnMaterial != nil || applyNativeColumnOutput != nil || applyNativeCustomOutput != nil
                || stripPhase.tracksNodes || outputHistory.replaysBalancedPages)))
    }
    private(set) var measuredParagraphLines: [StoredHorizontalBox] = []
    private(set) var measuredParagraphInsertions: [Int: [PackedVerticalNode]] = [:]
    private(set) var measuredParagraphLineCount = 0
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
        horizontalMode ? lastHorizontalGlue ?? TeXGlue() : verticalTail.lastSkip(native: nativeSource.tail)
    }

    mutating func restoreExplicitOutputLastSkip(_ glue: TeXGlue?) {
        if !enclosingLayouts.isEmpty {
            enclosingLayouts[enclosingLayouts.count - 1].restoreExplicitOutputLastSkip(glue)
        } else {
            verticalTail.setGlue(glue, retained: false)
        }
    }
    private var hasTrailingParagraphPenalty: Bool {
        guard horizontalBoxes.isEmpty, word.fragments.isEmpty, lastHorizontalGlue == nil,
              !word.leadingEndsInKern, word.additionalLeading.isEmpty, !word.hasLeadingGap,
              let last = words.last else { return false }
        return last.endsWithExplicitPenalty && last.discretionary == nil && last.hyphenAtBreak == nil
    }
    var currentLastPenalty: Int64? {
        if !horizontalMode { return verticalTail.pendingPenalty(native: nativeSource.tail) }
        // A packed span is one box node; its final internal fragment is not
        // the enclosing list's tail, even when that fragment is a penalty.
        if word.endsInPackedBox { return 0 }
        if let last = word.fragments.last { return last.horizontalPenalty ?? 0 }
        return hasTrailingParagraphPenalty ? words.last!.breakPenalty : 0
    }
    func currentLastKern() throws -> Int64? {
        if !horizontalMode { return verticalTail.pendingKern(native: nativeSource.tail) }
        return try word.lastKernSP()
    }
    private var spaceFactorCodes = TeXSpaceFactorCodes()
    private var frenchRunningHeads = false
    var makeColumnTopGlue: ((Int64, TeXMarkSnapshot) throws -> TeXGlue)?
    var balanceSettings: (() throws -> ColumnBalanceSettings?)?
    var mayFlushColumns: (() -> Bool)?
    var flushSettings: (() throws -> FlushColumnSettings?)?
    var finishFlush: (() throws -> Void)?
    @PendingMaterial private var pendingFlushSource: FlushColumnSource?
    var finishBalance: ((BalancedColumnSplit, [TeXPageMark]) throws -> Void)?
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

    var isPackingBoxText: Bool { measuredBoxDepth > 0 || !horizontalBoxes.isEmpty }
    var isPackingLayerParagraph: Bool { packedParagraph != nil }
    var currentSpaceFactor: Int? { horizontalMode ? spaceFactor : nil }
    private var horizontalMode = false
    // A zero-width indent can be elided for line breaking and painting.
    // It is still a visible box for pre_display_size on the first line.
    // Keep the original point in case removing the following material
    // leaves this zero-width box as the entire paragraph.
    private var implicitZeroIndent: SourcePoint?
    private var resumesAfterDisplay = false
    private var header: [String] = []
    private var headerBudget = HeaderRunBudget()
    private var classDocument = false
    private var footerSize: Int64 = 10 * sp
    private var firstBaselineOffset: Int64 = 0
    private var usesTopSkip = false
    private var footSkip: Int64 = 0
    var changedPlainFields: ((Bool) -> Bool)?
    // A nil program requests the late fields of an already selected plain style.
    var packClassHead: ((Int?, Bool, Int64, Int64, TeXMarkSnapshot, ParagraphLayout?) throws -> RunningPageMaterial)?
    private(set) var outputHistory = PageOutputHistory()
    var retainNativeColumns = false
    private var runningStyle = RunningPageStyle()
    private var hasChangedPlainFields: Bool {
        guard runningStyle.isRegularPlain, runningStyle.selectedPlain.error == nil else { return false }
        return changedPlainFields?(twoSided && pageNumber.isMultiple(of: 2)) == true
    }
    var usesRegularEmptyStyle: Bool { runningStyle.isRegularEmpty }
    var hasLiveStyleCommand: Bool {
        runningStyle.hasLiveOverride(twoColumns: columnWidth != nil)
    }
    var hasLivePageOverride: Bool { hasLiveStyleCommand || hasChangedPlainFields }
    private var customOutputAt: SourcePoint?
    var columnTopMark: ((TeXMarkSnapshot) throws -> [TeXToken]?)?
    var lineNumberOutput: (() -> SourcePoint?)?
    var numberedColumn: ((Bool, SourcePoint) throws -> Int?)?
    private var rawHoldingInserts: Int64 = 0
    private var holdingInserts: Int64 {
        // The wrapper requeues a held page with -3 before the saved
        // routine runs. Reserve notes once, at that ordinary selection.
        get { rawHoldingInserts == 3 && lineNumberOutput?() != nil ? 0 : rawHoldingInserts }
        set { rawHoldingInserts = newValue }
    }
    private(set) var pageNumber: Int64 = 1
    private var savedPageNumbers: [Int: Int64] = [:]
    private(set) var shippedPages = 0
    private var nativeCustomPhysicalPageOffset = 0
    var physicalShipoutCount: Int { nativeCustomPhysicalPageOffset + shippedPages }

    // A class can finish computing its margins in the begin hook. Keep
    // deferred writes and leading destinations in place. The hook must
    // not have started a paragraph, a column, a float or a physical page.
    var canFinishReaderMarginSetup: Bool {
        canResumePreamble && needPage && !placedFloats.hasMargins && enlargement.isEmpty
            && canCaptureEmptyCustomClearPage
    }

    var canResumePreamble: Bool {
        enclosingLayouts.isEmpty && physicalShipoutCount == 0 && columnShipouts == 0 &&
            isFirstColumn && captureNativeParagraphLine == nil &&
            captureNativeColumnLines == nil && captureNativeColumnMaterial == nil
    }
    var firstShippedMedia: (width: Int64, height: Int64)? {
        guard shippedPages > 0, let first = pages.first else { return nil }
        return (first.widthSP, first.heightSP)
    }
    /// A nested vbox (including a float) borrows the enclosing document's
    /// object numbering. A detached output measurement borrows nothing.
    var pdfAssetShipoutCount: Int {
        enclosingLayouts.last?.pdfAssetShipoutCount ?? physicalShipoutCount
    }

    /// Count only physical pages, before their driver markers are resolved.
    var shippedPDFPages: ArraySlice<BarenPage>? {
        if let outer = enclosingLayouts.last { return outer.shippedPDFPages }
        guard nativeCustomPhysicalPageOffset == 0, shippedPages <= pages.count else { return nil }
        return pages.prefix(shippedPages)
    }
    private var pages: [BarenPage] = []
    private var hyphenator = ParagraphHyphenator()
    private var currentWordLanguage = ParagraphWord.Language()
    private var words: [ParagraphWord] = []
    private var word = ParagraphWord()
    private var warnings: [String] = []
    private(set) var accentWarnings = MathAccentWarnings()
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
    @PendingMaterial private var columnHeading: FullWidthPageTop?
    private var deferredFloats: [TypesetFloat] = []
    var requireStockFloatOutput: ((Bool, Bool, SourcePoint) throws -> Void)?
    var admitInTextFloatRegister: ((NativeFloatRegister, [NativeFloatRegister]) throws -> Void)?
    var releaseStockFloatRegisters: (([NativeFloatRegister], [NativeFloatRegister]) throws -> Void)?
    var deferStockFloatRegister: ((NativeFloatRegister, SourcePoint) throws -> Void)?
    private var placedFloats = PlacedColumnFloats()
    private var spanningTop: [TypesetFloat] = []
    var floatQueueOccupancy: FloatQueueOccupancy {
        enclosingLayouts.last?.floatQueueOccupancy ?? FloatQueueOccupancy(
            top: !placedFloats.top.isEmpty, bottom: !placedFloats.bottom.isEmpty, spanningTop: !spanningTop.isEmpty)
    }
    private var spanningReserve: Int64 = 0
    private var spanningLimits: FloatColumnLimits?
    private var reconsiderSpanningFloats = false
    private var floatGlues: [Int: TeXGlue] = [:]
    private var hasFloatingMaterial: Bool {
        placedFloats.hasInText || hasUnplacedFloats
    }
    private var hasUnplacedFloats: Bool {
        openFloat != nil || !pendingColumnFloats.isEmpty || !spanningTop.isEmpty
            || lineMigrations.hasFloats || firstColumn?.hasFloatingMaterial == true
    }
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
            : ParagraphLayout(metrics: StockTextFace.select(.regular, at: 10 * sp).metrics, profile: profile)
        layout.trackDVIBoxes = trackDVIBoxes
        layout.japaneseOutput = japaneseOutput
        layout.compactHandout = compactHandout
        return layout
    }

    init(metrics: TeXFontMetrics, profile: BarenFontProfile = .bundled) {
        textFaces = LayoutTextMetrics(regular: metrics, profile: profile)
    }

    mutating func build(_ engine: EngineResult, fromEvent: Int = 0,
                        composeLayers: ((inout [BarenPage]) throws -> Void)? = nil) throws -> PageDocument {
        firstLaTeXCaseConversionForT1 = engine.firstLaTeXCaseConversionForT1
        outputHistory.prepareReplay(engine.pageOutput, liveHeads: packClassHead != nil,
                                    liveTops: makeColumnTopGlue != nil, liveSeparators: makeFootnoteSeparator != nil,
                                    liveAdmissions: endStandardOutput != nil)
        if applyNativeColumnOutput == nil { try outputHistory.prepareColumnReplay(engine.pageOutput) }
        for event in engine.events[fromEvent...] { try consume(event) }
        guard packedFloat == nil else { throw BarenError("Unsubmitted \\@endfloatbox material") }
        try drainSourceSkips()
        try flush()
        if pages.isEmpty && !classDocument { try ensurePage() }
        try discardTerminalClearBox()
        if holdsLeadingInsertions {
            // No following box can trigger shipout of this returned list.
            _ = try takeHeldInsertions()
        } else {
            try finishPage(.clearPage)
        }
        guard !nativeSource.hasPending else {
            throw BarenError("Unprocessed native source contributions at document completion")
        }
        try flushFloatPages()
        try outputHistory.validateReplay()
        // Only completed physical pages receive overlays. Include them in
        // the ordinary glyph budget and apply ink in final paint order.
        try composeLayers?(&pages)
        if textFaces.profile == .computerModern {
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
                guard let slot = run.texSlot else { continue }
                // The VF rule belongs to the shipped glyph, not to a
                // choice or a saved box that may never reach a page.
                if run.role == "math", let name = run.texFont, name.hasPrefix("p") {
                    recordMissingVirtualGlyph(slot, face: TextFace(rawValue: name), source: run.source, math: true)
                } else if slot <= 32 {
                    recordMissingVirtualGlyph(slot, face: run.textFace, source: run.source)
                }
            }
        }
        return PageDocument(version: 1, units: "sp", producer: "baren-swift",
                            pages: pages, inputs: engine.inputs, messages: engine.messages + warnings + accentWarnings.messages,
                            dviHeaderFiles: engine.dviHeaderFiles.isEmpty ? nil : engine.dviHeaderFiles,
                            dviPGFPrologs: engine.dviPGFPrologs.isEmpty ? nil : engine.dviPGFPrologs,
                            pdfGlyphToUnicodeMappings: engine.pdfGlyphToUnicodeMappings.isEmpty ? nil : engine.pdfGlyphToUnicodeMappings,
                            pdfGenerateUnicode: engine.pdfGenerateUnicode, pdfInfo: engine.pdfInfo,
                            pdfMetadataXML: engine.pdfMetadataXML)
    }

    private mutating func recordMissingVirtualGlyph(_ slot: UInt8, face: TextFace?, source: SourcePoint?,
                                                    math: Bool = false) {
        guard let face, warnings.count < 100 else { return }
        let missing: String?
        switch face {
        case .psnfss(let physical): missing = physical.missingGlyph(slot)
        case .psnfssCourier(let physical): missing = physical.missingGlyph(slot)
        case .psnfssHelvetica(let physical): missing = physical.missingGlyph(slot)
        case .psnfssPalatino(let physical) where math: missing = physical.missingGlyph(slot)
        default: return
        }
        guard let name = missing else { return }
        let whereSeen = source.map { " at " + $0.file + ":" + String($0.line) } ?? ""
        let message = "Missing glyph " + name + " in " + face.rawValue + whereSeen + " (upstream VF draws a rule)"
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
            let face = try StockTextFace.select(run.textFace ?? .regular, at: run.sizeSP)
            let shaped = try face.shape(run.text, at: run.sizeSP, limit: budget)
            budget -= shaped.glyphs.count
            var offset: Int64 = 0
            for glyph in shaped.glyphs {
                let delta = (run.quarterTurns ?? .zero).vector(offset, 0)
                result.runs.append(GlyphRun(text: glyph.logicalText(in: face.name), xSP: run.xSP + delta.x, ySP: run.ySP + delta.y, sizeSP: run.sizeSP,
                    advanceSP: glyph.width, role: run.role, link: run.link, source: run.source,
                    textFace: run.textFace, texFont: face.name, texSlot: glyph.slot, fillRGB: run.fillRGB, fillRGBComponents: run.fillRGBComponents, quarterTurns: run.quarterTurns, dviBox: run.dviBox))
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
                case .penalty, .discretionaryHyphen, .discretionary, .inlineMath, .emptySpecial, .hyperrefSpecial, .pdfLink, .colorSpecial, .pgfSpecial, .dviPaperSpecial, .documentViewSpecial, .deferredIO, .anchor, .inlineAnchor:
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
            case .hyphenationExceptions, .languageHyphenationExceptions,
                 .pageNumber, .restorePageCounter, .pageNumberFormat, .spanningFloatLimits, .japaneseParagraphSettings, .japaneseSpacingParameters, .japaneseCodeChange, .packCurrentJapaneseBox, .prepareJapaneseBox, .inhibitJapaneseGlue, .japaneseGlyph, .categorizedJapaneseGlyph, .text, .textBoundary, .literalSpace, .nullSpace, .missingCharacter, .encodedText, .ot1Text, .link, .inlineRule, .verticalRule, .horizontalRuleLeader, .inlineMath, .paragraph, .rawParagraph, .indent, .fontFace, .fontSelection, .fontHyphenation, .textFontParameter, .fontProtrusionCode, .fontExpansion, .fontExpansionCode, .dimension, .pdfMedia, .outputParameter,
                 .verticalGlue, .emptySpecial, .hyperrefSpecial, .pdfLink, .colorSpecial, .pgfSpecial, .dviPaperSpecial, .documentViewSpecial, .deferredIO, .inlineAnchor, .anchor, .setPreviousParagraphLines, .setSpaceFactor, .spaceFactorCodes, .controlSpace, .italicCorrection, .fontCommandItalicCorrection,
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
        if verticalTail.hasSourceSkips, measuredBoxDepth == 0 {
            switch verticalTail.before(event) {
            case .consumed: return false
            case .proceed: break
            case .drainFirst: try drainSourceSkips()
            }
        }
        if !horizontalMode, nativeSource.hasPending {
            switch try nativeSource.before(event) {
            case .consumed: return false
            case .proceed: break
            case .drainBeforeFloat:
                try drainPendingNativeSourceContributions()
                guard !nativeSource.hasPending else {
                    throw BarenError("A float cannot start before pending native source glue")
                }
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
        if packedParagraph?.recordingAlignment == true {
            packedParagraph?.recordAlignmentSpacing(event)
        }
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
             .setPreviousParagraphLines, .setPreviousDepth, .setSpaceFactor, .unpackHorizontalBox, .takeLastHorizontalBox,
             .removeParagraphIndent:
            try consumeVerticalState(event)
        case .removeLastPenalty, .removeLastKern, .removeLastGlue:
            try consumeTailRemoval(event)
        case .controlSpace, .nullSpace, .missingCharacter, .literalSpace, .japaneseParagraphSettings,
             .japaneseSpacingParameters, .japaneseCodeChange, .packCurrentJapaneseBox, .prepareJapaneseBox,
             .inhibitJapaneseGlue, .japaneseGlyph, .categorizedJapaneseGlyph, .encodedText, .ot1Text, .text,
             .link, .indent, .paragraph, .rawParagraph:
            try consumeText(event)
        case .pageStyleInk, .pageStyleRGBInk, .emptySpecial, .hyperrefSpecial, .pdfLink, .colorSpecial, .pgfSpecial,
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
        case .classDocument, .normalFontSize, .textFontParameter, .fontProtrusionCode, .fontExpansion, .fontExpansionCode, .fontHyphenation,
             .normalRunningFont, .slantedRunningFont, .sizedSlantedRunningFont, .beginColumnHeading,
             .endColumnHeading, .columnWidth, .columnSeparatorRule, .columnMargins, .textAreaTopOffset,
             .pageNumber, .pageNumberFormat, .pageStyle, .thisPageStyle, .namedPageStyleOverride, .onceHeadError,
             .leadingFootnote, .columnEnlargement, .columnFootnote, .classRunningHead, .restorePageCounter, .pdfMedia, .dimension,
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
            placedFloats.installIfNeeded(limits)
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
            try clearColumn(afterNewPage: true)
        case .raggedBottom(let value): raggedBottom = value
        case .directShipout(let box): try shipExplicitBox(box)
        case .spaceFactorCodes(let values): spaceFactorCodes = values
        case .verticalKern(let amount):
            guard !horizontalMode else { throw BarenError("A vertical kern requires vertical mode") }
            insertSourceKern(amount)
        case .setPreviousParagraphLines(let count):
            previousParagraphLines = count
            assignedParagraphLines = true
            displayParagraph?.assignedLines = count
        case let .setPreviousDepth(value, point):
            guard !horizontalMode else { throw EngineDiagnostic(point: point, reason: "Previous depth is defined only in vertical mode") }
            previousDepthOverride = value
        case .setSpaceFactor(let value, let point, let adjust):
            guard horizontalMode else { throw EngineDiagnostic(point: point, reason: "Space factor is defined only in horizontal mode") }
            spaceFactor = adjust && value > 1000 && spaceFactor < 1000 ? 1000 : value
        case let .unpackHorizontalBox(id, writes, point):
            try unpackHorizontalBox(id, writes: writes, at: point)
        case let .takeLastHorizontalBox(id, point):
            try takeLastHorizontalBox(id, at: point)
        case .removeParagraphIndent:
            if horizontalBoxes.isEmpty && words.isEmpty && word.fragments.isEmpty { implicitZeroIndent = nil }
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
            if word.endsInPackedBox { break }
            if word.fragments.last?.horizontalPenalty != nil {
                word.fragments.removeLast()
                lastHorizontalGlue = word.trailingGlue
            // Removing a retained hbox tail must not also remove an older
            // paragraph penalty after an unhbox empties the current word.
            } else if hasTrailingParagraphPenalty {
                word = words.removeLast()
                word.clearParagraphPenalty()
                lastHorizontalGlue = word.trailingGlue
            }
        case .removeLastKern(let point):
            guard horizontalMode else {
                throw EngineDiagnostic(point: point, reason: "Removing a kern from the outer vertical page builder is unsupported")
            }
            try settleStockGlyphs()
            switch try word.removeLastKern(at: point) {
            case .fragment:
                lastHorizontalGlue = word.trailingGlue
                nextTextStartsFragment = true
            case .leading: lastHorizontalGlue = word.trailingGlue
            case .none: break
            }
        case .removeLastGlue(let point):
            if !horizontalMode {
                // TeX does nothing when the vertical tail is not glue. Keep
                // the page geometry and previous depth intact in that case.
                // Observed glue includes a zero-width or discarded top skip;
                // neither may silently become a no-op merely because this
                // builder has no retained width available to remove.
                guard !verticalTail.hasProcessedGlue else {
                    throw EngineDiagnostic(point: point, reason: "Removing vertical glue with unskip is unsupported")
                }
                break
            }
            if word.fragments.isEmpty, lastHorizontalGlue != nil {
                if !word.additionalLeading.isEmpty { word.additionalLeading.removeLast() }
                else { word.clearLeadingGap() }
                if horizontalBoxes.isEmpty { try undoRemovedGlueBreak() }
            } else {
                try word.removeTrailingGlue(insideBox: !horizontalBoxes.isEmpty, using: textFaces)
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
            let sfcode = spaceFactorCodes[scalar.value]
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
            try appendEncodedGlyph(symbol.glyph(face: textFaces.active.font, at: size), at: source)
        case let .ot1Text(accent, source):
            try appendEncodedGlyph(accent.glyph(face: textFaces.active.font, at: size), at: source)
        case let .text(text, source):
            try add(text, source: source, link: nil)
        case let .link(url, label, source):
            guard safeLink(url) else { throw BarenError("Unsupported link at \(source.file):\(source.line): \(url)") }
            try addDisplayText(label, source: source, link: url)
        case let .indent(insertBox, point):
            // In horizontal mode \noindent does nothing, while \indent appends
            // another indent box at the current position.
            if !horizontalMode { try startParagraph() }
            horizontalMode = true
            if insertBox { appendIndentBox(at: point) }
        case .paragraph, .rawParagraph:
            guard tabular == nil else { throw BarenError("Paragraphs inside a tabular cell are unsupported") }
            if !horizontalBoxes.isEmpty { return } // TeX ignores \par in restricted horizontal mode.
            try drainPendingNativeSourceContributions()
            // A paragraph command in outer vertical mode runs build_page
            // even if there is no line to flush (for example after a skip).
            if !horizontalMode { bodyPosition.spacing.contribute(holdingLastKern: true) }
            let end: ParagraphEnd = if case .rawParagraph = event { .primitive } else { .command }
            try flush(ending: end)
            horizontalMode = false
            if resumesAfterDisplay {
                bodyPosition.previousLine?.paragraphSkip += paragraphSkip
                resumesAfterDisplay = false
            }
        default: throw BarenError("Unexpected layout event in consumeText")
        }
    }

    private mutating func consumeSpecialsAndMarks(_ event: EngineEvent) throws {
        switch event {
        case .pageStyleInk(let ink): runningStyle.ink = RGBComponents(packed: ink)
        case .pageStyleRGBInk(let ink): runningStyle.ink = ink
        case .emptySpecial(let source):
            addMark(.positionedSpecial(.empty), source: source)
        case .pdfLink(let node):
            guard horizontalMode else {
                throw EngineDiagnostic(point: node.source, reason: "PDF link outside a horizontal list")
            }
            addMark(.pdfLink(node), source: node.source)
            word.fragments[word.fragments.count - 1].verticalRule = (nil, nil)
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
        case .runningHeadError(let reason): runningStyle.headError = reason
        case let .outerFolioPrefix(value, once): runningStyle[plainOnce: once].prefix = value
        case let .plainFolioError(value, once): runningStyle[plainOnce: once].error = value
        case let .plainFooterSize(value, once): runningStyle[plainOnce: once].size = value
        case let .plainRunningFont(face, once): runningStyle[plainOnce: once].font = face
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
            if horizontalMode { lastHorizontalGlue = nil; appendGap(0, at: point, isEmptyBox: true) }
            else {
                try drainPendingNativeSourceContributions()
                try ensurePage()
                let start = currentCut()
                let flex = try nextFlex(height: 0, paragraph: false)
                if let prev = bodyPosition.previousLine {
                    bodyPosition.y = prev.baseline + interline.distance(previousDepth: prev.depth, height: 0, override: previousDepthOverride)
                } else {
                    bodyPosition.y = firstBaseline(height: 0)
                }
                bodyPosition.y += bodyPosition.spacing.width
                bodyPosition.spacing.consumeGeometry()
                verticalTail.clearGlue()
                observeVerticalNode(1)
                boxes.append(PageBox(start: start, baseline: bodyPosition.y, height: 0, depth: 0,
                                     cumulativeFlex: flex, widthContribution: 0))
                previousDepthOverride = nil
                bodyPosition.previousLine = (bodyPosition.y, 0, 0)
                hasBody = true
                bodyPosition.spacing.canBreakAtGlue = true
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
            word = ParagraphWord(sealsJapaneseBox: japaneseParagraphSettingsWereUsed,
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
            try clearColumn(afterNewPage: false)
            if pageNumber.isMultiple(of: 2) {
                if case .clearToOddPageWithEmptyVerso = event { runningStyle.insertBlankVerso() }
                try ensurePage()
                try shipPage(at: pages.count - 1)
                try completePendingSheet()
                clearPageHistory()
                needPage = true
                bodyPosition.previousLine = nil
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
                bodyPosition.y = firstBaseline(height: 0)
                boxes.append(PageBox(start: start, baseline: bodyPosition.y, height: 0, depth: 0,
                                     cumulativeFlex: try topFlex(), widthContribution: 0))
                bodyPosition.previousLine = (bodyPosition.y, 0, 0)
                hasBody = true
                bodyPosition.spacing.canBreakAtGlue = false
                try insertVerticalGlue(glue)
                try insertVerticalGlue(TeXGlue(widthSP: 0))
            } else if boxes.isEmpty {
                topSpacing = (topSpacing ?? 0) + glue.widthSP
            } else {
                // In vertical mode the starred kernel form inserts a zero-height
                // rule followed by a no-break penalty before the requested skip.
                bodyPosition.spacing.canBreakAtGlue = false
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
            hyphenator.merge(updates, language: 0)
        case let .languageHyphenationExceptions(language, updates):
            hyphenator.merge(updates, language: language)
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
                appendNonprintingGap(at: point)
                if let replacement = try paragraphBreaker.discretionaryPart(lists.replacement) {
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
            if !horizontalBoxes.isEmpty { appendNonprintingGap(at: point); break }
            if !horizontalMode {
                try startParagraph()
                horizontalMode = true
                if paragraphIndent != 0 { appendIndentBox(at: point) }
                else if !suppressNextIndent { implicitZeroIndent = point }
            }
            guard let glyph = textFaces.active.glyphs[Int(45 - 32)] else { throw BarenError("Missing discretionary hyphen") }
            word.hyphenAtBreak = Fragment(font: textFaces.active.font, text: "-", source: point, link: nil, size: size, width: glyph.width)
            try horizontalPenalty(0, point: point)
        case let .textLineBreak(starred, extra, point), let .adjustedTextLineBreak(starred, extra, point):
            guard horizontalMode else { throw EngineDiagnostic(point: point, reason: "There's no line here to end") }
            if (starred || extra != nil) && (!horizontalBoxes.isEmpty || packedParagraph != nil) {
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
            if horizontalMode { lastHorizontalGlue = nil } else { verticalTail.clearGlue() }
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
        let penalty = try finishPage(.newPage)
        // newpage ends in a penalty even when the page builder had no
        // material to ship. Its non-glue tail replaces any empty
        // paragraph skip or discarded top glue observed beforehand.
        verticalTail.clearGlue()
        observeVerticalNode(13, penalty: penalty)
    }

    private mutating func consumePageAndFontSettings(_ event: EngineEvent) throws {
        switch event {
        case .classDocument:
            classDocument = true
            // The standard LaTeX output routine restores punctuation space factors
            // using the period's preamble sfcode before it typesets the heads.
            frenchRunningHeads = spaceFactorCodes[46] == 1000
        case let .normalFontSize(value): footerSize = value
        case let .textFontParameter(name, size, number, value):
            let key = FontInstance(name: name, size: size)
            setFontParameter(value, number: number, for: key)
        case let .fontProtrusionCode(name, size, slot, right, code):
            setFontProtrusionCode(code, for: FontProtrusionCode(name: name, size: size, slot: slot, right: right))
        case let .fontExpansion(name, size, stretch, shrink, step):
            let instance = FontInstance(name: name, size: size)
            let spec = FontExpansion(stretch: stretch, shrink: shrink, step: step)
            updateFontExpansion { $0.fonts[instance] = spec }
        case let .fontExpansionCode(name, size, slot, code):
            let key = ExpansionCharacter(font: .init(name: name, size: size), slot: slot)
            updateFontExpansion { $0.codes[key] = code == 1000 ? nil : code }
        case let .fontHyphenation(face, allowed):
            hyphenator.setHyphenation(allowed, for: face)
        case let .normalRunningFont(face): runningStyle.normalFont = face
        case let .slantedRunningFont(face):
            runningStyle.slantedFont = face
            runningStyle.slantedSize = nil
        case let .sizedSlantedRunningFont(face, sizeSP):
            runningStyle.slantedFont = face
            runningStyle.slantedSize = sizeSP
        case let .beginColumnHeading(point):
            guard capturingColumnHeading == nil, openFloat == nil, enclosingLayouts.isEmpty else {
                throw EngineDiagnostic(point: point, reason: "Nested full-width column heading")
            }
            self = try internalVerticalBox(width: textWidth)
            capturingColumnHeading = point
        case .endColumnHeading: try finishColumnHeading()
        case let .columnWidth(width): columnWidth = width
        case let .columnSeparatorRule(width): columnRule = width
        case let .columnMargins(odd, even):
            columnMargins = (odd, even)
            if needPage, firstColumn == nil { left = physicalColumnLeft }
        case let .textAreaTopOffset(value):
            firstBaselineOffset = value
            usesTopSkip = true
        case let .pageNumber(value, localDepth):
            assignPageNumber(value, localDepth: localDepth)
        case let .pageNumberFormat(format): runningStyle.format = format
        case let .pageStyle(style): runningStyle.select(style)
        case let .thisPageStyle(style): runningStyle.selectOnce(style)
        case let .namedPageStyleOverride(style, command, reset, live):
            runningStyle.selectOnce(style, command: command, resetsTopSkip: reset, head: live)
        case let .onceHeadError(reason): runningStyle.overrideError = reason
        case let .leadingFootnote(page, height, depth, skip, source):
            try admitVerticalFootnote(ColumnFootnote(page: page, height: height, depth: depth, skip: skip,
                                                     limit: 1_073_741_823, writes: [], source: source))
        case let .columnEnlargement(extra, source):
            guard openFloat == nil, capturingColumnHeading == nil, enclosingLayouts.isEmpty else {
                throw EngineDiagnostic(point: source, reason: "An enlarged-page insertion needs an outer column")
            }
            if horizontalMode {
                addMark(.enlargement(extra, source), source: source)
            } else {
                try enlargeColumn(by: extra, at: source)
            }
        case let .columnFootnote(note):
            guard openFloat == nil, capturingColumnHeading == nil else {
                throw EngineDiagnostic(point: note.source, reason: "A footnote inside floating or boxed material is unsupported")
            }
            if horizontalMode {
                addMark(.footnote(note), source: note.source)
            } else {
                try admitVerticalFootnote(note)
            }
        case let .classRunningHead(id, once): runningStyle.setClassHead(id, once: once)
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
            try textFaces.selectFamily(family, at: size)
        case let .fontSelection(sizeSP, baselineSP):
            try textFaces.selectSize(sizeSP)
            interline.leading = baselineSP
        case let .header(text):
            try flush()
            header = text.segments.filter { !$0.isEmpty }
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
            word.fragments.append(Fragment(formula: InlineFormula(box, surround: 0, isRule: true), text: "", source: point,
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
                if bracketWidth != nil {
                    previousDepthOverride = InterlineGap.ignoredDepth
                    // The implicit line also enters the enclosing vbox. Its
                    // preceding depth belongs to that list, not this capture.
                    packedParagraph?.insert(.previousDepth(InterlineGap.ignoredDepth))
                }
                try consume(.indent(true, point))
                if let bracketWidth { appendGap(bracketWidth, at: point, isEmptyBox: true) }
            } else if !horizontalMode {
                // Count the implicit line without adding a physical
                // box in the compact class. A vertical assignment
                // belongs to the preceding paragraph.
                previousParagraphLines = 1
                assignedParagraphLines = false
            }
            displayParagraph = try prepareDisplayParagraph()
        case let .beginDisplayAlignment(_, indent, point):
            guard displayAlignmentIndent == nil else { throw EngineDiagnostic(point: point, reason: "Nested display alignment") }
            // TeX starts an empty indented paragraph when $$ is encountered
            // in vertical mode. Display alignments always use the full skips.
            if let prepared = displayParagraph {
                displayParagraph = nil
                if !prepared.horizontal {
                    try consume(.indent(true, point))
                    try flush(beforeDisplay: true)
                    // The implicit line precedes assignments scanned
                    // between the math shift and the alignment.
                    if let count = prepared.assignedLines {
                        previousParagraphLines = count
                        assignedParagraphLines = true
                    }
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
            packedParagraph?.displaySpacing(penalties.beforeDisplay, skips.above)
            packedParagraph?.recordingAlignment = true
            if let above = skips.above { try insertVerticalGlue(above) }
        case let .endDisplayAlignment(skips, point):
            guard displayAlignmentIndent != nil else { throw EngineDiagnostic(point: point, reason: "Missing display alignment") }
            displayAlignmentIndent = nil
            packedParagraph?.recordingAlignment = false
            packedParagraph?.displaySpacing(penalties.afterDisplay, skips.below)
            try finishDisplaySpacing(skips.below)
            try resumeAfterDisplay(continuingParagraph: true)
            bodyPosition.previousLine?.paragraphSkip = 0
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
                appendImplicitIndent(at: point)
            }
        case let .italicCorrection(point): try insertItalicCorrection(at: point, fontCommand: false)
        case let .fontCommandItalicCorrection(point): try insertItalicCorrection(at: point, fontCommand: true)
        case let .horizontalKern(width, point):
            lastHorizontalGlue = nil
            guard horizontalMode else { try consume(.verticalKern(width)); break }
            try closeJapaneseRunBeforeSpacing(at: point)
            if horizontalBoxes.isEmpty && word.fragments.isEmpty && !words.isEmpty {
                try word.appendLeadingKern(width)
            } else {
                appendGap(width, at: point)
                word.fragments[word.fragments.count - 1].explicitKern = true
            }
        case let .horizontalGlue(glue, point):
            if !horizontalMode { try consume(.leaveVerticalMode(point)) }
            appendPendingDisplacement(at: point)
            try closeJapaneseRunBeforeSpacing(at: point)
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
            word = ParagraphWord()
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
                                 boxHeight: part.height, boxDepth: part.depth, shift: part.lastboxShift, runningRules: runningRules,
                                 isVertical: part.snapshot?.box.verticalList != nil)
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
                    nativeOuterStoredBox = try .remap(snapshot.box, using: part.writes, at: point)
                }
                defer { nativeOuterStoredBox = oldStoredBox }
                try flushVerticalBox()
                if parts.count == 1, let part = parts.first, part.boxNode {
                    observeVerticalNode(1, material: part.material)
                } else { observeVerticalNode(nil) }
            }
        case let .appendStoredBox(id, width, height, depth, writes, snapshot, point):
            appendPendingDisplacement(at: point)
            guard let content = storedBoxes[id] ?? (StoredHorizontalBox.isCompactStrutMaterial(id) ? ParagraphWord() : nil) else {
                throw EngineDiagnostic(point: point, reason: "Missing stored horizontal material")
            }
            guard content.fragments.count <= 1_000_000 - word.fragments.count else {
                throw EngineDiagnostic(point: point, reason: "Horizontal box material limit exceeded")
            }
            let wasHorizontal = horizontalMode
            if !wasHorizontal { try prepareOuterBoxBaselineGlue() }
            let alignShift = snapshot?.box.isBetweenAlignmentRows == true ? 0 : (displayAlignmentIndent ?? 0)
            if !wasHorizontal, alignShift != 0 {
                appendGap(alignShift, at: point)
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
                             material: id, runningRules: runningRules, isVertical: snapshot?.box.verticalList != nil)
            recordPackedDiscretionaryNode(from: firstFragment)
            word.height = max(word.height, height)
            word.depth = max(word.depth, depth)
            if !wasHorizontal {
                let oldRaw = nativeOuterBoxRaw
                let oldStoredBox = nativeOuterStoredBox
                defer { nativeOuterBoxRaw = oldRaw; nativeOuterStoredBox = oldStoredBox }
                nativeOuterBoxRaw = rawStoredBoxes[id]?.remappingWrites(writes)
                nativeOuterStoredBox = try snapshot.map {
                    try .remap($0.box, using: writes, at: point, shift: alignShift)
                }
                try flushVerticalBox()
                observeVerticalNode(1, material: id)
            }
        default: throw BarenError("Unexpected layout event in consumeStoredMaterial")
        }
    }

    private mutating func consumePackingAndHeadings(_ event: EngineEvent) throws {
        switch event {
        case .beginPackedParagraph(let point): try beginPackedParagraph(at: point)
        case .storePackedParagraph(let firstID, let end): try endPackedParagraph(firstID: firstID, end: end)
        case let .packedVerticalAdjustment(id, point):
            guard packedParagraph != nil, horizontalMode, horizontalBoxes.isEmpty else {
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
            word = ParagraphWord()
            spaceFactor = 1000
            horizontalMode = true
            ignoreFollowingSpaces = false
        case .alignmentGlueSetting(let setting):
            guard !horizontalBoxes.isEmpty else { throw BarenError("Missing row box for alignment glue") }
            horizontalBoxes[horizontalBoxes.count - 1].alignmentAdjustment = setting
        case .endHorizontalBox(let glue): try closeHorizontalBox(leaderGlue: glue)
        case let .endHorizontalLeader(glue, alignment):
            try closeHorizontalBox(leaderGlue: glue, alignment: alignment)
        case let .coalescingVerticalGlue(glue):
            try flush()
            horizontalMode = false
            if nativeSource.hasPending, !nativeSource.isDraining {
                try nativeSource.coalesce(glue)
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
            try textFaces.selectFamily(textFaces.active.font, at: saved * 13 / 10)
            try startParagraph()
            horizontalMode = true
            try addDisplayText(label, source: source, link: nil)
            try flush(role: "heading")
            try textFaces.selectSize(saved)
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
            verticalTail.clearGlue()
            observeVerticalNode(9)
            return
        }
        try ensurePage()
        // A vertical PDF destination is laid down at the bottom of the
        // accumulated vertical list, before the next line's baseline glue.
        let bottom = boxes.last.map { $0.baseline + $0.depth } ?? (top - firstBaselineOffset)
        if recordsNativeColumnNodes { nativeColumnNodes.append(.mark(.anchor(id), source)) }
        placeMark(.anchor(id), at: left, y: bottom + bodyPosition.spacing.width)
        // Intervening stretch or shrink belongs to the vertical destination,
        // even when the preceding line did not move.
        pages[pages.count - 1].rules[pages[pages.count - 1].rules.count - 1].positionedSpecialVerticalFlex =
            (boxes.last?.cumulativeFlex ?? PageFlex()) + bodyPosition.spacing.flex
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
            appendImplicitIndent(at: point)
            horizontalMode = true
        }
        if japaneseParagraphSettingsWereUsed { try beginJapaneseSegment(before: .math) }
        let inParagraph = horizontalBoxes.isEmpty && measuredBoxDepth == 0
        let segments: [InlineMathSegment]
        let notices = MathAccentNotices()
        do {
            segments = try DisplayMath.inlineSegments(source, sizeSP: size, metrics: textFaces.regular,
                                                       parameters: parameters, inParagraph: inParagraph,
                                                       inHorizontalBox: !horizontalBoxes.isEmpty, notices: notices)
        } catch let error as BarenError { throw EngineDiagnostic(point: point, reason: error.description) }
        notices.append(to: &accentWarnings, at: point)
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
                if opening != 0 {
                    appendNonprintingGap(width: opening, at: point)
                    opening = 0
                }
                for glue in segment.leading {
                    word.fragments.append(Fragment(isInlineMathBoundary: true, flexGlue: glue, text: "", source: point,
                                                   link: nil, size: size, width: glue.widthSP))
                    word.width += glue.widthSP
                }
            }
            try registerMathDestinations(segment.box, at: point)
            appendFormulaBox(segment.box, opening: opening, closing: closing, at: point,
                             hasDisplayEdge: segment.hasDisplayEdge, discardableTail: !segment.hasNucleus && canDiscard,
                             sealed: !inParagraph, singleCharacter: segment.singleCharacter,
                             verticalBox: parameters.isSoleVerticalBox && segments.count == 1,
                             loneScript: segment.loneScript,
                             edges: inParagraph ? segment.marginEdges : nil)
            if let leader = segment.followingLeader { appendMathLeader(leader, at: point) }
            if segment.penalty != nil || segment.discretionary != nil {
                word.breakPenalty = segment.penalty ?? 0
                word.discretionary = segment.discretionary
                word.endsWithMathPenalty = true
                try finishWord()
            }
        }
    }

    private mutating func appendMathLeader(_ item: MathLeader, at point: SourcePoint) {
        let tile = item.tile
        let formula = InlineFormula(tile, surround: 0, closingSurround: 0, discardableTail: false)
        let fragment = Fragment(formula: formula, text: "", source: point, link: nil, size: size, width: tile.widthSP)
        let leader = HorizontalLeader(alignment: item.alignment, width: tile.widthSP,
                                      height: tile.ascentSP, depth: tile.descentSP, fragments: [fragment])
        appendHorizontalLeader(leader, glue: item.glue, at: point)
    }

    private mutating func appendHorizontalLeader(_ leader: HorizontalLeader, glue: TeXGlue, at point: SourcePoint) {
        word.leaderPrefixExtents[word.fragments.count] = (word.height, word.depth)
        word.fragments.append(Fragment(leader: leader, flexGlue: glue, text: "", source: point, link: nil,
                                       size: size, width: glue.widthSP))
        word.width += glue.widthSP
        word.height = max(word.height, leader.height)
        word.depth = max(word.depth, leader.depth)
    }

    private mutating func appendFormulaBox(_ box: MathBox, opening: Int64, closing: Int64, at point: SourcePoint,
                                           hasDisplayEdge: Bool, discardableTail: Bool, sealed: Bool,
                                           singleCharacter: Bool, verticalBox: Bool, loneScript: Bool,
                                           edges: InlineMathEdges?) {
        let width = box.widthSP + opening + closing
        let formula = InlineFormula(box, surround: opening, closingSurround: sealed ? 0 : closing, discardableTail: discardableTail)
        // Nonzero math-on/off nodes stop a packed edge search.
        var edge: Fragment.PackedMathEdge?
        // A sole vertical box hides its ink both inside a horizontal
        // wrapper and directly on the surrounding paragraph list.
        if verticalBox { edge = .verticalBox }
        if sealed && loneScript && box.runs.count == 1 && box.rules.isEmpty && box.inlineGlues.isEmpty {
            edge = opening == 0 && closing == 0 ? .scriptGlyph : .opaque
        }
        // The math boundaries alone do not count as a visible node.
        // An empty box inside the formula does, even if it paints nothing.
        word.fragments.append(Fragment(hasNoDisplayEdge: !hasDisplayEdge,
                                       isInlineMathBoundary: true, packedMathEdge: edge,
                                       singleMathCharacter: singleCharacter, inlineMathEdges: edges,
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
                japaneseDVICharacter: part.japaneseDVICharacter, outlineSizeSP: part.outlineSizeSP,
                horizontalPermille: part.horizontalPermille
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
                widthSP: part.widthSP, heightSP: part.heightSP, pgf: part.pgf,
                centeredScaleMarker: part.centeredScaleMarker, dviPaper: part.dviPaper, documentView: part.documentView, dviEmptySpecial: part.dviEmptySpecial, dviHyperref: part.dviHyperref, rotationAnchorID: part.rotationAnchorID, pdfLink: part.pdfLink,
                deferredIO: part.deferredIO, savesPosition: part.savesPosition
            ))
        }
        for destination in math.destinations {
            pages[page].anchors.append(destination.offset(byX: origin, y: baseline))
        }
        pendingIO[page, default: []].append(contentsOf: math.deferredOperationIDs)
    }

    private mutating func prepareDisplayParagraph() throws -> DisplayParagraph {
        let horizontal = horizontalMode
        let width = try flush(beforeDisplay: true)
        // pre_display_size uses the current text font after line breaking.
        // Reading it when the formula is placed can see a later selection.
        return DisplayParagraph(horizontal: horizontal, width: width, line: currentDisplayLine,
                                textQuad: textFaces.active.quad)
    }

    private mutating func placeMath(_ source: String, at point: SourcePoint, skips: DisplaySkips? = nil,
                                    parameters: MathParameters = .standard) throws {
        let paragraph: DisplayParagraph
        if let prepared = displayParagraph {
            paragraph = prepared
            displayParagraph = nil
        } else {
            paragraph = try prepareDisplayParagraph()
        }
        try insertVerticalPenalty(penalties.beforeDisplay)
        if skips == nil, recordsNativeColumnNodes {
            // The compact, unspaced display path has no TeX display glues
            // or implicit paragraph to transfer into a real output routine.
            nativeColumnNodes.append(.unsupported("Unspaced display has no native column handoff"))
        }
        let formula: MathBox
        let number: DisplayMathRow.Number?
        let notices = MathAccentNotices()
        do {
            (formula, number) = try DisplayMath.displayList(source, sizeSP: size, metrics: textFaces.regular,
                                                            parameters: parameters, notices: notices)
        } catch let error as BarenError { throw EngineDiagnostic(point: point, reason: error.description) }
        try ensurePage()
        let lowerLimit = min(paperHeight, top - firstBaselineOffset + textHeight)
        let displayMeasure = parameters.displayWidthOverrideSP ?? paragraph.line.widthSP
        let displayIndent = parameters.displayIndentOverrideSP ?? paragraph.line.indentSP
        let displayLeft = left + displayIndent
        let row: DisplayMathRow
        do {
            notices.append(to: &accentWarnings, at: point)
            row = try DisplayMathRow(formula: formula, measure: displayMeasure, number: number,
                                      usesDisplaySkips: skips != nil)
        } catch let error as BarenError {
            throw EngineDiagnostic(point: point, reason: error.description)
        } catch ParagraphBreakError.inputOutsideProfile {
            throw EngineDiagnostic(point: point, reason: "Display formula glue outside the supported range")
        }
        let firstHeight = row.firstHeight
        var baseline: Int64
        let below: TeXGlue?
        if let skips {
            let spacing = paragraph.spacing(for: row, skips: skips, displayIndent: displayIndent,
                                            paragraphIndent: paragraphIndent,
                                            bracketWidth: parameters.verticalBracketWidthSP)
            packedParagraph?.displaySpacing(penalties.beforeDisplay, spacing.above)
            if hasBody, let above = spacing.above {
                try bodyPosition.spacing.addFlex(of: above)
                if recordsNativeColumnNodes { nativeColumnNodes.append(.glue(above)) }
            }
            baseline = spacing.baseline(height: firstHeight, firstBaseline: firstBaseline(height: firstHeight),
                                        position: bodyPosition, interline: interline)
            below = spacing.below
        } else {
            packedParagraph?.displaySpacing(penalties.beforeDisplay, nil)
            baseline = bodyPosition.y + firstHeight
            below = nil
        }
        baseline += bodyPosition.spacing.width
        let math = row.box
        if let tag = row.leadingNumber {
            try appendDisplayMathBox(tag, x: displayLeft, baseline: baseline,
                                     precedingPenalty: penalties.beforeDisplay, at: point)
            try insertVerticalPenalty(10_000)
            packedParagraph?.insert(.penalty(10_000))
            baseline += interline.distance(previousDepth: tag.descentSP, height: math.ascentSP)
        }
        if row.residualOverfull || math.widthSP > measure || baseline + math.descentSP > lowerLimit {
            warnings.append("Overfull display math at " + point.file + ":" + String(point.line))
        }
        try appendDisplayMathBox(math, x: displayLeft + row.shift, baseline: baseline,
                                 precedingPenalty: row.leadingNumber != nil ? 10_000 : penalties.beforeDisplay, at: point)
        var lastDepth = math.descentSP
        if let tag = row.trailingNumber {
            try insertVerticalPenalty(10_000)
            packedParagraph?.insert(.penalty(10_000))
            baseline += interline.distance(previousDepth: math.descentSP, height: tag.ascentSP)
            try appendDisplayMathBox(tag, x: displayLeft + displayMeasure - tag.widthSP, baseline: baseline,
                                     precedingPenalty: 10_000, at: point)
            lastDepth = tag.descentSP
        }
        try resumeAfterDisplay(continuingParagraph: skips != nil)
        bodyPosition.previousLine = resumesAfterDisplay ? (baseline, lastDepth, 0) : nil
        bodyPosition.y = baseline + lastDepth + max(0, interline.leading) + (resumesAfterDisplay ? 0 : paragraphSkip)
        packedParagraph?.displaySpacing(penalties.afterDisplay, below)
        try finishDisplaySpacing(below)
    }

    private mutating func resumeAfterDisplay(continuingParagraph: Bool) throws {
        // TeX resumes in a fresh horizontal list. In particular, a label's
        // space hook must not see a skip from the line before the display.
        horizontalMode = true
        lastHorizontalGlue = nil
        spaceFactor = 1000
        resumesAfterDisplay = continuingParagraph
        try addParagraphLines(3, measured: continuingParagraph)
    }

    private mutating func finishDisplaySpacing(_ below: TeXGlue?) throws {
        try insertVerticalPenalty(penalties.afterDisplay)
        guard let below else { return }
        try insertVerticalGlue(below)
        // TeX's resume_after_display runs build_page before reading the
        // next token. Both the depth and the glue's shrink are visible
        // even when the resumed paragraph contains no text.
        bodyPosition.spacing.contribute()
    }

    private mutating func appendDisplayMathBox(_ math: MathBox, x: Int64, baseline: Int64,
                                               precedingPenalty: Int64, at point: SourcePoint) throws {
        try registerMathDestinations(math, at: point)
        let boxStart = currentCut()
        let flex = try nextFlex(height: math.ascentSP, paragraph: false)
        bodyPosition.spacing.consumeGeometry()
        verticalTail.clearGlue()
        if recordsNativeColumnNodes || packedParagraph != nil {
            // Keep the original math and its deferred operations together.
            // No reconstruction from the painted page is involved.
            var line = ParagraphWord()
            let formula = InlineFormula(math, surround: 0, closingSurround: 0, discardableTail: false)
            line.fragments.append(Fragment(formula: formula, text: "", source: point,
                                         link: nil, size: size, width: math.widthSP))
            line.width = math.widthSP
            let shape = LineMeasure(indentSP: x - left, widthSP: math.widthSP)
            if packedParagraph != nil {
                let lineSize = size
                packedParagraph?.append(line, raw: nil, precedingPenalty: 0,
                                        measure: shape, height: math.ascentSP, depth: math.descentSP, size: lineSize)
            } else {
                appendNativeInterlineGlue(height: math.ascentSP, previousDepth: boxes.last?.depth)
                try deliverNativeLine(line, originX: x, measure: shape,
                                      height: math.ascentSP, depth: math.descentSP, penalty: precedingPenalty,
                                      source: point, displayBaseline: baseline)
            }
        }
        drawMath(math, x: x, baseline: baseline, at: point)
        boxes.append(PageBox(start: boxStart, baseline: baseline, height: math.ascentSP,
                             depth: math.descentSP, cumulativeFlex: flex,
                             widthContribution: x - left + math.widthSP))
        hasBody = true
    }

    private func safeLink(_ text: String) -> Bool {
        // An empty name is only a missing destination, resolved at shipout.
        if text.hasPrefix("#") { return true }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
        return (["http", "https"].contains(scheme) && url.host != nil) || scheme == "mailto"
    }

    static func validateDimension(_ name: String, _ value: Int64) throws {
        // NFSS assigns the requested baseline before applying linespread.
        // This observable intermediate value can exceed the final page size.
        let limit: Int64 = (name == "lineskiplimit" || name == "baselineskip") ? 1_073_741_823 : 4_000 * sp
        guard (value >= 0 || ["parindent","parskip","topskip","baselineskip","lineskip","lineskiplimit"].contains(name)),
              value >= -limit, value <= limit else { throw BarenError("Layout dimension out of range: \(name)") }
    }

    private mutating func setDimension(_ name: String, _ value: Int64) throws {
        try Self.validateDimension(name, value)
        switch name {
        case "paperwidth", "paperheight":
            if !pages.isEmpty && !needPage { throw BarenError("Change paper size before a new page") }
            if name == "paperwidth" { paperWidth = value } else { paperHeight = value }
        case "textwidth":
            // A nested vertical list has its own frame. A minipage can
            // assign and restore the document register inside it without
            // widening that frame. Line measures follow hsize independently.
            if enclosingLayouts.isEmpty { textWidth = value }
        case "textheight": textHeight = value
        case "maxdepth": maxDepth = value
        case "topskip":
            usesTopSkip = true
            top += value - firstBaselineOffset
            firstBaselineOffset = value
        case "leftmargin": left = value
        case "topmargin": top = value
        case "lineskip": interline.lineSkip = value
        case "lineskiplimit": interline.limit = value
        case "baselineskip": interline.leading = value
        case "footskip": footSkip = value
        case "parskip": paragraphSkip = value
        case "parindent": paragraphIndent = value
        case "fontsize": try textFaces.selectSize(value)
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
        if horizontalMode { lastHorizontalGlue = nil } else { verticalTail.clearGlue() }
        if !horizontalMode {
            switch mark {
            case .pageMark: observeVerticalNode(5)
            case .enlargement, .footnote: observeVerticalNode(4)
            case .float: observeVerticalNode(nil)
            default: observeVerticalNode(9)
            }
        }
        if horizontalMode {
            word.fragments.append(Fragment(mark: mark, text: "", source: source, link: nil, size: size, width: 0))
        } else if needPage || pages.isEmpty {
            if classDocument, case .anchor(let id) = mark {
                pendingMarks.append(.leadingDestination(id, afterTopSpace: topSpacing))
            } else {
                pendingMarks.append(mark)
            }
        } else {
            if let id = mark.deferredOperationID {
                let bottom = boxes.last.map { $0.baseline + $0.depth } ?? (top - firstBaselineOffset)
                verticalIOFlex[id] = (boxes.last?.cumulativeFlex ?? PageFlex()) + bodyPosition.spacing.flex
                placeMark(mark, at: left, y: bottom + bodyPosition.spacing.width)
            } else if mark.usesVerticalPosition {
                let bottom = boxes.last.map { $0.baseline + $0.depth } ?? (top - firstBaselineOffset)
                placeMark(mark, at: left, y: bottom + bodyPosition.spacing.width)
                pages[pages.count - 1].rules[pages[pages.count - 1].rules.count - 1].positionedSpecialVerticalFlex =
                    (boxes.last?.cumulativeFlex ?? PageFlex()) + bodyPosition.spacing.flex
            } else {
                placeMark(mark, at: left, y: bodyPosition.previousLine?.baseline ?? bodyPosition.y)
            }
            if boxes.isEmpty, usesTopSkip, openFloat == nil, capturingColumnHeading == nil {
                breakHistory.includeLeadingMaterial(in: currentCut())
            }
            bodyPosition.spacing.canBreakAtGlue = true
        }
    }

    private mutating func placeMark(_ mark: LayoutMark, at x: Int64, y: Int64) {
        let page = pages.count - 1
        switch mark {
        case .pdfLink(let node):
            pages[page].trackPaintOrder(forAnchorsOnly: true)
            let index = pages[page].rules.count
            pages[page].paintOrder?.append(PaintStep(kind: "rule", index: index))
            pages[page].rules.append(PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0, pdfLink: PackedPDFLink(node)))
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
        case .enlargement, .footnote:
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
                       writes: pendingIO[page]?.count ?? 0, marks: runningMarks[page]?.count ?? 0,
                       footnotes: columnFootnotes.count, enlargement: enlargement,
                       nativeLines: nativeColumnLines.count, nativeNodes: nativeColumnNodes.count)
    }

    private mutating func enlargeColumn(by extra: Int64, at point: SourcePoint) throws {
        guard classDocument, holdingInserts <= 0, customOutputAt == nil else {
            throw EngineDiagnostic(point: point, reason: "An enlarged-page insertion needs standard column output")
        }
        try ensurePage()
        bodyPosition.spacing.contribute()
        verticalTail.clearGlue()
        bodyPosition.spacing.canBreakAtGlue = true
        try admitEnlargement(.init(amount: extra, boxes: boxes.count, notes: columnFootnotes.count,
            spacing: bodyPosition.spacing.width, shrink: bodyPosition.spacing.flex.shrink, source: point))
        observeVerticalNode(4)
    }

    // An insertion returned by an earlier cut is measured with the new
    // topskip, depth limit and preceding notes, before rescoring the cuts.
    private mutating func admitEnlargement(_ request: ColumnEnlargement.Request) throws {
        guard (0...boxes.count).contains(request.boxes), (0...columnFootnotes.count).contains(request.notes) else {
            throw BarenError("Invalid enlarged-page insertion position")
        }
        let last = request.boxes == 0 ? nil : boxes[request.boxes - 1]
        let used = last.map { total(at: $0) + min($0.depth, activeMaxDepth) + request.spacing } ?? 0
        let totals = request.notes == columnFootnotes.count
            ? insertions : InsertionTotals(columnFootnotes.prefix(request.notes))
        let adjustment = footnoteReserve - totals.reserved
        let shrink = (last?.cumulativeFlex.shrink ?? 0) + request.shrink
            + totals.flex.shrink + pageShrinkAdjustment
        try enlargement.add(request.amount, to: packedColumnHeight,
                            available: pageGoal + adjustment - used + shrink, at: request.source)
        enlargementRequests.append(request)
        pageGoal += request.amount
    }

    private mutating func admitVerticalFootnote(_ note: ColumnFootnote) throws {
        try ensurePage()
        // Finishing a vertical insertion runs the page builder. Glue and
        // kern nodes before the insertion are now visible to register reads.
        bodyPosition.spacing.contribute()
        verticalTail.clearGlue()
        bodyPosition.spacing.canBreakAtGlue = true
        try admitFootnote(note)
        observeVerticalNode(4)
        try recordLeadingFootnoteBreak()
    }

    // The first topskip can break after an insertion that precedes all boxes.
    // Replay needs independent proof because it reserves notes before rebasing.
    private mutating func recordLeadingFootnoteBreak() throws {
        guard boxes.isEmpty, usesTopSkip, openFloat == nil, capturingColumnHeading == nil else { return }
        let point = PageBreakPoint(cut: currentCut(), penalty: 0, atGlue: true)
        try breakHistory.recordLeadingFootnote(point, cost: breakMetrics.score(point, boxes: boxes, footnotes: columnFootnotes))
    }

    private mutating func updateInsertionTotals(appending note: ColumnFootnote? = nil) {
        let previous = footnoteReserve
        if let note {
            columnFootnotes.append(note)
            insertions.append(note)
        } else {
            insertions = InsertionTotals(columnFootnotes[...])
        }
        if !needPage {
            pageGoal += previous - footnoteReserve
            columnPackingGoal += previous - footnoteReserve
        }
    }

    private mutating func admitFootnote(_ note: ColumnFootnote) throws {
        while true {
            let prior = insertions.height(for: note)
            let addedShrink = prior == nil ? note.skip.shrink.amountSP : 0
            let request = FootnoteAdmission(
                bodyHeight: bodyColumnHeight, available: needPage ? bodyColumnHeight - footnoteReserve : pageGoal,
                used: boxes.last.map { total(at: $0) + min($0.depth, activeMaxDepth) + bodyPosition.spacing.width } ?? 0,
                shrink: (boxes.last?.cumulativeFlex.shrink ?? 0) + bodyPosition.spacing.flex.shrink
                    + insertions.flex.shrink + addedShrink + pageShrinkAdjustment,
                classHeightBefore: prior, boxCount: boxes.count,
                beforePage: needPage, unheldStock: holdingInserts <= 0 && customOutputAt == nil,
                singleColumn: columnWidth == nil)
            switch try request.decide(note, admitted: columnFootnotes, history: breakHistory) {
            case .reserve(let reservation, _):
                var admitted = note
                admitted.reservation = reservation
                if reservation.callerBox != nil {
                    admitted.callerSpacing = (bodyPosition.spacing.width, bodyPosition.spacing.flex.shrink)
                }
                updateInsertionTotals(appending: admitted)
                return
            case .retry(let earlier):
                // Re-evaluate against the new column after rebasing the lines.
                try ship(at: earlier)
            }
        }
    }

    private func topFlex() throws -> PageFlex {
        var flex = PageFlex()
        if let glue = pageGlues["topskip"] { try flex.add(glue) }
        return flex
    }

    private func nextFlex(height: Int64, paragraph: Bool) throws -> PageFlex {
        guard let last = boxes.last else { return try topFlex() }
        var flex = last.cumulativeFlex + bodyPosition.spacing.flex
        if paragraph, !flushingOuterVerticalBox,
           let glue = activeParagraphGlue ?? pageGlues["parskip"] { try flex.add(glue) }
        if let gap = interline.gap(previousDepth: previousDepthOverride ?? last.depth, height: height),
           let glue = pageGlues[gap.register] { try flex.add(glue) }
        return flex
    }

    private mutating func drainPendingNativeSourceContributions() throws {
        guard !horizontalMode, horizontalBoxes.isEmpty, measuredBoxDepth == 0, enclosingLayouts.isEmpty,
              nativeSource.beginDrain() else { return }
        defer { nativeSource.endDrain() }
        while let event = try nativeSource.next() {
            if case .appendStoredBox = event {
                // These boxes were already interline-spaced in a vbox.
                // Restore the live outer depth, including intervening source
                // assignments, rather than using the last inner box's depth.
                let outer = currentPreviousDepth
                previousDepthOverride = InterlineGap.ignoredDepth
                try consume(event)
                previousDepthOverride = outer
            } else {
                try consume(event)
            }
            switch event {
            case .addVerticalGlue, .verticalLeaders, .verticalKern: bodyPosition.processedNativeSourceSpacing = true
            default: break
            }
        }
    }

    private mutating func contributeVerticalGlue(_ glue: TeXGlue, leader: VerticalLeader?) throws {
        try flush()
        horizontalMode = false
        if !nativeSource.isDraining, !replayingReturnedOutput,
           recordsNativeColumnNodes, customOutputAt != nil || nativeSource.hasPending {
            try nativeSource.append(.verticalSkip(glue, leader: leader))
        } else if leader == nil, customOutputAt == nil, !nativeSource.isDraining,
                  !replayingReturnedOutput, enclosingLayouts.isEmpty, measuredBoxDepth == 0,
                  openFloat == nil, capturingColumnHeading == nil {
            verticalTail.enqueue(glue)
        } else { try insertVerticalGlue(glue, leader: leader) }
    }

    private mutating func drainSourceSkips() throws {
        guard verticalTail.hasSourceSkips else { return }
        for glue in verticalTail.takeSourceSkips() {
            try JobDeadline.check()
            try insertVerticalGlue(glue)
        }
    }

    private var heldOutputDepth: Int64 { min(boxes.last?.depth ?? 0, activeMaxDepth) }

    private mutating func recordColumnDiscard(_ width: Int64) {
        guard width != 0, boxes.isEmpty, enclosingLayouts.isEmpty, !retainsFloatNodes,
              firstColumn?.flushSource?.awaitsFirstBox == true else { return }
        firstColumn?.flushSource?.discarded += width
    }

    private mutating func insertSourceKern(_ amount: Int64) {
        insertVerticalKern(amount, retain: !boxes.isEmpty || openFloat != nil || capturingColumnHeading != nil)
    }

    // Both source and replayed kern nodes update the last-node registers
    // even when discarded. Only the source can belong to a captured box.
    private mutating func insertVerticalKern(_ amount: Int64, retain: Bool) {
        verticalTail.clearGlue()
        observeVerticalNode(12, kern: amount)
        guard retain else { recordColumnDiscard(amount); return }
        if recordsNativeColumnNodes { nativeColumnNodes.append(.kern(amount)) }
        bodyPosition.spacing.appendKern(amount, depth: heldOutputDepth)
    }

    mutating func insertVerticalGlue(_ glue: TeXGlue, leader: VerticalLeader? = nil) throws {
        if let leader, !recordsNativeColumnNodes || columnWidth != nil || openFloat != nil
            || capturingColumnHeading != nil || applyNativeColumnOutput == nil {
            throw EngineDiagnostic(point: leader.source, reason: "Vertical leaders require a packed box or a live single column")
        }
        if bodyPosition.spacing.canBreakAtGlue { try considerBreak(0, atGlue: true) }
        bodyPosition.spacing.canBreakAtGlue = false
        observeVerticalNode(11)
        guard !boxes.isEmpty || openFloat != nil || capturingColumnHeading != nil else {
            recordColumnDiscard(glue.widthSP)
            verticalTail.setGlue(glue, retained: false)
            return
        }
        verticalTail.setGlue(glue, retained: true)
        if recordsNativeColumnNodes { nativeColumnNodes.append(.glue(glue, leader: leader)) }
        try bodyPosition.spacing.appendGlue(glue, depth: heldOutputDepth)
    }

    // A class can add space after already-emitted vertical glue. Only the
    // most recent skip participates in the maximum.
    private mutating func addVerticalSpace(_ glue: TeXGlue) throws {
        var replacement = glue
        if let last = verticalTail.observedGlue, last.widthSP != 0 {
            if glue.widthSP <= last.widthSP {
                guard glue.widthSP < 0, last.widthSP > 0 else { return }
                guard let combined = last.adding(glue) else { throw BarenError("Vertical glue arithmetic overflow") }
                replacement = combined
            }
            if let retained = verticalTail.retainedGlue {
                try bodyPosition.spacing.removeGlue(retained)
                if recordsNativeColumnNodes {
                    if case .glue(_, .some)? = nativeColumnNodes.last {
                        // Keep the leader and cancel its glue separately.
                        nativeColumnNodes.append(.glue(retained.negated))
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
        guard let skip = verticalTail.retainedGlue, skip.widthSP != 0 else {
            try insertVerticalPenalty(penalty)
            return
        }
        let previous = bodyPosition.previousDepth(override: previousDepthOverride)
        let depth = ignoringDepth || previous == InterlineGap.ignoredDepth ? 0 : min(previous, maxDepth)
        guard let cancel = skip.adding(TeXGlue(widthSP: depth)) else {
            throw BarenError("Vertical glue arithmetic overflow")
        }
        try insertVerticalGlue(cancel.negated)
        try insertVerticalPenalty(penalty)
        if depth != 0 { try insertVerticalGlue(TeXGlue(widthSP: depth)) }
        try insertVerticalGlue(skip)
    }

    private var outerAdjustmentScope: OuterParagraphAdjustments.Scope {
        if packedParagraph != nil || !horizontalBoxes.isEmpty || measuredBoxDepth != 0 {
            return .unavailable
        }
        if openFloat != nil || capturingColumnHeading != nil { return .spacingOnly }
        if !enclosingLayouts.isEmpty { return .unavailable }
        if lineNumberOutput?() != nil { return .numberedSpacing }
        if hasFloatingMaterial || columnWidth != nil || columnHeading != nil || !columnFootnotes.isEmpty {
            return .spacingOnly
        }
        return .full
    }

    private mutating func appendOuterAdjustment(_ id: Int, _ material: [OuterAdjustmentNode],
                                                at point: SourcePoint) throws {
        guard horizontalMode, outerAdjustmentScope.accepts(material) else {
            throw EngineDiagnostic(point: point, reason: "Outer paragraph vertical adjustments require a single unframed column without insertions unless they contain only supported spacing")
        }
        try outerAdjustments.register(id, material, at: point)
        word.fragments.append(Fragment(verticalAdjustment: id, text: "", source: point, link: nil, size: size, width: 0))
        lastHorizontalGlue = nil
        nextTextStartsFragment = true
    }

    mutating func insertVerticalPenalty(_ penalty: Int64, lineLink: PDFLinkContinuation? = nil) throws {
        try drainPendingNativeSourceContributions()
        bodyPosition.spacing.contribute()
        // A float or full-width introduction is a natural vertical box.
        // Preserve its penalty nodes without firing the outer page builder.
        let selectedHere = try enclosingLayouts.isEmpty &&
            considerBreak(penalty, hasNativePenaltyNode: true, lineLink: lineLink)
        if recordsNativeColumnNodes, !boxes.isEmpty {
            nativeColumnNodes.append(.penalty(selectedHere ? PageBreakCost.forbidden : penalty))
        }
        bodyPosition.spacing.canBreakAtGlue = false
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
        implicitZeroIndent = nil
        try drainPendingNativeSourceContributions()
        bodyPosition.spacing.contribute()
        previousParagraphLines = 0
        layoutLineCount = 0
        assignedParagraphLines = false
        currentWordLanguage = ParagraphWord.Language(paragraphParameters)
        if !resumesAfterDisplay { bodyPosition.previousLine?.paragraphSkip = paragraphSkip }
        holdHeadingBreak = false
        spaceFactor = 1000
        if bodyPosition.spacing.canBreakAtGlue { try considerBreak(0, atGlue: true) }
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
        } else if !resumesAfterDisplay {
            recordColumnDiscard(pageGlues["parskip"]?.widthSP ?? paragraphSkip)
        }
        bodyPosition.spacing.canBreakAtGlue = false
        verticalTail.startParagraph()
        observeVerticalNode(11)
    }

    private var breakMetrics: PageBreakMetrics {
        PageBreakMetrics(goal: pageGoal, origin: top - firstBaselineOffset, maxDepth: activeMaxDepth,
                         shrinkAdjustment: pageShrinkAdjustment, footnoteReserve: footnoteReserve,
                         enlargement: enlargement, insertionFlex: insertions.flex)
    }

    private func total(at box: PageBox) -> Int64 {
        breakMetrics.total(at: box)
    }

    private mutating func recordBreak(_ point: PageBreakPoint) -> Bool {
        let cost = breakMetrics.score(point, boxes: boxes, footnotes: columnFootnotes)
        return breakHistory.record(point, cost: cost)
    }

    // A forced line pass returns the selected body unchanged. Only
    // the new material joins the suspended vertical list. prev_depth
    // belongs to the caller, even when the added line box has a depth.
    @inline(never)
    private mutating func performLineNumberOutput(at point: PageBreakPoint, penalty: Int64,
                                                  source: SourcePoint, link: PDFLinkContinuation?) throws {
        guard let applyNativeCustomOutput, !applyingLineNumber, enclosingLayouts.isEmpty else {
            throw EngineDiagnostic(point: source, reason: "Nested or detached line-number output is unsupported")
        }
        applyingLineNumber = true
        defer { applyingLineNumber = false }
        advanceTeXMarks((runningMarks[pages.count - 1] ?? []).prefix(point.cut.marks))
        let column = NativeColumnMaterial(nodes: [], destinations: [], goal: pageGoal,
            maximumDepth: activeMaxDepth, outputPenalty: penalty,
            selectedBoxCount: boxes.count, hasFloatingMaterial: false,
            entry: StandardOutputEntry(number: pageNumber, marks: texMarks, firstColumn: isFirstColumn,
                penalty: penalty, dimensions: outputDimensions(at: point)),
            hasLivePageOverride: false, layouts: try nativeColumnLayouts(includingFrame: false),
            heldLineDepth: point.absorbedDepth == nil ? (boxes.last?.depth ?? 0) : 0)
        let output = try applyNativeCustomOutput(column)
        guard output.pages.isEmpty, output.pageNumber == pageNumber else {
            throw EngineDiagnostic(point: source, reason: "A line-number pass cannot ship or renumber a page")
        }
        adoptNativeColumnMaterial(output.material)
        switch output.returned {
        case .prefix(let marks):
            for (mark, at) in marks { addMark(mark, source: at) }
        case let .contributions(list, suffix):
            guard suffix.isEmpty else { throw BarenError("Unexpected line-number contribution suffix") }
            try appendLineNumberMaterial(list, link: link)
        }
    }

    private var applyingLineNumber = false

    private mutating func appendLineNumberMaterial(_ list: [NativeOutputContribution], link: PDFLinkContinuation?) throws {
        let wasHorizontal = horizontalMode
        horizontalMode = false
        defer { horizontalMode = wasHorizontal }
        let savedDepth = previousDepthOverride
        let count = boxes.count
        let previous = bodyPosition.previousLine, y = bodyPosition.y
        for node in list {
            switch node {
            case let .box(box, writes, point):
                try appendReturnedOutputBox(box, writes: writes, at: point, continuing: link)
            case .glue(let glue, let leader): try insertVerticalGlue(glue, leader: leader)
            case .kern(let amount): insertVerticalKern(amount, retain: !boxes.isEmpty)
            case .penalty(let value): try insertVerticalPenalty(value)
            case let .mark(mark, source): addMark(mark, source: source)
            }
        }
        if boxes.count == count {
            bodyPosition.previousLine = previous
            bodyPosition.y = y
        } else if let previous, let last = boxes.last {
            let baseline = last.baseline + last.depth - previous.depth
            bodyPosition.previousLine = (baseline, previous.depth, previous.paragraphSkip)
            bodyPosition.y = y + baseline - previous.baseline
        }
        previousDepthOverride = savedDepth
    }

    @discardableResult
    private mutating func considerBreak(_ penalty: Int64, atGlue: Bool = false,
        hasNativePenaltyNode: Bool = false, lineLink: PDFLinkContinuation? = nil) throws -> Bool {
        while true {
            try JobDeadline.check()
            guard penalty < PageBreakCost.forbidden, !boxes.isEmpty else { return false }
            let numbering = LineNumberOutput.handles(penalty) ? lineNumberOutput?() : nil
            if PageBreakCost.requiresSpecialOutput(penalty), numbering == nil,
               let note = columnFootnotes.last, note.splitAfterBox != nil {
                throw EngineDiagnostic(point: note.source, reason: "Special output penalty after a split insertion is unsupported")
            }
            let generation = returnedOutput.generation
            let prefix = bodyPosition.spacing.prefix(holdingLastKern: atGlue)
            var cut = currentCut()
            if prefix.excludesLastKern, recordsNativeColumnNodes, case .kern? = nativeColumnNodes.last {
                cut.nativeNodes -= 1
            }
            let point = PageBreakPoint(cut: cut, penalty: penalty, trailingWidth: prefix.width,
                                      trailingFlex: bodyPosition.spacing.flex, atGlue: atGlue,
                                      absorbedDepth: prefix.absorbedDepth,
                                      hasNativePenaltyNode: hasNativePenaltyNode && recordsNativeColumnNodes)
            // In internal vertical mode, each interline penalty belongs
            // to the captured list. Only an outer list that later unboxes
            // the paragraph can select it for output. Still enforce the
            // measurement limit at the same candidate boundaries.
            if let source = packedParagraph?.source {
                guard breakMetrics.score(point, boxes: boxes, footnotes: columnFootnotes) != PageBreakCost.awful else {
                    throw EngineDiagnostic(point: source, reason: "Paragraph inside vertical box exceeds the permitted height")
                }
                return false
            }
            if let numbering {
                guard !replayingReturnedOutput else {
                    throw EngineDiagnostic(point: numbering, reason: "A line-number pass inside returned output replay is unsupported")
                }
                // An overfull contribution fires the best earlier break first.
                // The penalty still belongs to the unexamined tail. Let the
                // new page see it exactly once, with the new folio and marks.
                if breakMetrics.score(point, boxes: boxes, footnotes: columnFootnotes) == PageBreakCost.awful,
                   let selected = breakHistory.finiteBreak(through: boxes.count) {
                    _ = try ship(at: selected, observedAt: point)
                    continue
                }
                try performLineNumberOutput(at: point, penalty: penalty, source: numbering, link: lineLink)
                return true
            }
            let triggersOutput = recordBreak(point)
            guard triggersOutput, let selected = breakHistory.best else { return false }
            let selectedHere = breakHistory.bestIsLatest && !atGlue
            if replayingReturnedOutput {
                returnedOutputBreak = (selected, outputDimensions(at: point))
                return selectedHere
            }
            let selectedOnReplay = try ship(at: selected, observedAt: point,
                                            trackingTailPenalty: hasNativePenaltyNode && !selectedHere)
            if selectedOnReplay { return true }
            // A source node has not been appended yet. If output inserted
            // material ahead of it, build_page examines that same node again
            // after the returned prefix and composed suffix. A selected real
            // penalty has already become inf_penalty and is not reconsidered.
            if selectedHere || generation == returnedOutput.generation || (atGlue && !bodyPosition.spacing.canBreakAtGlue) {
                return selectedHere
            }
        }
    }

    private var hasLeadingInsertionOnly: Bool {
        !needPage && boxes.isEmpty && !columnFootnotes.isEmpty && breakHistory.hasLeadingInsertion
    }

    // At an insertion-only break pagetotal is zero. The kernel tests
    // vertical mode before \clearpage ends the paragraph with \newpage.
    // The full-width title applies to both columns of its first sheet.
    var needsHeadingBoxBeforeClear: Bool {
        classDocument && columnHeading != nil && !horizontalMode
            && hasLeadingInsertionOnly && firstBaselineOffset > 0
    }

    private var holdsLeadingInsertions: Bool {
        classDocument && hasLeadingInsertionOnly && holdingInserts > 0
    }

    private struct HeldInsertions {
        let notes: [ColumnFootnote]
        let prefix: CarriedPagePrefix
        let native: [NativeColumnNode]
        let dimensions: StandardOutputDimensions
    }

    /// With positive \holdinginserts the insert nodes stay in box 255.
    /// \@doclearpage returns the material before topskip to the outer list,
    /// so neither the float pages nor their shipouts own the pending writes.
    private mutating func takeHeldInsertions() throws -> HeldInsertions {
        let dimensions = try leadingBoxDimensions()
        let index = pages.count - 1
        let marks = runningMarks[index] ?? []
        guard classDocument, customOutputAt == nil, enclosingLayouts.isEmpty,
              !columnFootnotes.contains(where: { $0.supplementary }),
              openFloat == nil, capturingColumnHeading == nil, index == shippedPages,
              !hasBody, pendingMarks.isEmpty, !nativeSource.hasPending,
              let frame = nativeFramePrefix, pages[index].runs.count == frame.runs,
              let prefix = try CarriedPagePrefix(
                rules: Array(pages[index].rules.dropFirst(frame.rules)), ruleOffset: frame.rules,
                order: pages[index].paintOrder.map { Array($0.dropFirst(frame.painted)) },
                anchors: Array(pages[index].anchors.dropFirst(frame.anchors)), pageMarks: marks),
              prefix.marks.compactMap(\.deferredOperationID) == (pendingIO[index] ?? []) else {
            throw BarenError("Unsupported material before held insertions in an empty column")
        }
        let notes = columnFootnotes
        let native = nativeColumnNodes.filter { !$0.discardableAtPageTop }
        advanceTeXMarks(marks)
        runningMarks.removeValue(forKey: index)
        pendingIO.removeValue(forKey: index)
        pages.removeLast()
        columnFootnotes.removeAll(keepingCapacity: true)
        insertions = InsertionTotals()
        clearPageHistory()
        needPage = true
        bodyPosition.previousLine = nil
        return HeldInsertions(notes: notes, prefix: prefix, native: native, dimensions: dimensions)
    }

    private func leadingBoxDimensions(topSkip: TeXGlue? = nil) throws -> StandardOutputDimensions {
        try StandardOutputDimensions(goal: pageGoal, total: topSkip?.widthSP ?? max(0, firstBaselineOffset),
                                     flex: currentPageFlex + topFlex())
    }

    // Unlike a newpage penalty, the empty clearpage box actually
    // triggers output. With no body or footnotes the kernel consumes
    // the enlargement and returns the preceding nonprinting material.
    private mutating func discardEmptyEnlargement() throws {
        guard !enlargement.isEmpty, boxes.isEmpty, columnFootnotes.isEmpty else { return }
        let held = try takeHeldInsertions()
        enlargement = ColumnEnlargement()
        enlargementRequests.removeAll(keepingCapacity: true)
        restorePrefix(held.prefix, at: 0)
        nativeColumnNodes.insert(contentsOf: held.native, at: 0)
    }

    private mutating func clearColumn(afterNewPage: Bool) throws {
        try discardEmptyEnlargement()
        let returningInsertions = holdsLeadingInsertions
        if returningInsertions {
            guard enlargement.isEmpty else { throw BarenError("Holding enlarged-page insertions is unsupported") }
            let held = try takeHeldInsertions()
            try clearStandardOutput(held: held)
            if holdsLeadingInsertions { return }
        } else {
            // The empty vbox in \clearpage supplies the first box missing
            // from a leading insertion. A direct odd-page clear also closes
            // its preceding text here, without a separate newpage event.
            if !afterNewPage || hasLeadingInsertionOnly { try finishPage(.clearPage) }
            try clearStandardOutput()
        }
        if afterNewPage || returningInsertions {
            // Completing the partner of a held column adds an inner
            // clearpage, even when the original clear targets an odd page.
            // Its -10001 penalty runs the output routine again,
            // even when it only clears queues and ships no further page.
            texMarks.advance(EmptyCollection<TeXPageMark>())
        }
        recordClearWrite()
        if classDocument, usesTopSkip, needPage,
           let prefix = try ClearPagePrefix(retaining: columnTopSkip.adjustedForFirstBox(height: 0)) {
            try appendReturnedClearBox(prefix)
        }
    }

    private mutating func appendReturnedClearBox(_ prefix: ClearPagePrefix) throws {
        try ensurePage()
        let empty = EmptyColumnBox(returning: prefix, from: top - firstBaselineOffset)
        appendEmptyColumnBox(empty)
        bodyPosition.y = empty.baseline
        hasReturnedClearBox = true
        bodyPosition.previousLine = (bodyPosition.y, 0, 0)
        lastBodyDepth = 0
        bodyPosition.spacing.canBreakAtGlue = false
    }

    // Both callers ensure the page exists before we capture the cut.
    private mutating func appendEmptyColumnBox(_ empty: EmptyColumnBox) {
        let box = empty.record(startingAt: currentCut(), native: recordsNativeColumnNodes,
                               nodes: &nativeColumnNodes)
        boxes.append(box)
        hasBody = true
    }

    private var onlyReturnedClearBox: Bool {
        hasReturnedClearBox && !needPage && boxes.count == 1 && columnFootnotes.isEmpty
            && firstColumn == nil && columnHeading == nil && !hasFloatingMaterial
    }

    // The terminal special penalty does not run @makecol. A subsequent
    // explicit eject can ship the empty box, but marks and deferred writes
    // alone never cause a sheet to ship. Immediate writes ran in the engine.
    private mutating func discardTerminalClearBox() throws {
        guard onlyReturnedClearBox else { return }
        // ensurePage created a single working column after the shipped
        // prefix. A held first column or an outstanding float is excluded.
        guard pages.count == shippedPages + 1 else { throw BarenError("Invalid final clearpage column") }
        removeWorkingColumn()
    }

    private mutating func removeWorkingColumn() {
        let index = pages.count - 1
        for id in pendingIO.removeValue(forKey: index) ?? [] { verticalIOFlex.removeValue(forKey: id) }
        runningMarks.removeValue(forKey: index)
        pages.removeLast()
        clearPageHistory()
        needPage = true
    }

    private mutating func recordClearWrite() {
        clearPageWritePending = true
        if recordsNativeColumnNodes { nativeColumnNodes.append(.emptyWrite) }
    }

    private mutating func resumeHeldInsertions(_ held: HeldInsertions, live: FootnoteRegisters?) throws {
        let registers = try outputHistory.readmissionRegisters(for: held.notes, live: live)
        restorePrefix(held.prefix, at: 0)
        nativeColumnNodes.insert(contentsOf: held.native, at: 0)
        recordClearWrite()
        for var note in held.notes {
            if let registers { note.readmit(using: registers) }
            try admitVerticalFootnote(note)
        }
        observeVerticalNode(nil)
        // The kernel returns \vbox{}\clearpage after a lone left column.
        // Its empty partner consumes the returned writes before the next
        // source token can release the insertions.
        if firstColumn != nil || columnHeading != nil {
            let dimensions = try leadingBoxDimensions()
            try shipPage(at: pages.count - 1, dimensions: dimensions)
            clearPageHistory()
            needPage = true
            bodyPosition.previousLine = nil
        }
    }

    private enum PageEjection { case newPage, clearPage }

    @discardableResult
    private mutating func finishPage(_ kind: PageEjection) throws -> Int64? {
        try drainPendingNativeSourceContributions()
        // TeX freezes the goal on an insertion but still discards glue
        // and penalties until a box or rule arrives. Keep the insertion
        // and its writes for the next line or the empty box of clearpage.
        if kind == .clearPage { try discardEmptyEnlargement() }
        if hasLeadingInsertionOnly || (!enlargement.isEmpty && boxes.isEmpty) {
            if kind == .newPage {
                bodyPosition.spacing.canBreakAtGlue = false
                return -PageBreakCost.forbidden
            }
            if classDocument, placesFootnotes, customOutputAt == nil {
                // \@doclearpage sees the empty vbox at topskip, then
                // wraps the resulting box 255 before calling \@makecol.
                let clear = PageBreakPoint(cut: currentCut(), penalty: -10_001,
                                           fill: .clearInsertions(topSkip: columnTopSkip.adjustedForFirstBox(height: 0)))
                try ship(at: clear, observedAt: clear)
                return PageBreakCost.forbidden
            }
        }
        // The first glue can trigger an earlier output that restores
        // maxdepth. Only the page's held depth is measured after that break.
        let previous = previousDepthOverride ?? boxes.last?.outerPreviousDepth ?? 0
        let fill = ColumnFill.newPage(previousDepth: previous, maxDepth: maxDepth)
        if bodyPosition.spacing.canBreakAtGlue { try considerBreak(0, atGlue: true) }
        if !needPage, shippedPages < pages.count {
            let end = PageBreakPoint(cut: currentCut(), penalty: -10_000, fill: fill,
                                     trailingWidth: bodyPosition.spacing.width, trailingFlex: bodyPosition.spacing.flex,
                                     absorbedDepth: heldOutputDepth)
            guard !boxes.isEmpty else { try ship(at: end, observedAt: end); return PageBreakCost.forbidden }
            _ = recordBreak(end)
            guard let selected = breakHistory.best else { return nil }
            let selectedHere = breakHistory.bestIsLatest
            let selectedOnReplay = try ship(at: selected, observedAt: end,
                                            trackingTailPenalty: !selectedHere)
            return selectedHere || selectedOnReplay ? PageBreakCost.forbidden : nil
        }
        return -PageBreakCost.forbidden
    }

    private mutating func clearPageHistory() {
        hasReturnedClearBox = false
        pageShrinkAdjustment = 0
        activeParagraphGlue = nil
        boxes.removeAll(keepingCapacity: true)
        nativeColumnLines.removeAll(keepingCapacity: true)
        nativeColumnNodes.removeAll(keepingCapacity: true)
        breakHistory.reset()
        bodyPosition.clearSpacing()
        verticalTail.clearGlue()
    }

    // A top float precedes the text. With no material below the text,
    // makecol still subtracts the held depth of its final box. Footnotes
    // or a bottom float instead consume that depth before their own glue.
    // Use the same body height to adjust the lines and place the floats.
    private func packedBodyHeight(_ last: PageBox?, at point: PageBreakPoint?, ifEmpty: Int64) -> Int64 {
        if let last, !placesFootnotes && placedFloats.bottom.isEmpty {
            return total(at: last) + (point?.widthFromBaseline ?? 0)
        }
        let body = last.map { $0.baseline + $0.depth - (top - firstBaselineOffset) } ?? ifEmpty
        return body + (point?.trailingWidth ?? 0) + (point?.fill?.depthSkip ?? 0)
    }

    // A stock whole insertion can exhaust the room before any body arrives.
    // Makecol then unboxes the genuinely empty body, rather than retaining a
    // positive clearpage frame calculated with the insertion's original skip.
    // Retain break scoring; this is only the placement of a proven sole note.
    private func stockEmptyFootnoteBody(at point: PageBreakPoint, separator: FootnoteSeparator?) -> Int64 {
        // When a skip on the caller's line already ended the column,
        // the next cut can precede the new topskip. No body or clearpage
        // frame has been put on this sheet.
        if point.atGlue, point.cut.boxes == 0, point.cut.footnotes > 0, placesFootnotes,
           point.cut.footnotes == columnFootnotes.count,
           columnFootnotes.allSatisfy({ $0.origin == .afterAdjustment }) { return 0 }
        guard let separator, classDocument, usesTopSkip, !japaneseOutput, columnWidth == nil,
              placesFootnotes, point.cut.boxes == 0, point.cut.footnotes == 1,
              let frame = nativeFramePrefix,
              point.cut.runs == frame.runs, point.cut.rules == frame.rules, point.cut.painted == frame.painted,
              point.cut.writes == frame.writes, point.cut.marks == frame.marks, point.cut.anchors == frame.anchors,
              point.trailingWidth == 0, point.contributedDepth == 0,
              !hasUnplacedFloats, !placedFloats.hasInText,
              columnFootnotes.count == 1, let note = columnFootnotes.first,
              note.wholeStockInsertion != nil,
              let origin = note.stockCarry?.origin, origin.precedingSheet == shippedPages,
              let observed = separator.stockCarryPacking, observed.origin == origin,
              observed.frozenGoal == pageGoal, pageGoal > 0, pageGoal == columnPackingGoal,
              separator.insertionRegister == origin.register,
              let liveSkip = separator.skip, liveSkip == observed.skipAtReadmission,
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

    // Repaint only affected insertions, retaining the original operations.
    private mutating func resolveInsertions(to width: Int64, adjustment: PackedColumnFootnotes.Adjustment?) throws {
        var adjustment = adjustment
        for index in columnFootnotes.indices {
            guard let insertion = columnFootnotes[index].insertion else { continue }
            let stored = storedBoxes[insertion.box.material]
            var offsets: [Int: Int64] = [:]
            if let nodes = insertion.box.verticalList {
                offsets = try adjustment?.offsets(in: nodes, starts: stored?.insertionStarts) ?? [:]
            }
            let changesWidth = insertion.box.width != width && stored?.runningWidths.isEmpty == false
            if changesWidth || !offsets.isEmpty {
                columnFootnotes[index].page = try insertion.page(in: self, width: width, offsets: offsets)
            }
        }
    }

    private mutating func packPage(at point: PageBreakPoint) throws -> PackedColumnFootnotes? {
        let cut = point.cut
        pendingFlushSource = nil
        let liveTop = try makeColumnTopGlue?(pageNumber, texMarks)
        columnTopGlue = outputHistory.columnTop(liveTop)
        // hasUnplacedFloats covers both margin lists and spanningTop.
        // In-text floats already own a complete indivisible PageBox.
        if columnWidth != nil, outputHistory.shouldBalance(sheet: pages.count - 1, live: try balanceSettings?()) {
            guard firstColumn == nil, columnTopGlue == TeXGlue(), columnFootnotes.isEmpty,
                  enlargement.isEmpty, !hasUnplacedFloats, lineNumberOutput?() == nil else {
                throw BarenError("Column balancing requires an unheld first column with no margin floats or insertions")
            }
            // Preserve natural paint for both sides of the split.
            return nil
        }
        guard cut.boxes > 0 || !columnFootnotes.isEmpty else { return nil }
        var separator: FootnoteSeparator?
        if placesFootnotes {
            var live = try makeFootnoteSeparator?(measure, texMarks, columnFootnotes)
            if live != nil, cut.boxes == 0, cut.footnotes == 1, columnFootnotes.count == 1,
               let packing = columnFootnotes.first?.stockCarry?.packing(frozenGoal: pageGoal) {
                live?.stockCarryPacking = packing
            }
            separator = outputHistory.separator(live)
            if let separator { columnFootnotes = try separator.joined(columnFootnotes) }
        }
        let packing = try measureColumn(at: point, separator: separator).packing
        let notes = try PackedColumnFootnotes(separator: separator, packing: packing, origin: top - firstBaselineOffset)
        // A package can switch at enddocument after the ordinary left
        // column has been held. A strip can also begin beside it. Only
        // keep natural nodes for those protocols.
        if columnWidth != nil, mayFlushColumns?() == true || outputHistory.replaysFlush(sheet: pages.count - 1)
            || (stripPhase == .collecting && firstColumn == nil),
           !hasFloatingMaterial, columnHeading == nil, columnTopGlue == TeXGlue(), columnFootnotes.isEmpty,
           cut.footnotes == 0, enlargement.isEmpty, lineNumberOutput?() == nil {
            pendingFlushSource = FlushColumnSource(boxes: boxes, nodes: nativeColumnNodes, point: point,
                ragged: raggedBottom, height: bodyColumnHeight, maximumDepth: activeMaxDepth, packing: packing)
        }
        if let adjustment = packing.bodyAdjustment {
            adjustment.apply(to: &pages[pages.count - 1], after: nativeFramePrefix ?? PageCut(),
                             through: cut, boxes: boxes, verticalIOFlex: verticalIOFlex)
        }
        return notes
    }

    private func measuredFootnotes(_ separator: FootnoteSeparator?) throws -> ColumnPacking.Footnotes? {
        guard placesFootnotes else { return nil }
        guard let separator, let skip = footnoteSkip, let last = columnFootnotes.last else {
            throw BarenError("Missing footnote packing position")
        }
        let lastDepth: Int64
        if !japaneseOutput && !placedFloats.bottom.isEmpty {
            // The last node no longer belongs to the insertion.
            lastDepth = 0
        } else if !japaneseOutput && !placedFloats.top.isEmpty {
            // @cflt unboxes the material again with the live maximum.
            lastDepth = min(last.unboxedDepth, maxDepth)
        } else {
            // pLaTeX appends notes after both float lists. A plain LaTeX
            // column with no floats also retains the @makecol box.
            lastDepth = min(last.unboxedDepth, separator.maximumDepth ?? activeMaxDepth)
        }
        let outputSkip = separator.skip ?? skip
        let content = separator.joins.isEmpty ? footnoteReserve - skip.widthSP
            : columnFootnotes.reduce(0) { $0 + $1.reservedHeight + $1.leadingGap }
        let height = content + outputSkip.widthSP + separator.height - lastDepth
        return try ColumnPacking.Footnotes(skip: outputSkip, totalHeight: height, notes: columnFootnotes)
    }

    /// Read the live glue and lists at each stage. Between packing the
    /// body and placing the floats the output routine can change registers.
    private func measureColumn(at point: PageBreakPoint?, separator: FootnoteSeparator?)
        throws -> (packing: ColumnPacking, above: FloatListMetrics, below: FloatListMetrics) {
        let count = point?.cut.boxes ?? 0
        let last = count > 0 ? boxes[count - 1] : nil
        var flex = (last?.cumulativeFlex ?? PageFlex()) + (point?.trailingFlex ?? PageFlex())
        if point?.bottomFill == true { flex.fil += sp }
        let notes = try measuredFootnotes(separator)
        let start = try ColumnSpan(columnTopGlue)
        let above = try FloatListMetrics(placedFloats.top, active: floatGlues)
        let below = try FloatListMetrics(placedFloats.bottom, active: floatGlues)
        let goal, height: Int64
        if placesFootnotes || placedFloats.hasMargins {
            goal = packedColumnHeight
            // Both packing and margin placement see the same empty
            // clearpage box, including its frozen height and vfil.
            let emptyBody = last == nil && !columnFootnotes.isEmpty
                ? point.map { stockEmptyFootnoteBody(at: $0, separator: separator) } ?? 0 : 0
            height = packedBodyHeight(last, at: point, ifEmpty: emptyBody)
        } else {
            // A manual vsize can force an earlier break. The assigned
            // column height still determines the size of the packed box.
            goal = assignedColumnHeight ?? (columnPackingGoal + (holdingInserts > 0 ? footnoteReserve : 0))
            height = (last.map(total(at:)) ?? 0) + (point?.widthFromBaseline ?? 0)
        }
        let extra = point?.cut.enlargement.extra ?? enlargement.extra
        let packing = ColumnPacking(goal: goal + extra, top: start, above: ColumnSpan(above),
                                    body: ColumnSpan(height: height, flex: flex), below: ColumnSpan(below),
                                    notes: notes, raggedBottom: raggedBottom, japanese: japaneseOutput)
        return (packing, above, below)
    }

    private func outputDimensions(at observed: PageBreakPoint? = nil) -> StandardOutputDimensions {
        let count = observed?.cut.boxes ?? boxes.count
        let accumulated = count == 0 ? 0 : total(at: boxes[count - 1])
        return StandardOutputDimensions(goal: pageGoal,
            total: accumulated + (observed?.trailingWidth ?? bodyPosition.spacing.width)
                + (observed?.contributedDepth ?? bodyPosition.spacing.outputDepth),
            flex: (count == 0 ? PageFlex() : boxes[count - 1].cumulativeFlex)
                + (observed?.contributedFlex ?? bodyPosition.spacing.flex)
                + insertions.flex + PageFlex(shrink: pageShrinkAdjustment))
    }

    @discardableResult
    private mutating func ship(at point: PageBreakPoint, observedAt: PageBreakPoint? = nil,
                               trackingTailPenalty: Bool = false) throws -> Bool {
        // When the overflowing node loses to an earlier break, shipOne
        // reconsiders the suffix before the next token. It can still select
        // the original penalty there, rewriting its value to inf_penalty.
        let origin = trackingTailPenalty ? try breakHistory.trackTailPenalty() : nil
        var selected = false
        // The insertion-only clear and the held-insertion path both
        // validate topskip shrinkage before exposing the first empty box.
        let observed = try observedAt?.insertionTopSkip.map { try leadingBoxDimensions(topSkip: $0) }
            ?? outputDimensions(at: observedAt)
        var next: OutputBreak? = (point, observed)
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
    private func selectedColumnMaterial(_ selection: FootnoteSelection, dimensions: StandardOutputDimensions,
                                        route: NativeColumnRoute) throws -> NativeColumnMaterial {
        let point = selection.point
        let cut = point.cut
        let index = pages.count - 1
        let transfersNotes = route == .helper && placesFootnotes
        let split = try NativeColumnSplit(at: selection, nodes: nativeColumnNodes, writes: pendingIO[index] ?? [],
            anchors: pages[index].anchors, frameAnchors: nativeFramePrefix?.anchors ?? 0,
            inTextRegisters: placedFloats.inTextRegisters, transferredNotes: transfersNotes ? columnFootnotes : nil,
            route: route)
        // The margin queues move into this output group. Waiting boxes
        // are only borrowed: the next column still owns their original
        // operations. Never expose a partial selection of either group.
        let pending = pendingColumnFloats
        let queues: NativeFloatQueues?
        if route.exposesFloats(pending, bottomFill: point.bottomFill), columnWidth == nil,
           openFloat == nil, !lineMigrations.hasFloats, spanningTop.isEmpty, firstColumn == nil,
           columnFootnotes.isEmpty || transfersNotes {
            queues = try pending.nativeQueues()
        } else {
            queues = nil
        }
        return NativeColumnMaterial(nodes: split.body, destinations: split.destinations, goal: pageGoal,
            maximumDepth: activeMaxDepth, outputPenalty: point.outputPenalty,
            selectedBoxCount: point.selectedBoxCount, hasFloatingMaterial: hasUnplacedFloats
                || (!columnFootnotes.isEmpty && !transfersNotes),
            entry: StandardOutputEntry(number: pageNumber, marks: texMarks, firstColumn: isFirstColumn,
                penalty: point.outputPenalty, dimensions: dimensions,
                hasFloatingMaterial: hasUnplacedFloats || !columnFootnotes.isEmpty),
            hasLivePageOverride: hasLivePageOverride,
            layouts: try nativeColumnLayouts(includingFrame: route == .custom),
            contributionSuffix: split.suffix, suffixBoxCount: boxes.count - cut.boxes,
            suffixDeferredOperations: split.suffixOperations,
            floatQueues: queues?.margins, marginDestinations: queues == nil ? [] : pending.marginDestinations,
            footnotes: transfersNotes ? columnFootnotes : [], wrapsClearedInsertions: point.insertionTopSkip != nil,
            waitingFloats: queues?.deferred ?? [],
            waitingDestinations: queues == nil ? [] : pending.waitingDestinations)
    }

    private mutating func prepareSelectedColumn(_ selection: FootnoteSelection) throws -> NativeColumnRoute {
        let point = selection.point
        let cut = point.cut
        let index = pages.count - 1
        if let selected = columnFootnotes.prefix(cut.footnotes).last, let prefix = selected.reservation.prefix {
            columnFootnotes[cut.footnotes - 1] = try selected.committingPrefix(prefix, in: self)
        }
        let carriedNotes = selection.carriedNotes
        if !carriedNotes.isEmpty {
            columnFootnotes.removeLast(carriedNotes.count)
            updateInsertionTotals()
        }
        advanceTeXMarks((runningMarks[index] ?? []).prefix(cut.marks))
        if let captureNativeColumnLines {
            try captureNativeColumnLines(NativeColumnLineSlice(lines: Array(nativeColumnLines.prefix(cut.nativeLines)),
                selectedBoxCount: point.selectedBoxCount, goal: pageGoal, maximumDepth: activeMaxDepth,
                outputPenalty: point.outputPenalty,
                hasFloatingMaterial: hasFloatingMaterial || !columnFootnotes.isEmpty))
        }
        // Leaders require the final box glue ratio and the enclosing
        // origin. No tiles are painted on the provisional source page.
        let mustPackLeaders = nativeColumnNodes.prefix(cut.nativeNodes).contains {
            if case .glue(_, .some) = $0 { return true }
            return false
        }
        // Probe the helper even when a custom routine will take priority.
        // A changed helper can itself require diagnostics before shipout.
        let needsHelper = try (needsNativeColumnOutput?(floatQueueOccupancy) ?? false)
            // A two-column page owns a single header and footer. Keep
            // both halves on the normal pairing path until physical output.
            || mustPackLeaders || (columnWidth == nil && hasLivePageOverride)
        if try (customOutputAt != nil || needsLiveColumnStart?() == true) && applyNativeCustomOutput != nil {
            return .custom
        }
        return needsHelper ? .helper : .stock
    }

    private func columnSelection(_ point: PageBreakPoint, _ dimensions: StandardOutputDimensions)
        -> RecordedNativeColumn.Selection {
        let cut = point.cut
        return .init(sheet: pages.count - 1, number: pageNumber, profile: textFaces.profile,
            penalty: point.outputPenalty, goal: dimensions.goal, total: dimensions.total, shrink: dimensions.shrink,
            boxes: point.selectedBoxCount, footnotes: cut.footnotes, runs: cut.runs, rules: cut.rules,
            anchors: cut.anchors, marks: cut.marks, writes: cut.writes)
    }

    // Keep the returned box off the ordinary page builder's stack. In
    // particular, don't reserve a copy of the paint for every stock column.
    @inline(never)
    private mutating func replaySelectedColumn(at point: PageBreakPoint, dimensions: StandardOutputDimensions,
                                               carriedNotes: [ColumnFootnote])
        throws -> OutputBreak? {
        guard columnWidth == nil, columnHeading == nil, capturingColumnHeading == nil,
              customOutputAt == nil else {
            throw BarenError("Cannot replay a native helper in another output context")
        }
        let packed = try outputHistory.replayColumn(columnSelection(point, dimensions))
        try startStandardOutput(at: point, dimensions: dimensions)
        let shipped = try completeSelectedColumn(at: point, dimensions: dimensions, carriedNotes: carriedNotes,
            nativeOutput: NativeColumnOutput(replaying: packed))
        return try resumeColumn(shipped)
    }

    private mutating func shipOne(at selected: PageBreakPoint, dimensions: StandardOutputDimensions)
        throws -> OutputBreak? {
        if let note = columnFootnotes.first(where: { $0.supplementary }),
           holdingInserts > 0 || customOutputAt != nil {
            throw EngineDiagnostic(point: note.source, reason: "Supplementary insertions require an unheld standard column")
        }
        let selection = try FootnoteSelection(at: selected, notes: columnFootnotes,
            allowsWaiting: holdingInserts <= 0 && customOutputAt == nil && columnWidth == nil)
        var dimensions = dimensions
        dimensions.insertPenalties = selection.heldInsertionCount
        let point = selection.point
        // ltoutput dispatches a selected value below -10000 to
        // \@specialoutput. A raw penalty has no matching float or clearpage
        // action here. Check the current routine before moving marks or
        // calling a column observer. A selected cut need not have a source
        // token (e.g. a penalty computed between two lines).
        if classDocument, enclosingLayouts.isEmpty, customOutputAt == nil,
           PageBreakCost.requiresSpecialOutput(point.outputPenalty), point.insertionTopSkip == nil {
            throw BarenError("LaTeX special output penalty \(point.outputPenalty) without a matching output action is unsupported")
        }
        let route = try prepareSelectedColumn(selection)
        if !enlargement.isEmpty, route != .stock || holdingInserts > 0 {
            throw BarenError("An enlarged-page insertion needs standard column output")
        }
        let carriedNotes = selection.carriedNotes
        if outputHistory.hasReplayColumn(at: pages.count - 1) {
            return try replaySelectedColumn(at: point, dimensions: dimensions, carriedNotes: carriedNotes)
        }
        if columnWidth == nil, columnFootnotes.contains(where: { $0.supplementary }),
           route != .helper || applyNativeColumnOutput == nil {
            throw BarenError("Supplementary insertions require the live column builder")
        }
        if captureNativeColumnMaterial != nil || route != .stock {
            let column = try selectedColumnMaterial(selection, dimensions: dimensions, route: route)
            try captureNativeColumnMaterial?(column)
            if route == .custom, let applyNativeCustomOutput {
                guard columnWidth == nil, columnHeading == nil, capturingColumnHeading == nil else {
                    throw BarenError("A custom native output handoff requires a single unframed column")
                }
                let output = try applyNativeCustomOutput(column)
                let shipped = try completeSelectedColumn(at: point, dimensions: dimensions,
                    carriedNotes: carriedNotes, customOutput: output)
                return try resumeColumn(shipped)
            }
            if route == .helper, let applyNativeColumnOutput {
                if let customOutputAt {
                    throw EngineDiagnostic(point: customOutputAt, reason: "Custom TeX output routine is not supported at page output")
                }
                guard columnWidth == nil, columnHeading == nil, capturingColumnHeading == nil else {
                    throw BarenError("A native column helper requires a single unframed column")
                }
                let shipped = try applyNativeColumnOutput(column) { output in
                    try outputHistory.record(output.packed, for: columnSelection(point, dimensions),
                                             retain: retainNativeColumns)
                    return try completeSelectedColumn(at: point, dimensions: dimensions,
                        carriedNotes: carriedNotes, nativeOutput: output)
                }
                // A carried line can immediately start a float page. The
                // helper borrows the waiting boxes through physical shipout
                // and must validate and return them before that page runs.
                return try resumeColumn(shipped)
            }
        }
        try startStandardOutput(at: point, dimensions: dimensions)
        var outputCompleted = false
        defer { if !outputCompleted { abortStandardOutput?() } }
        let notes = try packPage(at: point)
        let shipped = try completeSelectedColumn(at: point, dimensions: dimensions,
                                                 carriedNotes: carriedNotes, packedNotes: notes)
        let next = try resumeColumn(shipped)
        outputCompleted = true
        return next
    }

    private mutating func installNativeColumn(_ nativeOutput: NativeColumnOutput, at index: Int) throws {
        let packed = nativeOutput.packed
        guard let prefix = nativeFramePrefix else { throw BarenError("Missing native page frame prefix") }
        pages[index].runs.removeSubrange(prefix.runs...)
        pages[index].rules.removeSubrange(prefix.rules...)
        // Names on the provisional column are reservations only. A
        // dropped box must not satisfy a later link. Keep the frame and
        // the contribution suffix reserved while validating the result.
        for anchor in pages[index].anchors.dropFirst(prefix.anchors) {
            anchorNames.remove(anchor.id)
        }
        anchorNames.subtract(pendingColumnFloats.marginDestinations)
        for anchor in packed.page.anchors {
            guard !anchor.id.isEmpty, anchorNames.insert(anchor.id).inserted else {
                throw BarenError("Empty or duplicate destination in the returned native column: " + anchor.id)
            }
        }
        pages[index].anchors.removeSubrange(prefix.anchors...)
        pages[index].paintOrder?.removeSubrange(prefix.painted...)
        pages[index].appendContents(of: packed.page, x: left,
            y: top - firstBaselineOffset + packed.height)
        pendingIO[index] = nativeOutput.writes
        // The returned output box now owns the only physical occurrences.
        // Stock shipout must not append the provisional notes a second time.
        columnFootnotes.removeAll(keepingCapacity: true)
        insertions = InsertionTotals()
        if let material = nativeOutput.material {
            adoptNativeColumnMaterial(material.wrappedValue)
        } else {
            // Replay retains the helper's paint and diagnostics, not
            // its live box cache or the original job's write handles.
            accentWarnings.merge(packed.accentWarnings)
        }
        try setDimension("maxdepth", packed.maximumDepth)
    }

    // Both output paths replace the provisional paint with the pages
    // actually shipped by TeX. The surrounding column and mark prefix
    // still belong to their respective callers. During clearpage the
    // output program must run without these snapshots on its stack.
    @inline(never)
    private mutating func adoptCustomOutputPages(_ output: NativeCustomOutput) throws {
        pages.append(contentsOf: output.pages)
        shippedPages += output.pages.count
        adoptNativeColumnMaterial(output.material)
        if let frame = output.standardFrameLayout { adoptNativeStandardOutputFrameState(frame) }
        pageNumber = output.pageNumber
        savedPageNumbers = output.material.savedPageNumbers
        try setDimension("maxdepth", output.maximumDepth)
        verticalPageSize = output.verticalPageSize
        holdingInserts = output.holdingInserts
    }

    private mutating func installCustomOutput(_ customOutput: NativeCustomOutput, at index: Int,
        previousDepth savedPreviousDepth: Int64) throws {
        guard index == shippedPages, pages.count == shippedPages + 1 else {
            throw BarenError("A custom native output handoff has an unexpected pending physical page")
        }
        for anchor in pages[index].anchors { anchorNames.remove(anchor.id) }
        try customOutput.registerShippedDestinations(in: &anchorNames)
        // The routine owns box255 and its writes. Never ship the painted
        // source page as well, even when the routine deliberately ships none.
        pages.removeLast()
        pendingIO.removeValue(forKey: index)
        runningMarks.removeValue(forKey: index)
        try PhysicalPageLimit.check(customOutput.pages.count, after: pages.count)
        try adoptCustomOutputPages(customOutput)
        customOutputAt = customOutput.customOutputAt
        // The live make-column program already returned the registers.
        // Do not release them again or charge their height to a later page.
        placedFloats.clearInText()
        // fire_up changes the page list, not the surrounding vertical
        // nest's prev_depth. The routine has its own internal sentinel.
        previousDepthOverride = savedPreviousDepth
    }

    private mutating func completeSelectedColumn(at point: PageBreakPoint, dimensions: StandardOutputDimensions,
        carriedNotes: [ColumnFootnote], nativeOutput: NativeColumnOutput? = nil,
        customOutput: NativeCustomOutput? = nil, packedNotes: PackedColumnFootnotes? = nil)
        throws -> ColumnContinuation.AfterOutput {
        var packedNotes = packedNotes
        let cut = point.cut
        let index = pages.count - 1
        let rebuiltDestinations = try customOutput?.rebuiltDestinations(hasCarriedNotes: !carriedNotes.isEmpty)
        let remainder = try ColumnRemainder(splitting: &pages[index],
            marks: &runningMarks[index], writes: &pendingIO[index], after: cut,
            boxes: boxes, history: breakHistory, nativeLines: nativeColumnLines,
            nativeNodes: nativeColumnNodes, rebuiltDestinations: rebuiltDestinations)
        // Replay registers these names at their new positions.
        if let rebuiltDestinations { anchorNames.subtract(rebuiltDestinations) }
        // Native output packs the original rule nodes itself. Only the
        // stock painter consumes the provisional ink for this column.
        if nativeOutput == nil && customOutput == nil {
            // The standard routine unboxes the body and insertions, and
            // appends the selected margin floats as boxes. They all count
            // toward the final width, without resizing a float's contents.
            var minimum = placedFloats.maximumMarginWidth
            if placesFootnotes {
                guard let packedNotes else { throw BarenError("Missing footnote packing position") }
                minimum = max(minimum, packedNotes.separator.fixedWidth)
                for note in columnFootnotes { minimum = max(minimum, note.insertion?.box.width ?? measure) }
            }
            let width = try resolveOuterRules(in: cut.boxes, on: index, minimum: minimum)
            if placesFootnotes {
                packedNotes?.resolveWidth(width)
                try resolveInsertions(to: width, adjustment: packedNotes?.adjustment)
            }
        }
        let movedEnlargements = enlargementRequests.dropFirst(cut.enlargement.insertions).map { $0.after(cut) }
        let continuation = ColumnContinuation(remainder, notes: carriedNotes, position: bodyPosition,
                                              depthOverride: previousDepthOverride, left: left, top: top,
                                              enlargements: movedEnlargements)
        var carryOrigin: StockFootnoteCarryOrigin?
        if nativeOutput == nil, customOutput == nil, cut.boxes > 0, cut.footnotes == 0,
           !remainder.hasMaterial,
           classDocument, usesTopSkip, !japaneseOutput, columnWidth == nil, enclosingLayouts.isEmpty,
           !hasUnplacedFloats, !placedFloats.hasInText, holdingInserts <= 0,
           carriedNotes.count == 1, let material = carriedNotes.first?.wholeStockInsertion {
            carryOrigin = StockFootnoteCarryOrigin(register: material.register, boxID: material.box.id,
                precedingSheet: shippedPages + 1, precedingBoxes: cut.boxes,
                precedingPenalty: point.outputPenalty)
        }
        // Holding inserts affects the outgoing material. The page builder
        // still reads the class registers when a caller returns with its note.
        let moved = try continuation.movedFootnoteRegister(standardOutput: customOutput == nil)
        var live: FootnoteRegisters?
        if let nativeOutput { try installNativeColumn(nativeOutput, at: index) }
        if let customOutput {
            try installCustomOutput(customOutput, at: index, previousDepth: continuation.previousDepth)
        } else {
            live = try shipPage(at: index, breakPoint: point,
                dimensions: nativeOutput?.packed.pageDimensions ?? dimensions, outputStarted: true,
                nativeColumnDimensions: nativeOutput.map { ($0.packed.height, $0.packed.depth) },
                carriedInsertionRegister: moved ?? carryOrigin?.register, packedNotes: packedNotes)
        }
        let carry = StockFootnoteCarry(origin: carryOrigin, shippedPages: shippedPages, skipAtReadmission: live?.skip)
        let registers = moved == nil ? nil : try outputHistory.readmissionRegisters(for: carriedNotes, live: live)
        return .init(continuation: continuation, carry: carry, registers: registers,
                     returned: customOutput?.returned ?? .prefix([]))
    }

    // Keep the work of rebuilding a carried list off the stack until
    // the output routine has finished with the selected prefix.
    @inline(never)
    private mutating func resumeColumn(_ shipped: ColumnContinuation.AfterOutput) throws -> OutputBreak? {
        let continuation = shipped.continuation
        let carry = shipped.carry, registers = shipped.registers, returned = shipped.returned
        let remainder = continuation.remainder
        let carriedNotes = continuation.notes
        // An empty contribution list discards the page-local baseline below.
        // The surrounding vertical nest still owns its depth until another box,
        // rule or explicit assignment changes it. Unvbox only splices nodes.
        if remainder.boxes.isEmpty { previousDepthOverride = continuation.previousDepth }
        clearPageHistory()
        needPage = true
        let customPrefix: [(LayoutMark, SourcePoint)]
        switch returned {
        case let .contributions(nodes, suffix):
            try returnedOutput.prepend(nodes, followedBy: suffix)
            for id in remainder.writes { verticalIOFlex.removeValue(forKey: id) }
            bodyPosition.previousLine = nil
            return nil
        case let .prefix(marks): customPrefix = marks
        }
        pendingMarks.insert(contentsOf: customPrefix.map { $0.0 }, at: 0)
        if recordsNativeColumnNodes {
            nativeColumnNodes = customPrefix.map { .mark($0.0, $0.1) }
        }
        guard remainder.hasMaterial || !carriedNotes.isEmpty || !continuation.enlargements.isEmpty else {
            bodyPosition.previousLine = nil
            return nil
        }
        // Whatsits alone do not start a new page. Keep a carried prefix on
        // the contribution list until an actual box arrives; a later glue,
        // clearpage, or end of input must not manufacture an empty sheet.
        if carriedNotes.isEmpty, continuation.enlargements.isEmpty, let prefix = try remainder.leadingMaterial() {
            restorePrefix(prefix, at: customPrefix.count)
            nativeColumnNodes += remainder.nativeNodes.filter { !$0.discardableAtPageTop }
            bodyPosition.previousLine = nil
            return nil
        }
        for var note in carriedNotes {
            // An unproven transfer also clears any earlier carry.
            if let registers { note.readmit(using: registers) }
            note.stockCarry = carry
            try admitFootnote(note)
        }
        try ensurePage()
        let next = pages.count - 1
        let pagePrefix = currentCut()
        if remainder.boxes.isEmpty {
            for request in continuation.enlargements { try admitEnlargement(request) }
        }
        let placement = try continuation.placement(left: left, top: top, originY: top - firstBaselineOffset,
            firstBaseline: { firstBaseline(height: $0) }, topFlex: topFlex())
        nativeColumnLines = placement.nativeLines(on: next)
        let nativePrefixDelta: Int
        if recordsNativeColumnNodes {
            // The new column can start with both output material and
            // writes from a page style. Count the actual prefix once.
            nativePrefixDelta = pagePrefix.nativeNodes + placement.appendNativeNodes(
                to: &nativeColumnNodes, on: next, topSkip: columnTopSkip)
        } else {
            nativePrefixDelta = 0
        }
        // A break at the caller's own skip left just its insertions.
        // The caller has shipped and no line will be replayed.
        if remainder.boxes.isEmpty, !carriedNotes.isEmpty, carriedNotes.allSatisfy({
            $0.origin == .afterAdjustment && $0.reservation.callerBox == remainder.cut.boxes
        }) {
            try recordLeadingFootnoteBreak()
        }
        placement.appendPaint(to: &pages[next], verticalIOFlex: &verticalIOFlex)
        pendingIO[next, default: []].append(contentsOf: remainder.writes)
        runningMarks[next, default: []].append(contentsOf: remainder.marks)
        if !remainder.boxes.isEmpty {
            let cuts = placement.appendBoxes(to: &boxes, prefix: pagePrefix, nativePrefixDelta: nativePrefixDelta)
            hasBody = true
            bodyPosition = continuation.position.translated(by: placement.dy)
            try breakMetrics.remeasureCarriedNote(from: carriedNotes, translating: cuts,
                                                  boxes: boxes, footnotes: &columnFootnotes)
            if let last = columnFootnotes.last, last.reservation.prefix != nil || last.reservation.isWaiting {
                updateInsertionTotals()
            }
            for request in continuation.enlargements { try admitEnlargement(request) }
            if let output = breakHistory.replay(remainder.points, translating: cuts,
                                                using: breakMetrics, boxes: boxes, footnotes: columnFootnotes) {
                return (output.selected, outputDimensions(at: output.observed))
            }
        }
        return nil
    }

    private mutating func restorePrefix(_ prefix: CarriedPagePrefix, at index: Int) {
        for mark in prefix.marks {
            if let id = mark.deferredOperationID { verticalIOFlex.removeValue(forKey: id) }
        }
        pendingMarks.insert(contentsOf: prefix.marks, at: index)
    }

    private func runningText(_ mark: RunningHeadText, atRight right: Bool, font: TextFace, size footerSize: Int64,
                             baseline y: Int64, role: String) throws -> [GlyphRun] {
        if let reason = mark.legacyDiagnostic { throw BarenError(reason) }
        var runs: [GlyphRun] = []
        let string = mark.text
        let fontMetrics = try textFaces.metrics(for: font, at: footerSize)
        let tuned = try spacingParameters(for: font, at: footerSize)
        let stock = try textFaces.profile == .computerModern ? StockTextFace.select(font, at: footerSize) : nil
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
                        value = spaceFactorCodes[code.value]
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
                    advanceSP: word.advance, role: role, link: nil, source: nil, textFace: font == .regular ? nil : font,
                    glyphOffsetsSP: try textFaces.glyphOffsets(word.text, at: footerSize, font: font)))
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
            if enclosingLayouts.isEmpty { roomBeforeReservations = value + placedFloats.reservedHeight }
        case .synchronizeFloatQuotas:
            if enclosingLayouts.isEmpty { try prepareFloatColumn() }
        case let .floatDefaults(top, bottom, total, resetCurrent):
            if enclosingLayouts.isEmpty {
                nextLimits?.topCount = top
                nextLimits?.bottomCount = bottom
                nextLimits?.totalCount = total
                if resetCurrent { placedFloats.setDefaultCounts(top: top, bottom: bottom, total: total) }
            }
        case .remainingFloatCount(let quota, let value):
            if enclosingLayouts.isEmpty { placedFloats.setRemaining(quota, to: value) }
        case .currentPageGoal(let value):
            if enclosingLayouts.isEmpty, !boxes.isEmpty || !columnFootnotes.isEmpty { pageGoal = value }
        case let .currentPageShrink(value, includingContributions):
            if enclosingLayouts.isEmpty, !boxes.isEmpty || !columnFootnotes.isEmpty {
                if includingContributions { bodyPosition.spacing.contribute() }
                pageShrinkAdjustment += value - currentPageShrink
            }
        case .holdingInserts(let value): holdingInserts = value
        case .marks(let value): texMarks = value
        case .detachedPendingMarks: detachPendingMarks()
        case .trackStripColumns:
            if stripPhase == .inactive { stripPhase = .collecting }
        case .splitStrip(let height):
            if enclosingLayouts.isEmpty { splitStripHeight = height }
        case .settleStripColumn:
            if enclosingLayouts.isEmpty { try settleStripColumn() }
        case let .detachStripColumn(lines, placeholder):
            try detachStripColumn(lines: lines, placeholder: placeholder)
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
        let value = penalty ?? point?.outputPenalty ?? -10_000
        if let beginStandardOutput {
            try beginStandardOutput(StandardOutputEntry(number: pageNumber, marks: texMarks,
                firstColumn: isFirstColumn, penalty: value, dimensions: dimensions,
                hasFloatingMaterial: hasFloatingMaterial,
                hasLiveColumnFields: columnWidth != nil && runningStyle.hasLiveFieldsInTwoColumns))
        } else {
            standardOutputTransitions.append(StandardOutputTransition(penalty: value, ships: false,
                writes: [], pageDimensions: dimensions))
        }
    }

    @discardableResult
    private mutating func finishStandardOutput(closeEntry: Bool = true, sheet: Int? = nil,
                                               carriedInsertionRegister: Int? = nil) throws -> FootnoteRegisters? {
        if let applyPhysicalOutput {
            let boxes = ShipoutBoxTransfer(original: RunningBoxContents(packed: storedBoxes, raw: rawStoredBoxes),
                                            physicalPages: shippedPDFPages)
            if let skip = try applyPhysicalOutput(takeStandardOutputTransitions(), boxes) {
                pageGlues["topskip"] = skip
                try setDimension("topskip", skip.widthSP)
            }
            for addition in boxes.additions { try installRunningBoxes(addition) }
            if !boxes.pageStyleWrites.isEmpty {
                guard let sheet, sheet < shippedPages, outputHistory[headAt: sheet] != nil else {
                    throw BarenError("Missing frame for one-page style writes")
                }
                outputHistory[headAt: sheet]?.pageStyleWrites = boxes.pageStyleWrites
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

    mutating func borrowShipoutBoxes(_ boxes: ShipoutBoxTransfer) throws {
        storedBoxes = boxes.original.packed
        rawStoredBoxes = boxes.original.raw
        for addition in boxes.additions { try installRunningBoxes(addition) }
    }

    private mutating func installRunningBoxes(_ contents: RunningBoxContents) throws {
        for (id, box) in contents.packed.entries {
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
            outputHistory[headAt: index] = try packClassHead(id, verso, pageNumber, textWidth, marks,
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
        let program = runningStyle.program(twoColumns: columnWidth != nil)
        // A replay has no live macro environment. Adopt exactly the stored
        // frame from the first pass, including any writes in field order.
        let replayPlain = packClassHead == nil && runningStyle.isRegularPlain && outputHistory[headAt: index] != nil
        if program != nil || hasChangedPlainFields || replayPlain {
            let verso = twoSided && pageNumber.isMultiple(of: 2)
            try prepareClassHead(at: index, id: program, verso: verso, marks: outputMarks)
            guard let running = outputHistory[headAt: index] else { throw BarenError("Missing running head for shipped page") }
            // Both live composition and replay adopt the diagnostics
            // of the detached field layout once per physical page.
            accentWarnings.merge(running.accentWarnings)
            var composed = BarenPage(widthSP: paperWidth, heightSP: paperHeight)
            let fields = columnWidth == nil ? running.pdfFields : nil
            composed.appendRunningField(running.header, x: left, y: top - firstBaselineOffset - headSeparation,
                ink: runningStyle.ink, fields: fields, header: true,
                link: pages[index].edgeLink(incoming: true, role: .ordinary))
            composed.appendContents(of: pages[index], x: 0, y: 0)
            if let footer = running.footer {
                let baseline = top - firstBaselineOffset + (nativeColumnDimensions?.height ?? textHeight)
                    + max(footSkip, (nativeColumnDimensions?.depth ?? 0) + running.footerHeight)
                composed.appendRunningField(footer, x: left, y: baseline, ink: runningStyle.ink,
                    fields: fields, header: false, link: pages[index].edgeLink(incoming: false, role: .ordinary))
            }
            // The field lists were measured separately and the current
            // page is already packed. Both the live and replay layouts
            // must use these font dimensions from here on.
            if let boxes = running.globalBoxes { try installRunningBoxes(boxes) }
            for (font, changes) in running.spacingUpdates {
                for (number, value) in changes { setFontParameter(value, number: number, for: font) }
            }
            for (key, value) in running.fontUpdates.protrusion { setFontProtrusionCode(value, for: key) }
            if !running.fontUpdates.expansion.isEmpty || !running.fontUpdates.codes.isEmpty {
                updateFontExpansion { table in
                    for (key, spec) in running.fontUpdates.expansion { table.fonts[key] = spec }
                    for (key, value) in running.fontUpdates.codes { table.codes[key] = value == 1000 ? nil : value }
                }
            }
            writes = running.headerWrites + writes + running.footerWrites
            pages[index] = composed
        } else if runningStyle.style == .headings {
            if let reason = runningStyle.selectedHeadError { throw BarenError(reason) }
            let isVerso = twoSided && pageNumber.isMultiple(of: 2)
            guard let pageFormat = runningStyle.format else { throw BarenError("Custom page number in running head") }
            let folio = try pageFormat.label(pageNumber)
            let text = isVerso ? lastRunningMark.left ?? RunningHeadText() : firstRight
            var heads: [GlyphRun] = []
            let y = top - firstBaselineOffset - headSeparation
            let fields = [(RunningHeadText(text: folio), runningStyle.normalFont, footerSize, !isVerso),
                          (text, runningStyle.slantedFont, runningStyle.slantedSize ?? footerSize, isVerso)]
            for (mark, font, size, right) in fields where !mark.isEmpty {
                heads += try runningText(mark, atRight: right, font: font, size: size, baseline: y, role: "header")
            }
            pages[index].prependRuns(heads.sorted { $0.xSP < $1.xSP }, ink: runningStyle.ink)
        } else if runningStyle.style == .plain {
            if let ink = runningStyle.ink { pages[index].appendColor(.pushRGB(ink)) }
            defer { if runningStyle.ink != nil { pages[index].appendColor(.pop) } }
            let plain = runningStyle.selectedPlain
            if let reason = plain.error { throw BarenError(reason) }
            let footerSize = plain.size ?? self.footerSize
            let font = plain.font ?? runningStyle.normalFont
            guard let pageFormat = runningStyle.format else { throw BarenError("Custom page-number expansion in plain footer is unsupported") }
            let text = try pageFormat.label(pageNumber)
            if let prefix = plain.prefix {
                let verso = twoSided && pageNumber.isMultiple(of: 2)
                let mark = verso ? lastRunningMark.left ?? RunningHeadText() : firstRight
                let folio = RunningHeadText(text: prefix + text)
                let metrics = try textFaces.metrics(for: font, at: footerSize)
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
                let width = try textFaces.widthOf(text, at: footerSize, font: font)
                let folioMetrics = try textFaces.metrics(for: font, at: footerSize)
                let height = text.utf8.compactMap { folioMetrics.height(of: $0, at: footerSize) }.max() ?? 0
                let run = GlyphRun(text: text, xSP: left + (textWidth - width + 1) / 2,
                    ySP: top - firstBaselineOffset + (nativeColumnDimensions?.height ?? textHeight)
                        + max(footSkip, (nativeColumnDimensions?.depth ?? 0) + height), sizeSP: footerSize,
                    advanceSP: width, role: "footer", link: nil, source: nil, textFace: font == .regular ? nil : font,
                    glyphOffsetsSP: try textFaces.glyphOffsets(text, at: footerSize, font: font))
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
                                  carriedInsertionRegister: Int? = nil,
                                  packedNotes: PackedColumnFootnotes? = nil) throws -> FootnoteRegisters? {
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
        // A float-only page stays inside the caller's output action.
        let ownsEntry = !floatOnly
        var outputCompleted = false
        defer { if !outputCompleted && ownsEntry { abortStandardOutput?() } }
        if !fullWidthFloatPage {
            // The standard output routine globally resets vsize to colroom.
            verticalPageSize = nil
        }
        if !floatOnly && !outputStarted { try startStandardOutput(at: breakPoint, dimensions: observed) }
        // The stock routine also assembles the margins of a column
        // containing only insertions. A live column already owns its floats.
        let placeMargins = nativeColumnDimensions == nil && (hasBody || !columnFootnotes.isEmpty)
        if placeMargins, japaneseOutput {
            try placeMarginalFloats(at: index, breakPoint: breakPoint, separator: packedNotes?.separator)
        }
        if placesFootnotes {
            guard let packedNotes else { throw BarenError("Missing footnote packing position") }
            packedNotes.place(columnFootnotes, in: &pages[index], x: left, writes: &pendingIO[index, default: []])
        }
        if !floatOnly, nativeColumnDimensions == nil, let releaseStockFloatRegisters {
            try releaseStockFloatRegisters(placedFloats.registersForRelease, placedFloats.inTextRegisters)
        }
        let placedQueues = floatQueueOccupancy
        if placeMargins, !japaneseOutput {
            try placeMarginalFloats(at: index, breakPoint: breakPoint, separator: packedNotes?.separator)
        }
        // Float-only columns use @makefcolumn, not @makecol. They retain
        // the surrounding output entry and do not reset maxdepth.
        if !floatOnly, nativeColumnDimensions == nil, let restoreStandardOutputMaximumDepth {
            try setDimension("maxdepth", restoreStandardOutputMaximumDepth(placedQueues, placesFootnotes))
        }
        columnFootnotes.removeAll(keepingCapacity: true)
        insertions = InsertionTotals()
        enlargement = ColumnEnlargement()
        enlargementRequests.removeAll(keepingCapacity: true)
        if var material = try takePageMaterial(at: index, fullWidthFloatPage: fullWidthFloatPage,
                                               floatOnly: floatOnly, breakPoint: breakPoint) {
            // A returned clearpage box can open a column before a counter
            // assignment. LaTeX selects the side at physical output, after
            // combining the columns and before composing the running heads.
            let origin = physicalColumnLeft
            pages[index].moveColumnMaterial(byX: origin - left)
            left = origin
            // The stock single column has zero depth. A changed colht sets
            // the height of its output box, independently of the frozen vsize.
            let stockHeight = !floatOnly && columnWidth == nil ? assignedColumnHeight : nil
            try composeRunningMaterial(at: index, writes: &material.writes, marks: material.marks, outputMarks: material.outputMarks,
                nativeColumnDimensions: nativeColumnDimensions ?? stockHeight.map { ($0, 0) })
            try recordPhysicalPage(at: index, writes: material.writes, outputMarks: material.outputMarks,
                                   observed: material.balancedDimensions ?? observed,
                                   fullWidthFloatPage: fullWidthFloatPage)
        }
        let registers = try finishStandardOutput(closeEntry: ownsEntry, sheet: index,
                                                  carriedInsertionRegister: carriedInsertionRegister)
        // A held first column shares an index with its eventual sheet.
        // Replay already has that frame, but the writes only exist after
        // the second column ships. A write alone cannot force a new page.
        if index < shippedPages, let frame = outputHistory[headAt: index], !frame.pageStyleWrites.isEmpty {
            returnedStyleWrites += frame.pageStyleWrites
        }
        outputCompleted = true
        return registers
    }

    // A first column retains its own writes and marks. Only a complete
    // physical page is allowed to run the header and shipout steps.
    private mutating func takePageMaterial(at index: Int, fullWidthFloatPage: Bool,
                                           floatOnly: Bool, breakPoint: PageBreakPoint?) throws -> PageOutputMaterial? {
        var output = PageOutputMaterial(writes: pendingIO.removeValue(forKey: index) ?? [],
                                        marks: runningMarks.removeValue(forKey: index) ?? [], outputMarks: texMarks)
        guard let columnWidth, !fullWidthFloatPage else { return output }
        if !floatOnly, let source = lineNumberOutput?(), let id = try numberedColumn?(firstColumn == nil, source) {
            output.writes.insert(id, at: 0)
        }
        var frame = TwoColumnPageFrame(paperWidth: paperWidth, paperHeight: paperHeight,
            left: left, originY: top - firstBaselineOffset, textWidth: textWidth,
            columnWidth: columnWidth, columnHeight: splitStripHeight ?? bodyColumnHeight, ruleWidth: columnRule)
        if let settings = outputHistory.takeBalance(sheet: index) {
            guard let breakPoint, !floatOnly else { throw BarenError("Missing balanced column break") }
            let plan = try BalancedColumnPlacement(frame: frame, settings: settings, nodes: nativeColumnNodes,
                boxes: boxes, point: breakPoint, ragged: raggedBottom)
            plan.apply(to: &pages[index], boxes: boxes, cut: breakPoint.cut, frame: frame)
            try finishBalance?(plan.split, plan.splitMarks)
            output.balancedDimensions = plan.split.dimensions
            // The first output immediately returned the original list to
            // the page builder. Its marks pass through the builder twice.
            advanceTeXMarks(output.marks)
            output.outputMarks = texMarks
            completedColumns += 2
            columnHeading?.prepend(to: &pages[index], output: &output, frame: frame)
            columnHeading = nil
            return output
        }
        completedColumns += 1
        let containsFloats = floatOnly || hasFloatingMaterial
        let source = breakPoint == nil ? nil : pendingFlushSource
        pendingFlushSource = nil
        guard var first = firstColumn else {
            if output.headMarks != nil, let top = try columnTopMark?(output.outputMarks) {
                output.outputMarks.top[0] = top
            }
            if splitStripHeight == nil { headMarks = output.headMarks }
            firstColumn = HeldPageColumn(page: pages.removeLast(), material: output,
                                         hasFloatingMaterial: containsFloats, flushSource: source)
            resetColumnFloats()
            standardOutputTransitions.append(StandardOutputTransition(penalty: nil, ships: false, writes: [],
                columnDimensions: outputColumnDimensions, floatQuotas: placedFloats.initialQuotas))
            return nil
        }
        firstColumn = nil
        let flush = outputHistory.takeFlush(sheet: index, live: try flushSettings?())
        if let flush {
            guard !containsFloats, !first.hasFloatingMaterial, columnHeading == nil,
                  breakPoint == nil || source != nil else {
                throw BarenError("Final column balancing with floats, insertions or a heading is unsupported")
            }
            if source?.full != true {
                try FlushColumnPlacement.apply(first: &first, second: &pages[index], right: source,
                                               frame: frame, settings: flush)
            }
            try finishFlush?()
        } else {
            // The kernel and cuted call \normalcolor even for a zero-width
            // divider. Both balance and flushend use a bare rule instead.
            let live = try makeColumnRuleColor?()
            frame.ruleColor = outputHistory.columnRuleColor(sheet: index, live: live)
        }
        // The frame retains bodyColumnHeight before consuming the heading or spanning reserve.
        let topMaterial: FullWidthPageTop?
        if let heading = columnHeading {
            if stripPhase == .placed {
                // The output routine stacks two boxes. The gap belongs to
                // the physical sheet, not to the earlier column height.
                let gap = interline.nativeGlue(previousDepth: 0, height: frame.columnHeight, registers: pageGlues)
                topMaterial = FullWidthPageTop(page: heading.page, height: heading.height + (gap?.widthSP ?? 0),
                                               writes: heading.writes, marks: heading.marks)
                stripPhase = .collecting
            } else {
                topMaterial = heading
            }
            columnHeading = nil
        } else if !spanningTop.isEmpty {
            topMaterial = try .spanning(spanningTop, reserve: spanningReserve, glues: floatGlues, frame: frame)
            spanningTop.removeAll(keepingCapacity: true)
            spanningReserve = 0
        } else {
            topMaterial = nil
        }
        if splitStripHeight != nil { headMarks?.restore(in: &output.outputMarks) }
        first.complete(with: &pages[index], output: &output, frame: frame, top: topMaterial, includeRule: flush == nil || source?.full == true)
        splitStripHeight = nil
        return output
    }

    private mutating func recordPhysicalPage(at index: Int, writes: [Int], outputMarks: TeXMarkSnapshot,
                                             observed: StandardOutputDimensions, fullWidthFloatPage: Bool) throws {
        let shipped = try pages[index].takeShippedOperations(writes, pageNumber: pageNumber, marks: outputMarks,
            removedColumnMarkers: outputHistory.removedColumnMarkers(at: index))
        observeBoxPacking?(.unavailable("standard physical page packing"))
        var transition = StandardOutputTransition(penalty: nil, ships: true, writes: shipped,
            pageCounterStep: (number: pageNumber, marks: outputMarks, firstColumn: isFirstColumn),
            pageDimensions: observed, isFirstPhysicalPage: shippedPages == 0, physicalPageIndex: physicalShipoutCount)
        let packed = outputHistory[headAt: index]
        transition.boundColumnHeadMarks = packed?.boundColumnHeadMarks == true
        transition.pageStyleAfterGroup = packed?.pageStyleAfterGroup ?? []
        runningStyle.apply(to: &transition, packed: packed, twoColumns: columnWidth != nil)
        standardOutputTransitions.append(transition)
        guard pageNumber < 2_147_483_647 else { throw BarenError("Page counter overflow at shipout") }
        assignPageNumber(pageNumber + 1, localDepth: nil)
        runningStyle.consumePage()
        // TeX consults driver registers at physical shipout, after both columns.
        pages[index].mediaWidthSP = pdfMedia.width
        pages[index].mediaHeightSP = pdfMedia.height
        pages[index].pdfLinkMargin = pdfLinkMargin
        shippedPages += 1
        // A direct double-width float page bypasses the ordinary @opcol
        // path. Its previously established top/bottom column limits survive.
        if !fullWidthFloatPage {
            reconsiderSpanningFloats = columnWidth != nil
            resetColumnFloats()
            standardOutputTransitions.append(StandardOutputTransition(penalty: nil, ships: false, writes: [],
                columnDimensions: outputColumnDimensions, floatQuotas: placedFloats.initialQuotas))
        }
    }

    var pendingFloatReservations: Bool {
        enclosingLayouts.last?.pendingFloatReservations ?? (reconsiderFloats && (reconsiderSpanningFloats || !deferredFloats.isEmpty))
    }

    private mutating func resetColumnFloats() {
        assignedColumnHeight = nil
        roomBeforeReservations = nil
        let limits = columnWidth == nil ? nextLimits : nextLimits?.forColumn(height: bodyColumnHeight)
        placedFloats.reset(limits: limits)
        reconsiderFloats = true
    }

    private var physicalColumnLeft: Int64 {
        guard let margins = columnMargins else { return left }
        return pageNumber.isMultiple(of: 2) ? margins.even : margins.odd
    }

    private mutating func takeReturnedStyleWrites() -> [(id: Int, source: SourcePoint)] {
        defer { returnedStyleWrites.removeAll() }
        return returnedStyleWrites
    }

    private mutating func ensurePage(preparingFloats: Bool = true, floatOnly: Bool = false) throws {
        if preparingFloats { try prepareFloatColumn() }
        try validate()
        guard needPage || pages.isEmpty else { return }
        // Wait until the new body column starts. Closing the previous
        // column can clear its native nodes more than once, especially
        // for a blank partner followed by a switch to one column.
        if !floatOnly && !returnedStyleWrites.isEmpty {
            let writes = takeReturnedStyleWrites()
            pendingMarks.insert(contentsOf: writes.map { .write($0.id) }, at: 0)
            if recordsNativeColumnNodes {
                nativeColumnNodes.insert(contentsOf: writes.map { .mark(.write($0.id), $0.source) }, at: 0)
            }
        }
        // Both columns, including any leading whatsits, must use a single
        // provisional origin until the physical sheet is ready to ship.
        if firstColumn == nil { left = physicalColumnLeft }
        try PhysicalPageLimit.check(after: pages.count)
        pages.append(BarenPage(widthSP: paperWidth, heightSP: paperHeight))
        let defaultGoal = min(bodyColumnHeight, paperHeight - (top - firstBaselineOffset))
        columnPackingGoal = defaultGoal - placedFloats.reservedHeight - footnoteReserve
        pageGoal = verticalPageSize.map { $0 - footnoteReserve } ?? columnPackingGoal
        activeMaxDepth = maxDepth
        bodyPosition.y = top
        bodyPosition.previousLine = nil
        needPage = false
        hasBody = false
        try headerBudget.charge(parts: header.count)
        var headerX = left
        for part in header {
            let width = try textFaces.widthOf(part, at: 9 * sp)
            let run = GlyphRun(text: part, xSP: headerX, ySP: min(18 * sp, top),
                               sizeSP: 9 * sp, advanceSP: width, role: "header", link: nil, source: nil,
                               glyphOffsetsSP: try textFaces.glyphOffsets(part, at: 9 * sp))
            pages[pages.count - 1].appendRun(run)
            headerX += width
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
                let triggersOutput = recordBreak(point)
                if triggersOutput {
                    // A negative vsize can force the legal breakpoint after
                    // leading whatsits, before the first visible box enters.
                    // Standard output resets vsize before that box resumes.
                    try ship(at: point)
                    try ensurePage(preparingFloats: preparingFloats)
                }
            }
        }
    }

    // Only settled output slots determine box dimensions. An OT1 ligature
    // can replace a tall punctuation mark with a shorter, descending glyph.
    private mutating func settleStockGlyphs(tailOnly: Bool = false) throws {
        guard textFaces.profile == .computerModern else { return }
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
            word = ParagraphWord()
        }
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
        word = ParagraphWord()
        spaceFactor = 1000
        lastHorizontalGlue = nil
        nextTextStartsFragment = true
        ignoreFollowingSpaces = true
    }

    private mutating func recordPackedSpan(from start: Int, height: Int64, depth: Int64, raw: ParagraphWord? = nil, material: Int? = nil,
                                          boxHeight: Int64? = nil, boxDepth: Int64? = nil, shift: Int64 = 0,
                                          runningRules: [Int: (height: Int64?, depth: Int64?)] = [:],
                                          isDiscretionaryReplacement: Bool = false, isVertical: Bool = false) {
        let count = word.fragments.count - start
        guard count > 0 else { return }
        word.packedSpans[start] = ParagraphWord.PackedSpan(
            count: count, height: height, depth: depth, raw: raw, material: material,
            boxHeight: boxHeight, boxDepth: boxDepth, shift: shift, runningRules: runningRules,
            isDiscretionaryReplacement: isDiscretionaryReplacement, isVertical: isVertical)
        word.boxNestingDepth = max(word.boxNestingDepth, (raw?.boxNestingDepth ?? 0) + 1)
    }

    // Detach one terminal box node, preserving both its packed appearance and
    // the original list used by a later unbox. Never search past glue or kerns.
    private mutating func takeLastHorizontalBox(_ id: Int, at point: SourcePoint) throws {
        lastTakenHorizontalBox = nil
        guard horizontalMode else { throw EngineDiagnostic(point: point, reason: "Removing the last box in vertical mode is unsupported") }
        try settleStockGlyphs()
        // The implicit indent is a real, empty hbox. It can only be
        // detached from its own list, once all later nodes are gone.
        materializeLoneIndent()
        guard let last = word.fragments.last else { return }
        let candidate = word.packedSpans.filter { $0.key + $0.value.count == word.fragments.count }.min { $0.key < $1.key }
        let start: Int, raw: ParagraphWord?, material: Int?
        var content = ParagraphWord()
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
            content.packedSpans[0] = ParagraphWord.PackedSpan(
                count: content.fragments.count, height: content.height, depth: content.depth, raw: raw,
                material: material, boxHeight: nil, boxDepth: nil, shift: 0, runningRules: span.runningRules,
                isVertical: span.isVertical)
        } else if last.paragraphIndent {
            start = word.fragments.count - 1
            raw = ParagraphWord()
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
        try word.recomputeHorizontalExtents(using: textFaces)
        nextTextStartsFragment = true
        lastHorizontalGlue = word.trailingGlue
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
                                     isDiscretionaryReplacement: span.isDiscretionaryReplacement, isVertical: span.isVertical)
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
                    let tfm = try textFaces.metrics(for: fragment.font, at: fragment.size)
                    let slots = try textFaces.profile == .computerModern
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
            lastHorizontalGlue = word.trailingGlue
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
            word.trimMeasuredFragments()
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

    private func countDiscretionaryNodes(in list: ParagraphWord, open: OpenHorizontalBox) throws -> Int {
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
            } else if textFaces.profile == .computerModern {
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
            ?? (StoredHorizontalBox.isCompactStrutMaterial(box.material) ? ParagraphWord() : nil) else {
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
                      $0.rotationAnchorID != nil || $0.pdfLink != nil || $0.dviEmptySpecial != nil || $0.dviHyperref != nil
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

    // Walk the actual kernel picture wrapper before its zero-sized
    // boxes are flattened. A live put can shift a nonempty, zero-sized
    // hbox even when the final layer contains no ink.
    func pictureCoverage(_ wrapper: StoredHorizontalBox, materials: [Int: StoredHorizontalBox], wrapped: Bool,
                         offsetX: Int64, offsetY: Int64) -> PDFPictureCoverage {
        let inch = PageCoordinateOrigin.texOneInchSP
        guard let nodes = wrapper.verticalList, nodes.count == 1, case .box(let outer) = nodes[0],
              outer.horizontalShift == 0, let shell = rawStoredBoxes[outer.material],
              shell.packedSpans.count == 1, let span = shell.packedSpans[1], span.isVertical,
              shell.fragments.count == span.count + 1, shell.fragments[0].width == -inch,
              let id = span.material, let stack = materials[id], let parts = stack.verticalList,
              parts.count == 3, case .kern(-inch) = parts[0], case .box(let line) = parts[1],
              case .glue(_, nil) = parts[2], line.verticalList == nil, line.horizontalShift == 0,
              line.width == 0, line.height == 0, line.depth == 0,
              let picture = rawStoredBoxes[line.material],
              let end = picture.fragments.last?.flexGlue, end.widthSP == 0,
              end.stretch.order == 1, end.stretch.amountSP == 65_536, end.stretch == end.shrink
        else { return .unsupported }
        // The stock picture always contains hss. With hyperref's
        // extra vbox around the body, only its direct hbox children
        // are at the same nesting level as the text.
        let origin = PageCoordinateOrigin.physicalOneInchSP - inch
        if !wrapped { return .point(x: origin + offsetX, y: origin + offsetY) }
        if picture.fragments.count == 1 && picture.packedSpans.isEmpty { return .empty }
        guard picture.packedSpans.count == 1, let child = picture.packedSpans[0], !child.isVertical,
              child.count + 1 == picture.fragments.count, child.raw?.fragments.isEmpty == false,
              child.boxHeight == 0, child.boxDepth == 0,
              picture.fragments.prefix(child.count).reduce(Int64(0), { $0 + $1.width }) == 0 else {
            return .unsupported
        }
        return .point(x: origin + offsetX, y: origin + offsetY + child.shift)
    }

    func storedBoxPage(_ stored: StoredHorizontalBox, role: String, allowNavigation: Bool = false,
                       destinationsAtWrites: [Int: String] = [:], mathCapture: Bool = false,
                       verticalOffsets: [Int: Int64] = [:]) throws -> BarenPage {
        guard let word = storedBoxes[stored.material]
            ?? (StoredHorizontalBox.isCompactStrutMaterial(stored.material) ? ParagraphWord() : nil) else {
            throw BarenError("Missing packed math material")
        }
        var output = self
        output.bodyPosition.y = stored.contentOffset
        // A stored box already owns its fragments, so do not capture them again.
        var noCapture: ParagraphLineCapture?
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
                output.placeMark(.anchor(name), at: x, y: output.bodyPosition.y + fragment.shiftedBaselineSP)
            }
            switch fragment.mark {
            case .positionedSpecial, .pdfLink, .color, .pgf, .dviPaper, .documentView, .write, .savePosition:
                try output.drawFragment(fragment, at: x, role: role, capture: &noCapture)
                continue
            default: break
            }
            if role == "footnote", fragment.mark?.deferredOperationID != nil { continue }
            if allowAnchors, case .anchor = fragment.mark {
                try output.drawFragment(fragment, at: x, role: role, capture: &noCapture)
                continue
            }
            guard fragment.mark == nil, role == "footnote" || allowNavigation || fragment.link == nil else {
                throw BarenError("A link, mark or write inside a math box is unsupported")
            }
            try output.drawFragment(fragment, at: x, role: role, capture: &noCapture)
            x += fragment.width
        }
        var page = output.pages[0]
        if textFaces.profile == .computerModern {
            var budget = 32768
            page = try expandStockText(in: page, budget: &budget)
        }
        return page
    }

    // A single painted digit might hide a nested box, a kern or a
    // zero-width glue. Check the source list before math loses those nodes.
    private func directTextFragment(_ stored: StoredHorizontalBox) -> Fragment? {
        guard stored.verticalList == nil, stored.writes.isEmpty,
              let raw = rawStoredBoxes[stored.material], raw.packedSpans.isEmpty,
              !raw.hasLeadingGap, raw.additionalLeading.isEmpty,
              raw.fragments.count == 1, let f = raw.fragments.first,
              f.formula == nil, f.mark == nil, f.link == nil, f.flexGlue == nil,
              f.encodedGlyph == nil, f.japanese == nil, f.shiftedBaselineSP == 0,
              f.width == stored.width else { return nil }
        return f
    }

    func isSingleDigitBox(_ stored: StoredHorizontalBox, math: MathBox) -> Bool {
        guard let f = directTextFragment(stored),
              f.text.utf8.count == 1, let digit = f.text.utf8.first, (48...57).contains(digit),
              math.runs.count == 1, let run = math.runs.first else { return false }
        return run.texSlot == digit && run.xSP == 0 && run.ySP == 0 && run.advanceSP == stored.width
    }

    private func packedTextKind(_ stored: StoredHorizontalBox, math: MathBox) -> MathRun.PackedText? {
        guard let f = directTextFragment(stored), !f.text.isEmpty,
              f.expandedGlyphs == nil, f.verticalAdjustment == nil, f.leader == nil,
              math.rules.isEmpty, math.destinationIDs.isEmpty,
              let first = math.runs.first, let name = first.texFont, first.xSP == 0 else { return nil }
        if ["cmr5", "cmr6", "cmr7", "cmr8", "cmr9", "cmr10", "cmr12"].contains(name) {
            // A new selection after pdffontexpand can have different
            // margin codes despite having the same TFM and size. Do not
            // infer the nested font's codes from the expanded instance.
            guard first.sizeSP == f.size, fontExpansion.fonts[FontInstance(name: name, size: f.size)] == nil,
                  isSingleDigitBox(stored, math: math) else { return nil }
            return .romanDigit
        }
        guard f.text.utf8.allSatisfy({ $0 == 45 || (65...90).contains($0) || (97...122).contains($0) }),
              ["pplrc8t", "pplbc8t", "ptmrc8t", "ptmbc8t",
               "pplr8t", "pplb8t", "ptmr8t", "ptmb8t", "pcrr8t", "pcrb8t"].contains(name),
              let last = math.runs.last, last.xSP + last.advanceSP == stored.width,
              math.runs.allSatisfy({ $0.texFont == name && $0.texSlot != nil && $0.sizeSP == f.size && $0.ySP == 0 })
        else { return nil }
        return .psnfss
    }

    func mathBox(_ stored: StoredHorizontalBox) throws -> MathBox {
        let page = try storedBoxPage(stored, role: "body", mathCapture: true)
        var box = MathBox(widthSP: stored.width, ascentSP: stored.height, descentSP: stored.depth)
        box.runs = page.runs.map {
            MathRun(text: $0.text, xSP: $0.xSP, ySP: $0.ySP, sizeSP: $0.sizeSP,
                    advanceSP: $0.advanceSP, texFont: $0.texFont, texSlot: $0.texSlot,
                    horizontalPermille: $0.horizontalPermille, japaneseFont: $0.japaneseFont, inkOffsetSP: $0.inkOffsetSP,
                    japaneseDVICharacter: $0.japaneseDVICharacter, outlineSizeSP: $0.outlineSizeSP)
        }
        box.rules = page.rules.map { MathRule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP, pgf: $0.pgf, centeredScaleMarker: $0.centeredScaleMarker, dviPaper: $0.dviPaper, documentView: $0.documentView, dviEmptySpecial: $0.dviEmptySpecial, dviHyperref: $0.dviHyperref, deferredIO: $0.deferredIO, savesPosition: $0.savesPosition, rotationAnchorID: $0.rotationAnchorID, pdfLink: $0.pdfLink) }
        if let kind = packedTextKind(stored, math: box) {
            for i in box.runs.indices { box.runs[i].packedText = kind }
        }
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
        let packing = try HorizontalBoxPacking(word, width: open.width, alignment: open.alignmentAdjustment,
                                               at: open.source, observe: observeBoxPacking)
        let target = packing.target
        var content = word
        let rawContent = content
        var runningRules = content.directRunningRules()
        word = open.outerWord
        if !open.wasHorizontal {
            horizontalMode = false
            try prepareOuterBoxBaselineGlue()
        }
        let storesOuterBox = horizontalBoxes.last?.measurement != nil && horizontalBoxes.last?.isDiscretionaryList == false
        if storesOuterBox { horizontalBoxes[horizontalBoxes.count - 1].rawBox = content }
        let used = try packing.resolve(&content, retainingRunningRules: storesOuterBox)
        if let glue = leaderGlue {
            guard !content.fragments.contains(where: { $0.leader != nil }) else {
                throw EngineDiagnostic(point: open.source, reason: "Nested leaders are unsupported")
            }
            let leader = HorizontalLeader(alignment: alignment, width: target, height: content.height, depth: content.depth, fragments: content.fragments)
            appendHorizontalLeader(leader, glue: glue, at: open.source)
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

    private mutating func paintWord(_ word: ParagraphWord, using placement: inout ParagraphLinePlacement,
                                    height: Int64, depth: Int64, role: String, capture: inout ParagraphLineCapture?) throws {
        var cursor = DVIBoxCursor()
        let track = trackDVIBoxes && capture?.destination != .packed && !word.packedSpans.isEmpty
        for (index, original) in word.fragments.enumerated() {
            let tag = track ? try cursor.box(at: index, in: word) : nil
            let runStart = tag == nil ? 0 : (pages.last?.runs.count ?? 0)
            let ruleStart = tag == nil ? 0 : (pages.last?.rules.count ?? 0)
            let (fragment, x, width) = try placement.place(original, height: height, depth: depth)
            if let leader = fragment.leader {
                try drawLeader(leader, from: x, width: width, role: role, point: fragment.source, capture: &capture)
            } else {
                try drawFragment(fragment, at: x, role: role, capture: &capture)
            }
            if let tag, let page = pages.indices.last {
                for r in runStart..<pages[page].runs.count { pages[page].runs[r].dviBox = tag }
                for r in ruleStart..<pages[page].rules.count { pages[page].rules[r].dviBox = tag }
            }
        }
    }

    private mutating func drawLeader(_ leader: HorizontalLeader, from start: Int64, width: Int64, role: String,
                                     point: SourcePoint, capture: inout ParagraphLineCapture?) throws {
        let parts = try leaderPacking.expand(leader, from: start, width: width, origin: left, point: point, size: size)
        var x = start
        for fragment in parts {
            try drawFragment(fragment, at: x, role: role, capture: &capture)
            x += fragment.width
        }
    }

    private mutating func drawFragment(_ fragment: Fragment, at x: Int64, role: String,
                                       capture: inout ParagraphLineCapture?) throws {
        if let adjustment = fragment.verticalAdjustment {
            if capture?.retainAdjustment(adjustment) == true { return }
            try outerAdjustments.capture(adjustment, at: fragment.source)
            return
        }
        switch fragment.mark {
        case let .pageMark(mark)?:
            if outerAdjustments.captureIfNeeded(mark, at: fragment.source) { return }
        case .float?, .enlargement?, .footnote?: outerAdjustments.captureLineEventIfNeeded()
        default: break
        }
        capture?.append(fragment, at: x, gapSize: textFaces.active.size)
        if capture?.destination == .packed { return }
        let outerBaseline = bodyPosition.y
        bodyPosition.y += fragment.shiftedBaselineSP
        defer { bodyPosition.y = outerBaseline }
        if let mark = fragment.mark { placeMark(mark, at: x, y: bodyPosition.y); return }
        if let formula = fragment.formula {
            drawMath(formula.box, x: x + formula.surround, baseline: bodyPosition.y, at: fragment.source)
            return
        }
        guard fragment.hasTextGlyph else { return }
        try pages[pages.count - 1].appendText(fragment, at: x, baseline: bodyPosition.y, role: role, textFaces: textFaces)
    }

    private mutating func prepareOuterBoxBaselineGlue() throws {
        try drainPendingNativeSourceContributions()
        // append_to_vlist inserts baselineskip before an outer box. A
        // preceding box or whatsit makes that glue a legal page break, also
        // outside display alignments. Keep any preceding whatsit on the
        // selected page instead of moving it across an earlier glue cut.
        guard !boxes.isEmpty, bodyPosition.spacing.canBreakAtGlue,
              (previousDepthOverride ?? bodyPosition.previousLine?.depth ?? 0) > InterlineGap.ignoredDepth else { return }
        try considerBreak(0, atGlue: true)
        bodyPosition.spacing.canBreakAtGlue = false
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
        bodyPosition.previousLine?.paragraphSkip = 0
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
        case .japaneseMetric:
            // A second unskip removed the JFM node itself. Do not run the
            // left glyph's program again when the next character arrives.
            guard prior.fragments.last?.japanese != nil else {
                throw BarenError("Missing Japanese glyph before removed metric glue")
            }
            prior.fragments[prior.fragments.count - 1].suppressesTrailingJFM = true
        case .explicitKern(let kern):
            // unskip removes the glue alone. A following hskip can
            // still break at the original measured correction.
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
            if case .leadingKern = origin {
                guard let kern = word.additionalLeading.first else { throw BarenError("Missing kern before removed glue") }
                try prior.appendLeadingKern(kern.widthSP)
            }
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
        if horizontalBoxes.isEmpty, word.fragments.isEmpty, word.leadingEndsInKern {
            let kern = try word.takeLeadingKern()
            appendNonprintingGap(at: point)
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
            // Keep the unflagged break before glue distinct from the
            // flagged break at the preceding discretionary.
            if words.last?.discretionary == .empty {
                word.fragments.append(Fragment(breakPlaceholder: .discretionaryGlue, text: "", source: point,
                                               link: nil, size: size, width: 0))
            } else {
                appendNonprintingGap(at: point, after: words.last?.discretionary)
            }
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
                // A box is one node. Only discard a kern on the outer list.
                let kern = last.explicitKern && !word.endsInPackedBox ? word.fragments.removeLast().width : nil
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
        appendNonprintingGap(at: point)
    }

    private mutating func appendNonprintingGap(width: Int64 = 0, at point: SourcePoint,
                                              after lists: DiscretionaryLists? = nil) {
        let preBreakOnly = lists?.before != nil && lists?.after == nil && lists?.replacement == nil
        word.fragments.append(Fragment(breakPlaceholder: preBreakOnly ? .manualHyphenGlue : nil,
                                       hasNoDisplayEdge: true, text: "", source: point, link: nil, size: size, width: width))
        word.width += width
    }

    private mutating func appendGap(_ amount: Int64, at source: SourcePoint, isEmptyBox: Bool = false) {
        word.fragments.append(Fragment(isEmptyBox: isEmptyBox, text: "", source: source, link: nil, size: size, width: amount))
        word.width += amount
    }

    private mutating func horizontalPenalty(_ value: Int64, point: SourcePoint) throws {
        if word.fragments.isEmpty {
            // Adjacent glue and explicit penalties remain distinct breakpoints.
            word.emptyDiscardableSegment = word.discretionary == nil && word.hyphenAtBreak == nil
            word.fragments.append(Fragment(breakPlaceholder: .penalty, text: "", source: point, link: nil, size: size, width: 0))
        }
        word.breakPenalty = value
        word.endsWithExplicitPenalty = true
        try finishWord()
    }

    private mutating func insertItalicCorrection(at point: SourcePoint, fontCommand: Bool) throws {
        func kern(after last: Fragment) throws -> Fragment? {
            let amount: Int64?
            if let slot = last.stockTail?.slot ?? last.text.utf8.last {
                amount = try textFaces.metrics(for: last.font, at: last.size).italicCorrection(of: slot, at: last.size)
            } else { amount = last.encodedGlyph?.ot1ItalicCorrection }
            return amount.map {
                Fragment(explicitKern: true, italicCorrectionKern: true, text: "", source: point,
                         link: nil, size: size, width: $0)
            }
        }
        // LaTeX's sw@slant removes and restores one trailing glue node and
        // one nonzero penalty. A primitive italic correction inspects the tail directly.
        if fontCommand, word.fragments.isEmpty, !words.isEmpty,
           (lastHorizontalGlue?.widthSP ?? 0) != 0 || words.last?.endsWithExplicitPenalty == true,
           word.additionalLeading.count + (word.hasLeadingGap ? 1 : 0) <= 1 {
            let index = words.count - 1
            if words[index].endsWithExplicitPenalty, words[index].breakPenalty == 0 { return }
            if words[index].endsInPackedBox { return }
            if let last = words[index].fragments.last, let correction = try kern(after: last) {
                // sw@slant reinserts the trailing glue *after* the correction.
                // Before ordinary glue, TeX breaks at the kern and drops it
                // together with that glue. Preserve the node for a later
                // unskip and retain the original width on unbroken lines.
                if case .word? = word.glueBreakOrigin, !words[index].endsWithExplicitPenalty,
                   let glue = lastHorizontalGlue, word.retainedJapaneseTail == nil {
                    word.clearLeadingGap()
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
        guard !word.hasPackedBox(endingAt: end),
              let correction = try kern(after: word.fragments[end-1]) else { return }
        word.fragments.insert(correction, at: end)
        word.leaderPrefixExtents.removeAll()
        word.width += correction.width
    }

    private mutating func appendImplicitIndent(at source: SourcePoint) {
        defer { suppressNextIndent = false }
        guard !suppressNextIndent else { return }
        if paragraphIndent != 0 || japaneseParagraphSettingsWereUsed {
            appendIndentBox(at: source)
        } else {
            implicitZeroIndent = source
        }
    }

    private mutating func appendIndentBox(at source: SourcePoint) {
        lastHorizontalGlue = nil
        word.fragments.append(Fragment(paragraphIndent: true, text: "", source: source, link: nil, size: size, width: paragraphIndent))
        word.width += paragraphIndent
    }

    private mutating func materializeLoneIndent() {
        // Use the original box, even if \parindent has changed since
        // paragraph entry. Never look through glue or into a nested box.
        guard let source = implicitZeroIndent, horizontalMode, horizontalBoxes.isEmpty,
              words.isEmpty, word.fragments.isEmpty, !word.hasLeadingGap,
              word.additionalLeading.isEmpty, word.discretionary == nil else { return }
        word.fragments.append(Fragment(paragraphIndent: true, text: "", source: source, link: nil, size: size, width: 0))
        implicitZeroIndent = nil
    }

    private mutating func shipExplicitBox(_ shipped: DirectShipoutBox) throws {
        guard enclosingLayouts.isEmpty, !horizontalMode, boxes.isEmpty,
              pages.count == shippedPages, columnFootnotes.isEmpty,
              firstColumn == nil, openFloat == nil, capturingColumnHeading == nil else {
            throw EngineDiagnostic(point: shipped.source,
                reason: "Direct shipout requires an empty outer native page")
        }
        try PhysicalPageLimit.check(after: pages.count)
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
        page.pdfLinkMargin = pdfLinkMargin
        let writes = try page.takeShippedOperations(shipped.writeOrder, pageNumber: pageNumber, marks: shipped.marks)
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
        case .linkMargin: pdfLinkMargin = value ?? 0
        }
        // A float or packed paragraph temporarily owns a separate layout.
        // TeX global assignments survive its return to the enclosing page.
        if global {
            for index in enclosingLayouts.indices {
                enclosingLayouts[index].setPDFMedia(axis: axis, value: value, global: true)
            }
        }
    }

    // Both declarations and efcode are font properties. The enclosing
    // paragraphs must observe changes made while packing a nested box.
    private mutating func updateFontExpansion(_ update: (inout FontExpansionTable) -> Void) {
        update(&fontExpansion)
        for index in enclosingLayouts.indices {
            enclosingLayouts[index].updateFontExpansion(update)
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

    private func spacingParameters(for font: TextFace, at size: Int64) throws -> [Int: Int64]? {
        guard !fontParameters.isEmpty else { return nil }
        let name: String
        if textFaces.profile == .computerModern { name = try StockTextFace.select(font, at: size).name }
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
            } else { tuned = try spacingParameters(for: textFaces.active.font, at: size) }
            let natural = specified ? base.widthSP : tuned?[2] ?? textFaces.active.space
            let stretch = specified ? base.stretch : TeXGluePart(amountSP: tuned?[3] ?? textFaces.active.spaceStretch)
            let shrink = specified ? base.shrink : TeXGluePart(amountSP: tuned?[4] ?? textFaces.active.spaceShrink)
            glue = TeXGlue(widthSP: natural + (sf >= 2000 ? tuned?[7] ?? textFaces.active.extraSpace : 0),
                           stretch: .init(amountSP: stretch.amountSP * sf / 1000, order: stretch.order),
                           shrink: .init(amountSP: shrink.amountSP * 1000 / sf, order: shrink.order))
        }
        lastHorizontalGlue = glue
        // Keep routing spaces after a kern through the glue path, even
        // for a boxed kern. This preserves the choice of line breaker.
        // appendHorizontalGlue decides whether the kern can be discarded.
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

    // In a paragraph an explicit skip or kern ends the current JFM run.
    // Keep the metric glue before the explicit node, so removing the node
    // exposes the glue. Packed boxes have their own list-wide spacing pass.
    private mutating func closeJapaneseRunBeforeSpacing(at point: SourcePoint) throws {
        guard japaneseParagraphSettingsWereUsed, horizontalBoxes.isEmpty, measuredBoxDepth == 0,
              let tail = word.fragments.last, let glyph = tail.japanese,
              !tail.endsJapaneseBox, !tail.suppressesTrailingJFM,
              let glue = try japaneseMetricBoundary(glyph, atStart: false) else { return }
        try appendHorizontalGlue(glue, at: point)
        word.glueBreakOrigin = .japaneseMetric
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
        // The new glyph consults type zero on the other side of an
        // explicit separator. A kern followed by JFM glue is a breakpoint.
        if let tail = word.fragments.last, !tail.endsJapaneseBox, !tail.isInlineMathBoundary,
           (tail.explicitKern || tail.flexGlue != nil), !rightSealed, !inhibited,
           case .japanese(let glyph) = right, let glue = try japaneseMetricBoundary(glyph, atStart: true) {
            try appendHorizontalGlue(glue, at: tail.source)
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
            guard let part = try paragraphBreaker.discretionaryPart(prior?.discretionary?.replacement) else { return }
            preceding = part.fragments
        } else { preceding = afterPenalty ? prior?.fragments ?? [] : word.fragments }
        guard let tail = preceding.last else { return }
        let leftSealed = tail.endsJapaneseBox || tail.suppressesTrailingJFM
        let start = max(0, preceding.count - tail.packedJapaneseTailLength)
        let edge = leftSealed ? preceding.japaneseBoxEnd(from: start) : tail.spacingRightEdge
        guard let left = edge ?? (leftSealed ? .boundary : nil),
              left.isJapanese || right.isJapanese else { return }
        let post: Int
        if leftSealed { post = 0 }
        else if case .japanese(let glyph) = left { post = glyph.postPenalty }
        else { post = japaneseParagraphSettings.breakCodes[left.code]?.value(before: false) ?? 0 }
        let pre = rightSealed ? 0 : japaneseParagraphSettings.breakCodes[right.code]?.value(before: true) ?? 0
        let explicit = afterPenalty ? prior?.breakPenalty : nil
        if followsDiscretionary {
            let source = tail.japaneseBoxPadding && preceding.count > 1 ? preceding[preceding.count - 2].source : tail.source
            appendGap(0, at: source)
            word.emptyDiscardableSegment = !pendingDisplacement
            pendingDisplacement = false
        }
        try finishWord()
        word.japaneseBoundary = JapaneseParagraphBoundary(
            left: left, right: right, explicit: explicit, post: post, pre: pre,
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
                    let implicit = automatic && !boundary.hasPenaltyNode
                        && !boundary.leftSealed && !boundary.rightSealed
                        && boundary.left.isJapanese && boundary.right.isJapanese
                    if glue.stretch.order == 0 && glue.shrink.order == 0 && words[i].additionalLeading.isEmpty {
                        words[i].gapBefore += glue.widthSP
                        words[i].gapStretch += glue.stretch.amountSP
                        words[i].gapShrink += glue.shrink.amountSP
                        if implicit { words[i].implicitKanjiGlue = .leading }
                    } else {
                        words[i].additionalLeading.append(glue)
                        if implicit { words[i].implicitKanjiGlue = .lastAdditional }
                    }
                }
            }
            words[i - 1].breakPenalty = breakable || boundary.penalty != 0 ? boundary.penalty : 10_000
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
            var mathOff = ParagraphWord()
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
        words[i].implicitKanjiGlue = .none
    }

    private mutating func prepareJapaneseBox(_ settings: JapaneseSpacing) throws {
        word.sealsJapaneseBox = true
        guard word.fragments.contains(where: { $0.japanese != nil || $0.inhibitsJapaneseGlue }) else { return }
        let input = word.fragments
        var packed: [Fragment] = []
        var spans: [Int: ParagraphWord.PackedSpan] = [:]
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
        if paragraphParameters.languageID != currentWordLanguage.id { currentWordLanguage = ParagraphWord.Language(paragraphParameters) }
        if word.fragments.isEmpty { word.language = currentWordLanguage }
        if japaneseParagraphSettingsWereUsed { try beginJapaneseSegment(before: .latin(Int(glyph.slot))) }
        let role = textRole
        // Euler numeric characters are ordinary character nodes. A raw slot
        // must retain its TFM kern with both literal text and another raw slot.
        if EulerRomanText.names.contains(glyph.font), !nextTextStartsFragment,
           let previous = word.fragments.last, previous.font == textFaces.active.font,
           previous.size == size, previous.link == nil, previous.role == role,
           let left = previous.stockTail?.slot ?? previous.encodedGlyph?.followingKernSlot {
            let stock = try StockTextFace.select(textFaces.active.font, at: size)
            if case .kern(let raw)? = stock.metrics.pairAction(after: left, before: glyph.slot) {
                guard let kern = TeXFontMetrics.scaleFixWord(raw, sizeSP: size) else { throw BarenError("Invalid Euler Roman kern") }
                appendGap(kern, at: point)
            }
        }
        word.fragments.append(Fragment(encoded: .init(glyph), role: role, font: textFaces.active.font, text: "",
                                       source: point, link: nil, size: glyph.explicitSize ?? size, width: glyph.width))
        word.width += glyph.width
        word.height = max(word.height, glyph.height)
        word.depth = max(word.depth, glyph.depth)
        ignoreFollowingSpaces = false
        lastHorizontalGlue = nil
        if glyph.spaceFactorMode != .character { spaceFactor = 1000 }
        if glyph.spaceFactorMode != .reset {
            let code = UInt32(glyph.slot)
            let sfcode = spaceFactorCodes[code]
            if sfcode != 0 { spaceFactor = sfcode > 1000 && spaceFactor < 1000 ? 1000 : sfcode }
        }
        nextTextStartsFragment = glyph.followingKernSlot == nil
    }

    private mutating func finishLiteralHyphen() throws {
        pendingLiteralHyphen = false
        word.discretionary = .empty
        try finishWord()
    }

    private mutating func addDisplayText(_ label: DisplayText, source: SourcePoint, link: String?) throws {
        for (index, part) in label.segments.enumerated() {
            if index > 0 {
                try settleStockGlyphs(tailOnly: true)
                nextTextStartsFragment = true
            }
            if !part.isEmpty { try add(part, source: source, link: link) }
        }
    }

    private mutating func add(_ text: String, source: SourcePoint, link: String?, literalSpace: Bool = false) throws {
        var piece = ""
        var width: Int64 = 0
        let active = textFaces.active
        let role = textRole
        let stock = try textFaces.profile == .computerModern ? StockTextFace.select(active.font, at: active.size) : nil
        var newFragment = nextTextStartsFragment
        func appendPiece(to word: inout ParagraphWord) throws {
            guard !piece.isEmpty else { return }
            // A group can select a different size in the middle of one word.
            if !newFragment, let last = word.fragments.last, !last.text.isEmpty, isSameLink(last.link, link), last.size == active.size, last.font == active.font, last.role == role,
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
                if !newFragment, isSameLink(previous?.link, link), let tail = previous?.stockTail,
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
                    appendImplicitIndent(at: source)
                }
                if paragraphParameters.languageID != currentWordLanguage.id { currentWordLanguage = ParagraphWord.Language(paragraphParameters) }
                if piece.isEmpty && japaneseParagraphSettingsWereUsed { try beginJapaneseSegment(before: .latin(Int(code))) }
                if piece.isEmpty && word.fragments.isEmpty { word.language = currentWordLanguage }
                let measured: ScaledTextFace.Glyph?
                if let slot = corkSlot, let metrics = stock?.metrics,
                   let w = metrics.width(of: slot, at: active.size),
                   let h = metrics.height(of: slot, at: active.size),
                   let d = metrics.depth(of: slot, at: active.size) {
                    measured = ScaledTextFace.Glyph(width: w, height: h, depth: d)
                } else if (32...126).contains(code) { measured = active.glyphs[Int(code) - 32] }
                else { measured = nil }
                guard let glyph = measured else {
                    throw EngineDiagnostic(point: source, reason: "Glyph U+" +
                        String(code, radix: 16, uppercase: true) + " is outside the bundled printable ASCII font profile")
                }
                lastHorizontalGlue = nil
                let sfcode = spaceFactorCodes[code]
                if sfcode != 0 { spaceFactor = sfcode > 1000 && spaceFactor < 1000 ? 1000 : sfcode }
                // The OT1 ring-over-A composite is rlap(mark) followed by
                // an ordinary A. Keep its logical text and overprint together,
                // but retain the original A-to-next-character TFM kern. A
                // group, font change, glue, rule, or explicit kern ends this
                // adjacency just as it does for an ordinary character run.
                if piece.isEmpty, !newFragment, let previous = word.fragments.last,
                   previous.font == active.font, previous.size == active.size,
                   isSameLink(previous.link, link), previous.role == role,
                   let left = previous.encodedGlyph?.followingKernSlot, let stock,
                   case .kern(let raw)? = stock.metrics.pairAction(after: left, before: UInt8(code)) {
                    guard let kern = TeXFontMetrics.scaleFixWord(raw, sizeSP: active.size) else {
                        throw BarenError("Invalid OT1 composite kern")
                    }
                    appendGap(kern, at: source)
                }
                piece.unicodeScalars.append(scalar)
                width += glyph.width
                if code == 45, stock != nil, horizontalBoxes.isEmpty, hyphenator.allowsHyphenation(in: active.font) {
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

    private mutating func finishParagraphWords(beforeDisplay: Bool, ending: ParagraphEnd) throws {
        if pendingLiteralHyphen { try finishLiteralHyphen() }
        pendingDisplacement = false
        // LaTeX's \para_end: removes one final glue before \tex_par:D.
        // A lone skip after \noindent therefore produces no line. Two
        // skips, an indent box, or an earlier penalty still leave material.
        if classDocument, horizontalMode, !beforeDisplay, !flushingOuterVerticalBox,
           horizontalBoxes.isEmpty, ending == .command,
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
            // The primitive replaces the last glue with a penalty. Even
            // a lone leader leaves a line when no format unskip ran.
            if ending != .command, words.isEmpty, word.fragments.isEmpty {
                appendNonprintingGap(at: tail.source)
            }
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
            // A kern only offered a breakpoint because glue followed it.
            // Removing the sole glue also removes that synthetic break.
            if case .leadingKern? = word.glueBreakOrigin, word.additionalLeading.count == 1 {
                try undoRemovedGlueBreak()
                word.hasUnretainedLeadingMaterial = true
            }
            if word.hasLeadingGap || !word.additionalLeading.isEmpty {
                appendNonprintingGap(at: source)
                word.emptyDiscardableSegment = words.last?.endsWithExplicitPenalty == true
            }
        }
        // A trailing explicit kern keeps the preceding glue on the list.
        // It can be discarded only if TeX breaks before that material.
        if word.fragments.isEmpty, word.leadingEndsInKern,
           let point = words.last?.fragments.last?.source {
            appendNonprintingGap(at: point)
            word.emptyDiscardableSegment = true
        }
        if word.fragments.isEmpty, let last = words.last, let point = last.fragments.last?.source,
           last.discretionary != nil || (last.endsWithExplicitPenalty && last.breakPenalty < PageBreakCost.forbidden) {
            // The breaker forces the end of its last segment. A discretionary
            // or a penalty is a separate, earlier choice, even if the next
            // line contains only the post-list or the paragraph fill.
            if last.endsWithExplicitPenalty, word.hasLeadingGap, lastHorizontalGlue != nil {
                word.clearLeadingGap() // The terminating fill replaces this last space.
            }
            word.emptyDiscardableSegment = last.endsWithExplicitPenalty
            appendNonprintingGap(at: point, after: last.discretionary)
        }
        materializeLoneIndent()
        try finishWord()
    }

    private mutating func planParagraph(precedingLines: Int) throws -> ParagraphLinePlan {
        let japanese = japaneseParagraphSettingsWereUsed && words.contains { $0.hasUnboxedJapanese || $0.japaneseBoundary != nil }
        if japanese { try adjustJapaneseParagraph() }
        // The outer vertical list also uses this path to position a single
        // box. No paragraph skips are inserted in that case.
        if !flushingOuterVerticalBox {
            try ParagraphShrink.validate(words, settings: paragraphParameters.lineSettings)
        }
        let protrusion: ParagraphLinePlanner.Protrusion?
        let expansion: FontExpansionTable?
        let expands = paragraphParameters.expansionLevel > 0 && !fontExpansion.fonts.isEmpty
        let protrudes = paragraphParameters.protrusionLevel > 0 && !fontProtrusionCodes.isEmpty
        // An outer box reaches this painter as one object, not a new
        // paragraph. Its line margins have already been applied.
        if !flushingOuterVerticalBox, protrudes || expands,
           try !RomanParagraphMargins.onlyVerticalBoxes(words), !RomanParagraphMargins.onlyArtwork(words) {
            guard !centered, measuredBoxDepth == 0,
                  enclosingLayouts.isEmpty || packedParagraph != nil, openFloat == nil, capturingColumnHeading == nil else {
                if expands { throw BarenError("Font expansion in this paragraph context is unsupported") }
                throw RomanParagraphMargins.unsupportedMaterial
            }
            expansion = expands ? fontExpansion : nil
            protrusion = protrudes ? .init(codes: fontProtrusionCodes, expandedFonts: fontExpansion.fonts,
                firstLaTeXCaseConversionForT1: firstLaTeXCaseConversionForT1,
                observeActiveT1ProtrusionEdge: observeActiveT1ProtrusionEdge) : nil
        } else {
            expansion = nil
            protrusion = nil
        }
        let planner = ParagraphLinePlanner(breaker: paragraphBreaker, parameters: paragraphParameters,
                                           hyphenator: hyphenator, textFaces: textFaces,
                                           measure: measure, precedingLines: precedingLines)
        return try planner.plan(&words, japanese: japanese, capturing: packedParagraph != nil,
                                protrusion: protrusion, expansionTable: expansion)
    }

    @discardableResult
    private mutating func flush(role: String = "body", beforeDisplay: Bool = false,
                                ending: ParagraphEnd? = nil) throws -> Int64? {
        let end = ending ?? (packedParagraph == nil ? .command : .delimiter)
        try finishParagraphWords(beforeDisplay: beforeDisplay, ending: end)
        let hasZeroIndent = implicitZeroIndent != nil
        implicitZeroIndent = nil
        guard !words.isEmpty else {
            if let glue = activeParagraphGlue {
                // An empty paragraph leaves its already contributed parskip
                // on the page; retain its geometry and accumulator exactly.
                try bodyPosition.spacing.appendGlue(glue, depth: heldOutputDepth)
                bodyPosition.spacing.contribute()
                bodyPosition.previousLine?.paragraphSkip = 0
                activeParagraphGlue = nil
            }
            return nil
        }
        let beginsNewParagraph = !resumesAfterDisplay
        resumesAfterDisplay = false
        horizontalMode = false
        try validate()
        // An explicit line count also changes the first measure chosen
        // by parshape. Check the resulting line count after breaking.
        let offset = (beginsNewParagraph && !assignedParagraphLines) || flushingOuterVerticalBox ? 0 : shapeLineCount
        let plan = try planParagraph(precedingLines: offset)
        // A packed outer box (including an alignment row) goes through
        // this painter without contributing another paragraph line.
        if !flushingOuterVerticalBox { try addParagraphLines(plan.count) }
        // post_line_break packages every selected line before it contributes
        // that vertical list to build_page. Later line drawing must not undo
        // an observation made by a custom output routine between those lines.
        if !flushingOuterVerticalBox, !plan.isEmpty, let observeBoxPacking {
            observeBoxPacking(.known(try plan.finalBadness(for: words, settings: paragraphParameters.lineSettings, defaultWidth: measure)))
        }
        try outerAdjustments.beginParagraph(words, packing: packedParagraph != nil,
                                            scope: outerAdjustmentScope)
        defer { outerAdjustments.endParagraph() }
        // Breaking or migrating a line may run the output routine. Finish
        // each step before allocating the next step's local material.
        func breakBeforeLine(_ number: Int, start: Int, link: PDFLinkContinuation?) throws -> Int64 {
            guard number > 0,
                  let cut = InterlineBreak(after: words[start - 1], first: number == 1,
                                           beforeLast: number == plan.count - 1, beforeDisplay: beforeDisplay,
                                           penalties: penalties, compactHeading: compactHandout && chapterHeading,
                                           canBreakAtGlue: bodyPosition.spacing.canBreakAtGlue) else { return 0 }
            // A float or column introduction keeps the cut inside its box.
            // Packed paragraphs still use considerBreak to check their height.
            let selected = try (enclosingLayouts.isEmpty || packedParagraph != nil) &&
                considerBreak(cut.penalty, atGlue: cut.atGlue, hasNativePenaltyNode: !cut.atGlue, lineLink: link)
            if recordsNativeColumnNodes, !cut.atGlue, !boxes.isEmpty {
                nativeColumnNodes.append(.penalty(selected ? PageBreakCost.forbidden : cut.penalty))
            }
            return cut.penalty
        }

        func positionBaseline(for line: ParagraphLineBox) throws {
            let height = line.height, depth = line.depth
            if let prev = bodyPosition.previousLine, !needPage {
                // TeX appends all lines using the baseline skip in force at
                // paragraph end. In a tight line it inserts 1 pt of line glue.
                let distance = interline.distance(previousDepth: prev.depth, height: height, override: previousDepthOverride)
                bodyPosition.y = prev.baseline + prev.paragraphSkip + distance
            }
            try ensurePage()
            if !hasBody {
                // TeX's first baseline is at topskip, unless the first
                // box itself is taller. Its ink must fit above its baseline.
                // A starred leading space inserts a zero-height rule. In a fresh
                // internal vertical list its restored prevdepth suppresses interline glue.
                let afterSpace = openFloat != nil || capturingColumnHeading != nil
                    ? height : interline.distance(previousDepth: 0, height: height)
                bodyPosition.y = topSpacing.map { top + $0 + afterSpace } ?? firstBaseline(height: height)
                topSpacing = nil
                if bodyPosition.y > min(top - firstBaselineOffset + textHeight, paperHeight - depth), warnings.count < 100 {
                    warnings.append("Overfull first line vertically on page " + String(pages.count))
                }
            }
            bodyPosition.y += bodyPosition.spacing.width
        }

        var lastWidth: Int64 = 0
        var runningLink: PDFLinkContinuation?
        for (number, selected) in plan.enumerated() {
            let start = selected.range.lowerBound, end = selected.range.upperBound
            let penalty = try breakBeforeLine(number, start: start, link: runningLink)
            let line = ParagraphLineBox(selected, in: words, outerBox: flushingOuterVerticalBox ? nativeOuterStoredBox?.box : nil)
            try positionBaseline(for: line)
            lastWidth = try paintLine(line, number: number, in: plan, beginsNewParagraph: beginsNewParagraph,
                                      verticalPenalty: penalty, role: role, runningLink: &runningLink)
            if beforeDisplay, end == words.count {
                let contents = ParagraphLineContents(words, in: selected.range)
                let kern = textFaces.profile == .computerModern ? try contents.boundaryKernBeforeDisplay() : 0
                // TeX measures to the last visible node, even on unadjusted lines.
                let settings = paragraphParameters.lineSettings
                let packing = try selected.margins ?? contents.finalPacking(
                    width: selected.measure?.widthSP ?? measure, settings: settings)
                lastWidth = contents.widthBeforeDisplay(margins: packing, indent: selected.measure?.indentSP ?? 0,
                                                        leftSkip: settings.left, boundaryKern: kern,
                                                        hasZeroIndent: number == 0 && hasZeroIndent)
            }
            try migrateLine(endingAt: end, link: runningLink)
        }
        bodyPosition.previousLine?.paragraphSkip = paragraphSkip
        bodyPosition.y += paragraphSkip
        word = ParagraphWord()
        words.removeAll(keepingCapacity: true)
        return lastWidth
    }

    // Keep the capture work separate from the text loop. A prebuilt
    // outer box still needs interline glue but already owns its material.
    private mutating func beginLineCapture(origin: Int64, height: Int64) -> ParagraphLineCapture? {
        if packedParagraph != nil { return ParagraphLineCapture(.packed) }
        guard capturesNativeLines, enclosingLayouts.isEmpty || retainsFloatNodes,
              !flushingOuterVerticalBox || nativeOuterBoxRaw != nil || nativeOuterStoredBox != nil else { return nil }
        if recordsNativeColumnNodes {
            appendNativeInterlineGlue(height: height, previousDepth: bodyPosition.previousLine?.depth)
        }
        if flushingOuterVerticalBox, nativeOuterStoredBox != nil { return nil }
        return ParagraphLineCapture(.native(origin: origin))
    }

    private mutating func paintLineContents(_ contents: ParagraphLineContents, of line: ParagraphLineBox,
                                            using placement: inout ParagraphLinePlacement, role: String,
                                            capture: inout ParagraphLineCapture?) throws {
        if centered { placement.center(naturalWidth: contents.naturalWidth, in: measure) }
        for i in contents.words.indices {
            let word = contents.words[i]
            if i > contents.words.startIndex { try placement.addSpace(before: word) }
            try paintWord(word, using: &placement, height: line.height, depth: line.depth, role: role, capture: &capture)
        }
        // Contents is a slice of these same words with leading discardables
        // removed. The selected breakpoint belongs to the untrimmed range.
        if !contents.isFinal, let last = line.selected.range.last, let hyphen = words[last].hyphenAtBreak {
            let x = placement.x
            // An explicit or automatic hyphen is a text fragment,
            // with no mark or adjustment. It bypasses paintWord, so
            // include its advance exactly once in either retained list.
            capture?.append(hyphen, at: x, gapSize: textFaces.active.size)
            let run = GlyphRun(text: hyphen.text, xSP: x, ySP: bodyPosition.y, sizeSP: hyphen.size,
                               advanceSP: hyphen.width, role: role, link: hyphen.link, source: hyphen.source,
                               textFace: hyphen.font == .regular ? nil : hyphen.font)
            pages[pages.count - 1].appendRun(run)
            placement.addHyphen(hyphen)
        }
    }

    @inline(never)
    private mutating func finishLineCapture(_ capture: ParagraphLineCapture?, for line: ParagraphLineBox,
                                            lineMeasure: LineMeasure, packedRaw: ParagraphWord?,
                                            penalty: Int64, lineCount: Int) throws {
        if let capture {
            let final = line.selected.range.upperBound == words.count
            let kerns = ParagraphMarginKerns(line.selected.margins,
                                              finalFill: final ? paragraphParameters.lineSettings.lastLineFill : TeXGlue())
            switch capture.destination {
            case .packed:
                guard packedParagraph != nil else { throw BarenError("Missing paragraph for a packed line") }
                // Append in place so prior lines are not copied for each new line.
                let lineSize = textFaces.active.size
                packedParagraph?.append(capture.word, raw: packedRaw, marginKerns: kerns,
                                        precedingPenalty: penalty,
                                        measure: lineMeasure, height: line.height, depth: line.depth, size: lineSize)
            case .native(let origin):
                let actualMeasure = flushingOuterVerticalBox
                    ? LineMeasure(indentSP: 0, widthSP: capture.word.width) : lineMeasure
                try deliverNativeLine(capture.word, originX: origin, measure: actualMeasure,
                                      height: line.height, depth: line.depth, penalty: penalty,
                                      raw: line.selected.margins == nil ? nativeOuterBoxRaw : nil,
                                      marginKerns: kerns,
                                      source: line.source)
            }
        }
        if recordsNativeColumnNodes, flushingOuterVerticalBox, let material = nativeOuterStoredBox {
            guard lineCount == 1 else {
                throw BarenError("A stored outer box was split into multiple native lines")
            }
            nativeColumnNodes.append(.box(material))
        }
    }

    // Do not merge the painter's temporary words into the caller that
    // also runs the page builder and the output routine between lines.
    @inline(never)
    private mutating func paintLine(_ line: ParagraphLineBox, number: Int, in plan: ParagraphLinePlan,
                                    beginsNewParagraph: Bool, verticalPenalty: Int64, role: String,
                                    runningLink: inout PDFLinkContinuation?) throws -> Int64 {
        let height = line.height, depth = line.depth
        let boxStart = currentCut()
        let flex = try nextFlex(height: height, paragraph: number == 0 && beginsNewParagraph)
        if number == 0 { activeParagraphGlue = nil }
        bodyPosition.spacing.consumeGeometry()
        verticalTail.clearGlue()
        observeVerticalNode(1)
        let position = ParagraphLineBox.HorizontalPosition(line, left: left, defaultWidth: measure,
                                                            packing: packedParagraph != nil)
        var capture = beginLineCapture(origin: position.lineOrigin, height: height)
        lineMigrations.beginLine()
        defer { lineMigrations.endLine() }
        var placement = try ParagraphLinePlacement(line: line.selected, origin: position.paintOrigin,
                                                   leftSkip: paragraphParameters.lineSettings.left)
        let contents = ParagraphLineContents(words, in: line.selected.range)
        // The raw list has no representation for pdfTeX margin kerns.
        // Preserve the adjusted packed line but refuse to unpack lost nodes.
        let hasMarginKern = line.selected.margins.map { $0.left != 0 || $0.right != 0 } ?? false
        let rawLine = packedParagraph != nil && !plan.hasUnretainedDiscretionaries && !hasMarginKern
            && line.selected.margins?.hasExpandedGlyphs != true
            ? contents.unadjustedNodes(settings: paragraphParameters.lineSettings, size: size,
                                       fallbackSource: packedParagraph?.source) : nil
        if let open = runningLink {
            let start = placement.linkEdge(open, start: true, line: line, size: size)
            try drawFragment(start, at: position.paintOrigin, role: role, capture: &capture)
        }
        try paintLineContents(contents, of: line, using: &placement, role: role, capture: &capture)
        runningLink = placement.openLink
        if number + 1 < plan.count, let open = runningLink {
            // A packed vadjust can splice sibling hboxes between these
            // lines, including boxes with a nonempty list but zero ink.
            guard capture?.word.verticalAdjustments.isEmpty != false else {
                throw EngineDiagnostic(point: open.source, reason: "PDF link across a packed vertical adjustment is unsupported")
            }
            let end = placement.linkEdge(open, start: false, line: line, size: size)
            try drawFragment(end, at: position.paintOrigin + position.measure.widthSP, role: role, capture: &capture)
        }
        try finishLineCapture(capture, for: line, lineMeasure: position.measure, packedRaw: rawLine,
                              penalty: verticalPenalty, lineCount: plan.count)
        let x = try placement.endPosition(final: contents.isFinal, settings: paragraphParameters.lineSettings)
        let lastWidth = position.width(endingAt: x)
        let excess = position.excess(width: lastWidth)
        if excess > 0 && warnings.count < 100 {
            warnings.append("Overfull line on page \(pages.count), \(excess) sp")
        }
        let contribution = line.widthContribution(measure: position.measure,
            paintedOuterWidth: flushingOuterVerticalBox ? lastWidth : nil, storedShift: nativeOuterStoredBox?.shift ?? 0)
        boxes.append(PageBox(start: boxStart, baseline: bodyPosition.y, height: height, depth: depth,
                             cumulativeFlex: flex, widthContribution: contribution))
        bodyPosition.spacing.canBreakAtGlue = true
        hasBody = true
        previousDepthOverride = nil
        bodyPosition.previousLine = (bodyPosition.y, depth, 0)
        lastBodyDepth = depth
        bodyPosition.y += max(0, interline.leading)
        return lastWidth
    }

    private mutating func admitLineEvent(_ event: PaintedLineMigrations.Event,
                                         from line: PaintedLineMigrations.Delivery,
                                         order: PaintedLineMigrations.InsertionOrder) throws {
        let ordered = order != .ordinary
        switch event.mark {
        case .enlargement(let extra, let point):
            try enlargeColumn(by: extra, at: point)
        case .footnote(var note):
            if order == .afterAdjustment { note.origin = .afterAdjustment }
            try admitFootnote(note)
            if recordsNativeColumnNodes, ordered || !PaintedLineMigrations.travelsWithNativeLine(event.mark) {
                nativeColumnNodes.append(.mark(.footnote(note), note.source))
            }
            if ordered {
                verticalTail.clearGlue()
                observeVerticalNode(4)
                bodyPosition.spacing.canBreakAtGlue = true
            }
        case let .float(box):
            lineMigrations.beginFloatPlacement()
            try admitFloat(box, verticalCall: false, laterMarks: line.laterMarks(than: event))
            if ordered, box.placement.register != nil { observeStockFloatReturn() }
        default:
            if ordered { throw BarenError("Expected a footnote or float on the adjusted line") }
        }
    }

    private mutating func migrateLine(endingAt end: Int, link: PDFLinkContinuation?) throws {
        let markCount = lineMigrations.hasFloats ? (runningMarks[pages.count - 1]?.count ?? 0) : 0
        let delivery = try lineMigrations.takeLine(markCount: markCount)
        let ordered = outerAdjustments.hasLineEvents
        if !ordered {
            let paintedTail = verticalTail.observed
            for event in delivery.events { try admitLineEvent(event, from: delivery, order: .ordinary) }
            try lineMigrations.finishDelivery()
            switch delivery.finalFloat {
            case .stock: observeStockFloatReturn(endingWith: delivery.events.last?.mark)
            case .noFloat: observeVerticalNode(paintedTail)
            case .registerless: break
            }
        }
        // A forced penalty can ship the page. Detach only this line, and
        // keep later material in the paragraph until its own line is painted.
        var line = AdjustedLineMigrations(markers: outerAdjustments.takeLine(),
                                          insertions: ordered ? delivery.events : [])
        while let step = try line.next() {
            switch step {
            case let .adjustment(id, point):
                let nodes = try outerAdjustments.takeMaterial(id, at: point)
                try applyOuterAdjustment(nodes, at: point, link: link)
            case let .mark(mark, point):
                appendAdjustmentMark(mark, at: point)
            case let .insertion(event, order):
                try admitLineEvent(event, from: delivery, order: order)
            }
        }
        if ordered { try lineMigrations.finishDelivery() }
        let breakWord = words[end - 1]
        if breakWord.lineBreakStarred { try insertVerticalPenalty(10_000) }
        if let extra = breakWord.lineBreakExtra { try insertVerticalGlue(extra) }
    }

    private mutating func appendAdjustmentMark(_ mark: ColumnMark, at source: SourcePoint) {
        bodyPosition.spacing.contribute()
        addMark(.pageMark(mark), source: source)
    }

    private mutating func applyOuterAdjustment(_ nodes: [OuterAdjustmentNode], at point: SourcePoint,
                                               link: PDFLinkContinuation?) throws {
        for node in nodes {
            switch node {
            case let .glue(glue):
                try insertVerticalGlue(glue)
                // The paragraph's build_page includes glue
                // migrated with its final line. Unlike a standalone
                // vertical skip it is visible to the next read,
                // even if no following penalty consumes it.
                bodyPosition.spacing.contribute()
            case let .kern(amount):
                insertSourceKern(amount)
                // build_page examines prior nodes, but a trailing kern
                // waits for the next contribution before changing pagetotal.
                bodyPosition.spacing.contribute(holdingLastKern: true)
            case let .mark(mark, source):
                appendAdjustmentMark(.tex(mark), at: source)
            case let .spacer(snapshot):
                let box = snapshot.box
                // Even an empty hbox has a synthetic gap after packing.
                // Check its raw list so a zero-width overprint cannot slip through.
                guard box.verticalList != nil || rawStoredBoxes[box.material]?.fragments.isEmpty == true else {
                    throw EngineDiagnostic(point: point, reason: "Nonempty outer adjustment spacers are unsupported")
                }
                // Only empty horizontal spacers are admitted here. With
                // no list to ship, pdfTeX never enters their hlist_out.
                try appendAdjustmentBox(box, at: point)
            case let .zeroHeightRule(id):
                let rule = StoredHorizontalBox(id: id, mathDirection: false, material: id, writes: [],
                    representedVerticalNodeType: 3, hasRunningRuleWidth: true,
                    width: 0, height: 0, depth: 0)
                try appendAdjustmentBox(rule, at: point)
            case let .penalty(penalty):
                // LaTeX reserves values below -10000 for its special
                // output protocol (holdpg, clearpage and insertions).
                // A custom routine owns their meaning. An earlier
                // adjustment can globally restore the standard
                // routine, so check its current value here.
                if PageBreakCost.requiresSpecialOutput(penalty), customOutputAt == nil, !boxes.isEmpty,
                   !(LineNumberOutput.adjustment(penalty) && lineNumberOutput?() != nil) {
                    throw EngineDiagnostic(point: point,
                        reason: "LaTeX special output penalties in an outer paragraph vertical adjustment are unsupported")
                }
                verticalTail.clearGlue()
                try insertVerticalPenalty(penalty, lineLink: link)
            }
        }
    }

    // Adjustment boxes contribute to the vertical list but do not change
    // prev_depth for the next baseline in the paragraph.
    private mutating func appendAdjustmentBox(_ box: StoredHorizontalBox, at point: SourcePoint) throws {
        let previous = bodyPosition.previousDepth(override: previousDepthOverride)
        try appendReturnedOutputBox(box, writes: [:], at: point)
        previousDepthOverride = previous
    }

    private var paragraphBreaker: ParagraphLineBreaker {
        ParagraphLineBreaker(storedBoxes: storedBoxes, penalties: penalties)
    }
}

extension ParagraphLayout {
    // A native-column helper uses the same EngineJob, but must not consume
    // its suspended outer page while executing real TeX box primitives.
    var isMeasuringNativeColumnBox: Bool {
        measuredBoxDepth > 0 || packedParagraph != nil || !enclosingLayouts.isEmpty
    }

    // Drain output returns before the suspended input token or paragraph
    // continues. A forced break is handed back to ship's loop, so a routine
    // that returns its own box cannot recurse on the Swift call stack.
    private mutating func replayReturnedOutputContributions() throws
        -> OutputBreak? {
        guard returnedOutput.hasPending else { return nil }
        let wasHorizontal = horizontalMode
        let previousReplay = replayingReturnedOutput
        horizontalMode = false
        replayingReturnedOutput = true
        returnedOutputBreak = nil
        defer { horizontalMode = wasHorizontal; replayingReturnedOutput = previousReplay }
        while let node = try returnedOutput.next() {
            switch node {
            case let .box(box, writes, source):
                try appendReturnedOutputBox(box, writes: writes, at: source)
            case .glue(let glue, let leader): try insertVerticalGlue(glue, leader: leader)
            case .kern(let amount):
                insertVerticalKern(amount, retain: !boxes.isEmpty)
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
        // The source glue or penalty which fired output still follows
        // this material. It provides lookahead for a returned final kern.
        bodyPosition.spacing.contribute()
        return nil
    }

    private mutating func appendReturnedOutputBox(_ box: StoredHorizontalBox,
        writes: [Int: Int], at source: SourcePoint, continuing link: PDFLinkContinuation? = nil) throws {
        try ensurePage()
        let first = boxes.isEmpty
        let baseline = first ? firstBaseline(height: box.height)
            : boxes.last!.baseline + boxes.last!.depth + bodyPosition.spacing.width + box.height
        let flex = try first ? topFlex() : boxes.last!.cumulativeFlex + bodyPosition.spacing.flex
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
        let x = left + box.horizontalShift
        // pdfTeX resumes a running link in every hbox at the original
        // nesting level. That includes the zero-width line-number box,
        // even if a numbering filter suppressed the visible digit.
        // An actually empty hbox has no child list. A kern or glue node
        // is enough to enter hlist_out even when it paints no glyph.
        if let link, box.verticalList == nil, box.representedVerticalNodeType == nil,
           rawStoredBoxes[box.material]?.fragments.isEmpty != true {
            let identity = PDFLinkBox(.lineNumber)
            func edge(_ start: Bool) -> LayoutMark {
                .pdfLink(PDFLinkBoundary(start: start ? link.action : nil, source: link.source,
                    box: identity, height: box.height, depth: box.depth, continuation: link))
            }
            placeMark(edge(true), at: x, y: baseline)
            pages[page].appendContents(of: content, x: x, y: baseline)
            placeMark(edge(false), at: x + box.width, y: baseline)
        } else {
            pages[page].appendContents(of: content, x: x, y: baseline)
        }
        let stored = try NativeStoredBoxMaterial.remap(box, using: writes, at: source)
        pendingIO[page, default: []].append(contentsOf: stored.pendingOperations)
        if recordsNativeColumnNodes {
            if first { nativeColumnNodes.append(.glue(columnTopSkip.adjustedForFirstBox(height: box.height))) }
            nativeColumnNodes.append(.box(stored))
        }
        boxes.append(PageBox(start: start, baseline: baseline, height: box.height, depth: box.depth,
                             cumulativeFlex: flex, widthContribution: running ? nil : box.width + box.horizontalShift))
        bodyPosition.spacing.consumeGeometry()
        verticalTail.clearGlue()
        hasBody = true
        bodyPosition.spacing.canBreakAtGlue = true
        bodyPosition.previousLine = (baseline, box.depth, 0)
        bodyPosition.y = baseline + max(0, interline.leading)
        lastBodyDepth = box.depth
        observeVerticalNode(box.representedVerticalNodeType ?? 1, material: box.material)
    }

    private func nativeColumnMeasurementLayout() throws -> ParagraphLayout {
        var child = try internalVerticalBox(width: measure, scope: .detached)
        child.interline = interline
        child.paragraphIndent = paragraphIndent
        child.paragraphSkip = paragraphSkip
        // Box measurement retains its own text width, but a direct shipout
        // from a custom output routine needs the actual physical paper.
        child.paperWidth = paperWidth
        child.paperHeight = paperHeight
        child.pdfMedia = pdfMedia
        child.pdfLinkMargin = pdfLinkMargin
        child.savedPageNumbers = savedPageNumbers
        child.nativeCustomPhysicalPageOffset = physicalShipoutCount
        return child
    }

    /// Measure from detached material once. The optional physical frame
    /// starts with the same font cache and stored boxes. Neither layout
    /// owns the suspended page or its output routine.
    @inline(never)
    private func nativeColumnLayouts(includingFrame: Bool) throws -> NativeColumnMaterial.Layouts {
        var layouts = NativeColumnMaterial.Layouts(measurement: try nativeColumnMeasurementLayout())
        guard includingFrame else { return layouts }
        var frame = layouts.measurement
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
        frame.headerBudget = headerBudget
        frame.frenchRunningHeads = frenchRunningHeads
        frame.classDocument = classDocument
        frame.usesTopSkip = usesTopSkip
        frame.runningStyle = runningStyle
        frame.lastRunningMark = lastRunningMark
        frame.changedPlainFields = changedPlainFields
        frame.packClassHead = packClassHead
        layouts.standardFrame = ColumnSnapshot(wrappedValue: frame)
        return layouts
    }

    private mutating func adoptNativeStandardOutputFrameState(_ frame: ParagraphLayout) {
        accentWarnings.merge(frame.accentWarnings)
        headerBudget = frame.headerBudget
        lastRunningMark = frame.lastRunningMark
        runningStyle.adoptConsumedState(from: frame.runningStyle)
    }

    mutating func composeNativeCustomStandardPage(_ box: StoredHorizontalBox?,
        material: ParagraphLayout, writes: [Int], replacements: [Int: Int],
        allowNavigation: Bool, destinationsAtWrites: [Int: String],
        number: Int64, marks: TeXMarkSnapshot, dimensions: StandardOutputDimensions,
        physicalCount: Int, changedEmptyFieldID: Int?) throws -> (BarenPage, StandardOutputTransition) {
        guard pages.isEmpty, columnWidth == nil, enclosingLayouts.isEmpty else {
            throw BarenError("Invalid detached standard physical frame")
        }
        // Re-read late fields on every physical page. The regular style
        // stays empty, so a later reset or one-page command still wins.
        if let changedEmptyFieldID {
            guard runningStyle.isRegularEmpty else { throw BarenError("Unexpected regular page fields") }
            runningStyle.setClassHead(changedEmptyFieldID, once: true)
        }
        // This connection transports TeX mark snapshots. Legacy preformatted
        // running strings cannot be reconstructed from a discarded source
        // page, nor replayed after @outputpage aliases firstmark to botmark.
        if runningStyle.style == .headings, runningStyle.program(twoColumns: columnWidth != nil) == nil {
            throw BarenError("Legacy running marks inside custom standard output are unsupported")
        }
        if runningStyle.style == .plain, runningStyle.selectedPlain.prefix != nil {
            throw BarenError("Legacy running marks inside custom standard output are unsupported")
        }
        // The parent adopts the measured body separately. Reusing it
        // in a frame must not duplicate its diagnostics on each page.
        adoptMeasuredBoxesAndFonts(material)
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
        guard pages.count == shippedPages, canCaptureExplicitOutput, PhysicalPageLimit.allows(after: pages.count) else {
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
        // Output routines build boxes in a detached layout. Transfer
        // its diagnostics once, independently of which boxes survive.
        accentWarnings.merge(measured.accentWarnings)
        adoptMeasuredBoxesAndFonts(measured)
    }

    private mutating func adoptMeasuredBoxesAndFonts(_ measured: ParagraphLayout) {
        storedBoxes = measured.storedBoxes
        rawStoredBoxes = measured.rawStoredBoxes
        storedFragmentCount = measured.storedFragmentCount
        textFaces.replaceCache(with: measured.textFaces.cache)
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
        let column = try deferredFloatColumn(write: write, box: box, at: source)
        detachPendingMarks()
        resetColumnFloats()
        deferredFloats.removeAll(keepingCapacity: true)
        let output = try applyNativeCustomOutput(column)
        let prefix = try output.deferredFloatPrefix(matching: customOutputAt, at: source)
        try PhysicalPageLimit.check(output.pages.count, after: pages.count)
        // The helper may have moved, discarded or duplicated any box.
        // Only destinations on physical pages belong to this document.
        anchorNames.subtract(column.destinations)
        try output.registerShippedDestinations(in: &anchorNames, deferredAt: source)
        try adoptCustomOutputPages(output)
        clearPageHistory()
        previousDepthOverride = 0
        for (mark, point) in prefix { addMark(mark, source: point) }
    }

    @inline(never)
    private mutating func deferredFloatColumn(write: Int, box: StoredHorizontalBox,
                                             at source: SourcePoint) throws -> NativeColumnMaterial {
        let pending = pendingColumnFloats
        if let problem = pending.transferProblem { throw problem }
        let queues = try pending.nativeQueues()
        let skip = columnTopSkip.adjustedForFirstBox(height: box.height)
        let goal = verticalPageSize ?? bodyColumnHeight
        let dimensions = try StandardOutputDimensions(goal: goal, total: skip.widthSP + box.height,
                                                      flex: topFlex())
        texMarks.advance(pendingMarks.compactMap { if case .pageMark(.tex(let m)) = $0 { return m }; return nil })
        var nodes = pendingMarks.map { NativeColumnNode.mark($0, source) }
        nodes += [.mark(.write(write), source), .glue(skip),
                  .box(NativeStoredBoxMaterial(box: box, pendingOperations: [], source: source))]
        // Check the retained nodes against the actual provisional paint in
        // the same order in which the registers are exposed to @doclearpage.
        return NativeColumnMaterial(nodes: nodes, destinations: pending.destinations, goal: goal,
            maximumDepth: activeMaxDepth, outputPenalty: -10_001, selectedBoxCount: 1, hasFloatingMaterial: true,
            entry: StandardOutputEntry(number: pageNumber, marks: texMarks, firstColumn: true,
                penalty: -10_001, dimensions: dimensions, hasFloatingMaterial: true),
            hasLivePageOverride: hasLivePageOverride,
            layouts: try nativeColumnLayouts(includingFrame: true), floatQueues: queues)
    }

    private mutating func deliverNativeLine(_ original: ParagraphWord, originX: Int64, measure: LineMeasure,
                                            height: Int64, depth: Int64, penalty: Int64, raw: ParagraphWord? = nil,
                                            marginKerns: ParagraphMarginKerns? = nil,
                                            source fallbackSource: SourcePoint? = nil,
                                            displayBaseline: Int64? = nil) throws {
        guard capturesNativeLines else { return }
        let capturedNativeLineMigrations = lineMigrations.nativeMarks
        if displayBaseline != nil, !capturedNativeLineMigrations.isEmpty {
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
        let profile = textFaces.profile
        let snapshotFaces = textFaces.cache
        let snapshotParameters = fontParameters
        let packet = NativeParagraphLineMaterial(width: line.width, height: height, depth: depth,
            shift: measure.indentSP, source: source, precedingPenalty: penalty,
            deferredOperations: writes, migrations: capturedNativeLineMigrations,
            originX: originX, baseline: displayBaseline ?? bodyPosition.y,
            pageIndex: pages.count - 1) { [line, raw] id, destination in
                // The capture stores the final glyph offsets, including the
                // leading margin kern. Preserve those fixed positions and
                // the declared line width; do not invent an unpacked list.
                guard id >= 0, destination.storedBoxes[id] == nil, destination.rawStoredBoxes[id] == nil else {
                    throw EngineDiagnostic(point: source, reason: "Native paragraph line material ID is already in use")
                }
                guard destination.textFaces.profile == profile else {
                    throw EngineDiagnostic(point: source, reason: "Native paragraph line font profile does not match its measurement layout")
                }
                let retainedFragments = line.fragments.count + (raw?.fragments.count ?? 0)
                guard retainedFragments <= 1_000_000 - destination.storedFragmentCount else {
                    throw EngineDiagnostic(point: source, reason: "Stored box material limit exceeded")
                }
                destination.textFaces.mergeCache(snapshotFaces)
                destination.fontParameters.merge(snapshotParameters) { _, original in original }
                destination.storedBoxes[id] = line
                destination.rawStoredBoxes[id] = raw
                destination.storedFragmentCount += retainedFragments
                return StoredHorizontalBox(id: id, material: id, writes: writes,
                    rawWrites: raw?.fragments.flatMap(\.deferredOperationIDs) ?? [],
                    marginKerns: marginKerns, precedingPenalty: penalty,
                    width: line.width, height: height, depth: depth)
            }
        if captureNativeColumnLines != nil { nativeColumnLines.append(packet) }
        if recordsNativeColumnNodes {
            nativeColumnNodes.append(.line(packet))
            if !outerAdjustments.hasLineEvents {
                for mark in capturedNativeLineMigrations where PaintedLineMigrations.travelsWithNativeLine(mark) {
                    nativeColumnNodes.append(.mark(mark, source))
                }
            }
        }
        try captureNativeParagraphLine?(packet)
    }

    private mutating func appendNativeInterlineGlue(height: Int64, previousDepth: Int64?) {
        guard !boxes.isEmpty else {
            if !retainsFloatNodes {
                if let depth = previousDepthOverride,
                   let glue = interline.nativeGlue(previousDepth: depth, height: height, registers: pageGlues) {
                    recordColumnDiscard(glue.widthSP)
                }
                nativeColumnNodes.append(.glue(columnTopSkip.adjustedForFirstBox(height: height)))
            }
            return
        }
        let depth = previousDepthOverride ?? previousDepth ?? 0
        if let glue = interline.nativeGlue(previousDepth: depth, height: height, registers: pageGlues) {
            nativeColumnNodes.append(.glue(glue))
        }
    }

    private var columnTopSkip: TeXGlue {
        pageGlues["topskip"] ?? TeXGlue(widthSP: usesTopSkip ? firstBaselineOffset : top)
    }

    // Paragraphs in an internal vertical list use the same breaker, Japanese
    // boundary processing, font metrics and glue settings as the outer page.
    // Preserve their line boxes separately so unboxing never rebreaks text.
    private mutating func beginPackedParagraph(at source: SourcePoint) throws {
        let width = paragraphParameters.paragraphMeasureSP ?? measure
        guard width > 0 else { throw EngineDiagnostic(point: source, reason: "A packed paragraph requires a positive measure") }
        var child = try internalVerticalBox(width: width)
        child.packedParagraph = PackedParagraph(source: source)
        child.classDocument = classDocument
        child.paperHeight = 16_383 * sp
        child.textHeight = child.paperHeight
        child.usesTopSkip = false
        child.interline = interline
        child.paragraphIndent = paragraphIndent
        child.centered = centered
        self = child
    }

    private mutating func endPackedParagraph(firstID: Int, end: ParagraphEnd) throws {
        try flush(ending: end)
        guard let capture = packedParagraph, var enclosing = enclosingLayouts.popLast() else {
            throw BarenError("Unbalanced paragraph capture in a vertical box")
        }
        guard shippedPages == 0 else { throw BarenError("Paragraph inside vertical box exceeds the permitted height") }
        resumeOuterLayout(&enclosing)
        // Paragraph capture is not a TeX group. Changes to indentation
        // and the selected font also apply to the following paragraph.
        enclosing.paragraphIndent = paragraphIndent
        enclosing.textFaces.adoptSelection(from: textFaces)
        enclosing.interline.leading = interline.leading
        enclosing.measuredParagraphLines = []
        enclosing.measuredParagraphInsertions = capture.insertions
        // A display advances prevgraf by three irrespective of its tags.
        enclosing.measuredParagraphLineCount = capture.insertions.isEmpty && !assignedParagraphLines
            ? capture.lines.count : previousParagraphLines
        for (index, line) in capture.lines.enumerated() {
            let id = firstID + index
            enclosing.storedFragmentCount += line.fragmentCount
            guard enclosing.storedFragmentCount <= 1_000_000 else { throw BarenError("Stored box material limit exceeded") }
            enclosing.storedBoxes[id] = line.packed
            enclosing.rawStoredBoxes[id] = line.raw
            enclosing.measuredParagraphLines.append(line.box(id: id))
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

    /// Copy in both directions when entering and leaving an inner layout.
    /// Box register scopes live in EngineJob, which assigns unique material IDs.
    /// Hyphenation declarations persist even when the resulting box is discarded.
    /// Font selection and paragraph settings have their own scope.
    private func copySharedState(to layout: inout ParagraphLayout) {
        layout.rawStoredBoxes = rawStoredBoxes
        layout.storedBoxes = storedBoxes
        layout.storedFragmentCount = storedFragmentCount
        layout.hyphenator = hyphenator
    }

    private func resumeOuterLayout(_ outer: inout ParagraphLayout) {
        copySharedState(to: &outer)
        outer.runningStyle.adoptNestedSelection(from: runningStyle)
        // A nested list is built once, even if the resulting box is
        // discarded or copied. Carry diagnostics at construction time.
        outer.accentWarnings.merge(accentWarnings)
    }

    private enum VerticalBoxScope { case nested, detached }

    /// Floats, paragraphs and column introductions resume the outer list.
    /// An output measurement must never see the suspended page builder.
    private func internalVerticalBox(width: Int64, scope: VerticalBoxScope = .nested) throws -> ParagraphLayout {
        var child = try Self.start(profile: textFaces.profile, japaneseOutput: japaneseOutput)
        if scope == .nested { child.enclosingLayouts = [self] }
        child.observeBoxPacking = observeBoxPacking
        child.observeActiveT1ProtrusionEdge = observeActiveT1ProtrusionEdge
        child.firstLaTeXCaseConversionForT1 = firstLaTeXCaseConversionForT1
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
        child.spaceFactorCodes = spaceFactorCodes
        copySharedState(to: &child)
        child.textFaces.adoptSelection(from: textFaces)
        child.fontParameters = fontParameters
        child.fontProtrusionCodes = fontProtrusionCodes
        child.fontExpansion = fontExpansion
        child.pageNumber = pageNumber
        child.japaneseParagraphSettings = japaneseParagraphSettings
        child.japaneseParagraphSettingsWereUsed = japaneseParagraphSettingsWereUsed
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
        let height = (boxes.last.map { $0.baseline + $0.depth } ?? 0) + bodyPosition.spacing.width
        resumeOuterLayout(&outer)
        try resolveOuterRules(in: boxes.count, on: 0)
        if outer.stripPhase == .awaitingHeading { outer.stripPhase = .placed }
        outer.columnHeading = FullWidthPageTop(page: pages[0], height: height,
                                               writes: pendingIO[0] ?? [], marks: runningMarks[0] ?? [])
        for anchor in pages[0].anchors {
            guard outer.anchorNames.insert(anchor.id).inserted else { throw BarenError("Duplicate anchor in full-width column heading: " + anchor.id) }
        }
        // The full-width introduction ends a naturally packed vbox before
        // any resulting outer-page output is allowed to run.
        observeBoxPacking?(.known(0))
        if outer.stripPhase == .placed {
            try outer.finishCrowdedStrip()
        } else if outer.bodyColumnHeight < outer.interline.leading * 5 / 2 {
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
        let height = (boxes.last.map { $0.baseline + $0.depth } ?? 0) + bodyPosition.spacing.width
        var enclosing = enclosingLayouts.removeLast()
        resumeOuterLayout(&enclosing)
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
        let waiting = enclosing.deferredFloats.count + enclosing.placedFloats.marginCount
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
            if box.placement.register != nil { observeStockFloatReturn() }
        }
    }

    private mutating func observeStockFloatReturn(endingWith migration: LayoutMark? = nil) {
        guard customOutputAt == nil else { return }
        // TeX puts the special output penalty back as an unbreakable
        // penalty. A mark or insertion later on the same line follows it.
        verticalTail.clearGlue()
        switch migration {
        case .pageMark:
            observeVerticalNode(5)
        case .enlargement, .footnote:
            observeVerticalNode(4)
        default:
            observeVerticalNode(13, penalty: PageBreakCost.forbidden)
            bodyPosition.spacing.canBreakAtGlue = false
            return
        }
        // Marks and insertions, unlike a penalty, allow a break at
        // the next glue. The float's own trailing gap disabled it.
        bodyPosition.spacing.canBreakAtGlue = true
    }

    // Special output assigns vsize from colroom before the held material
    // reaches build_page again. A manually shortened vsize only governs the
    // initial cut, never a fresh penalty following an admitted here-float.
    private mutating func restoreFloatColumnGoal() {
        verticalPageSize = roomBeforeReservations == nil ? nil : currentColumnRoom
        guard !needPage else { return }
        if roomBeforeReservations != nil { columnPackingGoal = currentColumnRoom - footnoteReserve }
        pageGoal = columnPackingGoal + enlargement.extra
        breakHistory.rescore(using: breakMetrics, boxes: boxes, footnotes: columnFootnotes)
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
            let probe = PageBreakPoint(cut: currentCut(), penalty: 0, trailingWidth: bodyPosition.spacing.width,
                                       trailingFlex: bodyPosition.spacing.flex, absorbedDepth: bodyPosition.spacing.outputDepth)
            guard breakMetrics.score(probe, boxes: boxes, footnotes: columnFootnotes) == PageBreakCost.awful,
                  let selected = note.earlierBreak(afterBox: position, in: breakHistory, for: .floatPlacement) else {
                throw EngineDiagnostic(point: note.source, reason: "Float placement after a split insertion is unsupported")
            }
            try ship(at: selected, observedAt: probe)
            try prepareFloatColumn()
        }
        // A migrated float contributes its special penalty after the line.
        // As for a vertical call, an overfull page may have to break before
        // deciding which column owns this box and its pending operations.
        if let last = boxes.last, total(at: last) + bodyPosition.spacing.width > pageGoal {
            try considerBreak(0)
            try prepareFloatColumn()
        }
        // With a held page the first special penalty set vsize to
        // maxdimen. With no boxes that penalty was discarded.
        let specialGoal: Int64 = !boxes.isEmpty
            ? 1_073_741_823 : verticalPageSize ?? (bodyColumnHeight - placedFloats.reservedHeight)
        advanceFloatMarks(laterMarks: laterMarks)
        let p = box.placement
        if p.spanning {
            deferredFloats.append(box)
            try recordFloatPlacement()
            return
        }
        let preceding = boxes.last
        let priorBottom = preceding.map { $0.baseline + $0.depth } ?? top - firstBaselineOffset
        // Special output adds the insertion's signed height to @pageht
        // before comparing it with the minimum text reservation.
        let natural = priorBottom - (top - firstBaselineOffset) + bodyPosition.spacing.width - enlargement.extra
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
        switch admission(for: box).incoming(natural: natural, inTextHeight: placedFloats.inTextHeight) {
        case .here:
            return try placeHere(box, following: preceding, priorBottom: priorBottom,
                                 verticalCall: verticalCall, specialGoal: specialGoal)
        case .deferred:
            if let register = p.register { try deferStockFloatRegister?(register, box.source) }
            deferredFloats.append(box)
        case .margin(let margin):
            reserve(box, at: margin)
        }
        try finishMarginPlacement(goal: specialGoal, noBreak: holdHeadingBreak || box.noBreak)
    }

    private mutating func placeHere(_ box: TypesetFloat, following preceding: PageBox?, priorBottom: Int64,
                                    verticalCall: Bool, specialGoal: Int64) throws {
        let p = box.placement
        try ensurePage()
        let page = pages.count - 1
        let start: InTextFloatStart = hasBody
            ? .following(separation: p.inTextSep, noBreak: holdHeadingBreak || box.noBreak, penalty: penalties.interline)
            : .first(height: box.height, baselineOffset: firstBaselineOffset, topSkip: columnTopSkip)
        let y = priorBottom + bodyPosition.spacing.width + start.width
        let cut = currentCut()
        if recordsNativeColumnNodes {
            start.append(box.nativeBox, paintedHeight: columnWidth == nil ? nil : box.height, to: &nativeColumnNodes)
        }
        var flex = (preceding?.cumulativeFlex ?? PageFlex()) + bodyPosition.spacing.flex
        try flex.add(start.glue)
        pages[page].appendContents(of: box.material, x: left, y: y)
        pendingIO[page, default: []].append(contentsOf: box.writes)
        let bottom = y + box.height
        boxes.append(PageBox(start: cut, baseline: bottom, height: box.height, depth: 0,
                             cumulativeFlex: flex, widthContribution: box.naturalWidth,
                             preservedPreviousDepth: previousDepthOverride ?? preceding?.outerPreviousDepth
                                 ?? bodyPosition.previousLine?.depth))
        hasBody = true
        // A here-float consumes the heading's no-break state just as the
        // kernel's addtocurcol does before appending the float box.
        cancelHeadingIndentSuppression()
        if let register = p.register {
            try admitInTextFloatRegister?(register, placedFloats.inTextRegisters)
        }
        placedFloats.placeInText(box)
        // The output routine inserts the box between lines but preserves the
        // outer paragraph's prevdepth, including across an explicit page break.
        bodyPosition.previousLine = (bottom - lastBodyDepth, lastBodyDepth, verticalCall ? paragraphSkip : 0)
        // A legal penalty precedes the trailing in-text separation. If the
        // page breaks here, TeX discards that glue at the next page's top.
        bodyPosition.spacing.consumeGeometry()
        // The inserted float and its output cycle consume the old vertical
        // tail. A following addvspace cannot remove glue from before the box.
        verticalTail.clearGlue()
        let crowded = needsEmptyColumn
        try recordFloatPlacement(crowdedGoal: crowded ? specialGoal : nil, clearsHeadingNoBreak: box.noBreak,
                                 returningHeldPage: preceding != nil)
        let selectedHere = try considerBreak(penalties.interline, hasNativePenaltyNode: true)
        if recordsNativeColumnNodes, !boxes.isEmpty {
            nativeColumnNodes.append(.penalty(selectedHere ? PageBreakCost.forbidden : penalties.interline))
        }
        guard !needPage else { return }
        let end = InTextFloatEnd(separation: p.inTextSep,
                                 paragraph: verticalCall ? (paragraphSkip, pageGlues["parskip"]) : nil)
        if recordsNativeColumnNodes { end.append(to: &nativeColumnNodes) }
        try end.apply(to: &bodyPosition.spacing, depth: heldOutputDepth)
        bodyPosition.y = bottom + p.inTextSep.widthSP
        if crowded, try ejectCrowdedFloatColumn(goal: specialGoal, afterHere: true) { try prepareFloatColumn() }
    }

    private func admission(for box: TypesetFloat) -> FloatAdmission {
        let p = box.placement
        let minimum = columnWidth == nil ? p.minimumText : bodyColumnHeight * p.minimumTextRatio / 65536
        return placedFloats.admission(for: box, available: currentColumnRoom - footnoteReserve,
                                      minimumText: minimum, queued: deferredFloats.contains { p.blocked(by: $0.placement.type) })
    }

    private mutating func reserve(_ box: TypesetFloat, at margin: FloatAdmission.Margin) {
        placedFloats.reserve(box, at: margin)
        if classDocument, case .bottom = margin {
            // In the 2024-11-01 kernel, @addtobot globally sets maxdepth
            // to zero only on admission. @makecol restores @maxdepth.
            maxDepth = 0
            standardOutputTransitions.append(StandardOutputTransition(
                penalty: nil, ships: false, writes: [], resetsBottomFloatDepth: true))
        }
        if !needPage {
            columnPackingGoal = min(bodyColumnHeight, paperHeight - (top - firstBaselineOffset))
                - placedFloats.reservedHeight - footnoteReserve
            pageGoal = columnPackingGoal + enlargement.extra
            breakHistory.rescore(using: breakMetrics, boxes: boxes, footnotes: columnFootnotes)
        }
    }

    private mutating func placeMarginalFloats(at page: Int, breakPoint: PageBreakPoint?,
                                               separator: FootnoteSeparator?) throws {
        let topBoxes = placedFloats.top, bottomBoxes = placedFloats.bottom
        guard !topBoxes.isEmpty || !bottomBoxes.isEmpty else { return }
        let body = pages[page]
        var placed = BarenPage(widthSP: body.widthSP, heightSP: body.heightSP)
        let (packing, above, below) = try measureColumn(at: breakPoint, separator: separator)
        let pageTop = top - firstBaselineOffset
        var cursor = packing.top
        for (i, box) in topBoxes.enumerated() {
            if i > 0 { cursor = try cursor + ColumnSpan(above.floatGap) }
            let y = cursor.position(from: pageTop, using: packing.set)
            placed.appendContents(of: box.material, x: left, y: y)
            cursor.height += box.height
        }
        // The page packer has already applied the cumulative stretch to the body.
        placed.appendContents(of: body, x: 0, y: above.height)
        cursor = packing.beforeBottomFloats
        for (i, box) in bottomBoxes.enumerated() {
            cursor = try cursor + ColumnSpan(i == 0 ? below.textGap : below.floatGap)
            let y = cursor.position(from: pageTop, using: packing.set)
            placed.appendContents(of: box.material, x: left, y: y)
            cursor.height += box.height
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
            if p.spanning, permitsTop, !blocked.contains(where: p.blocked(by:)),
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

    private mutating func prepareSpanningPage() throws {
        guard reconsiderSpanningFloats else { return }
        while let group = selectFloatPage(forced: false, spanning: true) {
            try shipFloatPage(group)
        }
        reconsiderSpanningFloats = false
        reserveSpanningFloats()
        placedFloats.updateAfterSpanning(nextLimits, height: bodyColumnHeight)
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
                if let margin = admission(for: box).waiting() {
                    reserve(box, at: margin)
                } else {
                    deferredFloats.append(box)
                }
            }
            // A room assignment in the source *after* the prior output
            // must not create a column before the next float is admitted.
            let placed = placedFloats.hasMargins
            if placed || !spanningTop.isEmpty || columnHeading != nil {
                if placed { try recordFloatPlacement() }
                try ejectCrowdedFloatColumn()
            }
        }
    }

    private var needsEmptyColumn: Bool {
        let room = currentColumnRoom
        return room < textHeight && room < interline.leading * 3 / 2
    }

    // Publish reservations before a nested physical output can observe
    // them. A forced empty column leaves vsize at the special output goal.
    private mutating func recordFloatPlacement(crowdedGoal: Int64? = nil, clearsHeadingNoBreak: Bool = false,
                                               returningHeldPage: Bool = false) throws {
        let depthChanged = returningHeldPage && resumeHeldPageAfterFloat()
        if let crowdedGoal {
            pageGoal = crowdedGoal - footnoteReserve + enlargement.extra
            if depthChanged { breakHistory.rescore(using: breakMetrics, boxes: boxes, footnotes: columnFootnotes) }
        } else { restoreFloatColumnGoal() }
        standardOutputTransitions.append(StandardOutputTransition(penalty: nil, ships: false, writes: [],
            columnDimensions: outputColumnDimensions, floatQuotas: placedFloats.takeConsumedQuotas(),
            verticalSizeOverride: crowdedGoal,
            clearsHeadingNoBreak: clearsHeadingNoBreak))
        try finishStandardOutput(closeEntry: false)
    }

    // Only a placement from special output returns held boxes with
    // \unvbox. The first one freezes the live maximum again, before the
    // cuts are rescored. Reserving a float for the next column does not.
    private mutating func resumeHeldPageAfterFloat() -> Bool {
        guard classDocument, !needPage, !boxes.isEmpty else { return false }
        let changed = activeMaxDepth != maxDepth
        if changed {
            breakHistory.remeasureAfterFloat(boxes: boxes, maxDepth: maxDepth)
            activeMaxDepth = maxDepth
        }
        bodyPosition.spacing.resumeAfterFloat(heldDepth: heldOutputDepth)
        return changed
    }

    private mutating func finishMarginPlacement(goal: Int64, noBreak: Bool) throws {
        try recordFloatPlacement(crowdedGoal: needsEmptyColumn ? goal : nil, returningHeldPage: !boxes.isEmpty)
        if needsEmptyColumn {
            if recordsNativeColumnNodes, !boxes.isEmpty {
                nativeColumnNodes.appendFloatPenalty(penalties.interline, noBreak: noBreak)
            }
            if try ejectCrowdedFloatColumn(goal: goal) { try prepareFloatColumn() }
        } else if !boxes.isEmpty {
            if noBreak { try insertVerticalPenalty(PageBreakCost.forbidden) }
            else {
                try insertParagraphPenalty(penalties.interline, ignoringDepth: true)
                // The restored skip also belongs to the returned list.
                bodyPosition.spacing.contribute()
            }
        }
    }

    // @emptycol contributes an actual empty vbox followed by a forced
    // penalty. This can also happen when the last float was deferred.
    @discardableResult
    private mutating func ejectCrowdedFloatColumn(goal: Int64? = nil, afterHere: Bool = false) throws -> Bool {
        guard (needPage || goal != nil), needsEmptyColumn else { return false }
        guard !stripKeepsFloatColumn else {
            throw BarenError("A column of floats after a crowded full-width strip is unsupported")
        }
        try ensurePage(preparingFloats: false)
        if let goal { pageGoal = goal - footnoteReserve + enlargement.extra }
        try closeCrowdedColumn(afterHere: afterHere)
        if warnings.count < 100 { warnings.append("Text page " + String(pageNumber) + " contains only floats") }
        try ship(at: PageBreakPoint(cut: currentCut(), penalty: -10_000))
        return true
    }

    // Drop the temporary PageBox and spacing from the stack before ship()
    // can start another column on the same thread.
    @inline(never)
    private mutating func closeCrowdedColumn(afterHere: Bool) throws {
        let empty: EmptyColumnBox
        if let last = boxes.last {
            // An actual here-box, unlike an unboxed held list, sets
            // prevdepth to zero before the kernel appends its empty vbox.
            let gap = afterHere ? interline.afterHereFloat(registers: pageGlues) : nil
            empty = try EmptyColumnBox(after: last, spacing: bodyPosition.spacing, extraGap: gap)
        } else {
            empty = try EmptyColumnBox(firstBaseline: firstBaseline(height: 0), topSkip: columnTopSkip)
        }
        appendEmptyColumnBox(empty)
        bodyPosition.spacing.consumeGeometry()
    }

    private mutating func flushFloatPages(inClearOutput: Bool = false, heldMarks: TeXMarkSnapshot? = nil) throws {
        // A forced ordinary float column may finish a physical sheet. The
        // kernel then tries double-column float pages and top placement before
        // forcing the next ordinary column. A lone left column gets a blank
        // right partner, after which the clearpage routine runs again.
        repeat {
            try prepareFloatColumn()
            deferredFloats = placedFloats.takeMargins() + deferredFloats
            while let group = selectFloatPage(forced: true) {
                try shipFloatPage(group, resolvedMarks: heldMarks)
                try prepareSpanningPage()
            }
            if firstColumn != nil || columnHeading != nil {
                // @doclearpage returns an empty box and another clearpage
                // to the contribution list. Its output group ends before
                // that material starts the right-column output routine.
                if inClearOutput { return }
                try completePendingSheet()
                continue
            }
            deferredFloats = spanningTop + deferredFloats
            spanningTop.removeAll(keepingCapacity: true)
            spanningReserve = 0
            while let group = selectFloatPage(forced: true, spanning: true) {
                try shipFloatPage(group, resolvedMarks: heldMarks)
            }
            if deferredFloats.first.map({ $0.height > textHeight }) == true {
                throw BarenError("Deferred float no longer fits the page height")
            }
        } while !deferredFloats.isEmpty || !spanningTop.isEmpty
    }

    private mutating func clearStandardOutput(held: HeldInsertions? = nil) throws {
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
        let dimensions = try held?.dimensions ?? StandardOutputDimensions(goal: verticalPageSize ?? bodyColumnHeight,
            total: max(0, firstBaselineOffset), flex: topFlex())
        try startStandardOutput(dimensions: dimensions, penalty: -10_001)
        var outputCompleted = false
        defer { if !outputCompleted { abortStandardOutput?() } }
        try flushFloatPages(inClearOutput: true, heldMarks: held == nil ? nil : texMarks)
        let live = try finishStandardOutput(carriedInsertionRegister: held?.notes.first?.insertion?.register)
        outputCompleted = true
        let needsPartner = firstColumn != nil || columnHeading != nil
        if let held { try resumeHeldInsertions(held, live: live) }
        if needsPartner {
            try completePendingSheet()
            try clearStandardOutput()
        }
        if held == nil || needsPartner { observeVerticalNode(13, penalty: PageBreakCost.forbidden) }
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
        // returned writes and declarations, unlike a column of floats.
        for write in takeReturnedStyleWrites() {
            placeMark(.write(write.id), at: left, y: top - firstBaselineOffset)
        }
        for mark in takePendingPageDeclarations() {
            placeMark(mark, at: left, y: top - firstBaselineOffset)
        }
        // The kernel completes the right column with an empty box. Its
        // zero height still admits topskip into the new column's page_total.
        let emptyColumn = try StandardOutputDimensions(goal: pageGoal, total: max(0, firstBaselineOffset),
            flex: topFlex())
        try shipPage(at: pages.count - 1, dimensions: emptyColumn)
    }

    private func selectFloatPage(forced: Bool, spanning: Bool = false) -> FloatPagePlan? {
        let limits = spanning ? spanningLimits : placedFloats.limits
        return FloatPagePlan.select(from: deferredFloats, spanning: spanning, forced: forced,
                                    height: spanning ? textHeight : bodyColumnHeight,
                                    minimum: limits?.floatPageMinimum, glues: floatGlues)
    }

    private mutating func shipFloatPage(_ plan: FloatPagePlan, resolvedMarks: TeXMarkSnapshot? = nil) throws {
        // A float page ships the selected boxes only. Page declarations on
        // the outer list stay ahead of the next body box. Those *in* the
        // float travel with its own material and must not be deferred.
        let bodyDeclarations = needPage || pages.isEmpty ? takePendingPageDeclarations() : []
        // A newly built float page drains the other pending marks. Return
        // the deferred prefix ahead of anything added during shipout.
        defer {
            if !bodyDeclarations.isEmpty { pendingMarks.insert(contentsOf: bodyDeclarations, at: 0) }
        }
        try ensurePage(preparingFloats: false, floatOnly: true)
        let page = pages.count - 1
        try plan.place(in: &pages[page], x: left, top: top - firstBaselineOffset,
                       writes: &pendingIO[page, default: []])
        try releaseStockFloatRegisters?(plan.registers, [])
        plan.removeSelected(from: &deferredFloats)
        // A deferred float can follow the end of the text output group.
        // Select this page's fields before opening a new scope. A live
        // wrapper must surround both composition and the delayed writes.
        let single = columnWidth == nil
        let live = single ? (runningStyle.program(twoColumns: false) ?? 0) < 0 || hasChangedPlainFields
                          : runningStyle.hasLiveFieldsInTwoColumns
        if live, let withFloatOutput {
            if let resolvedMarks { texMarks = resolvedMarks }
            else { advanceTeXMarks(runningMarks[page] ?? []) }
            let observed = outputDimensions()
            try withFloatOutput(pageNumber, texMarks, observed, single ? plan.outputBox : nil) {
                try shipPage(at: page, fullWidthFloatPage: plan.spanning, dimensions: observed,
                             floatOnly: true, resolvedMarks: texMarks)
            }
        } else {
            try shipPage(at: page, fullWidthFloatPage: plan.spanning, floatOnly: true, resolvedMarks: resolvedMarks)
        }
        clearPageHistory()
        needPage = true
        bodyPosition.previousLine = nil
    }
}

// The real strip handler takes the current column, then the empty box
// contributed by the end of the environment. In the second column it also
// takes back the first. No page ships at either break. The same removal is
// replayed before the saved full-width heading.
extension ParagraphLayout {
    func stripInput(_ step: StripStep) throws -> StripInput {
        guard stripPhase == (step == .place ? .held : .collecting),
              columnWidth != nil, columnHeading == nil,
              enclosingLayouts.isEmpty, !horizontalMode, measuredBoxDepth == 0,
              !needPage, pages.count == shippedPages + 1, !boxes.isEmpty,
              !hasFloatingMaterial, placedFloats.top.isEmpty, placedFloats.bottom.isEmpty,
              !placedFloats.hasMargins, columnFootnotes.isEmpty, enlargement.isEmpty,
              pendingMarks.isEmpty, !nativeSource.hasPending, header.isEmpty else {
            throw BarenError("A full-width strip requires ordinary columns without insertions")
        }
        let index = pages.count - 1
        let writes = pendingIO[index] ?? []
        guard Self.representsStripColumn(nativeColumnNodes, boxes: boxes.count, writes: writes,
                                         marks: runningMarks[index] ?? []) else {
            throw BarenError("Unrepresented marks, destinations or writes before a full-width strip")
        }
        if step == .place {
            guard boxes.count == 1, nativeColumnNodes.count == 2, case .glue = nativeColumnNodes[0],
                  case .box(let item) = nativeColumnNodes[1], item.box.verticalList?.isEmpty == true,
                  item.box.width == 0, item.box.height == 0, item.box.depth == 0, writes.isEmpty else {
                throw BarenError("Changed full-width strip placeholder")
            }
        }
        return StripInput(nodes: nativeColumnNodes, goal: pageGoal, maximumDepth: activeMaxDepth, writes: writes,
                          destinations: pages[index].anchors.map(\.id), left: try stripLeftColumn())
    }

    private static func representsStripColumn(_ nodes: [NativeColumnNode], boxes: Int, writes: [Int],
                                              marks: [ColumnMark]) -> Bool {
        var count = 0, pageMarks = 0
        for node in nodes {
            switch node {
            case .box, .line, .emptyVBox: count += 1
            case .mark(.pageMark(.tex), _): pageMarks += 1
            default: break
            }
        }
        return count == boxes && pageMarks == marks.count && NativeColumnMaterial.unsupportedNodes(nodes).isEmpty
            && NativeColumnMaterial.operations(in: nodes) == writes
    }

    // \@makecol appends the forced fill, the cancelled depth and \@textbottom
    // to the column that \@opcol saves. The strip handler unboxes that list.
    private func stripLeftColumn() throws -> StripLeftColumn? {
        guard let first = firstColumn else { return nil }
        guard !first.hasFloatingMaterial, let source = first.flushSource,
              Self.representsStripColumn(source.nodes, boxes: source.boxes.count, writes: first.material.writes,
                                         marks: first.material.marks) else {
            throw BarenError("A full-width strip in the second column requires an ordinary first column")
        }
        var tail: [TeXGlue] = []
        switch source.point.fill {
        case .newPage(let skip)?:
            if let skip { tail.append(TeXGlue(widthSP: skip)) }
            tail.append(TeXGlue(stretch: .init(amountSP: 65_536, order: 1)))
        case .clearInsertions?: throw BarenError("Cleared insertions beside a full-width strip are unsupported")
        case nil: break
        }
        return StripLeftColumn(nodes: source.nodes, tail: tail, ragged: source.ragged, height: source.height,
                               maximumDepth: source.maximumDepth, discarded: source.discarded,
                               writes: first.material.writes, destinations: first.page.anchors.map(\.id))
    }

    // The penalty of a strip first fires the best earlier break of an
    // overfull column. The strip then takes only what follows it.
    private mutating func settleStripColumn() throws {
        try drainPendingNativeSourceContributions()
        bodyPosition.spacing.contribute()
        while !boxes.isEmpty {
            let prefix = bodyPosition.spacing.prefix(holdingLastKern: false)
            let point = PageBreakPoint(cut: currentCut(), penalty: -10_004, trailingWidth: prefix.width,
                                       trailingFlex: bodyPosition.spacing.flex, atGlue: false,
                                       absorbedDepth: prefix.absorbedDepth)
            guard breakMetrics.score(point, boxes: boxes, footnotes: columnFootnotes) == PageBreakCost.awful,
                  let selected = breakHistory.finiteBreak(through: boxes.count) else { return }
            try ship(at: selected, observedAt: point)
        }
    }

    // Below 2.5 lines the package leaves the first column empty. The
    // output routine does the same for the second one below 1.5 lines.
    private mutating func finishCrowdedStrip() throws {
        guard bodyColumnHeight < interline.leading * 5 / 2 else { return }
        guard splitStripHeight == nil, bodyColumnHeight >= interline.leading * 3 / 2 else {
            return try completePendingSheet()
        }
        try ensurePage(preparingFloats: false)
        try closeCrowdedColumn(afterHere: false)
        try ship(at: PageBreakPoint(cut: currentCut(), penalty: -10_000))
        stripKeepsFloatColumn = true
    }

    var hasWaitingFloats: Bool { hasUnplacedFloats || !deferredFloats.isEmpty || !spanningTop.isEmpty }

    private mutating func detachStripColumn(lines: [Int], placeholder: Bool) throws {
        if placeholder, lines.isEmpty, needPage, stripPhase == .collecting {
            // Only the rest of a split strip begins on an unopened page.
            guard columnWidth != nil, firstColumn == nil, columnHeading == nil, !hasWaitingFloats,
                  columnFootnotes.isEmpty, pendingMarks.isEmpty, !nativeSource.hasPending else {
                throw BarenError("The rest of a split full-width strip requires an empty page")
            }
            stripPhase = .awaitingHeading
            return
        }
        let step: StripStep = !placeholder ? .hold : stripPhase == .held ? .place : .holdAndPlace
        let input = try stripInput(step)
        let left = step == .hold ? nil : input.left
        var ids = lines.makeIterator()
        for case .line(let line) in (left?.nodes ?? []) + input.nodes {
            guard let id = ids.next() else { throw BarenError("Missing line in strip column replay") }
            _ = try line.install(as: id, in: &self)
        }
        guard ids.next() == nil else { throw BarenError("Extra line in strip column replay") }
        anchorNames.subtract(input.destinations)
        // Each output cycle reads the marks of its own box 255. Those that
        // move into the full-width box are invisible to the page builder.
        advanceTeXMarks(runningMarks[pages.count - 1] ?? [])
        // Output leaves the depth of the surrounding vertical list alone.
        // The end of the environment reads it for the glue it discards.
        let depth = currentPreviousDepth
        removeWorkingColumn()
        if let left {
            anchorNames.subtract(left.destinations)
            for id in left.writes { verticalIOFlex.removeValue(forKey: id) }
            firstColumn = nil
        }
        hasBody = false
        nativeFramePrefix = nil
        bodyPosition.previousLine = nil
        previousDepthOverride = depth
        stripPhase = step == .hold ? .held : .awaitingHeading
    }

    var readyForStripHeading: Bool {
        stripPhase == .awaitingHeading && needPage && !horizontalMode && pendingMarks.isEmpty
            && columnHeading == nil && firstColumn == nil
    }

    var hasColumnBoxes: Bool { !boxes.isEmpty }

    var heldColumnSheet: Int? {
        if let outer = enclosingLayouts.last { return outer.heldColumnSheet }
        return firstColumn == nil ? nil : shippedPages
    }

    var hasPlacedStrip: Bool { stripPhase == .placed && columnHeading != nil }
}
