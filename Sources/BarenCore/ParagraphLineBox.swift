import BarenParagraph

/// A candidate between two lines. A nonzero penalty supplies a node of
/// its own. If the total is zero, only the baseline glue can supply a cut.
struct InterlineBreak {
    let penalty: Int64
    var atGlue: Bool { penalty == 0 }

    init?(after word: ParagraphWord, first: Bool, beforeLast: Bool, beforeDisplay: Bool,
          penalties: PagePenalties, compactHeading: Bool, canBreakAtGlue: Bool) {
        var cost = penalties.interline
        if compactHeading, cost == PageBreakCost.forbidden {
            // A wrapped chapter title can exceed a handout slot. Leave
            // room for the class's club and widow terms on this break.
            cost = 9_000
        }
        if word.isAutomaticHyphen || word.hyphenAtBreak != nil || word.discretionary != nil { cost += penalties.broken }
        if first { cost += penalties.club }
        if beforeLast { cost += beforeDisplay ? penalties.displayWidow : penalties.widow }
        if cost == 0 {
            // A migrated penalty, extra skip or starred line break can
            // separate the last box from the following baseline glue.
            guard canBreakAtGlue, !word.lineBreakStarred, word.lineBreakExtra == nil else { return nil }
        }
        penalty = cost
    }
}

/// Geometry selected after any page break and before positioning the
/// baseline. Keep the original range even when painting drops leading glue.
struct ParagraphLineBox {
    let selected: ParagraphLinePlan.Line
    private let words: ArraySlice<ParagraphWord>
    let outerBox: StoredHorizontalBox?
    let height, depth: Int64

    init(_ selected: ParagraphLinePlan.Line, in paragraph: [ParagraphWord], outerBox: StoredHorizontalBox?) {
        self.selected = selected
        words = paragraph[selected.range]
        self.outerBox = outerBox
        // An explicit register can have negative dimensions. Recovering
        // them from ink extents would synthesize extra interline glue.
        if let outerBox {
            height = outerBox.height
            depth = outerBox.depth
        } else {
            height = words.lazy.map(\.height).max() ?? 0
            depth = words.lazy.map(\.depth).max() ?? 0
        }
    }

    var source: SourcePoint? { words.lazy.compactMap { $0.fragments.first?.source }.first }

    /// Resolve the page margin only once the correct page is known. The
    /// captured words inside a vbox are local to the unshifted line. Their
    /// parent applies the indent later, but the reported width includes it.
    struct HorizontalPosition {
        let measure: LineMeasure
        let lineOrigin: Int64
        let paintOrigin: Int64
        private let left: Int64
        private let storedIndent: Int64

        init(_ line: ParagraphLineBox, left: Int64, defaultWidth: Int64, packing: Bool) {
            self.left = left
            measure = line.selected.measure ?? LineMeasure(indentSP: 0, widthSP: defaultWidth)
            storedIndent = packing ? measure.indentSP : 0
            lineOrigin = left + measure.indentSP
            paintOrigin = lineOrigin - storedIndent + (line.outerBox?.horizontalShift ?? 0)
        }

        func width(endingAt x: Int64) -> Int64 { x + storedIndent - left }
        func excess(width: Int64) -> Int64 { width - measure.indentSP - measure.widthSP }
    }

    /// The page builder records a nil contribution for visible running
    /// rules. Other outer material can be painted without a stored box.
    func widthContribution(measure: LineMeasure, paintedOuterWidth: Int64?, storedShift: Int64) -> Int64? {
        if let outerBox {
            if outerBox.hasRunningRuleWidth, height + depth > 0 { return nil }
            return outerBox.width + outerBox.horizontalShift + storedShift
        }
        return paintedOuterWidth ?? (measure.indentSP + measure.widthSP)
    }
}
