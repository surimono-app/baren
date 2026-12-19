import Foundation
import XCTest
@testable import BarenCore

final class PlainFootnoteSeriesTests: XCTestCase {
    override func setUpWithError() throws {
        let root = try ReferenceTeX.current.distribution()
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("tex/latex/ncctools/manyfoot.sty").path)
        else { throw XCTSkip("Tests use an external manyfoot installation") }
    }

    private func compile(_ body: String, columns: String = "", observer: Bool = false,
                         extra: String = "") throws -> PageDocument {
        let texmf = try ReferenceTeX.current.distribution()
        var files: [String: String] = [:], origins: [String: String] = [:]
        let packages = ["base/article.cls", "base/size10.clo", "ncctools/nccfoots.sty", "ncctools/manyfoot.sty"]
            + (observer ? ["fancyhdr/fancyhdr.sty"] : [])
        for path in packages {
            let url = texmf.appendingPathComponent("tex/latex/" + path)
            guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Missing " + path) }
            files[url.lastPathComponent] = try String(contentsOf: url, encoding: .utf8)
            origins[url.lastPathComponent] = "texmf-dist/tex/latex/" + path
        }
        files["main.tex"] = #"""
        \documentclass\#(columns){article}
        \usepackage{manyfoot}
        \#(observer ? #"\usepackage{fancyhdr}"# : "")
        \makeatletter
        \def\stripefootnoterule{\kern-3\p@\hrule\@width\columnwidth\kern 2.6\p@}
        \SelectFootnoteRule[2]{stripe}\DeclareNewFootnote{credit}
        \SelectFootnoteRule[2]{stripe}\DeclareNewFootnote{notice}
        \pagestyle{empty}
        \#(extra)
        \begin{document}
        \#(body)
        \end{document}
        """#
        return try Baren.compileProject(entry: "main.tex", files: files, byteFiles: [:],
            origins: origins, distributionFiles: origins.keys.sorted(), maxPasses: 1,
            fontProfile: .computerModern, engineProfile: .dvi).document
    }

    func testEmptySeriesClearWithoutAnExtraPage() throws {
        for observer in [false, true] {
            let doc = try compile(#"\clearpage\noindent A\par\clearpage\clearpage\noindent B"#, observer: observer)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
            XCTAssertTrue(doc.pages.allSatisfy { $0.rules.isEmpty })
        }
    }

    func testColumnSwitchAndPrimaryFootnotesReachTheSavedKernel() throws {
        let simple = try compile(#"\noindent A\par\newpage\noindent B\par"#, columns: "[twocolumn]")
        XCTAssertEqual(simple.pages.map { $0.runs.map(\.text).joined() }, ["AB"])
        let observed = try compile(#"""
        \twocolumn[\hbox{T}]
        \insert\footins{\hbox{F}}\noindent A\strut\par
        """#, observer: true)
        XCTAssertEqual(observed.pages.map { $0.runs.map(\.text).joined() }, ["TAF"])
        // LaTeX article 10pt with the same two declared series.
        XCTAssertEqual(observed.pages[0].runs.map(\.ySP), [8_657_523, 9_312_883, 44_250_874])
        XCTAssertEqual(observed.pages[0].rules.count, 1)
    }

    func testSeriesWidthFollowsBothColumnSwitches() throws {
        let doc = try compile(#"""
        \def\showwidth{\typeout{WIDTH:\number\MFL@columnwidth}}
        \showwidth\twocolumn[\hbox{T}]\showwidth\noindent B\par
        \onecolumn\showwidth\noindent C\par
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WIDTH:") },
                       ["WIDTH:22609920", "WIDTH:10977280", "WIDTH:22609920"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["TB", "C"])
    }

    func testLocalSeriesWidthFollowsTheLiveRegister() throws {
        let doc = try compile(#"""
        \let\MFL@columnwidth\anotherwidth
        \def\showwidth{\typeout{WIDTH:\number\anotherwidth}}
        \clearpage\showwidth\begingroup\twocolumn\showwidth\endgroup
        \showwidth\noindent A\par\clearpage\showwidth
        """#, extra: #"\newdimen\anotherwidth"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WIDTH:") },
                       ["WIDTH:0", "WIDTH:10977280", "WIDTH:0", "WIDTH:0"])
    }

    func testHeadingSeesTheOldSeriesWidthEvenWithRestoredClearPage() throws {
        for restore in ["", #"\let\@doclearpage\MFL@doclearpage"#] {
            let doc = try compile(restore + #"""
            \def\showwidth{\typeout{WIDTH:\number\MFL@columnwidth}}
            \twocolumn[\showwidth\hbox{T}]\showwidth\noindent X\par
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WIDTH:") }, ["WIDTH:22609920", "WIDTH:10977280"])
        }
    }

    private let mixedNotes = #"""
    \def\A#1#2{\insert#1{\hbox{#2\write16{NOTE:#2-\thepage}}}}
    \def\mix{\A\footinsnotice{A}\A\footinscredit{B}\A\footins{C}\A\footinsnotice{D}\A\footinscredit{E}}
    """#

    func testLiveSeriesOwnEachRegisterAndItsDeferredWrites() throws {
        let doc = try compile(#"\mix\noindent A\strut\par"#, observer: true, extra: mixedNotes)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(page.runs.map(\.text).joined(), "ACBEAD")
        // The DVI positions include natural inter-series glue, even when
        // the page itself is stretched to a target height.
        XCTAssertEqual(page.runs.map(\.ySP),
                       [8_865_055, 41_280_184, 42_317_836, 42_765_664, 43_803_316, 44_251_144])
        XCTAssertEqual(page.rules.count, 3)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NOTE:") }, ["C", "B", "E", "A", "D"].map { "NOTE:\($0)-1" })
    }

    func testSeriesSkipIsLocalAndSelectedInDeclarationOrder() throws {
        let doc = try compile(#"""
        \@tempskipa=1pt
        \skip\footinsnotice=7pt\skip\footinscredit=13pt\mix\noindent A\strut\par
        \clearpage\typeout{SCRATCH:\the\@tempskipa}
        \noindent B\par
        """#, extra: mixedNotes)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.pages.first?.runs.map(\.ySP),
                       [8_865_055, 41_149_126, 42_448_922, 42_896_750, 43_803_330, 44_251_158])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SCRATCH:") }, ["SCRATCH:1.0pt"])
        XCTAssertEqual(doc.pages.last?.runs.map(\.text).joined(), "B")
    }

    func testClearWithOnlyASecondaryInsertionShipsItsOwnWrite() throws {
        for (text, expected, baseline) in [("", "B", Int64(44_254_495)), (#"\noindent A\par"#, "AB", 44_250_826)] {
            let doc = try compile(#"\A\footinscredit{B}"# + text + #"\clearpage"#,
                                  observer: true, extra: mixedNotes)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [expected])
            XCTAssertEqual(doc.pages.first?.runs.last?.ySP, baseline)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NOTE:") }, ["NOTE:B-1"])
        }
    }

    func testBreakBeforeASecondaryInsertionRetainsItsOwnSkipAndWrite() throws {
        // LaTeX: 22 lines, 20 lines and the held note, then five lines.
        let line = #"\noindent X\strut\par"#
        let body = #"\skip\footinscredit=300pt"# + String(repeating: line, count: 23)
            + #"\A\footinscredit{B}"# + String(repeating: line, count: 24)
        let doc = try compile(body, observer: true, extra: mixedNotes)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() },
                       [String(repeating: "X", count: 22), String(repeating: "X", count: 20) + "B", "XXXXX"])
        XCTAssertEqual(doc.pages.map { $0.rules.count }, [0, 1, 0])
        XCTAssertEqual(doc.pages.map { $0.runs.last?.ySP }, [25_380_127, 25_080_847, 12_010_783])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NOTE:") }, ["NOTE:B-2"])
    }

    func testLiveBuilderCannotLoseAPreviouslyAdmittedSeries() throws {
        for mutation in [#"\let\@makecol\MFL@makecol"#, #"\def\MFL@list{}"#,
                         #"\let\@tempskipa\@tempskipb"#, #"\def\MFL@makecol{\typeout{LOST}}"#] {
            let note = #"\insert\footinscredit{\hbox{C}}"#
            XCTAssertThrowsError(try compile(note + mutation + #"\noindent A\par"#)) { error in
                let problem = String(describing: error)
                let expected = mutation.hasPrefix(#"\let\@makecol"#)
                    ? "Supplementary insertions require the live column builder"
                    : "Missing live builder or scratch skip for supplementary insertions"
                XCTAssertTrue(problem.contains(expected), "\(mutation) \(problem)")
            }
        }
    }

    func testUnknownInsertionIsNeverDiscarded() throws {
        XCTAssertThrowsError(try compile(#"\insert\unused{\hbox{LOST}}\noindent A\par"#,
                                         columns: "[twocolumn]", extra: #"\newinsert\unused"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported insertion class"), "\($0)")
        }
    }

    func testColumnDelegatesCannotSkipExtraActions() throws {
        for (observer, mutation) in [
            (false, #"\def\MFL@makecol{\typeout{LOST}}"#),
            (true, #"\def\latex@makecol{\MFL@joinnotes\MFL@makecol\typeout{LOST}}"#),
            (true, #"\def\MFL@makecol{\typeout{LOST}}"#),
            (true, #"\def\f@nch@footnotefalse{\typeout{LOST}}"#)
        ] {
            XCTAssertThrowsError(try compile(mutation + #"\noindent X\par"#,
                                              columns: "[twocolumn]", observer: observer)) {
                XCTAssertTrue(String(describing: $0).contains("redefined @makecol"), "\(mutation) \($0)")
            }
        }
    }

    func testModifiedOrNonemptySeriesCannotBeBypassedByClearPage() throws {
        for change in [
            #"\def\MFL@doclearpage{\typeout{LOST}}"#,
            #"\def\MFL@joinnotes#1{\typeout{LOST}#1}"#,
            #"\def\MFL@list{\@elt{plain}\footinscredit\@elt{plain}\footinscredit}"#,
            #"\def\MFL@joinrule#1#2#3#4#5{\typeout{LOST}}"#,
            #"\def\MFL@joinedtrue{\typeout{LOST}}"#,
            #"\let\MFL@ifmcol\iftrue"#,
            // LaTeX stops with "Extra \or" in \@floatplacement at end of document.
            #"\let\MFL@ifmcol\or"#,
            #"\def\MFL@ifmcol#1#2{#1\typeout{LOST}}"#,
            #"\def\MFL@floathook{\typeout{LOST}}"#,
            #"\def\MFL@columnwidth{\typeout{LOST}\@tempdima}"#,
            #"\g@addto@macro\@floatplacement{\typeout{LOST}}"#,
            #"\let\stripefootnoterule\iftrue"#,
            #"\let\MFL@skip\fi"#,
            #"\expandafter\def\csname MFL@join\number\footinsnotice\endcsname{\typeout{LOST}}"#,
            #"\setbox\footinscredit=\vbox{\hbox{LOST}}"#
        ] {
            XCTAssertThrowsError(try compile(change + #"\clearpage\noindent A"#)) {
                XCTAssertTrue(String(describing: $0).contains("redefined @doclearpage"), "\(change) \($0)")
            }
        }
    }
}
