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

    func testPlainOverrideUsesTheKernelFolioWithAnEquationReset() throws {
        let doc = try resetDocument {
            $0.replacingOccurrences(of: #"\thispagestyle{empty}"#, with: #"\thispagestyle{plain}"#)
        }
        XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.role == "footer" }.map(\.text), ["1", "2"])
        XCTAssertThrowsError(try resetDocument {
            $0.replacingOccurrences(of: #"\thispagestyle{empty}"#,
                with: #"\thispagestyle{plain}\def\ps@plain{\def\@oddfoot{\tag}}"#)
        }) { error in
            XCTAssertTrue(String(describing: error).contains("nonstandard running material"), String(describing: error))
        }
    }

    func testRunningFieldsCannotObserveAResetBeforeItRuns() throws {
        for foot in [#"\tag"#, #"\ifinalign@ A\else a\fi"#, #"\the\tolerance"#, #"\indirect"#, #"\unknownBeforeReset"#] {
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

    private func onePageStyle(edit: (String) -> String = { $0 }) throws -> PageDocument {
        let cls = try String(contentsOf: fixtures.appendingPathComponent("indexed.cls"), encoding: .utf8)
        let tex = try String(contentsOf: fixtures.appendingPathComponent("one-page.tex"), encoding: .utf8)
        return try Baren.compile(entry: "main.tex", files: ["indexed.cls": cls, "main.tex": edit(tex)],
                                 fontProfile: .computerModern)
    }

    func testOnePageStyleUpdatesTheSkipAtPhysicalOutput() throws {
        let doc = try onePageStyle()
        XCTAssertEqual(doc.messages.filter {
            $0.hasPrefix("SELECT=") || $0.hasPrefix("SHIP=") || $0.hasPrefix("NEXT=") || $0.hasPrefix("AFTER=")
        }, ["SELECT=0.0pt", "SHIP=13.0pt", "NEXT=13.0pt", "SELECT=13.0pt", "SHIP=15.0pt", "AFTER=15.0pt"])
        XCTAssertEqual(doc.pages.count, 3)
        let body = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
        let folios = doc.pages.flatMap(\.runs).filter { $0.role == "footer" }
        XCTAssertEqual(body.map(\.text), ["A", "B", "C"])
        XCTAssertEqual(body.map(\.ySP), [8_657_523, 9_061_663, 9_192_735])
        XCTAssertEqual(folios.map(\.text), ["2", "3"])
        XCTAssertEqual(folios.map(\.sizeSP), [458_752, 655_360])
        XCTAssertEqual(folios.map(\.xSP), [19_973_862, 19_940_639])
        XCTAssertEqual(folios.map(\.ySP), [46_220_575, 46_220_575])
    }

    func testLiveOnePageStyleChangesDoNotGetLostInMeasurement() throws {
        for (anchor, change) in [
            (#"\thispagestyle{blank}"#, #"\def\ps@blank{\typeout{LATE}}"#),
            (#"\thispagestyle{blank}"#, #"\let\normaltopskip\relax"#),
            (#"\thispagestyle{plain}"#, #"\def\ps@empty{\typeout{LATE}}"#),
            (#"\thispagestyle{plain}"#, #"\def\scriptsize{\tag}"#),
            (#"\thispagestyle{plain}"#, #"\def\thepage{LATE}"#)
        ] {
            XCTAssertThrowsError(try onePageStyle {
                $0.replacingOccurrences(of: anchor, with: anchor + change)
            }, change) { error in
                let message = String(describing: error).lowercased()
                XCTAssertTrue(message.contains("one-page") || message.contains("custom page-number"),
                              "\(change): \(error)")
            }
        }
    }

    func testFirstPageFolioRechecksTheEmptyLogoAndBothStyleHelpers() throws {
        // First-page pattern adapted from amsclass.dtx under LPPL-1.3c-or-later.
        // See Notices/LaTeX-command-format.md.
        let select = #"""
        \let\@serieslogo\@empty
        \def\ps@opening{\ps@plain
          \def\@oddfoot{\normalfont\scriptsize \hfil\thepage\hfil
            \global\topskip\normaltopskip}%
          \let\@evenfoot\@oddfoot
          \def\@oddhead{\@serieslogo\hss}%
          \let\@evenhead\@oddhead}
        \let\ps@titleleaf\ps@opening
        \thispagestyle{titleleaf}
        """#
        XCTAssertThrowsError(try onePageStyle {
            $0.replacingOccurrences(of: #"\thispagestyle{plain}"#,
                with: select.replacingOccurrences(of: #"\let\@serieslogo\@empty"#, with: #"\def\@serieslogo{Journal}"#))
        }) { error in
            XCTAssertTrue(String(describing: error).contains("first-page series heading"), String(describing: error))
        }
        let doc = try onePageStyle { $0.replacingOccurrences(of: #"\thispagestyle{plain}"#, with: select) }
        let plain = try onePageStyle()
        XCTAssertEqual(doc.messages, plain.messages)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text) }, plain.pages.map { $0.runs.map(\.text) })
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.sizeSP), plain.pages.flatMap(\.runs).map(\.sizeSP))
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.xSP), plain.pages.flatMap(\.runs).map(\.xSP))
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.ySP), plain.pages.flatMap(\.runs).map(\.ySP))
        for change in [
            #"\def\@serieslogo{Journal}"#, #"\let\hss\relax"#, #"\def\ps@plain{\typeout{LATE}}"#,
            #"\def\ps@empty{\typeout{LATE}}"#, #"\def\ps@titleleaf{\typeout{LATE}}"#
        ] {
            XCTAssertThrowsError(try onePageStyle {
                $0.replacingOccurrences(of: #"\thispagestyle{plain}"#, with: select + change)
            }, change) { error in
                let message = String(describing: error).lowercased()
                XCTAssertTrue(message.contains("first-page") || message.contains("one-page"), message)
            }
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

    // Adapted from amsclass.dtx, LPPL-1.3c-or-later. See Notices/LaTeX-command-format.md.
    private func runningDocument(_ edit: (String) -> String = { $0 }) throws -> PageDocument {
        try resetDocument { source in
            let fields = #"""
            \@twosidetrue
            \DeclareRobustCommand{\SMALL}{\@xsetfontsize\SMALL 3}
            \def\scriptsize{\SMALL}
            \def\setTrue#1{\typeout{FIELD=\thepage/#1/\showreset}}
            \def\ps@headings{\ps@empty
              \def\@evenhead{\setTrue{runhead}\normalfont\scriptsize
                \rlap{\thepage}\hfil\def\thanks{\protect\thanks@warning}\leftmark{}{}\hfil}%
              \def\@oddhead{\setTrue{runhead}\normalfont\scriptsize\hfil
                \def\thanks{\protect\thanks@warning}\rightmark{}{}\hfil\llap{\thepage}}%
              \let\@mkboth\markboth}
            \def\leftmark{\expandafter\@firstoftwo\topmark{}{}}
            \def\rightmark{\expandafter\@secondoftwo\botmark{}{}}
            \pagestyle{headings}
            \begin{document}
            \tolerance=700
            \noindent A\mark{{Lo}{Ro}}\write16{RESET=\showreset}\newpage
            \typeout{BACK=\showreset}
            \noindent B\mark{{Le}{Re}}\write16{RESET=\showreset}\newpage
            \noindent C\mark{{Lt}{Rt}}%
            \end{document}
            """#
            let prefix = source.components(separatedBy: #"\begin{document}"#).first ?? ""
            return edit(prefix + fields)
        }
    }

    func testPairedOverrideRestoresTheIndexedFieldsOnTheNextPage() throws {
        let doc = try runningDocument { source in
            let prefix = source.components(separatedBy: #"\pagestyle{headings}"#)[0]
            return prefix + #"""
            \def\ps@special{\ps@empty
              \def\@oddhead{\vbox{\hsize=100pt H\par}\hfil}\let\@evenhead\@oddhead}
            \pagestyle{headings}
            \begin{document}\twocolumn\thispagestyle{special}
            \mark{{Lo}{Ro}}\noindent A\newpage
            \mark{{Le}{Re}}\noindent B\newpage\noindent C\end{document}
            """#
        }
        let heads = doc.pages.map { $0.runs.filter { $0.role == "header" } }
        XCTAssertEqual(heads.map { $0.map(\.text).joined() }, ["H", "2Le"])
        XCTAssertEqual(heads.map { $0.first?.xSP }, [8_799_519, 8_799_519])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FIELD=") }, ["FIELD=2/runhead/ga/Inside/9999"])
    }

    func testRunningFieldsUseTheLocalResetAndThePhysicalPageMarks() throws {
        let doc = try runningDocument()
        let headers = doc.pages.map { $0.runs.filter { $0.role == "header" } }
        XCTAssertEqual(headers.map { $0.map(\.text).joined() }, ["Ro1", "2Lo", "Rt3"])
        XCTAssertTrue(headers.joined().allSatisfy { $0.sizeSP == 458_752 && $0.ySP == 6_571_295 })
        XCTAssertEqual(headers.map { $0.first?.xSP }, [19_783_625, 8_799_519, 19_818_896])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FIELD=") || $0.hasPrefix("RESET=") || $0.hasPrefix("BACK=") },
            ["FIELD=1/runhead/ga/Inside/9999", "RESET=ga/Inside/9999", "BACK=GA/Outside/700",
             "FIELD=2/runhead/ga/Inside/9999", "RESET=ga/Inside/9999", "FIELD=3/runhead/ga/Inside/9999"])
    }

    func testOnePageOverrideSuppressesTheRunningFieldOnlyOnThatPage() throws {
        for style in ["empty", "plain"] {
            let doc = try runningDocument {
                $0.replacingOccurrences(of: #"\noindent A"#, with: "\\thispagestyle{" + style + "}" + #"\noindent A"#)
            }
            XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() },
                           ["", "2Lo", "Rt3"])
            XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.role == "footer" }.map(\.text),
                           style == "plain" ? ["1"] : [])
        }
    }

    func testHeaderResetRunsBeforeTypesettingAndRemainsLocal() throws {
        let doc = try runningDocument {
            $0.replacingOccurrences(of: #"\def\sloppy{\tolerance9999 \emergencystretch 3em\relax}"#, with: "")
        }
        XCTAssertTrue(doc.messages.contains("FIELD=1/runhead/ga/Inside/700"))
        XCTAssertTrue(doc.messages.contains("RESET=ga/Inside/700"))
        XCTAssertTrue(doc.messages.contains("BACK=GA/Outside/700"))
        let local = try runningDocument {
            $0.replacingOccurrences(of: #"\def\setTrue#1{"#, with: #"\def\setTrue#1{\def\tag{Temp}"#)
        }
        XCTAssertTrue(local.messages.contains("FIELD=1/runhead/ga/Temp/9999"))
        XCTAssertTrue(local.messages.contains("RESET=ga/Inside/9999"))
        XCTAssertTrue(local.messages.contains("BACK=GA/Outside/700"))
    }

    func testStockResetAndOneSidedFieldsUseTheCurrentStyle() throws {
        let doc = try runningDocument { source in
            var oneSide = source.replacingOccurrences(of: #"\@twosidetrue"#, with: #"\@twosidefalse"#)
            if let start = oneSide.range(of: #"\expandafter\def\expandafter\@arrayparboxrestore"#),
               let end = oneSide.range(of: #"\def\showreset"#) {
                oneSide.removeSubrange(start.lowerBound..<end.lowerBound)
            }
            return oneSide
        }
        XCTAssertTrue(doc.messages.contains("FIELD=1/runhead/GA/Outside/9999"))
        XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() },
                       ["Ro1", "Re2", "Rt3"])
        let alternate = try runningDocument {
            $0.replacingOccurrences(of: #"\noindent B"#, with: #"\pagestyle{empty}\noindent B"#)
              .replacingOccurrences(of: #"\noindent C"#, with: #"\pagestyle{headings}\noindent C"#)
        }
        XCTAssertEqual(alternate.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() },
                       ["Ro1", "", "Rt3"])
    }

    func testRunningFieldObservesThePhysicalListFlag() throws {
        let doc = try runningDocument {
            $0.replacingOccurrences(of: #"\def\setTrue#1{"#,
                with: #"\def\setTrue#1{\if@newlist\typeout{NEW=yes}\else\typeout{NEW=no}\fi"#)
                .replacingOccurrences(of: #"\noindent A"#, with: #"\noindent A\@newlisttrue "#)
        }
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NEW=") }, Array(repeating: "NEW=no", count: 3))
    }

    func testIndexedRunningFieldsRejectAdditionalParagraphProgram() throws {
        XCTAssertThrowsError(try runningDocument {
            $0.replacingOccurrences(of: #"\tolerance=700"#, with: #"""
            \tolerance=700
            \def\fresh{\iftrue\let\fresh\relax\fi\parindent=17pt\relax}
            \AddToHook{selectfont}{\fresh}
            """#)
        }) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported paragraph reset in indexed"), String(describing: error))
        }
    }

    func testIndexedRunningFieldsCheckTheSkipReadDuringTheReset() throws {
        XCTAssertThrowsError(try runningDocument {
            $0.replacingOccurrences(of: #"\pagestyle{headings}"#,
                with: #"\pagestyle{headings}\let\@flushglue\smallskipamount"#)
        }) { error in
            XCTAssertTrue(String(describing: error).contains("Changed running-field skip"), String(describing: error))
        }
    }

    func testRunningFieldCannotReplaceAResetHelperGlobally() throws {
        for assignment in [
            #"\gdef\tag{Outside}"#, #"\global\let\@normalcr\@normalcr"#, #"\global\let\@typesizes\@typesizes"#,
            #"\global\let\@xsetfontsize\@xsetfontsize"#, #"\global\let\print@eqnum\relax"#,
            #"\global\jot\jot"#, #"\global\dimen53=5pt "#, #"\global\bigskipamount\bigskipamount"#,
            #"\global\medskipamount\medskipamount"#, #"\global\skip24=\smallskipamount "#,
            #"\global\skip29=36pt "#, #"\global\language=0 "#,
            #"\let\savedright\@rightskip\global\savedright=2pt "#, #"\global\@newlisttrue "#,
            #"\global\advance\skip29 by 0pt "#, #"\global\multiply\skip24 1 "#,
            #"\skipdef\other=23 \global\other=0pt "#, #"\global\skip11=0pt "#
        ] {
            XCTAssertThrowsError(try runningDocument {
                $0.replacingOccurrences(of: #"\def\setTrue#1{"#, with: #"\def\setTrue#1{"# + assignment)
            }) { error in
                XCTAssertTrue(String(describing: error).contains("reset helper changed"), "\(assignment) \(error)")
            }
        }
    }
}
