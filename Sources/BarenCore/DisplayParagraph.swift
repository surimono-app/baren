import BarenParagraph

/// The paragraph is broken before the display body is read. Keep that
/// line's measure and width even if an output routine moves the display.
struct DisplayParagraph {
    let horizontal: Bool
    let width: Int64?
    let line: LineMeasure
    let textQuad: Int64
    var assignedLines: Int?

    func spacing(for row: DisplayMathRow, skips: DisplaySkips, displayIndent: Int64,
                 paragraphIndent: Int64, bracketWidth: Int64?) -> DisplaySpacing {
        // TeX uses -max_dimen for a horizontal list with no visible material.
        let entry: DisplaySpacing.Entry
        if width != nil { entry = .afterLine }
        else if horizontal { entry = .emptyList }
        else if bracketWidth != nil { entry = .bracket }
        else { entry = .indent }
        let precedingWidth = width ?? (bracketWidth ?? 0) + paragraphIndent
        let short = !row.leftNumber &&
            (entry == .emptyList || displayIndent + row.formulaOffset > precedingWidth + 2 * textQuad)
        let before = short ? skips.aboveShort : skips.above
        let after = short ? skips.belowShort : skips.below
        return DisplaySpacing(entry: entry,
                              above: row.leadingNumber == nil ? before ?? TeXGlue() : nil,
                              below: row.trailingNumber == nil ? after ?? TeXGlue() : nil)
    }
}

/// Vertical space around the first and last boxes of a displayed equation.
/// A separate number replaces the skip on that side. A zero skip is still
/// glue and must remain visible to the output routine.
struct DisplaySpacing {
    enum Entry { case afterLine, emptyList, indent, bracket }
    let entry: Entry
    let above: TeXGlue?
    let below: TeXGlue?

    func baseline(height: Int64, firstBaseline: Int64, position: ColumnBodyPosition,
                  interline: InterlineSpacing) -> Int64 {
        let skip = above?.widthSP ?? 0
        switch entry {
        case .afterLine, .emptyList:
            // A pre-display break can leave the formula at the top of a page.
            guard let previous = position.previousLine else { return firstBaseline }
            let pending = entry == .emptyList ? previous.paragraphSkip : 0
            return previous.baseline + pending + skip
                + interline.distance(previousDepth: previous.depth, height: height)
        case .indent, .bracket:
            // An implicit paragraph consumes a line even with zero indent.
            // The kernel's vertical-mode \[ suppresses the first interline glue.
            var emptyBaseline = position.y
            if let previous = position.previousLine {
                let distance = entry == .bracket ? previous.depth
                    : interline.distance(previousDepth: previous.depth, height: 0)
                emptyBaseline = previous.baseline + previous.paragraphSkip + distance
            }
            return emptyBaseline + skip + interline.distance(previousDepth: 0, height: height)
        }
    }
}
