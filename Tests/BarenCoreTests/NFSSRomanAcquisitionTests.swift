import Foundation
import XCTest
@testable import BarenCore

final class NFSSRomanAcquisitionTests: XCTestCase {
    private struct Observations: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nfss-roman-acquisition")
    }

    private func compile(_ name: String) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                      with: #"\documentclass{probe}"#),
            "probe.cls": initial
        ], fontProfile: .computerModern)
    }

    private func compare(_ name: String) throws -> PageDocument {
        let expected = try JSONDecoder().decode(Observations.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let row = try XCTUnwrap(expected.cases[name])
        XCTAssertEqual(row.exit, 0, name)
        let document = try compile(name)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-NFSS-ROMAN:") }, row.trace, name)
        XCTAssertEqual(document.pages.count, 1, name)
        return document
    }

    func testRomanAcquisitionMatchesTheFrozenOriginalTraces() throws {
        for name in ["01-cache-spelling.tex", "02-bold-gen-and-scale.tex", "03-global-acquisition.tex",
                     "04-aftergroup.tex", "05-redeclared-shape.tex", "06-nearest-size.tex",
                     "07-preamble-cache.tex", "08-boxed-roman.tex", "09-roman-text.tex", "10-discrete-ranges.tex", "11-generated-size-spelling.tex",
                     "12-deferred-series.tex", "13-multiple-series-requests.tex",
                     "14-series-cache-and-scope.tex", "15-series-program-observation.tex",
                     "16-series-register-identity.tex", "17-series-aftergroup.tex",
                     "18-normalfont-cancels-series.tex", "negative/series-adjustment.tex",
                     "negative/series-default-after-pending.tex", "negative/changed-page-loader.tex"] {
            _ = try compare(name)
        }
    }

    func testSharedRomanFacesRetainTheirHyphenPolicyAndStockRepresentation() throws {
        let document = try compare("09-roman-text.tex")
        let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertTrue(body.contains { $0.texFont == "cmr9" })
        XCTAssertTrue(body.contains { $0.texFont == "cmbx12" })
    }

    func testUnimplementedRomanAcquisitionStagesRemainExplicitBoundaries() throws {
        let cases = [
            ("changed-family-program", "A redefined NFSS declaration program during body acquisition is unsupported"),
            ("changed-shape-program", "A redefined NFSS declaration program during body acquisition is unsupported"),
            ("nonstandard-family-setup", "A nonstandard NFSS body family setup is unsupported"),
            ("substitution", "NFSS substitution or size functions during body acquisition are unsupported"),
            ("modified-gen-helper", "A redefined helper during NFSS body acquisition is unsupported: gen@sfcnt"),
            ("changed-request", "Changing the request inside an NFSS body loader is unsupported"),
            ("changed-series-program", "A changed deferred series program during NFSS body acquisition is unsupported"),
            ("changed-series-rule", "A redefined helper during NFSS body acquisition is unsupported: series@m@bx"),
            ("series-and-shape", "Series or shape adjustment with a changed NFSS loader is unsupported"),
            ("nonliteral-series", "A nonliteral deferred series request during NFSS body acquisition is unsupported"),
            ("changed-maybe-loader", "A redefined helper during NFSS body acquisition is unsupported: maybe@load@fontshape"),
            ("series-loader-globaldefs", "Nonzero globaldefs is unsupported for the modeled format command"),
            ("series-loader-afterassignment", "An altered deferred series acquisition continuation is unsupported"),
            ("series-continuation", "A redefined NFSS body acquisition continuation is unsupported"),
            ("series-request-afterassignment", "Pending afterassignment during deferred NFSS series request is unsupported")
        ]
        for (name, diagnostic) in cases {
            XCTAssertThrowsError(try compile("negative/" + name + ".tex"), name) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), "\(name): \($0)")
            }
        }
    }

    func testLiteralOptionalEqualsKeepsTheRomanHyphenAssignment() throws {
        let source = #"""
        \documentclass{baren}
        \DeclareFontFamily{OT1}{cmr}{\hyphenchar\font=45}
        \begin{document}\fontsize{9}{11}\selectfont
        \ifnum\hyphenchar\font=45\else\errmessage{Changed hyphenation}\fi
        \noindent X\end{document}
        """#
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                       fontProfile: .computerModern, engineProfile: .pdfTeX)
        let run = try XCTUnwrap(result.pages.first?.runs.first { $0.text == "X" })
        XCTAssertEqual(run.texFont, "cmr9")
        XCTAssertEqual(run.sizeSP, 9 * 65536)
    }

    func testExactRomanSizesNeedNoWarningCallback() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \let\@font@warning\@font@info
        \begin{document}\fontsize{12}{14}\selectfont X\end{document}
        """#
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(result.pages.first?.runs.first(where: { $0.text == "X" })?.sizeSP, 12 * 65536)
        let substitute = source.replacingOccurrences(of: "{12}", with: "{13}")
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": substitute],
                                               fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("@font@warning"), String(describing: $0))
        }
    }

    func testDeferredSeriesRejectsChangedNativeConditionalOperations() throws {
        for name in ["ifcsname", "iffalse"] {
            let source = #"""
            \documentclass{baren}\makeatletter\begin{document}
            \let\SavedLoader\try@load@fontshape
            \def\try@load@fontshape{\relax\SavedLoader}
            """# + "\\let\\" + name + #"\relax\fontseries{bx}\selectfont X\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                                  fontProfile: .computerModern), name) {
                XCTAssertTrue(String(describing: $0).contains(
                    "A redefined primitive during NFSS body acquisition is unsupported: " + name), "\($0)")
            }
        }
    }

    func testExplicitlyRestoredBodyCacheDoesNotRecoverNativeAcquisitionOwnership() throws {
        let source = #"""
        \documentclass{baren}\makeatletter\begin{document}
        \let\SavedLoader\try@load@fontshape
        \def\try@load@fontshape{\relax\SavedLoader}
        \fontsize{9}{11}\selectfont
        \expandafter\let\expandafter\SavedCache\csname OT1/cmr/m/n/9\endcsname
        \expandafter\let\csname OT1/cmr/m/n/9\endcsname\relax
        \expandafter\let\csname OT1/cmr/m/n/9\endcsname\SavedCache
        \selectfont X\end{document}
        """#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                              fontProfile: .computerModern)) { error in
            XCTAssertTrue(String(describing: error).contains(
                "A redefined NFSS body font cache is unsupported: OT1/cmr/m/n/9"), String(describing: error))
        }
    }
}
