import Foundation
import XCTest
@testable import BarenCore

final class PDFHatchTests: XCTestCase {
    private let reserve = #"""
    \pdfobj reserveobjnum \pdfobj reserveobjnum
    \pdfpageresources{/Pattern 1 0 R /ColorSpace 2 0 R}
    """#
    private let stream = #"""
    \immediate\pdfobj stream attr {
      /Type /Pattern /PatternType 1 /PaintType 2 /TilingType 1
      /BBox [-1 -1 4 4] /XStep 3 /YStep 3 /Matrix [1 0 0 1 0 0]
      /Resources <</Pattern<<>>>>
    }{q .4 w 0 0 m 3.1 3.1 l S Q}
    """#
    private let finish = #"""
    \immediate\pdfobj useobjnum 1 {<</pgfpat31 3 0 R>>}
    \immediate\pdfobj useobjnum 2 {<</pgfprgb [/Pattern /DeviceRGB]>>}
    """#
    private let select = "/pgfprgb cs 1 .2 0 /pgfpat31 scn"
    private func draw(_ code: String) -> String { #"\pdfliteral{q "# + code + " Q}" }
    private func compile(_ body: String, with preamble: String? = nil, bytes: [String: Data] = [:]) throws -> PageDocument {
        let text = #"\documentclass{baren}\pagestyle{empty}"# + "\n" + (preamble ?? reserve)
            + "\n" + #"\begin{document}\noindent "# + body + "\n" + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": text], byteFiles: bytes,
                                        fontProfile: .computerModern, engineProfile: .pdfTeX).document
    }

    func testSelectionIsScopedAndOnlyFillsUseThePattern() throws {
        let inner = "0 0 1 RG 0 0 16 7 re W n q " + select + " 0 0 12 7 re B* 4 2 5 3 re f Q 0 0 4 5 re f"
        let doc = try compile(stream + #"\typeout{ID=\the\pdflastobj}"# + "A" + draw(inner) + "B" + finish)
        XCTAssertTrue(doc.messages.contains("ID=3"))
        let page = doc.pages[0]
        XCTAssertEqual(page.paintOrder?.map(\.kind), ["run", "path", "path", "path", "path", "run"])
        XCTAssertTrue(page.pendingHatches.isEmpty)
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.map(\.style), [.stroke, .stroke, .stroke, .fill])
        XCTAssertEqual(paths.map(\.clips.count), [2, 1, 2, 1])
        XCTAssertTrue(paths[0].clips.last?.evenOdd == true)
        XCTAssertFalse(paths[2].clips.last?.evenOdd == true)
        XCTAssertEqual(paths[0].clips.last?.segments, paths[1].segments)
        XCTAssertEqual(paths[0].rgb, 0xff3300)
        XCTAssertEqual(paths[1].rgb, 0x0000ff)
        XCTAssertEqual(paths[0].widthSP, 26313)
        XCTAssertGreaterThan(paths[0].segments.count, 12)
    }

    func testAPlainColorClearsTheHatchAndAnotherPatternCanBeSelected() throws {
        let other = stream.replacingOccurrences(of: "3.1 3.1 l", with: "3.1 0 l")
        let next = select.replacingOccurrences(of: "31", with: "32")
        let code = select + " 0 0 6 7 re f 1 g 0 0 4 2 re f " + next + " 5 6 3 2 re f"
        let table = finish.replacingOccurrences(of: "3 0 R", with: "3 0 R /pgfpat32 4 0 R")
        let page = try compile(stream + other + "A" + draw(code) + table).pages[0]
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.map(\.style), [.stroke, .fill, .stroke])
        XCTAssertEqual(paths[1].rgb, 0xffffff)
        XCTAssertNotEqual(paths[0].segments[0].pointsSP[1], paths[0].segments[1].pointsSP[1])
        XCTAssertEqual(paths[2].segments[0].pointsSP[1], paths[2].segments[1].pointsSP[1])
    }

    func testPatternsAndPNGsShareNumbersButNotTheLastRegisters() throws {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAMAAAABICAIAAAAvXW3lAAAAPklEQVR4nO3BAQ0AAADCoPdP7ewBFAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA3okgAAQui7tsAAAAASUVORK5CYII="
        let data = try XCTUnwrap(Data(base64Encoded: png))
        let image = #"\pdfximage{tile.png}"#
        let printIDs = #"\typeout{ID=\the\pdflastobj/\the\pdflastximage}"#
        let table = finish.replacingOccurrences(of: "3 0 R", with: "4 0 R")
        let content = image + stream + printIDs + image + printIDs + #"\pdfrefximage3\pdfrefximage5"# + draw(select + " 0 0 4 2 re f")
        let doc = try compile(content + table, bytes: ["tile.png": data])
        XCTAssertTrue(doc.messages.contains("ID=4/3"))
        XCTAssertTrue(doc.messages.contains("ID=4/5"))
        XCTAssertEqual(doc.pages[0].images?.count, 2)
        XCTAssertThrowsError(try compile(content + #"\pdfrefximage4"# + table, bytes: ["tile.png": data]))
        let early = #"\immediate\pdfobj useobjnum 2 {<</pgfprgb [/Pattern /DeviceRGB]>>}"#
        let late = #"\immediate\pdfobj useobjnum 1 {<</pgfpat31 5 0 R>>}"#
        for (before, expected) in [(early + image, "ID=5/4"), (image + early, "ID=5/3")] {
            let body = before + stream + printIDs + image + printIDs + #"\pdfrefximage6"# + late
            let result = try compile(body, bytes: ["tile.png": data])
            XCTAssertTrue(result.messages.contains(expected))
            XCTAssertTrue(result.messages.contains("ID=5/6"))
        }
        XCTAssertEqual(doc.pages[0].paths?.first?.clips.count, 1)

        // The catalog action is written during the preamble. Its page
        // reference and dictionary precede the pattern and image.
        let action = #"\pdfcatalog{/PageMode/UseNone}openaction goto page1{/FitV null}"#
        for (level, pattern) in [(0, 5), (1, 6), (2, 6)] {
            let setup = reserve + "\\pdfobjcompresslevel=\(level) " + action + stream
            let table = finish.replacingOccurrences(of: "3 0 R", with: "\(pattern) 0 R")
            let result = try compile(image + printIDs + "X" + table, with: setup, bytes: ["tile.png": data])
            XCTAssertEqual(result.messages, ["ID=\(pattern)/\(pattern + 1)"])
        }
    }

    func testFirstCompressedDictionaryConsumesOneInternalNumber() throws {
        let early = #"\immediate\pdfobj useobjnum 2 {<</pgfprgb [/Pattern /DeviceRGB]>>}"#
        let ids = #"\typeout{ID=\the\pdflastobj}"#
        for (options, number) in [("", 4), (#"\pdfobjcompresslevel=0 "#, 3), (#"\pdfminorversion=4 "#, 3),
                                  (#"\pdfobjcompresslevel=1 "#, 4)] {
            let table = #"\immediate\pdfobj useobjnum 1 {<</pgfpat31 "# + String(number) + " 0 R>>}"
            let content = options + early + ids + stream + ids + "A" + draw(select + " 0 0 3 4 re f")
            let doc = try compile(content + table)
            XCTAssertTrue(doc.messages.contains("ID=2"))
            XCTAssertTrue(doc.messages.contains("ID=" + String(number)))
        }
        let table = #"\immediate\pdfobj useobjnum 1 {<</pgfpat31 4 0 R>>}"#
        XCTAssertThrowsError(try compile(early + #"\pdfminorversion=4 "# + stream + "A" + table)) { error in
            XCTAssertTrue(String(describing: error).contains("PDF version changed after output started"))
        }
        XCTAssertThrowsError(try compile(#"A\clearpage\pdfminorversion=4 B"#, with: "")) { error in
            XCTAssertTrue(String(describing: error).contains("PDF version changed after output started"))
        }
    }

    func testEndOfDocumentTableBindsEarlierPagesAndPreservesPaperPhase() throws {
        let settings = #"\pdfpagewidth=273pt\pdfpageheight=335pt "#
        let content = settings + stream + "A" + draw(select + " 1 0 12 6 re f") + #"\clearpage B"# + finish
        let doc = try compile(content)
        XCTAssertEqual(doc.pages.count, 2)
        let page = doc.pages[0]
        XCTAssertEqual(page.mediaHeightSP ?? page.heightSP, 335 * 65536)
        let path = try XCTUnwrap(page.paths?.first)
        let period = 3.0 * 65536 * 72.27 / 72
        for start in path.segments where start.kind == .move {
            for value in [start.pointsSP[0], 335 * 65536 - start.pointsSP[1]] {
                XCTAssertEqual(value, Int64(((Double(value) / period).rounded() * period).rounded()))
            }
        }
        XCTAssertNil(doc.pages[1].paths)
    }

    func testInvalidStreamsAndDictionariesFailClosed() {
        for (token, replacement) in [("/PaintType 2", "/PaintType 1"), ("0 0]", "1 0]"),
            ("3.1 3.1 l", "3 0 l h"), (" l S", " l f"), ("<<>>>>", "<</P 1 0 R>>>>"), ("Q}", "Q q}")] {
            let invalid = stream.replacingOccurrences(of: token, with: replacement)
            XCTAssertThrowsError(try compile(invalid + "A" + draw(select) + finish), token)
        }
        for (token, replacement) in [("3 0 R", "4 0 R"), ("3 0 R", "3 1 R"), ("3 0 R", "3 0 R /pgfpat31 3 0 R"),
            ("pgfpat31", "pgfpat32"), ("pgfprgb", "other"), ("pgfpat31", "pgfpat031")] {
            let invalid = finish.replacingOccurrences(of: token, with: replacement)
            XCTAssertThrowsError(try compile(stream + "A" + draw(select) + invalid), replacement)
        }
        XCTAssertThrowsError(try compile(stream + "A" + finish.replacingOccurrences(of: "/pgfpat31 3 0 R", with: "")))
        XCTAssertThrowsError(try compile("A" + draw(select), with: ""))
        XCTAssertThrowsError(try compile(#"A\newpage B"# + stream + finish))
    }

    func testUnsupportedOperatorsAndPatternedTextOrRulesAreRejected() {
        for malformed in ["/Pattern cs /pgfpat31 scn", "/pgfprgb cs .1 2 0 /pgfpat31 scn",
                          "/pgfprgb CS .1 0 0 /pgfpat31 SCN", "/pgfprgb cs 0 0 0 /pgfpat31"] {
            XCTAssertThrowsError(try compile(stream + "A" + draw(malformed) + finish), malformed)
        }
        for text in ["A", #"\vrule width 1pt height 4pt"#] {
            let body = #"\pdfliteral{q "# + select + "}" + text + #"\pdfliteral{Q}"#
            XCTAssertThrowsError(try compile(stream + "A" + body + finish), text) { error in
                XCTAssertTrue(String(describing: error).contains("PDF hatch on"), String(describing: error))
            }
        }
    }
}
