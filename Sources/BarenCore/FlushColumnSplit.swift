// Flushend-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/Column-strips.md for original sources, changes, and maintenance.

import BarenParagraph

/// The two output boxes can have different glue settings. Rebuild their
/// natural vertical list, preserving a way back to each source node.
struct FlushColumnSettings: Sendable {
    let topSkip: TeXGlue
    let splitMaxDepth, strutDepth: Int64
}

/// The natural nodes of a held column. The final balancing of flushend and
/// a strip that begins in the second column both take the pair apart again.
struct FlushColumnSource {
    var boxes: [PageBox]
    let nodes: [NativeColumnNode]
    let point: PageBreakPoint
    var discarded: Int64
    let awaitsFirstBox: Bool
    let ragged, full: Bool
    let height, maximumDepth: Int64

    init?(boxes: [PageBox], nodes: [NativeColumnNode], point: PageBreakPoint,
          ragged: Bool, height: Int64, maximumDepth: Int64, packing: ColumnPacking) {
        let cut = point.cut
        guard cut.boxes > 0, cut.boxes <= boxes.count, cut.nativeNodes <= nodes.count else { return nil }
        self.boxes = Array(boxes.prefix(cut.boxes))
        // The package leaves an already full right column intact.
        self.full = packing.beforeBottomFloats.height >= height
        if let adjustment = packing.bodyAdjustment {
            for i in self.boxes.indices {
                self.boxes[i].baseline += adjustment.movement(at: boxes[i].cumulativeFlex)
            }
        }
        self.nodes = Array(nodes.prefix(cut.nativeNodes))
        self.point = point
        self.ragged = ragged
        self.height = height
        self.maximumDepth = maximumDepth
        // Marks and writes survive in the next column but do not end
        // page-top pruning. Only the width of discarded spacing is used.
        var width: Int64 = 0
        prune: for node in nodes.dropFirst(cut.nativeNodes) {
            switch node {
            case .penalty, .mark, .emptyWrite: continue
            case .glue(let skip, nil): width += skip.widthSP
            case .kern(let k): width += k
            default: break prune
            }
        }
        self.discarded = width
        // Sometimes the trigger was a penalty or a kern. In that
        // case the next baseline glue hasn't even been built yet.
        self.awaitsFirstBox = boxes.count == cut.boxes
    }
}

struct FlushColumnSplit {
    typealias Item = VerticalBreak.Item
    private struct Side {
        var span = ColumnSpan()
        var depth: Int64 = 0
        var height: Int64 { span.height - depth }

        mutating func add(_ item: Item) throws {
            switch item {
            case .box(let up, let down): span.height += up + down; depth = down
            case .glue(let glue): span = try span + ColumnSpan(glue); depth = 0
            case .kern(let width): span.height += width; depth = 0
            case .penalty, .mark, .previousDepth: break
            }
        }

        func fits(_ target: Int64) -> Bool {
            let delta = target - height
            if delta > 0 && span.flex.infinite { return true }
            if delta < 0 && -delta > span.flex.shrink { return false }
            return PageBreakCost.badness(abs(delta), available: delta < 0 ? span.flex.shrink : span.flex.stretch) < 101
        }
    }

    let cut: Int
    let height: Int64
    private let rightStart: Int
    private let rightSkip: TeXGlue
    private let leftSet, rightSet: PageGlueSet

    /// sttools flushend 4.0, normal columns without margin floats or
    /// insertions. Its first trial uses half the height (not depth).
    /// A short left column can trigger a new split one point higher.
    static func select(_ items: [Item], goal: Int64, settings: FlushColumnSettings) throws -> Self {
        var natural = Side()
        for item in items { try natural.add(item) }
        guard goal > 0, natural.height >= 0, natural.height <= 1_073_741_823 else {
            throw BarenError("Unsupported final column dimensions")
        }
        var target = min(goal, natural.height / 2)
        var remaining = 8_000_000
        while target <= 1_073_741_823 {
            remaining -= items.count + 1
            guard remaining >= 0 else { throw BarenError("Final column split work limit exceeded") }
            let cut = try VerticalBreak.select(items: items, target: target, maxDepth: settings.splitMaxDepth).cut
            var left = Side(), right = Side()
            for item in items.prefix(cut) { try left.add(item) }
            var start = items.count
            var skip = TeXGlue()
            for i in cut..<items.count {
                if start == items.count {
                    guard case .box(let up, _) = items[i] else { continue }
                    start = i
                    skip = settings.topSkip.adjustedForFirstBox(height: up)
                    try right.add(.glue(skip))
                }
                try right.add(items[i])
            }
            let difference = left.span.height - right.span.height
            var output = target
            if !(left.fits(target) && right.fits(target)) {
                if difference < 0 {
                    // With a fresh page builder, \pageshrink is zero.
                    if left.fits(-difference) { output = -difference }
                    else { target += 65_536; continue }
                } else if difference > 0 && target + 65_536 > goal {
                    output = goal
                }
            }
            // A zero-height final rule absorbs any left depth greater
            // than the strut. Smaller depths are cancelled before it.
            let leftHeight = left.depth <= settings.strutDepth ? left.height : left.span.height
            return Self(cut: cut, height: output, rightStart: start, rightSkip: skip,
                        leftSet: PageGlueSet(delta: output - leftHeight, flex: left.span.flex),
                        rightSet: PageGlueSet(delta: output - right.height, flex: right.span.flex))
        }
        throw BarenError("Final column target exceeds the TeX dimension range")
    }

    func positions(_ items: [Item], visit: (Int, Bool, Int64) throws -> Void) throws {
        for right in [false, true] {
            var span = ColumnSpan()
            let set = right ? rightSet : leftSet
            for i in (right ? cut..<items.count : 0..<cut) {
                if right && i < rightStart {
                    if case .mark = items[i] { try visit(i, true, 0) }
                    continue
                }
                if right && i == rightStart { span = try ColumnSpan(rightSkip) }
                switch items[i] {
                case .box(let up, let down):
                    span.height += up
                    try visit(i, right, span.position(from: 0, using: set))
                    span.height += down
                case .mark: try visit(i, right, span.position(from: 0, using: set))
                case .glue(let skip): span = try span + ColumnSpan(skip)
                case .kern(let width): span.height += width
                case .penalty, .previousDepth: break
                }
            }
        }
    }
}
