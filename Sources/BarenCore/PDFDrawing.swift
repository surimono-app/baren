// A deliberately small page-content vocabulary. PDF text, references,
// inline images and arbitrary content never pass through to the renderer.
enum PDFDrawing: Sendable, Equatable {
    case save, restore
    case geometry(PGFCommand)
    case paint(PagePath.Style, thenStroke: Bool)
    case clip(evenOdd: Bool)
    case color(RGBComponents, stroke: Bool)
    // Only a resolved external graphics state can supply these values.
    case opacity(Double, stroke: Bool)
    case hatch(Int, RGBComponents)

    static func parse(_ text: String, at source: SourcePoint) throws -> [PDFDrawing] {
        func error(_ reason: String) -> EngineDiagnostic {
            EngineDiagnostic(point: source, reason: reason)
        }
        guard let tokens = PDFWords.read(text), !tokens.isEmpty else {
            throw error("Invalid PDF drawing literal")
        }
        var commands: [PDFDrawing] = []
        var values: [Double] = [], dash: [Double]?
        var i = 0
        while i < tokens.count {
            let word = tokens[i]
            i += 1
            if let value = decimal(word) {
                guard values.count < 6 else { throw error("PDF drawing operand limit exceeded") }
                values.append(value)
                continue
            }
            if word == "[" {
                guard values.isEmpty, dash == nil, let end = tokens[i...].firstIndex(of: "]"),
                      end - i <= 256 else { throw error("Invalid PDF dash array") }
                let parts = tokens[i..<end].compactMap(decimal)
                guard parts.count == end - i, parts.allSatisfy({ $0 >= 0 }),
                      parts.isEmpty || parts.contains(where: { $0 > 0 }) else {
                    throw error("Invalid PDF dash lengths")
                }
                dash = parts
                i = end + 1
                continue
            }
            guard dash == nil || word == "d" else { throw error("Expected a PDF dash phase and d") }
            let op: PDFDrawing
            switch (word, values.count) {
            case ("d", 1):
                guard let pattern = dash, values[0] >= 0 else { throw error("Invalid PDF dash pattern") }
                op = .geometry(.dash(pattern, values[0]))
                dash = nil
            case ("/pgfprgb", 0):
                guard i + 5 < tokens.count, tokens[i] == "cs", tokens[i+4].first == "/",
                      let name = HatchPattern.number(String(tokens[i+4].dropFirst())), tokens[i+5] == "scn",
                      let r = decimal(tokens[i+1]), let g = decimal(tokens[i+2]), let b = decimal(tokens[i+3]),
                      let ink = EngineJob.pdfInk([r, g, b]) else {
                    throw error("Invalid uncolored PDF hatch selection")
                }
                op = .hatch(name, ink)
                i += 6
            default: op = try operation(word, values: values, at: source)
            }
            values.removeAll(keepingCapacity: false)
            commands.append(op)
        }
        guard values.isEmpty, dash == nil else { throw error("Incomplete PDF drawing operands") }
        return commands
    }

    // Numeric path operators share their operand contract between
    // page literals and the bounded external figure reader.
    static func operation(_ word: String, values: [Double], at source: SourcePoint) throws -> PDFDrawing {
        func error(_ reason: String) -> EngineDiagnostic {
            EngineDiagnostic(point: source, reason: reason)
        }
        let op: PDFDrawing
        switch (word, values.count) {
        case ("q", 0): op = .save
        case ("Q", 0): op = .restore
        case ("m", 2): op = .geometry(.move(values))
        case ("l", 2): op = .geometry(.line(values))
        case ("c", 6): op = .geometry(.curve(values))
        case ("h", 0): op = .geometry(.closePath)
        case ("re", 4):
            // PDF supplies x y width height, pgfe takes h w x y.
            op = .geometry(.rectangle([values[3], values[2], values[0], values[1]]))
        case ("n", 0): op = .geometry(.newPath)
        case ("S", 0): op = .paint(.stroke, thenStroke: false)
        case ("f", 0), ("B", 0): op = .paint(.fill, thenStroke: word == "B")
        case ("f*", 0), ("B*", 0): op = .paint(.evenOdd, thenStroke: word == "B*")
        case ("W", 0), ("W*", 0): op = .clip(evenOdd: word == "W*")
        case ("cm", 6):
            guard values[0] * values[3] != values[1] * values[2] else {
                throw error("Singular PDF transformation")
            }
            op = .geometry(.transform(values))
        case ("w", 1) where values[0] > 0: op = .geometry(.width(values[0]))
        case ("M", 1) where values[0] >= 1: op = .geometry(.miter(values[0]))
        case ("J", 1), ("j", 1):
            guard let n = Int(exactly: values[0]), (0...2).contains(n) else {
                throw error("Invalid PDF line cap or join")
            }
            op = .geometry(word == "J" ? .cap(n) : .join(n))
        case ("g", 1), ("G", 1), ("rg", 3), ("RG", 3), ("k", 4), ("K", 4):
            guard let rgb = EngineJob.pdfInk(values) else { throw error("Invalid PDF drawing color") }
            op = .color(rgb, stroke: word == "G" || word == "RG" || word == "K")
        default: throw error("Unsupported PDF drawing operator or operands: " + word)
        }
        return op
    }

    static func decimal(_ word: String) -> Double? {
        var bytes = word.utf8[...]
        if bytes.first == 43 || bytes.first == 45 { bytes = bytes.dropFirst() }
        let parts = bytes.split(separator: 46, omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ $0.allSatisfy { (48...57).contains($0) } }),
              parts.count == 1 || parts.last?.count ?? 0 <= 12,
              let number = Double(word), abs(number) <= 65_536 else { return nil }
        return number
    }
}
