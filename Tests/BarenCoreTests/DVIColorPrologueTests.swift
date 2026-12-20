import Foundation
import XCTest
@testable import BarenCore

final class DVIColorPrologueTests: XCTestCase {
    private let headers = #"\AtBeginDvi{\special{header=xcolor.pro}\special{header=\jobname.xcp}}"#

    private func compile(_ headers: String, source: String = "main.tex", body: String,
                         ending: String = #"\immediate\write8{end}\immediate\closeout8"#) throws -> PageDocument {
        let tex = #"""
        \documentclass{proof}
        \begingroup\catcode37=12 \gdef\percent{%}\endgroup
        \immediate\openout8=\jobname.xcp
        \immediate\write8{\percent!}
        \immediate\write8{TeXDict begin}
        \immediate\write8{/XC@blueMatte{0 0 1}XCrgb}
        \#(headers)
        \begin{document}
        \#(body)
        \#(ending)
        \end{document}
        """#
        return try Baren.compile(entry: source, files: [source: tex, "proof.cls": ""],
                                 fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testShippedInkComesFromTheJobDictionaryAndSurvivesCopying() throws {
        let result = try compile(headers, source: "draft.card.tex", body: #"""
        \setbox0=\hbox{\special{color push  XC@blueMatte}B\special{color pop}}
        \immediate\write8{/XC@later{1 0 0}XCrgb}
        \noindent\copy0\special{color push XC@later}R\box0 S\special{color pop}Z
        """#)
        let page = try XCTUnwrap(result.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "BRBSZ")
        XCTAssertEqual(page.runs.map(\.fillRGB), [255, 0xff0000, 255, 0xff0000, nil])
        XCTAssertTrue(result.dviHeaderFiles?.isEmpty ?? true)
    }

    func testStockProloguePackageWritesThePaletteAndRestoresInk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = #"""
        \documentclass{article}
        \usepackage[prologue]{xcolor}
        \definecolor{CardBlue}{rgb}{0,0,1}
        \pagestyle{empty}
        \begin{document}
        \setbox0=\hbox{{\color{CardBlue}B}}
        \noindent{\color{red}A\copy0 C}\copy0 Z
        \end{document}
        """#
        try source.write(to: root.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
        let result = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                                              texmf: ReferenceTeX.current.distribution(),
                                              fontProfile: .computerModern, engineProfile: .dvi)
        let page = try XCTUnwrap(result.document.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "ABCBZ")
        XCTAssertEqual(page.runs.map { $0.fillRGB ?? 0 }, [0xff0000, 255, 0xff0000, 255, 0])
        let dvi = try result.document.classicDVI()
        for dependency in ["XC@", "header=xcolor.pro", "header=main.xcp"] {
            XCTAssertNil(dvi.range(of: Data(dependency.utf8)), dependency)
        }
    }

    func testUnpairedOrUnrelatedHeadersCannotAuthorizeNamedInk() {
        let body = #"\special{color XC@blueMatte}A"#
        for value in ["", #"\AtBeginDvi{\special{header=xcolor.pro}}"#,
                      #"\AtBeginDvi{\special{header=xcolor.pro}\special{header=other.xcp}}"#,
                      #"\AtBeginDvi{\special{header=main.xcp}\special{header=xcolor.pro}}"#,
                      headers + headers] {
            XCTAssertThrowsError(try compile(value, body: body), value)
        }
        XCTAssertThrowsError(try compile(headers, body: #"\special{color push XC@black}X\special{color pop}"#))
    }

    func testDictionaryMustBeCompleteAndUnambiguousAtShipout() {
        let body = #"\special{color XC@blueMatte}A"#
        for ending in ["", #"\immediate\closeout8"#, #"\immediate\write8{end}"#,
                       #"\immediate\write8{/XC@blueMatte{1 0 0}XCrgb}\immediate\write8{end}\immediate\closeout8"#,
                       #"\immediate\write8{end}\immediate\write8{unexpected}\immediate\closeout8"#] {
            XCTAssertThrowsError(try compile(headers, body: body, ending: ending), ending)
        }
    }

    func testOnlyBoundedLiteralDriverRecordsAreRecognized() throws {
        let start = "%!\nTeXDict begin\n"
        var palette = DVIColorPrologue()
        try palette.registerHeaders()
        let body = start + "/XC@ink{0.5}XCgray\n/XC@blue{1 1 0 0}XCcmyk\n/XC@light{0 0 1}XChsb\n"
        XCTAssertEqual(try palette.resolve("XC@ink", push: true, contents: body), DVIColorSpecial.parse("color push gray 0.5"))
        XCTAssertEqual(try palette.resolve("XC@blue", push: false, contents: body), .set(255))
        XCTAssertEqual(try palette.resolve("XC@light", push: true, contents: body), .push(0xffffff))
        try palette.finish(body + "end\n", closed: true)
        XCTAssertThrowsError(try palette.finish(start + "/XC@ink{1}XCgray\nend\n", closed: true))
        for line in ["/XC@ink{0 1}XCrgb", "/XC@ink{1.1}XCgray", "/XC@ink{0}XCgray extra",
                     "/XC@ink{0 pop 1}XCgray", "/other{0}XCgray", "/XC@ink{}XCgray",
                     "/XC@ink{1e0}XCgray", "/XC@ink{1}XCcustom", String(repeating: "A", count: 65_536)] {
            var other = DVIColorPrologue()
            try other.registerHeaders()
            XCTAssertThrowsError(try other.finish(start + line + "\nend\n", closed: true))
        }
    }
}
