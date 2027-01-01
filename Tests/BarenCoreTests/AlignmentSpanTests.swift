import Foundation
import XCTest
@testable import BarenCore

final class AlignmentSpanTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/alignment-span")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            .replacingOccurrences(of: #"\begin{document}"#, with: #"\begin{document}\baselineskip12pt\lineskip1pt\lineskiplimit0pt"#)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name + ".tex"])
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": #"\arraycolsep5pt\tabcolsep6pt\arrayrulewidth.4pt\doublerulesep2pt"#], fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-SPAN:") },
                           expected.trace, name)
        }
    }

    func testSimple() throws { try compare("simple") }
    func testOmitted() throws { try compare("omitted") }
    func testOverlapping() throws { try compare("overlapping") }
    func testUnmeasuredColumns() throws { try compare("unmeasured-columns") }
    func testStretch() throws { try compare("stretch") }
    func testShrink() throws { try compare("shrink") }
    func testScope() throws { try compare("scope") }
    func testAliases() throws { try compare("aliases") }
    func testNested() throws { try compare("nested") }
    func testRowNodes() throws { try compare("row-nodes") }
    func testMulticolumn() throws { try compare("multicolumn") }
    func testParagraphColumn() throws { try compare("paragraph-column") }
    func testNegativeResidualWidth() throws { try compare("negative-residual-width") }
    func testSignedTabskipSpread() throws { try compare("signed-tabskip-spread") }
    func testStoredWrites() throws { try compare("stored-writes") }

    private func wideRow(_ preamble: String, _ cells: String) throws -> [String] {
        let source = #"""
        \documentclass{probe}\begin{document}
        \tabskip=0pt
        \setbox0=\vbox{\halign{\#(preamble)\cr
        \#(cells)\cr}}
        \typeout{WIDTH=\number\wd0}
        \end{document}
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                        fontProfile: .computerModern, engineProfile: .dvi).document.messages
    }

    func testUnspannedColumnCountIsIndependentOfSpanLimit() throws {
        let cells = Array(repeating: #"\kern1009sp\relax"#, count: 257).joined(separator: "&")
        let fixed = Array(repeating: "#", count: 257).joined(separator: "&")
        for preamble in ["&#", fixed] {
            XCTAssertEqual(try wideRow(preamble, cells), ["WIDTH=259313"])
        }
    }

    func testFullSpanCanStartAtTheSecondColumn() throws {
        let body = #"\kern1009sp\relax&\kern777777sp\relax"# + String(repeating: #"\span"#, count: 255)
        let fixed = Array(repeating: "#", count: 257).joined(separator: "&")
        for preamble in ["&#", fixed] {
            XCTAssertEqual(try wideRow(preamble, body), ["WIDTH=778786"])
        }
    }

    func testAnIndividualSpanStillStopsAt256Columns() throws {
        let body = #"\kern777777sp\relax"# + String(repeating: #"\span"#, count: 256)
        for preamble in ["&#", Array(repeating: "#", count: 257).joined(separator: "&")] {
            XCTAssertThrowsError(try wideRow(preamble, body)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Alignment span exceeds 256 columns")
            }
        }
    }

    func testWideAlignmentCountsSlotsAcrossRows() throws {
        let row = String(repeating: "&", count: 4095) + #"\kern1009sp"#
        let full = row + #"\cr "# + row
        XCTAssertEqual(try wideRow("&#", full), ["WIDTH=1009"])
        XCTAssertThrowsError(try wideRow("&#", full + #"\cr \kern1sp"#)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Alignment material limit exceeded")
        }
    }

    func testExtraTabAfterAFullWidePreambleKeepsItsLocation() throws {
        let fixed = Array(repeating: "#", count: 257).joined(separator: "&")
        let cells = String(repeating: "&", count: 257) + #"\kern1009sp"#
        XCTAssertThrowsError(try wideRow(fixed, cells)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Extra alignment tab in halign")
            XCTAssertTrue(String(describing: error).contains("main.tex:4:258:"))
        }
    }

    func testMalformedSpansRemainDiagnostic() throws {
        for (name, reason) in [("column-range", "Alignment column exceeds the TeX dimension range"),
                               ("span-range", "Alignment span exceeds the TeX dimension range"),
                               ("extra-span", "Extra alignment tab in halign"),
                               ("unclosed-group", "Unclosed group at end of alignment entry"),
                               ("assignment-prefix", "Invalid assignment prefix at end of alignment entry")] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input("negative/" + name), "probe.cls": ""])) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }

    func testCharacterDefinitionsStartSourceRangesWithoutBreakingLigatures() throws {
        let source = #"""
        \documentclass{probe}
        \pagestyle{empty}
        \begin{document}
        \chardef\pct=37 \chardef\iChar=105 \chardef\VChar=86
        \setbox0=\vbox{\halign{#\hfil&\hfil#\cr
        5\pct & 8\%\cr
        f\iChar & A\VChar\cr}}
        \noindent\box0
        \end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                         fontProfile: .computerModern)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text), ["5", "%", "8", "%", "fi", "A", "V"])
        XCTAssertEqual(runs.map { $0.source?.column }, [1, 2, 9, 10, 1, 11, 12])
        XCTAssertEqual(runs.first { $0.text == "fi" }?.texSlot, 12)
        let a = try XCTUnwrap(runs.first { $0.text == "A" })
        let v = try XCTUnwrap(runs.first { $0.text == "V" })
        XCTAssertEqual(v.xSP - a.xSP, 418_702)
    }
}
