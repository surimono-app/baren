// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-float-format.md for original sources, changes, and maintenance.
import BarenParagraph

/// The two sets of @fptop, @fpsep and @fpbot skips. At page selection
/// the live values override the defaults captured by the first float.
struct FloatPageSkips: Sendable {
    let top, separation, bottom: TeXGlue

    init(top: TeXGlue = .init(), separation: TeXGlue = .init(), bottom: TeXGlue = .init()) {
        self.top = top
        self.separation = separation
        self.bottom = bottom
    }

    init(spanning: Bool, fallback: Self = .init(), read: (Int) -> TeXGlue?) {
        let first = spanning ? 46 : 43
        top = read(first) ?? fallback.top
        separation = read(first + 1) ?? fallback.separation
        bottom = read(first + 2) ?? fallback.bottom
    }
}

/// A float-only page chosen without mutating the deferred list. The caller
/// still owns the output routine and releases registers before dequeuing.
struct FloatPagePlan {
    let spanning: Bool
    let indices: [Int]
    private let group: [TypesetFloat]
    private let skips: FloatPageSkips
    private let height: Int64

    static func select(from queue: [TypesetFloat], spanning: Bool, forced: Bool,
                       height: Int64, minimum: Int64?, glues: [Int: TeXGlue]) -> Self? {
        // A rejected box blocks later members of its class. Rejections
        // while trying a group last only until that trial is abandoned.
        var blocked: Set<Int64> = []
        for (start, first) in queue.enumerated() {
            let p = first.placement
            guard p.spanning == spanning, first.height <= height, !blocked.contains(where: p.blocked(by:)),
                  forced || p.options.contains("p") else {
                blocked.insert(p.type)
                continue
            }
            let skips = FloatPageSkips(spanning: spanning, fallback: p.pageSkips) { glues[$0] }
            var selected = [start], rejected = blocked
            var used = first.height
            for i in queue.indices.dropFirst(start + 1) {
                let candidate = queue[i], next = candidate.placement
                let addition = skips.separation.widthSP + candidate.height
                if next.spanning == spanning, !rejected.contains(where: next.blocked(by:)),
                   forced || next.options.contains("p"), used + addition <= height {
                    selected.append(i)
                    used += addition
                } else {
                    rejected.insert(next.type)
                }
            }
            if forced || used > (minimum ?? p.nextColumn.floatPageMinimum) {
                return Self(spanning: spanning, indices: selected, group: selected.map { queue[$0] },
                            skips: skips, height: height)
            }
            blocked.insert(p.type)
        }
        return nil
    }

    // @vtryfc packs the selected vboxes to the column height. The
    // final bottom skip absorbs their depth, even when it is zero.
    var outputBox: RunningOutputBox {
        RunningOutputBox(width: group.reduce(0) { max($0, $1.naturalWidth) }, height: height)
    }

    var registers: [NativeFloatRegister] { group.compactMap(\.placement.register) }

    func removeSelected(from queue: inout [TypesetFloat]) {
        // The queue stays in source order until the register release succeeds.
        assert(zip(indices, group).allSatisfy { index, box in
            queue.indices.contains(index) && queue[index].source == box.source
        })
        let taken = Set(indices)
        queue = queue.enumerated().compactMap { taken.contains($0.offset) ? nil : $0.element }
    }

    // A double-column float carries a 1sp depth marker during packing.
    // Selection above tests the box height alone, as in @tryfcolumn.
    private func advance(_ box: TypesetFloat) -> Int64 { box.height + (spanning ? 1 : 0) }

    private func glueAdjustment() -> LineGlueAdjustment {
        var elasticity = LineElasticity()
        var natural = skips.top.widthSP + skips.bottom.widthSP
        elasticity.add(skips.top)
        elasticity.add(skips.bottom)
        for (i, box) in group.enumerated() {
            natural += advance(box)
            if i > 0 {
                natural += skips.separation.widthSP
                elasticity.add(skips.separation)
            }
        }
        return LineGlueAdjustment(shortfallSP: height - natural, elasticity: elasticity)
    }

    func place(in page: inout BarenPage, x: Int64, top: Int64, writes: inout [Int]) throws {
        var adjustment = glueAdjustment()
        var y = try top + adjustment.width(of: skips.top)
        for (i, box) in group.enumerated() {
            if i > 0 { y += try adjustment.width(of: skips.separation) }
            page.appendContents(of: box.material, x: x, y: y)
            y += advance(box)
            writes.append(contentsOf: box.writes)
        }
    }
}
