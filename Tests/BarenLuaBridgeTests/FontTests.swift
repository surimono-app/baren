import BarenCore
import BarenLua
@testable import BarenLuaBridge
import XCTest

// Minimal, synthetic tables for querying nominal widths only. No outlines,
// font programs, checksums or host fonts are used by these tests.
private struct MetricFixture {
    var format = 12
    var em = 1000
    var glyphCount = 5
    var terminalDelta = 1
    var extraTag: String?
    var maps: [(Int, Int, Int)]?
    var distinguishPlatforms = false
    var groupCount: Int?

    private func word(_ n: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)]
    }

    private func long(_ n: Int) -> [UInt8] { word(n >> 16) + word(n) }

    private func zeros(_ n: Int) -> [UInt8] { Array(repeating: 0, count: n) }

    private func subtable(_ format: Int, platform: Int, encoding: Int) -> [UInt8] {
        var cmap: [UInt8] = []
        let alternate = distinguishPlatforms && platform == 0
        if let groupCount {
            cmap += [12, 0].flatMap(word) + [16 + 12 * groupCount, 0, groupCount].flatMap(long)
            for i in 0..<groupCount {
                let code = long(0x10000 + i)
                cmap += code + code + long(1)
            }
        } else if format == 0 {
            cmap += [0, 262, 0].flatMap(word) + zeros(256)
        } else if platform == 3 && encoding == 0 && format == 4 {
            // Only U+F041 maps to GID 3. There is no direct entry for A.
            cmap += [4, 32, 0, 4, 4, 1, 0].flatMap(word)
            cmap += [0xF041, 65535, 0, 0xF041, 65535].flatMap(word)
            cmap += [3 - 0xF041, 1, 0, 0].flatMap(word)
        } else if format == 6 {
            // Trimmed table with one entry (B maps to GID 2).
            cmap += [6, 12, 0, 66, 1, 2].flatMap(word)
        } else if format == 10 {
            cmap += [10, 0].flatMap(word) + [28, 0, 0x10144, 4].flatMap(long)
            cmap += [1, 0, 3, 4].flatMap(word)
        } else if format == 13 {
            cmap += [13, 0].flatMap(word) + [28, 0, 1, 65, 90, 4].flatMap(long)
        } else if format == 12 {
            // A..B and a supplementary scalar. GID 2 has zero width.
            cmap += word(12) + word(0)
            cmap += [40, 0, 2, 65, 66, alternate ? 3 : 1, 0x10144, 0x10144, 4].flatMap(long)
        } else {
            // A: nonzero delta and range offset. B: missing array slot
            // unaffected by delta. C..D: delta only, with 16-bit wrap.
            cmap += [format, 44, 0, 6, 4, 1, 2].flatMap(word)
            cmap += [66, 68, 65535, 0, 65, 67, 65535].flatMap(word)
            cmap += [alternate ? 0 : -2, -64, terminalDelta, 6, 0, 0, 3, 0].flatMap(word)
        }
        return cmap
    }

    func bytes() -> [UInt8] {
        var head = zeros(12)
        head += long(0x5F0F3CF5)
        head += word(0) + word(em) + zeros(34)
        let hhea = zeros(34) + word(4)
        let maxp = long(0x00010000) + word(glyphCount)
        // GID 4 reuses the last complete metric's advance.
        let hmtx = [280, 0, 750, 1, 0, -2, 500, 3, -4].flatMap(word)
        let records = maps ?? [(3, format == 12 ? 10 : 1, format)]
        var cmap = word(0) + word(records.count)
        var mappingBytes = [UInt8]()
        for (platform, encoding, kind) in records {
            cmap += word(platform) + word(encoding)
            cmap += long(4 + records.count * 8 + mappingBytes.count)
            mappingBytes += subtable(kind, platform: platform, encoding: encoding)
        }
        cmap += mappingBytes
        var tables = [("head", head), ("hhea", hhea), ("maxp", maxp),
                      ("hmtx", hmtx), ("cmap", cmap)]
        if let extraTag { tables.append((extraTag, zeros(16))) }
        var directory = long(0x00010000) + word(tables.count) + zeros(6)
        var payload: [UInt8] = []
        for (tag, table) in tables {
            directory += tag.utf8
            directory += long(0)
            directory += long(12 + tables.count * 16 + payload.count)
            directory += long(table.count)
            payload += table
            while payload.count % 4 != 0 { payload.append(0) }
        }
        return directory + payload
    }
}

