#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// The bundled profile preserves existing Page IR. The optional OT1 profile
/// selects the stock TeX Live Computer Modern text sizes supported below.
#if hasAttribute(nonexhaustive)
@nonexhaustive
#endif
public enum BarenFontProfile: String, Codable, Sendable {
    case bundled
    case computerModern = "computer-modern"
}

struct StockTextGlyph {
    var slot: UInt8
    var text: String
    var width: Int64
    var kernAfter: Int64 = 0
    func logicalText(in fontName: String) -> String {
        if DvipsTextFace.accepts(fontName) { return DvipsTextFace.character(slot) ?? text }
        if EulerRomanText.names.contains(fontName) { return EulerRomanText.characters[Int(slot)] ?? "" }
        if CorkText.usesEncoding(fontName) {
            // Cork has ASCII punctuation in the ASCII slots. Its ligatures and
            // quotation marks are encoded below slot 32, unlike OT1.
            switch slot {
            case 16: return "“"
            case 17: return "”"
            case 18: return "„"
            case 19: return "«"
            case 20: return "»"
            case 21: return "–"
            case 22: return "—"
            case 27: return "ff"
            case 28: return "fi"
            case 29: return "fl"
            case 30: return "ffi"
            case 31: return "ffl"
            case 32: return "␣"
            case 39: return "’"
            case 96: return "‘"
            case 189: return "¡"
            case 190: return "¿"
            default: return CorkText.characters[slot] ?? text
            }
        }
        let cmTypewriter = fontName.hasPrefix("cmtt") || fontName == "cmitt10" || fontName == "cmsltt10"
        if fontName.hasPrefix("rm-lmt") || cmTypewriter {
            switch slot {
            case 11: return "↑"
            case 12: return "↓"
            case 13: return "'"
            case 14: return "¡"
            case 15: return "¿"
            case 32: return "␣"
            case 36 where fontName == "cmitt10": return "£"
            case 39: return "’"
            case 94: return cmTypewriter ? "^" : "ˆ"
            case 96: return "‘"
            case 126: return cmTypewriter ? "~" : "˜"
            default: return text
            }
        }
        // The five-point roman and caps-and-small-caps encodings replace the
        // f ligatures with arrows and punctuation (Knuth's comlig/accent).
        if fontName == "cmr5" || fontName == "cmcsc10" || fontName.hasPrefix("rm-lmcsc") {
            switch slot {
            case 11: return "↑"
            case 12: return "↓"
            case 13: return "'"
            case 14: return "¡"
            case 15: return "¿"
            case 60: return "<"
            case 62: return ">"
            default: break
            }
        }
        switch slot {
        case 32 where PSNFSSCourierFace(rawValue: fontName) != nil: return "␣"
        case 32: return "" // The slash component for Polish ł has no standalone character.
        case 34: return "”"
        case 36 where fontName.hasPrefix("cmti") || fontName == "cmbxti10": return "£"
        case 39: return "’"
        case 60: return "¡"
        case 62: return "¿"
        case 92: return "“"
        case 94: return "ˆ"
        case 95: return "˙"
        case 96: return "‘"
        case 123: return "–"
        case 124: return "—"
        case 125: return "˝"
        case 126: return "˜"
        default: return text
        }
    }
}

