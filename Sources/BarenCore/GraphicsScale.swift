/// The dvips graphics driver writes a decimal factor and a matching reciprocal
/// expression. Preserve the actual operands. Rounding through Double can both
/// change half-sp placements and silently identify two different factors.
struct GraphicsScale: Sendable, Equatable {
    let numerator: Int64
    let denominator: Int64

    init?(_ text: String) {
        var digits = text.utf8[...]
        if digits.first == 43 { digits = digits.dropFirst() }
        let pieces = digits.split(separator: 46, omittingEmptySubsequences: false)
        guard (1...2).contains(pieces.count),
              pieces.allSatisfy({ $0.allSatisfy { (48...57).contains($0) } }) else { return nil }
        var fraction = pieces.count == 1 ? digits.prefix(0) : pieces[1]
        while fraction.last == 48 { fraction = fraction.dropLast() }
        guard fraction.count <= 18,
              let number = Int64(String(decoding: Array(pieces[0]) + fraction, as: UTF8.self)), number > 0 else { return nil }
        let base = fraction.reduce(Int64(1)) { value, _ in value * 10 }
        var a = number, b = base
        while b != 0 { (a, b) = (b, a % b) }
        numerator = number / a
        denominator = base / a
    }
}

extension GlyphRun {
    /// A physical size is used for TFM lookup even when the original font
    /// was selected at an ordinary text size. Check after each scaling step.
    static func checkedFontSize(_ value: Int64) throws -> Int64 {
        guard (1..<(1 << 27)).contains(value) else {
            throw BarenError("Physical font size outside the TFM scaling range (under 2048 pt)")
        }
        return value
    }
}

/// A positive uniform scale commutes with a quarter turn. A single common
/// denominator for the linear part and both offsets keeps nested transforms
/// exact until an absolute point or a length is placed in the page IR.
struct PageGraphicsTransform {
    private(set) var turn = QuarterTurn.zero
    private var n: Int64 = 1, d: Int64 = 1
    private var x: Int64 = 0, y: Int64 = 0

    private func checked(_ result: (partialValue: Int64, overflow: Bool)) throws -> Int64 {
        guard !result.overflow else { throw BarenError("Graphics transform exceeds exact arithmetic range") }
        return result.partialValue
    }

    private func product(_ a: Int64, _ b: Int64) throws -> Int64 {
        try checked(a.multipliedReportingOverflow(by: b))
    }

    private func sum(_ a: Int64, _ b: Int64) throws -> Int64 {
        try checked(a.addingReportingOverflow(b))
    }

    private func projected(_ raw: Int64, offset: Int64 = 0) throws -> Int64 {
        let v = try sum(product(n, raw), offset)
        let (whole, remainder) = v.quotientAndRemainder(dividingBy: d)
        let result = abs(remainder) > (d - 1) / 2 ? whole + (remainder < 0 ? -1 : 1) : whole
        guard Int32(exactly: result) != nil else {
            throw BarenError("Graphics transform exceeds the physical coordinate range")
        }
        return result
    }

    func displacement(_ value: Int64) throws -> Int64 {
        try projected(value)
    }

    func length(_ value: Int64) throws -> Int64 {
        let result = try projected(value)
        guard value == 0 || result != 0 else { throw BarenError("Graphics dimension below one scaled point") }
        return result
    }

    func imageLength(_ length: Double) throws -> Int64 {
        let result = (length * Double(n) / Double(d)).rounded()
        guard result >= 0, result < 1_073_741_824, length == 0 || result != 0 else {
            throw BarenError("PDF image stroke outside the supported size range")
        }
        return Int64(result)
    }

    func imagePoint(_ point: (Double, Double)) throws -> PageImage.Point {
        let turned = PDFRasterMatrix.rotate(turn).point(point.0, point.1)
        func component(_ coordinate: Double, plus offset: Int64) throws -> Int64 {
            let value = ((coordinate * Double(n) + Double(offset)) / Double(d)).rounded()
            guard abs(value) < 1_073_741_824 else { throw BarenError("PDF image outside the TeX coordinate range") }
            return Int64(value)
        }
        return try PageImage.Point(xSP: component(turned.0, plus: x), ySP: component(turned.1, plus: y))
    }

    func point(_ px: Int64, _ py: Int64) throws -> (x: Int64, y: Int64) {
        let v = turn.vector(px, py)
        return try (projected(v.x, offset: x), projected(v.y, offset: y))
    }

