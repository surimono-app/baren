// The final pair uses the original vertical list twice. The first output
// unboxes it and returns the same forced penalty. The second splits the
// list, adding a fresh topskip only to the surviving right-hand boxes.
// See Notices/Balanced-columns.md for the supported TeX protocol.
import BarenParagraph

struct ColumnBalanceSettings: Sendable {
    let goal: Int64
    let topSkip: TeXGlue
    let baseline: Int64
    let splitMaxDepth: Int64
}

struct BalancedColumnSplit {
    typealias Item = VerticalBreak.Item
    let dimensions: StandardOutputDimensions
    let height: Int64
    let advanced: Bool
    let cut: Int
    let rightStart: Int
    let rightSkip: TeXGlue

    // The final newpage fill and @makecol's trailing skip leave depth
    // zero. Measure only the list that survives prune_page_top. Marks and
    // writes before its first box remain at the top of the right column.
    static func select(_ items: [Item], settings: ColumnBalanceSettings) throws -> Self {
        var total: Int64 = 0, shrink: Int64 = 0
        for item in items {
            switch item {
            case let .box(up, down): total += up + down
            case .glue(let skip):
                total += skip.widthSP
                shrink += skip.shrink.amountSP
            case .kern(let amount): total += amount
            case .penalty, .mark, .previousDepth: break
            }
        }
        let limit: Int64 = 1_073_741_823
        let raised = total + settings.topSkip.widthSP
        let adjusted = raised - settings.baseline
        guard abs(total) <= limit, abs(raised) <= limit, abs(adjusted) <= limit else {
            throw BarenError("Balanced column height exceeds the TeX dimension range")
        }
        var target = adjusted / 2
        // A 1pt loop over a pathological list must not escape the work
        // limit. Each trial can scan the complete list, even on a tie.
        var remaining = 8_000_000
        while target <= limit {
            remaining -= items.count + 1
            guard remaining >= 0 else { throw BarenError("Balanced column split work limit exceeded") }
            let choice = try VerticalBreak.select(items: items, target: target, maxDepth: settings.splitMaxDepth)
            var rest = total - choice.heightAndDepth
            var start = items.endIndex
            var skip = TeXGlue()
            prune: for i in choice.cut..<items.count {
                switch items[i] {
                case .glue(let value): rest -= value.widthSP
                case .kern(let width): rest -= width
                case .penalty, .mark, .previousDepth: continue
                case .box(let up, _):
                    start = i
                    skip = settings.topSkip.adjustedForFirstBox(height: up)
                    rest += skip.widthSP
                    break prune
                }
            }
            if rest <= target {
                let dimensions = StandardOutputDimensions(goal: settings.goal, total: total, shrink: shrink)
                return Self(dimensions: dimensions, height: target, advanced: target != adjusted / 2,
                            cut: choice.cut, rightStart: start, rightSkip: skip)
            }
            target += 65_536
        }
        throw BarenError("Balanced column target exceeds the TeX dimension range")
    }

    struct Placement {
        let node: Int
        let y: Int64
    }

    // Repack both sides with a final vfil. The split measurement held
    // back the last depth, but that depth now precedes the added glue.
    func positions(_ items: [Item], right: Bool) throws -> [Placement] {
        let range = right ? cut..<items.count : 0..<cut
        var prefixes: [(Int, ColumnSpan)] = []
        var span = ColumnSpan()
        for i in range {
            if right && i < rightStart {
                if case .mark = items[i] { prefixes.append((i, span)) }
                continue
            }
            if right && i == rightStart { span = try ColumnSpan(rightSkip) }
            switch items[i] {
            case let .box(up, down):
                span.height += up
                prefixes.append((i, span))
                span.height += down
            case .mark: prefixes.append((i, span))
            case .glue(let skip): span = try span + ColumnSpan(skip)
            case .kern(let width): span.height += width
            case .penalty, .previousDepth: break
            }
        }
        span.flex.fil += 65_536
        let set = PageGlueSet(delta: height - span.height, flex: span.flex)
        return prefixes.map { Placement(node: $0.0, y: $0.1.position(from: 0, using: set)) }
    }
}
