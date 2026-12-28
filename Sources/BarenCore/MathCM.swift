// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Encoded small and large math-family selectors from TeX's 24-bit delimiter value.
struct MathDelimiterCode {
    let value: Int
    init(_ value: Int) { self.value = value }
    var symbol: String { Self.semantic[value] ?? "" }
    static let squareRoot = Self(0x270370)
    // The format installer and the standalone list parser must agree on
    // both the small OMS character and the extensible OMX recipe.
    static let verticalArrows: [(name: String, value: Int, text: String)] = [
        ("uparrow", 0x222378, "↑"), ("downarrow", 0x223379, "↓"), ("updownarrow", 0x26C33F, "↕"),
        ("Uparrow", 0x22A37E, "⇑"), ("Downarrow", 0x22B37F, "⇓"), ("Updownarrow", 0x26D377, "⇕")
    ]
    static let formatDelimiters: [(name: String, value: Int)] = [
        ("lfloor", 0x262304), ("rfloor", 0x263305), ("lceil", 0x264306), ("rceil", 0x265307),
        ("lbrace", 0x266308), ("rbrace", 0x267309), ("langle", 0x26830A), ("rangle", 0x26930B),
        ("vert", 0x26A30C), ("Vert", 0x26B30D), ("backslash", 0x26E30F)
    ]
    static let named: [String: Int] = [
        ".": 0, "(": 0x028300, ")": 0x029301, "[": 0x05B302, "]": 0x05D303,
        "lbrack": 0x05B302, "rbrack": 0x05D303, "{": 0x266308, "}": 0x267309,
        "<": 0x26830A, ">": 0x26930B, "|": 0x26A30C, "/": 0x02F30E
    ].merging(verticalArrows.map { ($0.name, $0.value) }) { existing, _ in existing }
        .merging(formatDelimiters.map { ($0.name, $0.value) }) { existing, _ in existing }
    static func fixed(_ value: Int, kind: MathAtomClass) -> MathItem {
        let selector = (value >> 12) & 4095
        return .symbol(MathSymbol(code: kind.rawValue * 4096 + selector, text: semantic[value] ?? ""))
    }
    static func atomClass(for name: String) -> MathAtomClass {
        switch name {
        case "{", "lbrace", "lbrack", "lfloor", "lceil", "langle": return .opening
        case "}", "rbrace", "rbrack", "rfloor", "rceil", "rangle": return .closing
        default: return verticalArrows.contains { $0.name == name } ? .relation : .ordinary
        }
    }
    static func fixed(named name: String) -> MathItem? {
        guard let value = named[name], value != 0 else { return nil }
        return fixed(value, kind: atomClass(for: name))
    }
    static let semantic = [
        0x028300: "(", 0x029301: ")", 0x05B302: "[", 0x05D303: "]",
        0x266308: "{", 0x267309: "}", 0x262304: "⌊", 0x263305: "⌋", 0x264306: "⌈", 0x265307: "⌉",
        0x26830A: "⟨", 0x26930B: "⟩", 0x26A30C: "|", 0x26B30D: "‖", 0x02F30E: "/", 0x26E30F: "∖", 0x270370: "√"
    ].merging(verticalArrows.map { ($0.value, $0.text) }) { existing, _ in existing }
}

/// NFSS selects the optical design and scales each family at the requested
/// size. The standard OMX family remains fixed at ten points (omxcmex.fd).
struct MathFont {
    let name: String
    let metrics: TeXFontMetrics
    let size: Int64

