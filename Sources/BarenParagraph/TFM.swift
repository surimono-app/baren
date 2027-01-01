#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Character dimensions and interword glue from an 8-bit TeX Font Metric file.
/// Readers for JFM and OpenType have different contracts. TFM character codes
/// are font-encoding slots, not Unicode scalar values.
///
/// - Experimental: This declaration can change in a minor release.
public struct TeXFontMetrics: Sendable {
    public enum ParseError: Error, Equatable, Sendable {
        case invalidHeader
        case invalidTableLengths
        case invalidDesignSize
        case invalidFixWord
        case invalidCharacterIndex
    }

    public struct InterwordGlue: Equatable, Sendable {
        public let space: Int64
        public let stretch: Int64
        public let shrink: Int64
    }

    public let designSizeSP: Int64
    public let checksum: UInt32

    /// Information in a TFM character's list or extensible tag.
    public enum DelimiterVariant: Equatable, Sendable {
        case larger(UInt8)
        case extensible(top: UInt8?, middle: UInt8?, bottom: UInt8?, repeatSlot: UInt8)
    }

    public enum PairAction: Sendable, Equatable {
        case kern(UInt32)
        case ligature(operation: UInt8, replacement: UInt8)
    }

    /// The first lig/kern word may name TeX's implicit right boundary slot.
    /// This is distinct from a printed character with that numeric code.
    public var rightBoundaryCharacter: UInt8? {
        guard let first = ligatureInstructions.first, first >> 24 == 255 else { return nil }
        return UInt8(truncatingIfNeeded: first >> 16)
    }

    /// The last lig/kern instruction can point to a left boundary
    /// program independently of the implicit right boundary character.
    var hasLeftBoundaryProgram: Bool {
        guard let last = ligatureInstructions.last else { return false }
        return last >> 24 == 255
    }

    private struct CharacterDimensions: Sendable {
        let exists: Bool
        let width: UInt32
        let height: UInt32
        let depth: UInt32
        let italic: UInt32
        let delimiter: DelimiterVariant?
        let ligatureStart: UInt8?
    }

    private let firstCharacter: Int
    private let characters: [CharacterDimensions]
    private let ligatureInstructions: [UInt32]
    private let kerningWords: [UInt32]
    private let glueParameters: [UInt32]
    /// TFM slant is a signed 12.20 ratio. TeX stores the top 16 fractional bits without scaling by font size.
    public let slantSP: Int64
    private let xHeightParameter: UInt32
    private let extraSpaceParameter: UInt32
    private let quadParameter: UInt32
    private let mathParameters: [UInt32]

    /// TeX's built-in nullfont has no character slots and seven zero parameters.
    public static let null = Self()

    private init() {
        designSizeSP = 0
        checksum = 0
        firstCharacter = 0
        characters = []
        ligatureInstructions = []
        kerningWords = []
        glueParameters = [0, 0, 0]
        slantSP = 0
        xHeightParameter = 0
        extraSpaceParameter = 0
        quadParameter = 0
        mathParameters = []
    }