struct StockTextFace {
    let name: String
    let metrics: TeXFontMetrics
    static let catalog: Result<[String: StockTextFace], Error> = Result {
        let sources: [(String, [UInt8])] = ECTextFonts.sources + FontAwesomeFree.sources + [
            (TXTextRing.font, TXTextRing.metrics),
            ("eurm5", PackageResources.eurm5_tfm),
            ("eurm7", PackageResources.eurm7_tfm),
            ("eurm10", PackageResources.eurm10_tfm),
            ("eurb5", PackageResources.eurb5_tfm),
            ("eurb7", PackageResources.eurb7_tfm),
            ("eurb10", PackageResources.eurb10_tfm),

            ("msam5", PackageResources.msam5_tfm),
            ("msam7", PackageResources.msam7_tfm),
            ("msam10", PackageResources.msam10_tfm),
            ("cmr5", PackageResources.cmr5_tfm),
            ("cmr6", PackageResources.cmr6_tfm),
            ("cmr7", PackageResources.cmr7_tfm),
            ("cmr8", PackageResources.cmr8_tfm),
            ("cmr9", PackageResources.cmr9_tfm),
            ("cmr10", PackageResources.cmr10_tfm),
            ("cmr12", PackageResources.cmr12_tfm),
            ("cmr17", PackageResources.cmr17_tfm),
            ("cmbx5", PackageResources.cmbx5_tfm),
            ("cmbx6", PackageResources.cmbx6_tfm),
            ("cmbx7", PackageResources.cmbx7_tfm),
            ("cmbx8", PackageResources.cmbx8_tfm),
            ("cmbx9", PackageResources.cmbx9_tfm),
            ("cmbx10", PackageResources.cmbx10_tfm),
            ("cmbx12", PackageResources.cmbx12_tfm),
            ("cmbxti10", PackageResources.cmbxti10_tfm),
            ("cmssbx10", PackageResources.cmssbx10_tfm),
            ("cmssi8", PackageResources.cmssi8_tfm),
            ("cmssi9", PackageResources.cmssi9_tfm),
            ("cmssi10", PackageResources.cmssi10_tfm),
            ("cmssi12", PackageResources.cmssi12_tfm),
            ("cmssi17", PackageResources.cmssi17_tfm),
            ("cmssdc10", PackageResources.cmssdc10_tfm),
            ("cmsl8", PackageResources.cmsl8_tfm),
            ("cmsl9", PackageResources.cmsl9_tfm),
            ("cmsl10", PackageResources.cmsl10_tfm),
            ("cmsl12", PackageResources.cmsl12_tfm),
            ("cmtt8", PackageResources.cmtt8_tfm),
            ("cmtt9", PackageResources.cmtt9_tfm),
            ("cmtt10", PackageResources.cmtt10_tfm),
            ("cmtt12", PackageResources.cmtt12_tfm),
            ("cmitt10", PackageResources.cmitt10_tfm),
            ("cmsltt10", PackageResources.cmsltt10_tfm),
            ("cmss8", PackageResources.cmss8_tfm),
            ("cmss9", PackageResources.cmss9_tfm),
            ("cmss10", PackageResources.cmss10_tfm),
            ("cmss12", PackageResources.cmss12_tfm),
            ("cmss17", PackageResources.cmss17_tfm),
            ("cmti7", PackageResources.cmti7_tfm),
            ("cmti8", PackageResources.cmti8_tfm),
            ("cmti9", PackageResources.cmti9_tfm),
            ("cmti10", PackageResources.cmti10_tfm),
            ("cmti12", PackageResources.cmti12_tfm),
            ("cmcsc10", PackageResources.cmcsc10_tfm)
        ]
        return try Dictionary(uniqueKeysWithValues: sources.map { ($0.0, try StockTextFace(name: $0.0, data: $0.1)) })
    }

    // All supported OT1 shapes declare these discrete sizes. NFSS picks the
    // closest declaration, even outside its warning threshold (fontsubfuzz).
    // At an exactly representable midpoint the earlier declaration wins.
    private static let declaredSizes: [Int64] = [
        327680, 393216, 458752, 524288, 589824, 655360, 717619, 786432,
        943718, 1132462, 1359217, 1630536
    ]

    static func canonicalSize(_ requested: Int64) -> Int64 {
        declaredSizes.min { abs(requested - $0) < abs(requested - $1) }!
    }

