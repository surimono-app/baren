import BarenParagraph

/// NFSS chooses the encoding for each text command independently of the
/// surrounding OT1 font. The encoding and slot determine the physical glyph.
package enum StockTextEncoding: Equatable, Sendable {
    case oml, oms, ts1, amsa, icon, euler, lms, newTXLettersA
    case newTXCompanion(font: String, sizeSP: Int64)
    case psnfssMathSymbol(font: String, sizeSP: Int64)
    case psnfssCompanion(font: String, sizeSP: Int64)
}

extension BarenFontFace {
    var psnfssFamily: String? {
        switch self {
        case .psnfss: return "ptm"
        case .psnfssCourier: return "pcr"
        case .psnfssHelvetica: return "phv"
        default: return nil
        }
    }
}

struct EncodedTextSymbol: Sendable {
    let encoding: StockTextEncoding
    let slot: UInt8
    let text: String

    init(slot: UInt8, text: String, encoding: StockTextEncoding = .ts1) {
        self.encoding = encoding
        self.slot = slot
        self.text = text
    }

    static let wrappers: [String: String] = [
        "$": "textdollar", "pounds": "textsterling", "S": "textsection", "P": "textparagraph",
        "dag": "textdagger", "ddag": "textdaggerdbl", "copyright": "textcopyright",
        "{": "textbraceleft", "}": "textbraceright", "_": "textunderscore", "ldots": "textellipsis"
    ]
    static let composites: Set<String> = ["textunderscore", "textvisiblespace", "textellipsis"]

    static let named: [String: Self] = {
        var symbols = TextCompanion.named
        func add(_ encoding: StockTextEncoding, _ slot: UInt8, _ text: String, _ names: String...) {
            for name in names { symbols[name] = Self(slot: slot, text: text, encoding: encoding) }
        }
        add(.oms, 102, "{", "textbraceleft")
        add(.oms, 103, "}", "textbraceright")
        add(.oms, 106, "|", "textbar")
        add(.oms, 110, "\\", "textbackslash")
        add(.oml, 60, "<", "textless")
        add(.oml, 62, ">", "textgreater")
        return symbols
    }()

    static let commandNames = Set(named.keys).union(wrappers.keys).union(composites).union(OT1TextAccent.commands.keys).union(OT1TextAccent.symbols.keys)

    // ts1cmr.fd keeps the current series and shape when changing encoding.
    // Only the four companions below have metrics and display assets here.
    static func ecCompanion(_ name: String) -> (series: String, shape: String, face: BarenFontFace)? {
        guard ECTextFonts.names.contains(name) else { return nil }
        switch name.prefix(4) {
        case "ecrm": return ("m", "n", .regular)
        case "ecti": return ("m", "it", .italic)
        case "ecsl": return ("m", "sl", .slanted)
        case "ecbx": return ("bx", "n", .bold)
        default: return nil
        }
    }