final class FontTests: XCTestCase {
    private let request = "[demo.ttf]:mode=harf;script=latn;language=dflt;+liga;+kern;+mark;+mkmk"
    private let generation: UInt64 = 19

    private func project(_ body: String) -> [String: String] {
        ["main.tex": "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}\n",
         "probe.cls": ""]
    }

    private func load(_ body: String, face: MetricFixture = MetricFixture(),
                      checkpoint: @escaping () throws -> Void = {}) throws -> LuaFontJob {
        let input = try LuaFontInputs(generation: generation, files: ["demo.ttf": face.bytes()])
        return try LuaTeXRegisters.evaluateWithFonts(entry: "main.tex", files: project(body),
                                                     generation: generation, fonts: input, checkpoint: checkpoint)
    }

    func testSamePlanReusesTheIDAndDefinitionDoesNotSelectIt() throws {
        let job = try load(#"""
        \directlua{
          define = luaotfload.define_font
          tex.setcount(500, font.nextid())
          tex.setcount(501, define("\#(request)", 655360))
          tex.setcount(502, font.nextid())
        }
        \directlua{
          tex.setcount(503, define("[demo.ttf]:language=dflt;script=latn;mode=harf;+mkmk;+kern;+mark;+liga", 655360.0))
          tex.setcount(504, define("\#(request);-liga", 655360))
          tex.setcount(505, define("\#(request);-liga;+liga", 655360))
          tex.setcount(506, define("\#(request)", 655361))
          tex.setcount(507, font.current())
          tex.setcount(508, font.nextid())
        }
        \message{IDs:\the\count500,\the\count501,\the\count502,\the\count503,\the\count504}
        \message{IDs:\the\count505,\the\count506,\the\count507,\the\count508}
        """#)
        XCTAssertEqual(job.generation, generation)
        XCTAssertEqual(job.result.messages, ["IDs:1,1,2,1,2", "IDs:1,3,0,4"])
        XCTAssertEqual(job.fonts.map(\.id), [1, 2, 3])
        XCTAssertEqual(job.fonts.map(\.resource), Array(repeating: "demo.ttf", count: 3))
        XCTAssertEqual(job.fonts.map(\.sizeSP), [655360, 655360, 655361])
        XCTAssertEqual(job.fonts.map { $0.features["liga"] }, [true, false, true])
        XCTAssertEqual(job.fonts.first?.features.count, 4)
        XCTAssertEqual(job.fonts.first?.script, "latn")
        XCTAssertEqual(job.fonts.first?.language, "dflt")
    }

    func testLanguageAndResourceArePartOfTheKey() throws {
        let bytes = MetricFixture().bytes()
        let inputs = try LuaFontInputs(generation: 1, files: ["A.otf": bytes, "a.otf": bytes])
        let job = try LuaTeXRegisters.evaluateWithFonts(entry: "main.tex", files: project(#"""
        \directlua{
          luaotfload.define_font("[A.otf]:mode=harf;script=arab;language=ara;+liga;+kern;+mark;+mkmk",1)
          luaotfload.define_font("[A.otf]:mode=harf;script=arab;language=dflt;+liga;+kern;+mark;+mkmk",1)
          luaotfload.define_font("[a.otf]:mode=harf;script=arab;language=dflt;+liga;+kern;+mark;+mkmk",1)
        }
        """#), generation: 1, fonts: inputs, checkpoint: {})
        XCTAssertEqual(job.fonts.map(\.language), ["ara", "dflt", "dflt"])
        XCTAssertEqual(job.fonts.map(\.resource), ["A.otf", "A.otf", "a.otf"])
        XCTAssertEqual(job.fonts.map(\.id), [1, 2, 3])
    }

    func testFullUnicodeMapSpacingAndBinary64Rounding() throws {
        let job = try load(#"\directlua{luaotfload.define_font("\#(request)",655358)}"#)
        let font = try XCTUnwrap(job.fonts.first)
        XCTAssertEqual(font.unitsPerEm, 1000)
        XCTAssertEqual(font.glyphCount, 5)
        let a = try XCTUnwrap(font.glyph(for: "A"))
        XCTAssertEqual(a.id, 1)
        // Same scale and advance as Latin Modern Roman 10's capital A.
        XCTAssertEqual(a.width, 491518.49999999994)
        XCTAssertEqual(a.widthSP, 491518)
        XCTAssertEqual(font.glyph(for: "B")?.widthSP, 0)
        XCTAssertNil(font.glyph(for: "C"))
        XCTAssertEqual(font.glyph(for: "\u{10144}"), font.glyph(at: 4))
        XCTAssertEqual(font.glyph(at: 4)?.widthSP, 327679)
        XCTAssertEqual(font.glyph(at: 3)?.width, font.glyph(at: 4)?.width)
        XCTAssertEqual(font.glyph(at: 0)?.id, 0)
        XCTAssertNil(font.glyph(at: -1))
        XCTAssertNil(font.glyph(at: 5))
    }

    func testRangeOffsetUsesItsOwnAddressAndLeavesMissingSlotsAlone() throws {
        let job = try load(#"\directlua{luaotfload.define_font("\#(request)",655361)}"#,
                           face: MetricFixture(format: 4))
        let font = try XCTUnwrap(job.fonts.first)
        XCTAssertEqual(font.glyph(for: "A")?.id, 1)
        XCTAssertNil(font.glyph(for: "B"))
        XCTAssertEqual(font.glyph(for: "C")?.id, 3)
        XCTAssertEqual(font.glyph(for: "D")?.id, 4)
        XCTAssertEqual(font.glyph(for: "D")?.widthSP, 327681)
        XCTAssertNil(font.glyph(for: "\u{10144}"))
        XCTAssertNil(font.glyph(for: "\u{FFFF}"))
    }

    func testFormatFourTerminalSegmentIsNotACharacter() throws {
        for delta in [0, 1, -1, 2, 3, 5, 6, 12345] {
            let job = try load(#"\directlua{luaotfload.define_font("\#(request)",655359)}"#,
                               face: MetricFixture(format: 4, terminalDelta: delta))
            let font = try XCTUnwrap(job.fonts.first)
            XCTAssertEqual(font.glyph(for: "A")?.id, 1)
            XCTAssertEqual(font.glyph(for: "C")?.id, 3)
            XCTAssertEqual(font.glyph(for: "D")?.id, 4)
            XCTAssertNil(font.glyph(for: "\u{FFFF}"))
        }
        // An array-backed terminator still has to reference valid data.
        var data = MetricFixture(format: 4, terminalDelta: 0).bytes()
        let start = data.count - 44
        data[start + 39] = 2
        let table = try LuaOpenTypeMetrics(bytes: data, checkpoint: {})
        XCTAssertNil(table.glyph("\u{FFFF}"))
        data[start + 39] = 6
        XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: data, checkpoint: {}))
        data[start + 39] = 2
        data[start + 33] = 3
        XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: data, checkpoint: {}))
    }

    func testTerminalExceptionDoesNotHideOrdinaryMappings() throws {
        var data = MetricFixture(format: 4, terminalDelta: 3).bytes()
        let start = data.count - 44
        // Some fonts end with a real range covering U+FFFE and U+FFFF.
        data[start + 27] = 254
        let table = try LuaOpenTypeMetrics(bytes: data, checkpoint: {})
        XCTAssertEqual(table.glyph("\u{FFFE}"), 1)
        XCTAssertEqual(table.glyph("\u{FFFF}"), 2)
        data[start + 33] = 6
        XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: data, checkpoint: {}))

        var wide = MetricFixture(format: 12).bytes()
        // Move the second format 12 group to U+FFFF.
        for offset in [12, 8] {
            let index = wide.count - offset
            wide.replaceSubrange(index..<(index + 4), with: [0, 0, 255, 255])
        }
        let groups = try LuaOpenTypeMetrics(bytes: wide, checkpoint: {})
        XCTAssertEqual(groups.glyph("\u{FFFF}"), 4)
    }

    func testOnlyExplicitInputAndCurrentGenerationCanDefineFonts() throws {
        let files = project(#"\directlua{luaotfload.define_font("\#(request)",655360)}"#)
        XCTAssertThrowsError(try LuaTeXRegisters.evaluate(entry: "main.tex", files: files,
                                                         generation: generation, checkpoint: {})) {
            XCTAssertEqual(($0 as? LuaError)?.message, "attempt to index a nil value")
        }
        let current = project(#"\directlua{font.current()}"#)
        XCTAssertThrowsError(try LuaTeXRegisters.evaluate(entry: "main.tex", files: current,
                                                         generation: generation, checkpoint: {})) {
            XCTAssertEqual(($0 as? LuaError)?.message, "attempt to index a nil value")
        }
        let missing = try LuaFontInputs(generation: 1, files: [:])
        XCTAssertThrowsError(try LuaTeXRegisters.evaluateWithFonts(
            entry: "main.tex", files: files, generation: 1, fonts: missing, checkpoint: {})) {
            XCTAssertEqual($0 as? LuaFontFailure, .fontNotGranted("demo.ttf"))
        }
        XCTAssertThrowsError(try LuaTeXRegisters.evaluateWithFonts(
            entry: "main.tex", files: files, generation: 2, fonts: missing, checkpoint: {})) {
            XCTAssertEqual($0 as? LuaFontFailure, .staleGeneration)
        }
        let fresh = try load(#"\directlua{tex.setcount(500,font.nextid())}\message{N:\the\count500}"#)
        XCTAssertEqual(fresh.result.messages, ["N:1"])
        XCTAssertTrue(fresh.fonts.isEmpty)
    }

    func testUnsupportedNamesAndOptionsAreDiagnosed() throws {
        for name in ["../foo.ttf", ".ttf", ".cache.otf", "dir/foo.otf", "bad\u{0}.ttf", "a.ttc",
                     "a.otf:1", "Name.OTF", "a\\b.ttf", "a b.ttf", "é.otf",
                     String(repeating: "a", count: 125) + ".otf"] {
            XCTAssertThrowsError(try LuaFontInputs(generation: 1, files: [name: []])) {
                XCTAssertEqual($0 as? LuaFontFailure, .invalidResourceName, name)
            }
        }
        let bytes = MetricFixture().bytes()
        let many = Dictionary(uniqueKeysWithValues: (0...16).map { ("f\($0).ttf", bytes) })
        XCTAssertThrowsError(try LuaFontInputs(generation: 1, files: many)) {
            XCTAssertEqual($0 as? LuaFontFailure, .resourceLimit)
        }
        for spec in ["name:demo", "[demo.ttf]:mode=harf", "[demo.ttf]:mode=node",
                     request + ";+salt", request + ";"] {
            XCTAssertThrowsError(try load(#"\directlua{luaotfload.define_font("\#(spec)",10)}"#)) {
                XCTAssertTrue($0 is LuaFontFailure, String(describing: $0))
            }
        }
        for value in ["0", "-1", "0.5", "1073741824", "'12'"] {
            XCTAssertThrowsError(try load(#"\directlua{luaotfload.define_font("\#(request)",\#(value))}"#)) {
                XCTAssertEqual($0 as? LuaFontFailure, .invalidSize)
            }
        }
    }

    func testRepeatedRequiredOptionHasADistinctDiagnostic() {
        for option in ["mode=harf", "script=latn", "script=arab", "language=dflt", "language=ara"] {
            let spec = request + ";" + option
            XCTAssertThrowsError(try load(#"\directlua{luaotfload.define_font("\#(spec)",10)}"#)) {
                XCTAssertEqual($0 as? LuaFontFailure, .invalidSpecification, option)
            }
        }
        let unknown = request.replacingOccurrences(of: "mode=harf", with: "mode=node")
        XCTAssertThrowsError(try load(#"\directlua{luaotfload.define_font("\#(unknown)",10)}"#)) {
            XCTAssertEqual($0 as? LuaFontFailure, .unsupportedOption("mode=node"))
        }
    }

    func testHebrewDefinitionAndExactNameAndSpecificationLimits() throws {
        let longest = String(repeating: "a", count: 124) + ".ttf"
        let shorter = String(longest.dropFirst())
        let options = "mode=harf;script=hebr;language=iwr;+liga;+kern;+mark;+mkmk"
        let padding = String(repeating: ";+liga", count: 54)
        let exact = "[\(shorter)]:" + options + padding
        let over = "[\(longest)]:" + options + padding
        XCTAssertEqual(longest.utf8.count, 128)
        XCTAssertEqual(exact.utf8.count, 512)
        XCTAssertEqual(over.utf8.count, 513)
        let data = MetricFixture().bytes()
        let inputs = try LuaFontInputs(generation: generation, files: [longest: data, shorter: data])
        func define(_ spec: String) throws -> LuaFontJob {
            let body = #"\directlua{luaotfload.define_font("\#(spec)",1073741823)}"#
            return try LuaTeXRegisters.evaluateWithFonts(entry: "main.tex", files: project(body),
                                                         generation: generation, fonts: inputs, checkpoint: {})
        }
        XCTAssertEqual(try define("[\(longest)]:" + options).fonts.first?.resource, longest)
        let plan = try XCTUnwrap(define(exact).fonts.first)
        XCTAssertEqual(plan.script, "hebr")
        XCTAssertEqual(plan.language, "iwr")
        XCTAssertEqual(plan.sizeSP, 1_073_741_823)
        XCTAssertThrowsError(try define(over)) {
            XCTAssertEqual($0 as? LuaFontFailure, .invalidSpecification)
        }
    }

    func testFontOperationsValidateArgumentCounts() {
        for arguments in ["", #""\#(request)""#, #""\#(request)",1,2"#] {
            XCTAssertThrowsError(try load(#"\directlua{luaotfload.define_font(\#(arguments))}"#)) {
                XCTAssertEqual($0 as? LuaFontFailure, .invalidSpecification)
            }
        }
        for name in ["current", "nextid"] {
            XCTAssertThrowsError(try load(#"\directlua{font.\#(name)(1)}"#)) {
                XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .arguments(name))
            }
        }
    }

    func testTruncatedMetricsAndUnsupportedFaces() throws {
        for format in [4, 6, 10, 12, 13] {
            let bytes = MetricFixture(format: format).bytes()
            // The final table has a 12-byte header and an aligned subtable.
            for end in bytes.indices {
                XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: Array(bytes.prefix(end)), checkpoint: {}))
            }
            var shortMap = bytes
            shortMap[88] = 0xFF
            XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: shortMap, checkpoint: {}))
        }
        for f in [MetricFixture(em: 15), MetricFixture(glyphCount: 4),
                  MetricFixture(format: 4, glyphCount: 4)] {
            XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: f.bytes(), checkpoint: {})) {
                XCTAssertEqual($0 as? LuaFontFailure, .invalidMetrics)
            }
        }
        for tag in ["fvar", "HVAR", "CFF2"] {
            XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: MetricFixture(extraTag: tag).bytes(),
                                                       checkpoint: {})) {
                XCTAssertEqual($0 as? LuaFontFailure, .unsupportedFace)
            }
        }
        var collection = MetricFixture().bytes()
        collection.replaceSubrange(0..<4, with: "ttcf".utf8)
        XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: collection, checkpoint: {})) {
            XCTAssertEqual($0 as? LuaFontFailure, .unsupportedFace)
        }
        XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: MetricFixture(format: 0).bytes(),
                                                   checkpoint: {})) {
            XCTAssertEqual($0 as? LuaFontFailure, .unsupportedMap)
        }
    }

    func testControlsForTheSmallestHalfScaledPoint() {
        let tiny = LuaNominalGlyph(id: 1, advance: 49, sizeSP: 1, unitsPerEm: 98)
        XCTAssertEqual(tiny.width, 0.49999999999999994)
        // In LuaHBTeX the addition itself rounds to 1 before truncation.
        XCTAssertEqual(tiny.widthSP, 1)
        XCTAssertEqual(LuaNominalGlyph(id: 1, advance: 48, sizeSP: 1, unitsPerEm: 98).widthSP, 0)
    }

    func testFullUnicodeRecordsArePreferredInEitherOrder() throws {
        let bmp = (3, 1, 4)
        let full = (3, 10, 12)
        let unicodeFull = (0, 4, 12)
        let unicodeBMP = (0, 3, 4)
        for records in [[bmp, full], [full, bmp], [bmp, unicodeFull], [unicodeFull, bmp], [unicodeFull]] {
            let face = try LuaOpenTypeMetrics(bytes: MetricFixture(maps: records).bytes(), checkpoint: {})
            XCTAssertEqual(face.glyph("B"), 2)
            XCTAssertEqual(face.glyph("\u{10144}"), 4)
            XCTAssertNil(face.glyph("C"))
        }
        let simple = try LuaOpenTypeMetrics(bytes: MetricFixture(maps: [unicodeBMP]).bytes(), checkpoint: {})
        XCTAssertNil(simple.glyph("B"))
        XCTAssertEqual(simple.glyph("C"), 3)
    }

    func testWindowsSymbolTakesPriorityWithoutInventingNominalAliases() throws {
        let symbol = (3, 0, 4)
        let unicode = [(0, 3, 4), (0, 4, 12), (3, 1, 4), (3, 10, 12)]
        for maps in [[symbol], [symbol] + unicode, unicode + [symbol]] {
            let job = try load(#"\directlua{luaotfload.define_font("\#(request)",655360)}"#,
                               face: MetricFixture(maps: maps))
            let face = try XCTUnwrap(job.fonts.first)
            XCTAssertEqual(face.glyph(for: "\u{F041}")?.id, 3)
            XCTAssertEqual(face.glyph(for: "\u{F041}")?.widthSP, 327680)
            XCTAssertNil(face.glyph(for: "A"))
            XCTAssertNil(face.glyph(for: "\u{10144}"))
        }
        let unsupported = MetricFixture(maps: unicode + [(3, 0, 12)])
        XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: unsupported.bytes(), checkpoint: {})) {
            XCTAssertEqual($0 as? LuaFontFailure, .unsupportedMap)
        }
    }

    func testCharacterMapSelectionPrecedesFormatAndNeverMergesRanges() throws {
        let bmp = (3, 1, 4)
        let full = (3, 10, 12)
        let constant = (0, 6, 13)
        func read(_ records: [(Int, Int, Int)]) throws -> LuaOpenTypeMetrics {
            let fixture = MetricFixture(maps: records, distinguishPlatforms: true)
            return try LuaOpenTypeMetrics(bytes: fixture.bytes(), checkpoint: {})
        }
        for records in [[(0, 4, 12), full], [full, (0, 4, 12)], [(0, 3, 4), bmp], [bmp, (0, 3, 4)]] {
            XCTAssertEqual(try read(records).glyph("A"), 1)
        }
        XCTAssertEqual(try read([(0, 3, 4)]).glyph("A"), 3)
        XCTAssertEqual(try read([bmp, (0, 4, 12)]).glyph("A"), 3)
        XCTAssertEqual(try read([constant, full]).glyph("A"), 1)
        let fallback = try read([bmp, (0, 4, 12), constant])
        XCTAssertEqual(fallback.glyph("A"), 4)
        XCTAssertEqual(fallback.glyph("Z"), 4)
        XCTAssertNil(fallback.glyph("\u{10144}"))
        let six = try read([bmp, (3, 10, 6)])
        XCTAssertEqual(six.glyph("B"), 2)
        XCTAssertNil(six.glyph("A"))
        let ten = try read([bmp, (0, 4, 10)])
        XCTAssertNil(ten.glyph("C"))
        XCTAssertEqual(ten.glyph("\u{10144}"), 1)
        XCTAssertNil(ten.glyph("\u{10145}"))
        XCTAssertEqual(ten.glyph("\u{10146}"), 3)
        XCTAssertNil(ten.glyph("\u{10148}"))
        XCTAssertThrowsError(try read([bmp, (3, 10, 0)])) {
            XCTAssertEqual($0 as? LuaFontFailure, .unsupportedMap)
        }
    }

    func testTrimmedMapAndConstantGroupBoundaries() throws {
        // Each subtable in these fixtures is aligned and ends at EOF.
        for (format, length, edits) in [
            (6, 12, [(3, 11), (9, 2), (11, 5)]),
            (10, 28, [(3, 1), (7, 26), (12, 1), (16, 1), (19, 5), (27, 5)]),
            (13, 28, [(3, 1), (7, 27), (19, 91), (20, 1), (27, 5)])
        ] {
            let data = MetricFixture(format: format).bytes()
            for (index, value) in edits {
                var copy = data
                copy[data.count - length + index] = UInt8(value)
                XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: copy, checkpoint: {})) {
                    XCTAssertEqual($0 as? LuaFontFailure, .invalidMetrics, "\(format)/\(index)")
                }
            }
        }
    }

    func testGroupCountLimitAndLastCharacter() throws {
        let exact = MetricFixture(groupCount: 65_536).bytes()
        let face = try LuaOpenTypeMetrics(bytes: exact, checkpoint: {})
        XCTAssertEqual(face.glyph("\u{10000}"), 1)
        XCTAssertEqual(face.glyph("\u{1FFFF}"), 1)
        XCTAssertNil(face.glyph("\u{20000}"))
        let over = MetricFixture(groupCount: 65_537).bytes()
        XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: over, checkpoint: {})) {
            XCTAssertEqual($0 as? LuaFontFailure, .invalidMetrics)
        }
    }

    func testStaticCFFSignatureUsesTheSameNominalMetrics() throws {
        var data = MetricFixture().bytes()
        data.replaceSubrange(0..<4, with: "OTTO".utf8)
        let font = try LuaOpenTypeMetrics(bytes: data, checkpoint: {})
        XCTAssertEqual(font.glyph("A"), 1)
        XCTAssertEqual(font.advance(1), 750)
    }

    func testCancellationInsideContiguousMaps() {
        enum Stop: Error { case now }
        for format in [4, 6, 10, 12, 13] {
            var data = MetricFixture(format: format).bytes()
            if format == 4 {
                // Start the first segment at 0x100, triggering its scalar poll.
                let sub = data.count - 44
                for offset in [14, 22] {
                    data.replaceSubrange((sub + offset)..<(sub + offset + 2), with: [1, 0])
                }
                for offset in [16, 24] {
                    data.replaceSubrange((sub + offset)..<(sub + offset + 2), with: [1, 1])
                }
                data.replaceSubrange((sub + 30)..<(sub + 32), with: [0xFF, 0x02])
                XCTAssertNoThrow(try LuaOpenTypeMetrics(bytes: data, checkpoint: {}))
            }
            var calls = 0
            XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: data, checkpoint: {
                calls += 1
                if calls == (format == 4 ? 3 : 2) { throw Stop.now }
            })) { XCTAssertTrue($0 is Stop) }
        }
    }

    func testShortFieldsInsideAnIntactTableDirectory() throws {
        func check(_ bytes: [UInt8], line: UInt = #line) {
            XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: bytes, checkpoint: {}), line: line) {
                XCTAssertEqual($0 as? LuaFontFailure, .invalidMetrics, line: line)
            }
        }
        let valid = MetricFixture().bytes()
        for (record, length) in [(0, 53), (1, 35), (2, 5), (3, 17), (4, 3)] {
            var bytes = valid
            // Last byte of this directory entry's 32-bit length.
            bytes[12 + 16 * record + 15] = UInt8(length)
            check(bytes)
        }
        // The last table ends exactly at the end of each synthetic file.
        // Length, group count, overlapping range and invalid first glyph.
        for (offset, byte) in [(7, 39), (15, 3), (31, 65), (39, 5)] {
            var data = valid
            if offset == 31 {
                data.replaceSubrange((data.count - 12)..<(data.count - 9), with: [0, 0, 0])
            }
            data[data.count - 40 + offset] = UInt8(byte)
            check(data)
        }
        let bmp = MetricFixture(format: 4).bytes()
        for (offset, byte) in [(3, 43), (7, 5), (21, 1), (25, 66), (35, 5), (35, 4), (35, 8)] {
            var data = bmp
            data[bmp.count - 44 + offset] = UInt8(byte)
            check(data)
        }
    }

    func testFileAndAggregateInputByteLimits() throws {
        let limit = 8 * 1_048_576
        let bytes = [UInt8](repeating: 0, count: limit)
        var files = Dictionary(uniqueKeysWithValues: (0..<4).map { ("f\($0).ttf", bytes) })
        XCTAssertNoThrow(try LuaFontInputs(generation: 1, files: files))
        files["extra.otf"] = [0]
        XCTAssertThrowsError(try LuaFontInputs(generation: 1, files: files)) {
            XCTAssertEqual($0 as? LuaFontFailure, .resourceLimit)
        }
        XCTAssertThrowsError(try LuaFontInputs(generation: 1, files: ["large.ttf": bytes + [0]])) {
            XCTAssertEqual($0 as? LuaFontFailure, .resourceLimit)
        }
    }

    func testCancellationDuringSegmentReadingAndBeforePublishing() throws {
        enum Stop: Error { case now }
        var calls = 0
        XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: MetricFixture(format: 4).bytes()) {
            calls += 1
            if calls == 2 { throw Stop.now }
        }) { XCTAssertTrue($0 is Stop) }
        let source = #"\directlua{luaotfload.define_font("\#(request)",655360)}"#
        var total = 0
        _ = try load(source, checkpoint: { total += 1 })
        XCTAssertGreaterThan(total, 2)
        calls = 0
        XCTAssertThrowsError(try load(source, checkpoint: {
            calls += 1
            if calls == total { throw Stop.now }
        })) { XCTAssertTrue($0 is Stop) }
    }

    func testFontPlansShareCallbacksAndNestedTokenRuns() throws {
        let inputs = try LuaFontInputs(generation: generation, files: ["demo.ttf": MetricFixture().bytes()])
        let source = #"""
        \toks600={\directlua{inner=luaotfload.define_font("\#(request)",655360)}}
        \directlua{
          callback.register("process_input_buffer",function(line)
            if line=="trigger" then
              first=luaotfload.define_font("\#(request)",655360)
              return ""
            end
            return line
          end)
        }
        trigger
        \directlua{
          tex.runtoks(600)
          if not (first==1 and inner==first and node.type(node.id("glyph"))=="glyph") then bad() end
          tex.setcount(510,font.nextid())
        }
        \message{N:\the\count510}
        """#
        let job = try LuaTeXRegisters.evaluateWithFonts(entry: "main.tex", files: project(source),
            generation: generation, fonts: inputs, nodeMetadata: true, inputBufferCallback: true,
            tokenRuns: true, checkpoint: {})
        XCTAssertEqual(job.result.messages, ["N:2"])
        XCTAssertEqual(job.fonts.map(\.id), [1])
    }

    func testCancellationSharedDispatchBoundAndFontLimit() throws {
        enum Stop: Error { case now }
        var calls = 0
        XCTAssertThrowsError(try LuaOpenTypeMetrics(bytes: MetricFixture().bytes()) {
            calls += 1
            if calls == 2 { throw Stop.now }
        }) { XCTAssertTrue($0 is Stop) }
        XCTAssertThrowsError(try load(#"\directlua{tex.getcount(500) for n=1,4096 do font.current() end}"#)) {
            XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .dispatchLimit)
        }
        let last = try load(#"""
        \directlua{
          for n=1,256 do luaotfload.define_font("\#(request)",n) end
          tex.setcount(500,luaotfload.define_font("\#(request)",1))
        }
        \message{ID:\the\count500}
        """#)
        XCTAssertEqual(last.fonts.count, 256)
        XCTAssertEqual(last.result.messages, ["ID:1"])
        XCTAssertThrowsError(try load(#"""
        \directlua{for n=1,257 do luaotfload.define_font("\#(request)",n) end}
        """#)) {
            XCTAssertEqual($0 as? LuaFontFailure, .fontLimit)
        }
    }
}
