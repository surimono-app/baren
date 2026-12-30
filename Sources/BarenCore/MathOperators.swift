enum LimitPlacement: String {
    case automatic = "displaylimits"
    case side = "nolimits"
    case stacked = "limits"

    func usesSideScripts(in style: MathStyle) -> Bool {
        self == .side || (self == .automatic && style != .display)
    }
}

struct LargeMathOperator {
    let slot: UInt8
    let symbol: String
    init(_ slot: UInt8, _ symbol: String) { self.slot = slot; self.symbol = symbol }
    // fontmath.ltx, OMX large-symbol family.
    static let named: [String: Self] = [
        "sum": Self(0x50, "∑"), "prod": Self(0x51, "∏"), "coprod": Self(0x60, "∐"),
        "int": Self(0x52, "∫"), "intop": Self(0x52, "∫"), "oint": Self(0x48, "∮"), "ointop": Self(0x48, "∮"),
        "bigvee": Self(0x57, "⋁"), "bigwedge": Self(0x56, "⋀"), "biguplus": Self(0x55, "⨄"),
        "bigcap": Self(0x54, "⋂"), "bigcup": Self(0x53, "⋃"), "bigotimes": Self(0x4E, "⨂"),
        "bigoplus": Self(0x4C, "⨁"), "bigodot": Self(0x4A, "⨀"), "bigsqcup": Self(0x46, "⨆")
    ]
}

extension MathLayout {
    func largeOperator(_ op: LargeMathOperator, placement: LimitPlacement, upper: MathItem?, lower: MathItem?,
                       style: MathStyle, cramped: Bool) throws -> MathBox {
        guard let face = try characterFont(family: 3, style: style) else {
            // The operator cannot be drawn, but its limits still belong
            // to this cell and can issue their own diagnostics.
            return try operatorScripts(MathBox(), italicCorrection: 0, placement: placement,
                                       upper: upper, lower: lower, style: style, cramped: cramped)
        }
        var slot = op.slot
        if style == .display, case .larger(let larger)? = face.metrics.delimiterVariant(of: slot) { slot = larger }
        let glyph = try face.glyph(slot, text: op.symbol)
        let shift = half(glyph.ascentSP - glyph.descentSP) - symbolParameter(.axis, style)
        var center = MathBox()
        place(glyph, in: &center, as: .operatorGlyph, x: 0, y: shift)
        return try operatorScripts(center, italicCorrection: glyph.widthSP - (glyph.runs.first?.advanceSP ?? 0), placement: placement,
                                   upper: upper, lower: lower, style: style, cramped: cramped)
    }

    func operatorNucleus(_ body: MathItem, placement: LimitPlacement, upper: MathItem?, lower: MathItem?,
                         style: MathStyle, cramped: Bool) throws -> MathBox {
        var base = try box(body, style: style, cramped: cramped)
        var correction: Int64 = 0
        if let (family, slot) = body.mathCharacter(includingScripts: false),
           let face = try characterFont(family: family, style: style) {
            let code: UInt8
            if style == .display, case .larger(let larger)? = face.metrics.delimiterVariant(of: slot) { code = larger }
            else { code = slot }
            let glyph = try face.glyph(code, text: base.runs.first?.text ?? "")
            correction = glyph.widthSP - (glyph.runs.first?.advanceSP ?? 0)
            // make_op centers the clean (hpacked) nucleus. A raw glyph
            // can have a negative depth, e.g. cmsy10's centered dot.
            var packed = MathBox()
            packed.place(glyph, x: 0, y: 0)
            let shift = half(packed.ascentSP - packed.descentSP) - symbolParameter(.axis, style)
            base = MathBox()
            base.place(packed, x: 0, y: shift)
        }
        return try operatorScripts(base, italicCorrection: correction, placement: placement, upper: upper, lower: lower,
                                   style: style, cramped: cramped)
    }

    private func operatorScripts(_ center: MathBox, italicCorrection: Int64, placement: LimitPlacement, upper: MathItem?,
                                 lower: MathItem?, style: MathStyle, cramped: Bool) throws -> MathBox {
        guard upper != nil || lower != nil else { return center }
        if placement.usesSideScripts(in: style) {
            return try sideScripts(center, upper: upper, lower: lower, style: style, cramped: cramped,
                                   singleGlyph: false, italic: italicCorrection != 0)
        }

        let over = try upper.map { try box($0, style: style.scriptChild, cramped: cramped) }
        let under = try lower.map { try box($0, style: style.scriptChild, cramped: true) }
        let width = max(center.widthSP, over?.widthSP ?? 0, under?.widthSP ?? 0)
        let tilt = half(italicCorrection)
        guard let face = try characterFont(family: 3, style: style) else { return center }
        func spacing(_ number: Int) throws -> Int64 {
            guard let value = face.metrics.mathParameter(number, at: face.size) else {
                throw BarenError("The selected math extension font has no big operator spacing parameter \(number)")
            }
            return value
        }
        let padding = try spacing(13)
        var result = MathBox(widthSP: width)
        if let over {
            let gap = try max(spacing(9), spacing(11) - over.descentSP)
            place(over, in: &result, as: .upperLimit, x: half(width - over.widthSP) + tilt,
                  y: -center.ascentSP - gap - over.descentSP)
            result.ascentSP += padding
        }
        place(center, in: &result, as: .nucleus, x: half(width - center.widthSP), y: 0)
        if let under {
            let gap = try max(spacing(10), spacing(12) - under.ascentSP)
            place(under, in: &result, as: .lowerLimit, x: half(width - under.widthSP) - tilt,
                  y: center.descentSP + gap + under.ascentSP)
            result.descentSP += padding
        }
        result.widthSP = width
        return result
    }
}
