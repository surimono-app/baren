#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif
import BarenParagraph

/// The physical name selects both a fixed distribution path and the
/// original TFM. Neither the document nor a replay packet supplies a path.
struct StockT1Metric {
    let path: String
    let bytes: [UInt8]

    static let timesRoman = PSNFSSTimesFace.ptmr8t.rawValue
    // The DVI rate applies to the virtual slot's own TFM advance.
    // Only these compiled T1 virtual faces have expansion witnesses.
    static let expandableVirtual: Set<String> = [
        timesRoman, PSNFSSTimesFace.ptmrc8t.rawValue, PSNFSSTimesFace.ptmb8t.rawValue,
        PSNFSSTimesFace.ptmbc8t.rawValue, PSNFSSPalatinoFace.pplbc8t.rawValue,
        PSNFSSTimesFace.ptmri8t.rawValue, PSNFSSTimesFace.ptmbi8t.rawValue,
        PSNFSSPalatinoFace.pplri8t.rawValue, PSNFSSPalatinoFace.pplbi8t.rawValue,
        PSNFSSPalatinoFace.pplr8t.rawValue, PSNFSSPalatinoFace.pplrc8t.rawValue, PSNFSSPalatinoFace.pplb8t.rawValue
    ]

    // An edge metric alone does not establish that the glyphs can expand.
    private static let expandableEC = ["ecrm", "ecsl", "ecbx", "ecti", "ecbi"]

    static func supportsExpansion(_ name: String) -> Bool {
        (expandableEC.contains(where: name.hasPrefix) || expandableVirtual.contains(name)) && faces[name] != nil
    }

    static let faces: [String: Self] = {
        var result = [
            timesRoman: Self(path: "fonts/tfm/adobe/times/ptmr8t.tfm", bytes: PackageResources.ptmr8t_tfm),
            PSNFSSTimesFace.ptmrc8t.rawValue: Self(path: "fonts/tfm/adobe/times/ptmrc8t.tfm", bytes: PackageResources.ptmrc8t_tfm),
            PSNFSSCourierFace.pcrr8t.rawValue: Self(path: "fonts/tfm/adobe/courier/pcrr8t.tfm", bytes: PackageResources.pcrr8t_tfm),
            PSNFSSCourierFace.pcrb8t.rawValue: Self(path: "fonts/tfm/adobe/courier/pcrb8t.tfm", bytes: PackageResources.pcrb8t_tfm),
            PSNFSSTimesFace.ptmbc8t.rawValue: Self(path: "fonts/tfm/adobe/times/ptmbc8t.tfm", bytes: PackageResources.ptmbc8t_tfm),
            PSNFSSPalatinoFace.pplbc8t.rawValue: Self(path: "fonts/tfm/adobe/palatino/pplbc8t.tfm", bytes: PackageResources.pplbc8t_tfm),
            PSNFSSTimesFace.ptmri8t.rawValue: Self(path: "fonts/tfm/adobe/times/ptmri8t.tfm", bytes: PackageResources.ptmri8t_tfm),
            PSNFSSTimesFace.ptmbi8t.rawValue: Self(path: "fonts/tfm/adobe/times/ptmbi8t.tfm", bytes: PackageResources.ptmbi8t_tfm),
            PSNFSSPalatinoFace.pplri8t.rawValue: Self(path: "fonts/tfm/adobe/palatino/pplri8t.tfm", bytes: PackageResources.pplri8t_tfm),
            PSNFSSPalatinoFace.pplbi8t.rawValue: Self(path: "fonts/tfm/adobe/palatino/pplbi8t.tfm", bytes: PackageResources.pplbi8t_tfm),
            PSNFSSTimesFace.ptmb8t.rawValue: Self(path: "fonts/tfm/adobe/times/ptmb8t.tfm", bytes: PackageResources.ptmb8t_tfm),
            PSNFSSPalatinoFace.pplb8t.rawValue: Self(path: "fonts/tfm/adobe/palatino/pplb8t.tfm", bytes: PackageResources.pplb8t_tfm),
            PSNFSSPalatinoFace.pplr8t.rawValue: Self(path: "fonts/tfm/adobe/palatino/pplr8t.tfm", bytes: PackageResources.pplr8t_tfm),
            PSNFSSPalatinoFace.pplrc8t.rawValue: Self(path: "fonts/tfm/adobe/palatino/pplrc8t.tfm", bytes: PackageResources.pplrc8t_tfm)
        ]
        let prefixes = expandableEC + ["ectt"]
        for (name, bytes) in ECTextFonts.sources where prefixes.contains(where: name.hasPrefix) {
            result[name] = Self(path: "fonts/tfm/jknappen/ec/" + name + ".tfm", bytes: bytes)
        }
        return result
    }()
}