    static let catalog = Result {
        let files: [(String, [UInt8])] = [
            ("bbm5", PackageResources.bbm5_tfm),
            ("bbm6", PackageResources.bbm6_tfm),
            ("bbm7", PackageResources.bbm7_tfm),
            ("bbm8", PackageResources.bbm8_tfm),
            ("bbm9", PackageResources.bbm9_tfm),
            ("bbm10", PackageResources.bbm10_tfm),
            ("bbm12", PackageResources.bbm12_tfm),
            ("bbm17", PackageResources.bbm17_tfm),
            ("eurb10", PackageResources.eurb10_tfm),
            ("eurb5", PackageResources.eurb5_tfm),
            ("eurb7", PackageResources.eurb7_tfm),
            ("eurm10", PackageResources.eurm10_tfm),
            ("eurm5", PackageResources.eurm5_tfm),
            ("eurm7", PackageResources.eurm7_tfm),

            ("cmr10", PackageResources.cmr10_tfm), ("cmr7", PackageResources.cmr7_tfm), ("cmr5", PackageResources.cmr5_tfm),
            ("cmmi10", PackageResources.cmmi10_tfm), ("cmmi7", PackageResources.cmmi7_tfm), ("cmmi5", PackageResources.cmmi5_tfm),
            ("cmsy10", PackageResources.cmsy10_tfm), ("cmsy7", PackageResources.cmsy7_tfm), ("cmsy5", PackageResources.cmsy5_tfm),
            ("cmr6", PackageResources.cmr6_tfm), ("cmr8", PackageResources.cmr8_tfm),
            ("cmr9", PackageResources.cmr9_tfm), ("cmr12", PackageResources.cmr12_tfm),
            ("cmmi6", PackageResources.cmmi6_tfm), ("cmmi8", PackageResources.cmmi8_tfm),
            ("cmmi9", PackageResources.cmmi9_tfm), ("cmmi12", PackageResources.cmmi12_tfm),
            ("cmsy6", PackageResources.cmsy6_tfm), ("cmsy8", PackageResources.cmsy8_tfm),
            ("cmsy9", PackageResources.cmsy9_tfm), ("cmex10", PackageResources.cmex10_tfm),
            ("cmex7", PackageResources.cmex7_tfm), ("cmex8", PackageResources.cmex8_tfm),
            ("cmex9", PackageResources.cmex9_tfm),
            ("msam5", PackageResources.msam5_tfm),
            ("msam7", PackageResources.msam7_tfm),
            ("msam10", PackageResources.msam10_tfm),
            ("msbm5", PackageResources.msbm5_tfm),
            ("msbm7", PackageResources.msbm7_tfm),
            ("msbm10", PackageResources.msbm10_tfm),
            ("eufm5", PackageResources.eufm5_tfm),
            ("eufm7", PackageResources.eufm7_tfm),
            ("eufm10", PackageResources.eufm10_tfm),
            ("eufb5", PackageResources.eufb5_tfm),
            ("eufb7", PackageResources.eufb7_tfm),
            ("eufb10", PackageResources.eufb10_tfm),
            ("cmmib5", PackageResources.cmmib5_tfm),
            ("cmmib6", PackageResources.cmmib6_tfm),
            ("cmmib7", PackageResources.cmmib7_tfm),
            ("cmmib8", PackageResources.cmmib8_tfm),
            ("cmmib9", PackageResources.cmmib9_tfm),
            ("cmmib10", PackageResources.cmmib10_tfm),
            ("cmbsy5", PackageResources.cmbsy5_tfm),
            ("cmbsy6", PackageResources.cmbsy6_tfm),
            ("cmbsy7", PackageResources.cmbsy7_tfm),
            ("cmbsy8", PackageResources.cmbsy8_tfm),
            ("cmbsy9", PackageResources.cmbsy9_tfm),
            ("cmbsy10", PackageResources.cmbsy10_tfm)
        ]
        return try Dictionary(uniqueKeysWithValues: files.map { ($0.0, try TeXFontMetrics(data: Data($0.1))) })
    }

    // A local \textfont0\font changes only the text and display styles.
    // It neither declares an NFSS symbol font nor replaces the script sizes.
    static let localTextDescriptors: [String: String] = {
        var entries = [
            "cmtt8": "OT1/cmtt/m/n", "cmtt9": "OT1/cmtt/m/n",
            "cmtt10": "OT1/cmtt/m/n", "cmtt12": "OT1/cmtt/m/n",
            "pcrr7t": "OT1/pcr/m/n", "pcrr8t": "T1/pcr/m/n"
        ]
        for name in ECTextFonts.names where name.hasPrefix("ectt") {
            entries[name] = "T1/cmtt/m/n"
        }
        return entries
    }()

    static func localText(_ assigned: FontInstance) throws -> MathFont {
        guard localTextDescriptors[assigned.name] != nil else { throw BarenError("Unknown local textfont mapping") }
        let metrics = try PSNFSSCourierFace(rawValue: assigned.name)?.metrics() ?? declaredMetrics(named: assigned.name)
        return MathFont(name: assigned.name, metrics: metrics, size: assigned.size)
    }

    static func declaredMetrics(named name: String) throws -> TeXFontMetrics {
        if let face = PSNFSSMath(rawValue: name) { return try face.metrics() }
        if let times = PSNFSSTimesFace(rawValue: name), PSNFSSMath.alphabets.values.contains(times) {
            return try times.metrics()
        }
        if let metrics = try NewTXFonts.lookup(name) { return metrics }
        if name.hasPrefix("cm") || ECTextFonts.names.contains(name) || EulerRomanText.names.contains(name)
            || StockTextFace.amsTextNames.contains(name) {
            if let math = try catalog.get()[name] { return math }
            if let text = try StockTextFace.catalog.get()[name] { return text.metrics }
            throw BarenError("Missing Computer Modern font: " + name)
        }
        return try LatinModernMetrics.metrics(named: name)
    }

