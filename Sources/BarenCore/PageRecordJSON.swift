#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Glyphs, paths and paint steps make up nearly all of a page's bytes.
/// Write these fixed records directly instead of building a dictionary of
/// boxed values for each one. The output is byte for byte what Foundation's
/// encoder writes with sorted keys. A record outside this representation
/// returns false, and its caller hands the whole batch to Foundation, which
/// also owns every encoding error.
struct PageRecordJSON {
    private var bytes: [UInt8] = []
    // Doubles repeat (colors, miter limits). Let Foundation spell each one.
    private var numbers: [UInt64: [UInt8]] = [:]
    // Paths in one figure usually share a clipping stack.
    private var lastClips: (value: [PagePath.Clip], text: [UInt8])?

    /// One writer encodes all batches of a page, reusing its buffer.
    mutating func batch<Records: Collection>(
        _ records: Records, write: (Records.Element, inout PageRecordJSON) -> Bool
    ) -> Data? {
        bytes.removeAll(keepingCapacity: true)
        guard array(records, write) else { return nil }
        return Data(bytes)
    }

    // Keys are listed in their sorted order. PageRecordJSONTests compares
    // every member with Foundation, including those added to a type later.
    static func glyph(_ run: GlyphRun, _ out: inout Self) -> Bool {
        out.raw(#"{"advanceSP":"#); out.integer(run.advanceSP)
        if let rgb = run.fillRGB { out.raw(#","fillRGB":"#); out.integer(Int64(rgb)) }
        if let color = run.fillRGBComponents {
            out.raw(#","fillRGBComponents":"#)
            guard out.color(color) else { return false }
        }
        if let face = run.textFace {
            out.raw(#","fontFace":"#)
            guard out.string(face.rawValue) else { return false }
        }
        if let matrix = run.glyphMatrix {
            out.raw(#","glyphMatrix":{"x":"#)
            guard out.number(matrix.x) else { return false }
            out.raw(#","y":"#)
            guard out.number(matrix.y) else { return false }
            out.raw("}")
        }
        if let offsets = run.glyphOffsetsSP { out.raw(#","glyphOffsetsSP":"#); out.integers(offsets) }
        if let width = run.horizontalPermille { out.raw(#","horizontalPermille":"#); out.integer(width) }
        if let offset = run.inkOffsetSP { out.raw(#","inkOffsetSP":"#); out.integer(offset) }
        if let code = run.japaneseDVICharacter { out.raw(#","japaneseDVICharacter":"#); out.integer(Int64(code)) }
        if let font = run.japaneseFont {
            out.raw(#","japaneseFont":"#)
            guard out.string(font) else { return false }
        }
        if let link = run.link {
            out.raw(#","link":"#)
            guard out.string(link) else { return false }
        }
        if let size = run.outlineSizeSP { out.raw(#","outlineSizeSP":"#); out.integer(size) }
        if let turn = run.quarterTurns { out.raw(#","quarterTurns":"#); out.integer(Int64(turn.rawValue)) }
        out.raw(#","role":"#)
        guard out.string(run.role) else { return false }
        out.raw(#","sizeSP":"#); out.integer(run.sizeSP)
        if let source = run.source {
            out.raw(#","source":{"column":"#); out.integer(Int64(source.column))
            out.raw(#","file":"#)
            guard out.string(source.file) else { return false }
            out.raw(#","line":"#); out.integer(Int64(source.line))
            out.raw("}")
        }
        if let font = run.texFont {
            out.raw(#","texFont":"#)
            guard out.string(font) else { return false }
        }
        if let slot = run.texSlot { out.raw(#","texSlot":"#); out.integer(Int64(slot)) }
        out.raw(#","text":"#)
        guard out.string(run.text) else { return false }
        if let unresolved = run.unresolvedLink {
            out.raw(#","unresolvedLink":"#); out.raw(unresolved ? "true" : "false")
        }
        out.raw(#","xSP":"#); out.integer(run.xSP)
        out.raw(#","ySP":"#); out.integer(run.ySP)
        out.raw("}")
        return true
    }

    static func path(_ path: PagePath, _ out: inout Self) -> Bool {
        out.raw(#"{"clips":"#)
        if let last = out.lastClips, last.value == path.clips {
            out.bytes.append(contentsOf: last.text)
        } else {
            let start = out.bytes.count
            guard out.array(path.clips, clip) else { return false }
            out.lastClips = (path.clips, Array(out.bytes[start...]))
        }
        out.raw(#","dashPhaseSP":"#); out.integer(path.dashPhaseSP)
        out.raw(#","dashSP":"#); out.integers(path.dashSP)
        if let fill = path.knockoutFill {
            out.raw(#","knockoutFill":{"evenOdd":"#); out.raw(fill.evenOdd ? "true" : "false")
            guard out.optionalNumber(#","opacity":"#, fill.opacity) else { return false }
            if let rgb = fill.rgb { out.raw(#","rgb":"#); out.integer(Int64(rgb)) }
            if let color = fill.rgbComponents {
                out.raw(#","rgbComponents":"#)
                guard out.color(color) else { return false }
            }
            out.raw("}")
        }
        out.raw(#","lineCap":"#); out.integer(Int64(path.lineCap))
        out.raw(#","lineJoin":"#); out.integer(Int64(path.lineJoin))
        guard out.optionalNumber(#","miterLimit":"#, path.miterLimit),
              out.optionalNumber(#","opacity":"#, path.opacity) else { return false }
        if let rgb = path.rgb { out.raw(#","rgb":"#); out.integer(Int64(rgb)) }
        if let color = path.rgbComponents {
            out.raw(#","rgbComponents":"#)
            guard out.color(color) else { return false }
        }
        out.raw(#","segments":"#)
        guard out.array(path.segments, segment) else { return false }
        out.raw(#","style":"#)
        guard out.string(path.style.rawValue) else { return false }
        out.raw(#","widthSP":"#); out.integer(path.widthSP)
        out.raw("}")
        return true
    }

    static func paint(_ step: PaintStep, _ out: inout Self) -> Bool {
        out.raw(#"{"index":"#); out.integer(Int64(step.index))
        out.raw(#","kind":"#)
        guard out.string(step.kind) else { return false }
        out.raw("}")
        return true
    }

    private static func clip(_ clip: PagePath.Clip, _ out: inout Self) -> Bool {
        out.raw(#"{"evenOdd":"#); out.raw(clip.evenOdd ? "true" : "false")
        out.raw(#","segments":"#)
        guard out.array(clip.segments, segment) else { return false }
        out.raw("}")
        return true
    }

    private static func segment(_ segment: PagePath.Segment, _ out: inout Self) -> Bool {
        out.raw(#"{"kind":"#)
        guard out.string(segment.kind.rawValue) else { return false }
        out.raw(#","pointsSP":"#); out.integers(segment.pointsSP)
        out.raw("}")
        return true
    }

    private mutating func raw(_ text: StaticString) {
        text.withUTF8Buffer { bytes.append(contentsOf: $0) }
    }

    private mutating func array<Values: Collection>(
        _ values: Values, _ write: (Values.Element, inout Self) -> Bool
    ) -> Bool {
        raw("[")
        var first = true
        for value in values {
            if !first { raw(",") }
            first = false
            guard write(value, &self) else { return false }
        }
        raw("]")
        return true
    }

    private mutating func integer(_ value: Int64) {
        var rest = value.magnitude
        if value < 0 { bytes.append(0x2D) }
        let start = bytes.count
        repeat {
            bytes.append(0x30 + UInt8(truncatingIfNeeded: rest % 10))
            rest /= 10
        } while rest != 0
        bytes[start...].reverse()
    }

    private mutating func integers(_ values: [Int64]) {
        raw("[")
        for index in values.indices {
            if index != 0 { raw(",") }
            integer(values[index])
        }
        raw("]")
    }

    // Control characters keep Foundation's escapes. Everything else but
    // these three is copied, including text outside ASCII.
    private mutating func string(_ value: String) -> Bool {
        bytes.append(0x22)
        for byte in value.utf8 {
            switch byte {
            case 0x22, 0x2F, 0x5C:
                bytes.append(0x5C)
                bytes.append(byte)
            case 0..<0x20, 0x7F: return false
            default: bytes.append(byte)
            }
        }
        bytes.append(0x22)
        return true
    }

    private mutating func number(_ value: Double) -> Bool {
        if let known = numbers[value.bitPattern] {
            bytes.append(contentsOf: known)
            return true
        }
        guard value.isFinite, let array = try? JSONEncoder().encode([value]) else { return false }
        let text = [UInt8](array.dropFirst().dropLast())
        if numbers.count >= 1024 { numbers.removeAll(keepingCapacity: true) }
        numbers[value.bitPattern] = text
        bytes.append(contentsOf: text)
        return true
    }

    private mutating func optionalNumber(_ key: StaticString, _ value: Double?) -> Bool {
        guard let value else { return true }
        raw(key)
        return number(value)
    }

    private mutating func color(_ value: RGBComponents) -> Bool {
        raw("[")
        guard number(value.red) else { return false }
        raw(",")
        guard number(value.green) else { return false }
        raw(",")
        guard number(value.blue) else { return false }
        raw("]")
        return true
    }
}
