// PGF's dvips protocol uses a small stack language. Decode only its drawing
// vocabulary, never pass user input to a PostScript interpreter.
package struct PGFSpecial: Sendable, Equatable {
    enum Body: Sendable, Equatable {
        case setup(Int)
        indirect case hatchDeclaration(Int, HatchPattern)
        case origin
        case resetTextColorProcedures
        case begin, end
        case object(Int, [PGFCommand])
        case draw([PGFCommand])
        case pdfLiteral([PDFDrawing])
        case eps([PDFDrawing])
        indirect case gnuplot(GnuplotEPS, [PDFDrawing])
        case pageTransform(GraphicsTransformSpecial)
        case pdfImage(PDFImageBox)
    }
    let body: Body
    let source: SourcePoint

    var isPagePlacement: Bool {
        switch body {
        case .pageTransform: return true
        case .pdfImage(let image): return image.vector == nil
        default: return false
        }
    }
    var isPageTransform: Bool { if case .pageTransform = body { return true }; return false }

    static func layerDeclaration(_ payload: String, at source: SourcePoint) throws -> PGFSpecial? {
        if let index = PGFStandardPrologs.index(of: payload) {
            return Self(body: .setup(index), source: source)
        }
        let text = payload.drop(while: { $0.isWhitespace })
        guard text.hasPrefix("ps:"),
              let (id, cell) = try HatchPattern.postScript(PGFParser(source: source).tokens(text.dropFirst(3)))
        else { return nil }
        return Self(body: .hatchDeclaration(id, cell), source: source)
    }

    static func parse(_ payload: String, at source: SourcePoint) throws -> PGFSpecial? {
        if let transform = try GraphicsTransformSpecial.parse(payload, at: source) {
            return Self(body: .pageTransform(transform), source: source)
        }
        let text = payload.drop(while: { $0.isWhitespace })
        func node(_ body: Body) -> PGFSpecial { Self(body: body, source: source) }
        let parser = PGFParser(source: source)
        if text.hasPrefix("!") {
            guard text.dropFirst().drop(while: { $0.isWhitespace }).hasPrefix("/pgf") else { return nil }
            let tokens = try parser.tokens(text.dropFirst())
            guard tokens.count >= 8, tokens[0].first == "/", let id = parser.objectID(tokens[0].dropFirst()),
                  tokens[1...3].elementsEqual(["{","gsave","exec"]),
                  tokens.suffix(4).elementsEqual(["grestore","}","bind","def"]) else {
                throw parser.error("Unsupported PGF object declaration")
            }
            return node(.object(id, try parser.commands(tokens.dropFirst(4).dropLast(4), inObject: true)))
        }
        let trimmed = text.prefix(while: { !$0.isWhitespace })
        let isStandalone = text.dropFirst(trimmed.count).allSatisfy(\.isWhitespace)
        if isStandalone, trimmed == "ps:" { return node(.origin) }
        if isStandalone, trimmed == "ps::[begin]" { return node(.begin) }
        if isStandalone, trimmed == "ps::[end]" { return node(.end) }
        // In box mode pgfsys-dvips.def's \pgfsys@invoke uses one colon.
        // Accept only the paired empty definitions emitted by
        // \pgfsysps@color@resetnow, with optional trailing ASCII spaces.
        let reset = "ps: /pgfsc{}def/pgffc{}def"
        if text.hasPrefix(reset), text.dropFirst(reset.count).allSatisfy({ $0 == " " }) {
            return node(.resetTextColorProcedures)
        }
        guard text.hasPrefix("ps::") else { return nil }
        let tokens = try parser.tokens(text.dropFirst(4))
        guard !tokens.isEmpty else { throw parser.error("Empty PGF instruction") }
        return node(.draw(try parser.commands(tokens[...], inObject: false)))
    }
}

enum PGFCommand: Sendable, Equatable {
    case open, close
    case beginTextBox, endTextBox
    case save(Bool), restore(Bool)
    case move([Double]), line([Double]), curve([Double]), rectangle([Double]), closePath, newPath
    case paint(PagePath.Style), clip(Bool)
    case width(Double), cap(Int), join(Int), miter(Double), dash([Double], Double)
    case color(RGBComponents), useColor(Bool), defineColor(stroke: Bool, rgb: RGBComponents?)
    case defineHatch(Int, RGBComponents)
    case transform([Double])
    case callback([PGFCommand]), call(Int)
}

