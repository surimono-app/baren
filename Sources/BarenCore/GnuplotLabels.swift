/// Enhanced text gives each span its own font, baseline and advance flag.
/// Ordinary Lshow/Rshow/Cshow depend on implicit font state and are rejected.
extension GnuplotDrawing {
    private struct Span {
        let glyphs: [PDFVectorGlyph]
        let scale: Double
        let rise: Double
        let width: Double
        let mode: Int
    }

    private mutating func readSpan() throws -> Span {
        try cursor.require("[")
        let name = String(decoding: try cursor.literal(), as: UTF8.self)
        let size = try cursor.number()
        let rise = try cursor.number()
        let advance = try cursor.word()
        try cursor.require("true")
        let mode = try cursor.number()
        guard name == "Helvetica" || name == "Arial", size > 0, size <= 1000, abs(rise) <= 1000,
              (mode == 0 || mode == 1 && rise == 0) && advance == "true" || mode == 2 && advance == "false"
        else { throw cursor.error("Unsupported Gnuplot label span") }
        let codes = try cursor.literal()
        try cursor.require("]")
        // Use the same Helvetica metrics and renamed Heros contours as the
        // vector PDF reader for both sans-serif names. No host font lookup.
        let glyphs = try codes.map { try PDFVectorGlyph.find($0, in: .helvetica) }
        let width = Double(glyphs.reduce(0) { $0 + $1.advance }) * (size / 1000)
        return Span(glyphs: glyphs, scale: size / 1000, rise: rise, width: width, mode: Int(mode))
    }

    mutating func label(at point: (x: Double, y: Double), rotated: Bool) throws {
        let cosine: Double, sine: Double
        if rotated {
            try cursor.require("gsave", "translate")
            switch try cursor.number() {
            case 90, -270: (cosine, sine) = (0, 1)
            case 30: (cosine, sine) = (0.8660254037844386, 0.5)
            case 40: (cosine, sine) = (0.766044443118978, 0.6427876096865394)
            default: throw cursor.error("Unsupported Gnuplot label angle")
            }
            try cursor.require("rotate", "0", "0", "moveto", "[")
        } else { (cosine, sine) = (1, 0) }
        var spans: [Span] = []
        var width = 0.0, count = 0
        while cursor.peek() == 91 {
            let span = try readSpan()
            count += span.glyphs.count
            guard count <= 256, spans.count < 64, (spans.last?.mode == 1) == (span.mode == 2) else {
                throw cursor.error("Invalid or excessive Gnuplot label spans")
            }
            spans.append(span)
            if span.mode != 2 { width += span.width }
        }
        guard let stroke, !spans.isEmpty, spans.last?.mode != 1 else { throw cursor.error("Incomplete Gnuplot label") }
        try cursor.require("]")
        let baseline = try cursor.number()
        var x: Double
        switch try cursor.word() {
        case "MLshow": x = 0
        case "MRshow": x = -width
        case "MCshow": x = -width / 2
        default: throw cursor.error("Unsupported Gnuplot label alignment")
        }
        if rotated { try cursor.require("grestore") }
        commands += [.save, .geometry(.transform([cosine, sine, -sine, cosine, point.x, point.y])),
                     .color(stroke.ink, stroke: false)]
        var overlay = 0.0
        for span in spans {
            // Mode 1 advances once, mode 2 centers over that width without
            // disturbing the position of the next normally advancing span.
            var offset = span.mode == 2 ? overlay - span.width / 2 : x
            let y = baseline + span.rise
            if span.mode == 1 { overlay = x + span.width / 2 }
            if span.mode != 2 { x += span.width }
            for glyph in span.glyphs {
                if !glyph.segments.isEmpty {
                    guard commands.count + glyph.segments.count < Self.commandLimit else { throw cursor.error("Excessive plot text") }
                    for segment in glyph.segments {
                        let points = segment.points.enumerated().map { i, v in
                            (i.isMultiple(of: 2) ? offset : y) + v * span.scale
                        }
                        switch segment.kind {
                        case .move: commands.append(.geometry(.move(points)))
                        case .line: commands.append(.geometry(.line(points)))
                        case .curve: commands.append(.geometry(.curve(points)))
                        case .close: commands.append(.geometry(.closePath))
                        }
                    }
                    commands.append(.paint(.fill, thenStroke: false))
                }
                offset += Double(glyph.advance) * span.scale
            }
        }
        commands.append(.restore)
    }
}
