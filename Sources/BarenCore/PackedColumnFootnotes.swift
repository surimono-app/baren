/// The stock output routine unboxes footins. Its separator, position
/// and glue setting belong to one selected column.
struct PackedColumnFootnotes {
    private(set) var separator: FootnoteSeparator
    let top: Int64
    let adjustment: Adjustment?

    init?(separator: FootnoteSeparator?, packing: ColumnPacking, origin: Int64) throws {
        guard let separator else { return nil }
        guard let start = packing.footnoteStart else { throw BarenError("Missing footnote packing position") }
        self.separator = separator
        let initial = packing.set.offset(start.flex)
        top = origin + start.height + initial
        adjustment = packing.delta == 0 ? nil : Adjustment(set: packing.set, prefix: start.flex, initial: initial)
    }

    /// Walk the insertions once in order, starting with the preceding
    /// glue. Each insertion is rendered at its natural height. Its first
    /// fragment also needs the shift from all earlier insertions.
    struct Adjustment {
        let set: PageGlueSet
        var prefix: PageFlex
        let initial: Int64

        mutating func offsets(in nodes: [PackedVerticalNode], starts: [Int: Int]?) throws -> [Int: Int64] {
            var offsets: [Int: Int64] = [:]
            var previous: Int64 = 0
            for (i, node) in nodes.enumerated() {
                let current = set.offset(prefix) - initial
                if case .glue(let glue, let leader) = node {
                    try prefix.add(glue)
                    if leader != nil, set.offset(prefix) - initial != current {
                        throw BarenError("A leader in adjusted insertion glue requires retiling")
                    }
                }
                guard current != previous, let start = starts?[i] else { continue }
                offsets[start] = current
                previous = current
            }
            return offsets
        }
    }

    mutating func resolveWidth(_ width: Int64) {
        separator.resolveWidth(width)
    }

    func place(_ notes: [ColumnFootnote], in page: inout BarenPage, x: Int64, writes: inout [Int]) {
        // LaTeX ends the color group only after unboxing the insertion.
        // A rule-free separator still resets the ink for every note.
        if let color = separator.ruleColor {
            // The scope must survive until shipout, including on a page
            // that inherits its ink. As with anchor carriers, it need not
            // publish an order on an otherwise implicit page.
            page.trackPaintOrder(forAnchorsOnly: color == .push(0))
            page.paintOrder?.append(color.columnPaintStep)
        }
        page.appendContents(of: separator.page, x: x, y: top)
        var y = top + separator.height
        for note in notes {
            y += note.leadingGap + note.height
            writes.append(contentsOf: note.writes)
            page.appendContents(of: note.page, x: x, y: y)
            y += note.depth
        }
        if separator.ruleColor != nil { page.paintOrder?.append(DVIColorSpecial.pop.paintStep) }
    }
}
