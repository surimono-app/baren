import XCTest
@testable import BarenCore

final class AlignmentCallbackTests: XCTestCase {
    private func compileFixture(_ name: String) throws -> CompilationOutput {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try ArticleFixture.compactSource(at: tests.appendingPathComponent("Fixtures/noalign-callbacks/\(name).tex"))
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    func testAfterAssignmentRunsBeforeInterrowMaterialAndRetainsGlobalChanges() throws {
        let result = try compileFixture("afterassignment")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-AFTER:7", "BAREN-AFTER:5", "BAREN-OUTER:5"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABCDEF")
    }

    func testNestedAfterGroupObservesRestoredLocalState() throws {
        let result = try compileFixture("aftergroup")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-GROUP:8", "BAREN-INNER:8", "BAREN-GROUP:4", "BAREN-OUTER:4"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABCDEF")
    }

    private let probe = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#

    func testNoalignRetainsPrimitiveIdentityInExpandedRowPrograms() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \typeout{NA:\ifdefined\noalign Y\else N\fi/\ifcsname noalign\endcsname Y\else N\fi}
        \let\saved\noalign
        \edef\stored{\noalign{\noexpand\typeout{NA:stored}\noexpand\kern2pt}}
        \xdef\rowcommand{\let\noalign\relax\noexpand\typeout{NA:row}}
        \typeout{NA:\ifx\saved\noalign Y\else N\fi/\meaning\saved}
        {\rowcommand\typeout{NA:local=\ifx\saved\noalign Y\else N\fi}}
        \typeout{NA:restored=\ifx\saved\noalign Y\else N\fi}
        $$\halign{#\hfil&\hfil#\cr a&b\cr\stored\saved{\typeout{NA:saved}\kern1pt} c&d\cr}$$
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": probe],
                fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("NA:") },
                           ["NA:Y/Y", #"NA:Y/\noalign"#, "NA:row", "NA:local=N", "NA:restored=Y", "NA:stored", "NA:saved"])
            XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "abcd")
        }
    }

    func testDefinedNoalignStillCannotRunOutsideRowBoundaries() throws {
        for body in [#"\noalign{\kern2pt}A"#, #"\vbox{\halign{#&#\cr a&\noalign{}b\cr}}"#] {
            let source = #"\documentclass{probe}\begin{document}\#(body)\end{document}"#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": probe],
                                                               fontProfile: .computerModern, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(#"Misplaced \noalign"#), "\(body) \($0)")
                }
            }
        }
    }

    func testPrimitiveAlignmentUsesTheSameCallbackOrder() throws {
        let result = try compileFixture("primitive")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-ASSIGNED:5", "BAREN-GROUPED:5", "BAREN-OUTER:2"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "abcd")
    }
}
