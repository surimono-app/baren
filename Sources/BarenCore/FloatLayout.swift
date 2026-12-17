import BarenParagraph

struct TypesetFloat: Sendable {
    let material: BarenPage
    let height: Int64
    let placement: FloatPlacement
    var noBreak: Bool
    let writes: [Int]
    let source: SourcePoint
    // Keep the original vbox alongside the page used by the stock placer.
    // A live output helper must consume the original nodes, not painted fragments.
    var nativeBox: NativeFloatBox? = nil
    var innerNodeCount: Int?
    let naturalWidth: Int64
}

extension BarenPage {
    mutating func appendContents(of page: BarenPage, x: Int64, y: Int64) {
        if paintOrder != nil || page.paintOrder != nil || !rules.isEmpty || !page.rules.isEmpty {
            // Preserve an order's reason as well as its sequence. An explicit
            // child or ordinary rule requires an exported order; anchor-only
            // material does not promote the enclosing page on its own.
            let anchorsOnly = (page.paintOrder == nil || page.anchorOnlyPaintOrder)
                && rules.allSatisfy { $0.rotationAnchorID != nil }
                && page.rules.allSatisfy { $0.rotationAnchorID != nil }
            trackPaintOrder(forAnchorsOnly: anchorsOnly)
            let order = page.paintOrder ?? (page.rules.indices.map { PaintStep(kind: "rule", index: $0) }
                                            + page.runs.indices.map { PaintStep(kind: "run", index: $0) })
            let runBase = runs.count, ruleBase = rules.count
            paintOrder?.append(contentsOf: order.map {
                $0.rebased(runs: runBase, rules: ruleBase)
            })
        }
        runs.append(contentsOf: page.runs.map { $0.offset(byX: x, y: y) })
        rules.append(contentsOf: page.rules.map { $0.offset(byX: x, y: y) })
        anchors.append(contentsOf: page.anchors.map { $0.offset(byX: x, y: y) })
    }
}

/// Glue before and between the floats participates in the same vertical box
/// as the paragraph lines. TeX rounds the cumulative movement at each mark.
struct FloatListMetrics {
    let height: Int64
    let flex: PageFlex
    let textGap: TeXGlue
    let floatGap: TeXGlue

    init(_ group: [TypesetFloat], active: [Int: TeXGlue]) throws {
        textGap = active[39] ?? group.first?.placement.textSep ?? TeXGlue()
        floatGap = active[38] ?? group.first?.placement.floatSep ?? TeXGlue()
        var total = Int64(0)
        var elasticity = PageFlex()
        for (index, box) in group.enumerated() {
            let gap = index == 0 ? textGap : floatGap
            total += box.height + gap.widthSP
            try elasticity.add(gap)
        }
        height = total
        flex = elasticity
    }
}

struct PageGlueSet {
    private let component: KeyPath<PageFlex, Int64>
    private let available, adjustment: Int64

    init(delta: Int64, flex: PageFlex) {
        if delta < 0 { component = \.shrink }
        else if flex.filll != 0 { component = \.filll }
        else if flex.fill != 0 { component = \.fill }
        else if flex.fil != 0 { component = \.fil }
        else { component = \.stretch }
        available = flex[keyPath: component]
        adjustment = delta < 0 ? max(-available, delta) : delta
    }

    func offset(_ prefix: PageFlex) throws -> Int64 {
        guard available != 0, adjustment != 0 else { return 0 }
        let movement = (Double(adjustment) * (Double(prefix[keyPath: component]) / Double(available))).rounded()
        guard let result = Int64(exactly: movement), abs(movement) <= 1_073_741_823 else {
            throw BarenError("Vertical glue adjustment exceeds TeX's dimension range")
        }
        return result
    }
}
