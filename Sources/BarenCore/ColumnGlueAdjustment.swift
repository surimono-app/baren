/// Move the selected body by the stretch or shrink accumulated at each
/// box. The natural height of the top floats is applied when they are
/// assembled. Their glue has already contributed to `beforeBody` here.
struct ColumnGlueAdjustment {
    let top: Int64
    let beforeBody: PageFlex
    let set: PageGlueSet

    private func movement(at prefix: PageFlex) throws -> Int64 {
        try top + set.offset(beforeBody + prefix)
    }

    /// Apply once, while this column still has its own page. The caller
    /// assembles floats and pairs columns only after selecting the cut.
    func apply(to page: inout BarenPage, after frame: PageCut, through cut: PageCut, boxes: [PageBox],
               verticalIOFlex: [Int: PageFlex]) throws {
        // A vertical special or write can precede the first box, or follow
        // glue after a box. It has its own position in the vertical list.
        func independentPrefix(_ rule: PageRule) -> PageFlex? {
            rule.positionedSpecialVerticalFlex ?? rule.deferredIO.flatMap { verticalIOFlex[$0] }
        }

        assert(cut.boxes <= boxes.count && frame.rules <= cut.rules)
        for i in 0..<cut.boxes {
            let dy = try movement(at: boxes[i].cumulativeFlex)
            if dy == 0 { continue }
            let start = boxes[i].start
            let end = i + 1 < cut.boxes ? boxes[i + 1].start : cut
            for k in start.runs..<end.runs {
                page.runs[k] = page.runs[k].offset(byX: 0, y: dy)
            }
            for k in start.rules..<end.rules where independentPrefix(page.rules[k]) == nil {
                page.rules[k] = page.rules[k].offset(byX: 0, y: dy)
            }
            // Anchors use the baseline of their line. A vertical savepos
            // instead travels as a deferred operation with its own prefix.
            for k in start.anchors..<end.anchors {
                page.anchors[k] = page.anchors[k].offset(byX: 0, y: dy)
            }
        }
        for k in frame.rules..<cut.rules {
            let rule = page.rules[k]
            guard let prefix = independentPrefix(rule) else { continue }
            page.rules[k] = rule.offset(byX: 0, y: try movement(at: prefix))
        }
    }
}
