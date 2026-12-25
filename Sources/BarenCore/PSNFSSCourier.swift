#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// OT1 and T1 Courier faces selected by the PSNFSS font definitions.
/// The unchanged TFMs supply TeX dimensions. The VF programs supply
/// the original slot placement in the BarenCursor display catalog.
package enum PSNFSSCourierFace: String, CaseIterable, Sendable {
    case pcrr7t, pcrro7t, pcrrc7t, pcrb7t, pcrbo7t, pcrbc7t
    case pcrr8t, pcrro8t, pcrrc8t, pcrb8t, pcrbo8t, pcrbc8t

    var isT1: Bool { rawValue.hasSuffix("8t") }

    private static let catalog: Result<[Self: TeXFontMetrics], Error> = Result {
        let sources: [(Self, [UInt8])] = [
            (.pcrr7t, PackageResources.pcrr7t_tfm),
            (.pcrro7t, PackageResources.pcrro7t_tfm),
            (.pcrrc7t, PackageResources.pcrrc7t_tfm),
            (.pcrb7t, PackageResources.pcrb7t_tfm),
            (.pcrbo7t, PackageResources.pcrbo7t_tfm),
            (.pcrbc7t, PackageResources.pcrbc7t_tfm),
            (.pcrr8t, PackageResources.pcrr8t_tfm),
            (.pcrro8t, PackageResources.pcrro8t_tfm),
            (.pcrrc8t, PackageResources.pcrrc8t_tfm),
            (.pcrb8t, PackageResources.pcrb8t_tfm),
            (.pcrbo8t, PackageResources.pcrbo8t_tfm),
            (.pcrbc8t, PackageResources.pcrbc8t_tfm)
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

    /// These slots draw warning rules in the original VF. Courier's OT1
    /// slot 32 draws a visible space and does not issue a warning.
    func missingGlyph(_ slot: UInt8) -> String? {
        if isT1 {
            switch slot {
            case 24: return "perthousandzero"
            case 26 where self != .pcrrc8t && self != .pcrbc8t: return "dotlessj"
            case 141: return "Eng"
            case 173: return self == .pcrrc8t || self == .pcrbc8t ? "Eng" : "eng"
            default: return nil
            }
        }
        switch slot {
        case 0...10: return ["Gamma", "Delta", "Theta", "Lambda", "Xi", "Pi", "Sigma", "Upsilon", "Phi", "Psi", "Omega"][Int(slot)]
        case 17 where self != .pcrrc7t && self != .pcrbc7t: return "dotlessj"
        default: return nil
        }
    }
}
