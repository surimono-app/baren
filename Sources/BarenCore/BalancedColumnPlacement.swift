import BarenParagraph

/// The two halves keep the same physical page, paint order and pending
/// writes. A split never re-executes the paragraph or a figure's contents.
struct BalancedColumnPlacement {
    let split: BalancedColumnSplit
    let splitMarks: [TeXPageMark]
    private struct Move {
        let x, y: Int64
    }
    private var shifts: [Move] = []
    private var anchors: [String: Move] = [:]
    private var writes: [Int: Move] = [:]
    private var rightPaint: Int?

    init(frame: TwoColumnPageFrame, settings: ColumnBalanceSettings, nodes: [NativeColumnNode],
         boxes: [PageBox], point: PageBreakPoint, ragged: Bool) throws {
        guard case .newPage(let skip)? = point.fill, point.outputPenalty == -10_000,
              !boxes.isEmpty, point.cut.boxes == boxes.count, point.cut.nativeNodes == nodes.count else {
            throw BarenError("Balancing requires one complete column with a forced final break")
        }
        var items = try nodes.map(Self.item)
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
                if case let .box(up, down) = items[i] {
                    let b = shifts.count
                    guard b < boxes.count, boxes[b].height == up, boxes[b].depth == down,
                          boxes[b].start.nativeNodes <= i,
                          b + 1 == boxes.count || i < boxes[b + 1].start.nativeNodes else {
                        throw BarenError("Balanced column box does not match its source material")
                    }
                    if right && rightPaint == nil { rightPaint = boxes[b].start.painted }
                    shifts.append(Move(x: x, y: y - boxes[b].baseline))
                } else if case .mark(let mark, _) = nodes[i] {
                    switch mark {
                    case .anchor(let id): anchors[id] = Move(x: x, y: y)
                    case .write(let id), .savePosition(let id): writes[id] = Move(x: x, y: y)
                    default: break
                    }
                }
            }
        }
        guard shifts.count == boxes.count else { throw BarenError("Incomplete balanced column material") }
    }

    private static func item(_ node: NativeColumnNode) throws -> VerticalBreak.Item {
        switch node {
        case .line(let line): return .box(height: line.height, depth: line.depth)
        case .box(let stored): return .box(height: stored.box.height, depth: stored.box.depth)
        case .inTextFloat(let box): return .box(height: box.height, depth: 0)
        case .paintedFloat(let height): return .box(height: height, depth: 0)
        case .glue(let glue, nil): return .glue(glue)
        case .kern(let width): return .kern(width)
        case .penalty(let amount): return .penalty(amount)
        case .mark(.write, _), .mark(.savePosition, _), .mark(.anchor, _), .mark(.pageMark(.tex), _),
             .mark(.color, _), .mark(.documentView, _), .mark(.dviPaper, _), .emptyWrite: return .mark
        case .unsupported(let reason): throw BarenError("Incomplete balanced column: " + reason)
        case .mark, .glue, .emptyVBox: throw BarenError("Unsupported node in balanced column")
        }
    }

    func apply(to page: inout BarenPage, boxes: [PageBox], cut: PageCut, frame: TwoColumnPageFrame) {
        // A vertical destination or write can sit in the discarded gap.
        // Its new position is independent of both neighboring boxes.
        for i in boxes.indices {
            let start = boxes[i].start
            let end = i + 1 < boxes.count ? boxes[i + 1].start : cut
            let move = shifts[i]
            for k in start.runs..<end.runs {
                page.runs[k] = page.runs[k].offset(byX: move.x, y: move.y)
            }
            for k in start.rules..<end.rules {
                let rule = page.rules[k]
                if let id = rule.rotationAnchorID, anchors[id] != nil { continue }
                if let id = rule.deferredIO, writes[id] != nil { continue }
                page.rules[k] = rule.offset(byX: move.x, y: move.y)
            }
            for k in start.anchors..<end.anchors where anchors[page.anchors[k].id] == nil {
                page.anchors[k] = page.anchors[k].offset(byX: move.x, y: move.y)
            }
        }
        for k in page.rules.indices {
            let rule = page.rules[k]
            if let p = rule.rotationAnchorID.flatMap({ anchors[$0] }) ?? rule.deferredIO.flatMap({ writes[$0] }) {
                page.rules[k] = rule.offset(byX: p.x, y: p.y - rule.ySP)
            }
        }
        for k in page.anchors.indices {
            let anchor = page.anchors[k]
            if let p = anchors[anchor.id] {
                page.anchors[k] = anchor.offset(byX: p.x, y: p.y - anchor.ySP)
            }
        }
        if frame.ruleWidth > 0 && split.height > 0 {
            page.trackPaintOrder()
            let index = rightPaint ?? page.paintCount
            page.paintOrder?.insert(PaintStep(kind: "rule", index: page.rules.count), at: index)
            page.rules.append(PageRule(xSP: frame.ruleX, ySP: frame.originY, widthSP: frame.ruleWidth, heightSP: split.height))
        }
    }
}
