import BarenParagraph
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

package struct JapaneseFontSelection: Equatable, Sendable {
    package let name: String
    package let sizeSP: Int64
    static let supportedNames: Set<String> = (["upjisr-h", "upjisr-v", "upjisg-h", "upjisg-v",
        "ujlreq", "ujlreqg", "ujlreq-v", "ujlreqg-v", "ujlreq-jidori", "ujlreqg-jidori",
        "ujlreq-v-jidori", "ujlreqg-v-jidori"] as Set<String>).union(PTeXFonts.names)
    static func supports(_ name: String, in profile: BarenEngineProfile) -> Bool {
        supportedNames.contains(name) && (profile == .pTeX) == PTeXFonts.names.contains(name)
    }
    var vertical: Bool { name.hasPrefix("tmin") || name.hasPrefix("tgoth") || name.hasSuffix("-v") || name.hasSuffix("-v-jidori") }
    // In the pinned uptex-fonts release, Mincho and Gothic JFMs are byte-
    // identical for each direction. Their horizontal VF subsets have the same
    // character coverage and shifts but select different physical outlines.

    private static let horizontalJFM = Result { try JapaneseFontMetrics(data: Data(PackageResources.upjisr_h_tfm)) }
    private static let verticalJFM = Result { try JapaneseFontMetrics(data: Data(PackageResources.upjisr_v_tfm)) }

    private static let jlreqHorizontal = Result { try JapaneseFontMetrics(data: Data(PackageResources.ujlreq_tfm)) }
    private static let jlreqVertical = Result { try JapaneseFontMetrics(data: Data(PackageResources.ujlreq_v_tfm)) }
    private static let jidoriHorizontal = Result { try JapaneseFontMetrics(data: Data(PackageResources.ujlreq_jidori_tfm)) }
    private static let jidoriVertical = Result { try JapaneseFontMetrics(data: Data(PackageResources.ujlreq_v_jidori_tfm)) }

    package func metrics() throws -> JapaneseFontMetrics {
        if let metric = PTeXFonts.metrics[name] { return try metric.get() }
        switch name {
        case "ujlreq", "ujlreqg": return try Self.jlreqHorizontal.get()
        case "ujlreq-v", "ujlreqg-v": return try Self.jlreqVertical.get()
        case "ujlreq-jidori", "ujlreqg-jidori": return try Self.jidoriHorizontal.get()
        case "ujlreq-v-jidori", "ujlreqg-v-jidori": return try Self.jidoriVertical.get()
        default: return try (vertical ? Self.verticalJFM : Self.horizontalJFM).get()
        }
    }

    // Ranges of VF packets that select the same Unicode value in uprml-h,
    // optionally after a signed right movement. All have an embedded outline.
    private static let ranges: [(first: Int, last: Int, shift: UInt32)] = {
        let bytes = PackageResources.display_dat
        return stride(from: 0, to: bytes.count, by: 8).map { i in
            let first = Int(bytes[i]) << 8 | Int(bytes[i + 1])
            let last = Int(bytes[i + 2]) << 8 | Int(bytes[i + 3])
            let high = UInt32(bytes[i + 4]) << 24 | UInt32(bytes[i + 5]) << 16
            let low = UInt32(bytes[i + 6]) << 8 | UInt32(bytes[i + 7])
            return (first, last, high | low)
        }
    }()

    /// The DVI/JFM code belongs to the selected font; the searchable page text
    /// and paragraph penalty tables remain Unicode in Baren.
    var outlineSizeSP: Int64? { usesJIS ? TeXFontMetrics.scaleFixWord(1_008_957, sizeSP: sizeSP) : nil }
    var designSizeSP: Int64 { (try? metrics().designSizeSP) ?? 655360 }
    var usesJIS: Bool { PTeXFonts.names.contains(name) }

    func metricCode(_ unicode: Int) -> Int {
        usesJIS && unicode != 0 ? UpTeXCharacters.convert(unicode, using: "tojis") : unicode
    }

    func pairAdjustment(from left: Int, to right: Int) throws -> JapaneseFontMetrics.PairAdjustment? {
        try metrics().adjustment(from: metricCode(left), to: metricCode(right), at: sizeSP)
    }

    func inkOffset(for code: Int) -> Int64? {
        // The jlreq horizontal VF moves U+2010 left by 3/8 em before painting.
        // All other packets in the embedded outline subset have the upjis shift.
        if code == 0x2010, name.hasPrefix("ujlreq"), !vertical {
            return TeXFontMetrics.scaleFixWord(UInt32(bitPattern: -393216), sizeSP: sizeSP)
        }
        var low = 0, high = Self.ranges.count
        while low < high {
            let middle = (low + high) / 2
            let row = Self.ranges[middle]
            if code < row.first { high = middle }
            else if code > row.last { low = middle + 1 }
            else {
                let shift = usesJIS ? PTeXFonts.shift(jis: metricCode(code), jisFont: name.hasPrefix("jis")) : row.shift
                return TeXFontMetrics.scaleFixWord(shift, sizeSP: sizeSP)
            }
        }
        return nil
    }
}

