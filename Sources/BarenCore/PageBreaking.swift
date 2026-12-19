// TeX's vertical breakpoint cost for the finite, line-box page profile.
// Stretch of any infinite order gives badness zero. An overfull candidate
// with inadequate shrink makes the best earlier candidate take effect.
struct PageFlex: Sendable, Equatable {
    var stretch: Int64 = 0
    var fil: Int64 = 0
    var fill: Int64 = 0
    var filll: Int64 = 0
    var infinite: Bool { fil != 0 || fill != 0 || filll != 0 }
    var shrink: Int64 = 0

    mutating func add(_ glue: TeXGlue) throws {
        guard glue.shrink.order == 0 || glue.shrink.amountSP == 0 else {
            throw BarenError("Infinite glue shrinkage found on current page")
        }
        addValidated(glue)
    }

    // The caller has already checked the shrink order on admission.
    mutating func addValidated(_ glue: TeXGlue) {
        switch glue.stretch.order {
        case 1: fil += glue.stretch.amountSP
        case 2: fill += glue.stretch.amountSP
        case 3: filll += glue.stretch.amountSP
        default: stretch += glue.stretch.amountSP
        }
        shrink += glue.shrink.amountSP
    }
    static func + (lhs: PageFlex, rhs: PageFlex) -> PageFlex {
        PageFlex(stretch: lhs.stretch + rhs.stretch, fil: lhs.fil + rhs.fil, fill: lhs.fill + rhs.fill,
                 filll: lhs.filll + rhs.filll, shrink: lhs.shrink + rhs.shrink)
    }
    static func - (lhs: PageFlex, rhs: PageFlex) -> PageFlex {
        PageFlex(stretch: lhs.stretch - rhs.stretch, fil: lhs.fil - rhs.fil, fill: lhs.fill - rhs.fill, filll: lhs.filll - rhs.filll, shrink: lhs.shrink - rhs.shrink)
    }
}

/// An insertion can freeze the goal even for zero extra space. Store
/// cumulative values at each cut so an earlier break can carry the suffix.
struct ColumnEnlargement {
    struct Request {
        let amount: Int64
        let boxes, notes: Int
        let spacing, shrink: Int64
        let source: SourcePoint

        func after(_ cut: PageCut) -> Self {
            // Leading vertical space is discarded before the next topskip.
            let leading = boxes == cut.boxes
            return Self(amount: amount, boxes: boxes - cut.boxes, notes: notes - cut.footnotes,
                        spacing: leading ? 0 : spacing, shrink: leading ? 0 : shrink, source: source)
        }
    }

    private(set) var insertions = 0
    private(set) var extra: Int64 = 0
    private(set) var split = false
    var isEmpty: Bool { insertions == 0 }

    mutating func add(_ amount: Int64, to height: Int64, available: Int64, at point: SourcePoint) throws {
        // A single skip has no internal break. TeX packs the whole
        // insertion in this case but holds any later ones of that class.
        guard !split else {
            throw EngineDiagnostic(point: point, reason: "A further enlargement after a split insertion is unsupported")
        }
        split = amount < 0 && -amount > available
        let next = extra + amount
        guard abs(next) <= 1_073_741_823, abs(height + next) <= 1_073_741_823 else {
            throw EngineDiagnostic(point: point, reason: "Enlarged column height is out of range")
        }
        insertions += 1
        extra = next
    }

    func after(_ prefix: Self) -> Self {
        Self(insertions: insertions - prefix.insertions, extra: extra - prefix.extra)
    }
}

struct PageCut {
    var boxes = 0
    var runs = 0
    var rules = 0
    var painted = 0
    var anchors = 0
    var writes = 0
    var marks = 0
    var footnotes = 0
    var enlargement = ColumnEnlargement()
    var nativeLines = 0
    var nativeNodes = 0
}

/// Box starts and retained breakpoints refer to the same pre-shipout
/// indices. Rebase both using the actual prefix of the receiving column.
struct PageCutTranslation {
    let cut: PageCut
    let prefix: PageCut
    let nativePrefixDelta: Int

    func boxPosition(_ original: Int) -> Int { original - cut.boxes }

