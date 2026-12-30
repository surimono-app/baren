import Foundation
import XCTest
@testable import BarenCore

final class PDFFigureStoreTests: XCTestCase {
    private typealias Fixture = VectorPDFFixture

    private func compile(_ body: String, _ data: [UInt8]) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                        byteFiles: ["plot.pdf": Data(data)], engineProfile: .pdfTeX).document
    }

    func testNaturalDimensionsCurvesAndScopedOpacity() throws {
        let bytes = Fixture.page("/GS1 gs 0 0 1 rg 0 0 m 1 2 3 4 5 6 c h f",
                                 resources: "/ExtGState <</GS1 7 0 R>>",
                                 objects: [Array("<< /Type /ExtGState /ca 0.25 >>".utf8)])
        let doc = try compile(#"""
            \pdfximage page 1 mediabox {plot.pdf}\setbox0=\hbox{\pdfrefximage\pdflastximage}
            \typeout{BOX=\number\wd0/\number\ht0/\number\dp0}\copy0\box0
            """#, bytes)
        XCTAssertTrue(doc.messages.contains("BOX=1578762/3946906/0"), "\(doc.messages)")
        let paths = try XCTUnwrap(doc.pages.first?.paths)
        XCTAssertEqual(paths.count, 2)
        for path in paths {
            XCTAssertEqual(path.rgb, 0x0000ff)
            XCTAssertEqual(path.opacity, 0.25)
            XCTAssertEqual(path.segments.map(\.kind), [.move, .curve, .close])
            XCTAssertEqual(path.clips.count, 1)
        }
        XCTAssertNil(doc.rasterImages)
        XCTAssertTrue(doc.inputs.contains("plot.pdf"))
    }

    func testImmediateAndDeferredObjectNumbersAndSharedData() throws {
        let bytes = Fixture.page()
        let scan = #"\pdfximage{plot.pdf}\typeout{SCAN=\the\pdflastximage}"#
        let immediate = #"\immediate"# + scan
        for (settings, expected) in [("", [1, 4, 6]), (#"\pdfobjcompresslevel=0 "#, [1, 3, 5])] {
            let doc = try compile(settings + immediate + immediate + scan + #"\pdfrefximage\pdflastximage"#, bytes)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SCAN=") }, expected.map { "SCAN=\($0)" })
        }
        let repeated = try compile(scan + scan + "X", bytes)
        XCTAssertEqual(repeated.messages.filter { $0.hasPrefix("SCAN=") }, ["SCAN=1", "SCAN=2"])
        XCTAssertNil(repeated.pages.first?.paths)

        var cache = PDFFigureStore()
        let point = SourcePoint(file: "main.tex", line: 1, column: 1)
        let first = try cache.resolve(Data(bytes), at: point)
        let count = cache.decodedBytes
        XCTAssertEqual(try cache.resolve(Data(bytes), at: point).commands, first.commands)
        XCTAssertEqual(cache.decodedBytes, count)
        XCTAssertEqual(cache.commandCount, first.commands.count)
    }

    func testExactStreamAndCommandBudgetsMatchRevalidation() throws {
        let bytes = Fixture.page()
        var store = PDFFigureStore()
        let figure = try store.resolve(Data(bytes), at: SourcePoint(file: "page.tex", line: 1, column: 1))
        let count = figure.commands.count
        let limit = figure.decodedBytes
        XCTAssertGreaterThan(limit, 0)
        XCTAssertTrue(figure.fits(remainingBytes: limit, remainingCommands: count))
        XCTAssertFalse(figure.fits(remainingBytes: limit - 1, remainingCommands: count))
        XCTAssertFalse(figure.fits(remainingBytes: limit, remainingCommands: count - 1))
        XCTAssertNoThrow(try PDFVectorPage(bytes, remaining: limit))
        XCTAssertThrowsError(try PDFVectorPage(bytes, remaining: limit - 1))
    }

    func testEmptyCompressedStreamStillRequiresPositiveBudget() throws {
        let base = ["<<>>", "<< /Type /Catalog /Pages 3 0 R >>",
                    "<< /Type /Pages /Kids [4 0 R] /Count 1 /MediaBox [0 0 24 60] >>",
                    "<< /Type /Page /Parent 3 0 R /Contents 5 0 R /Resources 6 0 R >>"]
        let empty = Fixture.stream([120, 156, 3, 0, 0, 0, 0, 1], filter: "/Filter /FlateDecode")
        let bytes = Fixture.make(base.map { Array($0.utf8) } + [empty, Array("<< /ProcSet [/PDF /Text] >>".utf8)])
        var store = PDFFigureStore()
        let figure = try store.resolve(Data(bytes), at: SourcePoint(file: "page.tex", line: 1, column: 1))
        XCTAssertEqual(figure.decodedBytes, 0)
        XCTAssertEqual(figure.minimumStreamBudget, 1)
        XCTAssertThrowsError(try PDFVectorPage(bytes, remaining: 0))
        XCTAssertNoThrow(try PDFVectorPage(bytes, remaining: figure.minimumStreamBudget))
    }

    func testPassReuseRequiresTheCompletePDFAndRenewsTheBudget() throws {
        let a = Data(Fixture.page("1 0 0 rg 0 0 20 20 re f"))
        let b = Data(Fixture.page("0 1 0 rg 0 0 20 20 re f"))
        let point = SourcePoint(file: "main.tex", line: 1, column: 2)
        let other = SourcePoint(file: "fig.tex", line: 4, column: 5)
        var first = PDFFigureStore()
        let red = try first.resolve(a, at: point)
        var next = first.nextPass()
        XCTAssertEqual(next.decodedBytes, 0)
        XCTAssertEqual(next.commandCount, 0)
        let second = try next.resolve(a, at: other)
        XCTAssertEqual(second.commands, red.commands)
        XCTAssertEqual(second.objects, red.objects)
        XCTAssertEqual(second.streams, red.streams)
        XCTAssertEqual(next.reusedFigures, 1)
        _ = try next.resolve(a, at: point)
        XCTAssertEqual(next.decodedBytes, first.decodedBytes)
        XCTAssertEqual(next.commandCount, first.commandCount)
        XCTAssertEqual(next.reusedFigures, 1)
        var changed = next.nextPass()
        let green = try changed.resolve(b, at: point)
        XCTAssertEqual(green.width, red.width)
        XCTAssertEqual(green.height, red.height)
        XCTAssertNotEqual(green.commands, red.commands)
        XCTAssertEqual(changed.reusedFigures, 0)
        // A miss discarded all older parses. Late references to the old
        // bytes still work, but are charged and parsed normally.
        let original = try changed.resolve(a, at: other)
        XCTAssertEqual(original.commands, red.commands)
        XCTAssertEqual(changed.commandCount, red.commands.count + green.commands.count)
        XCTAssertEqual(changed.reusedFigures, 0)
        var empty = next.nextPass().nextPass()
        _ = try empty.resolve(a, at: point)
        XCTAssertEqual(empty.reusedFigures, 0)
        var invalid = first.nextPass()
        XCTAssertThrowsError(try invalid.resolve(Data(a.prefix(16)), at: other))
        XCTAssertEqual(invalid.decodedBytes, 0)
        XCTAssertEqual(invalid.commandCount, 0)
    }

    func testPassReuseChargesTheFullCommandBudget() throws {
        let commands = String(repeating: "q Q ", count: PDFVectorProgram.commandLimit / 4)
        let a = Data(Fixture.page(commands))
        let b = Data(Fixture.page(commands + " "))
        let point = SourcePoint(file: "fig.tex", line: 1, column: 1)
        var first = PDFFigureStore()
        let figure = try first.resolve(a, at: point)
        XCTAssertGreaterThan(figure.commands.count, PDFVectorProgram.commandLimit / 2)
        var next = first.nextPass()
        _ = try next.resolve(a, at: point)
        XCTAssertEqual(next.reusedFigures, 1)
        XCTAssertEqual(next.commandCount, figure.commands.count)
        for var store in [first, next] {
            XCTAssertThrowsError(try store.resolve(b, at: point)) { error in
                XCTAssertTrue(String(describing: error).contains("PDF figure command limit exceeded"), "\(error)")
            }
            XCTAssertEqual(store.commandCount, figure.commands.count)
            XCTAssertEqual(store.decodedBytes, first.decodedBytes)
        }
    }

    func testNextObjectCountsAnImportedInfoDictionaryAfterShipout() throws {
        let item = #"\pdfximage{plot.pdf}\typeout{N=\the\pdflastximage}\pdfrefximage\pdflastximage\newpage\noindent "#
        for (settings, expected) in [("", [1, 8, 13]), (#"\pdfobjcompresslevel=0 "#, [1, 7, 12])] {
            let doc = try compile(settings + item + item + #"\pdfximage{plot.pdf}\typeout{N=\the\pdflastximage}X"#, Fixture.page())
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("N=") }, expected.map { "N=\($0)" })
        }
    }

    func testProfileStreamIsImportedButDoesNotEnterTheObjectStream() throws {
        let profile = Fixture.stream(Fixture.colorProfile(), fields: "/Alternate /DeviceRGB /N 3 ")
        let data = Fixture.page(resources: "/ColorSpace <</sRGB 7 0 R>>",
                                objects: [Array("[/ICCBased 8 0 R]".utf8), profile])
        var store = PDFFigureStore()
        let figure = try store.resolve(Data(data), at: SourcePoint(file: "main.tex", line: 1, column: 1))
        XCTAssertEqual(store.decodedBytes, Fixture.colorProfile().count + "0 0 20 20 re f\n".utf8.count)
        XCTAssertNoThrow(try PDFVectorPage(data, remaining: store.decodedBytes))
        XCTAssertThrowsError(try PDFVectorPage(data, remaining: store.decodedBytes - 1))
        var writes = PDFImageWrites()
        for id in [1, 2] {
            writes.register(id, path: "plot.pdf", importedObjects: figure.objects, streams: figure.streams)
        }
        for id in [1, 2] {
            writes.include(PDFImageBox(asset: id, width: 1, height: 1, pixelBoxWidth: 1, pixelBoxHeight: 1))
            XCTAssertEqual(writes.count, 3)
            XCTAssertEqual(writes.importedDictionaries, 2)
        }
    }

    func testImmediateProfileNumbersMatchPDFTeXWithAndWithoutCompression() throws {
        let profile = Fixture.stream(Fixture.colorProfile(), fields: "/Alternate /DeviceRGB /N 3 ")
        let bytes = Fixture.page(resources: "/ColorSpace <</sRGB 7 0 R>>",
                                 objects: [Array("[/ICCBased 8 0 R]".utf8), profile])
        let scan = #"\pdfximage{plot.pdf}\typeout{SCAN=\the\pdflastximage}"#
        let immediate = #"\immediate"# + scan
        for (settings, expected) in [("", [1, 6, 10]), (#"\pdfcompresslevel=0 "#, [1, 6, 10]),
                                     (#"\pdfobjcompresslevel=0 "#, [1, 5, 9])] {
            let doc = try compile(settings + immediate + immediate + scan + #"\pdfrefximage\pdflastximage"#, bytes)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SCAN=") }, expected.map { "SCAN=\($0)" })
        }
    }

    func testClassicFigureVersionsAndWarningsOnRepeatedScans() throws {
        let scan = #"\pdfximage{plot.pdf}\pdfrefximage\pdflastximage"#
        for version: UInt8 in 3...7 {
            var data = Fixture.page()
            data[7] = 48 + version
            let doc = try compile(#"\pdfminorversion=5 "# + scan + scan, data)
            XCTAssertEqual(doc.pages.first?.paths?.count, 2)
            let warnings = doc.messages.filter { $0.contains("PDF inclusion:") }
            XCTAssertEqual(warnings.count, version > 5 ? 2 : 0)
            XCTAssertTrue(warnings.allSatisfy { $0.contains("file plot.pdf") && $0.contains("<1.\(version)>")
                && $0.contains("at most version <1.5>") })
        }
        XCTAssertThrowsError(try compile(#"\pdfminorversion=3 "# + scan, Fixture.page()))
        var alpha = Fixture.page(resources: "/ExtGState <</GS1 7 0 R>>",
                                 objects: [Array("<< /Type /ExtGState /ca 0.5 >>".utf8)])
        XCTAssertNoThrow(try compile(scan, alpha))
        alpha[7] = 51
        XCTAssertThrowsError(try compile(scan, alpha))
    }

    func testFigureWithoutInfoDoesNotReserveAnExtraObject() throws {
        let bodies = ["<< /Type /Catalog /Pages 2 0 R >>",
                      "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 180 78] >>",
                      "<< /Type /Page /Parent 2 0 R /Contents 4 0 R /Resources 5 0 R >>"].map { Array($0.utf8) }
        let data = Fixture.make(bodies + [Fixture.stream(Array("13 7 110 39 re f\n".utf8)),
                                          Array("<< /ProcSet [/PDF /Text] >>".utf8)], info: nil, root: 1)
        let item = #"\immediate\pdfximage{plot.pdf}\typeout{N=\the\pdflastximage}"#
        let doc = try compile(item + item + item + #"\pdfrefximage\pdflastximage"#, data)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("N=") }, ["N=1", "N=2", "N=3"])
        XCTAssertEqual(doc.pages.first?.paths?.count, 1)
        XCTAssertThrowsError(try PDFVectorPage(Fixture.make(bodies + [Fixture.stream([65]),
            Array("<< /ProcSet [/PDF] >>".utf8), Array("<< >>".utf8)], info: nil, root: 1)))
    }

    func testUnsupportedImportPoliciesCannotSilentlyChangeObjectNumbers() {
        let scan = #"\pdfximage{plot.pdf}\pdfrefximage\pdflastximage"#
        for setting in ["pdfsuppressptexinfo", "pdfinclusionerrorlevel"] {
            XCTAssertThrowsError(try compile("\\" + setting + "=8 " + scan, Fixture.page())) { error in
                XCTAssertTrue(String(describing: error).contains("Unsupported control sequence \\" + setting))
            }
        }
        var newer = Fixture.page()
        newer[7] = 56 // %PDF-1.8 is not a defined header
        XCTAssertThrowsError(try compile(scan, newer)) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported PDF header"))
        }
    }

    func testUnrecognizedFigureIsRejectedEvenIfBoxIsDiscarded() throws {
        for data in [Fixture.page("/X1 Do"), Fixture.page("BT ET"), Fixture.page("0 0 m"),
                     Fixture.page("0 0 4 4 re f", page: "/Annots [7 0 R]"),
                     Fixture.page(page: "/CropBox [0 0 12 12]"),
                     Fixture.page(resources: "/Font <</F6 7 0 R>>",
                                  objects: [Array("<< /Type /Font /Subtype /Type1 /Name /F6 /BaseFont /Symbol /ToUnicode 8 0 R >>".utf8),
                                            Fixture.stream([65])]), Array("%PDF-1.4\n".utf8)] {
            XCTAssertThrowsError(try compile(#"\pdfximage{plot.pdf}X"#, data))
        }
    }
}
