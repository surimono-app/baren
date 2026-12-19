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
