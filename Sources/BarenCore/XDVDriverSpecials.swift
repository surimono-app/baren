#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// A positioned pdf:image references a separate driver resource. Neither
/// successful inspection nor spelling a name is permission to reference it.
struct XDVDriverSpecials {
    private struct Resource {
        let isPDF: Bool
        let pages: Int
    }

    // Paths are driver bytes. Swift String equality folds canonically
    // equivalent spellings, which may be separate resources on the host.
    private let images: [[UInt8]: Resource]

    init(_ resources: [XDVInspection.ImageResource]) throws {
        guard resources.count <= 4096 else { throw BarenError("XDV output: too many image names") }
        var remaining = 1_048_576
        var table: [[UInt8]: Resource] = [:]
        for item in resources {
            try JobDeadline.check()
            let path = item.name, count = item.pageCount
            let n = path.utf8.prefix(1025).count
            guard n <= min(1024, remaining), (1...32767).contains(count),
                  Self.validPath(path.utf8) else { throw BarenError("XDV output: invalid image name or page count") }
            remaining -= n
            let suffix = path.split(separator: ".").last?.lowercased()
            let pdf = suffix == "pdf"
            guard path.utf8.contains(46),
                  pdf || (count == 1 && (suffix == "png" || suffix == "jpg" || suffix == "jpeg")) else {
                throw BarenError("XDV output: expected a PDF or a single PNG or JPEG image")
            }
            let key = Array(path.utf8)
            guard table[key] == nil else { throw BarenError("XDV output: duplicate image name") }
            table[key] = Resource(isPDF: pdf, pages: count)
        }
        images = table
    }

    private static func validPath(_ bytes: String.UTF8View) -> Bool {
        for part in bytes.split(separator: 47, omittingEmptySubsequences: false) {
            guard let first = part.first, first != 46, first != 32, first != 45,
                  part.last != 32, part.last != 46, part.count <= 255 else { return false }
            for byte in part {
                switch byte {
                case 32, 43, 45, 46, 48...57, 65...90, 95, 97...122, 128...255: continue
                default: return false
                }
            }
        }
        return !bytes.isEmpty
    }

    /// XeTeX writes a signed, fixed-point decimal with at most five
    /// fractional digits. Work in hundred-thousandths to test singularity
    /// exactly. Serialization keeps the original bytes, including rounding.
    private static func coefficient(_ token: String) throws -> Int64 {
        let error = BarenError("Expected an XDV matrix coefficient")
        var input = token.utf8[...]
        let negative = input.first == 45
        if negative { input.removeFirst() }
        let whole = input.prefix { (48...57).contains($0) }
        guard (1...5).contains(whole.count) else { throw error }
        let integer = whole.reduce(Int64(0)) { $0 * 10 + Int64($1 - 48) }
        input.removeFirst(whole.count)
        var result = integer * 100_000
        if !input.isEmpty {
            guard input.removeFirst() == 46, (1...5).contains(input.count) else { throw error }
            var weight: Int64 = 10_000
            for digit in input {
                guard (48...57).contains(digit) else { throw error }
                result += Int64(digit - 48) * weight
                weight /= 10
            }
        }
        guard result < 3_276_800_000 || (negative && result == 3_276_800_000) else { throw error }
        return negative ? -result : result
    }

    func checkImage(_ payload: Data) throws {
        guard payload.count <= 2048, payload.allSatisfy({ $0 >= 32 && $0 != 127 }) else {
            throw BarenError("Expected a bounded single-line image record")
        }
        var reader = PDFByteReader(Array(payload)[...])
        try reader.expect("pdf:image")
        try reader.expect("matrix")
        let m = try (0..<6).map { _ in try Self.coefficient(reader.token()) }
        guard m[0].multipliedFullWidth(by: m[3]) != m[1].multipliedFullWidth(by: m[2]) else {
            throw BarenError("Singular image matrix")
        }
        try reader.expect("page")
        let number = try reader.token()
        guard number.utf8.count <= 5, number.utf8.allSatisfy({ (48...57).contains($0) }),
              let page = Int(number), page <= 32767 else {
            throw BarenError("Expected an XDV image page in 0...32767")
        }
        reader.skipSpace()
        let hasBox = reader.bytes.starts(with: "pagebox".utf8)
        if hasBox {
            try reader.expect("pagebox")
            let box = try reader.token()
            guard ["cropbox", "mediabox", "bleedbox", "artbox", "trimbox"].contains(box) else {
                throw BarenError("Unsupported image page box")
            }
        }
        reader.skipSpace()
        try reader.literal("(")
        if reader.bytes.starts(with: "./".utf8) { try reader.literal("./") }
        let name = reader.bytes.prefix { $0 != 41 }
        _ = try reader.take(name.count)
        try reader.literal(")")
        try reader.finish()
        guard let resource = images[Array(name)] else { throw BarenError("Image is not in the authorized list") }
        // Page zero is XeTeX's default. A raster has no PDF page boxes.
        guard resource.isPDF ? page <= resource.pages : page == 0 && !hasBox else {
            throw BarenError("Image page or page box does not match the resource")
        }
    }
}
