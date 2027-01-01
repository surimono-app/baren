#if !os(WASI)
import Foundation

// Native articles are an opt-in CLI profile. A family is a label, never
// a file name. Only the caller provides paths, including the main face.
struct NativeTypeface: Hashable {
    let family: String
    private let spelling: [UInt8]
    var script = "Latn"
    var language = "und"
    var features: [String] = []
    var mapPunctuation: Bool
    let typewriter: Bool

    init(_ family: String, options: String, mapPunctuation: Bool, typewriter: Bool = false) throws {
        guard (1...256).contains(family.utf8.count), family.utf8.allSatisfy({ $0 >= 32 && $0 != 127 }),
              options.utf8.count <= 1024 else { throw BarenError("Invalid native family name or options") }
        self.family = family
        spelling = Array(family.utf8)
        self.mapPunctuation = mapPunctuation
        self.typewriter = typewriter
        var seen: Set<String> = []
        for raw in options.split(separator: ",") {
            let entry = raw.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard entry.count == 2, seen.insert(entry[0]).inserted else {
                throw BarenError("Invalid or repeated font option: \(raw)")
            }
            switch (entry[0], entry[1]) {
            case ("Renderer", "OpenType"): break
            case ("Script", "Latin"): script = "Latn"
            case ("Script", "Arabic"): script = "Arab"
            case ("Script", "Hebrew"): script = "Hebr"
            case ("Script", "Greek"): script = "Grek"
            case ("Script", "Cyrillic"): script = "Cyrl"
            case ("Language", "Default"): language = "und"
            case ("Language", "Polish"): language = "pl"
            case ("Ligatures", "Common"): features = ["liga=1"]
            case ("Ligatures", "NoCommon"): features = ["liga=0"]
            case ("Ligatures", "TeX"): self.mapPunctuation = true
            default: throw BarenError("Unsupported native font option: \(raw)")
            }
        }
    }

    // Match the font's tex-text punctuation on each input span. A brace
    // ends a span, but does not stop OpenType ligatures in the same font.
    func mapped(_ text: String) -> String {
        guard mapPunctuation else { return text }
        let input = text.unicodeScalars
        var i = input.startIndex
        func take(_ next: Unicode.Scalar) -> Bool {
            guard i < input.endIndex, input[i] == next else { return false }
            i = input.index(after: i)
            return true
        }
        var result = String.UnicodeScalarView()
        while i < input.endIndex {
            let c = input[i]
            i = input.index(after: i)
            let mapped: Unicode.Scalar
            switch c {
            case "-" where take("-"): mapped = take("-") ? "—" : "–"
            case "!" where take("\u{60}"): mapped = "¡"
            case "?" where take("\u{60}"): mapped = "¿"
            case "\u{60}": mapped = take("\u{60}") ? "“" : "‘"
            case "'": mapped = take("'") ? "”" : "’"
            case "\"": mapped = "”"
            case "," where take(","): mapped = "„"
            case "<" where take("<"): mapped = "«"
            case ">" where take(">"): mapped = "»"
            default: mapped = c
            }
            result.append(mapped)
        }
        return String(result)
    }
}

struct NativeArticleFont: Hashable {
    let face: NativeTypeface
    let sizeSP: Int64
}

// This bridge keeps the in-memory TeX job independent of Process, files and
// HarfBuzz. Its only argument is an explicit list of declared faces and words.
package struct NativeArticleRequest: Encodable {
    struct Font: Encodable {
        let path: String
        let sizeSP: Int64
        let script, language: String
        let features: [String]
    }
    struct Word: Encodable {
        let font: Int
        let text: String
    }
    let fonts: [Font]
    let words: [Word]
    let remainingGlyphs: Int
}

package struct NativeArticleMetrics: Decodable {
    let widthSP, heightSP, depthSP, spaceSP: Int64
    let glyphs: [XDVInspection.Glyph]
}

final class NativeArticleShaper {
    typealias Measure = (NativeArticleRequest) throws -> [NativeArticleMetrics]
    struct Key: Hashable {
        let font: Int
        // Swift String equality would merge canonically equivalent words.
        let utf8: [UInt8]
    }

    private let paths: [[UInt8]: String]
    private var ids: [NativeArticleFont: Int] = [:]
    private var faces: [NativeArticleRequest.Font] = []
    private var indices: [Key: Int] = [:]
    private var words: [NativeArticleRequest.Word] = []
    private var measured: [NativeArticleMetrics] = []
    private var bytes = 0
    private var glyphCount = 0

    init(paths: [[UInt8]: String]) {
        self.paths = paths
    }

    func register(_ font: NativeArticleFont, _ text: String) throws -> Int {
        let family = font.face.family
        guard let path = paths[Array(family.utf8)] else {
            throw BarenError("No --font binding for \(family)")
        }
        let id: Int
        if let old = ids[font] {
            id = old
        } else {
            guard ids.count < 64 else { throw BarenError("Too many native font instances") }
            id = faces.count
            ids[font] = id
            faces.append(.init(path: path, sizeSP: font.sizeSP, script: font.face.script,
                               language: font.face.language, features: font.face.features))
        }
        let key = Key(font: id, utf8: Array(text.utf8))
        if let old = indices[key] { return old }
        bytes += key.utf8.count
        guard (1...65_535).contains(key.utf8.count), words.count < 8_192, bytes <= 524_288 else {
            throw BarenError("Native article shaping limit exceeded")
        }
        indices[key] = words.count
        words.append(.init(font: id, text: text))
        return words.count - 1
    }

    func measurePending(_ measure: Measure) throws {
        let pending = Array(words.dropFirst(measured.count))
        if pending.isEmpty { return }
        let remaining = 262_144 - glyphCount
        guard pending.count <= remaining else { throw BarenError("Too many native article glyphs") }
        let result = try measure(.init(fonts: faces, words: pending, remainingGlyphs: remaining))
        guard result.count == pending.count else { throw BarenError("Incomplete native measurements") }
        for metrics in result {
            glyphCount += metrics.glyphs.count
            let dim: ClosedRange<Int64> = 0...1_073_741_823
            guard dim.contains(metrics.widthSP), dim.contains(metrics.spaceSP),
                  dim.contains(metrics.heightSP), dim.contains(metrics.depthSP),
                  glyphCount <= 262_144, (1...65_535).contains(metrics.glyphs.count),
                  metrics.glyphs.allSatisfy({ (1...65_535).contains($0.id) &&
                      Int32(exactly: $0.xSP) != nil && Int32(exactly: $0.ySP) != nil }) else {
                throw BarenError("Native measurement out of range")
            }
        }
        measured += result
    }

    subscript(_ index: Int) -> NativeArticleMetrics { measured[index] }

    func run(_ index: Int, actual: Bool, x: Int64, y: Int64) -> XDVInspection.Run {
        let word = words[index], metrics = measured[index]
        return .init(fontID: Int64(word.font), xSP: x, ySP: y, widthSP: metrics.widthSP,
                     actualText: actual ? word.text : nil, glyphs: metrics.glyphs.map {
                         .init(id: $0.id, xSP: x + $0.xSP, ySP: y + $0.ySP)
                     })
    }

    func declarations(for used: Set<Int64>) -> [XDVInspection.Font] {
        faces.enumerated().compactMap { id, face in
            guard used.contains(Int64(id)) else { return nil }
            return .init(id: Int64(id), sizeSP: face.sizeSP, faceIndex: 0, name: face.path, vertical: false,
                         rgba: nil, extend: nil, slant: nil, embolden: nil)
        }
    }
}
#endif
