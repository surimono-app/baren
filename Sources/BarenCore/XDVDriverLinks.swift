#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Document-wide state for the opt-in xdvipdfmx writer. A destination may
/// be on a later page. Preserve its literal bytes until all links resolve.
struct XDVDriverLinks {
    private var destinations = Set<[UInt8]>()
    private var targets = Set<[UInt8]>()
    private var count = 0
    private var startDepth: Int?
    private var hasContent = false
    var inRange: Bool { startDepth != nil }

    /// Both markers are also recognized during inspection, without
    /// interpreting arguments or deciding whether the record is valid.
    static func rangeBoundary(_ bytes: Data) -> Bool? {
        guard bytes.starts(with: "pdf:".utf8) else { return nil }
        if bytes.starts(with: "pdf:bann".utf8) { return true }
        if bytes.starts(with: "pdf:eann".utf8) { return false }
        return nil
    }

    // With xdvipdfmx's default link mode, glyphs and placed images
    // contribute rectangles. A motion or rule alone does not.
    mutating func drawable(depth: Int) {
        if let startDepth, depth >= startDepth { hasContent = true }
    }

    func endPage() throws {
        // A depth-zero link cannot break on a return to the parent.
        if startDepth == 0 { throw BarenError("Top-level XDV link crosses a page boundary") }
    }

    mutating func record(_ payload: Data, depth: Int) throws {
        guard count < 8192, payload.count <= 4096,
              payload.allSatisfy({ (32...126).contains($0) }) else {
            throw BarenError("Expected a bounded ASCII link record")
        }
        count += 1
        var parser = XDVLinkParser(reader: PDFByteReader(Array(payload)[...]))
        switch try parser.reader.token() {
        case "pdf:dest":
            let name = try parser.destination()
            guard destinations.insert(name).inserted else {
                throw BarenError("Duplicate XDV link destination")
            }
        case "pdf:ann":
            guard !inRange else { throw BarenError("Nested XDV link annotation") }
            try parser.rectangle()
            if let target = try parser.annotation() { targets.insert(target) }
        case "pdf:eann":
            guard inRange else { throw BarenError("Unmatched XDV range end") }
            guard hasContent else { throw BarenError("Empty XDV link range") }
            startDepth = nil
        case "pdf:bann":
            guard !inRange else { throw BarenError("Nested XDV link range") }
            startDepth = depth
            hasContent = false
            if let target = try parser.annotation() { targets.insert(target) }
        default:
            throw BarenError("Unsupported XDV link command")
        }
        try parser.reader.finish()
    }

    func finish() throws {
        guard !inRange else { throw BarenError("Unclosed XDV link range") }
        guard targets.isSubset(of: destinations) else { throw BarenError("Unresolved XDV link destination") }
    }
}

/// Match only the literal syntax that the writer can forward unchanged.
/// This does not accept object references, escapes, a second action, or
/// arbitrary dictionaries. Keep the URI rules consistent with DVI links.
private struct XDVLinkParser {
    var reader: PDFByteReader

    private mutating func literal() throws -> [UInt8] {
        reader.skipSpace()
        try reader.literal("(")
        let bytes = reader.bytes.prefix { $0 != 41 }
        guard (1...1024).contains(bytes.count),
              bytes.allSatisfy({ $0 != 40 && $0 != 92 && $0 != 32 }) else {
            throw BarenError("Invalid XDV link literal")
        }
        _ = try reader.take(bytes.count)
        try reader.literal(")")
        return Array(bytes)
    }

    mutating func destination() throws -> [UInt8] {
        let name = try literal()
        try reader.expect("[")
        try reader.expect("@thispage")
        switch try reader.token() {
        case "/XYZ":
            try reader.expect("@xpos")
            try reader.expect("@ypos")
            try reader.expect("null")
        case "/FitH", "/FitBH": try reader.expect("@ypos")
        case "/FitV", "/FitBV": try reader.expect("@xpos")
        case "/Fit", "/FitB": break
        default: throw BarenError("Unsupported XDV destination view")
        }
        try reader.expect("]")
        return name
    }

    /// Validate in hundred-thousandths. Bounds hold on 32-bit Wasm too.
    private func decimal(_ text: Substring) -> Int64? {
        let parts = text.utf8.split(separator: 46, omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts[0].count <= 5,
              parts.count == 1 ? !parts[0].isEmpty : (1...5).contains(parts[1].count) else { return nil }
        var n: Int64 = 0
        for part in parts {
            for byte in part {
                guard (48...57).contains(byte) else { return nil }
                n = n * 10 + Int64(byte - 48)
            }
        }
        for _ in (parts.count == 1 ? 0 : parts[1].count)..<5 { n *= 10 }
        return n
    }

    mutating func rectangle() throws {
        for key in ["width", "height", "depth"] {
            try reader.expect(key)
            let dimension = try reader.token()
            guard dimension.hasSuffix("pt") || dimension.hasSuffix("bp"),
                  let value = decimal(dimension.dropLast(2)), value <= 1_638_300_000,
                  key == "depth" || value >= 1000 else {
                throw BarenError("Invalid XDV link dimension")
            }
        }
    }

    private mutating func number(upTo limit: Int64) throws -> Int64 {
        guard let value = try decimal(reader.token()[...]), value <= limit * 100_000 else {
            throw BarenError("Invalid XDV link number")
        }
        return value
    }

    /// A URI has no document-local target. Both permitted actions require
    /// exactly two entries, in either order.
    private mutating func action() throws -> [UInt8]? {
        try reader.expect("<<")
        var kind: String?, key: String?, value: [UInt8]?
        for _ in 0..<2 {
            let field = try reader.token()
            if field == "/S", kind == nil {
                kind = try reader.token()
            } else if (field == "/D" || field == "/URI"), key == nil {
                key = field
                value = try literal()
            } else {
                throw BarenError("Invalid XDV link action")
            }
        }
        guard try reader.consume(">>"), let value else { throw BarenError("Invalid XDV link action") }
        if kind == "/GoTo", key == "/D" { return value }
        guard kind == "/URI", key == "/URI" else { throw BarenError("Unsupported XDV link action") }
        guard HDvipsAnnotation.acceptsURI(String(decoding: value, as: UTF8.self)) else {
            throw BarenError("Unsupported XDV link URI")
        }
        return nil
    }

    mutating func annotation() throws -> [UInt8]? {
        try reader.expect("<<")
        var seen = Set<String>()
        var target: [UInt8]?
        while !(try reader.consume(">>")) {
            let field = try reader.token()
            guard seen.insert(field).inserted else { throw BarenError("Duplicate XDV link field") }
            switch field {
            case "/Type": try reader.expect("/Annot")
            case "/Subtype": try reader.expect("/Link")
            case "/F": try reader.expect("4")
            case "/Border":
                try reader.expect("[")
                guard try number(upTo: 32) == 0, try number(upTo: 32) == 0 else {
                    throw BarenError("Unsupported XDV link border")
                }
                _ = try number(upTo: 32)
                try reader.expect("]")
            case "/H":
                let mode = try reader.token()
                guard mode.first == "/", HDvipsAnnotation.Highlight(rawValue: String(mode.dropFirst())) != nil else {
                    throw BarenError("Unsupported XDV link highlight")
                }
            case "/C":
                try reader.expect("[")
                for _ in 0..<3 { _ = try number(upTo: 1) }
                try reader.expect("]")
            case "/A": target = try action()
            default: throw BarenError("Unsupported XDV link field")
            }
        }
        guard seen.contains("/Subtype"), seen.contains("/A") else {
            throw BarenError("Expected a link subtype and an action")
        }
        return target
    }
}
