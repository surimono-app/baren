#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// The eight T1 text designs declared by the upstream PSNFSS t1ppl.fd.
/// Original TFM bytes determine dimensions, ligatures, kerns and DVI headers.
/// The separately named display derivatives use TeX Gyre Pagella outlines.
package enum PSNFSSPalatinoFace: String, CaseIterable, Sendable {
    case pplr8t, pplrc8t, pplri8t, pplro8t
    case pplb8t, pplbc8t, pplbi8t, pplbo8t

    private static let catalog: Result<[Self: TeXFontMetrics], Error> = Result {
        let sources: [(Self, [UInt8])] = [
            (.pplr8t, PackageResources.pplr8t_tfm),
            (.pplrc8t, PackageResources.pplrc8t_tfm),
            (.pplri8t, PackageResources.pplri8t_tfm),
            (.pplro8t, PackageResources.pplro8t_tfm),
            (.pplb8t, PackageResources.pplb8t_tfm),
            (.pplbc8t, PackageResources.pplbc8t_tfm),
            (.pplbi8t, PackageResources.pplbi8t_tfm),
            (.pplbo8t, PackageResources.pplbo8t_tfm)
        ]
        return try Dictionary(uniqueKeysWithValues: sources.map {
            ($0.0, try TeXFontMetrics(data: Data($0.1)))
        })
    }

    /// Preserve missing slots in the original VF even when Pagella has a glyph.
    func missingGlyph(_ slot: UInt8) -> String? {
        switch slot {
        case 24: return "perthousandzero"
        case 26 where self != .pplrc8t && self != .pplbc8t: return "dotlessj"
        case 141: return "Eng"
        case 173: return self == .pplrc8t || self == .pplbc8t ? "Eng" : "eng"
        default: return nil
        }
    }

    func metrics() throws -> TeXFontMetrics {
        guard let result = try Self.catalog.get()[self] else {
            throw BarenError("Missing stock TFM: " + rawValue)
        }
        return result
    }
}
