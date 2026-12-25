#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// The OT1 and T1 designs declared in the upstream PSNFSS font files.
/// The TeX font programs include ligatures and kerns in addition to dimensions.
package enum PSNFSSTimesFace: String, CaseIterable, Sendable {
    case ptmr7t
    case ptmrc7t
    case ptmri7t
    case ptmro7t
    case ptmb7t
    case ptmbc7t
    case ptmbi7t
    case ptmbo7t
    case ptmr8t
    case ptmrc8t
    case ptmri8t
    case ptmro8t
    case ptmb8t
    case ptmbc8t
    case ptmbi8t
    case ptmbo8t

    var isT1: Bool { rawValue.hasSuffix("8t") }

    private static let catalog: Result<[Self: TeXFontMetrics], Error> = Result {
        let sources: [(Self, [UInt8])] = [
            (.ptmr8t, PackageResources.ptmr8t_tfm),
            (.ptmrc8t, PackageResources.ptmrc8t_tfm),
            (.ptmri8t, PackageResources.ptmri8t_tfm),
            (.ptmro8t, PackageResources.ptmro8t_tfm),
            (.ptmb8t, PackageResources.ptmb8t_tfm),
            (.ptmbc8t, PackageResources.ptmbc8t_tfm),
            (.ptmbi8t, PackageResources.ptmbi8t_tfm),
            (.ptmbo8t, PackageResources.ptmbo8t_tfm),
            (.ptmr7t, PackageResources.ptmr7t_tfm),
            (.ptmrc7t, PackageResources.ptmrc7t_tfm),
            (.ptmri7t, PackageResources.ptmri7t_tfm),
            (.ptmro7t, PackageResources.ptmro7t_tfm),
            (.ptmb7t, PackageResources.ptmb7t_tfm),
            (.ptmbc7t, PackageResources.ptmbc7t_tfm),
            (.ptmbi7t, PackageResources.ptmbi7t_tfm),
            (.ptmbo7t, PackageResources.ptmbo7t_tfm)
        ]
        return try Dictionary(uniqueKeysWithValues: sources.map { ($0.0, try TeXFontMetrics(data: Data($0.1))) })
    }

    /// Upstream VFs paint a rectangle and issue a driver warning for these slots.
    func missingGlyph(_ slot: UInt8) -> String? {
        if isT1 {
            switch slot {
            case 24: return "perthousandzero"
            case 26 where self != .ptmrc8t && self != .ptmbc8t: return "dotlessj"
            case 141: return "Eng"
            case 173: return self == .ptmrc8t || self == .ptmbc8t ? "Eng" : "eng"
            default: return nil
            }
        }
        switch slot {
        case 0...10: return ["Gamma", "Delta", "Theta", "Lambda", "Xi", "Pi", "Sigma", "Upsilon", "Phi", "Psi", "Omega"][Int(slot)]
        case 17 where self != .ptmrc7t && self != .ptmbc7t: return "dotlessj"
        case 32: return "lslashslash"
        default: return nil
        }
    }

    func metrics() throws -> TeXFontMetrics {
        guard let result = try Self.catalog.get()[self] else { throw BarenError("Missing stock TFM: " + rawValue) }
        return result
    }
}
