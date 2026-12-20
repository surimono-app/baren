// Interpret a bounded, declarative subset of EPS in the virtual project.
// Neither the program nor its filename reaches the output interpreter.
struct EPSArtwork {
    let boundingBox: [Double]
    private let drawing: [PDFDrawing]
    private(set) var plot: GnuplotEPS?

    init(_ text: String, at source: SourcePoint) throws {
        func error(_ reason: String) -> EngineDiagnostic { EngineDiagnostic(point: source, reason: reason) }
        if text.hasPrefix(GnuplotEPS.signature) {
            let verified = try GnuplotEPS(text, at: source)
            boundingBox = verified.boundingBox
            plot = verified
            drawing = []
            return
        }
        guard text.utf8.count <= 65_536,
              text.utf8.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || (32...126).contains($0) }) else {
            throw error("Expected bounded ASCII EPS data")
        }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.first == "%!PS-Adobe-3.0 EPSF-3.0" else { throw error("Unsupported EPS header") }
        var box: [Double]?
        var operands: [Double] = []
        var commands: [PDFDrawing] = []
        var header = true, shown = false, ended = false
        var ink: RGBComponents?
        var rectangles = 0
        for raw in lines.dropFirst() {
            let line = raw.drop(while: \.isWhitespace)
            if line.isEmpty { continue }
            guard !ended else { throw error("Unexpected material after EPS end") }
            if line == "%%EOF" {
                ended = true
                continue
            }
            if line.hasPrefix("%%") {
                guard header else { throw error("Unsupported EPS body directive") }
                if line.hasPrefix("%%BoundingBox:") {
                    let words = line.dropFirst("%%BoundingBox:".count).split(whereSeparator: \.isWhitespace)
                    let values = words.compactMap { PDFDrawing.decimal(String($0)) }
                    guard box == nil, words.count == 4, values.count == 4,
                          values[2] > values[0], values[3] > values[1] else {
                        throw error("Invalid EPS bounding box")
                    }
                    box = values
                } else if line == "%%EndComments" {
                    header = false
                } else if !["%%Title:", "%%Creator:", "%%CreationDate:"].contains(where: { line.hasPrefix($0) }) {
                    throw error("Unsupported EPS header directive")
                }
                continue
            }
            for token in line.prefix(while: { $0 != "%" }).split(whereSeparator: \.isWhitespace) {
                header = false
                guard !shown, box != nil, token.utf8.count <= 32, commands.count < 2048 else {
                    throw error("Invalid or oversized EPS program")
                }
                if let number = PDFDrawing.decimal(String(token)) {
                    guard operands.count < 4 else { throw error("Too many EPS operands") }
                    operands.append(number)
                    continue
                }
                let op = String(token)
                switch (op, operands.count) {
                case ("setgray", 1), ("setrgbcolor", 3):
                    guard operands.allSatisfy({ (0...1).contains($0) }) else { throw error("Invalid EPS color") }
                    ink = try RGBComponents(red: operands[0], green: operands.count == 1 ? operands[0] : operands[1],
                                            blue: operands.count == 1 ? operands[0] : operands[2])
                case ("setlinewidth", 1) where operands[0] > 0:
                    commands.append(.geometry(.width(operands[0])))
                case ("rectfill", 4), ("rectstroke", 4):
                    guard let ink, operands[2] > 0, operands[3] > 0, rectangles < 256 else {
                        throw error("Invalid EPS rectangle or missing explicit ink")
                    }
                    let stroke = op == "rectstroke"
                    commands.append(.color(ink, stroke: stroke))
                    commands.append(.geometry(.rectangle([operands[3], operands[2], operands[0], operands[1]])))
                    commands.append(.paint(stroke ? .stroke : .fill, thenStroke: false))
                    rectangles += 1
                case ("showpage", 0):
                    // dvips suppresses the embedded page eject.
                    shown = true
                default:
                    throw error("Unsupported EPS operator or operand count: " + op)
                }
                operands.removeAll(keepingCapacity: true)
            }
        }
        guard let box, ended, operands.isEmpty, rectangles > 0 else {
            throw error("Incomplete EPS drawing")
        }
        boundingBox = box
        drawing = commands
    }

    // One requested dimension preserves the aspect ratio. A graphicx crop
    // may intentionally use a viewport different from the file's BoundingBox.
    func placed(_ viewport: [Double], width: Double?, height: Double?, clip: Bool,
                at source: SourcePoint) throws -> [PDFDrawing] {
        guard plot == nil else {
            throw EngineDiagnostic(point: source, reason: "Gnuplot EPS requires direct dvips placement")
        }
        return try frame(viewport, width: width, height: height, clip: clip, at: source) + drawing + [.restore]
    }

    fileprivate func frame(_ viewport: [Double], width: Double?, height: Double?, clip: Bool,
                           at source: SourcePoint) throws -> [PDFDrawing] {
        guard viewport.count == 4 else { throw EngineDiagnostic(point: source, reason: "Missing EPS viewport") }
        let x = viewport[0], y = viewport[1], w = viewport[2] - x, h = viewport[3] - y
        guard w > 0, h > 0 else { throw EngineDiagnostic(point: source, reason: "Invalid EPS viewport") }
        let sx = width.map { $0 / w } ?? height.map { $0 / h } ?? 1
        let sy = height.map { $0 / h } ?? sx
        guard sx > 0, sy > 0, sx <= 1024, sy <= 1024 else {
            throw EngineDiagnostic(point: source, reason: "EPS scaling outside supported range")
        }
        // dvips @setspecial translates by -llx/-lly only inside its rwi/rhi branches.
        let sized = width != nil || height != nil
        var result: [PDFDrawing] = [.save, .geometry(.transform([
            sx, 0, 0, sy, sized ? -x * sx : 0, sized ? -y * sy : 0
        ]))]
        if clip {
            result += [.geometry(.rectangle([h, w, x, y])), .clip(evenOdd: false), .geometry(.newPath)]
        }
        return result
    }
}

