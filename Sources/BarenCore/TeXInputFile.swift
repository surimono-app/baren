#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Keep original bytes when a physical TeX file cannot be represented as UTF-8.
/// The lexer decides whether those bytes are actually read under the current catcodes.
enum TeXInputFile: Sendable {
    case text(String)
    case bytes(Data)
    // Unicode text with a distinct physical representation. The host may
    // supply a lossless decoding or Foundation may consume a UTF-8 BOM.
    case decodedUTF8(String, Data)

    init(data: Data) {
        // A mapped Data can change when another writer updates its file, even
        // though this value is let-bound. Own the bytes before observing them.
        let owned = data.withUnsafeBytes { buffer -> Data in
            guard let address = buffer.baseAddress else { return Data() }
            return Data(bytes: address, count: buffer.count)
        }
        if let value = String(data: owned, encoding: .utf8) {
            self = Self.isUTF8(owned, of: value) ? .text(value) : .decodedUTF8(value, owned)
        } else { self = .bytes(owned) }
    }

    static func hasPNGEnvelope(_ data: Data, path: String) -> Bool {
        path.hasSuffix(".png") && hasPNGHeaderAndTrailer(data)
    }

    // Identify the container at an EPS read regardless of filename casing.
    // Input accounting still requires the original lowercase .png suffix.
    var hasPNGHeaderAndTrailer: Bool {
        if case .bytes(let data) = self { return Self.hasPNGHeaderAndTrailer(data) }
        return false
    }

    private static func hasPNGHeaderAndTrailer(_ data: Data) -> Bool {
        data.count >= 45 &&
            data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82]) &&
            data.suffix(12).elementsEqual([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130])
    }

    func hasPNGEnvelope(path: String) -> Bool {
        // The initial 0x89 cannot be decoded as UTF-8.
        if case .bytes(let data) = self { return Self.hasPNGEnvelope(data, path: path) }
        return false
    }

    // Input limits must cover both the original and the decoded text.
    var byteCount: Int {
        if case let .decodedUTF8(text, original) = self { return max(text.utf8.count, original.count) }
        return physicalByteCount
    }

    var physicalByteCount: Int {
        switch self {
        case .text(let text): return text.utf8.count
        case .bytes(let bytes), .decodedUTF8(_, let bytes): return bytes.count
        }
    }

    var originalBytes: Data {
        switch self {
        case .text(let text): return Data(text.utf8)
        case .bytes(let bytes), .decodedUTF8(_, let bytes): return bytes
        }
    }

    // Cache identity also includes the decoding mode. A String can retain a
    // leading U+FEFF which Foundation consumes when decoding the same bytes.
    // Ordinary UTF-8 Data is already normalized to .text by init(data:).
    func sameBytes(as other: Self) -> Bool {
        switch (self, other) {
        case let (.text(left), .text(right)): return Self.isUTF8(left.utf8, of: right)
        case let (.bytes(left), .bytes(right)): return left == right
        case let (.decodedUTF8(lhs, left), .decodedUTF8(rhs, right)):
            return left == right && Self.isUTF8(lhs.utf8, of: rhs)
        default: return false
        }
    }

    // Compare the stored bytes in place. Only a bridged string without
    // contiguous UTF-8 needs its iterator.
    private static func isUTF8<Bytes: Collection>(_ bytes: Bytes, of text: String) -> Bool where Bytes.Element == UInt8 {
        let same = text.utf8.withContiguousStorageIfAvailable { left in
            bytes.withContiguousStorageIfAvailable { left.elementsEqual($0) }
        }
        return (same ?? nil) ?? text.utf8.elementsEqual(bytes)
    }

    func utf8Text(path: String) throws -> String {
        switch self {
        case .text(let value), .decodedUTF8(let value, _): return value
        case .bytes: throw BarenError("Input is not valid UTF-8: " + path)
        }
    }

    /// Valid sequences keep the usual Unicode behavior, including Unicode in a
    /// file with erroneous bytes in a comment. Only malformed octets are marked.
    func forTeX() -> (text: String, rawOctets: Set<Int>) {
        switch self {
        case .text(let text), .decodedUTF8(let text, _): return (text, [])
        case .bytes(let bytes):
            var parser = Unicode.UTF8.ForwardParser(), iterator = bytes.makeIterator()
            var scalars = String.UnicodeScalarView(), raw = Set<Int>()
            var byteIndex = bytes.startIndex, offset = 0
            while true {
                switch parser.parseScalar(from: &iterator) {
                case .valid(let encoded):
                    scalars.append(Unicode.UTF8.decode(encoded))
                    byteIndex += encoded.count
                    offset += 1
                case .error(let count):
                    for byte in bytes[byteIndex..<(byteIndex + count)] {
                        raw.insert(offset)
                        scalars.append(Unicode.Scalar(byte))
                        offset += 1
                    }
                    byteIndex += count
                case .emptyInput:
                    return (String(scalars), raw)
                }
            }
        }
    }
}

struct ResolvedInput {
    let path: String
    let file: TeXInputFile
    let origin: String
    var isDistribution = false
    var verifiedTextForUpTeX = false
    var modificationTime: BarenFileTime? = nil
    var text: String { get throws { try file.utf8Text(path: path) } }

    func makeReader() -> TeXReader {
        // Opening an empty real file installs one empty line. An empty
        // scantokens input reaches everyeof immediately without this line.
        let source = file.forTeX()
        return TeXReader(file: path, text: source.text.isEmpty ? "\n" : source.text,
                         octets: source.rawOctets, physicalOctets: !source.rawOctets.isEmpty,
                         verifiedTextForUpTeX: verifiedTextForUpTeX)
    }
}
