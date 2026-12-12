import Foundation
import XCTest
@testable import BarenCore

final class IndexedPageOutputTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/indexed-page-output")

    private func compile(append: String = "", normal: String = "10") throws -> PageDocument {
        var cls = try String(contentsOf: fixtures.appendingPathComponent("indexed.cls"), encoding: .utf8)
        cls = cls.replacingOccurrences(of: #"\or{10}{12}"#, with: #"\or{"# + normal + "}{12}")
        let source = try String(contentsOf: fixtures.appendingPathComponent("main.tex"), encoding: .utf8)
        let setup = "\\makeatletter\n" + append + "\n\\makeatother\n"
        return try Baren.compile(entry: "main.tex", files: [
            "indexed.cls": cls,
            "main.tex": append.isEmpty ? source :
                #"\documentclass{indexed}\begin{document}"# + setup + #"\noindent X\end{document}"#
        ], fontProfile: .computerModern)
    }

    func testIndexedSelectionUsesTheNormalSlotForTheFolio() throws {
        for (normal, size) in [("10", Int64(655360)), (#"\@xiipt"#, 786432)] {
            let doc = try compile(normal: normal)
            let runs = doc.pages.flatMap(\.runs)
            let body = runs.filter { $0.role == "body" }
            let folios = runs.filter { $0.role == "footer" }
            XCTAssertEqual(body.map(\.text), ["A", "B", "C"])
            XCTAssertEqual(body.map(\.sizeSP), [size, 786432, size])
            XCTAssertEqual(folios.map(\.text), ["1", "2", "3"])
            XCTAssertEqual(folios.map(\.sizeSP), [size, size, size])
        }
    }

    func testChangedSizeSelectorsAndSpacingCallbacksAreRejected() throws {
        for changed in [
            #"\def\@xsetfontsize#1#2{\typeout{UNEXPECTED}}"#,
            #"\let\baseadjust\@adjustvertspacing\def\@adjustvertspacing{\baseadjust\typeout{CHANGED}}"#,
            #"\let\@xp\relax"#,
            #"\let\@nx\relax"#,
            #"\let\bigskipamount\smallskipamount"#,
            #"\let\jot\headheight"#,
            #"\chardef\tw@=3"#,
            #"\let\@xipt\relax"#,
            #"\def\@typesizes{\or{1}{2}}"#,
            #"\def\@typesizes{\or{5}{6}\or{6}{7}\or{7}{8}\or{8}{10}\or{9}{11}\or{10}{12}\or{\typeout{NO}}{14}\or{15}{16}\or{17}{18}\or{19}{20}\or{21}{22}}"#
        ] {
            XCTAssertThrowsError(try compile(append: changed), changed) { error in
                XCTAssertTrue(String(describing: error).contains("redefined normalsize"), "\(changed): \(error)")
            }
        }
    }
    private func resetDocument(edit: (String) -> String = { $0 }) throws -> PageDocument {
        let cls = try String(contentsOf: fixtures.appendingPathComponent("indexed.cls"), encoding: .utf8)
        let tex = try String(contentsOf: fixtures.appendingPathComponent("paragraph-reset.tex"), encoding: .utf8)
        return try Baren.compile(entry: "main.tex", files: ["indexed.cls": cls, "main.tex": edit(tex)],
                                 fontProfile: .computerModern)
    }

    func testLocalEquationResetExecutesDuringShipoutAndRestoresTheCaller() throws {
        let doc = try resetDocument()
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("RESET=") || $0.hasPrefix("BACK=") },
                       ["RESET=ga/Inside/9999", "BACK=GA/Outside/700"])
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.role == "footer" }.map(\.text), ["2"])
    }

    func testChangedLocalResetsCannotBypassTheRunningMaterialChecks() throws {
        for (original, replacement) in [
            (#"\let\tag\dft@tag"#, #"\global\let\tag\dft@tag"#),
            (#"\let\ifinalign@\iffalse"#, #"\let\ifingather@\iffalse"#),
            (#"\def\print@eqnum"#, #"\typeout{SIDE EFFECT}\def\print@eqnum"#),
            (#"\emergencystretch 3em\relax"#, #"\emergencystretch 3em\relax\typeout{MORE}"#)
        ] {
            XCTAssertThrowsError(try resetDocument { $0.replacingOccurrences(of: original, with: replacement) }) { error in
                let message = String(describing: error)
                XCTAssertTrue(message.contains("nonstandard running material") || message.contains("redefined sloppy"), message)
            }
        }
    }
    func testRunningFieldsCannotObserveAResetBeforeItRuns() throws {
        for foot in [#"\tag"#, #"\ifinalign@ A\else a\fi"#, #"\the\tolerance"#, #"\indirect"#] {
            XCTAssertThrowsError(try resetDocument {
                $0.replacingOccurrences(of: #"\thispagestyle{empty}"#,
                    with: #"\def\indirect{\tag}\def\@oddfoot{\hfil "# + foot + #"\hfil}"#)
            }) { error in
                XCTAssertTrue(String(describing: error).contains("nonstandard running material"), "\(foot): \(error)")
            }
        }
        XCTAssertThrowsError(try compile(append: #"\def\@setfontsize#1#2#3{\typeout{X}}"#))
    }
    func testPlacementCountsReachCaptionsAndExpireWithTheFloat() throws {
        let cls = try String(contentsOf: fixtures.appendingPathComponent("indexed.cls"), encoding: .utf8)
        let tex = try String(contentsOf: fixtures.appendingPathComponent("placement.tex"), encoding: .utf8)
        func compile(_ input: String) throws -> PageDocument {
            try Baren.compile(entry: "main.tex", files: ["indexed.cls": cls, "main.tex": input],
                              fontProfile: .computerModern)
        }
        let doc = try compile(tex)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SLOT=") || $0.hasPrefix("AFTER=") },
                       ["SLOT=51/32/51", "AFTER=91/92", "SLOT=79/64/79", "AFTER=91/92"])
        let runs = doc.pages.flatMap(\.runs)
        func baseline(_ text: String) throws -> Int64 {
            try XCTUnwrap(runs.first(where: { $0.text == text })).ySP
        }
        XCTAssertEqual(try baseline("F") - baseline("B"), 24 * 65536)
        XCTAssertEqual(try baseline("T") - baseline("C"), 12 * 65536)

        let alias = tex.replacingOccurrences(of: #"\begin{figure}"#, with: #"\let\@tempcnta\@tempcntb\begin{figure}"#)
        XCTAssertThrowsError(try compile(alias)) { error in
            XCTAssertTrue(String(describing: error).contains("placement count assignment"), String(describing: error))
        }
    }
    func testDirectPageRegistersEnableTheSameParagraphBreakerAsOneColumn() throws {
        let cls = try String(contentsOf: fixtures.appendingPathComponent("indexed.cls"), encoding: .utf8)
        let tex = #"""
        \documentclass{indexed}
        \textwidth=112pt
        \begin{document}
        \noindent The ferry is back in the bay. A boat came in from the west.
        \end{document}
        """#
        func body(_ setup: String) throws -> [GlyphRun] {
            let doc = try Baren.compile(entry: "main.tex", files: ["indexed.cls": setup, "main.tex": tex],
                                        fontProfile: .computerModern)
            XCTAssertEqual(doc.pages.count, 1)
            return doc.pages.flatMap(\.runs).filter { $0.role == "body" }
        }
        let direct = try body(cls.replacingOccurrences(of: #"\onecolumn"#, with: ""))
        let explicit = try body(cls)
        XCTAssertEqual(direct.map(\.text), explicit.map(\.text))
        XCTAssertEqual(direct.map(\.xSP), explicit.map(\.xSP))
        XCTAssertEqual(direct.map(\.ySP), explicit.map(\.ySP))
        XCTAssertEqual(direct.first(where: { $0.text == "f" })?.xSP, 10_258_786)
        XCTAssertEqual(direct.first(where: { $0.text == "A" })?.xSP, 10_230_812)
        XCTAssertEqual(direct.first(where: { $0.text == "A" })?.ySP, 9_651_487)
    }
}