    func apply(to old: PageCut) -> PageCut {
        // The prefix contributes paint and nonpainting material but no
        // body boxes. Native nodes also reflect discarded leading space.
        PageCut(boxes: boxPosition(old.boxes), runs: old.runs - cut.runs + prefix.runs,
                rules: old.rules - cut.rules + prefix.rules, painted: old.painted - cut.painted + prefix.painted,
                anchors: old.anchors - cut.anchors + prefix.anchors, writes: old.writes - cut.writes + prefix.writes,
                marks: old.marks - cut.marks + prefix.marks, footnotes: old.footnotes - cut.footnotes,
                enlargement: old.enlargement.after(cut.enlargement),
                nativeLines: old.nativeLines - cut.nativeLines, nativeNodes: old.nativeNodes - cut.nativeNodes + nativePrefixDelta)
    }
}

// \@doclearpage splits box 255 to zero. The ordinary empty column is
// a write followed by topskip and an empty vbox. The break just after
// the write costs zero; only a feasible forced end can beat that.
// Keep the original glue for the new page, not the zero-size split.
struct ClearPagePrefix {
    let topSkip: TeXGlue
    let flex: PageFlex

    init?(retaining topSkip: TeXGlue) throws {
        var flex = PageFlex()
        try flex.add(topSkip)
        guard PageBreakCost.score(total: topSkip.widthSP, goal: 0, flex: flex,
                                  penalty: -PageBreakCost.forbidden) < 0 else { return nil }
        self.topSkip = topSkip
        self.flex = flex
    }
}

struct PageBox {
    var start: PageCut
    var baseline: Int64
    let height: Int64
    let depth: Int64
    var cumulativeFlex: PageFlex
    // TeX vpack compares box width + shift and fixed rule widths, even
    // for nonpainting nodes. A visible running rule reserves a paint slot
    // but contributes no width until the enclosing list is selected.
    let widthContribution: Int64?
    // A here-float has zero box depth but leaves the outer prevdepth intact.
    var preservedPreviousDepth: Int64?
    var outerPreviousDepth: Int64 { preservedPreviousDepth ?? depth }
}

/// LaTeX ends both columns with vfil, but only clearpage wraps
/// the insertion-only page in box 255 before adding that glue.
enum ColumnFill {
    case newPage(skip: Int64?)
    case clearInsertions(topSkip: TeXGlue)

    // The negative skip is scanned before a prior break can run output.
    // Keep a real zero skip distinct from the absence of a skip.
    static func newPage(previousDepth: Int64, maxDepth: Int64) -> Self {
        .newPage(skip: previousDepth > 0 ? -min(previousDepth, maxDepth) : nil)
    }

    var depthSkip: Int64? {
        guard case .newPage(let skip) = self else { return nil }
        return skip
    }
}

struct PageBreakPoint {
    var cut: PageCut
    let penalty: Int64
    var fill: ColumnFill?
    var bottomFill: Bool { fill != nil }
    var insertionTopSkip: TeXGlue? {
        guard case .clearInsertions(let skip) = fill, penalty == -10_001,
              cut.boxes == 0, cut.footnotes > 0, !atGlue else { return nil }
        return skip
    }
    // A clearpage-generated empty vbox is visible in box 255, but
    // doesn't advance the source cut or the carried contribution suffix.
    var selectedBoxCount: Int { cut.boxes + (insertionTopSkip == nil ? 0 : 1) }
    var trailingWidth: Int64 = 0
    var trailingFlex = PageFlex()
    // A glue breakpoint costs zero, but TeX exposes inf_penalty after
    // cutting there. Preserve that distinction from an actual penalty 0.
    var atGlue = false
    var outputPenalty: Int64 { atGlue ? PageBreakCost.forbidden : penalty }
    // Page_total absorbs the held box depth when glue or a kern enters.
    // This observation is separate from the layout's baseline arithmetic.
    var absorbedDepth: Int64?
    var contributedDepth: Int64 { (absorbedDepth ?? 0) + (fill?.depthSkip ?? 0) }
    // LaTeX's \newpage contributes a real \vfil before its penalty.
    // An explicit \penalty-10000 has no such glue. Packing already
    // materializes the fill, so only the register snapshot needs it here.
    var contributedFlex: PageFlex {
        guard case .newPage? = fill else { return trailingFlex }
        return trailingFlex + PageFlex(fil: 65_536)
    }
    // Scoring and packing both start at the last baseline. At a penalty
    // following glue or a kern, even a zero-width one, the held depth
    // has joined page_total. At a break before it the depth is still held.
    var widthFromBaseline: Int64 { trailingWidth + contributedDepth }
    // Only a real penalty node is rewritten when fire_up selects it.
    // Synthetic layout opportunities can have the same numeric penalty.
    var hasNativePenaltyNode = false

