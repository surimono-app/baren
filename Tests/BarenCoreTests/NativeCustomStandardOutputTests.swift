import Foundation
import XCTest
@testable import BarenCore

final class NativeCustomStandardOutputTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/native-custom-standard-output")
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \def\ps@headings{\def\@oddhead{{\slshape\rightmark}\hfil\thepage}\let\@evenhead\@oddhead\let\@oddfoot\@empty\let\@evenfoot\@empty}
    \onecolumn\raggedbottom\pagestyle{plain}
    """#

    private func compile(_ name: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let input = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let source = input.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
            maxPasses: 2, fontProfile: .computerModern, readerLayout: reader).document
    }

    private func expected(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [String: [String: Any]])
        return try XCTUnwrap(cases[name + ".tex"], name)
    }

    private func classTopSource(last: String = #"\noindent M\write16{PFX:M}\par\newpage"#) -> String {
        #"""
        \documentclass{article}\makeatletter\pagestyle{empty}
        \newtoks\SavedOutput\SavedOutput=\output
        \def\entry#1{\begin{figure}[ht]\noindent #1\write16{PFX:#1}\end{figure}}
        \def\end@float{\@endfloatbox\@largefloatcheck\@cons\@currlist\@currbox
          \vadjust{\setbox0\vbox to1986sp{\vfil}\nointerlineskip\copy0\penalty-10019 }\@Esphack}
        \def\place#1{\box#1\vskip\floatsep}
        \begin{document}
        \textfloatsep=20pt\floatsep=6pt
        \@botroom=180pt\@dbltoproom=150pt\@fpmin=30pt\@toproom=200pt\@colroom=\@colht
        \output{\typeout{PFX:o:\number\outputpenalty}%
          \ifnum\outputpenalty=-10019
            \shipout\box255
            \@next\@currbox\@currlist{\ifx\@midlist\@empty
            \global\advance\@colnum\m@ne
            \global\advance\@textfloatsheight\ht\@currbox
            \global\advance\@textfloatsheight2\intextsep
            \@cons\@midlist\@currbox
            \vskip\intextsep\unvbox\@currbox\penalty\interlinepenalty\vskip\intextsep
            \else \@resethfps\@cons\@deferlist\@currbox\fi}{\errmessage{empty list}}%
          \else\ifnum\outputpenalty=-10005
            \setbox2=\box255
            \global\@topnum\maxdimen\global\@toproom\maxdimen
            \global\@botnum\maxdimen\global\@botroom\maxdimen
            \global\@colnum\maxdimen\global\@dbltopnum\maxdimen
            \global\@dbltoproom\maxdimen\global\@textmin\z@\global\@fpmin\z@
          \else\ifx\@deferlist\@empty
            \setbox\@outputbox\vbox{\let\@elt\place\@toplist\unskip\vskip\textfloatsep\unvbox255}%
            \@outputpage
            \xdef\@freelist{\@freelist\@toplist}\global\let\@toplist\@empty
            \global\@botroom=180pt\global\@dbltoproom=150pt\global\@fpmin=30pt
            \global\@topnum=2 \global\@botnum=1 \global\@colnum=3 \global\@dbltopnum=2
            \global\@colroom\@colht\global\@toproom=200pt\global\vsize\@colht
          \else
            \shipout\box255
            \xdef\@freelist{\@freelist\@midlist}\global\let\@midlist\@empty\global\@textfloatsheight\z@
            \global\let\@toplist\@deferlist\global\let\@deferlist\@empty
            \def\@elt#1{\global\advance\@colroom-\ht#1\global\advance\@toproom-\ht#1}%
            \@toplist
            \global\advance\@colroom-\textfloatsep\global\advance\@toproom-\textfloatsep
            \global\advance\@colroom-\floatsep\global\advance\@toproom-\floatsep
            \global\vsize\@colroom
          \fi\fi\fi}
        \noindent A\entry{F}\entry{G}\entry{H} B\par\noindent K\par\newpage\#(last)
        \output\SavedOutput\end{document}
        """#
    }

    private func runClassTop(_ input: String) throws -> PageDocument {
        let cls = initial + "\n" + #"""
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{htbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        let tex = input.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": tex, "probe.cls": cls],
            maxPasses: 1, fontProfile: .computerModern).document
    }

    func testClassSelectsDeferredBoxesAfterAnInTextFloat() throws {
        // Run the same program with article.cls to check the vertical
        // placements and deferred writes on the last physical page.
        let source = classTopSource()
        let doc = try runClassTop(source)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "F", "", "K", "GHM"])
        XCTAssertEqual(doc.pages.last?.runs.map(\.ySP), [8_657_523, 9_837_171, 11_803_251])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:o:-10019", "PFX:o:-10019", "PFX:F", "PFX:o:-10019", "PFX:o:-10000",
            "PFX:o:-10000", "PFX:G", "PFX:H", "PFX:M"
        ])
        let single = source.replacingOccurrences(of: #"\entry{H}"#, with: "")
            .replacingOccurrences(of: #"\global\advance\@colroom-\floatsep\global\advance\@toproom-\floatsep"#, with: "")
        let secondPage = single.replacingOccurrences(of: #"\@outputpage"#,
            with: #"\@outputpage\setbox\@outputbox\vbox{\hbox{X}}\@outputpage"#)
        let pages = try runClassTop(secondPage)
        XCTAssertEqual(pages.pages.map { $0.runs.map(\.text).joined() }, ["AB", "F", "K", "GM", "X"])
        XCTAssertEqual(pages.messages.filter { $0 == "PFX:G" }, ["PFX:G"])
        for (original, replacement) in [
            (#"\noindent M\write16{PFX:M}\par\newpage"#, ""),
            (#"\box#1\vskip"#, #"\setbox0\box#1\vskip"#),
            (#"\box#1\vskip"#, #"\copy#1\vskip"#),
            (#"\box#1\vskip"#, #"\ht#1=1pt\box#1\vskip"#),
            (#"\@freelist\@toplist"#, #"\@freelist\@toplist\@toplist"#),
            (#"\global\advance\@toproom-\floatsep"#, ""),
            (#"\global\let\@toplist\@deferlist"#, #"\global\let\@toplist\@empty"#),
            (#"\@outputpage"#, #"\setbox0\box\@outputbox"#)
        ] {
            let altered = source.replacingOccurrences(of: original, with: replacement)
            XCTAssertNotEqual(altered, source)
            XCTAssertThrowsError(try runClassTop(altered), original) {
                XCTAssertTrue(String(describing: $0).contains("class float"), "\($0)")
            }
        }
    }

    func testClassColumnWithOnlyBoxesAfterQuotaReset() throws {
        let flush = #"\vbox{}\penalty-10005 "#
        let tail = #"\mark{YY}\setbox0\vbox{\hbox{X\write16{PFX:X}}\penalty-10001 }\unvbox0\penalty10000 "#
        let src = classTopSource(last: flush + tail)
        let doc = try runClassTop(src)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "F", "", "K", "GHX"])
        XCTAssertEqual(doc.pages.last?.runs.map(\.ySP), [8_657_523, 9_837_171, 11_803_251])
        XCTAssertEqual(Array(doc.messages.filter { $0.hasPrefix("PFX:") }.suffix(5)),
                       ["PFX:o:-10005", "PFX:o:-10001", "PFX:G", "PFX:H", "PFX:X"])
        let marked = src.replacingOccurrences(of: #"\begin{document}"#,
            with: #"\begin{document}\def\@oddhead{\firstmark\hfil}\def\@oddfoot{\hfil\thepage\hfil}"#)
            .replacingOccurrences(of: #"\@outputpage"#,
                with: #"\typeout{PFX:m:\firstmark/\botmark/\thepage}\@outputpage"#)
        let stamped = try runClassTop(marked)
        XCTAssertEqual(stamped.pages.last?.runs.map(\.text).joined(), "YYGHX1")
        XCTAssertEqual(stamped.pages.last?.runs.map(\.ySP),
                       [6_571_295, 6_571_295, 8_657_523, 9_837_171, 11_803_251, 13_769_331])
        XCTAssertEqual(stamped.messages.filter { $0.hasPrefix("PFX:m:") }, ["PFX:m:YY/YY/1"])
        let empty = try runClassTop(classTopSource(last: flush + #"\vbox{}\penalty-10001 "#))
        XCTAssertEqual(empty.pages.last?.runs.map(\.text).joined(), "GH")
        for (original, replacement) in [
            (#"\global\@botnum\maxdimen"#, ""),
            (#"\global\@topnum=2 "#, ""),
            (#"\global\@dbltopnum=2"#, #"\global\@dbltopnum=1"#),
            (#"\global\@colnum=3 "#, #"\global\@colnum=2 "#),
            (#"\global\@fpmin\z@"#, #"\global\@fpmin=1pt"#),
            (#"\global\@botroom=180pt"#, #"\global\@botroom=179pt"#),
            (#"\global\@textmin\z@"#, #"\global\@textmin\z@\global\advance\@colroom1pt"#)
        ] {
            let altered = src.replacingOccurrences(of: original, with: replacement)
            XCTAssertNotEqual(altered, src)
            XCTAssertThrowsError(try runClassTop(altered), original) {
                XCTAssertTrue(String(describing: $0).contains("class"), "\($0)")
            }
        }
    }

    func testActualOutputBoxUsesTheStandardPhysicalFrame() throws {
        let doc = try compile("main")
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages[0].runs.first?.xSP, PageCoordinateOrigin.physicalOneInchSP + 62 * 65_536)
        XCTAssertEqual(doc.pages[0].runs.filter { $0.role == "footer" }.map(\.text).joined(), "1")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, ["OUTER:standard-write=1"])
    }

    func testReplacementAndVoidOutputDoNotShipTheDiscardedBodyWrite() throws {
        for name in ["replaced-output", "void-output", "horizontal-output"] {
            let doc = try compile(name)
            XCTAssertEqual(doc.pages.count, 1)
            XCTAssertFalse(doc.messages.contains("OUTER:discarded"))
            XCTAssertFalse(doc.pages[0].runs.map(\.text).joined().contains("Discarded"))
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected(name)["trace"] as! [String])
        }
    }

    func testCopiesAndMixedPagesOwnTheirWritesAndCounters() throws {
        for name in ["two-standard-pages", "mixed-raw-standard", "two-cycles"] {
            let doc = try compile(name)
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected(name)["trace"] as! [String])
        }
    }

    func testWrapperHooksAndLocalCallerRunInTheirActualScopes() throws {
        for name in ["wrapper-hooks", "local-caller"] {
            let doc = try compile(name)
            XCTAssertEqual(doc.pages.count, 1)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected(name)["trace"] as! [String])
        }
    }

    func testOneShotPageStylesAreConsumedByTheFirstStandardPage() throws {
        for name in ["once-empty-two-pages", "once-empty-two-cycles", "once-plain-two-pages"] {
            let doc = try compile(name)
            XCTAssertEqual(doc.pages.count, 2)
            let footers = doc.pages.map { $0.runs.filter { $0.role == "footer" }.map(\.text).joined() }
            XCTAssertEqual(footers, name == "once-plain-two-pages" ? ["1", ""] : ["", "2"], name)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected(name)["trace"] as! [String])
        }
    }

    func testNamedStyleUsesItsLateDefinitionOnlyForTheFirstPhysicalPage() throws {
        func run(_ column: String, definition: String) throws -> PageDocument {
            let src = #"""
            \documentclass{probe}\makeatletter
            \def\ps@notice{\def\@oddhead{H\hfil}\def\@oddfoot{\hfil F\thepage\hfil}}
            \newtoks\SavedOutput\SavedOutput=\output
            \output{\#(column)\setbox0=\copy\@outputbox\@outputpage\setbox\@outputbox=\box0\@outputpage}
            \begin{document}\thispagestyle{notice}\#(definition)
            \noindent A\write16{PFX:w=\thepage}\par\newpage\noindent B
            \newpage\output\SavedOutput\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern).document
        }
        let late = #"\def\ps@notice{\def\@oddhead{L\hfil}\def\@oddfoot{\hfil Z\thepage\hfil}}"#
        for column in [#"\setbox\@outputbox=\box255"#, #"\@makecol"#] {
            let doc = try run(column, definition: late)
            // article.cls, two copies of each column. The first two
            // physical pages share an output group but not a page style.
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["LAZ1", "A2", "B3", "B4"])
            XCTAssertEqual(doc.pages.first?.runs.map(\.xSP), [8_799_519, 8_799_519, 19_740_390, 20_140_888])
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [6_571_295, 8_865_055, 46_220_575, 46_220_575])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:w=1", "PFX:w=2"])
            XCTAssertThrowsError(try run(column, definition: #"\def\ps@notice{\aftergroup\relax}"#)) {
                XCTAssertTrue(String(describing: $0).contains("After-group tokens"), "\($0)")
            }
        }
    }

    func testLiveCustomPageRunsTheColorDriverAroundEachField() throws {
        func run(_ engine: BarenEngineProfile, _ change: String = "",
                 column: String = #"\@makecol"#, once: Bool = false) throws -> PageDocument {
            let pdf = engine == .pdfTeX
            let driver = pdf ? #"""
            \chardef\main@pdfcolorstack=0\def\@pdfcolorstack{\main@pdfcolorstack}
            \def\set@color{\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color}
            \def\reset@color{\pdfcolorstack\@pdfcolorstack pop\relax}
            \def\default@color{0 g 0 G}
            """# : #"""
            \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
            \def\reset@color{\special{color pop}}
            \def\default@color{gray 0}
            """#
            let red = pdf ? "1 0 0 rg 1 0 0 RG" : "rgb 1 0 0"
            let green = pdf ? "0 1 0 rg 0 1 0 RG" : "rgb 0 1 0"
            let blue = pdf ? "0 0 1 rg 0 0 1 RG" : "rgb 0 0 1"
            let fields = #"""
            \def\@oddhead{{\def\current@color{\#(red)}\set@color H}\hfil\XC@current@color\thepage}%
            \def\@oddfoot{{\def\current@color{\#(green)}\set@color F}\hfil\XC@current@color\thepage}
            """#
            let source = #"""
            \documentclass{probe}\makeatletter
            \#(driver)
            \let\current@color\default@color
            \def\XC@default@color{D}\def\XC@current@color{C}
            \let\XC@bcolor\relax\let\XC@mcolor\relax\let\XC@ecolor\relax
            \def\XC@display{\XC@bcolor\XC@mcolor\set@color\XC@ecolor\ignorespaces}
            \protected\def\normalcolor{\let\current@color\default@color
              \let\XC@current@color\XC@default@color\XC@display}
            \#(change)
            \def\ps@fields{\#(fields)}\pagestyle{empty}
            \newtoks\SavedOutput\SavedOutput=\output
            \output{\#(column)\@outputpage}
            \begin{document}
            \#(once ? "\\thispagestyle{fields}" : fields)
            \noindent{\def\current@color{\#(blue)}\set@color A}\write16{SW:A/\thepage}\par\newpage
            \typeout{SW:end/\thepage/\XC@current@color}
            \output\SavedOutput\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern, engineProfile: engine).document
        }
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            for once in [false, true] {
                let doc = try run(engine, once: once)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["HD1AFD1"])
                XCTAssertEqual(doc.pages.first?.runs.map(\.fillRGB), [0xff0000, 0, 0, 255, 0x00ff00, 0, 0])
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SW:") }, ["SW:A/1", "SW:end/2/C"])
            }
            for change in [#"\def\reset@color{}"#, #"\def\default@color{unknown}"#, #"\def\normalcolor{}"#] {
                XCTAssertThrowsError(try run(engine, change)) {
                    XCTAssertTrue(String(describing: $0).contains("Nonstandard drawing commands"), "\($0)")
                }
            }
            // A second physical action in this group no longer has live
            // fields. The first page cannot authorize the second reset.
            XCTAssertThrowsError(try run(engine, column: #"\@makecol\setbox0=\copy\@outputbox\@outputpage\setbox\@outputbox=\box0"#,
                                         once: true)) {
                XCTAssertTrue(String(describing: $0).contains("Nonstandard drawing commands"), "\($0)")
            }
        }
    }

    func testLateRegularFieldsOnEmptyStyleRespectPhysicalPageBoundaries() throws {
        func run(_ first: String, _ later: String, column: String = #"\@makecol"#, duplex: Bool = false) throws -> PageDocument {
            let setup = duplex ? #"\@twosidetrue"# : ""
            let even = duplex ? #"\def\@evenhead{E\thepage\hfil}\def\@evenfoot{\hfil V\thepage\hfil}"# : ""
            let src = #"""
            \documentclass{probe}\makeatletter\#(setup)\pagestyle{empty}
            \def\ps@notice{\def\@oddhead{L\hfil}\def\@oddfoot{\hfil Z\thepage\hfil}}
            \newtoks\SavedOutput\SavedOutput=\output
            \output{\#(column)\setbox0=\copy\@outputbox\@outputpage\setbox\@outputbox=\box0\@outputpage}
            \begin{document}
            \#(even)\def\@oddhead{H\thepage\hfil}\def\@oddfoot{\hfil R\thepage\hfil}\#(first)
            \noindent A\write16{PFX:w=\thepage}\par\newpage
            \#(later)\noindent B\newpage\output\SavedOutput\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "probe.cls": initial],
                maxPasses: duplex ? 3 : 1, fontProfile: .computerModern).document
        }
        // Two physical actions per output group, compared with article.cls.
        let newFields = #"\def\@oddhead{Q\hfil}\def\@oddfoot{\hfil S\thepage\hfil}"#
        let updated = try run(#"\thispagestyle{notice}"#, newFields)
        XCTAssertEqual(updated.pages.map { $0.runs.map(\.text).joined() }, ["LAZ1", "H2AR2", "QBS3", "QBS4"])
        XCTAssertEqual(updated.pages[1].runs.map(\.xSP), [8_799_519, 9_291_040, 8_799_519, 19_699_430, 20_181_848])
        XCTAssertEqual(updated.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:w=1", "PFX:w=2"])
        let booklet = try run(#"\thispagestyle{notice}"#, newFields, duplex: true)
        XCTAssertEqual(booklet.pages.map { $0.runs.map(\.text).joined() }, ["LAZ1", "E2AV2", "QBS3", "E4BV4"])
        XCTAssertEqual(booklet.pages[3].runs.map(\.xSP), [8_799_519, 9_245_529, 8_799_519, 19_694_878, 20_186_399])
        let blank = try run(#"\thispagestyle{empty}"#, #"\thispagestyle{empty}"#, column: #"\setbox\@outputbox=\box255"#)
        XCTAssertEqual(blank.pages.map { $0.runs.map(\.text).joined() }, ["A", "H2AR2", "B", "H4BR4"])
        let reset = try run(#"\thispagestyle{plain}"#, #"\pagestyle{empty}"#)
        XCTAssertEqual(reset.pages.map { $0.runs.map(\.text).joined() }, ["A1", "H2AR2", "B", "B"])
        XCTAssertThrowsError(try run("", #"\def\@oddfoot{\missingfooter}"#)) {
            XCTAssertTrue(String(describing: $0).contains("missingfooter"), "\($0)")
        }
    }

    func testRawShipoutLeavesAStylePendingForTheNextStandardPage() throws {
        for (action, before, expected) in [
            (#"\shipout\box255"#, #"\output\SavedOutput"#, ["LAZ1", "B2", "C3"]),
            (#"\global\output\SavedOutput\shipout\box255"#, "", ["A", "LBZ1", "C2"]),
            (#"\global\output\SavedOutput\shipout\copy255\shipout\box255"#, "", ["A", "A", "LBZ1", "C2"])
        ] {
            let src = #"""
            \documentclass{probe}\makeatletter
            \def\ps@notice{\def\@oddhead{L\hfil}\def\@oddfoot{\hfil Z\thepage\hfil}}
            \newtoks\SavedOutput\SavedOutput=\output
            \output{\#(action)}
            \begin{document}\thispagestyle{notice}\#(before)
            \noindent A\newpage\noindent B\newpage\noindent C
            \newpage\output\SavedOutput\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern).document
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, expected)
        }
    }

    func testLegacyOutputSizeUsesTheFourthArgumentAndLeavesTheOldFontSelectorUnexpanded() throws {
        func run(_ body: String, beforePage: String = "", profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
            let source = #"""
            \documentclass{probe}\makeatletter
            \def\normalsize{\#(body)}
            \def\ps@badge{\def\@oddhead{H\hfil}\def\@oddfoot{\hfil\thepage\hfil}}
            \newtoks\SavedOutput\SavedOutput=\output\output{\@makecol\@outputpage}
            \pagestyle{plain}\begin{document}\thispagestyle{badge}
            \normalsize\noindent A\par\noindent B\par\#(beforePage)\newpage
            \noindent C\par{\fontsize{9}{11}\selectfont\noindent D\par\newpage}%
            \output\SavedOutput\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern, engineProfile: profile).document
        }
        let ten = #"\@setsize\normalsize{11pt}\xpt\@xpt"#
        let twelve = #"\@setsize\normalsize{14pt}{\undefinedA\undefinedB}\@xiipt"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (definition, points, secondLine) in [(ten, 10, 9_585_951), (twelve, 12, 9_782_559)] {
                let pages = try run(definition, profile: profile).pages
                XCTAssertEqual(pages.map { $0.runs.map(\.text).joined() }, ["HAB1", "CD2"])
                let first = try XCTUnwrap(pages.first), second = try XCTUnwrap(pages.last)
                XCTAssertEqual(first.runs.map(\.ySP), [6_571_295, 8_865_055, Int64(secondLine), 46_220_575])
                let size = Int64(points * 65_536)
                XCTAssertEqual(first.runs.map(\.sizeSP), [size, size, size, size])
                XCTAssertEqual(second.runs.map(\.sizeSP), [size, 9 * 65_536, size])
            }
        }
        for (change, diagnostic) in [
            (#"\def\@setsize#1#2#3#4{\relax}"#, "redefined @setsize"),
            (#"\def\@setfontsize#1#2#3{\relax}"#, "redefined @setfontsize"),
            (#"\def\@xpt{14}"#, "redefined normalsize"),
            (#"\def\normalsize{\@setsize\normalsize{11pt}{\relax\par}\@xpt}"#, "redefined normalsize"),
            (#"\def\normalsize{\@setsize\normalsize{11pt}\outerfont\@xpt}\outer\def\outerfont{}"#, "redefined normalsize"),
            (#"\def\normalsize{\@setsize\normalsize{11pt}\xpt\@xpt\typeout{Extra}}"#, "redefined normalsize")
        ] {
            XCTAssertThrowsError(try run(ten, beforePage: change)) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), "\($0)")
            }
        }
    }

    func testNormalSizeChoosesCurrentColumnBranchAndChecksSkippedSelectors() throws {
        let definition = #"""
        \if@twocolumn\@setfontsize\normalsize\@xpt{12.5pt}%
        \else\ifcompact\@setfontsize\normalsize{11pt}\@xiipt
        \else\@setfontsize\normalsize{9.5pt}{11.5pt}\fi\fi
        \abovedisplayskip=2.25 mm plus 4pt minus 3pt
        \belowdisplayskip=3mm plus6pt minus4pt
        \abovedisplayshortskip=0.0 mm plus1pt
        \belowdisplayshortskip 2mm plus4pt minus3pt
        \let\@listi\@listI
        """#
        func run(_ mode: String, replace: String? = nil) throws -> PageDocument {
            let late = replace.map { #"\renewcommand\normalsize{"# + $0 + "}" } ?? ""
            let source = #"""
            \documentclass{probe}\makeatletter
            \newif\ifcompact
            \renewcommand\normalsize{\#(definition)}
            \#(mode)\normalsize\pagestyle{plain}
            \begin{document}
            \normalsize
            \typeout{B=\number\baselineskip}
            \abovedisplayskip=19pt \noindent A\par\noindent B\par
            \#(late)\clearpage\typeout{D=\the\abovedisplayskip}
            \noindent C\end{document}
            """#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                     fontProfile: .computerModern, engineProfile: .dvi)
        }
        // The selected CM fonts are 9 pt and 10.95 pt for 9.5 and 11 pt
        // requests. Check the actual folio font as well as the baseline.
        for (mode, baseline, size) in [("", 753_664, 589_824), (#"\compacttrue"#, 786_432, 717_619),
                                       (#"\twocolumn"#, 819_200, 655_360)] {
            let doc = try run(mode)
            XCTAssertTrue(doc.messages.contains("B=\(baseline)"))
            XCTAssertTrue(doc.messages.contains("D=19.0pt"))
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertEqual(doc.pages.map { $0.runs.first { $0.role == "footer" }?.sizeSP },
                           [Int64(size), Int64(size)])
        }
        for change in [("3mm", "3m m"), ("6pt", "6pt X"), ("plus1pt", "pl us1pt"),
                       (#"\ifcompact"#, #"\ifnum1=1 "#), ("9.5pt", "9.5pt X"),
                       ("12.5pt", "12.5pt X"), (#"\@listI"#, #"\@listI\typeout{LATE}"#)] {
            let altered = definition.replacingOccurrences(of: change.0, with: change.1)
            for mode in ["", #"\twocolumn"#] {
                XCTAssertThrowsError(try run(mode, replace: altered)) {
                    XCTAssertTrue(String(describing: $0).contains("redefined normalsize"), "\($0)")
                }
            }
        }
    }

    func testLocalDisplayGlueDoesNotReplaceNormalSizeOrLeakIntoShipout() throws {
        let tail = #"""
        \abovedisplayskip 7\p@ \@plus 2\p@ \@minus 5\p@
        \abovedisplayshortskip \z@ \@plus 3\p@
        \belowdisplayskip \abovedisplayskip
        \belowdisplayshortskip 4\p@ \@plus 3\p@ \@minus 3\p@
        """#
        func run(_ suffix: String, change: String = "", baseline: String = #"\@xipt"#) throws -> PageDocument {
            let src = #"""
            \documentclass{probe}\makeatletter
            \renewcommand\normalsize{\@setfontsize\normalsize\@xpt\#(baseline)\#(suffix)}
            \begin{document}
            \normalsize
            \typeout{Size=\number\baselineskip}
            \abovedisplayskip 19pt
            \noindent A\par\noindent B\par\#(change)\newpage
            \typeout{After=\the\abovedisplayskip}
            \typeout{List=\meaning\@listi}
            \noindent C\par\end{document}
            """#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": src, "probe.cls": initial],
                                     fontProfile: .computerModern, engineProfile: .dvi)
        }
        let reset = #"""
        \abovedisplayskip 10\p@
        \abovedisplayshortskip \z@
        \belowdisplayshortskip 6\p@
        \belowdisplayskip \abovedisplayskip
        \let\@listi\@listI
        """#
        let restored = try run(reset, change: #"\def\@listi{kept}"#, baseline: #"\@xiipt"#)
        XCTAssertEqual(restored.pages.count, 2)
        XCTAssertTrue(restored.messages.contains("Size=786432"))
        XCTAssertTrue(restored.messages.contains("After=19.0pt"))
        XCTAssertTrue(restored.messages.contains("List=macro:->kept"), "\(restored.messages)")
        for bad in [reset + #"\typeout{extra}"#, reset.replacingOccurrences(of: #"\@listI"#, with: #"\@listii"#),
                    reset.replacingOccurrences(of: #"\let\@listi\@listI"#, with: "")] {
            XCTAssertThrowsError(try run(bad)) {
                XCTAssertTrue(String(describing: $0).contains("redefined normalsize"), "\($0)")
            }
        }
        let normal = try run(tail)
        XCTAssertEqual(normal.pages.count, 2)
        XCTAssertTrue(normal.messages.contains("Size=717619"))
        XCTAssertTrue(normal.messages.contains("After=19.0pt"))
        let other = try run(tail.replacingOccurrences(of: #"7\p@"#, with: #"6.125\p@"#), baseline: "{12.25}")
        XCTAssertTrue(other.messages.contains("Size=802816"))
        XCTAssertThrowsError(try run(tail + #"\typeout{extra}"#)) {
            XCTAssertTrue(String(describing: $0).contains("redefined normalsize"), "\($0)")
        }
        XCTAssertThrowsError(try run(tail, change: #"\def\@plus{minus}"#)) {
            XCTAssertTrue(String(describing: $0).contains("redefined @plus"), "\($0)")
        }
        XCTAssertThrowsError(try run(tail, change: #"\let\belowdisplayskip\parskip"#)) {
            XCTAssertTrue(String(describing: $0).contains("normal-size parameters"), "\($0)")
        }
    }

    func testOutputSizeParsesLiteralPhysicalBaselinesAtTeXPrecision() throws {
        func run(_ baseline: String, change: String = "") throws -> PageDocument {
            let source = #"""
            \documentclass{probe}\makeatletter
            \renewcommand\normalsize{\@setfontsize\normalsize\@xpt{\#(baseline)}}
            \def\ps@probe{\def\@oddhead{\typeout{HEAD=\number\normalbaselineskip}H\hfil}\def\@oddfoot{}}
            \pagestyle{probe}\begin{document}
            \normalsize\typeout{BODY=\number\baselineskip}
            \noindent A\par\noindent B\par\#(change)\clearpage
            \typeout{AFTER=\number\baselineskip}\end{document}
            """#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                     fontProfile: .computerModern, engineProfile: .dvi)
        }
        // Measured by LaTeX before, during, and after the physical page.
        for (value, sp) in [("4.125mm", 769180), ("4,125mm", 769180), ("4.2 MM", 783164),
                            (".413cm", 770102), ("0.165in", 781455), ("11.95bp", 786091),
                            ("1pc", 786432), ("11dd", 771364), ("1cc", 841489),
                            ("786432sp", 786432), ("12", 786432)] {
            let doc = try run(value)
            XCTAssertEqual(doc.messages, ["BODY=\(sp)", "HEAD=\(sp)", "AFTER=\(sp)"], value)
        }
        for bad in ["4.125mm X", "4m m", #"4\p@"#, "1em", "4true mm", "4mm+1pt"] {
            let change = #"\def\normalsize{\@setfontsize\normalsize\@xpt{"# + bad + "}}"
            XCTAssertThrowsError(try run("4.125mm", change: change), bad) {
                XCTAssertTrue(String(describing: $0).contains("redefined normalsize"), "\(bad) \($0)")
            }
        }
    }

    func testTwelvePointPreprintSizeUsesTheDeclaredBaselineAndRejectsExtraWork() throws {
        let normal = #"""
        \def\normalsize{%
          \@setfontsize\normalsize\@xiipt{14pt}%
          \abovedisplayskip 12\p@ \@plus3\p@ \@minus7\p@
          \belowdisplayskip \abovedisplayskip
          \abovedisplayshortskip \z@ plus3\p@
          \belowdisplayshortskip 6.5\p@ \@plus3.5\p@ \@minus3\p@
          \let\@listi\@listI}
        """#
        func run(_ definition: String, robust: Bool) throws -> PageDocument {
            let base = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize"#
            XCTAssertTrue(initial.hasPrefix(base))
            let cls = initial.replacingOccurrences(of: base,
                with: definition + #"\normalsize"# + (robust ? #"\MakeRobust\normalsize"# : ""))
            let src = #"""
            \documentclass{probe}\makeatletter
            \def\ps@badge{\def\@oddhead{H\hfil}\def\@oddfoot{\hfil\thepage\hfil}}
            \newtoks\SavedOutput\SavedOutput=\output\output{\@makecol\@outputpage}
            \begin{document}\thispagestyle{badge}
            \noindent A\par\noindent B\newpage\noindent C\newpage\output\SavedOutput\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "probe.cls": cls],
                maxPasses: 1, fontProfile: .computerModern).document
        }
        for robust in [false, true] {
            let doc = try run(normal, robust: robust)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["HAB1", "C2"])
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [6_571_295, 8_865_055, 9_782_559, 46_220_575])
            XCTAssertEqual(Set(doc.pages.flatMap(\.runs).map(\.sizeSP)), [12 * 65_536])
            XCTAssertThrowsError(try run(#"\def\@xiipt{11}"# + normal, robust: robust)) {
                XCTAssertTrue(String(describing: $0).contains("redefined @xiipt"), "\($0)")
            }
            let changed = normal.dropLast() + #"\typeout{Changed}}"#
            XCTAssertThrowsError(try run(String(changed), robust: robust)) {
                XCTAssertTrue(String(describing: $0).contains("redefined normalsize"), "\($0)")
            }
        }
    }

    func testMarkSnapshotSurvivesTheDetachedFrameAndCallerReturn() throws {
        let doc = try compile("two-marks")
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected("two-marks")["trace"] as! [String])
        XCTAssertTrue(doc.pages[0].runs.filter { $0.role == "header" }.map(\.text).joined().contains("RightA"))
        let repeated = try compile("two-mark-pages")
        XCTAssertEqual(repeated.pages.count, 2)
        XCTAssertEqual(repeated.messages.filter { $0.hasPrefix("OUTER:") }, try expected("two-mark-pages")["trace"] as! [String])
        for (page, mark) in zip(repeated.pages, ["RightA", "RightB"]) {
            XCTAssertTrue(page.runs.filter { $0.role == "header" }.map(\.text).joined().contains(mark))
        }
    }

    func testReaderFramePreservesPaperAndFourFractionalMargins() throws {
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let doc = try compile("main", reader: reader)
                let page = try XCTUnwrap(doc.pages.first)
                XCTAssertEqual(page.widthSP, frame.width)
                XCTAssertEqual(page.heightSP, frame.height)
                XCTAssertEqual(page.runs.first?.xSP, frame.physical(frame.left))
                XCTAssertEqual(page.runs.first?.ySP, frame.physical(frame.top + 10 * 65_536))
            }
        }
    }

    func testStandardOutputReturnsItsFollowingBoxToTheNativePageBuilder() throws {
        let document = try compile("negative/returned-material")
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertTrue(document.pages[1].runs.map(\.text).joined().contains("Returned"))
    }

    func testUnsupportedMaterialAndFrameMutationsRemainExplicit() throws {
        let cases = [
            ("recursive-output", "A standard output page must ship its packed page exactly once"),
            ("changed-head", "Changed physical frame commands"),
            ("local-margin", "Changed physical frame or page style"),
            ("nested-box", "A standard physical page requires an ordinary custom output scope"),
            ("invalid-depth", "Returned native column depth at or below -1000pt"),
            ("box-callback", "Box callbacks"),
            ("measured-once-style", "One-shot page style changes inside custom output"),
            ("legacy-mark-footer", "Legacy running marks inside custom standard output"),
            ("preexisting-drawing-command", "Nonstandard drawing commands in custom standard output"),
            ("preexisting-frame-register", "Nonstandard physical frame registers in custom standard output"),
            ("preexisting-zero-skip", "Nonstandard drawing commands in custom standard output")
        ]
        for (name, diagnostic) in cases {
            XCTAssertThrowsError(try compile("negative/" + name), name) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        }
    }
}
