/// The old column's paint and page-builder state must move by the same
/// amounts. A break before topskip keeps the original flexibility. A break
/// after a box trades the old prefix for the receiving column's topskip.
struct CarriedColumnPlacement {
    let remainder: ColumnRemainder
    let dx: Int64
    let dy: Int64
    let originY: Int64
    private let replacement: (old: PageFlex, new: PageFlex)?

    init(_ remainder: ColumnRemainder, dx: Int64, dy: Int64, originY: Int64,
         topFlex: @autoclosure () throws -> PageFlex) rethrows {
        self.remainder = remainder
        self.dx = dx
        self.dy = dy
        self.originY = originY
        if remainder.cut.boxes > 0, let first = remainder.boxes.first {
            replacement = (first.cumulativeFlex, try topFlex())
        } else {
            replacement = nil
        }
    }

    private func moved(_ flex: PageFlex) -> PageFlex {
        guard let replacement else { return flex }
        return flex - replacement.old + replacement.new
    }

    func appendPaint(to page: inout BarenPage, verticalIOFlex: inout [Int: PageFlex]) {
        let cut = remainder.cut
        if let order = remainder.order {
            page.trackPaintOrder(forAnchorsOnly: remainder.anchorOnlyOrder)
            let ruleOffset = page.rules.count - cut.rules
            let runOffset = page.runs.count - cut.runs
            page.paintOrder?.append(contentsOf: order.map {
                $0.rebased(runs: runOffset, rules: ruleOffset)
            })
        }
        page.runs.append(contentsOf: remainder.runs.map { $0.offset(byX: dx, y: dy) })
        // A vertical whatsit before the first box precedes the new
        // topskip. It has lost the discarded space above that box.
        let leadingRules = remainder.boxes.first.map { max(0, $0.start.rules - cut.rules) }
            ?? remainder.rules.count
        var movedVerticalIDs: Set<Int> = []
        for (position, rule) in remainder.rules.enumerated() {
            let leading = position < leadingRules
            let special = rule.positionedSpecialVerticalFlex
            let io = rule.deferredIO.flatMap { verticalIOFlex[$0] }
            let atOrigin = leading && (special != nil || io != nil)
            var placed = rule.offset(byX: dx, y: atOrigin ? originY - rule.ySP : dy)
            if let special {
                placed.positionedSpecialVerticalFlex = leading ? PageFlex() : moved(special)
            }
            page.rules.append(placed)
            // If an operation is referenced again, keep the position
            // but do not translate its prefix a second time.
            if let id = rule.deferredIO, let io, movedVerticalIDs.insert(id).inserted {
                verticalIOFlex[id] = leading ? PageFlex() : moved(io)
            }
        }
        page.anchors.append(contentsOf: remainder.anchors.map { $0.offset(byX: dx, y: dy) })
    }

    func nativeLines(on page: Int) -> [NativeParagraphLineMaterial] {
        remainder.nativeLines.map { $0.offset(x: dx, y: dy, page: page) }
    }

    /// Return the change in the original node count. The caller accounts
    /// separately for any prefix returned by the output routine.
    func appendNativeNodes(to nodes: inout [NativeColumnNode], on page: Int, topSkip: TeXGlue) -> Int {
        let start = nodes.count
        var needsTopSkip = remainder.cut.boxes > 0
        for node in remainder.nativeNodes {
            if needsTopSkip {
                if node.discardableAtPageTop { continue }
                if let height = node.carriedBoxHeight {
                    nodes.append(.glue(topSkip.adjustedForFirstBox(height: height)))
                    needsTopSkip = false
                }
            }
            if case .line(let line) = node {
                nodes.append(.line(line.offset(x: dx, y: dy, page: page)))
            } else {
                // Stored boxes and floats use local coordinates. Keep the
                // original occurrence and its pending copies intact.
                nodes.append(node)
            }
        }
        return nodes.count - start - remainder.nativeNodes.count
    }

    func appendBoxes(to boxes: inout [PageBox], prefix: PageCut, nativePrefixDelta: Int) -> PageCutTranslation {
        let cuts = PageCutTranslation(cut: remainder.cut, prefix: prefix, nativePrefixDelta: nativePrefixDelta)
        for var box in remainder.boxes {
            box.start = cuts.apply(to: box.start)
            box.cumulativeFlex = moved(box.cumulativeFlex)
            box.baseline += dy
            boxes.append(box)
        }
        return cuts
    }
}

private extension NativeColumnNode {
    /// The synthetic empty vbox belongs to the clear or float output
    /// program. Only a carried line, stored box or in-text float starts
    /// the body when resuming an existing column.
    var carriedBoxHeight: Int64? {
        switch self {
        case .line(let line): return line.height
        case .box(let material): return material.box.height
        case .inTextFloat(let box): return box.height
        case .glue, .kern, .penalty, .mark, .emptyWrite, .emptyVBox, .paintedFloat, .unsupported: return nil
        }
    }
}