    static func select(_ face: TextFace, at size: Int64) throws -> StockTextFace {
        // These are the discrete size specifications in ot1cmr.fd. A missing
        // optical size must be diagnosed before claiming stock-font fidelity.
        if case .computerModern(let name) = face {
            if let math = PSNFSSMath(rawValue: name) {
                return StockTextFace(name: name, metrics: try math.metrics())
            }
            if let metrics = try NewTXFonts.lookup(name) {
                return StockTextFace(name: name, metrics: metrics)
            }
            guard let physical = try catalog.get()[name] else { throw BarenError("Missing stock TFM: " + name) }
            return physical
        }
        if case .latinModern(let name) = face {
            return StockTextFace(name: name, metrics: try LatinModernMetrics.metrics(named: name))
        }
        if case .dvips(let physical) = face {
            guard let metrics = physical.metrics else { throw BarenError("Physical metric required: " + physical.name) }
            return StockTextFace(name: physical.name, metrics: metrics)
        }
        if case .psnfss(let physical) = face {
            return StockTextFace(name: physical.rawValue, metrics: try physical.metrics())
        }
        if case .psnfssCourier(let physical) = face {
            return StockTextFace(name: physical.rawValue, metrics: try physical.metrics())
        }
        if case .psnfssHelvetica(let physical) = face {
            return StockTextFace(name: physical.rawValue, metrics: try physical.metrics())
        }
        if case .psnfssPalatino(let physical) = face {
            return StockTextFace(name: physical.rawValue, metrics: try physical.metrics())
        }
        return try opticalSelection(face, at: size).get()
    }

    // For the standard OT1 shapes the requested size can be unavailable
    // even when the catalog is complete. Keep metric errors fatal.
    static func opticalSelection(_ face: TextFace, at size: Int64) throws -> Result<StockTextFace, BarenError> {
        let optical: Int
        switch size {
        case 5*65536: optical = 5
        case 6*65536: optical = 6
        case 7*65536: optical = 7
        case 8*65536: optical = 8
        case 9*65536: optical = 9
        case 10*65536, 717619: optical = 10
        case 12*65536, 943718: optical = 12
        case 1132462, 1359217, 1630536: optical = 17
        default: return .failure(BarenError("Unsupported stock OT1 text size: " + String(size) + " sp"))
        }
        let name: String
        switch face {
        case .regular: name = "cmr" + String(optical)
        case .sans: name = "cmss" + String(max(8, optical))
        case .bold: name = "cmbx" + String(min(optical, 12))
        case .slanted: name = "cmsl" + String(max(8, min(optical, 12)))
        case .italic: name = "cmti" + String(max(7, min(optical, 12)))
        case .smallCaps: name = "cmcsc10"
        case .unknown(let name): throw BarenError("Unknown text face: " + name)
        case .computerModern, .latinModern, .psnfss, .psnfssPalatino, .psnfssCourier, .psnfssHelvetica, .dvips: preconditionFailure("Declared NFSS faces are resolved before CM optical substitution")
        }
        guard let chosen = try catalog.get()[name] else { throw BarenError("Missing stock TFM: " + name) }
        return .success(chosen)
    }

    private init(name: String, metrics: TeXFontMetrics) {
        self.name = name
        self.metrics = metrics
    }

    private init(name: String, data: [UInt8]) throws {
        self.name = name
        metrics = try TeXFontMetrics(data: Data(data))
    }

    /// The properties of the face's name which decide whether a character
    /// is accepted. A string has one face, so resolve them once per string.
    private struct InputRules {
        let cork: Bool
        let math: PSNFSSMath?
        let refusal: String?
        let euler: Bool
        let virtualFont: CorkText.VirtualFont?

        init(name: String) {
            cork = CorkText.usesEncoding(name)
            math = PSNFSSMath(rawValue: name)
            if NewTXFonts.math.contains(name) || NewTXFonts.companion.contains(name) {
                refusal = "NewTX non-text fonts require an explicitly supported slot"
            } else if FontAwesomeFree.names.contains(name) {
                refusal = "Font Awesome symbols require an explicitly supported slot"
            } else if name == TXTextRing.font {
                refusal = "TX symbols require an explicitly supported slot"
            } else if StockTextFace.amsTextNames.contains(name) {
                refusal = "AMSa text requires an explicitly supported symbol slot"
            } else {
                refusal = nil
            }
            euler = EulerRomanText.names.contains(name)
            virtualFont = cork ? CorkText.VirtualFont(name: name) : nil
        }
    }