    func followed(by next: QuarterTurn, about px: Int64, _ py: Int64) throws -> Self {
        let combined = QuarterTurn(rawValue: (turn.rawValue + next.rawValue) % 4)!
        let old = turn.vector(px, py), new = combined.vector(px, py)
        return try Self(turn: combined, n: n, d: d,
                        x: sum(x, product(n, old.x - new.x)), y: sum(y, product(n, old.y - new.y)))
    }

    func followed(by scale: GraphicsScale, about px: Int64, _ py: Int64) throws -> Self {
        let p = turn.vector(px, py)
        let factor = try product(n, scale.denominator - scale.numerator)
        func translated(_ offset: Int64, _ value: Int64) throws -> Int64 {
            try sum(product(offset, scale.denominator), product(value, factor))
        }
        let num = try product(n, scale.numerator), den = try product(d, scale.denominator)
        let tx = try translated(x, p.x), ty = try translated(y, p.y)
        // Cancel factors common to all components, including translations.
        var divisor = den
        for value in [num, tx, ty] {
            var rest = value % divisor
            while rest != 0 { (divisor, rest) = (rest, divisor % rest) }
            divisor = abs(divisor)
        }
        return Self(turn: turn, n: num / divisor, d: den / divisor, x: tx / divisor, y: ty / divisor)
    }

    // The origin of a set-origin PDF literal is a page point. Rotate
    // about that point, then add the page-space part of the composed CTM.
    func translated(byX dx: Int64, y dy: Int64) throws -> Self {
        try Self(turn: turn, n: n, d: d, x: sum(x, product(d, dx)), y: sum(y, product(d, dy)))
    }

    func rule(_ rule: PageRule) throws -> PageRule {
        // Map the corner that becomes top left. Round the two lengths
        // independently, just like Reader page scaling.
        let x = try sum(rule.xSP, turn == .left || turn == .half ? rule.widthSP : 0)
        let y = try sum(rule.ySP, turn == .right || turn == .half ? rule.heightSP : 0)
        let p = try point(x, y)
        let swap = turn == .left || turn == .right
        return try PageRule(xSP: p.x, ySP: p.y, widthSP: length(swap ? rule.heightSP : rule.widthSP),
                            heightSP: length(swap ? rule.widthSP : rule.heightSP),
                            fillRGB: rule.fillRGB, fillRGBComponents: rule.fillRGBComponents)
    }

    func glyph(_ run: GlyphRun) throws -> GlyphRun {
        let p = try point(run.xSP, run.ySP)
        let orientation = run.quarterTurns ?? .zero
        let combined = QuarterTurn(rawValue: (turn.rawValue + orientation.rawValue) % 4)!
        // A relative glyph offset is the difference between two absolute
        // origins, measured along the rotated local baseline.
        func offset(_ dx: Int64) throws -> Int64 {
            let local = orientation.vector(dx, 0)
            let q = try point(run.xSP + local.x, run.ySP + local.y)
            switch combined {
            case .zero: return q.x - p.x
            case .left: return p.y - q.y
            case .half: return p.x - q.x
            case .right: return q.y - p.y
            }
        }
        func size(_ value: Int64) throws -> Int64 { try GlyphRun.checkedFontSize(projected(value)) }
        let matrix = run.glyphMatrix?.turned(turn)
        if let matrix { try matrix.checkSize(size(run.sizeSP)) }
        return try GlyphRun(text: run.text, xSP: p.x, ySP: p.y,
            sizeSP: size(run.sizeSP), advanceSP: projected(run.advanceSP),
            role: run.role, link: run.link, source: run.source, fontFace: run.fontFace,
            glyphOffsetsSP: run.glyphOffsetsSP?.map(offset), texFont: run.texFont, texSlot: run.texSlot,
            japaneseFont: run.japaneseFont, inkOffsetSP: run.inkOffsetSP.map(offset),
            japaneseDVICharacter: run.japaneseDVICharacter, outlineSizeSP: run.outlineSizeSP.map(size),
            fillRGB: run.fillRGB, fillRGBComponents: run.fillRGBComponents,
            quarterTurns: combined == .zero || matrix != nil ? nil : combined, glyphMatrix: matrix,
            horizontalPermille: run.horizontalPermille)
    }
}
