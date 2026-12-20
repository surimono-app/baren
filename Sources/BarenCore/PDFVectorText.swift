/// A simple horizontal PDF text run. The Tm matrix can rotate the run
/// (for example an axis label) without changing the path graphics state.
struct PDFVectorText {
    struct Placement {
        let glyph: PDFVectorGlyph
        let offset: Double
    }
    private let matrix: [Double]
    private let scale: Double
    private(set) var placements: [Placement] = []
    private var position = 0.0

    /// The resource name has already been resolved by this page. Require
    /// an explicit Tf and Tm, one optional show, and no implicit text state
    /// updates that could influence the next object.
    init(font: PDFVectorPage.Font, input: inout PDFByteReader) throws {
        let size = try input.figureNumber()
        guard size > 0 else { throw BarenError("Invalid PDF figure font size") }
        scale = size / 1000
        try input.expect("Tf")
        var m: [Double] = []
        for _ in 0..<6 { m.append(try input.figureNumber()) }
        guard m[0] * m[3] != m[1] * m[2] else { throw BarenError("Singular PDF figure text matrix") }
        matrix = m
        try input.expect("Tm")
        input.skipSpace()
        switch input.bytes.first {
        case 40:
            try show(font, input: &input)
            try input.expect("Tj")
        case 91:
            try input.literal("[")
            var count = 0
            while true {
                input.skipSpace()
                if input.bytes.first == 93 { break }
                guard count < 512 else { throw BarenError("PDF figure text array limit exceeded") }
                if input.bytes.first == 40 {
                    try show(font, input: &input)
                } else {
                    // Positive TJ corrections move subsequent glyphs left.
                    position -= try input.figureNumber()
                }
                count += 1
            }
            try input.literal("]")
            try input.expect("TJ")
        default: break
        }
        try input.expect("ET")
    }

    private mutating func show(_ font: PDFVectorPage.Font, input: inout PDFByteReader) throws {
        try input.literal("(")
        while let first = input.bytes.first {
            _ = try input.take(1)
            if first == 41 { return }
            let code: UInt8
            if first == 92 {
                guard let escaped = input.bytes.first, escaped == 40 || escaped == 41 || escaped == 92 else {
                    throw BarenError("Unsupported PDF figure string escape")
                }
                _ = try input.take(1)
                code = escaped
            } else {
                guard first != 40 else { throw BarenError("Nested PDF figure string") }
                code = first
            }
            guard placements.count < 256 else { throw BarenError("PDF figure label limit exceeded") }
            let glyph = try PDFVectorGlyph.find(code, in: font)
            placements.append(Placement(glyph: glyph, offset: position))
            position += Double(glyph.advance)
        }
        throw BarenError("Unterminated PDF figure string")
    }

    func transform(_ points: [Double], at offset: Double) throws -> [Double] {
        var result: [Double] = []
        for i in stride(from: 0, to: points.count, by: 2) {
            let u = (points[i] + offset) * scale, v = points[i + 1] * scale
            let x = matrix[0] * u + matrix[2] * v + matrix[4]
            let y = matrix[1] * u + matrix[3] * v + matrix[5]
            guard abs(x) <= 65_536, abs(y) <= 65_536 else { throw BarenError("PDF figure label out of range") }
            result.append(x)
            result.append(y)
        }
        return result
    }
}

private extension PDFByteReader {
    mutating func figureNumber() throws -> Double {
        guard let value = try PDFDrawing.decimal(token()) else { throw BarenError("Expected PDF figure number") }
        return value
    }
}
