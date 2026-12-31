// Flushend-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/Column-strips.md for original sources, changes, and maintenance.

import BarenParagraph

/// Match the final pair installed by flushend. The left box may already
/// have been packed by the ordinary output routine before \enddocument.
struct FlushColumnPlacement {
    private typealias Item = VerticalBreak.Item
    private struct Origin {
        let second: Bool
        let index: Int
    }

    private struct List {
        var items: [Item] = []
        var sources: [Origin?] = []

        mutating func append(_ item: Item, from origin: Origin? = nil) {
            items.append(item)
            sources.append(origin)
        }

        mutating func unskip() {
            for _ in 0..<3 {
                if case .glue? = items.last { items.removeLast(); sources.removeLast() }
                if case .kern? = items.last { items.removeLast(); sources.removeLast() }
                if case .penalty? = items.last { items.removeLast(); sources.removeLast() }
            }
        }

        /// Both \@makecol and a forced \newpage contribute trailing
        /// skips. Their order matters to the three tail-removal passes.
        mutating func add(_ column: FlushColumnSource, second: Bool, strut: Int64) throws -> Int64 {
            var pruning = second
            for (i, node) in column.nodes.enumerated() {
                if case .mark(.footnote, _) = node {
                    throw BarenError("Footnotes in the final column pair are unsupported")
                }
                let item = try ColumnPaintPlan.item(node)
                if pruning {
                    if node.discardableAtPageTop { continue }
                    if case .box = item {
                        append(.glue(TeXGlue()))
                        pruning = false
                    }
                }
                append(item, from: Origin(second: second, index: i))
            }
            if case .newPage(let skip)? = column.point.fill {
                if let skip { append(.glue(TeXGlue(widthSP: skip))) }
                append(.glue(TeXGlue(stretch: .init(amountSP: 65_536, order: 1))))
            }
            append(.glue(TeXGlue()))
            if column.ragged { append(.glue(TeXGlue(stretch: .init(amountSP: 7, order: 1)))) }
            unskip()
            if case .box(_, let depth)? = items.last {
                if depth > 0 && depth <= strut {
                    append(.glue(TeXGlue(widthSP: -depth)))
                    return depth
                }
            } else {
                unskip()
            }
            return 0
        }
    }

    static func apply(first: inout HeldPageColumn, second: inout BarenPage, right: FlushColumnSource?,
                      frame: TwoColumnPageFrame, settings: FlushColumnSettings) throws {
        guard let left = first.flushSource, left.height == frame.columnHeight,
              right == nil || right?.height == left.height else {
            throw BarenError("Missing original material for final column balancing")
        }
        var list = List()
        let depth = try list.add(left, second: false, strut: settings.strutDepth)
        if let right {
            // Two zero-height rules keep legal breakpoints at the join.
            list.append(.box(height: 0, depth: 0))
            list.append(.glue(TeXGlue()))
            list.append(.box(height: 0, depth: 0))
            list.append(.penalty(0))
            if depth > 0 { list.append(.glue(TeXGlue(widthSP: depth))) }
            list.append(.glue(TeXGlue(widthSP: left.discarded)))
            _ = try list.add(right, second: true, strut: settings.strutDepth)
        }
        let split = try FlushColumnSplit.select(list.items, goal: frame.columnHeight, settings: settings)
        var a = ColumnPaintPlan(), b = ColumnPaintPlan()
        var crossed = false
        try split.positions(list.items) { i, toRight, y in
            guard let origin = list.sources[i] else { return }
            let x = toRight ? frame.columnOffset : 0
            if origin.second {
                guard let right else { throw BarenError("Missing final column partner") }
                try b.place(list.items[i], at: origin.index, in: right.nodes, boxes: right.boxes,
                            x: x - frame.columnOffset, y: frame.originY + y, right: toRight)
            } else {
                if toRight, case .box = list.items[i] { crossed = true }
                try a.place(list.items[i], at: origin.index, in: left.nodes, boxes: left.boxes,
                            x: x, y: frame.originY + y, right: toRight)
            }
        }
        try a.validate(left.boxes)
        if let right { try b.validate(right.boxes) }
        // The package restores the original height of both boxes before
        // the running separator rule is packed, even on a short page.
        let ruleOnLeft = crossed || right == nil
        a.apply(to: &first.page, boxes: left.boxes, cut: left.point.cut, frame: frame,
                ruleHeight: ruleOnLeft ? frame.columnHeight : 0)
        if let right {
            b.apply(to: &second, boxes: right.boxes, cut: right.point.cut, frame: frame,
                    ruleHeight: ruleOnLeft ? 0 : frame.columnHeight, ruleOffset: -frame.columnOffset)
        }
    }
}
