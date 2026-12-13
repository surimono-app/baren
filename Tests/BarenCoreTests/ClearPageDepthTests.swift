import Foundation
import XCTest
@testable import BarenCore

final class ClearPageDepthTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clearpage-depth")
    }
    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
    }
    private func compile(_ original: String) throws -> PageDocument {
        let source = original.replacingOccurrences(of: #"\\documentclass(?:\[[^\]]*\])?\{article\}"#,
            with: NSRegularExpression.escapedTemplate(for: #"\documentclass{probe}"#), options: .regularExpression)
        let size = original.contains("[11pt]") ? "10.95" : original.contains("[12pt]") ? "12" : "10"
        let baseline = original.contains("[11pt]") ? "13.6" : original.contains("[12pt]") ? "14.5" : "12"
        let initial = #"""
        \def\normalsize{\fontsize{SIZEpt}{BASELINEpt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#.replacingOccurrences(of: "SIZE", with: size).replacingOccurrences(of: "BASELINE", with: baseline)
        let duplex = original.contains("[twoside]") ? #"\let\if@twoside\iftrue"# : ""
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": duplex + initial],
                                 fontProfile: .computerModern)
    }
    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0)
        XCTAssertEqual(try compile(source(name)).messages.filter { $0.hasPrefix("CLEARDEPTH:") }, expected.trace, name)
    }
    func testAnEjectedPageDoesNotResetTheOuterVerticalNest() throws {
        // Traced before and after unboxing B on the new page. The distance
        // from B to Z also distinguishes baselineskip, lineskip and no glue.
        let cases: [(String, Int, Int64)] = [
            (#"\noindent X\par"#, 0, 786_432),
            (#"\noindent Ag\par"#, 127_431, 659_001),
            (#"\hbox{\vrule height3pt depth9pt width4pt}"#, 589_824, 513_364),
            (#"\hbox{\vrule height3pt depth0pt width1pt}"#, 0, 786_432),
            (#"\noindent X\par\prevdepth=-3pt"#, -196_608, 983_040),
            (#"\noindent X\par\prevdepth=-1000pt"#, -65_536_000, 447_828),
            (#"\noindent X\par\prevdepth=2pt"#, 131_072, 655_360)
        ]
        for command in [#"\newpage"#, #"\penalty-10000 "#, #"\clearpage"#] {
            for (material, before, distance) in cases {
                let source = #"""
                \documentclass{article}\pagestyle{empty}
                \def\depth#1{\dimen252=\prevdepth\typeout{CLEARDEPTH:#1=\number\dimen252}}
                \begin{document}\setbox3=\vbox{\hbox{B}}
                \#(material)\depth{before}\#(command)\depth{break}\unvbox3\depth{after}Z\par
                \end{document}
                """#
                let doc = try compile(source)
                let after = command == #"\clearpage"# ? 0 : before
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("CLEARDEPTH:") },
                    ["CLEARDEPTH:before=\(before)", "CLEARDEPTH:break=\(after)", "CLEARDEPTH:after=\(after)"], source)
                XCTAssertEqual(doc.pages.count, 2, source)
                let last = try XCTUnwrap(doc.pages.last)
                let b = try XCTUnwrap(last.runs.first { $0.text == "B" })
                let z = try XCTUnwrap(last.runs.first { $0.text == "Z" })
                XCTAssertEqual(z.ySP - b.ySP, command == #"\clearpage"# ? 786_432 : distance, source)
            }
        }
    }

    func test01FormatEntryAndArticle10pt() throws { try compare("01-format-entry-and-article-10pt.tex") }
    func test02Article11pt() throws { try compare("02-article-11pt.tex") }
    func test03Article12pt() throws { try compare("03-article-12pt.tex") }
    func test04SuppressedClassOnecolumn() throws { try compare("04-suppressed-class-onecolumn.tex") }
    func test05ExplicitBeforeDocument() throws { try compare("05-explicit-before-document.tex") }
    func test06BeginDocumentHookAssignment() throws { try compare("06-begin-document-hook-assignment.tex") }
    func test07NewpageClearpageAndColumnCommands() throws { try compare("07-newpage-clearpage-and-column-commands.tex") }
    func test08ClearpagePersistsAcrossGroup() throws { try compare("08-clearpage-persists-across-group.tex") }
    func test09ClearpageAfterParagraph() throws { try compare("09-clearpage-after-paragraph.tex") }
    func test10CleardoublepageTwoSided() throws { try compare("10-cleardoublepage-two-sided.tex") }
    func test11SavedClearpageAlias() throws { try compare("11-saved-clearpage-alias.tex") }
    func test15SavedNewpageMeaningRestored() throws { try compare("15-saved-newpage-meaning-restored.tex") }

    func test17RestoredOutputBeforeClearpage() throws { try compare("17-restored-output-before-clearpage.tex") }
    func test18CustomOutputEmptyNewpage() throws { try compare("18-custom-output-empty-newpage.tex") }

    func testCustomOutputAtClearingEmptyBoxRunsTheCallback() throws {
        for name in ["16-custom-output-empty-clearpage.tex", "19-custom-output-column-clearpage.tex",
                     "20-custom-output-double-clearpage.tex", "21-custom-output-two-sided-clearpage.tex"] {
            try compare(name)
        }
    }

    func testNoClassAndNewInternalListKeepIgnoredPreviousDepth() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": #"\dimen252=\prevdepth\typeout{CLEARDEPTH:bare=\number\dimen252}"#])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("CLEARDEPTH:") }, ["CLEARDEPTH:bare=-65536000"])
        let document = try compile(#"\documentclass{article}\setbox0=\vbox{\dimen252=\prevdepth\typeout{CLEARDEPTH:inner=\number\dimen252}}\begin{document}X\end{document}"#)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("CLEARDEPTH:") }, ["CLEARDEPTH:inner=-65536000"])
    }

    func testChangedNestedHelpersRetainExplicitBoundary() throws {
        for name in ["12-current-clearpage-before-column-switch.tex", "13-current-newpage-before-column-switch.tex",
                     "14-current-clearpage-before-double-page.tex"] {
            XCTAssertThrowsError(try compile(source(name))) { error in
                XCTAssertTrue(String(describing: error).contains("inside native column or double-page switching is unsupported"),
                              String(describing: error))
            }
        }
    }
}
