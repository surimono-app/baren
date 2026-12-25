// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
import BarenParagraph

// A tabular aligns one restricted horizontal list per cell. The column width
// is shared by all rows, so their contents must be packed after the last row.
package struct TextTabularFormat: Sendable {
    let alignment: MathArrayFormat
    let axis: Int64
}

struct TextTableCell {
    var fragments: [Fragment]
    let width, height, depth: Int64
    var leadingSkipSP: Int64 = 0
}

struct TextTableRow {
    let cells: [TextTableCell]
    let height, depth: Int64
    let after: Int64?
}

package enum TabularInterrowNode: Sendable {
    case rule(width: Int64?, height: Int64, depth: Int64, at: SourcePoint)
    case space(Int64)

    var height: Int64 {
        if case .rule(_, let height, _, _) = self { return height }
        return 0
    }

    var depth: Int64 {
        if case .rule(_, _, let depth, _) = self { return depth }
        return 0
    }

    var extent: Int64 {
        if case .space(let amount) = self { return amount }
        return height + depth
    }
}

struct TextTabular {
    let format: TextTabularFormat
    let source: SourcePoint
    var cells: [TextTableCell] = []
    var rows: [TextTableRow] = []
    private var interrow: [Int: [TabularInterrowNode]] = [:]
    var totalFragments = 0
    var widths: [Int64]

    init(_ format: TextTabularFormat, at source: SourcePoint) {
        self.format = format
        self.source = source
        widths = Array(repeating: 0, count: format.alignment.columns.count)
    }

    mutating func addCell(_ cell: TextTableCell) throws {
        guard cells.count < widths.count else {
            throw EngineDiagnostic(point: source, reason: "Extra alignment tab in tabular")
        }
        totalFragments += cell.fragments.count + 4
        guard totalFragments <= 1_000_000 else {
            throw EngineDiagnostic(point: source, reason: "Tabular material limit exceeded")
        }
        widths[cells.count] = max(widths[cells.count], cell.width)
        cells.append(cell)
    }

    mutating func finishRow(extra: Int64?) throws {
        guard rows.count < 4096 else { throw EngineDiagnostic(point: source, reason: "Tabular row limit exceeded") }
        let addition = extra ?? 0
        let strut = format.alignment
        rows.append(TextTableRow(cells: cells, height: max(strut.strutHeight, cells.map(\.height).max() ?? 0),
                                 depth: max(strut.strutDepth + max(0, addition), cells.map(\.depth).max() ?? 0),
                                 after: extra.flatMap { $0 <= 0 ? $0 : nil }))
        cells.removeAll(keepingCapacity: true)
    }

    mutating func insertBetweenRows(_ nodes: [TabularInterrowNode]) throws {
        totalFragments += nodes.count * 2
        guard totalFragments <= 1_000_000 else {
            throw EngineDiagnostic(point: source, reason: "Tabular material limit exceeded")
        }
        interrow[rows.count, default: []].append(contentsOf: nodes)
    }