    func glyph(face: BarenFontFace, at size: Int64) throws -> EncodedTextGlyph {
        if encoding == .lms || encoding == .newTXLettersA {
            guard case .computerModern(let name) = face,
                  (encoding == .lms ? NewTXFonts.symbolFonts.contains(name) : name == "ntxmia"),
                  NewTXFonts.character(in: name, slot: slot) == text,
                  let metrics = try NewTXFonts.lookup(name),
                  let width = metrics.width(of: slot, at: size),
                  let height = metrics.height(of: slot, at: size),
                  let depth = metrics.depth(of: slot, at: size) else {
                throw BarenError("Unavailable NewTX math font or slot")
            }
            return EncodedTextGlyph(font: name, slot: slot, text: text, width: width, height: height,
                                    depth: depth, ot1ItalicCorrection: metrics.italicCorrection(of: slot, at: size))
        }
        if case let .psnfssCompanion(name, companionSize) = encoding {
            return try PSNFSSCompanion.glyph(self, name: name, family: face.psnfssFamily, size: companionSize)
        }
        if case let .psnfssMathSymbol(name, symbolSize) = encoding {
            let letters = (slot == 60 || slot == 62) && name.hasPrefix("cmmi")
            let symbols = [102, 103, 106, 110].contains(slot) &&
                (name.hasPrefix("cmsy") || name.hasPrefix("cmbsy"))
            guard face.psnfssFamily != nil, !face.isCork, letters || symbols,
                  (1..<(1 << 27)).contains(symbolSize),
                  let metrics = try MathFont.catalog.get()[name],
                  let width = metrics.width(of: slot, at: symbolSize),
                  let height = metrics.height(of: slot, at: symbolSize),
                  let depth = metrics.depth(of: slot, at: symbolSize) else {
                throw BarenError("Unavailable PSNFSS math symbol font or slot")
            }
            return EncodedTextGlyph(font: name, slot: slot, text: text, width: width, height: height,
                                    depth: depth, explicitSize: symbolSize)
        }
        if case let .newTXCompanion(name, companionSize) = encoding {
            guard case .computerModern(let surrounding) = face,
                  NewTXFonts.termesEncoding(of: surrounding) != nil,
                  NewTXFonts.companion.contains(name), (1..<(1 << 27)).contains(companionSize),
                  let metrics = try NewTXFonts.lookup(name),
                  let width = metrics.width(of: slot, at: companionSize),
                  let height = metrics.height(of: slot, at: companionSize),
                  let depth = metrics.depth(of: slot, at: companionSize) else {
                throw BarenError("Unavailable NewTX TS1 companion or slot")
            }
            return EncodedTextGlyph(font: name, slot: slot, text: text, width: width, height: height,
                                    depth: depth, explicitSize: companionSize)
        }
        if encoding == .euler {
            let selected = try StockTextFace.select(face, at: size)
            guard EulerRomanText.names.contains(selected.name),
                  let width = selected.metrics.width(of: slot, at: size),
                  let height = selected.metrics.height(of: slot, at: size),
                  let depth = selected.metrics.depth(of: slot, at: size) else { throw BarenError("Unavailable Euler Roman slot") }
            return EncodedTextGlyph(font: selected.name, slot: slot, text: text, width: width, height: height, depth: depth,
                                    ot1ItalicCorrection: selected.metrics.italicCorrection(of: slot, at: size),
                                    followingKernSlot: slot)
        }
        if encoding == .icon || FontAwesomeFree.names.contains(face.rawValue) {
            guard encoding == .icon, FontAwesomeFree.names.contains(face.rawValue),
                  slot == FontAwesomeFree.circle,
                  let metrics = try StockTextFace.catalog.get()[face.rawValue]?.metrics,
                  let width = metrics.width(of: slot, at: size),
                  let height = metrics.height(of: slot, at: size),
                  let depth = metrics.depth(of: slot, at: size) else {
                throw BarenError("Unavailable Font Awesome symbol")
            }
            return EncodedTextGlyph(font: face.rawValue, slot: slot, text: text,
                                    width: width, height: height, depth: depth)
        }
        if face == TXTextRing.face {
            let selected = try StockTextFace.select(face, at: size)
            guard encoding == .oms, slot == TXTextRing.slot,
                  let width = selected.metrics.width(of: slot, at: size),
                  let height = selected.metrics.height(of: slot, at: size),
                  let depth = selected.metrics.depth(of: slot, at: size) else {
                throw BarenError("Unavailable TX symbol slot")
            }
            return EncodedTextGlyph(font: selected.name, slot: slot, text: text, width: width, height: height, depth: depth)
        }
        if encoding == .amsa {
            guard slot == 3, case .computerModern(let name) = face,
                  StockTextFace.amsTextNames.contains(name),
                  let metrics = try MathFont.catalog.get()[name],
                  let width = metrics.width(of: slot, at: size),
                  let height = metrics.height(of: slot, at: size),
                  let depth = metrics.depth(of: slot, at: size) else {
                throw BarenError("Unavailable AMSa text font or slot")
            }
            return EncodedTextGlyph(font: name, slot: slot, text: text, width: width, height: height, depth: depth,
                                    ot1ItalicCorrection: metrics.italicCorrection(of: slot, at: size))
        }
        if encoding == .ts1, case .computerModern(let name) = face,
           let companion = Self.ecCompanion(name) {
            return try TextCompanion.glyph(self, face: companion.face, at: size)
        }
        guard !face.hasDeclaredSize else { throw BarenError("Encoded text symbols in this NFSS family are unsupported") }
        if encoding == .ts1 { return try TextCompanion.glyph(self, face: face, at: size) }
        guard let index = TextCompanion.sizes.firstIndex(of: size) else { throw BarenError("Unsupported stock symbol size") }
        let family = encoding == .oml ? (face == .bold ? "cmmib" : "cmmi") : (face == .bold ? "cmbsy" : "cmsy")
        let design: Int
        if index < 5 { design = index + 5 }
        else if encoding == .oml && face != .bold && index >= 7 { design = 12 }
        else { design = 10 }
        let name = family + String(design)
        guard let metrics = try MathFont.catalog.get()[name] else { throw BarenError("Missing stock symbol TFM: " + name) }
        guard let w = metrics.width(of: slot, at: size), let h = metrics.height(of: slot, at: size),
              let d = metrics.depth(of: slot, at: size) else { throw BarenError("Missing symbol in " + name) }
        return EncodedTextGlyph(font: name, slot: slot, text: text, width: w, height: h, depth: d)
    }
}

