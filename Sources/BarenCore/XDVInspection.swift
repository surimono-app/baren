#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// XeTeX v7 native-font records. Coordinates are DVI coordinates in sp,
/// relative to the DVI origin (before a driver's paper offset or transformations).
/// Special payloads stay opaque. Pages touched by a link range also
/// retain stack depths so a driver can break it at the same boundaries.
///
/// - Experimental: This declaration can change in a minor release.
public struct XDVInspection: Codable, Sendable {
    public struct Font: Codable, Equatable, Sendable {
        public let id, sizeSP, faceIndex: Int64
        public let name: String
        public let vertical: Bool
        public let rgba, extend, slant, embolden: Int64?
    }
    public struct Glyph: Codable, Sendable {
        public let id, xSP, ySP: Int64
    }
    public struct Run: Codable, Sendable {
        public let fontID, xSP, ySP, widthSP: Int64
        public let actualText: String?
        public let glyphs: [Glyph]
    }
    public struct Rule: Codable, Sendable {
        public let xSP, baselineSP, heightSP, widthSP: Int64
    }
    public struct Special: Codable, Sendable {
        public let xSP, ySP: Int64
        public let payload: Data
    }
    public enum Operation: String, Codable, Sendable { case run, rule, special }

    /// The shallowest stack level reached since the preceding paint
    /// operation, then the stack depth at this operation. Both start at
    /// zero on a new page. A pop followed by a push can split a link even
    /// when two consecutive operations are at the same depth.
    public struct StackStep: Codable, Equatable, Sendable {
        public let unwindTo: UInt16
        public let depth: UInt16
    }

    public struct Page: Codable, Sendable {
        /// Parallel to order on pages containing or continuing range links.
        public fileprivate(set) var linkStack: [StackStep]?
        public fileprivate(set) var counters: [Int64]?
        public fileprivate(set) var order: [Operation]?
        public fileprivate(set) var runs: [Run] = []
        public fileprivate(set) var rules: [Rule] = []
        public fileprivate(set) var specials: [Special] = []
    }

    public let maximumHeightSP, maximumWidthSP: Int64?
    public let version: Int
    public let fonts: [Font]
    public let pages: [Page]

    public static let maximumBytes = 16 * 1_048_576

    /// Inspect a native-font XDV. TFM glyph instructions and unsupported XDV
    /// extensions fail with their byte offset instead of producing partial geometry.
    public static func inspect(_ data: Data) throws -> Self {
        try JobDeadline.check()
        guard data.count <= maximumBytes else { throw BarenError("XDV exceeds 16 MiB") }
        var reader = NativeXDV(bytes: Array(data))
        return try reader.document()
    }
}

private struct NativeXDV {
    let bytes: [UInt8]
    var position = 0, opcodeOffset = 0
    var pageOffset = -1, postOffset = -1, maximumDepth = 0, records = 0
    var maximumHeightSP: Int64 = 0, maximumWidthSP: Int64 = 0
    var open = false
    var page = XDVInspection.Page(), pages: [XDVInspection.Page] = []
    var fonts: [Int64: XDVInspection.Font] = [:]
    var used: Set<Int64> = [], inPostamble: Set<Int64> = []
    var selected: Int64?
    var steps: [XDVInspection.StackStep] = []
    var minimumDepth = 0
    var rangeOpen = false, recordsRange = false

    mutating func append(_ operation: XDVInspection.Operation) {
        page.order?.append(operation)
        steps.append(.init(unwindTo: UInt16(minimumDepth), depth: UInt16(stack.count)))
        minimumDepth = stack.count
    }

    // Horizontal, vertical, w, x, y, z as stored by DVI's push/pop instructions.
    var regs = [Int64](repeating: 0, count: 6), stack: [[Int64]] = []

    func error(_ message: String) -> BarenError { BarenError("XDV offset " + String(opcodeOffset) + ": " + message) }

    mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= bytes.count - position else { throw error("truncated operand") }
        let start = position
        position += count
        return bytes[start..<position]
    }

    mutating func number(_ length: Int, signed: Bool = false) throws -> Int64 {
        let field = try take(length)
        var n: Int64 = signed && field.first! >= 128 ? -1 : 0
        for byte in field { n = (n << 8) | Int64(byte) }
        return n
    }

    mutating func units() throws {
        let numerator = try number(4), denominator = try number(4), mag = try number(4)
        guard numerator == 25_400_000, denominator == 473_628_672, mag == 1000 else {
            throw error("expected standard sp units at magnification 1000")
        }
    }

    mutating func nativeFont() throws {
        let id = try number(4, signed: true), size = try number(4, signed: true), flags = try number(2)
        guard size > 0, flags & ~0x7300 == 0 else { throw error("unsupported native font size or flags") }
        let length = try Int(number(1))
        guard let name = String(bytes: try take(length), encoding: .utf8), !name.isEmpty else {
            throw error("invalid native font name")
        }
        let faceIndex = try number(4)
        let font = try XDVInspection.Font(id: id, sizeSP: size, faceIndex: faceIndex, name: name,
            vertical: flags & 0x0100 != 0,
            rgba: flags & 0x0200 != 0 ? number(4) : nil,
            extend: flags & 0x1000 != 0 ? number(4, signed: true) : nil,
            slant: flags & 0x2000 != 0 ? number(4, signed: true) : nil,
            embolden: flags & 0x4000 != 0 ? number(4, signed: true) : nil)
        if let old = fonts[id], old != font { throw error("conflicting native font definitions") }
        guard fonts[id] != nil || fonts.count < 4096 else { throw error("too many native fonts") }
        fonts[id] = font
        if postOffset >= 0 { inPostamble.insert(id) }
    }

    mutating func nativeRun(hasText: Bool) throws {
        guard let id = selected, fonts[id] != nil else { throw error("glyph run has no selected native font") }
        let text: String?
        if hasText {
            let count = try Int(number(2))
            let words = try (0..<count).map { _ in try UInt16(number(2)) }
            guard let decoded = String(validating: words, as: UTF16.self) else { throw error("invalid UTF-16 text") }
            text = decoded
        } else { text = nil }
        let width = try number(4, signed: true), count = try Int(number(2))
        try addRecords(count + 1)
        var positions: [(Int64, Int64)] = []
        for _ in 0..<count {
            let x = try number(4, signed: true), y = try number(4, signed: true)
            positions.append((regs[0] + x, regs[1] + y))
        }
        let glyphs = try positions.map { try XDVInspection.Glyph(id: number(2), xSP: $0.0, ySP: $0.1) }
        append(.run)
        page.runs.append(.init(fontID: id, xSP: regs[0], ySP: regs[1], widthSP: width,
                              actualText: text, glyphs: glyphs))
        used.insert(id)
        regs[0] += width
    }

    mutating func addRecords(_ count: Int) throws {
        records += count
        guard records <= 150_000 else { throw error("too many page records") }
    }

    mutating func pageOperation(_ op: Int) throws {
        switch op {
        case 132, 137:
            try addRecords(1)
            let h = try number(4, signed: true), w = try number(4, signed: true)
            if h > 0, w > 0 {
                append(.rule)
                page.rules.append(.init(xSP: regs[0], baselineSP: regs[1], heightSP: h, widthSP: w))
            }
            if op == 132 { regs[0] += w }
        case 140:
            guard stack.isEmpty else { throw error("nonempty stack at end of page") }
            if recordsRange { page.linkStack = steps }
            steps.removeAll(keepingCapacity: !recordsRange)
            minimumDepth = 0
            recordsRange = rangeOpen
            pages.append(page)
            page = .init()
            open = false
        case 141:
            guard stack.count < 512 else { throw error("DVI stack exceeds 512") }
            stack.append(regs); maximumDepth = max(stack.count, maximumDepth)
        case 142:
            guard let saved = stack.popLast() else { throw error("DVI stack underflow") }
            regs = saved
            minimumDepth = min(minimumDepth, stack.count)
        case 143...146, 157...160:
            let axis = op < 157 ? 0 : 1, first = axis == 0 ? 142 : 156
            let delta = try number(op - first, signed: true)
            regs[axis] += delta
        case 147...156, 161...170:
            let axis = op < 161 ? 0 : 1, index = axis == 0 ? op - 147 : op - 161
            let register = 2 + axis * 2 + index / 5, width = index % 5
            if width != 0 { regs[register] = try number(width, signed: true) }
            regs[axis] += regs[register]
        case 171...234: selected = Int64(op - 171)
        case 235...238: selected = try number(op - 234, signed: op == 238)
        case 239...242:
            try addRecords(1)
            let size = try number(op - 238)
            guard size <= Int64(bytes.count - position) else { throw error("truncated special") }
            let payload = try Data(take(Int(size)))
            if let opening = XDVDriverLinks.rangeBoundary(payload) {
                rangeOpen = opening
                recordsRange = true
            }
            append(.special)
            page.specials.append(.init(xSP: regs[0], ySP: regs[1], payload: payload))
        case 253, 254: try nativeRun(hasText: op == 254)
        default: throw error("unsupported page opcode " + String(op))
        }
    }

    mutating func document() throws -> XDVInspection {
        guard try number(1) == 247, try number(1) == 7 else { throw error("expected an XDV v7 preamble") }
        try units()
        let comment = try Int(number(1))
        _ = try take(comment)
        var instructions = 0
        while position < bytes.count {
            if instructions.isMultiple(of: 1024) { try JobDeadline.check() }
            instructions += 1
            guard instructions <= 2_000_000 else { throw error("too many XDV instructions") }
            opcodeOffset = position
            let op = try Int(number(1))
            switch op {
            case 138: continue
            case 139:
                guard !open, postOffset < 0, pages.count < 2048 else { throw error("unexpected page start") }
                page.counters = try (0..<10).map { _ in try number(4, signed: true) }
                page.order = []
                guard try number(4, signed: true) == Int64(pageOffset) else { throw error("broken page chain") }
                open = true; pageOffset = opcodeOffset; regs = Array(repeating: 0, count: 6); selected = nil
            case 248:
                guard !open, postOffset < 0, try number(4, signed: true) == Int64(pageOffset) else { throw error("invalid postamble") }
                postOffset = opcodeOffset
                try units()
                maximumHeightSP = try number(4)
                maximumWidthSP = try number(4)
                let depth = try number(2), count = try number(2)
                guard depth >= Int64(maximumDepth), count == Int64(pages.count) else { throw error("postamble disagrees with pages") }
            case 249:
                guard postOffset >= 0, try number(4, signed: true) == Int64(postOffset), try number(1) == 7 else {
                    throw error("invalid trailer")
                }
                let tail = bytes[position...]
                guard tail.count >= 4, tail.allSatisfy({ $0 == 223 }), used.isSubset(of: inPostamble) else {
                    throw error("invalid trailer padding or missing font in postamble")
                }
                return XDVInspection(maximumHeightSP: maximumHeightSP, maximumWidthSP: maximumWidthSP, version: 7, fonts: fonts.values.sorted { $0.id < $1.id }, pages: pages)
            case 252: try nativeFont()
            default:
                guard open else { throw error("opcode outside page") }
                try pageOperation(op)
            }
        }
        throw error("missing trailer")
    }
}
