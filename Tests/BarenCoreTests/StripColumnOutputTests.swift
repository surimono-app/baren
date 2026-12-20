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
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                 fontProfile: .computerModern, engineProfile: engine)
    }

    private func compileStrip(_ body: String, setup: String = "",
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
        return try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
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

    func testUnsupportedStripCannotLoseEitherColumnOrAChangedBox() throws {
        let body = #"\noindent A.\par\noindent B.\par\begin{strip}Wide.\par\end{strip}"#
        _ = try compileStrip(body + #"\noindent Last."#)
        for input in [#"\noindent Left.\par\newpage"# + body, body + #"\setbox\hold@viper=\box\voidb@x X"#,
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