    // Only an overflowing break with an earlier winner needs identity.
    // The cut is rebased on the new page and penalty values can repeat.
    final class PenaltyOrigin {}
    var penaltyOrigin: PenaltyOrigin?
}

enum PageBreakCost {
    static let forbidden: Int64 = 10_000
    static let awful: Int64 = (1 << 30) - 1

    // LaTeX reserves values strictly below an ordinary forced break.
    static func requiresSpecialOutput(_ penalty: Int64) -> Bool { penalty < -forbidden }

    // TeX uses an integer approximation to 100*(shortfall/available)^3.
    // The choice at a tie can move text across pages, so retain its rounding.
    static func badness(_ shortfall: Int64, available: Int64) -> Int64 {
        if shortfall == 0 { return 0 }
        if available <= 0 { return 10_000 }
        let ratio: Int64
        if shortfall <= 7_230_584 { ratio = shortfall * 297 / available }
        else if available >= 1_663_497 { ratio = shortfall / (available / 297) }
        else { return 10_000 }
        if ratio > 1290 { return 10_000 }
        return (ratio * ratio * ratio + 131_072) / 262_144
    }

    static func score(total: Int64, goal: Int64, flex: PageFlex, penalty: Int64,
                      insertionPenalty: Int64 = 0) -> Int64 {
        if insertionPenalty >= forbidden { return awful }
        let bad: Int64
        if total < goal { bad = flex.infinite ? 0 : badness(goal - total, available: flex.stretch) }
        else if total - goal > flex.shrink { return awful }
        else { bad = badness(total - goal, available: flex.shrink) }
        if penalty <= -forbidden { return penalty }
        // TeX adds insert_penalties only for a finite, non-forced break.
        return bad == 10_000 ? 100_000 : bad + penalty + insertionPenalty
    }
}

/// TeX reserves a skip for each insertion register, even for an empty
/// first box. Prefixes are rebuilt after a cut, never from output order.
struct InsertionTotals {
    private var heights: [Int?: Int64] = [:]
    private(set) var reserved: Int64 = 0
    private(set) var flex = PageFlex()

    init(_ notes: ArraySlice<ColumnFootnote> = []) {
        for note in notes { append(note) }
    }

    func height(for note: ColumnFootnote) -> Int64? { heights[note.insertion?.register] }

    mutating func append(_ note: ColumnFootnote) {
        // Synthetic notes without a register belong to one anonymous class.
        let key = note.insertion?.register
        if heights[key] == nil {
            reserved += note.skip.widthSP
            flex.addValidated(note.skip)
        }
        let amount = note.reservedHeight
        heights[key, default: 0] += amount
        reserved += amount
    }
}

/// Measurements frozen for one scoring pass. Computing a cost does not
/// modify the page or execute the output routine. Pass the boxes and notes
/// of that same column, before its goal or footnote reserve changes.
struct PageBreakMetrics {
    let goal: Int64
    let origin: Int64
    let maxDepth: Int64
    let shrinkAdjustment: Int64
    let footnoteReserve: Int64
    var enlargement = ColumnEnlargement()
    var insertionFlex: PageFlex?

    func total(at box: PageBox) -> Int64 {
        // TeX holds the final depth separately, up to maxdepth.
        box.baseline - origin + max(0, box.depth - maxDepth)
    }

    static func reservedByNotes(_ notes: ArraySlice<ColumnFootnote>) -> Int64 {
        InsertionTotals(notes).reserved
    }

