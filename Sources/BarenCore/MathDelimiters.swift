extension MathLayout {
    /// A delimiter has its own TFM reference point. The caller chooses the
    /// math-axis shift for left/right or the clearance above a radical nucleus.
    func variableDelimiter(_ code: MathDelimiterCode, target: Int64, style: MathStyle) throws -> MathBox {
        var best: MathBox?, largest: Int64 = 0
        let sizes: [MathStyle]
        switch style {
        case .display, .text: sizes = [.text]
        case .script: sizes = [.script, .text]
        case .scriptscript: sizes = [.scriptscript, .script, .text]
        }
        for selector in [code.value >> 12, code.value & 4095] where selector != 0 {
            for fontStyle in sizes {
                guard let face = try characterFont(family: selector >> 8, style: fontStyle, delimiter: true) else { continue }
                var slot = UInt8(selector & 255)
                var visited: Set<UInt8> = []
                while face.metrics.width(of: slot, at: face.size) != nil {
                    guard visited.insert(slot).inserted else { throw BarenError("Cycle in TFM delimiter list") }
                    let variant = face.metrics.delimiterVariant(of: slot)
                    if case let .extensible(top, middle, bottom, repeatSlot)? = variant {
                        return try assemble(font: face, top: top, middle: middle, bottom: bottom,
                                            repeatSlot: repeatSlot, target: target, text: code.symbol)
                    }
                    let glyph = try face.glyph(slot, text: code.symbol)
                    let extent = glyph.ascentSP + glyph.descentSP
                    if extent > largest { best = glyph; largest = extent }
                    if extent >= target { return glyph }
                    guard case let .larger(next)? = variant else { break }
                    slot = next
                }
            }
        }
        return best ?? MathBox(widthSP: parameters.nullDelimiterSpaceSP)
    }

    private func assemble(font: MathFont, top: UInt8?, middle: UInt8?, bottom: UInt8?, repeatSlot: UInt8,
                          target: Int64, text: String) throws -> MathBox {
        let repeatGlyph = try font.glyph(repeatSlot, text: "")
        let stride = repeatGlyph.ascentSP + repeatGlyph.descentSP
        let fixed = try [top, middle, bottom].compactMap { $0 }.reduce(Int64(0)) { extent, slot in
            let part = try font.glyph(slot, text: "")
            return extent + part.ascentSP + part.descentSP
        }
        let step = stride * (middle == nil ? 1 : 2)
        let copies = step > 0 ? (max(0, target - fixed) + step - 1) / step : 0
        guard copies * (middle == nil ? 1 : 2) <= 4096 else {
            try rendering.unavailable(BarenError("Extensible delimiter exceeds 4096 repeated pieces"))
            return MathBox()
        }
        let repeats = Array(repeating: repeatSlot, count: Int(copies))
        var slots = top.map { [$0] } ?? []
        slots += repeats
        if let middle { slots.append(middle); slots += repeats }
        if let bottom { slots.append(bottom) }
        var result = MathBox(widthSP: repeatGlyph.widthSP)
        var y: Int64 = 0, height: Int64 = 0
        for (index, slot) in slots.enumerated() {
            if index.isMultiple(of: 64) { try JobDeadline.check() }
            let piece = try font.glyph(slot, text: index == 0 ? text : "")
            if index == 0 { height = piece.ascentSP }
            let baseline = y + piece.ascentSP - height
            place(piece, in: &result, as: .piece, x: 0, y: baseline)
            y += piece.ascentSP + piece.descentSP
        }
        result.widthSP = repeatGlyph.widthSP
        result.ascentSP = height
        result.descentSP = y - height
        return result
    }

    func delimited(_ left: MathDelimiterCode, items: [MathItem], _ right: MathDelimiterCode,
                   style: MathStyle, cramped: Bool) throws -> MathBox {
        let body = try row(items, style: style, cramped: cramped)
        let axis = symbolParameter(.axis, style)
        let radius = max(body.ascentSP - axis, body.descentSP + axis)
        let target = max((radius / 500) * parameters.delimiterFactor, 2 * radius - parameters.delimiterShortfallSP)
        return try fenced(body, left: left, right: right, target: target, style: style)
    }

    func fenced(_ body: MathBox, left: MathDelimiterCode, right: MathDelimiterCode,
                target: Int64, style: MathStyle, role: MathFormula.Role = .content) throws -> MathBox {
        let axis = symbolParameter(.axis, style)
        let opening = try variableDelimiter(left, target: target, style: style)
        let closing = try variableDelimiter(right, target: target, style: style)
        func shift(_ box: MathBox) -> Int64 { half(box.ascentSP - box.descentSP) - axis }
        var result = MathBox()
        place(opening, in: &result, as: .openingDelimiter, x: 0, y: shift(opening))
        place(body, in: &result, as: role, x: opening.widthSP, y: 0)
        place(closing, in: &result, as: .closingDelimiter, x: opening.widthSP + body.widthSP, y: shift(closing))
        result.widthSP = opening.widthSP + body.widthSP + closing.widthSP
        return result
    }

    func radical(sign: MathDelimiterCode, degree: [MathItem]?, body: MathItem, style: MathStyle) throws -> MathBox {
        let content = try box(body, style: style, cramped: true)
        let thickness = try defaultRule(style)
        var clearance = thickness + abs(style == .display ? symbolParameter(.xHeight, style) : thickness) / 4
        let extent = content.ascentSP + content.descentSP
        let root = try variableDelimiter(sign, target: extent + clearance + thickness, style: style)
        clearance += half(max(0, root.descentSP - extent - clearance))
        let signY = -(content.ascentSP + clearance)
        var result = MathBox()
        place(root, in: &result, as: .radicalSign, x: 0, y: signY)
        let barY = signY - root.ascentSP
        if root.ascentSP > 0 && content.widthSP > 0 {
            placeRule(MathRule(xSP: root.widthSP, ySP: barY,
                               widthSP: content.widthSP, heightSP: root.ascentSP), in: &result)
        }
        place(content, in: &result, as: .radicand, x: root.widthSP, y: 0)
        result.ascentSP = max(result.ascentSP, root.ascentSP - barY)
        result.widthSP = root.widthSP + content.widthSP
        guard let degree else { return result }
        let index = try row(degree, style: .scriptscript)
        let mu = symbolParameter(.quad, style) / 18
        // LaTeX's root macro raises the scriptscript index by .6(ht-dp).
        // Scanning .6 as a TeX dimension gives the 16.16 fraction 39322.
        let raise = (result.ascentSP - result.descentSP) * 39322 / 65536
        var indexed = MathBox()
        place(index, in: &indexed, as: .rootIndex, x: 5 * mu, y: -raise)
        let signX = index.widthSP - 5 * mu
        place(result, in: &indexed, as: .radical, x: signX, y: 0)
        indexed.widthSP = signX + result.widthSP
        return indexed
    }
}