struct FontProtrusionCode: Hashable, Sendable {
    let name: String
    let size: Int64
    let slot: UInt8
    let right: Bool

    static let primitives: Set<String> = ["lpcode", "rpcode"]
    private static let romanNames: Set<String> = ["cmr5", "cmr6", "cmr7", "cmr8", "cmr9", "cmr10", "cmr12", "cmr17",
                                                   "cmbx5", "cmbx6", "cmbx7", "cmbx8", "cmbx9", "cmbx10", "cmbx12"]

    // Physical TFM names, not family names. In particular OT1/cmss/bx/n
    // uses cmssbx10 at multiple sizes, each with its own code table.
    private static let sansNames: Set<String> = ["cmss8", "cmss9", "cmss10", "cmss12", "cmss17", "cmssbx10"]

    private static let italicNames: Set<String> = ["cmti7", "cmti8", "cmti9", "cmti10", "cmti12", "cmbxti10"]

    static func supports(_ name: String) -> Bool {
        romanNames.contains(name) || sansNames.contains(name) || italicNames.contains(name) ||
            StockT1Metric.faces[name] != nil
    }

    static func amount(quad: Int64, code: Int64) -> Int64 {
        let product = quad * code
        return product / 1000 + (product % 1000 >= 500 ? 1 : 0)
    }
}

extension EngineJob {
    func protrusionCodeOperand(_ name: String, depth: Int?) throws -> FontProtrusionCode {
        guard supportsFontCharacterWidth else {
            throw fail("Margin protrusion codes require a supported pdfTeX font profile")
        }
        let token = try expandedOperand("font for margin protrusion code", deferBranchAt: depth)
        let font: FontInstance
        if case .textFont(let selected)? = getMeaning(token) { font = selected }
        else if primitiveName(token) == "font" {
            let chosen = try selectedTextFont()
            font = FontInstance(name: chosen.name, size: chosen.size)
        } else if primitiveName(token) == "nullfont" {
            font = FontInstance(name: "nullfont", size: 0)
        } else {
            throw fail("Unsupported font selector for margin protrusion code", at: token.point)
        }
        guard (0..<(1 << 27)).contains(font.size),
              font.name == "nullfont" || FontProtrusionCode.supports(font.name) else {
            throw fail("Only OT1 Computer Modern roman, italic, upright sans and selected stock T1 font protrusion codes are supported: " + font.name, at: token.point)
        }
        let slot = UInt8(try eightBitCharacterCode(deferBranchAt: depth))
        if StockT1Metric.faces[font.name] != nil {
            try checkStockT1Metric(font, at: token.point)
        }
        return FontProtrusionCode(name: font.name, size: font.size, slot: slot, right: name == "rpcode")
    }

    func checkStockT1Metric(_ font: FontInstance, at point: SourcePoint, expansion: Bool = false) throws {
        guard !checkedStockT1Metrics.contains(font) else { return }
        let name = font.name
        guard let metric = StockT1Metric.faces[name] else {
            throw fail("Missing stock T1 metric: " + name, at: point)
        }
        let stock = TeXInputFile(data: Data(metric.bytes))
        let filename = name + ".tfm"
        func check(_ input: ResolvedInput) throws {
            try chargeInput(input.file.byteCount, for: .data, at: point)
            guard input.file.sameBytes(as: stock) else {
                let family = name == StockT1Metric.timesRoman ? "Times" : "T1"
                let purpose = expansion ? "font expansion" : "margin protrusion"
                throw fail("Conflicting " + filename + " for stock " + family + " " + purpose + ": " + input.origin, at: point)
            }
        }
        if let local = try virtualSource("./" + filename) { try check(local) }
        if !checkedDistributionT1Metrics.contains(name) {
            if let input = try project.distributionStockMetric(name) {
                try check(input)
                io.capture?.stockMetrics[name] = input.file.originalBytes
            }
            checkedDistributionT1Metrics.insert(name)
        }
        checkedStockT1Metrics.insert(font)
    }