    func score(_ point: PageBreakPoint, boxes: [PageBox], footnotes: [ColumnFootnote]) -> Int64 {
        let notes = footnotes.prefix(point.cut.footnotes)
        // The current cut is scored after every contribution. Only an
        // earlier cut needs to reconstruct its own insertion classes.
        let noteDelta: Int64
        var flex = point.trailingFlex
        if notes.count == footnotes.count, let insertionFlex {
            noteDelta = 0
            flex = flex + insertionFlex
        } else {
            let prefix = InsertionTotals(notes)
            noteDelta = notes.count == footnotes.count ? 0 : footnoteReserve - prefix.reserved
            flex = flex + prefix.flex
        }
        let adjustedGoal = goal - enlargement.extra + point.cut.enlargement.extra + noteDelta
        flex.shrink += shrinkAdjustment
        // The live column owns the split decision. Its last admission
        // can be different from the original after a suffix is replayed.
        let split = enlargement.split && point.cut.enlargement.insertions == enlargement.insertions
        let insertionPenalty = (notes.last?.insertionPenalty ?? 0) - (split ? PageBreakCost.forbidden : 0)
        // Leading marks and writes can create a cut before the first box.
        if point.cut.boxes == 0 {
            return PageBreakCost.score(total: point.trailingWidth, goal: adjustedGoal,
                                       flex: flex, penalty: point.penalty, insertionPenalty: insertionPenalty)
        }
        let box = boxes[point.cut.boxes - 1]
        return PageBreakCost.score(total: total(at: box) + point.widthFromBaseline, goal: adjustedGoal,
                                   flex: box.cumulativeFlex + flex, penalty: point.penalty, insertionPenalty: insertionPenalty)
    }
}

/// Only this history owns the association between a breakpoint, its cost
/// and its index. A suffix is rescored in its new column after rebasing.
struct PageBreakHistory {
    private var points: [PageBreakPoint] = []
    private var bestIndex: Int?
    private var bestCost = PageBreakCost.awful

    var best: PageBreakPoint? { bestIndex.map { points[$0] } }
    var bestIsLatest: Bool { bestIndex != nil && bestIndex == points.count - 1 }

    /// A tie selects the later point. The triggering node can be different
    /// from the point selected for output, so callers retain both values.
    /// Returns whether this node triggers the output routine.
    mutating func record(_ point: PageBreakPoint, cost: Int64) -> Bool {
        points.append(point)
        consider(index: points.count - 1, cost: cost)
        return cost == PageBreakCost.awful || point.penalty <= -PageBreakCost.forbidden
    }

    /// Leading insertions update a single provisional topskip cut.
    mutating func recordLeadingFootnote(_ point: PageBreakPoint, cost: Int64) throws {
        if points.isEmpty {
            _ = record(point, cost: cost)
        } else {
            guard points.count == 1, points[0].atGlue, points[0].cut.boxes == 0 else {
                throw BarenError("Unexpected break before a leading footnote")
            }
            points[0] = point
            bestCost = cost
            bestIndex = 0
        }
    }

    // A fresh leading insertion or the proven notes left behind by a
    // caller's own adjustment can establish this provisional cut. Other
    // replays start with no boxes even when a body line precedes the note.
    var hasLeadingInsertion: Bool {
        points.count == 1 && points[0].atGlue && points[0].cut.boxes == 0 && points[0].cut.footnotes > 0
    }

    // A mark or write before the first box moves the cut, not its cost.
    mutating func includeLeadingMaterial(in cut: PageCut) {
        if points.count == 1, points[0].cut.footnotes > 0 { points[0].cut = cut }
    }

    func interiorBreak(before boxCount: Int) -> PageBreakPoint? {
        guard let best, best.cut.boxes > 0, best.cut.boxes < boxCount else { return nil }
        return best
    }

    func finiteInteriorBreak(before boxCount: Int) -> PageBreakPoint? {
        bestCost < PageBreakCost.awful ? interiorBreak(before: boxCount) : nil
    }

    // A contribution can follow a break without an intervening box.
    func finiteBreak(through boxCount: Int) -> PageBreakPoint? {
        guard bestCost < PageBreakCost.awful, let best, best.cut.boxes > 0, best.cut.boxes <= boxCount else { return nil }
        return best
    }

    func finiteInteriorBreak(before boxCount: Int, footnotes: Int) -> PageBreakPoint? {
        guard let point = finiteInteriorBreak(before: boxCount),
              point.cut.footnotes == footnotes else { return nil }
        return point
    }

    private mutating func consider(index: Int, cost: Int64) {
        if cost <= bestCost {
            bestCost = cost
            bestIndex = index
        }
    }

