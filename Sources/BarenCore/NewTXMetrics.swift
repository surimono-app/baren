#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

// Derived numeric tables, maintained by Baren under the original licenses.
// See Notices/NewTX.md for sources, changes and reproduction instructions.
enum NewTXFonts {
    static let termes = Set(["ntx-Regular-tlf-ot1", "ntx-Bold-tlf-ot1", "ntx-Italic-tlf-ot1",
                           "ntx-BoldItalic-tlf-ot1", "ntxth-Italic-tlf-ot1"])
    static let t1 = Set(["ntx-Regular-tlf-t1", "ntx-Bold-tlf-t1", "ntx-Italic-tlf-t1", "ntx-BoldItalic-tlf-t1"])
    static let heros = Set(["rm-qhvr", "rm-qhvb", "rm-qhvri", "rm-qhvbi"])
    static let companion = Set(["ts1-qtmr", "ts1-qtmb", "ts1-qtmri", "ts1-qtmbi"])
    static let math = Set(["ntxmi1", "ntxmi15", "ntxmi17", "ntxmia", "ntxsy", "ntxsy5", "ntxsy7",
                           "ntxsyc", "ntxsym", "ntxexx", "ntxexa"])
    static let ot1 = termes.union(heros)
    static let text = ot1.union(t1)
    static let legacyNames = ot1.union(companion).union(math)
    static let names = legacyNames.union(t1)
    // A physical name is not interchangeable with an NFSS family. In
    // particular, the same family uses a different face for TS1 symbols.
    static let declarations: [String: [String: Set<String>]] = [
        "ntxtlf": ["OT1": termes, "T1": t1, "TS1": companion],
        "minntx": ["OT1": termes],
        "qhv": ["OT1": heros],
        "ntxmi": ["OML": ["ntxmi1", "ntxmi15", "ntxmi17"]],
        "ntxsy": ["LMS": ["ntxsy", "ntxsy5", "ntxsy7"]],
        "ntxexx": ["LMX": ["ntxexx"]],
        "ntxmia": ["U": ["ntxmia"]],
        "ntxexa": ["U": ["ntxexa"]],
        "ntxsym": ["U": ["ntxsym"]],
        "ntxsyc": ["U": ["ntxsyc"]]
    ]

    /// The TS1 companion is selected only for the corresponding Termes face.
    /// A primitive font switch alone does not establish an NFSS request.
    static func termesEncoding(of name: String) -> String? {
        if t1.contains(name) { return "T1" }
        return termes.contains(name) ? "OT1" : nil
    }

    static let metrics = Result { try decode(PackageResources.BarenNewTXMetrics_bin) }

    static func lookup(_ name: String) throws -> TeXFontMetrics? {
        guard names.contains(name) else { return nil }
        return try metrics.get()[name]
    }

    static func decode(_ bytes: [UInt8]) throws -> [String: TeXFontMetrics] {
        let magic = Array("BarenNewTXMetrics/1 Notices/NewTX.md\n".utf8)
        guard bytes.starts(with: magic) else { throw BarenError("Invalid NewTX metric signature") }
        var values: [String: TeXFontMetrics] = [:]
        var cursor = magic.count
        while cursor < bytes.count {
            guard bytes.count - cursor >= 3 else { throw BarenError("Truncated NewTX metric record") }
            let length = Int(bytes[cursor])
            let size = (Int(bytes[cursor + 1]) << 8) | Int(bytes[cursor + 2])
            cursor += 3
            guard size >= 28, size.isMultiple(of: 4), bytes.count - cursor >= length + size else {
                throw BarenError("Invalid NewTX metric record size")
            }
            let name = String(decoding: bytes[cursor..<(cursor + length)], as: UTF8.self)
            cursor += length
            guard names.contains(name), values[name] == nil else {
                throw BarenError("Unexpected NewTX metric name")
            }
            // Rebuild the TFM directory with just the two numerical header
            // words. Use the normal TFM parser, including lig/kern checks.
            let words = 1 + size / 4
            var tfm = Data([UInt8(words >> 8), UInt8(words & 255), 0, 2])
            tfm.append(contentsOf: bytes[cursor..<(cursor + size)])
            values[name] = try TeXFontMetrics(data: tfm)
            cursor += size
        }
        guard values.count == names.count else { throw BarenError("Incomplete NewTX metrics") }
        return values
    }
}