    private var isSlantedOrSmallCapsRoman: Bool {
        switch name {
        case "cmsl8", "cmsl9", "cmsl10", "cmsl12", "cmcsc10": return true
        default: return false
        }
    }

    // Decoding the letters in a math alphabet does not establish that
    // the same font supports the operator family's quote ligatures.
    var supportsLiteralMathQuotes: Bool {
        !isSlantedOrSmallCapsRoman && textForAlphabetSlot(34) == "”" &&
            textForAlphabetSlot(96) == "‘" && textForAlphabetSlot(92) == "“"
    }

    func textForAlphabetSlot(_ slot: UInt8) -> String {
        if name.hasPrefix("bbm") { return String(Unicode.Scalar(slot)) }
        if EulerRomanText.names.contains(name) { return EulerRomanText.characters[Int(slot)] ?? "" }
        if ECTextFonts.names.contains(name) || NewTXFonts.t1.contains(name) || name.hasPrefix("cmtt") || name == "pcrr8t" {
            return StockTextGlyph(slot: slot, text: String(Unicode.Scalar(slot)), width: 0).logicalText(in: name)
        }
        if ["lmsy", "lmbsy", "cmsy", "cmbsy"].contains(where: { name.hasPrefix($0) }) && (65...90).contains(slot) {
            return String(Unicode.Scalar(slot))
        }
        // Decode OT1 first. StockTextGlyph applies each design's
        // exceptions, including the arrows and typewriter punctuation.
        guard isSlantedOrSmallCapsRoman || name == "cmitt10" || name == "cmsltt10" ||
                NewTXFonts.ot1.contains(name) || name == PSNFSSMath.operators.rawValue ||
                name == "ptmb7t" || name == "ptmri7t" || name == "pcrr7t" ||
                ["rm-lm", "cmr", "cmbx", "cmti", "cmss"].contains(where: { name.hasPrefix($0) }) else { return "" }
        let literal: String
        switch slot {
        case 0...10: literal = ["Γ", "Δ", "Θ", "Λ", "Ξ", "Π", "Σ", "Υ", "Φ", "Ψ", "Ω"][Int(slot)]
        case 11...15: literal = ["ff", "fi", "fl", "ffi", "ffl"][Int(slot - 11)]
        case 16...31: literal = ["ı", "ȷ", "`", "´", "ˇ", "˘", "¯", "˚", "¸", "ß", "æ", "œ", "ø", "Æ", "Œ", "Ø"][Int(slot - 16)]
        case 32...126: literal = String(Unicode.Scalar(slot))
        case 127: literal = "¨"
        case 191: literal = "£"
        default: return ""
        }
        return StockTextGlyph(slot: slot, text: literal, width: 0).logicalText(in: name)
    }

    func glyph(_ slot: UInt8, text: String, italic: Bool = true) throws -> MathBox {
        try PSNFSSMath(rawValue: name)?.checkSlot(slot)
        if let missing = PSNFSSCourierFace(rawValue: name)?.missingGlyph(slot) {
            throw BarenError("Unavailable PSNFSS Courier math alphabet glyph: " + missing)
        }
        if let missing = PSNFSSTimesFace(rawValue: name)?.missingGlyph(slot) {
            throw BarenError("Unavailable PSNFSS Times math alphabet glyph: " + missing)
        }
        if ECTextFonts.names.contains(name), !ECTextFonts.displayedSlots.contains(slot) {
            throw BarenError("Rendering this T1 slot is unavailable: " + String(slot))
        }
        if EulerRomanText.names.contains(name), EulerRomanText.characters[Int(slot)] == nil {
            throw BarenError("Rendering this Euler Roman slot is unavailable: " + String(slot))
        }
        guard let width = metrics.width(of: slot, at: size), let height = metrics.height(of: slot, at: size),
              let depth = metrics.depth(of: slot, at: size), let correction = metrics.italicCorrection(of: slot, at: size) else {
            throw BarenError("Missing glyph in " + name + " at slot " + String(slot))
        }
        let logical = text.isEmpty ? NewTXFonts.character(in: name, slot: slot) ?? text : text
        return MathBox(widthSP: width + (italic ? correction : 0), ascentSP: height, descentSP: depth, runs: [
            MathRun(text: (EulerRomanText.names.contains(name) ? EulerRomanText.characters[Int(slot)] : nil) ?? AMSMathFonts.text(for: name, slot: slot) ?? logical, xSP: 0, ySP: 0, sizeSP: size, advanceSP: width, texFont: name, texSlot: slot)
        ])
    }
}

