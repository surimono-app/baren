#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Virtual math metrics from PSNFSS. These four encodings have independent
/// slot maps, even at the same scale. See Notices/PSNFSS-Times/Original-PSNFSS.md.
enum PSNFSSMath: String, CaseIterable, Sendable {
    case operators = "zptmcm7t"
    case letters = "zptmcm7m"
    case symbols = "zptmcm7y"
    case largeSymbols = "zptmcm7v"

    var descriptor: String {
        switch self {
        case .operators: return "OT1/ztmcm/m/n"
        case .letters: return "OML/ztmcm/m/it"
        case .symbols: return "OMS/ztmcm/m/n"
        case .largeSymbols: return "OMX/ztmcm/m/n"
        }
    }

    static let byDescriptor = Dictionary(uniqueKeysWithValues: allCases.map { ($0.descriptor, $0) })

    /// A partial declaration must not turn an unresolved family into a
    /// stock CM selector. Only load this set from its actual NFSS roles.
    static func isInstalled(in faces: [Int: String]) -> Bool {
        faces[0] == operators.descriptor && faces[1] == letters.descriptor &&
            faces[2] == symbols.descriptor && faces[3] == largeSymbols.descriptor
    }

    static let alphabets: [String: PSNFSSTimesFace] = [
        "OT1/ptm/bx/n": .ptmb7t, "OT1/ptm/m/it": .ptmri7t
    ]

    /// These upstream VF packets issue a warning and draw a placeholder.
    /// A nonzero TFM width alone cannot establish that a glyph exists.
    func checkSlot(_ slot: UInt8) throws {
        switch (self, slot) {
        case (.operators, 17), (.operators, 32), (.letters, 124), (.symbols, 113),
             (.largeSymbols, 96), (.largeSymbols, 97):
            throw BarenError("Unavailable PSNFSS math glyph in " + rawValue + " at slot " + String(slot))
        default: break
        }
    }

    /// The VF packet can draw more than one mark, but each supported
    /// slot uses just one physical TFM. pdfTeX shares its object across
    /// sizes and across the four virtual faces.
    func physicalPDFName(_ slot: UInt8) throws -> String {
        try checkSlot(slot)
        guard slot < 128 else { throw BarenError("Invalid PSNFSS math slot") }
        switch self {
        case .operators:
            switch slot {
            case 0...10: return "psyr"
            case 40, 41, 43, 61, 91, 93: return "cmr10"
            default: return "ptmr8r"
            }
        case .letters:
            switch slot {
            case 0...39, 64, 125: return "psyro"
            case 40...63, 91...96, 126, 127: return "cmmi10"
            default: return "ptmri8r"
            }
        case .symbols:
            switch slot {
            case 47, 49, 60, 61, 64, 114: return "psyr"
            case 59, 120...123: return "ptmr8r"
            case 65...90: return "rsfs10"
            default: return "cmsy10"
            }
        case .largeSymbols:
            switch slot {
            case 80, 81, 88, 89: return "psyr"
            default: return "cmex10"
            }
        }
    }

    private var bytes: [UInt8] {
        switch self {
        case .operators: return PackageResources.zptmcm7t_tfm
        case .letters: return PackageResources.zptmcm7m_tfm
        case .symbols: return PackageResources.zptmcm7y_tfm
        case .largeSymbols: return PackageResources.zptmcm7v_tfm
        }
    }

    private static let catalog = Result {
        try Dictionary(uniqueKeysWithValues: allCases.map { ($0, try TeXFontMetrics(data: Data($0.bytes))) })
    }

    func metrics() throws -> TeXFontMetrics {
        guard let metric = try Self.catalog.get()[self] else { throw BarenError("Missing PSNFSS math TFM: " + rawValue) }
        return metric
    }
}
