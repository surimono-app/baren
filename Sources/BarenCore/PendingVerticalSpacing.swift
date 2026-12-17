import BarenParagraph

/// Material after the last box. Page packing needs every node, while a
/// register read sees only the prefix already examined by TeX's page builder.
/// A returned column saves and restores this value independently of the
/// source contribution queue and the last-node registers.
struct PendingVerticalSpacing {
    struct Prefix {
        let width: Int64
        let outputDepth: Int64
        let excludesLastKern: Bool
    }

    private(set) var width: Int64 = 0
    private(set) var outputDepth: Int64 = 0
    private(set) var flex = PageFlex()
    private(set) var contributed: (width: Int64, shrink: Int64) = (0, 0)
    var canBreakAtGlue = false
    private var beforeKern: (amount: Int64, outputDepth: Int64)?

    /// A kern needs one node of lookahead. When the next node is glue,
    /// the legal cut is just before the kern, with the prior held depth.
    func prefix(holdingLastKern: Bool) -> Prefix {
        if holdingLastKern, let kern = beforeKern {
            return Prefix(width: width - kern.amount, outputDepth: kern.outputDepth, excludesLastKern: true)
        }
        return Prefix(width: width, outputDepth: outputDepth, excludesLastKern: false)
    }

    mutating func contribute(holdingLastKern: Bool = false) {
        let prefix = prefix(holdingLastKern: holdingLastKern)
        contributed = (prefix.width + prefix.outputDepth, flex.shrink)
    }

    mutating func appendKern(_ amount: Int64, depth: Int64) {
        beforeKern = (amount, outputDepth)
        width += amount
        outputDepth = depth
        canBreakAtGlue = true
    }

    mutating func endKernLookahead() {
        beforeKern = nil
    }

    mutating func appendGlue(_ glue: TeXGlue, depth: Int64) throws {
        try appendGluePreservingDepth(glue)
        outputDepth = depth
    }

    mutating func appendGluePreservingDepth(_ glue: TeXGlue) throws {
        try flex.add(glue)
        width += glue.widthSP
        endKernLookahead()
    }

    /// Display spacing can already be included in the baseline distance.
    mutating func addFlex(of glue: TeXGlue) throws {
        try flex.add(glue)
    }

    mutating func removeGlue(_ glue: TeXGlue) throws {
        var removed = PageFlex()
        try removed.add(glue)
        flex = flex - removed
        width -= glue.widthSP
    }

    /// The output routine cancels a paragraph skip using the width frozen
    /// for this column and, when present, the original glue's elasticity.
    mutating func setFloatSeparation(_ glue: TeXGlue, depth: Int64,
                                     cancellingWidth: Int64, cancellingGlue: TeXGlue?) throws {
        var separation = PageFlex()
        try separation.add(glue)
        if let cancellingGlue {
            var cancelled = PageFlex()
            try cancelled.add(cancellingGlue)
            separation = separation - cancelled
        }
        width = glue.widthSP - cancellingWidth
        outputDepth = depth
        flex = separation
        endKernLookahead()
    }

    /// No lookahead may outlive the width it would subtract. The caller
    /// decides separately whether the new box allows a break at glue.
    mutating func consumeGeometry() {
        endKernLookahead()
        width = 0
        outputDepth = 0
        flex = PageFlex()
        contributed = (0, 0)
    }
}
