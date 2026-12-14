// TeX's vertical breakpoint cost for the finite, line-box page profile.
// Stretch of any infinite order gives badness zero. An overfull candidate
// with inadequate shrink makes the best earlier candidate take effect.
struct PageFlex: Sendable {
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

struct PageCut {
    var boxes = 0
    var runs = 0
    var rules = 0
    var painted = 0
    var anchors = 0
    var writes = 0
    var marks = 0
    var footnotes = 0
    var nativeLines = 0
    var nativeNodes = 0

    func rebased(from cut: PageCut, adding prefix: PageCut, nativePrefixDelta: Int = 0) -> PageCut {
        // A resumed page can begin with nonpainting output material as well
        // as header glyphs. Retained breakpoints must include those writes,
        // rules and marks before counting the rebased body suffix.
        PageCut(boxes: boxes - cut.boxes, runs: runs - cut.runs + prefix.runs,
                rules: rules - cut.rules + prefix.rules, painted: painted - cut.painted + prefix.painted,
                anchors: anchors - cut.anchors + prefix.anchors, writes: writes - cut.writes + prefix.writes,
                marks: marks - cut.marks + prefix.marks, footnotes: footnotes - cut.footnotes,
                nativeLines: nativeLines - cut.nativeLines, nativeNodes: nativeNodes - cut.nativeNodes + nativePrefixDelta)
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

struct PageBreakPoint {
    var cut: PageCut
    let penalty: Int64
    var bottomFill = false
    var trailingWidth: Int64 = 0
    var trailingFlex = PageFlex()
    // A glue breakpoint costs zero, but TeX exposes inf_penalty after
    // cutting there. Preserve that distinction from an actual penalty 0.
    var atGlue = false
    // Page_total absorbs the held box depth when glue or a kern enters.
    // This observation is separate from the layout's baseline arithmetic.
    var contributedDepth: Int64 = 0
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
        let bad: Int64
        if total < goal { bad = flex.infinite ? 0 : badness(goal - total, available: flex.stretch) }
        else if total - goal > flex.shrink { return awful }
        else { bad = badness(total - goal, available: flex.shrink) }
        if penalty <= -forbidden { return penalty }
        // TeX adds insert_penalties only for a finite, non-forced break.
        return bad == 10_000 ? 100_000 : bad + penalty + insertionPenalty
    }
}

extension GlyphRun {
    func offset(byX dx: Int64, y dy: Int64) -> GlyphRun {
        GlyphRun(text: text, xSP: xSP + dx, ySP: ySP + dy, sizeSP: sizeSP, advanceSP: advanceSP,
                 role: role, link: link, source: source, fontFace: fontFace, glyphOffsetsSP: glyphOffsetsSP,
                 texFont: texFont, texSlot: texSlot, japaneseFont: japaneseFont, inkOffsetSP: inkOffsetSP,
                 japaneseDVICharacter: japaneseDVICharacter, outlineSizeSP: outlineSizeSP, fillRGB: fillRGB, fillRGBComponents: fillRGBComponents, quarterTurns: quarterTurns, glyphMatrix: glyphMatrix, dviBox: dviBox)
    }
}
extension PageRule {
    func offset(byX dx: Int64, y dy: Int64) -> PageRule {
        PageRule(xSP: xSP + dx, ySP: ySP + dy, widthSP: widthSP, heightSP: heightSP, fillRGB: fillRGB, fillRGBComponents: fillRGBComponents, pgf: pgf, dviPaper: dviPaper, documentView: documentView, dviEmptySpecial: dviEmptySpecial, dviHyperref: dviHyperref, dviBox: dviBox, verticalSpecialGluePrefix: verticalSpecialGluePrefix, rotationAnchorID: rotationAnchorID, deferredIO: deferredIO, savesPosition: savesPosition)
    }
}
extension PageAnchor {
    func offset(byX dx: Int64, y dy: Int64) -> PageAnchor {
        PageAnchor(id: id, xSP: xSP + dx, ySP: ySP + dy)
    }
}
