// TeX protocol adapted under LPPL-1.3c-or-later. See Notices/Line-number-output.md.
import Foundation
import XCTest
@testable import BarenCore

final class LineNumberOutputTests: XCTestCase {
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{empty}
    """#

    private let fixture = #"""
    \documentclass{probe}\makeatletter
    \newcount\linenopenalty\linenopenalty=-100000
    \mathchardef\linenopenaltypar=32000
    \mathchardef\@Mllbcodepen=11111 \mathchardef\@Mppvacodepen=11112
    \let\@@@par\@@par \def\@LN@nobreaktrue{\let\if@nobreak\iftrue}
    \let\@LN@maybe@normalLineNumber\relax
    \let\SavedPrimitive\output\newtoks\output\let\@LN@output\output
    \output=\expandafter{\the\SavedPrimitive}
    \SavedPrimitive={\LineNoTest\if@tempswa\ifnum\outputpenalty=-\@Mllbcodepen
      \WriteLineNo\else\ifnum\outputpenalty=-\@Mppvacodepen
      \PassVadjustList\else\LineNoLaTeXOutput\fi\fi\else\MakeLineNo\fi}
    \def\LineNoTest{\let\@@par\@@@par\ifnum\interlinepenalty<-\linenopenaltypar
      \advance\interlinepenalty-\linenopenalty\@LN@nobreaktrue\fi
      \@tempswatrue\ifnum\outputpenalty>-\linenopenaltypar\else
      \ifnum\outputpenalty>-188000\relax\@tempswafalse\fi\fi}
    \def\LineNoLaTeXOutput{\ifnum\holdinginserts=\thr@@\global\holdinginserts-\thr@@
      \unvbox\@cclv\ifnum\outputpenalty=\@M\else\penalty\outputpenalty\fi
      \else\if@twocolumn\let\@makecol\@LN@makecol\fi\the\@LN@output
      \ifnum\holdinginserts=-\thr@@\global\holdinginserts\thr@@\fi\fi}
    \let\@LN@orig@makecol\@makecol
    \def\@LN@makecol{\@LN@orig@makecol\setbox\@outputbox\vbox{%
      \boxmaxdepth\@maxdepth\protected@write\@auxout{}{%
      \string\@LN@col{\if@firstcolumn1\else2\fi}}\box\@outputbox}}
    \newcount\LineCount
    \def\MakeLineNo{\@LN@maybe@normalLineNumber\boxmaxdepth\maxdimen
      \setbox\z@\vbox{\unvbox\@cclv}\@tempdima\dp\z@\unvbox\z@
      \global\advance\LineCount\@ne
      \setbox\@tempboxa\hbox{\the\LineCount}\ht\@tempboxa\z@
      \dp\@tempboxa\@tempdima\nointerlineskip\kern-\@tempdima\box\@tempboxa}
    \def\WriteLineNo{\unvbox\@cclv
      \protected@write{16}{}{PFX:label=\the\LineCount/\thepage}}
    \def\PassVadjustList{\unvbox\@cclv\global\advance\LineCount 2\relax}
    \begin{document}
    """#

    private func compile(_ body: String, profile: BarenEngineProfile = .dvi) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": fixture + "\n" + body + #"\end{document}"#,
                                                      "probe.cls": initial], fontProfile: .computerModern,
                          engineProfile: profile)
    }

    func testRunningPDFLinkIncludesTheHboxReturnedBetweenLines() throws {
        let body = #"""
        \pdflinkmargin1pt\interlinepenalty=-100000\clubpenalty=0\widowpenalty=0
        \noindent \pdfdest name{here} xyz X\par
        \noindent A \pdfstartlink attr{/Border[0 0 0]/H/I/C[1 0 0]}goto name{here}\relax
        B\hfil\break C\hfil\break D\pdfendlink Z\par
        """#
        let document = try compile(body, profile: .pdfTeX)
        let page = try XCTUnwrap(document.pages.first)
        let links = try XCTUnwrap(page.pdfLinks)
        XCTAssertEqual(links.map(\.target), Array(repeating: "here", count: 5))
        let margin: Int64 = 65_536
        for (index, digit) in [(1, "1"), (3, "2")] {
            let number = try XCTUnwrap(page.runs.first { $0.text == digit })
            let area = try XCTUnwrap(links.dropFirst(index).first)
            XCTAssertEqual(area.leftSP, number.xSP - margin)
            XCTAssertEqual(area.rightSP, number.xSP + number.advanceSP + margin)
            XCTAssertEqual(area.topSP, number.ySP - margin)
            XCTAssertEqual(area.bottomSP, number.ySP + margin)
            XCTAssertEqual(area.appearance, links.first?.appearance)
        }
    }

    func testRunningLinkDistinguishesAnEmptyBoxFromAnUnpaintedList() throws {
        let body = #"""
        \pdflinkmargin1pt
        \def\WriteLineNo{\unvbox\@cclv\nointerlineskip\hbox{\kern0pt}}
        \noindent\pdfdest name{here} xyz X\par
        \noindent A \pdfstartlink attr{/Border[0 0 0]/H/I/C[1 0 0]}goto name{here}\relax
        B\vadjust{\penalty-11111}\hfil\break C\pdfendlink Z\par
        """#
        let page = try XCTUnwrap(compile(body, profile: .pdfTeX).pages.first)
        let links = try XCTUnwrap(page.pdfLinks)
        XCTAssertEqual(links.count, 3)
        let area = try XCTUnwrap(links.dropFirst().first)
        XCTAssertEqual(area.rightSP - area.leftSP, 2 * 65_536)
        XCTAssertEqual(area.bottomSP - area.topSP, 2 * 65_536)
        // Measured with pdfTeX. A box containing a zero kern or a glue
        // still creates a third rectangle. A void list gives only two.
        for (material, count) in [(#"\hbox{}"#, 2), (#"\hbox{\hfil}"#, 3), (#"\vbox{}"#, 2)] {
            let input = body.replacingOccurrences(of: #"\hbox{\kern0pt}"#, with: material)
            XCTAssertEqual(try compile(input, profile: .pdfTeX).pages.first?.pdfLinks?.count, count, material)
        }
        let noMargin = body.replacingOccurrences(of: #"\pdflinkmargin1pt"#, with: #"\pdflinkmargin0pt"#)
        let zero = try XCTUnwrap(compile(noMargin, profile: .pdfTeX).pages.first?.pdfLinks)
        XCTAssertEqual(zero.map(\.zeroAreaContinuation), [nil, true, nil])
        let marker = try XCTUnwrap(zero.dropFirst().first)
        XCTAssertEqual(marker.leftSP, marker.rightSP)
        XCTAssertEqual(marker.topSP, marker.bottomSP)
        XCTAssertTrue(try XCTUnwrap(marker.mapEdges { $0 / 2 }.zeroAreaContinuation))
        for (material, width, height) in [(#"\kern7pt"#, 7, 0), (#"\vrule height5pt depth0pt width0pt"#, 0, 5)] {
            let input = noMargin.replacingOccurrences(of: #"\kern0pt"#, with: material)
            let edges = try XCTUnwrap(compile(input, profile: .pdfTeX).pages.first?.pdfLinks)
            XCTAssertEqual(edges.map(\.zeroAreaContinuation), [nil, true, nil])
            let rect = try XCTUnwrap(edges.dropFirst().first)
            XCTAssertEqual(rect.rightSP - rect.leftSP, Int64(width) * 65_536)
            XCTAssertEqual(rect.bottomSP - rect.topSP, Int64(height) * 65_536)
        }
        let closed = body.replacingOccurrences(of: #"B\vadjust"#, with: #"B\pdfendlink\vadjust"#)
            .replacingOccurrences(of: #"C\pdfendlink"#, with: "C")
        XCTAssertEqual(try compile(closed, profile: .pdfTeX).pages.first?.pdfLinks?.count, 1)
    }

    func testLinesReturnTheHeldColumnAndWriteOnceAtShipout() throws {
        let body = #"""
        \noindent Ag\write16{PFX:body=\if@tempswa yes\else no\fi}\par\penalty-32000
        \noindent B\vadjust{\penalty-11111}\vadjust{\penalty-11112}\par\penalty-32000
        \typeout{PFX:returned=\the\LineCount}
        \setcounter{page}{7}\newpage
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try compile(body, profile: profile)
            XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["Ag1B4"])
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:returned=4", "PFX:body=yes", "PFX:label=1/7"])
            let runs = try XCTUnwrap(result.pages.first?.runs)
            guard runs.count == 5 else { return XCTFail("Missing body or number") }
            XCTAssertEqual(runs[0].ySP, runs[2].ySP)
            XCTAssertEqual(runs[3].ySP, runs[4].ySP)
        }
    }

    func testLineCallbackSeesThePageThatReceivedTheOverflowingLine() throws {
        let timed = fixture.replacingOccurrences(of: #"\global\advance\LineCount"#,
            with: #"\typeout{PFX:line=\thepage}\global\advance\LineCount"#)
        let line = #"\noindent A\par\penalty-32000\penalty0 "#
        let input = timed + "\n" + String(repeating: line, count: 4) + #"\end{document}"#
        let short = initial.replacingOccurrences(of: "550pt", with: "34pt")
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": short],
                                    fontProfile: .computerModern)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A1A2A3", "A4"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:line=1", "PFX:line=1", "PFX:line=1", "PFX:line=2"])
    }

    func testEachLinePassObservesMarksInTheReturnedPrefix() throws {
        let timed = fixture.replacingOccurrences(of: #"\global\advance\LineCount"#,
            with: #"\typeout{PFX:\topmark/\firstmark/\botmark}\global\advance\LineCount"#)
        let body = #"""
        \noindent A\mark{a}\par\penalty-32000
        \noindent B\mark{b}\par\penalty-32000
        \newpage
        \noindent C\mark{c}\par\penalty-32000
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": timed + "\n" + body, "probe.cls": initial],
                                    fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:/a/a", "PFX:a/a/b", "PFX:b/c/c"])
    }

    func testColumnTagsPrecedeTheirDelayedWrites() throws {
        let columns = initial.replacingOccurrences(of: #"\onecolumn"#, with: #"\twocolumn"#)
        let body = #"""
        \noindent A\protected@write\@auxout{}{\string\text{left}}\par\penalty-32000\newpage
        \noindent B\protected@write\@auxout{}{\string\text{right}}\par\penalty-32000
        \end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": fixture + "\n" + body, "probe.cls": columns],
            maxPasses: 1, fontProfile: .computerModern)
        XCTAssertEqual(result.document.pages.map { $0.runs.map(\.text).joined() }, ["A1B2"])
        XCTAssertEqual(result.auxiliary.files["main.aux"],
                       "\\@LN@col{1}\n\\text{left}\n\\@LN@col{2}\n\\text{right}\n")
    }

    func testChangedDispatchOrPrefixCannotLoseTheRealColumn() throws {
        for change in [#"\def\LineNoTest{\@tempswafalse}"#, #"\output={\shipout\box255}"#,
                       #"\def\LineNoLaTeXOutput{\shipout\box255}"#, #"\mathchardef\linenopenaltypar=31000"#,
                       #"\def\MakeLineNo{\setbox0=\box255}"#, #"\everyvbox{\kern1pt}"#] {
            XCTAssertThrowsError(try compile(change + #"\noindent A\par\penalty-32000"#)) {
                XCTAssertTrue(String(describing: $0).contains("line-number"), "\(change): \($0)")
            }
        }
    }

    func testCustomActionCannotInspectOrDetachTheHeldPrefix() throws {
        for command in [#"\setbox0\lastbox"#, #"\unskip"#, #"\unkern"#, #"\unpenalty"#,
                        #"\count0=\lastnodetype"#, #"\count0=\lastpenalty"#, #"\dimen0=\lastkern"#, #"\skip0=\lastskip"#] {
            let body = #"\def\WriteLineNo{\unvbox\@cclv "# + command + #"}\noindent A\par\penalty-11111"#
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains("held line-number column"), "\(command): \($0)")
            }
        }
    }

    func testMeasuredPrefixRestoresDepthAndKeepsItsOwnTailAccessible() throws {
        let start = #"\global\advance\LineCount"#
        func run(_ hook: String) throws -> PageDocument {
            let timed = fixture.replacingOccurrences(of: start, with: hook + start)
            let body = #"\setbox0=\hbox{T}\noindent g\par\penalty-32000\end{document}"#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": timed + "\n" + body, "probe.cls": initial],
                                     fontProfile: .computerModern)
        }
        let doc = try run(#"\typeout{PFX:\ifvoid0 empty\else full\fi/\number\@tempdima}\kern1pt\unkern\setbox0\vbox{\unskip}"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:empty/127431"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["g1"])
        XCTAssertThrowsError(try run(#"\unskip"#)) {
            XCTAssertTrue(String(describing: $0).contains("held line-number column"), String(describing: $0))
        }
        let delimited = fixture.replacingOccurrences(of: #"\def\MakeLineNo{"#, with: #"\def\MakeLineNo\fi{"#)
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: [
            "main.tex": delimited + "\n" + #"\noindent g\par\penalty-32000\end{document}"#,
            "probe.cls": initial], fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("line-number column prefix"), String(describing: $0))
        }
    }

    func testPageResetLocallyDisablesLineNumbersWithOrWithoutEquationReset() throws {
        let setup = #"""
        \newif\ifLineNumbers
        \def\nolinenumbers{\LineNumbersfalse\let\@@par\@@@par
          \ifx\@par\linenumberpar\let\@par\@@@par\fi
          \ifx\par\linenumberpar\let\par\@@@par\fi}
        \edef\@arrayparboxrestore{\noexpand\ifLineNumbers\noexpand\nolinenumbers\noexpand\fi
          \unexpanded\expandafter{\@arrayparboxrestore}}
        """#
        let equation = #"""
        \newif\ifingather@\newif\ifinalign@
        \def\default@tag{\let\tag\dft@tag}
        \expandafter\def\expandafter\@arrayparboxrestore\expandafter{\@arrayparboxrestore
          \ingather@false\inalign@false\default@tag
          \let\spread@equation\@spread@equation\let\reset@equation\@empty
          \def\print@eqnum{\tagform@\theequation}%
          \def\incr@eqnum{\refstepcounter{equation}\let\incr@eqnum\@empty}}
        """#
        let body = #"""
        \LineNumberstrue\thispagestyle{plain}
        \noindent A\write16{PFX:page=\ifLineNumbers on\else off\fi}.\par
        \clearpage\typeout{PFX:body=\ifLineNumbers on\else off\fi}
        """#
        for equations in ["", equation] {
            let input = equations + "\n" + setup + "\n" + body
            let doc = try compile(input)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:page=off", "PFX:body=on"])
            let opening = #"""
            \def\ps@opening{\ps@empty
              \def\@oddhead{\typeout{HEAD=\ifLineNumbers on\else off\fi}H\hfil}
              \def\@oddfoot{\typeout{FOOT=\ifLineNumbers on\else off\fi}\hfil F}}
            \pagestyle{opening}
            """#
            let live = try compile(input.replacingOccurrences(of: #"\thispagestyle{plain}"#, with: opening))
            XCTAssertEqual(live.messages.filter { $0.hasPrefix("HEAD=") || $0.hasPrefix("FOOT=") ||
                $0.hasPrefix("PFX:") }, ["HEAD=off", "FOOT=off", "PFX:page=off", "PFX:body=on"])
            for replacement in [#"\def\nolinenumbers{\global\LineNumbersfalse}"#,
                                #"\def\LineNumbersfalse{\global\let\ifLineNumbers\iffalse}"#] {
                let changed = input.replacingOccurrences(of: #"\thispagestyle"#, with: replacement + #"\thispagestyle"#)
                XCTAssertThrowsError(try compile(changed)) {
                    XCTAssertTrue(String(describing: $0).contains("nonstandard running material"), String(describing: $0))
                }
            }
        }
    }

    func testOnlyReservedPenaltiesInvokeTheLineProgram() {
        for value: Int64 in [-11_111, -11_112, -32_000, -99_999, -187_999] {
            XCTAssertTrue(LineNumberOutput.handles(value))
        }
        for value: Int64 in [-10_000, -10_001, -10_004, -11_110, -11_113, -31_999, -188_000] {
            XCTAssertFalse(LineNumberOutput.handles(value))
        }
    }
}
