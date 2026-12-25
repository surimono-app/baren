#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// The character-type, dimension and glue/kern tables of a binary JFM.
/// Callers supply font-encoding values (Unicode for the stock upTeX JFMs).
package struct JapaneseFontMetrics: Sendable {
    package enum Direction: String, Codable, Sendable { case horizontal, vertical }
    package enum ParseError: Error, Equatable { case invalidHeader, invalidTable, invalidType, invalidProgram, invalidSize }
    package struct Dimensions: Equatable, Sendable {
        package let widthSP, heightSP, depthSP, italicSP: Int64
    }
    package enum PairAdjustment: Equatable, Sendable {
        case kern(Int64)
        case glue(widthSP: Int64, stretchSP: Int64, shrinkSP: Int64)
        package var widthSP: Int64 {
            switch self {
            case .kern(let width), .glue(let width, _, _): return width
            }
        }
    }
    package let direction: Direction
    package let designSizeSP: Int64
    package let checksum: UInt32
    package var typeCount: Int { types.count }
    private struct TypeInfo: Sendable {
        let width, height, depth, italic: UInt32
        let program: Int?
    }
    private let codes: [Int: Int]
    private let types: [TypeInfo]
    private let instructions, kerns, glues, parameters: [UInt32]

    package init(data: Data) throws {
        guard data.count >= 28, data.count <= 4 * 32767, data.count.isMultiple(of: 4) else { throw ParseError.invalidHeader }
        let bytes = Array(data)
        func half(_ i: Int) -> Int { Int(bytes[i * 2]) << 8 | Int(bytes[i * 2 + 1]) }
        func word(_ i: Int) -> UInt32 { UInt32(half(i * 2)) << 16 | UInt32(half(i * 2 + 1)) }
        switch half(0) {
        case 11: direction = .horizontal
        case 9: direction = .vertical
        default: throw ParseError.invalidHeader
        }
        let counts = (0..<14).map(half)
        let nt = counts[1], lf = counts[2], lh = counts[3], bc = counts[4], ec = counts[5]
        guard lf * 4 == bytes.count, nt > 0, lh >= 2, bc == 0, ec <= 255,
              counts[6...9].allSatisfy({ $0 > 0 }), counts[12].isMultiple(of: 3),
              lf == 7 + lh + nt + ec + 1 + counts[6...13].reduce(0,+) else { throw ParseError.invalidTable }
        checksum = word(7)
        let design = word(8)
        guard design >= 0x10_0000, design < 0x8000_0000 else { throw ParseError.invalidSize }
        designSizeSP = Int64(design >> 4)
        var offset = 7 + lh
        guard word(offset) == 0 else { throw ParseError.invalidType }
        var map: [Int: Int] = [:], previous = -1
        for i in (offset + 1)..<(offset + nt) {
            let raw = word(i)
            let code = Int(raw >> 16) | (Int(raw >> 8) & 255) << 16, type = Int(raw & 255)
            guard code > previous, type <= ec else { throw ParseError.invalidType }
            map[code] = type
            previous = code
        }
        codes = map
        offset += nt
        let info = (offset..<(offset + ec + 1)).map(word)
        offset += info.count
        func table(_ count: Int) -> [UInt32] {
            defer { offset += count }
            return (offset..<(offset + count)).map(word)
        }
        func fixed(_ values: [UInt32]) throws -> [UInt32] {
            guard values.allSatisfy({ $0 >> 24 == 0 || $0 >> 24 == 255 }) else { throw ParseError.invalidTable }
            return values
        }
        let widths = try fixed(table(counts[6])), heights = try fixed(table(counts[7]))
        let depths = try fixed(table(counts[8])), italics = try fixed(table(counts[9]))
        guard [widths, heights, depths, italics].allSatisfy({ $0.first == 0 }) else { throw ParseError.invalidTable }
        let program = table(counts[10])
        instructions = program
        kerns = try fixed(table(counts[11]))
        glues = try fixed(table(counts[12]))
        parameters = table(counts[13])
        _ = try fixed(Array(parameters.dropFirst())) // slant is a dimensionless fix_word
        types = try info.map { raw in
            let w = Int(raw >> 24), h = Int(raw >> 20 & 15), d = Int(raw >> 16 & 15)
            let i = Int(raw >> 10 & 63), tag = raw >> 8 & 3
            guard w < widths.count, h < heights.count, d < depths.count, i < italics.count, tag < 2 else {
                throw ParseError.invalidType
            }
            var first: Int?
            if tag == 1 {
                var index = Int(raw & 255)
                guard program.indices.contains(index) else { throw ParseError.invalidProgram }
                if program[index] >> 24 > 128 { index = Int(program[index] & 65535) }
                guard program.indices.contains(index) else { throw ParseError.invalidProgram }
                first = index
            }
            return TypeInfo(width: widths[w], height: heights[h], depth: depths[d], italic: italics[i], program: first)
        }
        for (index, raw) in program.enumerated() where raw >> 24 <= 128 {
            let skip = Int(raw >> 24), op = Int(raw & 65535)
            guard Int(raw >> 16 & 255) <= ec,
                  (op >= 32768 ? op - 32768 < kerns.count : 3 * op + 2 < glues.count),
                  skip == 128 || index + skip + 1 < program.count else { throw ParseError.invalidProgram }
        }
    }

    package func characterType(_ code: Int) -> Int { codes[code] ?? 0 }

    package func dimensions(of code: Int, at sizeSP: Int64) throws -> Dimensions {
        let type = types[characterType(code)]
        return try Dimensions(widthSP: scale(type.width, sizeSP), heightSP: scale(type.height, sizeSP),
                              depthSP: scale(type.depth, sizeSP), italicSP: scale(type.italic, sizeSP))
    }

    package func adjustment(from left: Int, to right: Int, at sizeSP: Int64) throws -> PairAdjustment? {
        guard var i = types[characterType(left)].program else { return nil }
        let target = characterType(right)
        while true {
            let raw = instructions[i], skip = Int(raw >> 24)
            if skip > 128 { return nil }
            if Int(raw >> 16 & 255) == target {
                let value = Int(raw & 65535)
                if value >= 32768 { return try .kern(scale(kerns[value - 32768], sizeSP)) }
                let j = 3 * value
                return try .glue(widthSP: scale(glues[j], sizeSP), stretchSP: scale(glues[j + 1], sizeSP),
                                 shrinkSP: scale(glues[j + 2], sizeSP))
            }
            if skip == 128 { return nil }
            i += skip + 1
        }
    }

    /// Parameters 2 onward are dimensions. The slant (parameter 1) is unitless.
    package func parameter(_ number: Int, at sizeSP: Int64) throws -> Int64? {
        guard number >= 2, number <= parameters.count else { return nil }
        return try scale(parameters[number - 1], sizeSP)
    }

    private func scale(_ word: UInt32, _ size: Int64) throws -> Int64 {
        guard let value = TeXFontMetrics.scaleFixWord(word, sizeSP: size) else { throw ParseError.invalidSize }
        return value
    }
}