    public init(data: Data) throws {
        // An ordinary TFM has 15-bit word counts. Reject impossible inputs
        // before creating an indexed byte buffer (Data may be a slice).
        guard data.count >= 24, data.count <= 32767 * 4 + 512,
              data.count.isMultiple(of: 4) else { throw ParseError.invalidHeader }
        let bytes = Array(data)
        func halfword(_ offset: Int) -> Int {
            (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
        }
        func word(_ index: Int) -> UInt32 {
            let offset = index * 4
            return (UInt32(bytes[offset]) << 24)
                | (UInt32(bytes[offset + 1]) << 16)
                | (UInt32(bytes[offset + 2]) << 8)
                | UInt32(bytes[offset + 3])
        }
        let counts = (0..<12).map { halfword($0 * 2) }
        guard counts.allSatisfy({ $0 <= 32767 }) else { throw ParseError.invalidHeader }
        let fileWords = counts[0], headerWords = counts[1]
        let first = counts[2], last = counts[3]
        guard headerWords >= 2, last <= 255, first <= last + 1 else {
            throw ParseError.invalidHeader
        }
        let count = last + 1 - first
        let widthCount = counts[4], heightCount = counts[5]
        let depthCount = counts[6], italicCount = counts[7]
        let dimensionCounts = [widthCount, heightCount, depthCount, italicCount]
        guard dimensionCounts.allSatisfy({ $0 > 0 }),
              fileWords <= bytes.count / 4,
              fileWords == 6 + headerWords + count + counts[4...11].reduce(0, +) else {
            throw ParseError.invalidTableLengths
        }
        // TeX Live distributes some EC metrics in zero-padded 512-byte blocks.
        guard bytes[(4 * fileWords)...].allSatisfy({ $0 == 0 }) else {
            throw ParseError.invalidTableLengths
        }
        checksum = word(6)
        let rawDesignSize = word(7)
        guard rawDesignSize >= 0x0010_0000, rawDesignSize < 0x8000_0000 else {
            throw ParseError.invalidDesignSize
        }
        designSizeSP = Int64(rawDesignSize >> 4)
        let characterStart = 6 + headerWords
        var dimensionStart = characterStart + count
        var dimensionTables: [[UInt32]] = []
        func fixed(_ bits: UInt32) throws -> UInt32 {
            let top = bits >> 24
            guard top == 0 || top == 255 else { throw ParseError.invalidFixWord }
            return bits
        }
        for length in dimensionCounts {
            let table = try (dimensionStart..<(dimensionStart + length)).map { try fixed(word($0)) }
            guard table[0] == 0 else { throw ParseError.invalidFixWord }
            dimensionTables.append(table)
            dimensionStart += length
        }

        let kernStart = dimensionStart + counts[8]
        let recipes = kernStart + counts[9]
        ligatureInstructions = (dimensionStart..<kernStart).map(word)
        kerningWords = try (kernStart..<recipes).map { try fixed(word($0)) }
        func optionalPart(_ slot: UInt8) -> UInt8? { slot == 0 ? nil : slot }
        var loaded: [CharacterDimensions] = []
        loaded.reserveCapacity(count)
        for index in characterStart..<(characterStart + count) {
            let offset = index * 4
            let w = Int(bytes[offset])
            let h = Int(bytes[offset + 1] >> 4)
            let d = Int(bytes[offset + 1] & 15)
            let i = Int(bytes[offset + 2] >> 2)
            // TeX validates references even for slots with no glyph.
            let rawTag = bytes[offset + 2] & 3
            let target = Int(bytes[offset + 3])
            switch rawTag {
            case 1 where target >= counts[8], 3 where target >= counts[10]:
                throw ParseError.invalidCharacterIndex
            case 2:
                guard first <= target, target <= last else { throw ParseError.invalidCharacterIndex }
                // Like TeX, detect a cycle at its greatest slot. All earlier
                // links have already been checked for range and cycles.
                let slot = first + index - characterStart
                var next = target
                while next < slot {
                    let prior = 4 * (characterStart + next - first)
                    guard bytes[prior + 2] & 3 == 2 else { break }
                    next = Int(bytes[prior + 3])
                }
                guard next != slot else { throw ParseError.invalidCharacterIndex }
            default: break
            }
            guard w < widthCount, h < heightCount, d < depthCount, i < italicCount else {
                throw ParseError.invalidCharacterIndex
            }
            // A zero width index disables the glyph and its tag. Other
            // dimension indices are still readable by e-TeX for this slot.
            let tag = w == 0 ? 0 : rawTag
            let variant: DelimiterVariant?
            switch tag {
            case 2: variant = .larger(bytes[offset + 3])
            case 3:
                let part = 4 * (recipes + target)
                variant = .extensible(top: optionalPart(bytes[part]), middle: optionalPart(bytes[part + 1]),
                                      bottom: optionalPart(bytes[part + 2]), repeatSlot: bytes[part + 3])
            default: variant = nil
            }
            loaded.append(CharacterDimensions(exists: w != 0, width: dimensionTables[0][w],
                                              height: dimensionTables[1][h],
                                              depth: dimensionTables[2][d],
                                              italic: dimensionTables[3][i], delimiter: variant,
                                              ligatureStart: tag == 1 ? bytes[offset + 3] : nil))
        }
        firstCharacter = first
        characters = loaded

        // TeX fills missing font parameters through number 7 with zeroes.
        let parameterCount = counts[11]
        let parameterStart = fileWords - parameterCount
        mathParameters = parameterCount >= 8 ? try (7..<parameterCount).map { try fixed(word(parameterStart + $0)) } : []
        slantSP = parameterCount >= 1 ? Int64(Int32(bitPattern: word(parameterStart))) >> 4 : 0
        xHeightParameter = parameterCount >= 5 ? try fixed(word(parameterStart + 4)) : 0
        extraSpaceParameter = parameterCount >= 7 ? try fixed(word(parameterStart + 6)) : 0
        quadParameter = parameterCount >= 6 ? try fixed(word(parameterStart + 5)) : 0
        glueParameters = try (2...4).map { number in
            number <= parameterCount ? try fixed(word(parameterStart + number - 1)) : 0
        }
    }

    private func record(for character: UInt8) -> CharacterDimensions? {
        let index = Int(character) - firstCharacter
        guard characters.indices.contains(index) else { return nil }
        return characters[index]
    }

    private func dimensions(for character: UInt8) -> CharacterDimensions? {
        guard let entry = record(for: character), entry.exists else { return nil }
        return entry
    }

    // e-TeX queries the indexed fix_words within bc...ec independently
    // of char_exists. Glyph, ligature and delimiter lookups need a glyph.
    package func indexedDimensions(of character: UInt8) ->
        (width: UInt32, height: UInt32, depth: UInt32, italic: UInt32)? {
        guard let entry = record(for: character) else { return nil }
        return (entry.width, entry.height, entry.depth, entry.italic)
    }

    /// Convert a signed 12.20 fix_word with TeX's staged integer truncation
    /// (TeX82, Part 30, store_scaled). At 128 pt and above the preliminary
    /// halving matters. Rounding a Double to the nearest sp differs.
    public static func scaleFixWord(_ word: UInt32, sizeSP: Int64) -> Int64? {
        guard sizeSP >= 0, sizeSP < (1 << 27), word >> 24 == 0 || word >> 24 == 255 else { return nil }
        var z = sizeSP
        var alpha: Int64 = 16
        while z >= (1 << 23) {
            z /= 2
            alpha *= 2
        }
        let beta = 256 / alpha
        let b = Int64((word >> 16) & 255)
        let c = Int64((word >> 8) & 255)
        let d = Int64(word & 255)
        let low = ((d * z / 256 + c * z) / 256 + b * z) / beta
        return word >> 24 == 255 ? low - alpha * z : low
    }

    /// Returns nil for a missing character or an unsupported font size.
    public func width(of character: UInt8, at sizeSP: Int64) -> Int64? {
        guard let entry = dimensions(for: character) else { return nil }
        return Self.scaleFixWord(entry.width, sizeSP: sizeSP)
    }

    public func height(of character: UInt8, at sizeSP: Int64) -> Int64? {
        guard let entry = dimensions(for: character) else { return nil }
        return Self.scaleFixWord(entry.height, sizeSP: sizeSP)
    }

    public func depth(of character: UInt8, at sizeSP: Int64) -> Int64? {
        guard let entry = dimensions(for: character) else { return nil }
        return Self.scaleFixWord(entry.depth, sizeSP: sizeSP)
    }

    public func italicCorrection(of character: UInt8, at sizeSP: Int64) -> Int64? {
        guard let entry = dimensions(for: character) else { return nil }
        return Self.scaleFixWord(entry.italic, sizeSP: sizeSP)
    }

    /// Execute a TFM character's lig/kern program for one following slot.
    /// The restart instruction is only interpreted at the program entry.
    public func pairAction(after left: UInt8, before right: UInt8) -> PairAction? {
        guard let start = dimensions(for: left)?.ligatureStart else { return nil }
        if case .action(let action) = lookupPair(at: Int(start), before: right, characterEntry: true, step: {}) { return action }
        return nil
    }

    private enum PairLookup {
        case action(PairAction)
        case noMatch
        case malformed
    }

    private func lookupPair(
        at start: Int, before right: UInt8, characterEntry: Bool, step: () throws -> Void
    ) rethrows -> PairLookup {
        var index = start
        guard ligatureInstructions.indices.contains(index) else { return .malformed }
        // TeX restarts only at a character's program entry. The left
        // boundary enters the loop directly, as does a restart target.
        if characterEntry, ligatureInstructions[index] >> 24 > 128 {
            try step()
            index = Int(ligatureInstructions[index] & 65535)
        }
        while ligatureInstructions.indices.contains(index) {
            try step()
            let instruction = ligatureInstructions[index]
            let skip = Int(instruction >> 24)
            if skip > 128 {
                // This word halts the scan unconditionally. Its address
                // must still point into the table, as in TeX's font loader.
                let address = Int(instruction & 65535)
                return ligatureInstructions.indices.contains(address) ? .noMatch : .malformed
            }
            if UInt8(truncatingIfNeeded: instruction >> 16) == right {
                let op = UInt8(truncatingIfNeeded: instruction >> 8)
                let rest = UInt8(truncatingIfNeeded: instruction)
                if op < 128 { return .action(.ligature(operation: op, replacement: rest)) }
                let position = Int(op - 128) * 256 + Int(rest)
                guard kerningWords.indices.contains(position) else { return .malformed }
                return .action(.kern(kerningWords[position]))
            }
            if skip == 128 { return .noMatch }
            index += 1 + skip
        }
        return .malformed
    }

    public func mathParameter(_ number: Int, at sizeSP: Int64) -> Int64? {
        guard number >= 8, mathParameters.indices.contains(number - 8) else { return nil }
        return Self.scaleFixWord(mathParameters[number - 8], sizeSP: sizeSP)
    }

    public func delimiterVariant(of character: UInt8) -> DelimiterVariant? {
        dimensions(for: character)?.delimiter
    }

    /// The fifth TFM parameter supplies the current font's ex unit.
    public func xHeight(at sizeSP: Int64) -> Int64? {
        Self.scaleFixWord(xHeightParameter, sizeSP: sizeSP)
    }

    /// The sixth TFM parameter. TeX adds two quads when measuring the line before a display.
    public func quad(at sizeSP: Int64) -> Int64? {
        Self.scaleFixWord(quadParameter, sizeSP: sizeSP)
    }

    /// TFM parameter seven, added when the current sentence space factor reaches 2000.
    public func extraSpace(at sizeSP: Int64) -> Int64? {
        Self.scaleFixWord(extraSpaceParameter, sizeSP: sizeSP)
    }

    public func interwordGlue(at sizeSP: Int64) -> InterwordGlue? {
        guard let space = Self.scaleFixWord(glueParameters[0], sizeSP: sizeSP),
              let stretch = Self.scaleFixWord(glueParameters[1], sizeSP: sizeSP),
              let shrink = Self.scaleFixWord(glueParameters[2], sizeSP: sizeSP) else { return nil }
        return InterwordGlue(space: space, stretch: stretch, shrink: shrink)
    }
}

extension TeXFontMetrics {
    /// Experimental. Shape one horizontal run of 8-bit font slots.
    /// The caller chooses the two boundaries and maps input indices to
    /// source positions. This operation does not modify a paragraph.
    package func shapeLigKern(
        _ slots: [UInt8], at sizeSP: Int64, leftBoundary: Bool = true, rightBoundary: Bool = true,
        limits: LigKernLimits = LigKernLimits(), checkpoint: @escaping () throws -> Void = {}
    ) throws -> LigKernResult {
        guard (0..<(1 << 27)).contains(sizeSP) else { throw LigKernError.invalidFontSize }
        return try LigKernMatcher.shape(slots, in: ShapingMetrics(font: self, sizeSP: sizeSP),
                                        leftBoundary: leftBoundary, rightBoundary: rightBoundary,
                                        limits: limits, checkpoint: checkpoint)
    }

