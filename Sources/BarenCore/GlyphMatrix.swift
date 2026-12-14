/// A PGF text box can aim individual encoded glyphs along a curve. The first
/// column (x, y) is the baseline vector in the page's downward coordinates.
/// The other column is (-y, x). Keep the actual driver coefficients, including
/// their small length changes, rather than estimating an angle from them.
public struct GlyphMatrix: Codable, Equatable, Sendable {
    public let x, y: Double

    // Exact axis turns keep the existing quarterTurns encoding. The scope
    // here is an oblique baseline with the same scale on both axes.
    var valid: Bool {
        // Bound the maximum stretch independently of the angle. The
        // diagonal (1,1) is the largest supported baseline length.
        x != 0 && y != 0 && x * x + y * y <= 2
    }

    func checkSize(_ size: Int64) throws {
        let extent = Double(size) * (x * x + y * y).squareRoot()
        guard valid, extent >= 1, extent < Double(1 << 27) else {
            throw BarenError("Invalid oblique glyph dimensions")
        }
    }

    func turned(_ turn: QuarterTurn) -> Self {
        let p = turn.vector(1, 0)
        return Self(x: Double(p.x) * x - Double(p.y) * y,
                    y: Double(p.y) * x + Double(p.x) * y)
    }

    func place(_ run: GlyphRun, about origin: (x: Int64, y: Int64),
               translation: (x: Double, y: Double)) throws -> GlyphRun {
        guard run.texFont != nil, run.texSlot != nil,
              run.japaneseFont == nil, run.inkOffsetSP == nil, run.glyphOffsetsSP == nil,
              run.link == nil, run.quarterTurns == nil, run.glyphMatrix == nil else {
            throw BarenError("An oblique PGF text box requires individual encoded glyphs")
        }
        try checkSize(run.sizeSP)
        let u = Double(run.xSP - origin.x), v = Double(run.ySP - origin.y)
        func coordinate(_ delta: Double, at pivot: Int64, bp: Double) throws -> Int64 {
            let value = (delta + bp * PGFDriver.spPerBP).rounded()
            guard abs(value) <= 1_073_741_823,
                  let result = Int32(exactly: pivot + Int64(value)) else {
                throw BarenError("PGF glyph outside the physical coordinate range")
            }
            return Int64(result)
        }
        let px = try coordinate(x * u - y * v, at: origin.x, bp: translation.x)
        let py = try coordinate(y * u + x * v, at: origin.y, bp: translation.y)
        var result = run.offset(byX: px - run.xSP, y: py - run.ySP)
        result.glyphMatrix = self
        return result
    }
}