    /// A float's special output unboxes the held material back onto a
    /// fresh page builder. Recompute the depth already absorbed by glue
    /// or a kern, without turning a break before that glue into one after.
    mutating func remeasureAfterFloat(boxes: [PageBox], maxDepth: Int64) {
        for index in points.indices where points[index].absorbedDepth != nil {
            let count = points[index].cut.boxes
            guard count > 0 else { continue }
            points[index].absorbedDepth = min(boxes[count - 1].depth, maxDepth)
        }
    }

    /// Record every retained breakpoint in the new frame. The first
    /// trigger freezes both the chosen cut and the observation at which
    /// output fired. Keep later points for the following column.
    mutating func replay(_ suffix: [PageBreakPoint], translating cuts: PageCutTranslation,
                         using metrics: PageBreakMetrics, boxes: [PageBox], footnotes: [ColumnFootnote])
        -> (selected: PageBreakPoint, observed: PageBreakPoint)? {
        var first: (selected: PageBreakPoint, observed: PageBreakPoint)?
        for var point in suffix {
            point.cut = cuts.apply(to: point.cut)
            let cost = metrics.score(point, boxes: boxes, footnotes: footnotes)
            let triggered = record(point, cost: cost)
            if triggered, first == nil, let best { first = (best, point) }
        }
        return first
    }

    // Float admission and restoration of the column goal both change the
    // cost of existing cuts. Re-evaluate in source order to preserve ties.
    mutating func rescore(using metrics: PageBreakMetrics, boxes: [PageBox], footnotes: [ColumnFootnote]) {
        bestCost = PageBreakCost.awful
        bestIndex = nil
        for index in points.indices {
            let cost = metrics.score(points[index], boxes: boxes, footnotes: footnotes)
            consider(index: index, cost: cost)
        }
    }

    /// A real penalty can be reconsidered after an earlier cut. Tag only
    /// that occurrence, since several pending penalties can have equal values.
    mutating func trackTailPenalty() throws -> PageBreakPoint.PenaltyOrigin {
        guard let last = points.indices.last else { throw BarenError("Missing tail penalty for page replay") }
        let marker = PageBreakPoint.PenaltyOrigin()
        points[last].penaltyOrigin = marker
        return marker
    }

    func suffix(after cut: PageCut) -> [PageBreakPoint] {
        points.filter { $0.cut.boxes > cut.boxes }
    }

    mutating func reset() {
        points.removeAll(keepingCapacity: true)
        bestIndex = nil
        bestCost = PageBreakCost.awful
    }
}

extension GlyphRun {
    func offset(byX dx: Int64, y dy: Int64) -> GlyphRun {
        GlyphRun(text: text, xSP: xSP + dx, ySP: ySP + dy, sizeSP: sizeSP, advanceSP: advanceSP,
                 role: role, link: link, source: source, fontFace: fontFace, glyphOffsetsSP: glyphOffsetsSP,
                 texFont: texFont, texSlot: texSlot, japaneseFont: japaneseFont, inkOffsetSP: inkOffsetSP,
                 japaneseDVICharacter: japaneseDVICharacter, outlineSizeSP: outlineSizeSP, fillRGB: fillRGB, fillRGBComponents: fillRGBComponents, quarterTurns: quarterTurns, glyphMatrix: glyphMatrix,
                 horizontalPermille: horizontalPermille, dviBox: dviBox)
    }
}
extension PageRule {
    func offset(byX dx: Int64, y dy: Int64) -> PageRule {
        PageRule(xSP: xSP + dx, ySP: ySP + dy, widthSP: widthSP, heightSP: heightSP, fillRGB: fillRGB, fillRGBComponents: fillRGBComponents, pgf: pgf, dviPaper: dviPaper, documentView: documentView, dviEmptySpecial: dviEmptySpecial, dviHyperref: dviHyperref, dviBox: dviBox, verticalSpecialGluePrefix: verticalSpecialGluePrefix, rotationAnchorID: rotationAnchorID, pdfLink: pdfLink, deferredIO: deferredIO, savesPosition: savesPosition)
    }
}
extension PageAnchor {
    func offset(byX dx: Int64, y dy: Int64) -> PageAnchor {
        PageAnchor(id: id, xSP: xSP + dx, ySP: ySP + dy)
    }
}
