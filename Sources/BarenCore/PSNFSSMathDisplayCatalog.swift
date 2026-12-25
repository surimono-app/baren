#if !os(WASI)
import Foundation

/// Locally prepared PSNFSS math outlines. The TeX source cannot select a
/// catalog or file path. See Tools/build_psnfss_math_display.py.
///
/// - Experimental: This declaration can change in a minor release.
public struct PSNFSSMathDisplayCatalog: Sendable {
    public static let byteCount = 506_183
    private static let digest = "cfd59309772dc81445039ba621a50fb6f92de5d82cc2037cd59427601cc37856"
    let display: LocalDisplayCatalog

    public init(data: Data) throws {
        let invalid = "Unexpected PSNFSS math display catalog. See Notices/PSNFSS-Times/Original-PSNFSS.md"
        guard data.count == Self.byteCount else { throw BarenError(invalid) }
        display = try LocalDisplayCatalog(data: data, digest: Self.digest, family: "PSNFSS math",
                                          format: "baren-psnfss-math-display-v1",
                                          names: Set(PSNFSSMath.allCases.map(\.rawValue)), invalid: invalid)
    }
}
#endif
