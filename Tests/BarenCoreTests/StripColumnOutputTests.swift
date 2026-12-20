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
