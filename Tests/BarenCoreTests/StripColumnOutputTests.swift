import XCTest
@testable import BarenCore

final class StripColumnOutputTests: XCTestCase {
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=469pt\textheight=550pt\oddsidemargin=0pt\evensidemargin=0pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
    \newenvironment{figure}{\@float{figure}}{\end@float}
    \twocolumn\flushbottom\pagestyle{empty}
    """#

    private func compile(_ body: String, dispatch: String = StripColumnOutput.dispatch,
                         engine: BarenEngineProfile = .dvi) throws -> PageDocument {
        let source = #"""
        \documentclass{probe}\makeatletter
        \newif\if@lastviper\@lastviperfalse
        \newbox\hold@viper\newbox\@viper
        \mathchardef\@Mv=10005 \savingvdiscards=1
        \def\@outputdblcol{\#(StripColumnOutput.pair)}
        \def\@specialoutput{\#(StripColumnOutput.special)}
        \output\#(dispatch)
        \begin{document}
        \#(body)
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": initial]
        return try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: engine)
    }

    private func checkRuleReplay(_ body: String, engine: BarenEngineProfile) throws {
        // The custom strip routine is available only to the document pass.
        // Exercise the same separator on a replayable kernel pair too.
        let kernel = #"\documentclass{probe}\makeatletter\begin{document}"# + body + #"\end{document}"#
        let project = try ProjectInputs(files: ["main.tex": kernel, "probe.cls": initial])
        let job = EngineJob(project: project, fontProfile: .computerModern,
                            engineProfile: engine, outputProduct: .events)
        var result = try job.run("main.tex")
        let live = try XCTUnwrap(job.renderedDocument)
        var layout = try ParagraphLayout.start(profile: .computerModern)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(live.pages), try encoder.encode(layout.build(result).pages))
        result.events.removeLast()
        var edited = try ParagraphLayout.start(profile: .computerModern)
        XCTAssertThrowsError(try edited.build(result)) {
            XCTAssertTrue(String(describing: $0).contains("editing"), "\($0)")
        }
        XCTAssertEqual(live.pages[0].rules.map(\.fillRGB), [0xff0000])
        let changed = kernel.replacingOccurrences(of: #"\def\set@color{"#, with: #"\def\set@color{\typeout{HOOK}"#)
        XCTAssertNotEqual(changed, kernel)
        for width in ["1pt", "0pt"] {
            let input = changed.replacingOccurrences(of: #"\columnseprule=1pt"#, with: #"\columnseprule="# + width)
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                                                   fontProfile: .computerModern, engineProfile: engine)) {
                XCTAssertTrue(String(describing: $0).contains("color driver"), "\(width) \($0)")
            }
        }
    }

    private func compileStrip(_ body: String, setup: String = "", maxPasses: Int = 1,
                              engine: BarenEngineProfile = .dvi) throws -> PageDocument {
        let dist = try ReferenceTeX.current.distribution()
        let style = dist.appendingPathComponent("tex/latex/sttools/cuted.sty")
        guard let data = try? Data(contentsOf: style),
              DisplayCatalogDigest.sha256(data) == "c5b36722c0e04a4257740233f0fed963a95c4b354fe00d0b4b2c3b737d54e5d5" else {
            throw XCTSkip("Requires the cuted 2.0 reference distribution")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = #"""
        \documentclass[twocolumn]{article}
        \usepackage{cuted}
        \pagestyle{empty}
        \makeatletter
        \#(setup)
        \begin{document}
        \#(body)
        \end{document}
        """#
        try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
        return try Baren.compileProject(entry: "main.tex", root: root, maxPasses: maxPasses,
            texmf: dist, fontProfile: .computerModern, engineProfile: engine).document
    }

    func testFirstColumnSplitsAboveTheStripAndHooksPrecedeFollowingBody() throws {
        let doc = try compileStrip(#"""
        \noindent A\write16{PFX:A=\thepage}\par\noindent B.\par
        \noindent F.\par\noindent G.\par
        \begin{strip}
        \noindent H\write16{PFX:H=\thepage}\par
        \end{strip}
        \ifvoid\hold@viper\errmessage{lost strip}\fi
        \noindent R\write16{PFX:R=\thepage}\par\clearpage
        \ifvoid\hold@viper\else\errmessage{retained strip}\fi
        \noindent End.\par
        """#, setup: #"\preCutedStrip{\vskip2pt}\postCutedStrip{\vskip1pt}"#)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:A=1", "PFX:H=1", "PFX:R=1"])
        let first = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(first.map(\.text).joined(), "AB.F.G.HR")
        let a = try XCTUnwrap(first.first { $0.text == "A" })
        let f = try XCTUnwrap(first.first { $0.text == "F" })
        XCTAssertEqual(f.xSP - a.xSP, 239 * 65_536 + 32_768)
        XCTAssertEqual(a.ySP, f.ySP)
        XCTAssertEqual(first.first { $0.text == "H" }?.ySP, 11_486_495)
        XCTAssertEqual(first.first { $0.text == "R" }?.ySP, 13_255_967)
        XCTAssertEqual(doc.pages.last?.runs.map(\.text).joined(), "End.")
    }

    func testStripDestinationsMoveWithTheirBoxesAndRemainUnique() throws {
        let source = #"""
        \noindent A\pdfdest name {early} xyz\par\noindent B\par
        \begin{strip}\noindent X\pdfdest name {wide} xyz\par\end{strip}
        \noindent C\pdfdest name {late} xyz\par
        """#
        let doc = try compileStrip(source, engine: .pdfTeX)
        let anchors = doc.pages.flatMap(\.anchors)
        XCTAssertEqual(anchors.map(\.id), ["early", "wide", "late"])
        XCTAssertEqual(anchors.map(\.ySP), [8_865_055, 10_568_991, 12_272_927])
        XCTAssertThrowsError(try compileStrip(source.replacingOccurrences(of: "{late}", with: "{early}"),
                                              engine: .pdfTeX)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
        }
    }

    func testStripRegisterCanBeReusedOnNextPageBeforeAFloatPage() throws {
        let doc = try compileStrip(#"""
        \noindent A\par\noindent B\par\begin{strip}X\par\end{strip}
        \noindent C\par\clearpage
        \noindent D\par\noindent E\par\begin{strip}Y\par\end{strip}
        \noindent F\par\clearpage
        \begin{figure*}[p]\noindent T\end{figure*}\clearpage
        \noindent Last.\par
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ABXC", "DEYF", "T", "Last."])
    }

    func testRecordingOrdinaryColumnsDoesNotConsumeInsertions() throws {
        let doc = try compileStrip(#"""
        \markboth{L}{R}
        \noindent A\footnote{Note.}\par
        \begin{figure}[b]\noindent Fig.\end{figure}
        \newpage\noindent B\par
        """#)
        XCTAssertEqual(doc.pages.count, 1)
        let text = doc.pages.flatMap(\.runs).map(\.text).joined()
        for item in ["A", "B", "Fig.", "Note."] {
            XCTAssertEqual(text.components(separatedBy: item).count, 2, text)
        }
    }

    private func checkGlyphs(_ body: String, setup: String = "", _ expected: [(String, x: Int64, y: Int64)],
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let doc = try compileStrip(body, setup: setup)
        XCTAssertEqual(doc.pages.count, 1, file: file, line: line)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).sorted(), expected.map(\.0).sorted(), file: file, line: line)
        for (text, x, y) in expected {
            guard let run = runs.first(where: { $0.text == text }) else { continue }
            // The reference origins are integers after TeX's 1in offset.
            XCTAssertLessThanOrEqual(abs(run.xSP - x), 1, "\(text) x \(run.xSP)", file: file, line: line)
            XCTAssertLessThanOrEqual(abs(run.ySP - y), 1, "\(text) y \(run.ySP)", file: file, line: line)
        }
    }

    // Origins below come from the DVI of LaTeX 2024-11-01 PL2 and cuted 2.0.
    func testSecondColumnStripRebalancesBothColumns() throws {
        let left: Int64 = 4_736_286, right: Int64 = 20_432_158
        let columns = #"\noindent A\par\noindent B\par\newpage\noindent C\par\noindent Dg"#
        let rest = #"\begin{strip}\noindent X\par\end{strip}\noindent E\par\noindent F\par"#
        try checkGlyphs(columns + #"\par "# + rest, [
            ("A", left, 8_865_054), ("B", left, 9_715_201), ("C", left, 11_029_562),
            ("D", right, 8_865_054), ("g", 20_932_781, 8_865_054),
            ("X", left, 11_619_386), ("E", left, 13_323_322), ("F", left, 14_109_754),
        ])
    }

    // The balancing loop compares \@tempdimb, last set by a font size change,
    // with the column height. A stale larger value stretched the left column.
    func testUnevenColumnsBesideAShortPageKeepTheirNaturalSpacing() throws {
        let left: Int64 = 4_736_286, right: Int64 = 20_432_158
        try checkGlyphs(#"\noindent A\par\noindent B\par\noindent C\par"#
            + #"\begin{strip}\noindent X\par\end{strip} \noindent E\par"#, setup: #"\textheight=300pt"#, [
            ("A", left, 8_865_054), ("B", left, 9_651_486), ("C", right, 8_865_054),
            ("X", left, 10_962_206), ("E", left, 12_666_142),
        ])
    }

    func testStripInsideASecondColumnParagraphKeepsItsText() throws {
        let left: Int64 = 4_736_286, right: Int64 = 20_432_158
        try checkGlyphs(#"\noindent A\par\noindent B\par\newpage\noindent C\par\noindent Dg "#
            + #"\begin{strip}\noindent X\par\end{strip} E\par\noindent F\par"#, [
            ("A", left, 8_865_054), ("B", left, 9_678_792), ("C", left, 10_672_756),
            ("D", right, 8_865_054), ("g", 20_932_781, 8_865_054),
            ("X", left, 11_459_188), ("E", left + 218_453, 13_163_124), ("F", left, 13_949_556),
        ])
        try checkGlyphs(#"\noindent A\par\noindent B "#
            + #"\begin{strip}\noindent X\par\end{strip} E\par\noindent F\par"#, [
            ("A", left, 8_865_054), ("B", right, 8_865_054), ("X", left, 10_568_990),
            ("E", left + 218_453, 12_272_926), ("F", left, 13_059_358),
        ])
    }

    func testSecondColumnStripRestoresTheSpacingAtTheOldBreak() throws {
        let letters = "ABCDEFGHIJKLMNOPQRSTUVW"
        let rest = #"\begin{strip}\noindent X\par\end{strip} \noindent Y\par\noindent Z\par"#
        let left: Int64 = 4_736_286, right: Int64 = 20_432_158
        // The end of the environment drops one baseline glue before the
        // package reads the list, so an earlier skip is not visible there.
        let between = lines(letters.prefix(20)) + #"\vskip7pt "# + lines(letters.dropFirst(20))
        for (setup, body) in [("", lines(letters[...])), (#"\raggedbottom"#, lines(letters[...])), ("", between)] {
            var expected = zip(letters.prefix(12), 0...).map { (String($0), x: left, y: 8_865_054 + 786_432 * Int64($1)) }
            let second: [Int64] = [8_865_054, 9_666_050, 10_467_045, 11_268_041, 12_069_036, 12_870_032,
                                   13_671_027, 14_472_023, 15_913_815, 16_714_810, 17_515_806]
            expected += zip(letters.dropFirst(12), second).map { (String($0), x: right, y: $1) }
            expected += [("X", left, 19_154_206), ("Y", left, 20_858_142), ("Z", left, 21_644_574)]
            try checkGlyphs(body + rest, setup: #"\textheight=240pt"# + setup, expected)
        }
        // A paragraph has no such first output and retains the 7pt skip.
        let paragraph = #"\noindent "# + letters.dropFirst(20).map(String.init).joined(separator: #"\par\noindent "#)
        var expected: [(String, x: Int64, y: Int64)] = [
            ("A", left, 8_865_054), ("L", left, 17_521_268), ("M", right, 8_865_054), ("T", right, 14_467_775),
            ("U", right, 15_920_491), ("W", right, 17_521_268), ("X", left, 19_159_668),
            ("Y", left + 218_453, 20_863_604), ("Z", left, 21_650_036),
        ]
        let doc = try compileStrip(lines(letters.prefix(20)) + #"\vskip7pt "# + paragraph
            + #" \begin{strip}\noindent X\par\end{strip} Y\par\noindent Z\par"#, setup: #"\textheight=240pt"#)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).sorted(), (letters + "XYZ").map(String.init))
        for run in doc.pages[0].runs {
            guard let i = expected.firstIndex(where: { $0.0 == run.text }) else { continue }
            let item = expected.remove(at: i)
            XCTAssertLessThanOrEqual(max(abs(run.xSP - item.x), abs(run.ySP - item.y)), 1, run.text)
        }
        XCTAssertTrue(expected.isEmpty)
    }

    func testSecondColumnStripShipsWritesAndDestinationsOnce() throws {
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            func anchor(_ name: String) -> String { engine == .pdfTeX ? #"\pdfdest name {\#(name)} xyz"# : "" }
            let source = #"""
            \noindent A\write16{PFX:A=\thepage}\#(anchor("left"))\par\noindent B\par\newpage
            \noindent C\write16{PFX:C=\thepage}\#(anchor("right"))\par\noindent D\par
            \begin{strip}\noindent X\write16{PFX:X=\thepage}\#(anchor("wide"))\par\end{strip}
            \ifvoid\@leftcolumn\else\errmessage{retained first column}\fi
            \noindent E\write16{PFX:E=\thepage}\#(anchor("after"))\par\newpage
            \noindent F\par\clearpage\noindent G\write16{PFX:G=\thepage}\par
            """#
            let doc = try compileStrip(source, engine: engine)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ABCDXEF", "G"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:A=1", "PFX:C=1", "PFX:X=1", "PFX:E=1", "PFX:G=2"])
            if engine == .pdfTeX {
                XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [["left", "right", "wide", "after"], []])
                XCTAssertThrowsError(try compileStrip(source.replacingOccurrences(of: "{after}", with: "{left}"),
                                                      engine: engine)) {
                    XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
                }
            }
        }
    }

    func testSecondColumnStripReferencesItsNumberedEquation() throws {
        let doc = try compileStrip(#"""
        \noindent A \ref{wide}\par\newpage\noindent B\par
        \begin{strip}\begin{equation}x=y\label{wide}\end{equation}\end{strip}
        \noindent See \ref{wide} on \pageref{wide}.\par
        \begin{equation}u=v\end{equation}
        """#, maxPasses: 4)
        XCTAssertEqual(doc.pages.count, 1)
        let text = doc.pages[0].runs.map(\.text).joined()
        XCTAssertTrue(text.contains("See1on1."), text)
        XCTAssertFalse(text.contains("??"), text)
        // The first number is flush with the full measure, the second with the column.
        let numbers = doc.pages[0].runs.filter { $0.text == ")" }.map(\.xSP)
        XCTAssertEqual(numbers.count, 2, text)
        XCTAssertEqual((numbers.max() ?? 0) - (numbers.min() ?? 0), 239 * 65_536 + 32_768)
    }

    private func lines<S: Sequence>(_ letters: S) -> String where S.Element == Character {
        letters.map { #"\noindent "# + String($0) + #"\par "# }.joined()
    }

    private func checkPages(_ doc: PageDocument, _ expected: [[(Int64, String, [Int64])]],
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(doc.pages.count, expected.count, file: file, line: line)
        for (page, columns) in zip(doc.pages, expected) {
            XCTAssertEqual(page.runs.count, columns.reduce(0) { $0 + $1.1.count }, file: file, line: line)
            for (x, letters, ys) in columns {
                for (letter, y) in zip(letters, ys) {
                    let run = page.runs.first { $0.text == String(letter) }
                    XCTAssertLessThanOrEqual(abs((run?.xSP ?? 0) - x), 1, "\(letter) x", file: file, line: line)
                    XCTAssertLessThanOrEqual(abs((run?.ySP ?? 0) - y), 1, "\(letter) y", file: file, line: line)
                }
            }
        }
    }

    // A column can be overfull by one line when the strip begins. The first
    // penalty fires the earlier break, and the room below the strip decides
    // whether text continues there, beside it or on the next page.
    func testStripNearTheEndOfAPageLeavesTheColumnsOfTheOriginalOutput() throws {
        let left: Int64 = 4_736_286, right: Int64 = 20_432_158
        let letters = "ABCDEFGHIJKLMNOPQRST"
        let rest = #"\begin{strip}\noindent X\par\end{strip} \noindent Y\par\noindent Z\par"#
        func column(_ count: Int, step: Int64 = 786_432) -> [Int64] { (0..<Int64(count)).map { 8_865_054 + step * $0 } }
        for (count, pages) in [
            (16, [[(left, "ABCDEFGHIXYZ", column(9) + [16_401_694, 18_105_630, 18_892_062]),
                   (right, "JKLMNOP", [8_865_054, 9_834_987, 10_804_920, 11_774_852, 12_744_785, 13_714_718, 15_156_510])]]),
            (18, [[(left, "ABCDEFGHIJX", column(10) + [17_188_126]),
                   (right, "KLMNOPQRYZ", [8_865_054, 9_804_403, 10_743_753, 11_683_102, 12_622_451, 14_064_243,
                                          15_003_593, 15_942_942, 18_892_062, 19_678_494])]]),
            (20, [[(left, "ABCDEFGHIJKX", column(11) + [17_974_558]),
                   (right, "LMNOPQRST", [8_865_054, 9_782_558, 10_700_062, 11_617_566, 13_059_358, 13_976_862,
                                         14_894_366, 15_811_870, 16_729_374])],
                  [(left, "YZ", column(2))]]),
        ] as [(Int, [[(Int64, String, [Int64])]])] {
            checkPages(try compileStrip(lines(letters.prefix(count)) + rest, setup: #"\textheight=180pt"#), pages)
        }
    }

    func testStripThatDoesNotFitContinuesOnTheNextPage() throws {
        let left: Int64 = 4_736_286, right: Int64 = 20_432_158
        let body = lines("ABCDEFGH") + #"\begin{strip}"# + lines("abcdefghijkl")
            + #"\write16{PFX:end=\thepage}\label{end}\end{strip} \noindent Y\par\noindent Z\par"#
        let doc = try compileStrip(body, setup: #"\textheight=180pt"#)
        let columns: [Int64] = [8_865_054, 9_673_331, 10_481_609, 11_289_886]
        checkPages(doc, [
            [(left, "ABCDabcdefghij", columns + (0..<10).map { 12_928_286 + 786_432 * $0 }), (right, "EFGH", columns)],
            [(left, "klYZ", [8_664_805, 9_451_237, 11_155_173, 11_941_605])],
        ])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:end=2"])
        XCTAssertThrowsError(try compileStrip(#"\begin{figure}[p]F\end{figure}"# + body, setup: #"\textheight=180pt"#)) {
            XCTAssertTrue(String(describing: $0).contains("strip"), "\($0)")
        }
    }

    // No first column follows the split on this sheet. The heading keeps the
    // mark of the earlier one, and the divider covers the empty pair.
    func testSplitStripKeepsTheHeadingMarkAndTheColumnRule() throws {
        let body = #"\pagestyle{headings}\noindent A\markright{p}\par "# + lines("BCDEFGHIJKLMNOPQ")
            + #"\noindent R\markright{q}\par \begin{strip}"# + lines("abcdefgh") + #"\end{strip} \noindent Y\par\noindent Z\par"#
        let doc = try compileStrip(body, setup: #"\textheight=180pt\columnseprule=1pt"#)
        XCTAssertEqual(doc.pages.map { page in page.runs.filter { $0.ySP < 8_000_000 }.map(\.text) }, [["p", "1"], ["q", "2"]])
        let rules = doc.pages.map { $0.rules.filter { $0.widthSP == 65_536 } }
        XCTAssertEqual(rules.map { $0.map(\.heightSP) }, [[7_340_032, 3_473_408], [8_171_976]])
        // Rules use TeX's 1in origin rounded up to 4736287sp.
        XCTAssertTrue(rules.joined().allSatisfy { $0.xSP == 20_071_711 })
        XCTAssertEqual(rules.map { $0.map { $0.ySP + $0.heightSP } }, [[15_549_727, 23_545_119], [20_071_711]])
    }

    func testStripReportsLayoutsThatThePackagePrintsIncorrectly() throws {
        let strip = #"\begin{strip}\noindent X\par\end{strip} \noindent Y\par"#
        let tall = #"\begin{strip}"# + lines("abcdefghijkl") + #"\end{strip} \noindent Y\par"#
        let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZABCDE"
        _ = try compileStrip(lines("AB") + strip)
        for (setup, body) in [
            // The line after the second column would disappear.
            ("", lines(letters) + strip),
            // The first column ends in a fill and would be printed twice.
            ("", lines("AB") + #"\newpage"# + lines("CDEFGH") + tall),
            ("", #"\noindent A\footnote{Note.}\par"# + strip),
        ] {
            XCTAssertThrowsError(try compileStrip(body, setup: #"\textheight=180pt"# + setup)) {
                XCTAssertTrue(String(describing: $0).lowercased().contains("strip"), "\($0)")
            }
        }
    }

    // The layout still holds the first column here, so its box register is
    // empty. The original output would take the other branch.
    func testHeldFirstColumnIsNotReadAsEmptyBesideAStrip() throws {
        // It is really empty while the first column is being built.
        let strip = #"\begin{strip}\noindent\content\par\end{strip} \noindent E\par"#
        let test = #"\ifvoid\@leftcolumn\def\content{X}\else\def\content{Y}\fi "#
        let first = try compileStrip(#"\noindent A\par"# + test + strip)
        XCTAssertEqual(first.pages.flatMap(\.runs).map(\.text).joined(), "AXE")
        let columns = #"\def\content{X}\noindent A\par\noindent B\par\newpage\noindent C\par\noindent D\par "#
        let alias = #"{\let\saved\@leftcolumn\let\@leftcolumn\relax\ifvoid\saved X\else Y\fi}"#
        let changed = #"\begingroup\output={}\ifvoid\@leftcolumn\gdef\content{X}\else\gdef\content{Y}\fi\endgroup "#
        let older = #"\begingroup\setbox\@leftcolumn\hbox{Z}"# + columns
            + #"\ifhbox\@leftcolumn\gdef\content{X}\else\gdef\content{Y}\fi\endgroup "#
        for body in [columns + test + strip, columns + changed + strip, older + strip, columns + #"\def\content{"# + alias + "}" + strip,
                     columns + #"\def\content{\the\ht\@leftcolumn}"# + strip,
                     columns + #"\def\content{\copy\@leftcolumn}"# + strip] {
            XCTAssertThrowsError(try compileStrip(body)) {
                XCTAssertTrue(String(describing: $0).contains("Access to the first column"), "\($0)")
            }
        }
        // An earlier page does not matter to a later strip.
        let later = try compileStrip(columns + test + #"\clearpage "# + columns + strip)
        XCTAssertEqual(later.pages.map { $0.runs.map(\.text).joined() }, ["ABCD", "ABCDXE"])
    }

    func testSplitStripContinuesInTheOutputThatShippedItsPage() throws {
        let body = lines("ABCDEFGH") + #"\begin{strip}"# + lines("abcdefghijkl") + #"\end{strip} \noindent Y\par"#
        let doc = try compileStrip(body, setup: #"""
        \textheight=180pt \let\originaladdviper\@addviper
        \def\@addviper{\typeout{D=\the\deadcycles}\originaladdviper}
        """#)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("D=") }, ["D=3", "D=0"])
    }

    func testDisabledDiscardsBesideASecondColumnStripAreReported() throws {
        let columns = #"\noindent A\par\noindent B\par\newpage\noindent C\par\noindent D\par"#
        let strip = #"\begin{strip}\noindent X\par\end{strip} \noindent E\par"#
        // Nothing was discarded before a strip in the first column.
        _ = try compileStrip(#"\noindent A\par"# + strip, setup: #"\savingvdiscards=0"#)
        for (setup, body) in [
            (#"\savingvdiscards=0"#, columns + strip),
            ("", #"\savingvdiscards=0 "# + columns + #"\savingvdiscards=1 "# + strip),
            ("", #"{\savingvdiscards=0 "# + columns + "}" + strip),
        ] {
            XCTAssertThrowsError(try compileStrip(body, setup: setup)) {
                XCTAssertTrue(String(describing: $0).contains("vertical discards"), "\($0)")
            }
        }
    }

    func testSecondColumnStripAtTheEndOfTheDocumentKeepsEveryLine() throws {
        let doc = try compileStrip(#"\noindent Left.\par\newpage\noindent A.\par\noindent B.\par\begin{strip}Wide.\par\end{strip}"#)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "Left.A.B.Wide.")
    }

    // The label, the number and both writes cross the split with their lines.
    func testNumberedEquationsKeepTheirPagesInASplitStrip() throws {
        let body = lines("ABCDEFGH") + #"\begin{strip}"# + lines("abcd")
            + #"\begin{equation}p\label{one}\write16{PFX:one=\thepage}\end{equation}"# + lines("efghij")
            + #"\begin{equation}q\label{two}\write16{PFX:two=\thepage}\end{equation}\end{strip} "#
            + #"\noindent See \ref{one}/\pageref{one} \ref{two}/\pageref{two}.\par"#
        let doc = try compileStrip(body, setup: #"\textheight=180pt"#, maxPasses: 4)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }.suffix(2), ["PFX:one=1", "PFX:two=2"])
        let pages = doc.pages.map { $0.runs.map(\.text).joined() }
        XCTAssertEqual(pages.map { $0.components(separatedBy: "(1)").count - 1 }, [1, 0], "\(pages)")
        XCTAssertEqual(pages.map { $0.components(separatedBy: "(2)").count - 1 }, [0, 1], "\(pages)")
        XCTAssertTrue(pages[1].contains("See1/12/2."), pages[1])
    }

    func testUnsupportedStripCannotLoseEitherColumnOrAChangedBox() throws {
        let body = #"\noindent A.\par\noindent B.\par\begin{strip}Wide.\par\end{strip}"#
        _ = try compileStrip(body + #"\noindent Last."#)
        for input in [body + #"\setbox\hold@viper=\box\voidb@x X"#,
                      body + #"\global\ht\hold@viper=1pt X"#, body + #"\par"# + body] {
            XCTAssertThrowsError(try compileStrip(input)) {
                XCTAssertTrue(String(describing: $0).lowercased().contains("strip"), "\($0)")
            }
        }
    }

    func testOrdinaryPairsPreserveDeferredWritesAndColumnOrder() throws {
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(#"""
            \noindent A\write16{LEFT=\thepage}\newpage
            \noindent B\write16{RIGHT=\thepage}\clearpage
            \noindent C\write16{NEXT=\thepage}\par
            """#, engine: engine)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"])
            XCTAssertEqual(doc.messages, ["LEFT=1", "RIGHT=1", "NEXT=2"])
            let first = try XCTUnwrap(doc.pages.first)
            let right = try XCTUnwrap(first.runs.last), left = try XCTUnwrap(first.runs.first)
            XCTAssertEqual(right.xSP - left.xSP, 239 * 65_536 + 32_768)
        }
    }

    func testFloatAndClearPageUseTheStandardColumnWhenNoStripIsPending() throws {
        let doc = try compile(#"""
        \noindent A\par
        \begin{figure}[h]F\write16{HERE=\thepage}\end{figure}
        \noindent B\par\clearpage\noindent C
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AFB", "C"])
        XCTAssertTrue(doc.messages.contains("HERE=1"))
    }

    func testInvisibleDividerDoesNotPublishTheOrderOfDeferredWrites() throws {
        let driver = #"""
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \def\default@color{gray 0}\let\current@color\default@color
        """#
        let body = #"\noindent A\write16{LEFT=\thepage}\newpage\noindent B"#
        for profile in [BarenEngineProfile.standard, .dvi] {
            let doc = try compile(driver + body, engine: profile)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.runs.map(\.text), ["A", "B"])
            XCTAssertTrue(page.rules.isEmpty)
            XCTAssertNil(page.paintOrder)
            XCTAssertEqual(doc.messages.filter { $0 == "LEFT=1" }.count, 1)
            let explicit = try compile(driver + body + #"\special{color push gray 0}C\special{color pop}"#, engine: profile)
            XCTAssertNotNil(explicit.pages.first?.paintOrder)
            XCTAssertEqual(explicit.pages.first?.runs.last?.fillRGB, 0)
        }
    }

    func testStandardProfileValidatesScopedDVIInkAtColumnBreaks() throws {
        let driver = #"""
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \def\default@color{gray 0}\let\current@color\default@color
        """#
        let body = #"""
        \noindent\special{color push rgb 0 0 1}A\newpage
        \noindent B\special{color pop}\clearpage
        \noindent C
        """#
        for profile in [BarenEngineProfile.standard, .dvi] {
            let red = #"\def\default@color{rgb 1 0 0}\columnseprule=1pt "#
            try checkRuleReplay(driver + red + body, engine: profile)
            let colored = try compile(driver + red + body, engine: profile)
            XCTAssertEqual(colored.pages[0].rules.map(\.fillRGB), [0xff0000])
            let black = try compile(driver + #"\columnseprule=1pt "# + body, engine: profile)
            XCTAssertEqual(black.pages[0].rules.map(\.fillRGB), [0])
            XCTAssertEqual(black.pages.flatMap(\.runs).map(\.fillRGB), [255, 255, nil])
            XCTAssertEqual(colored.pages.flatMap { $0.runs.map(\.fillRGB) }, [255, 255, nil])
            let gray = #"\def\default@color{gray 0.5}\columnseprule=1pt "#
            let exact = try compile(driver + gray + body, engine: profile)
            XCTAssertEqual(exact.pages[0].rules.first?.fillRGBComponents?.red, 0.5)
        }
        let pdf = #"""
        \chardef\main@pdfcolorstack=0\def\@pdfcolorstack{\main@pdfcolorstack}
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color}
        \def\reset@color{\pdfcolorstack\@pdfcolorstack pop\relax}
        \def\default@color{1 0 0 rg 1 0 0 RG}\columnseprule=1pt
        \noindent\pdfcolorstack0 push{0 0 1 rg 0 0 1 RG}A\newpage
        \noindent B\pdfcolorstack0 pop\clearpage\noindent C
        """#
        try checkRuleReplay(pdf, engine: .pdfTeX)
        let painted = try compile(pdf, engine: .pdfTeX)
        XCTAssertEqual(painted.pages[0].rules.map(\.fillRGB), [0xff0000])
        XCTAssertEqual(painted.pages.flatMap(\.runs).map(\.fillRGB), [255, 255, nil])
        let unruled = try compile(driver + #"""
        \columnseprule=0pt
        \noindent\special{ps: 1 0 0 setrgbcolor}A\newpage
        \noindent B\clearpage
        """#)
        XCTAssertTrue(unruled.pages[0].rules.isEmpty)
        XCTAssertEqual(unruled.pages.flatMap(\.runs).map(\.fillRGB), [0xff0000, nil])
        let reference = try compile(driver + body)
        let result = try compile(driver + body, engine: .standard)
        XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"])
        let colors = result.pages.flatMap { $0.runs.map(\.fillRGB) }
        XCTAssertEqual(colors, [255, 255, nil])
        XCTAssertEqual(colors, reference.pages.flatMap { $0.runs.map(\.fillRGB) })
        XCTAssertEqual(result.pages.flatMap { $0.runs.map(\.xSP) }, reference.pages.flatMap { $0.runs.map(\.xSP) })
        XCTAssertEqual(result.pages.flatMap { $0.runs.map(\.ySP) }, reference.pages.flatMap { $0.runs.map(\.ySP) })
        for change in [#"\def\reset@color{}"#, #"\def\set@color{\special{color push gray 0}}"#,
                       #"\def\default@color{unknown}"#, #"\let\special\relax"#] {
            XCTAssertThrowsError(try compile(driver + change + #"\noindent A\clearpage B"#, engine: .standard)) {
                XCTAssertTrue(String(describing: $0).contains("strip"), "\(change) \($0)")
            }
        }
        XCTAssertThrowsError(try compile(driver + #"\noindent A\clearpage B"#, engine: .pdfTeX)) {
            XCTAssertTrue(String(describing: $0).contains("strip"), "\($0)")
        }
        let extended = #"""
        \def\XC@default@color{D}\let\XC@bcolor\relax\let\XC@ecolor\relax
        \let\XC@mcolor\relax
        \def\XC@display{\XC@bcolor\XC@mcolor\set@color\XC@ecolor\ignorespaces}
        \protected\def\normalcolor{\let\current@color\default@color
          \let\XC@current@color\XC@default@color\XC@display}
        """#
        for profile in [BarenEngineProfile.standard, .dvi] {
            let plain = try compile(driver + extended + body, engine: profile)
            XCTAssertEqual(plain.pages.flatMap { $0.runs.map(\.fillRGB) }, colors)
            for hook in [#"\def\XC@mcolor{\typeout{HOOK}}"#, #"\def\XC@bcolor{\global\let\foo\relax}"#,
                         #"\def\XC@ecolor{EDIT}"#, #"\def\ignorespaces{EDIT}"#,
                         #"\def\XC@display{\XC@bcolor EDIT\XC@mcolor\set@color\XC@ecolor\ignorespaces}"#] {
                XCTAssertThrowsError(try compile(driver + extended + hook + body, engine: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("implicit column color"), "\(hook) \($0)")
                }
            }
        }
    }

    func testStandardStripChecksTheSelectedBranchOfAnExtendedColorReset() throws {
        let dvi = #"""
        \def\default@color{gray 0}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        """#
        let pdf = #"""
        \chardef\main@pdfcolorstack=0\def\@pdfcolorstack{\main@pdfcolorstack}
        \def\set@color{\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color}
        \def\reset@color{\pdfcolorstack\@pdfcolorstack pop\relax}
        \def\default@color{0 g 0 G}
        """#
        let extended = #"""
        \protected\def\normalcolor{\let\current@color\default@color
          \let\XC@current@color\XC@default@color\XC@display}
        \def\XC@default@color{D}\let\XC@bcolor\relax\let\XC@mcolor\relax\let\XC@ecolor\relax
        \def\XC@let@cN#1{\expandafter\let\csname#1\endcsname}
        \def\XC@display{\XC@bcolor\XC@let@cN{\string\color@.}\XC@current@color
          \ifnum\checkcolor>2 \typeout{CHANGED}\fi\XC@mcolor\set@color\XC@ecolor\ignorespaces}
        """#
        let body = #"\noindent A\newpage\noindent B\clearpage\noindent C"#
        for profile in [BarenEngineProfile.dvi, .standard, .pdfTeX] {
            let setup = (profile == .pdfTeX ? pdf : dvi) + extended
            let result = try compile(setup + #"\def\checkcolor{0}"# + body, engine: profile)
            XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"])
            for active in [#"\def\checkcolor{3}"#, #"\def\checkcolor{\ifhmode\ifinner3\else0\fi\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\lastnodetype=11 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\gluestretchorder\lastskip=1 3\else0\fi}"#,
                           #"\def\checkcolor{\ifdim\gluestretch\lastskip=1pt 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\currentgrouplevel>2 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\currentiflevel>2 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\currentiftype=0 3\else0\fi}"#,
                           #"\let\branch\currentifbranch\def\checkcolor{\ifnum\branch=1 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\inputlineno>1 3\else0\fi}"#] {
                XCTAssertThrowsError(try compile(setup + active + body, engine: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("implicit column color"), "\(active) \($0)")
                }
            }
        }
    }

    func testStandardStripCannotBorrowADVIPrologueColor() throws {
        let text = #"""
        \begingroup\catcode37=12 \gdef\percent{%}\endgroup
        \immediate\openout8=main.xcp
        \immediate\write8{\percent!}
        \immediate\write8{TeXDict begin}
        \immediate\write8{/XC@blueMatte{0 0 1}XCrgb}
        \immediate\write8{end}
        \immediate\closeout8
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \def\default@color{XC@blueMatte}
        \noindent A\clearpage B
        """#
        let headers = #"\AtBeginDvi{\special{header=xcolor.pro}\special{header=\jobname.xcp}}"#
        let doc = try compile(headers + #"\columnseprule=1pt "# + text)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertEqual(doc.pages[0].rules.map(\.fillRGB), [255])
        XCTAssertThrowsError(try compile(text)) {
            XCTAssertTrue(String(describing: $0).contains("Incomplete xcolor prologue"), "\($0)")
        }
        XCTAssertThrowsError(try compile(text, engine: .standard)) {
            XCTAssertTrue(String(describing: $0).contains("strip"), "\($0)")
        }
    }

    func testChangedDispatchStaysCustomAndLateChangesCannotDisappear() {
        let changed = StripColumnOutput.dispatch.replacingOccurrences(of: #"\@opcol"#, with: #"\typeout{EDIT}\@opcol"#)
        XCTAssertThrowsError(try compile("A", dispatch: changed))
        for change in [#"\def\@specialoutput{\typeout{EDIT}}"#, #"\let\@outputdblcol\relax"#,
                       #"\@lastvipertrue"#, #"\def\@lastviperfalse{\typeout{EDIT}}"#,
                       #"\setbox\@viper=\vbox{X}"#, #"\setbox\hold@viper=\vbox{X}"#,
                       #"\let\@viper\hold@viper"#, #"\mathchardef\@Mv=10004"#,
                       #"\def\@combinedblfloats{\typeout{EDIT}}"#] {
            XCTAssertThrowsError(try compile(#"\noindent A\par "# + change + #"\clearpage B"#), change) {
                XCTAssertTrue(String(describing: $0).contains("strip"), "\(change) \($0)")
            }
        }
        for value in [-10_004, -10_005] {
            XCTAssertThrowsError(try compile(#"\noindent A\par\penalty\#(value)\relax"#)) {
                XCTAssertTrue(String(describing: $0).contains("special output penalty \(value)"), "\($0)")
            }
        }
        XCTAssertThrowsError(try compile(#"\def\@makecol{}\noindent A"#)) {
            XCTAssertTrue(String(describing: $0).contains("makecol"), "\($0)")
        }
    }
}
