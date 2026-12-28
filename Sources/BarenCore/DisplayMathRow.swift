import BarenParagraph

/// Horizontal packing of a displayed formula. A number can share this
/// row or occupy a separate line before or after it. The formula's left
/// edge determines the short skip. The row's shift and width are what
/// the enclosing vertical list and \lastbox can observe.
struct DisplayMathRow {
    struct Number {
        let box: MathBox
        let left: Bool
        let symbolQuad: Int64
    }

    let box: MathBox
    let shift: Int64
    let formulaOffset: Int64
    let leftNumber: Bool
    private let separate: MathBox?
    let residualOverfull: Bool

    var leadingNumber: MathBox? { leftNumber ? separate : nil }
    var trailingNumber: MathBox? { leftNumber ? nil : separate }
    var firstHeight: Int64 { leadingNumber?.ascentSP ?? box.ascentSP }

    init(formula: MathBox, measure: Int64, number: Number?, usesDisplaySkips: Bool) throws {
        let fit = try Self.fit(formula, measure: measure, number: number)
        residualOverfull = fit.overfull
        leftNumber = number?.left == true
        let available = measure - fit.formula.widthSP
        let centered = usesDisplaySkips ? (available + 1) / 2 : available / 2
        guard let number, fit.sharesRow else {
            separate = number?.box
            box = fit.formula
            shift = centered
            formulaOffset = centered
            return
        }

        separate = nil
        let tag = number.box
        var offset = centered
        if offset < 2 * tag.widthSP {
            offset = fit.formula.startsWithGlue ? 0 : (available - tag.widthSP + 1) / 2
        }
        formulaOffset = number.left ? available - offset : offset
        shift = number.left ? 0 : offset
        var row = MathBox()
        if number.left { row.place(tag, x: 0, y: 0) }
        row.place(fit.formula, x: formulaOffset - shift, y: 0)
        if !number.left { row.place(tag, x: measure - shift - tag.widthSP, y: 0) }
        box = row
    }

    private static func fit(_ formula: MathBox, measure: Int64, number: Number?) throws
        -> (formula: MathBox, sharesRow: Bool, overfull: Bool) {
        // TeX reserves one quad in addition to the number. A zero-width
        // number explicitly requests a separate row, even with room left.
        let reserved = number.map { $0.box.widthSP + $0.symbolQuad } ?? 0
        let hasWidth = (number?.box.widthSP ?? 0) != 0
        let excess = formula.widthSP + reserved - measure
        guard excess > 0 else { return (formula, hasWidth, false) }

        var elasticity = LineElasticity()
        formula.addElasticity(to: &elasticity)
        let sharesRow = try hasWidth && elasticity.canShrink(by: excess)
        let target = sharesRow ? measure - reserved : measure
        guard formula.widthSP > target else { return (formula, sharesRow, false) }
        var adjustment = LineGlueAdjustment(shortfallSP: target - formula.widthSP, elasticity: elasticity)
        var packed = try formula.packingGlues(using: &adjustment)
        let overfull = packed.widthSP > target
        // hpack declares the requested width even when the ink protrudes.
        packed.widthSP = target
        return (packed, sharesRow, overfull)
    }
}

extension EquationNumber {
    func typeset(sizeSP: Int64, metrics: TeXFontMetrics, parameters: MathParameters,
                 notices: MathAccentNotices? = nil) throws -> DisplayMathRow.Number {
        var local = parameters
        local.scannedGlues = scannedGlues
        local.extendedFamilies = extendedFamilies
        local.tracingLostChars = tracingLostChars
        let tag = try DisplayMath.convert(source, sizeSP: sizeSP, metrics: metrics, presentation: .inline,
                                          parameters: local, collectInlineGlue: false, breaks: nil, notices: notices).box
        let layout = MathLayout(baseSize: sizeSP, metrics: metrics, parameters: parameters)
        return try DisplayMathRow.Number(box: tag, left: left, symbolQuad: layout.equationNumberQuad())
    }
}
