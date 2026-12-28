import BarenParagraph

// A column can produce zero, one or several physical sheets. Count the
// pages that remain after removing any provisional paint. Logical page
// numbers and two-column breaks do not affect this limit.
enum PhysicalPageLimit {
    static func allows(_ additional: Int = 1, after existing: Int) -> Bool {
        existing >= 0 && additional >= 0 && additional <= 4_096 - existing
    }

    static func check(_ additional: Int = 1, after existing: Int) throws {
        guard allows(additional, after: existing) else { throw BarenError("Page limit exceeded") }
    }
}

extension BarenPage {
    /// Translate the assembled body as one object. Driver whatsits, images
    /// and positions are still represented by rules at this stage. Paint
    /// order and the relative coordinates of each box stay unchanged.
    mutating func moveColumnMaterial(byX dx: Int64) {
        guard dx != 0 else { return }
        for i in runs.indices { runs[i] = runs[i].offset(byX: dx, y: 0) }
        for i in rules.indices { rules[i] = rules[i].offset(byX: dx, y: 0) }
        for i in anchors.indices { anchors[i] = anchors[i].offset(byX: dx, y: 0) }
    }
}

/// Operations waiting for a complete page, before running heads and
/// footers contribute their own material.
struct PageOutputMaterial {
    var writes: [Int]
    var marks: [ColumnMark]
    var outputMarks: TeXMarkSnapshot
    var balancedDimensions: StandardOutputDimensions?

    // LaTeX's @outputdblcol temporarily restores the first column's top
    // and first class-zero marks for @outputpage. An empty splitfirstmark
    // suppresses this, even if a later mark in that column has text.
    var headMarks: PageHeadMarks? {
        for item in marks {
            guard case .tex(let mark) = item, mark.number == 0 else { continue }
            return mark.tokens.isEmpty ? nil : PageHeadMarks(top: outputMarks.top[0], first: mark.tokens)
        }
        return nil
    }
}

struct PageHeadMarks {
    let top: [TeXToken]?
    let first: [TeXToken]

    func restore(in snapshot: inout TeXMarkSnapshot) {
        if snapshot.primitiveZero == nil {
            snapshot.primitiveZero = (snapshot.top[0] ?? [], snapshot.first[0] ?? [])
        }
        snapshot.top[0] = top
        snapshot.first[0] = first
    }
}

/// The left column and the mark snapshot from its own output group must
/// outlive the column builder's reset together.
struct HeldPageColumn {
    var page: BarenPage
    let material: PageOutputMaterial
    let hasFloatingMaterial: Bool
    var flushSource: FlushColumnSource?

    /// Use the second column's snapshot as the base. Only the copy used
    /// for shipout changes, never the live marks in the page builder.
    mutating func complete(with second: inout BarenPage, output: inout PageOutputMaterial,
                           frame: TwoColumnPageFrame, top: FullWidthPageTop?, includeRule: Bool = true) {
        material.headMarks?.restore(in: &output.outputMarks)
        if includeRule {
            frame.insertRule(in: &page, x: frame.ruleX, height: frame.columnHeight)
        }
        page.appendContents(of: second, x: frame.columnOffset, y: 0)
        output.writes = material.writes + output.writes
        output.marks = material.marks + output.marks
        second = page
        top?.prepend(to: &second, output: &output, frame: frame)
    }
}

struct TwoColumnPageFrame {
    let paperWidth, paperHeight: Int64
    let left, originY: Int64
    let textWidth, columnWidth, columnHeight, ruleWidth: Int64
    var ruleColor: DVIColorSpecial?

    // The surrounding columns may share an open color stack. Scope the
    // driver's reset to the rule and restore the ink before painting right.
    func insertRule(in page: inout BarenPage, x: Int64, height: Int64, at index: Int? = nil) {
        let position = index ?? page.paintCount
        guard ruleWidth > 0, height > 0 else {
            // A raw PostScript color can change physical ink without changing
            // the logical stack. Even a zero-width divider restores that stack.
            if let ruleColor {
                page.paintOrder?.insert(contentsOf: [ruleColor.columnPaintStep, DVIColorSpecial.pop.paintStep], at: position)
            }
            return
        }
        page.trackPaintOrder()
        let step = PaintStep(kind: "rule", index: page.rules.count)
        if let ruleColor {
            page.paintOrder?.insert(contentsOf: [ruleColor.columnPaintStep, step, DVIColorSpecial.pop.paintStep], at: position)
        } else {
            page.paintOrder?.insert(step, at: position)
        }
        page.rules.append(PageRule(xSP: x, ySP: originY, widthSP: ruleWidth, heightSP: height))
    }

    private var gap: Int64 { textWidth - 2 * columnWidth }
    var ruleX: Int64 { left + columnWidth + max(0, gap - ruleWidth + 1) / 2 }
    var columnOffset: Int64 { columnWidth + max(gap, ruleWidth) }
}

/// A chapter heading or the full-width floats above a pair of columns.
/// The final body displacement includes the glue adjustment.
struct FullWidthPageTop {
    let page: BarenPage
    let height: Int64
    let writes: [Int]
    let marks: [ColumnMark]

    func prepend(to body: inout BarenPage, output: inout PageOutputMaterial, frame: TwoColumnPageFrame) {
        var combined = BarenPage(widthSP: frame.paperWidth, heightSP: frame.paperHeight)
        combined.appendContents(of: page, x: frame.left, y: frame.originY)
        combined.appendContents(of: body, x: 0, y: height)
        body = combined
        output.writes = writes + output.writes
        output.marks = marks + output.marks
    }

    static func spanning(_ boxes: [TypesetFloat], reserve: Int64, glues: [Int: TeXGlue],
                         frame: TwoColumnPageFrame) throws -> Self {
        var result = BarenPage(widthSP: frame.paperWidth, heightSP: frame.paperHeight)
        var gaps: [TeXGlue] = []
        var flex = PageFlex()
        var natural: Int64 = 0
        for (i, box) in boxes.enumerated() {
            let gap = i == boxes.count - 1 ? (glues[42] ?? box.placement.textSep)
                                           : (glues[41] ?? box.placement.floatSep)
            gaps.append(gap)
            try flex.add(gap)
            natural += box.height + 1 + gap.widthSP
        }
        // Each full-width float carries a 1sp identifying depth. It does
        // not reduce the reserved column height, but participates when the
        // kernel packs the combined page and adjusts the inter-float glue.
        let adjustment = PageGlueSet(delta: reserve - natural, flex: flex)
        var y: Int64 = 0
        var prefix = PageFlex()
        for (i, box) in boxes.enumerated() {
            result.appendContents(of: box.material, x: 0, y: y + adjustment.offset(prefix))
            y += box.height + 1 + gaps[i].widthSP
            try prefix.add(gaps[i])
        }
        return Self(page: result, height: y + adjustment.offset(prefix),
                    writes: boxes.flatMap(\.writes), marks: [])
    }
}
