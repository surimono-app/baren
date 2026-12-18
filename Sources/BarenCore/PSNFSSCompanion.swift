#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// TS1 companions have their own metrics and are selected only for the
/// relevant text command. Their physical names cannot select a body face.
enum PSNFSSCompanion {
    static let supportedSlots: Set<UInt8> = [
        36, 39, 42, 47, 61, 132, 133, 134, 135, 136, 137, 140, 151, 162, 163, 164, 165, 166, 167,
        169, 170, 172, 174, 176, 177, 178, 179, 181, 182, 183, 185, 186, 188, 189, 190, 191, 214, 246
    ]

    private static let sources: [String: [UInt8]] = [
        "ptmr8c": PackageResources.ptmr8c_tfm,
        "ptmri8c": PackageResources.ptmri8c_tfm,
        "ptmro8c": PackageResources.ptmro8c_tfm,
        "ptmb8c": PackageResources.ptmb8c_tfm,
        "ptmbi8c": PackageResources.ptmbi8c_tfm,
        "ptmbo8c": PackageResources.ptmbo8c_tfm,
        "pcrr8c": PackageResources.pcrr8c_tfm,
        "pcrro8c": PackageResources.pcrro8c_tfm,
        "pcrb8c": PackageResources.pcrb8c_tfm,
        "pcrbo8c": PackageResources.pcrbo8c_tfm
    ]
    static let names = Set(sources.keys)
    private static let catalog: Result<[String: TeXFontMetrics], Error> = Result {
        try sources.mapValues { try TeXFontMetrics(data: Data($0)) }
    }

    static func metrics(_ name: String) throws -> TeXFontMetrics? {
        guard names.contains(name) else { return nil }
        return try catalog.get()[name]
    }

    static func glyph(_ symbol: EncodedTextSymbol, name: String, family: String?, size: Int64) throws -> EncodedTextGlyph {
        let slot = symbol.slot
        guard let family, name.hasPrefix(family), supportedSlots.contains(slot),
              (1..<(1 << 27)).contains(size), let metrics = try metrics(name),
              let width = metrics.width(of: slot, at: size),
              let height = metrics.height(of: slot, at: size),
              let depth = metrics.depth(of: slot, at: size) else {
            throw BarenError("Unavailable PSNFSS TS1 companion or slot")
        }
        return EncodedTextGlyph(font: name, slot: slot, text: symbol.text, width: width, height: height,
                                depth: depth, explicitSize: size,
                                ot1ItalicCorrection: metrics.italicCorrection(of: slot, at: size))
    }
}

extension EngineJob {
    func psnfssCompanion(_ symbol: EncodedTextSymbol, family: String, at point: SourcePoint) throws -> StockTextEncoding {
        guard PSNFSSCompanion.supportedSlots.contains(symbol.slot),
              try textField("encoding") == (state.font.face.isCork ? "T1" : "OT1"),
              try textField("family") == family,
              try textValue([controlToken("TS1:" + family)]) == "5" else {
            throw fail("Unavailable PSNFSS TS1 request for " + family + " slot " + String(symbol.slot), at: point)
        }
        let series = try textField("series")
        let shape = try textField("shape")
        let size = try sizeDimension([controlToken("f@size")])
        var descriptor = "TS1/" + family + "/" + series + "/" + shape
        try readLatinFontFamily("TS1", family)
        // The stock TS1 FD files omit small caps. NFSS tries the same
        // series upright before it gives up the requested series.
        if shape == "sc", textShapeSpecification(descriptor) == nil {
            descriptor = "TS1/" + family + "/" + series + "/n"
        }
        let font = try latinPhysicalFont(descriptor, at: size)
        guard font.name.hasPrefix(family), PSNFSSCompanion.names.contains(font.name) else {
            throw fail("Unavailable PSNFSS TS1 companion: " + font.name, at: point)
        }
        return .psnfssCompanion(font: font.name, sizeSP: font.sizeSP)
    }
}