    func pack(size: Int64) throws -> TextTableCell {
        guard !rows.isEmpty || !interrow.isEmpty else {
            // An empty vcenter still has its reference point on the math axis.
            let height = format.alignment.verticalAlignment == "c" ? format.axis : 0
            return TextTableCell(fragments: [], width: 0, height: height, depth: -height)
        }
        let shape = format.alignment
        let usedColumns = rows.map { $0.cells.count }.max() ?? 0
        let rulePaints = rows.reduce(0) { count, row in
            count + shape.boundaries.prefix(row.cells.count + 1).reduce(0) { $0 + $1.rules.count }
        }
        guard rulePaints <= 32768 else {
            throw EngineDiagnostic(point: source, reason: "Tabular exceeds 32768 painted rules")
        }
        var origins: [Int64] = [], width = shape.boundaries[0].width
        for column in 0..<usedColumns {
            origins.append(width)
            let boundary = shape.boundaries[column + 1]
            width += widths[column] + (column + 1 < usedColumns ? boundary.width : (boundary.breakAt ?? boundary.width))
        }
        if rows.isEmpty { width = 0 }
        let rowWidth = width
        var extent = rows.reduce(Int64(0)) { $0 + $1.height + $1.depth + ($1.after ?? 0) }
        for nodes in interrow.values {
            for node in nodes {
                extent += node.extent
                if case .rule(let explicitWidth?, _, _, _) = node { width = max(width, explicitWidth) }
            }
        }
        let anchor: Int64
        switch shape.verticalAlignment {
        case "t": anchor = interrow[0]?.first?.height ?? rows.first?.height ?? 0
        case "b":
            let trailingDepth = interrow[rows.count]?.last?.depth ?? (rows.last?.after != nil ? 0 : rows.last?.depth ?? 0)
            anchor = extent - trailingDepth
        default: anchor = (extent + 1) / 2 + format.axis
        }
        guard [width, extent, anchor, extent - anchor].allSatisfy({ abs($0) <= 1_073_741_823 }) else {
            throw EngineDiagnostic(point: source, reason: "Tabular exceeds the TeX dimension range")
        }
        var fragments: [Fragment] = []
        func gap(_ amount: Int64) -> Fragment {
            Fragment(text: "", source: source, link: nil, size: size, width: amount)
        }
        let fil = TeXGlue(stretch: .init(amountSP: 65536, order: 1))
        var top: Int64 = 0, cursor: Int64 = 0
        for index in 0...rows.count {
            for node in interrow[index] ?? [] {
                if case let .rule(explicitWidth, height, depth, point) = node {
                    let ruleWidth = explicitWidth ?? rowWidth
                    if ruleWidth > 0 && height + depth > 0 {
                        fragments.append(gap(-cursor))
                        var rule = Fragment(text: "", source: point, link: nil, size: size, width: ruleWidth)
                        rule.verticalRule = (height, depth)
                        rule.resolveRule(height: height, depth: depth)
                        rule.shiftedBaselineSP = top + height - anchor
                        fragments.append(rule)
                        cursor = ruleWidth
                    }
                }
                top += node.extent
            }
            guard index < rows.count else { break }
            let row = rows[index]
            let shift = top + row.height - anchor
            func paintRules(_ boundary: Int, at x: Int64) {
                guard shape.ruleWidth > 0, row.height + row.depth > 0 else { return }
                for offset in shape.boundaries[boundary].rules {
                    let start = x + offset
                    fragments.append(gap(start - cursor))
                    var rule = Fragment(text: "", source: source, link: nil, size: size, width: shape.ruleWidth)
                    rule.verticalRule = (row.height, row.depth)
                    rule.resolveRule(height: row.height, depth: row.depth)
                    rule.shiftedBaselineSP = shift
                    fragments.append(rule)
                    cursor = start + shape.ruleWidth
                }
            }
            paintRules(0, at: 0)
            for (index, cell) in row.cells.enumerated() {
                let column = shape.columns[index]
                var elasticity = LineElasticity()
                if column != "l" { elasticity.add(fil) }
                for fragment in cell.fragments { fragment.addElasticity(to: &elasticity) }
                if column != "r" { elasticity.add(fil) }
                var adjustment = LineGlueAdjustment(shortfallSP: widths[index] - cell.width, elasticity: elasticity)
                let left = column == "l" ? 0 : try adjustment.width(of: fil)
                let start = origins[index] + cell.leadingSkipSP + left
                fragments.append(gap(start - cursor))
                cursor = start
                for var fragment in cell.fragments {
                    if let glue = fragment.flexGlue {
                        if fragment.automaticJapaneseGlue {
                            var single = LineGlueAdjustment(shortfallSP: widths[index] - cell.width, elasticity: elasticity)
                            fragment.width = try single.width(of: glue)
                        } else { fragment.width = try adjustment.width(of: glue) }
                        fragment.flexGlue = nil
                    }
                    fragment.resolveRule(height: row.height, depth: row.depth)
                    try fragment.packInlineMath(using: &adjustment)
                    fragment.shiftedBaselineSP += shift
                    cursor += fragment.width
                    fragments.append(fragment)
                }
                paintRules(index + 1, at: origins[index] + widths[index])
            }
            top += row.height + row.depth + (row.after ?? 0)
        }
        fragments.append(gap(width - cursor))
        return TextTableCell(fragments: fragments, width: width, height: anchor, depth: extent - anchor)
    }
}