extension EngineJob {
    func epsSpecial(_ payload: String, at point: SourcePoint) throws -> PGFSpecial {
        guard engineProfile == .standard || engineProfile == .dvi, !isPackingRunningHead,
              !isPackingStandardOutputLayer, !inMathMode, try inHorizontalList() else {
            throw fail("EPS inclusion requires a horizontal dvips list", at: point)
        }
        let prefix = "PSfile=\""
        let tail = payload.dropFirst(prefix.count)
        guard payload.utf8.count <= 2048, payload.hasPrefix(prefix),
              let quote = tail.firstIndex(of: "\""), tail[tail.index(after: quote)...].first == " " else {
            throw fail("Expected a quoted EPS project name and viewport", at: point)
        }
        let name = String(tail[..<quote])
        guard name.hasSuffix(".eps"), name.utf8.allSatisfy({ (32...126).contains($0) }),
              !name.contains("\\"), !name.contains(":"), name.utf8.first != 96 else {
            throw fail("Unsupported EPS project name", at: point)
        }
        var options: [String: Double] = [:]
        var clip = false
        for word in tail[tail.index(after: quote)...].split(whereSeparator: \.isWhitespace) {
            if word == "clip", !clip { clip = true; continue }
            let parts = word.split(separator: "=", omittingEmptySubsequences: false)
            guard parts.count == 2, ["llx","lly","urx","ury","rwi","rhi"].contains(String(parts[0])),
                  options[String(parts[0])] == nil, let value = PDFDrawing.decimal(String(parts[1])) else {
                throw fail("Unsupported or repeated EPS placement option", at: point)
            }
            options[String(parts[0])] = value
        }
        let viewport = ["llx","lly","urx","ury"].compactMap { options[$0] }
        guard viewport.count == 4 else { throw fail("Missing EPS viewport", at: point) }
        let (eps, _) = try readProjectEPS(name, at: point)
        // dvips measures rwi and rhi in tenths of a big point.
        let width = options["rwi"].map { $0 / 10 }, height = options["rhi"].map { $0 / 10 }
        if let plot = eps.plot {
            let frame = try eps.frame(viewport, width: width, height: height, clip: clip, at: point)
            return PGFSpecial(body: .gnuplot(plot, frame), source: point)
        }
        let commands = try eps.placed(viewport, width: width, height: height, clip: clip, at: point)
        return PGFSpecial(body: .eps(commands), source: point)
    }

    func readProjectEPS(_ name: String, at point: SourcePoint) throws -> (EPSArtwork, ResolvedInput) {
        let path = try ProjectInputs.relativePath(name)
        guard io.files[path] == nil, io.inherited[path] == nil,
              let input = try virtualSource(name), !input.isDistribution else {
            throw fail("Expected an EPS file in the input project: " + name, at: point)
        }
        let size = input.file.byteCount
        let plot: Bool
        switch input.file {
        case .text(let text), .decodedUTF8(let text, _):
            plot = text.utf8.starts(with: GnuplotEPS.signature.utf8)
        case .bytes: plot = false
        }
        try chargeInput(size, for: plot ? .gnuplot : .eps, at: point)
        // The plot driver, not TeX, expands the geometry. Keep both the
        // parser's read budget and the driver's repeated placement budget.
        if !plot { try spend(size) }
        io.recordInput(input.path)
        let eps = try EPSArtwork(input.text, at: point)
        io.epsPaths.insert(path)
        return (eps, input)
    }
}
