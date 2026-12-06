#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif
import BarenParagraph

enum PTeXFonts {
    /// In ptex-fonts 2022-09-10, min5...min10 (and likewise the three other
    /// families) differ only in the design size byte. The resource generator
    /// compares the reconstructed file with each original, including headers.
    static let metrics: [String: Result<JapaneseFontMetrics, Error>] = {
        let standard = [("min", PackageResources.min10_tfm), ("goth", PackageResources.goth10_tfm),
                        ("tmin", PackageResources.tmin10_tfm), ("tgoth", PackageResources.tgoth10_tfm)]
        var values: [String: Result<JapaneseFontMetrics, Error>] = [:]
        for (stem, exemplar) in standard {
            for design in 5...10 {
                var bytes = exemplar
                bytes[33] = UInt8(design * 16)
                values[stem + String(design)] = Result { try JapaneseFontMetrics(data: Data(bytes)) }
            }
        }
        for (name, bytes) in [("jis", PackageResources.jis_tfm), ("jisg", PackageResources.jisg_tfm),
                              ("jis-v", PackageResources.jis_v_tfm), ("jisg-v", PackageResources.jisg_v_tfm)] {
            values[name] = Result { try JapaneseFontMetrics(data: Data(bytes)) }
        }
        return values
    }()
    static let names = Set(metrics.keys)

    // Every packet other than the following exceptions sets its JIS-coded
    // character without a movement. The resource is checked against all 8836
    // packets in each original horizontal VF by build_ptex_metrics.py.
    private static let shifts: [Int: UInt32] = {
        let bytes = PackageResources.ptex_shifts_dat
        var values: [Int: UInt32] = [:]
        for i in stride(from: 0, to: bytes.count, by: 7) {
            let key = Int(bytes[i]) << 16 | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2])
            let high = UInt32(bytes[i + 3]) << 24 | UInt32(bytes[i + 4]) << 16
            values[key] = high | UInt32(bytes[i + 5]) << 8 | UInt32(bytes[i + 6])
        }
        return values
    }()

    static func shift(jis: Int, jisFont: Bool) -> UInt32 {
        shifts[(jisFont ? 65536 : 0) + jis] ?? 0
    }
}