    /// CMR can replace both operands and then use the result as the left
    /// operand of the next pair. Keeping one pending glyph handles f + f + i
    /// even when consecutive characters arrive in separate expansion events.
    private func consume(_ scalar: Unicode.Scalar, at size: Int64, rules: InputRules,
                         tail: inout StockTextGlyph?) throws -> (StockTextGlyph?, Int64) {
        let byte: UInt8
        if rules.cork, let slot = CorkText.slot(for: scalar) { byte = slot }
        else if (32...126).contains(scalar.value) { byte = UInt8(scalar.value) }
        else { throw BarenError("Unsupported physical text input in " + name) }
        // The amsmath strut reads a literal parenthesis from textfont0.
        // The other roles do not have an ASCII text encoding.
        if let math = rules.math {
            guard math == .operators else { throw BarenError("PSNFSS math text requires the OT1 operator font") }
            try math.checkSlot(byte)
        }
        if let refusal = rules.refusal { throw BarenError(refusal) }
        guard !rules.euler || EulerRomanText.characters[Int(byte)] != nil else {
            throw BarenError("Unavailable Euler Roman input slot")
        }
        if let missing = rules.virtualFont?.missingGlyph(byte) {
            throw BarenError("Original PSNFSS virtual font has no glyph: " + missing)
        }
        guard let width = metrics.width(of: byte, at: size) else {
            throw BarenError("Unsupported OT1 input byte in " + name)
        }
        var previous = tail
        var increase = width
        if var left = previous, let action = metrics.pairAction(after: left.slot, before: byte) {
            switch action {
            case let .ligature(operation, slot):
                guard operation == 0 else { throw BarenError("Unsupported OT1 ligature instruction") }
                guard let joined = metrics.width(of: slot, at: size) else { throw BarenError("Missing OT1 ligature") }
                if DvipsTextFace.accepts(name), DvipsTextFace.character(slot) == nil {
                    throw BarenError("Unsupported DvipsEncoding ligature")
                }
                tail = StockTextGlyph(slot: slot, text: left.text + String(scalar), width: joined)
                return (nil, joined-left.width)
            case .kern(let raw):
                guard let kern = TeXFontMetrics.scaleFixWord(raw, sizeSP: size) else { throw BarenError("Invalid OT1 kern") }
                left.kernAfter = kern
                previous = left
                increase += kern
            }
        }
        tail = StockTextGlyph(slot: byte, text: String(scalar), width: width)
        return (previous, increase)
    }

    func measure(_ text: String, at size: Int64, tail: inout StockTextGlyph?) throws -> Int64 {
        var total: Int64 = 0
        let rules = InputRules(name: name)
        for scalar in text.unicodeScalars { total += try consume(scalar, at: size, rules: rules, tail: &tail).1 }
        return total
    }

    func rightBoundaryKern(after slot: UInt8, at size: Int64) throws -> Int64 {
        try rightBoundaryKernNode(after: slot, at: size) ?? 0
    }

    // A kern that scales to zero still occupies the tail of the list.
    func rightBoundaryKernNode(after slot: UInt8, at size: Int64) throws -> Int64? {
        guard let boundary = metrics.rightBoundaryCharacter,
              let action = metrics.pairAction(after: slot, before: boundary) else { return nil }
        guard case .kern(let raw) = action else { throw BarenError("Unsupported TFM boundary ligature in " + name) }
        guard let kern = TeXFontMetrics.scaleFixWord(raw, sizeSP: size) else { throw BarenError("Invalid TFM boundary kern") }
        return kern
    }

    func shape(_ text: String, at size: Int64, limit: Int = 250_000) throws -> (glyphs: [StockTextGlyph], width: Int64) {
        var glyphs: [StockTextGlyph] = [], tail: StockTextGlyph?
        var total: Int64 = 0
        let rules = InputRules(name: name)
        for scalar in text.unicodeScalars {
            let (glyph, delta) = try consume(scalar, at: size, rules: rules, tail: &tail)
            total += delta
            if let glyph {
                guard glyphs.count < limit else { throw BarenError("Stock font glyph limit exceeded") }
                if glyphs.count.isMultiple(of: 4096) { try JobDeadline.check() }
                glyphs.append(glyph)
            }
        }
        if var tail {
            guard glyphs.count < limit else { throw BarenError("Stock font glyph limit exceeded") }
            let kern = try rightBoundaryKern(after: tail.slot, at: size)
            tail.kernAfter += kern
            total += kern
            glyphs.append(tail)
        }
        return (glyphs, total)
    }
}
