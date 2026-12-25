#if !os(WASI)
import Foundation

/// Locally generated display data. TeX input cannot specify a catalog.
/// See Tools/build_newtx_display.py and Notices/NewTX.md.
///
/// - Experimental: This declaration can change in a minor release.
public struct NewTXDisplayCatalog: Sendable {
    /// Size of the current catalog. Older, smaller catalogs remain valid
    /// for their original faces. Neither format admits partial downloads.
    public static let byteCount = 3_861_655
    private static let digest = "16abd3b07ded490b9af9abbad05fa4a0cd0b44ed1b47043580e050ad31945ddb"
    private static let previousDigest = "b27011d8cfa9896ebddf21bef96951240d15e43581f7bc33f3f8b8801b2b802b"

    let display: LocalDisplayCatalog

    public init(data: Data) throws {
        let invalid = "Unexpected NewTX display catalog. See Notices/NewTX.md"
        let expected: (sha256: String, names: Set<String>)
        switch data.count {
        case Self.byteCount: expected = (Self.digest, NewTXFonts.names)
        case 3_136_599: expected = (Self.previousDigest, NewTXFonts.legacyNames)
        default: throw BarenError(invalid)
        }
        display = try LocalDisplayCatalog(data: data, digest: expected.sha256, family: "NewTX",
                                          format: "baren-newtx-display-v1", names: expected.names, invalid: invalid)
    }
}
#endif
