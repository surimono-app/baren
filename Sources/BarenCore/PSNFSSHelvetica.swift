#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// OT1 and T1 Helvetica faces selected by the PSNFSS font definitions.
/// The unchanged TFMs supply TeX dimensions. The VF programs supply
/// the original slot placement in the BarenHeros display catalog.
package enum PSNFSSHelveticaFace: String, CaseIterable, Sendable {
    case phvr7t, phvro7t, phvrc7t, phvb7t, phvbo7t, phvbc7t
    case phvr8t, phvro8t, phvrc8t, phvb8t, phvbo8t, phvbc8t

    var isT1: Bool { rawValue.hasSuffix("8t") }

    private static let catalog: Result<[Self: TeXFontMetrics], Error> = Result {
        let sources: [(Self, [UInt8])] = [
            (.phvr7t, PackageResources.phvr7t_tfm),
            (.phvro7t, PackageResources.phvro7t_tfm),
            (.phvrc7t, PackageResources.phvrc7t_tfm),
            (.phvb7t, PackageResources.phvb7t_tfm),
            (.phvbo7t, PackageResources.phvbo7t_tfm),
            (.phvbc7t, PackageResources.phvbc7t_tfm),
            (.phvr8t, PackageResources.phvr8t_tfm),
            (.phvro8t, PackageResources.phvro8t_tfm),
            (.phvrc8t, PackageResources.phvrc8t_tfm),
            (.phvb8t, PackageResources.phvb8t_tfm),
            (.phvbo8t, PackageResources.phvbo8t_tfm),
            (.phvbc8t, PackageResources.phvbc8t_tfm)
        ]
        return try Dictionary(uniqueKeysWithValues: sources.map {
            ($0.0, try TeXFontMetrics(data: Data($0.1)))
        })
    }

    func metrics() throws -> TeXFontMetrics {
        guard let result = try Self.catalog.get()[self] else {
            throw BarenError("Missing stock TFM: " + rawValue)
        }
        return result
    }

    /// These slots print the warning rules from the original VF.
    func missingGlyph(_ slot: UInt8) -> String? {
        if isT1 {
            switch slot {
            case 24: return "perthousandzero"
            case 26 where self != .phvrc8t && self != .phvbc8t: return "dotlessj"
            case 141: return "Eng"
            case 173: return self == .phvrc8t || self == .phvbc8t ? "Eng" : "eng"
            default: return nil
            }
        }
        switch slot {
        case 0...10: return ["Gamma", "Delta", "Theta", "Lambda", "Xi", "Pi", "Sigma", "Upsilon", "Phi", "Psi", "Omega"][Int(slot)]
        case 17 where self != .phvrc7t && self != .phvbc7t: return "dotlessj"
        case 32: return "lslashslash"
        default: return nil
        }
    }
}
