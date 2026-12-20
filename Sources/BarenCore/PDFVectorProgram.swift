/// Translate an external figure into the same typed commands that PGF
/// paints. A name has meaning only in this page's own resource dictionary.
struct PDFVectorProgram {
    private struct Colors {
        var fillRGB = false
        var strokeRGB = false
    }
    private let page: PDFVectorPage
    private let source: SourcePoint
    private var input: PDFByteReader
    private var colors = Colors()
    private var stack: [Colors] = []
    private var commands: [PDFDrawing] = []
    private var pathLength = 0
    private var clipPending = false
    private var labelSlots = 0
    private let limit: Int
    static let commandLimit = 150_000

    init(page: PDFVectorPage, at source: SourcePoint, remaining: Int = Self.commandLimit) {
        self.page = page
        self.source = source
        input = PDFByteReader(page.content[...])
        limit = min(Self.commandLimit, remaining)
    }

    mutating func read() throws -> [PDFDrawing] {
        // An included page has its own origin and an implicit form BBox.
        let frame = [Double(page.heightBP), Double(page.widthBP), 0, 0]
        try emit(.save)
        try emit(.geometry(.rectangle(frame)))
        try emit(.clip(evenOdd: false))
        try emit(.geometry(.newPath))
        // As with a PDF Form XObject, uncolored paint inherits the
        // caller's current ink at placement time, not at scan time.
        var values: [Double] = []
        var inLabel = false
        while true {
            input.skipSpace()
            guard !input.bytes.isEmpty else { break }
            let word = try input.token()
            if let number = PDFDrawing.decimal(word) {
                guard values.count < 6 else { throw BarenError("Too many PDF figure operands") }
                values.append(number)
                continue
            }
            if word == "BT" {
                guard !inLabel, values.isEmpty, pathLength == 0 else { throw BarenError("Unexpected PDF figure text") }
                try JobDeadline.check()
                inLabel = true
            } else if word.first == "/" {
                guard values.isEmpty else { throw BarenError("Unexpected PDF resource operands") }
                if inLabel, let font = page.fonts[word] {
                    let text = try PDFVectorText(font: font, input: &input)
                    try paint(text)
                    inLabel = false
                } else {
                    try resource(word)
                }
            } else if inLabel && !["scn", "SCN", "g", "G", "rg", "RG"].contains(word) {
                throw BarenError("Unsupported PDF figure text operation")
            } else if word == "[" {
                guard values.isEmpty else { throw BarenError("Unexpected PDF dash operands") }
                try dash()
            } else {
                try numeric(word, values)
            }
            values.removeAll(keepingCapacity: false)
        }
        guard values.isEmpty, stack.isEmpty, pathLength == 0, !clipPending, !inLabel else {
            throw BarenError("Incomplete PDF figure content")
        }
        try emit(.restore)
        return commands
    }

    private mutating func paint(_ text: PDFVectorText) throws {
        labelSlots += text.placements.count
        guard labelSlots <= 4096 else { throw BarenError("PDF figure label work limit exceeded") }
        for placement in text.placements where !placement.glyph.segments.isEmpty {
            for segment in placement.glyph.segments {
                let points = try text.transform(segment.points, at: placement.offset)
                switch segment.kind {
                case .move: try emit(.geometry(.move(points)))
                case .line: try emit(.geometry(.line(points)))
                case .curve: try emit(.geometry(.curve(points)))
                case .close: try emit(.geometry(.closePath))
                }
            }
            try emit(.paint(.fill, thenStroke: false))
        }
    }

    private mutating func resource(_ name: String) throws {
        switch try input.token() {
        case "gs":
            guard let item = page.alpha[name] else { throw BarenError("Missing PDF graphics state") }
            try emit(.opacity(item.value, stroke: item.stroke))
        case let op where op == "cs" || op == "CS":
            guard name == "/sRGB", page.hasSRGB else { throw BarenError("Missing PDF RGB color space") }
            let stroke = op == "CS"
            if stroke { colors.strokeRGB = true } else { colors.fillRGB = true }
            try emit(.color(RGBComponents(packed: 0), stroke: stroke))
        default: throw BarenError("Unsupported PDF figure resource operation")
        }
    }

    private mutating func dash() throws {
        var pattern: [Double] = []
        while !(try input.consume("]")) {
            guard pattern.count < 256, let length = try PDFDrawing.decimal(input.token()), length >= 0 else {
                throw BarenError("Invalid PDF figure dash array")
            }
            pattern.append(length)
        }
        guard pattern.isEmpty || pattern.contains(where: { $0 > 0 }),
              let phase = try PDFDrawing.decimal(input.token()), phase >= 0 else {
            throw BarenError("Invalid PDF figure dash pattern")
        }
        try input.expect("d")
        try emit(.geometry(.dash(pattern, phase)))
    }

    private mutating func numeric(_ word: String, _ values: [Double]) throws {
        switch word {
        case "scn", "SCN":
            let stroke = word == "SCN"
            guard (stroke ? colors.strokeRGB : colors.fillRGB), values.count == 3,
                  let ink = EngineJob.pdfInk(values) else { throw BarenError("Invalid PDF figure RGB color") }
            try emit(.color(ink, stroke: stroke))
        case "k", "K", "cm":
            throw BarenError("Unsupported PDF figure color or matrix")
        default:
            let op = try PDFDrawing.operation(word, values: values, at: source)
            switch op {
            case .save:
                guard stack.count < 60 else { throw BarenError("PDF figure state limit exceeded") }
                stack.append(colors)
            case .restore:
                guard let prior = stack.popLast() else { throw BarenError("Unbalanced PDF figure restore") }
                colors = prior
            case .color(_, let stroke):
                if stroke { colors.strokeRGB = word == "RG" }
                else { colors.fillRGB = word == "rg" }
            default: break
            }
            try emit(op)
        }
    }

    private mutating func emit(_ op: PDFDrawing) throws {
        guard commands.count < limit else { throw BarenError("PDF figure command limit exceeded") }
        if commands.count.isMultiple(of: 1024) { try JobDeadline.check() }
        if clipPending, op != .geometry(.newPath) { throw BarenError("Expected n after PDF figure clip") }
        switch op {
        case .geometry(.move): pathLength += 1
        case .geometry(.rectangle): pathLength += 5
        case .geometry(.line), .geometry(.curve), .geometry(.closePath):
            guard pathLength > 0 else { throw BarenError("PDF figure path has no current point") }
            pathLength += 1
        case .clip:
            guard pathLength > 0 else { throw BarenError("Empty PDF figure clip") }
            clipPending = true
        case .geometry(.newPath):
            clipPending = false
            pathLength = 0
        case .paint:
            guard pathLength > 0 else { throw BarenError("Empty PDF figure path") }
            pathLength = 0
        default:
            guard pathLength == 0 else { throw BarenError("Unexpected operation in PDF figure path") }
        }
        guard pathLength <= 8192 else { throw BarenError("PDF figure path limit exceeded") }
        commands.append(op)
    }
}