private struct PGFParser {
    let source: SourcePoint

    func error(_ message: String) -> EngineDiagnostic { EngineDiagnostic(point: source, reason: message) }
    func objectID(_ name: Substring) -> Int? {
        let digits = name.dropFirst(3)
        guard name.hasPrefix("pgf"), !digits.isEmpty, digits.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              let id = Int(digits), (1...65535).contains(id), String(id) == digits else { return nil }
        return id
    }

    func tokens(_ text: Substring) throws -> [String] {
        guard text.utf8.count <= 32768 else { throw error("PGF special exceeds size limit") }
        var result: [String] = [], word = ""
        for c in text {
            if c.isWhitespace || "{}[]".contains(c) {
                if !word.isEmpty { result.append(word); word = "" }
                if !c.isWhitespace { result.append(String(c)) }
            } else { word.append(c) }
        }
        if !word.isEmpty { result.append(word) }
        guard result.count <= 4096 else { throw error("PGF special exceeds token limit") }
        return result
    }

    func commands(_ words: ArraySlice<String>, inObject: Bool) throws -> [PGFCommand] {
        var result: [PGFCommand] = [], numbers: [Double] = [], array: [Double]?
        var index = words.startIndex
        func take(_ count: Int) throws -> [Double] {
            guard numbers.count == count else { throw error("Invalid PGF operand count") }
            defer { numbers.removeAll(keepingCapacity: true) }
            return numbers
        }
        func rgb(_ values: [Double]) throws -> RGBComponents {
            guard values.allSatisfy({ (0...1).contains($0) }) else { throw error("Invalid PGF color") }
            let channels: [Double]
            switch values.count {
            case 1: channels = Array(repeating: values[0], count: 3)
            case 3: channels = values
            case 4: channels = values.prefix(3).map { max(0, 1 - $0 - values[3]) }
            default: throw error("Invalid PGF color component count")
            }
            // The pinned PostScript/PDF engines retain binary32 real color
            // operands. Preserve them through Page IR instead of quantizing
            // every paint to eight-bit RGB. General CMYK color management is
            // still outside this bounded RGB/gray path.
            if values.count == 4 {
                return RGBComponents(packed: channels.reduce(0) { ($0 << 8) | Int(($1 * 255).rounded()) })
            }
            return try RGBComponents(red: Double(Float(channels[0])),
                                     green: Double(Float(channels[1])), blue: Double(Float(channels[2])))
        }
        while index < words.endIndex {
            let word = words[index]
            index += 1
            if let n = Double(word), n.isFinite, abs(n) <= 65536 {
                guard numbers.count < 256 else { throw error("PGF operand limit exceeded") }
                numbers.append(n)
                continue
            }
            if word == "[" {
                guard array == nil, numbers.isEmpty, let close = words[index...].firstIndex(of: "]"),
                      close - index <= 256 else { throw error("Invalid PGF numeric array") }
                let values = words[index..<close].compactMap(Double.init)
                guard values.count == close-index, values.allSatisfy({ $0.isFinite && abs($0) <= 65536 }) else {
                    throw error("Invalid PGF array value")
                }
                array = values; index = close + 1
                continue
            }
            if array != nil && word != "setdash" && word != "concat" { throw error("Unsupported PGF array operation") }
            let op: PGFCommand
            switch word {
            case "moveto": op = .move(try take(2))
            case "lineto": op = .line(try take(2))
            case "curveto": op = .curve(try take(6))
            case "pgfe": op = .rectangle(try take(4))
            case "translate":
                let v = try take(2); op = .transform([1,0,0,1,v[0],v[1]])
            case "concat":
                guard let m = array, m.count == 6 else { throw error("Expected six PGF transformation values") }
                array = nil; op = .transform(m)
            case "pgfw", "setlinewidth":
                let v = try take(1)[0]
                guard v > 0 else { throw error("Unsupported PGF device hairline or negative width") }
                op = .width(v)
            case "setlinecap", "setlinejoin":
                guard let v = Int(exactly: try take(1)[0]), (0...2).contains(v) else { throw error("Invalid PGF line style") }
                op = word == "setlinecap" ? .cap(v) : .join(v)
            case "setmiterlimit":
                let v = try take(1)[0]; guard v >= 1 else { throw error("Invalid PGF miter limit") }; op = .miter(v)
            case "setdash":
                guard let values = array, values.allSatisfy({ $0 >= 0 }), values.isEmpty || values.contains(where: { $0 > 0 }) else {
                    throw error("Invalid PGF dash pattern")
                }
                array = nil; op = .dash(values, try take(1)[0])
            case "setgray", "setrgbcolor", "setcmykcolor":
                op = .color(try rgb(take(word == "setgray" ? 1 : word == "setrgbcolor" ? 3 : 4)))
            case "pgfo": op = .open
            case "pgfc": op = .close
            case "pgfs", "pgfr":
                guard !inObject else { throw error("PGF text-box protocol inside an object is unsupported") }
                op = word == "pgfs" ? .beginTextBox : .endTextBox
            case "gsave", "save": op = .save(word == "gsave")
            case "grestore", "restore": op = .restore(word == "grestore")
            case "pgfsc", "pgffc": op = .useColor(word == "pgfsc")
            case "closepath": op = .closePath
            case "newpath": op = .newPath
            case "pgfstr", "stroke": op = .paint(.stroke)
            case "pgffill", "fill": op = .paint(.fill)
            case "pgfeofill", "eofill": op = .paint(.evenOdd)
            case "clip", "eoclip": op = .clip(word == "eoclip")
            case "/pgfsmaskinplace":
                // The dvips driver wraps a clip in this guard so it does not
                // alter an active soft mask. Soft-mask setup is unsupported.
                let prefix = ["dup", "where", "{", "exch", "get", "}", "{", "pop", "false", "}", "ifelse", "not", "{"]
                let tail = words[index...].dropFirst(prefix.count)
                guard words[index...].starts(with: prefix), let clip = tail.first, ["clip", "eoclip"].contains(clip),
                      tail.dropFirst().starts(with: ["}", "if"]) else { throw error("Unsupported PGF mask condition") }
                index += prefix.count + 3
                op = .clip(clip == "eoclip")

            case "/pgfsc", "/pgffc", "{":
                guard !inObject, numbers.isEmpty else { throw error("Unsupported nested PGF procedure") }
                if word != "{" {
                    guard index < words.endIndex, words[index] == "{" else { throw error("Invalid PGF color procedure") }
                    index += 1
                }
                guard let close = words[index...].firstIndex(of: "}") else { throw error("Unclosed PGF procedure") }
                if word == "/pgffc", close - index == 4,
                   let id = HatchPattern.number(words[close - 1]) {
                    let values = words[index..<(close - 1)].compactMap(PDFDrawing.decimal)
                    guard values.count == 3, close + 1 < words.endIndex, words[close + 1] == "def" else {
                        throw error("Invalid PGF hatch procedure")
                    }
                    op = .defineHatch(id, try rgb(values))
                    index = close + 2
                    break
                }
                let body = try commands(words[index..<close], inObject: true)
                index = close + 1
                if word == "{" { op = .callback(body) }
                else {
                    guard index < words.endIndex, words[index] == "def" else { throw error("Expected PGF color definition") }
                    index += 1
                    if body.isEmpty { op = .defineColor(stroke: word == "/pgfsc", rgb: nil) }
                    else if body.count == 1, case let .color(value) = body[0] { op = .defineColor(stroke: word == "/pgfsc", rgb: value) }
                    else { throw error("Unsupported PGF color procedure") }
                }
            default:
                guard !inObject, let id = objectID(word[...]) else { throw error("Unsupported PGF drawing operator: " + String(word.prefix(64))) }
                op = .call(id)
            }
            guard numbers.isEmpty else { throw error("Unexpected PGF operands before " + word) }
            if inObject, op == .open || op == .close { throw error("Unexpected picture boundary inside PGF procedure") }
            result.append(op)
        }
        guard numbers.isEmpty, array == nil else { throw error("Unconsumed PGF operands") }
        return result
    }
}