    private struct ShapingMetrics: LigKernMetrics {
        let font: TeXFontMetrics
        let sizeSP: Int64

        var rightBoundarySlot: UInt8? { font.rightBoundaryCharacter }
        var hasLeftBoundaryProgram: Bool { font.hasLeftBoundaryProgram }

        func advance(of slot: UInt8) -> Int64? { font.width(of: slot, at: sizeSP) }

        func action(after left: LigKernLeft, before right: UInt8, work: inout LigKernWork) throws -> LigKernAction? {
            let start: Int
            let characterEntry: Bool
            switch left {
            case .glyph(let slot):
                guard let entry = font.dimensions(for: slot)?.ligatureStart else { return nil }
                start = Int(entry)
                characterEntry = true
            case .boundary:
                guard let marker = font.ligatureInstructions.last, marker >> 24 == 255 else { return nil }
                start = Int(marker & 65535)
                characterEntry = false
            }
            switch try font.lookupPair(at: start, before: right, characterEntry: characterEntry,
                                       step: { try work.step() }) {
            case .noMatch: return nil
            case .malformed: throw LigKernError.invalidProgram
            case .action(.ligature(let operation, let replacement)):
                return .ligature(opcode: operation, replacement: replacement)
            case .action(.kern(let word)):
                guard let amount = TeXFontMetrics.scaleFixWord(word, sizeSP: sizeSP) else {
                    throw LigKernError.invalidProgram
                }
                return .kern(amount)
            }
        }
    }
}
