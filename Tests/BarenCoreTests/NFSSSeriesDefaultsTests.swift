import Foundation
import XCTest
@testable import BarenCore

final class NFSSSeriesDefaultsTests: XCTestCase {
    private struct Observations: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nfss-series-defaults")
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

    func testBodyDeclarationsMatchFrozenDefaultHookAndAcquisitionTraces() throws {
        let expected = try JSONDecoder().decode(Observations.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for name in expected.cases.keys.sorted() where !name.hasPrefix("negative/") || ["negative/outside-typewriter-hook.tex", "negative/helper-request-change.tex"].contains(name) {
            let row = try XCTUnwrap(expected.cases[name])
            XCTAssertEqual(row.exit, 0, name)
            let document = try compile(name)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-NFSS-DEFAULT:") }, row.trace, name)
            XCTAssertEqual(document.pages.count, 1, name)
        }
    }

    func testUnsupportedDefaultsAndCallbacksRemainExplicit() throws {
        let cases = [
            ("outside-unchanged-loader-hook", "Series declaration hooks outside bounded roman body acquisition are unsupported"),
            ("outside-next-hook", "Series declaration hooks outside bounded roman body acquisition are unsupported"),
            ("outside-preamble-hook", "Series declaration hooks outside bounded roman body acquisition are unsupported"),
            ("outside-default-update", "A redefined helper during NFSS body acquisition is unsupported"),
            ("outside-helper-change", "A redefined helper during NFSS body acquisition is unsupported"),
            ("nonliteral-default", "A nonliteral NFSS series default during body acquisition is unsupported"),
            ("unsupported-bold-default", "An altered deferred series merge continuation is unsupported"),
            ("unsupported-shape", "Series or shape adjustment with a changed NFSS loader is unsupported"),
            ("default-afterassignment", "Pending afterassignment during NFSS series declaration is unsupported"),
            ("nonzero-globaldefs", "Nonzero globaldefs is unsupported for the modeled format command"),
            ("nonliteral-other-control", "A nonliteral deferred series request during NFSS body acquisition is unsupported")
        ]
        for (name, diagnostic) in cases {
            XCTAssertThrowsError(try compile("negative/" + name + ".tex"), name) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), "\(name): \($0)")
            }
        }
    }

    func testObservableHooksDoNotDisappearOutsideTheFiniteBodyAdapter() throws {
        let inputs = [
            #"\documentclass{baren}\begin{document}\AddToHook{bfseries}{\message{MUST-RUN}}\bfseries X\end{document}"#,
            #"\documentclass{baren}\AddToHook{bfseries}{\message{MUST-RUN}}\bfseries\begin{document}X\end{document}"#,
            #"\documentclass{baren}\begin{document}\AddToHookNext{mdseries}{\message{MUST-RUN}}\mdseries X\end{document}"#
        ]
        for source in inputs {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                                  fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains(
                    "Series declaration hooks outside bounded roman body acquisition are unsupported"), "\($0)")
            }
        }
    }

    func testUnchangedLoaderDoesNotSilentlyIgnoreChangedDefaultsOrHelpers() throws {
        for change in [#"\def\bfdefault{m}"#, #"\def\bfseries@rm{m}"#,
                       #"\def\expand@font@defaults{\message{MUST-RUN}}"#] {
            let source = #"\documentclass{baren}\makeatletter\begin{document}"# + change +
                #"\bfseries X\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                                  fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains(
                    "A redefined helper during NFSS body acquisition is unsupported"), "\($0)")
            }
        }
    }

    func testFormatDefaultsRetainLongMacroMeaningsAndDeclaredHooks() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \long\def\ExpectedBold{b\@empty}\long\def\ExpectedMedium{m\@empty}
        \ifx\bfdefault\ExpectedBold\else\errmessage{bold meaning changed}\fi
        \ifx\mddefault\ExpectedMedium\else\errmessage{medium meaning changed}\fi
        \ifx\bfdefault\bfdefault@previous\else\errmessage{previous bold changed}\fi
        \begin{document}X\end{document}
        """#
        _ = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        for hook in ["expand@font@defaults", "bfseries", "bfseries/defaults", "mdseries", "mdseries/defaults"] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                "\\documentclass{baren}\\NewHook{" + hook + "}\\begin{document}X\\end{document}"],
                fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains("already been declared"), "\($0)")
            }
        }
    }
}
