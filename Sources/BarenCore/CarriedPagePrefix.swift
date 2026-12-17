/// Nonpainting material at the start of a returned vertical list. It
/// travels with the next box, without creating a physical page by itself.
/// The recorded paint indices still refer to the page before the cut.
struct CarriedPagePrefix {
    let marks: [LayoutMark]

    init?(rules: [PageRule], ruleOffset: Int, order: [PaintStep]?,
          anchors: [PageAnchor], pageMarks: [ColumnMark]) throws {
        var nodes: [LayoutMark] = []
        nodes.reserveCapacity(rules.count)
        for rule in rules {
            if let id = rule.deferredIO {
                nodes.append(rule.savesPosition ? .savePosition(id) : .write(id))
            } else if let value = rule.positionedSpecial { nodes.append(.positionedSpecial(value)) }
            else if let special = rule.pgf { nodes.append(.pgf(special)) }
            else if let special = rule.dviPaper { nodes.append(.dviPaper(special)) }
            else if let special = rule.documentView { nodes.append(.documentView(special)) }
            else if let id = rule.rotationAnchorID { nodes.append(.anchor(id)) }
            else { return nil } // A real rule belongs to the ordinary page body.
        }
        var prefix: [LayoutMark]
        if let order {
            prefix = []
            prefix.reserveCapacity(order.count)
            var seen = Array(repeating: false, count: rules.count)
            for step in order {
                switch step.kind {
                case "rule":
                    let (index, overflow) = step.index.subtractingReportingOverflow(ruleOffset)
                    guard !overflow, nodes.indices.contains(index), !seen[index] else {
                        throw BarenError("Invalid rule order in a carried vertical prefix")
                    }
                    seen[index] = true
                    prefix.append(nodes[index])
                case "colorPush": prefix.append(.color(step.ink.map(DVIColorSpecial.pushRGB) ?? .push(step.index)))
                case "colorPop": prefix.append(.color(.pop))
                case "colorSet": prefix.append(.color(step.ink.map(DVIColorSpecial.setRGB) ?? .set(step.index)))
                case "postScriptBlack": prefix.append(.color(.postScriptBlack))
                case "ignoredPostScriptBlack": prefix.append(.color(.ignoredPostScriptBlack))
                case "postScriptRGB":
                    prefix.append(.color(step.ink.map(DVIColorSpecial.postScriptComponents) ?? .postScriptRGB(step.index)))
                case "ignoredPostScriptRGB":
                    prefix.append(.color(step.ink.map(DVIColorSpecial.ignoredPostScriptComponents) ?? .ignoredPostScriptRGB(step.index)))
                default: throw BarenError("Unsupported painting operation in a carried vertical prefix")
                }
            }
            guard !seen.contains(false) else {
                throw BarenError("Missing rule in a carried vertical prefix")
            }
        } else {
            prefix = nodes
        }
        let markedAnchors = Set(rules.compactMap(\.rotationAnchorID))
        prefix.append(contentsOf: anchors.filter { !markedAnchors.contains($0.id) }.map { .anchor($0.id) })
        prefix.append(contentsOf: pageMarks.map { .pageMark($0) })
        marks = prefix
    }
}
