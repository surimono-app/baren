#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

// Little-endian fields of a Baren definition archive. The source bound
// limits the number of *decoded* tokens independently of the byte bound.
// No object graph, stack addresses or implementation-specific enum tags.
enum FormatWire {
    static let magic: [UInt8] = Array("BarenDF".utf8) + [0]
    static let version = 1
    static let byteLimit = 2 * 1024 * 1024
    static let tokenLimit = 2 * DefinitionFormat.maxBytes

    struct Writer {
        var bytes: [UInt8] = []

        mutating func number(_ n: Int) throws {
            guard let word = UInt32(exactly: n) else { throw FormatMiss.invalid }
            for shift in stride(from: 0, to: 32, by: 8) {
                bytes.append(UInt8(truncatingIfNeeded: word >> shift))
            }
        }

        mutating func string(_ text: String) throws {
            try number(text.utf8.count)
            guard text.utf8.count <= byteLimit - bytes.count else { throw FormatMiss.invalid }
            bytes.append(contentsOf: text.utf8)
        }
    }

    struct Reader {
        let bytes: [UInt8]
        private(set) var offset = 0
        private var remaining = tokenLimit

        init(_ data: Data) throws {
            guard data.count <= byteLimit else { throw FormatMiss.invalid }
            bytes = Array(data)
        }

        var atEnd: Bool { offset == bytes.count }

        mutating func byte() throws -> UInt8 {
            guard offset < bytes.count else { throw FormatMiss.invalid }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func word() throws -> UInt32 {
            var word: UInt32 = 0
            for shift in stride(from: 0, to: 32, by: 8) { word |= UInt32(try byte()) << shift }
            return word
        }

        mutating func number(max: Int) throws -> Int {
            guard let n = Int(exactly: try word()), n <= max else { throw FormatMiss.invalid }
            return n
        }

        mutating func string(max: Int = DefinitionFormat.maxBytes) throws -> String {
            let n = try number(max: max)
            guard n <= bytes.count - offset,
                  let string = String(validating: bytes[offset..<(offset + n)], as: UTF8.self) else {
                throw FormatMiss.invalid
            }
            offset += n
            return string
        }

        mutating func listSize() throws -> Int {
            let n = try number(max: remaining)
            remaining -= n
            return n
        }
    }
}

extension FormatWire.Writer {
    /// A definition and all its literal tokens come from one fragment.
    /// Preserve control-word spelling, category codes and error locations.
    mutating func tokens<T: Collection>(_ tokens: T, indices: [String: Int]) throws where T.Element == TeXToken {
        try number(tokens.count)
        for (i, t) in tokens.enumerated() {
            if i.isMultiple(of: 256) { try JobDeadline.check() }
            guard let index = indices[t.point.file], let file = UInt8(exactly: index),
                  (1...DefinitionFormat.maxBytes + 1).contains(t.point.line),
                  (1...DefinitionFormat.maxBytes + 1).contains(t.point.column),
                  !t.frozenRelax, !t.protected, !t.storedAfterNoexpand, !t.alignmentEnd,
                  t.alignmentRead == 0, t.xeSlotOrigin == .literal else { throw FormatMiss.invalid }
            bytes.append(file)
            try number(t.point.line)
            try number(t.point.column)
            switch t.spelling {
            case .single: bytes.append(0)
            case .utf8Scalar: bytes.append(1)
            case .utf8ControlName: bytes.append(2)
            }
            switch t.symbol {
            case .character(let c, let cat) where (0...15).contains(cat):
                bytes.append(UInt8(cat))
                try number(Int(c.value))
            case .active(let c):
                bytes.append(16)
                try number(Int(c.value))
            case .control(let s):
                bytes.append(17)
                try string(s)
            default: throw FormatMiss.invalid
            }
            guard bytes.count <= FormatWire.byteLimit else { throw FormatMiss.invalid }
        }
    }

    mutating func macro(_ definition: TeXMacro, indices: [String: Int]) throws {
        guard definition.parameterMarkers.isEmpty else { throw FormatMiss.invalid }
        bytes.append((definition.isLong ? 1 : 0) | (definition.isProtected ? 2 : 0) |
                     (definition.isOuter ? 4 : 0))
        try tokens(definition.prefix, indices: indices)
        try number(definition.delimiters.count)
        for part in definition.delimiters { try tokens(part, indices: indices) }
        try tokens(definition.body, indices: indices)
    }
}

extension FormatWire.Reader {
    mutating func tokens(in paths: [String]) throws -> [TeXToken] {
        var result: [TeXToken] = []
        for i in 0..<(try listSize()) {
            if i.isMultiple(of: 256) { try JobDeadline.check() }
            let index = Int(try byte())
            let line = try number(max: DefinitionFormat.maxBytes + 1)
            let column = try number(max: DefinitionFormat.maxBytes + 1)
            guard paths.indices.contains(index), line > 0, column > 0 else { throw FormatMiss.invalid }
            let point = SourcePoint(file: paths[index], line: line, column: column)
            let spelling: TeXToken.Spelling
            switch try byte() {
            case 0: spelling = .single
            case 1: spelling = .utf8Scalar
            case 2: spelling = .utf8ControlName
            default: throw FormatMiss.invalid
            }
            let tag = try byte()
            let symbol: TeXSymbol
            if tag == 17 {
                symbol = .control(try string())
            } else {
                guard tag <= 16, let c = Unicode.Scalar(try number(max: 0x10ffff)) else {
                    throw FormatMiss.invalid
                }
                symbol = tag == 16 ? .active(c) : .character(c, Int(tag))
            }
            result.append(TeXToken(symbol: symbol, point: point, spelling: spelling))
        }
        return result
    }

    mutating func macro(in paths: [String], job: EngineJob) throws -> TeXMacro {
        let flags = try byte()
        guard flags < 8 else { throw FormatMiss.invalid }
        let prefix = try tokens(in: paths)
        var delimiters: [[TeXToken]] = []
        for _ in 0..<(try number(max: 9)) { delimiters.append(try tokens(in: paths)) }
        var result = TeXMacro(prefix: prefix, delimiters: delimiters, body: try tokens(in: paths),
                              optionalFirst: nil, isLong: flags & 1 != 0, isProtected: flags & 2 != 0,
                              isOuter: flags & 4 != 0)
        // Rebuild indices using the current implementation, including the
        // optimized group and conditional scans used during expansion.
        try result.validateDefinition(in: job)
        return result
    }
}
