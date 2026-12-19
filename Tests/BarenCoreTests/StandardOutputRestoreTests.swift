import Foundation
import XCTest
@testable import BarenCore

final class StandardOutputRestoreTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/standard-output-page")

    private func compile(_ name: String) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                 fontProfile: .computerModern)
    }

    private func expected(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
        let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return (root["cases"] as! [String: [String: Any]])[name + ".tex"]!
    }

    private func check(_ name: String, pages: Int) throws {
        let result = try compile(name)
        XCTAssertEqual(result.pages.count, pages)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-AR:") },
                       try expected(name)["trace"] as! [String])
    }

    func testIdleWrappingResetPrecedesLineNumberAndEquationResetsOnEmptyOverride() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        func run(_ packages: String, change: String = "") throws -> PageDocument {
            let source = #"""
            \documentclass{article}
            \usepackage{\#(packages)}\makeatletter
            \def\report#1{\typeout{WF:#1/\thepage/\the\c@WF@wrappedlines/\ifx\everypar\WF@@everypar same\else diff\fi}}
            \AddToHook{shipout/before}{\report{before}}
            \begin{document}
            \thispagestyle{empty}
            \#(change)
            \noindent A\newpage\noindent C\clearpage\report{end}
            \end{document}
            """#
            try source.write(to: root.appendingPathComponent("test.tex"), atomically: true, encoding: .utf8)
            return try Baren.compileProject(entry: "test.tex", root: root, maxPasses: 1,
                                             texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern,
                                             engineProfile: .dvi).document
        }
        for prefix in ["", "amsmath,", "lineno,", "amsmath,lineno,"] {
            let doc = try run(prefix + "wrapfig")
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WF:") }, [
                "WF:before/1/0/same", "WF:before/2/0/same", "WF:end/3/0/same"
            ])
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "C2"])
        }
        for packages in ["lineno,wrapfig", "wrapfig,lineno", "wrapfig,amsmath,lineno", "amsmath,wrapfig,lineno", "amsmath,lineno,wrapfig"] {
            let doc = try run(packages, change: #"\linenumbers"#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WF:") }, [
                "WF:before/1/0/same", "WF:before/2/0/same", "WF:end/3/0/same"
            ])
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A1", "C22"])
        }
        XCTAssertThrowsError(try run("wrapfig,lineno", change: #"\linenumbers\c@WF@wrappedlines=4\relax"#)) {
            XCTAssertTrue(String(describing: $0).contains("array paragraph reset"), "\($0)")
        }
        for changed in [#"\WF@everypar{X}"#, #"\let\@@setpar\relax"#, #"\let\@@parshape\relax"#,
                        #"\setbox\WF@box=\hbox{X}"#, #"\c@WF@wrappedlines=4\relax"#] {
            XCTAssertThrowsError(try run("amsmath,wrapfig", change: changed)) {
                XCTAssertTrue(String(describing: $0).contains("array paragraph reset"), "\(changed) \($0)")
            }
        }
    }

    func testCurrentArrayWrapperRunsOnceAndSavedAliasRestoresLocally() throws {
        try check("array-restore-03-array-restore-live-wrapper", pages: 3)
    }

    func testRobustSloppyRemainsSuppressedUnderOriginalProtection() throws {
        try check("array-restore-13-robust-sloppy", pages: 1)
    }

    func testAssignmentContinuationRunsAtItsActualResetAssignment() throws {
        try check("array-restore-14-assignment-callback", pages: 1)
        try check("array-restore-15-final-assignment-callback", pages: 1)
    }

    func testPersistentParagraphChangesCannotEscapeWithoutBuilderUpdates() throws {
        for name in ["array-restore-04-array-global-parindent", "array-restore-06-global-baseline-stretch"] {
            let diagnostic = try expected(name)["diagnostic"] as! String
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }

    func testChangedPackedGeometryFontsAndOutputMaterialRemainBoundaries() throws {
        for name in ["array-restore-05-local-headsep", "array-restore-07-font-default", "array-restore-08-reset-font",
                     "array-restore-09-delayed-write", "array-restore-10-added-box", "array-restore-11-folio-counter"] {
            let diagnostic = try expected(name)["diagnostic"] as! String
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }

    func testCurrentPageCounterMustMatchTheBuildersSingleGlobalIncrement() throws {
        for name in ["array-restore-16-counter-suppressed", "array-restore-17-counter-different-increment",
                     "array-restore-18-counter-repeated-increment", "array-restore-19-counter-local-increment",
                     "array-restore-20-counter-added-layout", "array-restore-21-counter-assignment-prefix"] {
            let diagnostic = try expected(name)["diagnostic"] as! String
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }

    func testBareEngineDoesNotInventALaTeXPageCounterCall() throws {
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \makeatletter
        \def\stepcounter#1{\errmessage{No LaTeX counter was enabled}}
        \hbox{X}
        \typeout{BAREN-AR:page-defined=\ifdefined\c@page T\else F\fi}
        """#])
        XCTAssertEqual(result.pages.count, 1)
        XCTAssertEqual(result.messages, ["BAREN-AR:page-defined=F"])
    }

    func testResetCannotRebindOmittedDrawingRegistersOrCommands() throws {
        for name in ["array-restore-25-headheight-alias", "array-restore-26-headheight-relax",
                     "array-restore-27-zero-skip-value", "array-restore-28-vfil-callback"] {
            let diagnostic = try expected(name)["diagnostic"] as! String
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }
}