struct EncodedTextGlyph {
    enum SpaceFactorMode {
        case character, accentBase, reset
    }
    let font: String
    let slot: UInt8
    let text: String
    let width: Int64
    let height: Int64
    let depth: Int64
    struct Overprint {
        let slot: UInt8
        let x, y, width: Int64
        var font: String? = nil
        var size: Int64? = nil
        var afterBase = false
    }
    var explicitSize: Int64? = nil
    var overprint: Overprint? = nil
    // An empty ooalign can paint a centered glyph while advancing zero sp.
    var originX: Int64 = 0
    var paintWidth: Int64? = nil
    var ot1ItalicCorrection: Int64? = nil
    // Some LaTeX composites end in an ordinary character rather than an
    // accent node. Its TFM kern with the following character remains active.
    var followingKernSlot: UInt8? = nil
    var spaceFactorMode: SpaceFactorMode = .character
}

extension EngineJob {
    func queueUnicodeTextCommand(_ scalar: Unicode.Scalar, category: Int, at point: SourcePoint) throws -> Bool {
        guard category == 12, !state.categories.profile.isJapanese, fontProfile == .computerModern,
              let name = TextCompanion.unicodeCommands[scalar.value] else { return false }
        try push([TeXToken(symbol: .control(name), point: point)])
        return true
    }

    func writeCompositeTextSymbol(_ name: String, at point: SourcePoint) throws {
        guard !preamble || !measuredGroups.isEmpty || !storedBoxGroups.isEmpty else { throw fail("Text before begin of document") }
        let font = try selectedTextFont()
        guard (!state.font.face.isCork || name == "textellipsis"),
              font.name != TXTextRing.font, !FontAwesomeFree.names.contains(font.name),
              !StockTextFace.amsTextNames.contains(font.name) else {
            throw fail("Composite text symbols in this font encoding are unsupported")
        }
        if name == "textellipsis" {
            guard let glue = font.metrics.interwordGlue(at: font.size) else { throw fail("Missing ellipsis kern") }
            for _ in 0..<3 {
                try write(".", at: point)
                emit(.horizontalKern(glue.stretch, point))
            }
            return
        }
        // LaTeX builds these characters with rules; the default rule thickness
        // is .4 pt. The small empty kern uses the selected text quad.
        guard let quad = font.metrics.quad(at: font.size), let ex = font.metrics.xHeight(at: font.size) else {
            throw fail("Missing text symbol font parameters")
        }
        emit(.leaveVerticalMode(point))
        emit(.horizontalKern(try internalUnit(".06", size: quad), point))
        let thickness: Int64 = 26214
        let sides = name == "textvisiblespace"
        let height = try internalUnit(".3", size: ex)
        if sides { emit(.inlineRule(width: thickness, height: height, raise: 0, point)) }
        emit(.inlineRule(width: try internalUnit(".3", size: quad), height: thickness, raise: 0, point))
        if sides { emit(.inlineRule(width: thickness, height: height, raise: 0, point)) }
    }
}