struct JapaneseGlyph {
    let code: Int
    let font: JapaneseFontSelection
    let category: Int
    let postPenalty: Int
}

extension EngineJob {
    func japaneseFontDescription(_ font: JapaneseFontSelection) -> String {
        font.name + (font.sizeSP == font.designSizeSP ? "" : " at " + printScaled(font.sizeSP))
    }

    func defineJapaneseFont(_ command: String, global: Bool) throws {
        let target = try definitionTarget(nonspace("Japanese font selector"))
        assign(target, .alias(.control("relax")), global: global)
        try scanOptionalEquals()
        var name = try fileArgument()
        if name.hasSuffix(".tfm") { name.removeLast(4) }
        // pTeX's ordinary font primitive also loads Latin TFM fonts. Keep
        // explicit jfont/tfont declarations on the Japanese metric path.
        if command == "font", fontProfile == .computerModern,
           let face = BarenFontFace(rawValue: name), face.hasDeclaredSize {
            try definePhysicalFont(name, selector: target, global: global)
            return
        }
        guard JapaneseFontSelection.supports(name, in: engineProfile) else { throw fail("Unsupported Japanese metric file " + name) }
        let designSize = JapaneseFontSelection(name: name, sizeSP: 655360).designSizeSP
        var size = designSize
        if try glueKeyword("at") { size = try readDimension() }
        else if try glueKeyword("scaled") {
            let factor = try integer()
            guard (1...32768).contains(factor) else { throw fail("Invalid Japanese font scale") }
            size = designSize * Int64(factor) / 1000
        }
        guard (1..<(1 << 27)).contains(size) else { throw fail("Japanese font size is outside the supported range") }
        assign(target, .japaneseFont(JapaneseFontSelection(name: name, sizeSP: size)), global: global)
    }

    func emitJapanese(_ scalar: Unicode.Scalar, category tokenCategory: Int? = nil, at point: SourcePoint) throws {
        guard let font = state.japaneseHorizontalFont else { throw fail("Select a horizontal Japanese font before typesetting " + String(scalar)) }
        if preamble && measuredGroups.isEmpty && !storesBoxWrites { throw fail("Text before begin of document") }
        try prepareOutput(bytes: scalar.utf8.count, at: point)
        if emittedJapaneseParameters == nil, horizontalBoxGroups.isEmpty, measuredGroups.isEmpty {
            synchronizeJapaneseParagraphSettings(force: true)
        }
        let category = tokenCategory ?? state.categories.japaneseCategory(Int(scalar.value))
        if category == UpTeXCharacters.block(Int(scalar.value)).initial { emit(.japaneseGlyph(scalar, font, point)) }
        else { emit(.categorizedJapaneseGlyph(scalar, font, category, point)) }
    }
}
