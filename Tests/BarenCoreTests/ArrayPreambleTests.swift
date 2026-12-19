import Foundation
import XCTest
@testable import BarenCore

final class ArrayPreambleTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/array-preamble")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compile(_ name: String, profile: BarenEngineProfile) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": input(name), "probe.cls": #"\arraycolsep5pt\tabcolsep6pt\arrayrulewidth.4pt\doublerulesep2pt"#], engineProfile: profile)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name + ".tex"])
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try compile(name, profile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-PREAM:") },
                           expected.trace, name)
        }
    }

    func testSimpleColumnsAndEmptyPreamble() throws { try compare("simple-columns") }
    func testRepeatedAndNestedColumnGroups() throws { try compare("repetition") }
    func testVerticalRulesAndRepeatedSeparators() throws { try compare("rules") }
    func testAtExpressionsAndEmptyInsertion() throws { try compare("at-expressions") }
    func testParagraphWidthTokensRemainDeferred() throws { try compare("paragraph-column") }
    func testMacroExpansionInColumnSpecifications() throws { try compare("expanded-preamble") }
    func testMathColumnHelpers() throws { try compare("math-columns") }
    func testProtectedInsertionTokensRemainProtected() throws { try compare("protected-insertion") }
    func testLocalStateAndSavedParserMeaning() throws { try compare("scope-and-alias") }
    func testCurrentColumnAndSeparationHelpers() throws { try compare("current-helpers") }
    func testAssignmentCallbackRunsBeforeColumnScanning() throws { try compare("assignment-callback") }
    func testCurrentErrorHandlerAndOriginalHelp() throws { try compare("error-callback") }

    func testNestedArrayDoesNotEndTheOuterAlignmentCellWhileCountingColumns() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Row positions in the reference DVI, including the following paragraph.
        for (inner, step, after) in [(#"\begin{cases}x& y\\c&d\end{cases}"#, 943_715, 1_229_032),
                                     (#"\begin{array}{ll}x&y\\c&d\end{array}"#, 786_432, 1_142_512)] {
            let source = #"""
            \documentclass{article}\usepackage{amsmath,array,xcolor,colortbl}\pagestyle{empty}
            \begin{document}
            \ExplSyntaxOn\def\g__tbl_table_cols_tl{7}\ExplSyntaxOff
            \noindent A.\par
            \begin{equation*}
            \begin{aligned}f(x)=\#(inner)\end{aligned}
            \end{equation*}
            \noindent B.\par
            \ExplSyntaxOn\typeout{COLUMNS=\g__tbl_table_cols_tl}\ExplSyntaxOff
            \end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                    texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: profile).document
                XCTAssertTrue(doc.messages.contains("COLUMNS=7"), inner)
                let cells = doc.pages.flatMap(\.runs).suffix(6)
                XCTAssertEqual(cells.map(\.text).joined(), "xycdB.", inner)
                let y = cells.map(\.ySP)
                guard y.count == 6 else { continue }
                XCTAssertEqual(y[2] - y[0], Int64(step), inner)
                XCTAssertEqual(y[4] - y[2], Int64(after), inner)
            }
        }
    }

    func testTableColumnCountSplitsOnlyAtTopLevelAlignmentTabs() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \makeatletter\ExplSyntaxOn
        \def\amp{&}
        {\def\@preamble{&a{b&c}&\amp&&}\tbl_count_table_cols:}
        \typeout{COLUMNS=\g__tbl_table_cols_tl}
        \ExplSyntaxOff\makeatother
        A\end{document}
        """#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.document.messages, ["COLUMNS=5"])
    }

    func testArrayProtectedLineBreakAfterAnEmptyFinalColumn() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Distances between the A and D baselines in the reference DVI.
        for (extra, distance) in [("", 786_432), ("[3pt]", 983_040), ("[-2pt]", 655_360)] {
            let source = #"""
            \documentclass{article}\usepackage{array}\pagestyle{empty}
            \begin{document}
            \noindent\begin{tabular}{lll}
            A & & \\\#(extra)
            D & E & F \\
            \end{tabular}\par
            \noindent X\par
            \end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                    texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: profile).document
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text).joined(), "ADEFX", extra)
                let a = try XCTUnwrap(runs.first { $0.text == "A" })
                let d = try XCTUnwrap(runs.first { $0.text == "D" })
                XCTAssertEqual(a.xSP, d.xSP, extra)
                XCTAssertEqual(d.ySP - a.ySP, Int64(distance), extra)
            }
        }
    }

    func testGeneratedPreambleExecutesThroughOrdinaryAlignment() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            let text = try compile("physical-text", profile: profile).document.pages.flatMap(\.runs).map(\.text).joined()
            XCTAssertEqual(text.filter { "ABCDEFGH".contains($0) }, "ABCDEFGH")
            let ruled = try compile("physical-rules", profile: profile).document
            XCTAssertEqual(ruled.pages.flatMap(\.runs).map(\.text).joined().filter { "ABCD".contains($0) }, "ABCD")
            XCTAssertEqual(ruled.pages.flatMap(\.rules).count, 6)
        }
    }

    func testInvalidSpecificationsAndOuterAlignmentRemainDiagnostic() throws {
        for (name, reason) in [
            ("outer-physical-text", #"Unsupported control sequence \halign"#),
            ("outer-physical-rules", #"Unsupported control sequence \halign"#),
            ("unknown-column", "Illegal character in array arg"),
            ("missing-at-expression", "Missing @-exp in array arg"),
            ("missing-paragraph-width", "Missing p-arg in array arg")
        ] {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try compile("negative/" + name, profile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
                }
            }
        }
    }
}
