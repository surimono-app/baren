import BarenParagraph

/// The natural height and glue preceding a location in the packed column.
/// Accumulate first and round only at the actual paint or insertion position.
struct ColumnSpan {
    var height: Int64
    var flex: PageFlex

    init(height: Int64 = 0, flex: PageFlex = PageFlex()) {
        self.height = height
        self.flex = flex
    }

    init(_ glue: TeXGlue) throws {
        self.init(height: glue.widthSP)
        try flex.add(glue)
    }

    init(_ floats: FloatListMetrics) {
        self.init(height: floats.height, flex: floats.flex)
    }

    static func + (lhs: Self, rhs: Self) -> Self {
        Self(height: lhs.height + rhs.height, flex: lhs.flex + rhs.flex)
    }

    func position(from origin: Int64, using set: PageGlueSet) throws -> Int64 {
        try origin + height + set.offset(flex)
    }
}

/// One glue setting for text, margin floats and unboxed footnotes. The
/// caller measures the live lists again after any output callbacks.
struct ColumnPacking {
    struct Footnotes {
        let skip: ColumnSpan
        let content: ColumnSpan

        init(skip: TeXGlue, totalHeight: Int64, notes: [ColumnFootnote]) throws {
            self.skip = try ColumnSpan(skip)
            var flex = PageFlex()
            for note in notes { try note.addUnboxedGlue(to: &flex) }
            content = ColumnSpan(height: totalHeight - skip.widthSP, flex: flex)
        }
    }

    let top: ColumnSpan
    // The body moves by top.height here and by the top floats' natural
    // height at assembly. Their combined elasticity applies immediately.
    let beforeBody: PageFlex
    let beforeBottomFloats: ColumnSpan
    let footnoteStart: ColumnSpan?
    let delta: Int64
    let set: PageGlueSet

    init(goal: Int64, top: ColumnSpan, above: ColumnSpan, body: ColumnSpan, below: ColumnSpan,
         notes: Footnotes?, raggedBottom: Bool, japanese: Bool) {
        self.top = top
        var total = self.top + above
        beforeBody = total.flex
        total = total + body
        // LaTeX's ragged bottom is 0pt plus .0001fil (7 scaled units).
        let tail = ColumnSpan(flex: PageFlex(fil: raggedBottom ? 7 : 0))
        var bottomStart = total
        if japanese {
            // pLaTeX combines both float lists and appends @textbottom
            // before unboxing footins.
            total = total + below + tail
        }
        if let notes {
            total = total + notes.skip
            var start = total
            // In the ordinary LaTeX order the caller attaches the notes to
            // the body before the entire pair moves below the top floats.
            // The glue above the body still participates in the setting.
            if !japanese { start.height -= above.height }
            footnoteStart = start
            total = total + notes.content
        } else {
            footnoteStart = nil
        }
        if !japanese {
            bottomStart = total
            total = total + below + tail
        }
        beforeBottomFloats = bottomStart
        delta = goal - total.height
        set = PageGlueSet(delta: delta, flex: total.flex)
    }

    var bodyAdjustment: ColumnGlueAdjustment? {
        guard delta != 0 || top.height != 0 else { return nil }
        return ColumnGlueAdjustment(top: top.height, beforeBody: beforeBody, set: set)
    }
}