extension MathLayout {
    func font(family: Int, style: MathStyle) throws -> MathFont {
        if family == 0, style == .text || style == .display, let assigned = parameters.localTextFontZero {
            return try MathFont.localText(assigned)
        }
        let suffix: String
        switch style {
        case .display, .text: suffix = "10"
        case .script: suffix = "7"
        case .scriptscript: suffix = "5"
        }
        let pointSize = size(style)
        let design: String
        if parameters.usesComputerModern {
            let chosen = pointSize == 717619 ? 10 : min(12, Int(pointSize / 65536))
            design = String(chosen)
        } else { design = suffix }
        let descriptor = parameters.familyFaces[family] ?? EngineJob.defaultSymbolFaces[family]
        if let descriptor, let loaded = parameters.declaredFonts[descriptor] {
            let physical = loaded.font(style)
            return MathFont(name: physical.name, metrics: try MathFont.declaredMetrics(named: physical.name), size: physical.sizeSP)
        }
        let face: String
        let scale: Int64
        switch descriptor {
        case "OT1/cmr/m/n" where parameters.usesComputerModern && pointSize >= 1132462:
            let selected = try StockTextFace.select(.regular, at: pointSize)
            return MathFont(name: selected.name, metrics: selected.metrics, size: pointSize)
        case "OT1/cmr/m/n": face = "cmr" + design; scale = pointSize
        case "OML/cmm/m/it": face = "cmmi" + design; scale = pointSize
        case "OML/cmm/b/it": face = "cmmib" + String(min(Int(design)!, 10)); scale = pointSize
        case "OMS/cmsy/b/n": face = "cmbsy" + String(min(Int(design)!, 10)); scale = pointSize
        case "OMS/cmsy/m/n": face = "cmsy" + String(min(Int(design)!, 10)); scale = pointSize
        case "OMX/cmex/m/n": face = "cmex10"; scale = parameters.usesComputerModern ? 655360 : baseSize
        case "OT1/cmr/bx/n", "OT1/cmr/m/it", "OT1/cmss/m/n":
            let face: TextFace
            switch descriptor {
            case "OT1/cmss/m/n": face = .sans
            case "OT1/cmr/bx/n": face = .bold
            default: face = .italic
            }
            let selected = try StockTextFace.select(face, at: pointSize)
            return MathFont(name: selected.name, metrics: selected.metrics, size: pointSize)
        case "U/bbm/m/n" where parameters.usesComputerModern:
            // ubbm.fd selects the design for each math style at its requested size.
            scale = requestedSize(style)
            switch scale {
            case 327680, 393216, 458752, 524288, 589824, 655360, 786432:
                face = "bbm" + String(scale / 65536)
            case 717619: face = "bbm10"
            case 943718: face = "bbm12"
            case 1132462, 1359217, 1630536: face = "bbm17"
            default: throw BarenError("Unavailable BBM math size: " + String(scale))
            }
        case "U/msa/m/n", "U/msb/m/n", "U/euf/m/n", "U/euf/b/n":
            let prefix = ["U/msa/m/n": "msam", "U/msb/m/n": "msbm", "U/euf/m/n": "eufm", "U/euf/b/n": "eufb"][descriptor!]!
            let requested = requestedSize(style)
            let opticalSize = requested < 6 * 65536 ? 5 : (requested < 8 * 65536 ? 7 : 10)
            face = prefix + String(opticalSize)
            scale = requested
        default: throw BarenError("Unavailable math font for family " + String(family) + ": " + (descriptor ?? "undefined"))
        }
        guard let metrics = try MathFont.catalog.get()[face] else { throw BarenError("Missing math font " + face) }
        return MathFont(name: face, metrics: metrics, size: scale)
    }

    func ordinaryCharacter(_ code: UInt8, style: MathStyle) throws -> MathBox {
        let (family, slot) = MathSymbol.asciiSlot(code)
        return try font(family: family, style: style).glyph(slot, text: String(decoding: [code], as: UTF8.self))
    }
}

extension MathSymbol {
    static func asciiSlot(_ code: UInt8) -> (Int, UInt8) {
        let family: Int, slot: UInt8
        switch code {
        case 65...90, 97...122: family = 1; slot = code
        case 42: family = 2; slot = 3
        case 60, 62: family = 1; slot = code
        case 124: family = 2; slot = 106
        case 44: family = 1; slot = 59
        case 46: family = 1; slot = 58
        case 47: family = 1; slot = 61
        case 45: family = 2; slot = 0
        default: family = 0; slot = code
        }
        return (family, slot)
    }
}
