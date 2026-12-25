#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Parse the original TFM bytes once, on the first Latin Modern request.
enum LatinModernMetrics {
    private static let catalog = Result { () throws -> [String: TeXFontMetrics] in
        guard let bytes = Data(base64Encoded: LatinModernPacked.base64, options: .ignoreUnknownCharacters) else {
            throw BarenError("Invalid embedded Latin Modern metric data")
        }
        var result: [String: TeXFontMetrics] = [:]
        var offset = 0
        while offset < bytes.count {
            guard bytes.count - offset >= 3 else { throw BarenError("Truncated Latin Modern metric header") }
            let nameBytes = Int(bytes[offset])
            let metricBytes = Int(bytes[offset + 1]) * 256 + Int(bytes[offset + 2])
            offset += 3
            guard nameBytes > 0, metricBytes > 0, nameBytes + metricBytes <= bytes.count - offset else {
                throw BarenError("Invalid Latin Modern metric entry")
            }
            let name = String(decoding: bytes[offset..<(offset + nameBytes)], as: UTF8.self)
            offset += nameBytes
            guard result[name] == nil else { throw BarenError("Duplicate Latin Modern font " + name) }
            result[name] = try TeXFontMetrics(data: Data(bytes[offset..<(offset + metricBytes)]))
            offset += metricBytes
        }
        return result
    }

    // Only an exact member of the existing embedded catalog qualifies.
    static func bundledMetric(named name: String) throws -> TeXFontMetrics? {
        try catalog.get()[name]
    }

    static func names() throws -> [String] { try catalog.get().keys.sorted() }

    static func metrics(named name: String) throws -> TeXFontMetrics {
        guard let font = try bundledMetric(named: name) else { throw BarenError("Unsupported Latin Modern font " + name) }
        return font
    }
}
