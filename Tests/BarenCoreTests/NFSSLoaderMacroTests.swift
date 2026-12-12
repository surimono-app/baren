import Foundation
import XCTest
@testable import BarenCore

final class NFSSLoaderMacroTests: XCTestCase {
    private struct Observations: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nfss-loader-macro")
    }

    private func compileSource(_ source: String) throws -> PageDocument {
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

    private func compile(_ name: String) throws -> PageDocument {
        try compileSource(String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8))
    }

    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Observations.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let row = try XCTUnwrap(expected.cases[name])
        XCTAssertEqual(row.exit, 0, name)
        let document = try compile(name)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-NFSS-LOADER:") }, row.trace, name)
        XCTAssertEqual(document.pages.count, 1, name)
        XCTAssertEqual(document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined(), "X", name)
    }

    func testSingleExpansionCanPrependAnActionBeforeTheSavedLoader() throws {
        try compare("01-prepend.tex")
    }

    func testSingleExpansionCanAppendAnActionAfterTheFileHasLoaded() throws {
        try compare("02-append.tex")
    }

    func testSavedAliasKeepsTheLoaderAfterPublicReplacement() throws {
        try compare("03-saved-alias.tex")
    }

    func testNestedWrapperRunsItsCurrentPrefixAndSuffix() throws {
        try compare("04-nested-wrapper.tex")
    }

    func testCallerGroupRestoresLocalsAndRunsAftergroupInOrder() throws {
        try compare("05-scope-and-aftergroup.tex")
    }

    func testPrefixCanChangeTheExplicitFamilyRequestWithoutRewritingSizeSpelling() throws {
        try compare("06-prefix-changes-request.tex")
    }

    func testRepeatedPublicCallsUseTheFamilyCacheUntilExplicitlyReset() throws {
        try compare("07-repeat-and-reset.tex")
    }

    func testAcquiredPageSelectorBypassesTheChangedPublicLoader() throws {
        try compare("negative/modified-page-loader.tex")
    }

    func testPageCacheHitPublishesTheNormalSelectorWithoutRunningTheLoaderAgain() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \newcount\calls
        \let\savedloader\try@load@fontshape
        \begin{document}
        \def\try@load@fontshape{\global\advance\calls1\relax\savedloader}
        \noindent A\par\clearpage
        \typeout{MARK:\the\calls/\meaning\font@name}
        \fontsize{9}{11}\selectfont\noindent B\par\clearpage
        \typeout{MARK:\the\calls/\meaning\font@name}
        \end{document}
        """#
        let document = try compileSource(source)
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("MARK:") },
                       [#"MARK:0/macro:->\OT1/cmr/m/n/10 "#, #"MARK:1/macro:->\OT1/cmr/m/n/10 "#])
    }

    func testChangedPageLoaderRequiresExactOwnedSelectors() throws {
        for change in [
            #"\def\f@size{10.00}"#,
            #"\expandafter\let\csname OT1/cmr/m/n/10\endcsname\relax"#,
            #"\expandafter\let\expandafter\saved\csname OT1/cmr/m/n/10\endcsname\expandafter\let\csname OT1/cmr/m/n/10\endcsname\saved"#,
            #"\fontsize{9}{11}\selectfont\expandafter\let\csname OT1/cmr/m/n/10\endcsname\relax"#,
        ] {
            let source = #"""
            \documentclass{article}\makeatletter
            \begin{document}
            \let\savedloader\try@load@fontshape
            \def\try@load@fontshape{\relax\savedloader}
            \#(change)\noindent A\clearpage
            \end{document}
            """#
            XCTAssertThrowsError(try compileSource(source), change) {
                XCTAssertTrue(String(describing: $0).contains(
                    "A redefined try@load@fontshape during standard page output is unsupported"), "\(change) \($0)")
            }
        }
    }

    func testThePrivateNativeAliasCannotBypassTheStandardOutputGuard() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \let\baren@fontshapeloader\relax
        \begin{document}X\end{document}
        """#
        XCTAssertThrowsError(try compileSource(source)) {
            XCTAssertTrue(String(describing: $0).contains(
                "A redefined baren@fontshapeloader during standard page output is unsupported"), "\($0)")
        }
    }

    func testSavedLoaderRetainsTheExistingGlobaldefsBoundary() throws {
        for value in [-1, 1] {
            let source = #"""
            \makeatletter\let\SavedFontLoader\try@load@fontshape
            \let\try@load@fontshape\relax
            """# + "\\globaldefs=\(value)\\relax\\SavedFontLoader"
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source]), "\(value)") {
                XCTAssertTrue(String(describing: $0).contains(
                    "Nonzero globaldefs is unsupported for the modeled format command \\try@load@fontshape"), "\($0)")
            }
        }
    }
}
