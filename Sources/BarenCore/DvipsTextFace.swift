#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// The old dvips text selectors use DvipsEncoding, not the OT1 or T1
/// encoding of the later PSNFSS faces. The TFM belongs to one compilation.
/// Only a verified file can supply a live face. Portable Page IR records
/// the name and final advances and does not embed the caller's font file.
package final class DvipsTextFace: Hashable, Sendable {
    package let name: String
    let metrics: TeXFontMetrics?

    private static let signatures = [
        "phvb": (bytes: 2300, checksum: UInt32(0xae2ebdf6),
                 sha: "7539db98bb44c317ba3e7db5dad7c823c262d240e5c9081927775d1797856a6d"),
        "ptmb": (bytes: 2684, checksum: UInt32(0xbd0054b7),
                 sha: "6b82941f4b0298459becbdd3ccf12443c9e82b74617e86f957f8f136b6ea6cc2")
    ]

    static func accepts(_ name: String) -> Bool { signatures[name] != nil }
    static func checksum(_ name: String) -> UInt32? { signatures[name]?.checksum }

    init?(name: String) {
        guard Self.accepts(name) else { return nil }
        self.name = name
        metrics = nil
    }

    init?(name: String, data: Data, metrics: TeXFontMetrics) {
        guard let pin = Self.signatures[name], data.count == pin.bytes, metrics.checksum == pin.checksum,
              metrics.designSizeSP == 655360, DisplayCatalogDigest.sha256(data) == pin.sha else { return nil }
        self.name = name
        self.metrics = metrics
    }

    package static func == (lhs: DvipsTextFace, rhs: DvipsTextFace) -> Bool { lhs.name == rhs.name }
    package func hash(into hasher: inout Hasher) { hasher.combine(name) }

    // The supported input is printable ASCII plus original TFM ligatures.
    // Keep multi-letter ligatures searchable in Page IR.
    static func character(_ slot: UInt8) -> String? {
        switch slot {
        case 14: return "¡"
        case 15: return "¿"
        case 39: return "’"
        case 94: return "ˆ"
        case 96: return "‘"
        case 126: return "˜"
        case 32...126: return String(Unicode.Scalar(slot))
        case 170: return "“"
        case 174: return "fi"
        case 175: return "fl"
        case 177: return "–"
        case 186: return "”"
        case 208: return "—"
        case 232: return "Ł"
        case 248: return "ł"
        default: return nil
        }
    }

    static func dimensions(_ slot: UInt8, in name: String, at size: Int64) -> (Int64, Int64, Int64)? {
        guard let entry = DvipsGlyphDimensions.sizes[name]?[slot],
              let width = TeXFontMetrics.scaleFixWord(entry.0, sizeSP: size),
              let height = TeXFontMetrics.scaleFixWord(entry.1, sizeSP: size),
              let depth = TeXFontMetrics.scaleFixWord(entry.2, sizeSP: size) else { return nil }
        return (width, height, depth)
    }
}
