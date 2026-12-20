import BarenParagraph

/// The two halves keep the same physical page, paint order and pending
/// writes. A split never re-executes the paragraph or a figure's contents.
struct BalancedColumnPlacement {
    let split: BalancedColumnSplit
    let splitMarks: [TeXPageMark]
    private var paint = ColumnPaintPlan()

    init(frame: TwoColumnPageFrame, settings: ColumnBalanceSettings, nodes: [NativeColumnNode],
         boxes: [PageBox], point: PageBreakPoint, ragged: Bool) throws {
        guard case .newPage(let skip)? = point.fill, point.outputPenalty == -10_000,
              !boxes.isEmpty, point.cut.boxes == boxes.count, point.cut.nativeNodes == nodes.count else {
            throw BarenError("Balancing requires one complete column with a forced final break")
        }
        var items = try nodes.map(ColumnPaintPlan.item)
        // Requeueing box 255 discards the original topskip. Resolve its
        // replacement at the second output, after any late assignment.
        guard let first = items.firstIndex(where: { if case .box = $0 { return true }; return false }),
              first > 0, case .glue = items[first - 1] else {
            throw BarenError("Missing topskip in balanced column")
        }
        items[first - 1] = .glue(settings.topSkip.adjustedForFirstBox(height: boxes[0].height))
        if let skip { items.append(.glue(TeXGlue(widthSP: skip))) }
        items.append(.glue(TeXGlue(stretch: .init(amountSP: 65_536, order: 1))))
        // Each @makecol appends a depth cancellation and @textbottom.
        for _ in 0..<2 {
            items.append(.glue(TeXGlue()))
            if ragged { items.append(.glue(TeXGlue(stretch: .init(amountSP: 7, order: 1)))) }
        }
        let chosen = try BalancedColumnSplit.select(items, settings: settings)
        split = chosen
        splitMarks = nodes.prefix(chosen.cut).compactMap {
            if case .mark(.pageMark(.tex(let mark)), _) = $0 { return mark }
            return nil
        }
        for right in [false, true] {
            let x = right ? frame.columnOffset : 0
            for position in try chosen.positions(items, right: right) {
                let i = position.node
                let y = frame.originY + position.y
                try paint.place(items[i], at: i, in: nodes, boxes: boxes, x: x, y: y, right: right)
            }
        }
        try paint.validate(boxes)
    }

    func apply(to page: inout BarenPage, boxes: [PageBox], cut: PageCut, frame: TwoColumnPageFrame) {
        paint.apply(to: &page, boxes: boxes, cut: cut, frame: frame, ruleHeight: split.height)
    }
}