    // LaTeX's full case-mapping machinery does not yet have exact T1
    // equivalence. Case results can be saved and used in later paragraphs
    // and markup; do not guess their glyph provenance from visible tokens.
    func observeLaTeXCaseConversionForT1(_ tokens: [TeXToken], at point: SourcePoint) throws {
        guard supportsFontCharacterWidth, !tokens.isEmpty else { return }
        // ASCII case changes preserve the single-byte Cork slot mapping.
        // A heading may retain an explicit skip between number and text.
        if try tokens.indices.allSatisfy({ index in
            let token = tokens[index]
            switch token.symbol {
            case .character(let c, let cat):
                return c.value < 128 && [1, 2, 10, 11, 12].contains(cat)
            case .control(let name):
                // In section marks the robust public wrapper may have
                // already expanded to its protected implementation.
                // The body still passes through the ASCII check below.
                if name == "textsc" || name == "textsc " {
                    guard index + 1 < tokens.endIndex, tokens[index + 1].symbol.category == 1,
                          !excludesCaseArgument(token),
                          case .macro? = getMeaning(controlToken("textsc")),
                          case .macro? = getMeaning(controlToken("textsc ")) else { return false }
                    return try bodyFontHelperIsUnchanged("textsc") && bodyFontHelperIsUnchanged("textsc ")
                }
                // The kernel initializes these three escapes with chardef.
                // Only accept the original ASCII slots, never a macro or
                // a different character installed under the same name.
                if name == "&" || name == "%" || name == "#",
                   let ascii = name.utf8.first, case .characterConstant(let slot)? = getMeaning(token) {
                    return slot == Int(ascii)
                }
                return (name == "hskip" || name == "relax") && isOriginalPrimitive(token)
            default: return false
            }
        }) { return }
        if firstLaTeXCaseConversionForT1 == nil {
            firstLaTeXCaseConversionForT1 = fail(
                "Stock T1 EC, Palatino or Times margin protrusion with LaTeX text case conversion in the same document is unsupported",
                at: point
            )
        }
        if usedActiveT1ProtrusionEdge, let diagnostic = firstLaTeXCaseConversionForT1 { throw diagnostic }
    }

    var activeT1ProtrusionEdgeObserver: (FontInstance, SourcePoint) throws -> Void {
        { [weak self] font, point in
            guard let self else { throw BarenError("T1 edge outside its document") }
            if let diagnostic = self.firstLaTeXCaseConversionForT1 { throw diagnostic }
            try self.checkStockT1Metric(font, at: point)
            self.usedActiveT1ProtrusionEdge = true
        }
    }

    func assignProtrusionCode(_ name: String) throws {
        let key = try protrusionCodeOperand(name, depth: nil)
        guard isRunningFieldPickup(FontInstance(name: key.name, size: key.size)) ||
                (!isPackingRunningHead && !isPackingRunningPageMaterial && !isPackingStandardOutputLayer &&
                 !isRunningNativeCustomOutput && !isMeasuringNativeColumn && io.shippingPage == nil) else {
            throw fail("Changing margin protrusion codes in running page material is unsupported")
        }
        try scanOptionalEquals()
        let code = Int64(min(1000, max(-1000, try integer())))
        if code != 0, fontProtrusionCodes[key] == nil, fontProtrusionCodes.count >= 16_384 {
            throw fail("Margin protrusion code limit exceeded")
        }
        if code == 0 { fontProtrusionCodes.removeValue(forKey: key) }
        else { fontProtrusionCodes[key] = code }
        // Like fontdimen, this belongs to the font, not the save stack.
        runningPagePacking?.fontUpdates.protrusion[key] = code
        emit(.fontProtrusionCode(key.name, key.size, key.slot, key.right, code))
    }
}
