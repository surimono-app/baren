import Foundation
import XCTest
@testable import BarenCore

final class PageStyleTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "") throws -> PageDocument {
        let source = #"\documentclass{baren}"# + preamble + #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry:"main.tex",files:["main.tex":source])
    }

    private func footers(_ doc: PageDocument) -> [String?] {
        doc.pages.map { $0.runs.first { $0.role == "footer" }?.text }
    }

    func testNumberIsResolvedWhenTheCurrentPageShips() throws {
        let doc = try compile(#"""
        \pagestyle{plain}First\par
        {\pagestyle{empty}Second}\newpage
        {\thispagestyle{empty}}Third\par\newpage
        \pagenumbering{Roman}\setcounter{page}{4}Fourth\par\newpage
        \noindent Page-\thepage
        """#)
        XCTAssertEqual(footers(doc),["1",nil,"IV","V"])
        XCTAssertEqual(doc.pages.last?.runs.filter { $0.role == "body" }.map(\.text).joined(),"Page-V")
    }

    func testBoxMeasurementRestoresLocalPageNumberFormats() throws {
        let doc = try compile(#"""
        \pagestyle{plain}\pagenumbering{roman}
        \setbox0=\hbox{\def\thepage{X}\setbox2=\hbox{\def\thepage{Y}\thepage}\thepage\box2\thepage}
        \setbox2=\hbox{\let\thepage\relax Discard}
        \noindent\box0 A\thepage
        """#)
        XCTAssertEqual(footers(doc), ["i"])
        XCTAssertEqual(doc.pages[0].runs.filter { $0.role == "body" }.map(\.text).joined(), "XYXAi")
    }

    func testGlobalPageFormatInADiscardedBoxStillAffectsShipout() throws {
        let doc = try compile(#"\pagestyle{plain}\setbox0=\hbox{\pagenumbering{Roman}}\noindent A\thepage\newpage B\thepage"#)
        XCTAssertEqual(footers(doc), ["I", "II"])
        XCTAssertThrowsError(try compile(#"\pagestyle{plain}\setbox0=\hbox{\gdef\thepage{G}}\noindent A"#)) {
            XCTAssertTrue(String(describing: $0).contains("Custom page-number expansion"), String(describing: $0))
        }
    }

    func testScopedPageRegisterIsGloballyAdvancedByShipout() throws {
        let doc = try compile(#"""
        \makeatletter\let\P\c@page\makeatother
        {\P=7 \typeout{LOCAL=\the\P}}\typeout{OUTER=\thepage}
        {\P=7 A\newpage}\typeout{SHIPPED=\thepage}
        {\P=9 {\P=22 \global\P=10 } }\typeout{GLOBAL=\number\value{page}}B
        """#)
        XCTAssertEqual(doc.messages,["LOCAL=7","OUTER=1","SHIPPED=8","GLOBAL=10"])
        XCTAssertEqual(doc.pages.count,2)
    }

    func testEmptyBreaksDoNotAdvanceAndFormatRedefinitionIsCapturedByLet() throws {
        let doc = try compile(#"""
        \newpage\clearpage\let\original\thepage
        \pagenumbering{roman}\setcounter{page}{9}\typeout{FORM=\original/\thepage/\Alph{page}}X
        \newpage\newpage\typeout{FORM=\original/\thepage/\alph{page}}Y
        """#)
        XCTAssertEqual(doc.messages,["FORM=9/ix/I","FORM=10/x/j"])
        XCTAssertEqual(doc.pages.count,2)
    }

    func testInitialFormatExposesEmptyPageFieldsBeforeClassCode() throws {
        let cls = #"""
        \def\initial#1{\ifx#1\@empty\typeout{BLANK}\else\errmessage{Expected empty page field}\fi}
        \initial\@oddhead\initial\@evenhead\initial\@oddfoot\initial\@evenfoot
        \ifx\@mkboth\@gobbletwo\typeout{NO-MARKS}\else\errmessage{Unexpected mark handler}\fi
        \@mkboth{\errmessage{Left}}{\errmessage{Right}}
        \renewcommand\@oddhead{First}
        {\renewcommand\@oddhead{Local}\typeout{WITHIN=\@oddhead}}
        \typeout{AFTER=\@oddhead}
        \pagestyle{plain}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: [
            "proof.cls": cls, "main.tex": #"\documentclass{proof}\begin{document}X\end{document}"#
        ])
        XCTAssertEqual(doc.messages, ["BLANK", "BLANK", "BLANK", "BLANK", "NO-MARKS",
                                      "WITHIN=Local", "AFTER=First"])
        XCTAssertEqual(footers(doc), ["1"])
        XCTAssertFalse(doc.pages.flatMap(\.runs).contains { $0.role == "header" })
    }

    func testInitialPageFieldsCanBeSavedBeforeTheClassSelectsAStyle() throws {
        let tex = #"""
        \makeatletter
        \let\originalfoot\@oddfoot
        \renewcommand\@evenhead{Title}
        \typeout{EARLY=\@evenhead}
        \makeatother
        \documentclass{baren}
        \makeatletter
        \pagestyle{plain}
        \ifx\originalfoot\@empty\typeout{SAVED}\fi
        \ifx\@oddfoot\@empty\errmessage{Missing footer}\fi
        \ifx\@evenhead\@empty\typeout{CLEARED}\fi
        \makeatother
        \begin{document}A\newpage\thispagestyle{empty}B\newpage C\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": tex])
        XCTAssertEqual(doc.messages, ["EARLY=Title", "SAVED", "CLEARED"])
        XCTAssertEqual(footers(doc), ["1", nil, "3"])
    }

    func testPlainAndEmptyAliasesExposeClassStyleDefinitions() throws {
        let classCode = #"""
        \let\ps@paper\ps@plain \let\ps@blank\ps@empty
        \def\ifink{\ifx\@oddhead\@empty
          \ifx\@oddfoot\@empty\typeout{STYLE=empty}\else\typeout{STYLE=foot}\fi
          \else\typeout{STYLE=head}\fi}
        """#
        let tex = #"""
        \documentclass{proof}\begin{document}
        \pagestyle{paper}\ifink
        {\pagestyle{blank}\ifink}\ifink
        \thispagestyle{blank}\ifink A\newpage B
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["proof.cls":classCode, "main.tex":tex])
        XCTAssertEqual(doc.messages, ["STYLE=foot", "STYLE=empty", "STYLE=foot", "STYLE=foot"])
        XCTAssertEqual(footers(doc), [nil, "2"])
        XCTAssertThrowsError(try compile(#"\thispagestyle{undefined}A"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported page style: undefined"))
        }
    }

    func testCustomFooterAndUnknownStyleDiagnose() throws {
        XCTAssertThrowsError(try compile(#"\def\thepage{custom}\pagestyle{plain}X"#))
        let doc = try compile(#"\def\thepage{custom}\thispagestyle{empty}\thepage"#)
        XCTAssertEqual(doc.pages.first?.runs.first?.text,"custom")
        XCTAssertThrowsError(try compile(#"\pagestyle{headings}X"#))
        XCTAssertThrowsError(try compile(#"\pagenumbering{star}X"#))
    }

    func testEmptyClassDocumentHasNoShippedPage() throws {
        let doc = try compile(#"\newpage\clearpage\typeout{P=\thepage}"#)
        XCTAssertTrue(doc.pages.isEmpty)
        XCTAssertEqual(doc.messages,["P=1"])
    }

    func testFooterUsesClassNormalSizeAfterAnInlineFontChange() throws {
        let tex = #"\documentclass{sample}\begin{document}\pagestyle{plain}{\fontsize{6pt}{8pt}\selectfont X}\end{document}"#
        let cls = #"\renewcommand\normalsize{\fontsize{14pt}{16pt}\selectfont}"#
        let doc = try Baren.compile(entry:"main.tex",files:["main.tex":tex,"sample.cls":cls])
        let runs = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(runs.first { $0.role == "body" }?.sizeSP,6 * 65536)
        XCTAssertEqual(runs.first { $0.role == "footer" }?.sizeSP,14 * 65536)
    }

    func testPhysicalMediaFallbackAndExplicitDemoMedia() throws {
        func doc(_ cls: String) throws -> PageDocument {
            try Baren.compile(entry:"main.tex",files:["example.cls":cls,
                "main.tex":#"\documentclass{example}\begin{document}X\end{document}"#])
        }
        let standard = try XCTUnwrap(doc(#"\setlength{\textwidth}{6.5in}"#).pages.first)
        XCTAssertEqual(standard.widthSP,texDimension("8.5in"))
        XCTAssertEqual(standard.heightSP,texDimension("11in"))
        XCTAssertEqual(standard.runs.first?.xSP,texDimension("1in"))
        let explicit = try XCTUnwrap(doc(#"\setlength{\paperwidth}{345pt}"#).pages.first)
        XCTAssertEqual(explicit.widthSP,345 * 65536)
        XCTAssertEqual(explicit.runs.first?.xSP,25 * 65536)
    }

    func testFullExternalPageFrameUsesTheTeXOriginWithoutSideAssignments() throws {
        let cls = #"""
        \NeedsTeXFormat{LaTeX2e}
        \ProvidesClass{fieldproof}
        \renewcommand\normalsize{\fontsize{10pt}{12pt}\selectfont}
        \setlength{\paperwidth}{8.5in}\setlength{\paperheight}{11in}
        \setlength{\textwidth}{6.5in}\setlength{\textheight}{8in}
        \pagenumbering{arabic}
        """#
        func document(_ setup: String) throws -> PageDocument {
            let source = #"\documentclass{fieldproof}\begin{document}\noindent A\newpage\noindent B\end{document}"#
            return try Baren.compile(entry: "main.tex",
                files: ["main.tex": source, "fieldproof.cls": cls + "\n" + setup],
                fontProfile: .computerModern)
        }
        let inherited = try document("")
        XCTAssertEqual(footers(inherited), [nil, nil])
        let plain = try document(#"\pagestyle{plain}"#)
        XCTAssertEqual(footers(plain), ["1", "2"])
        for page in inherited.pages + plain.pages {
            let body = try XCTUnwrap(page.runs.first)
            XCTAssertEqual(body.xSP, 4_736_287)
            XCTAssertEqual(body.ySP, 5_391_647)
        }
        for page in plain.pages {
            let number = try XCTUnwrap(page.runs.last)
            XCTAssertEqual(number.xSP, 19_965_378)
            XCTAssertEqual(number.ySP, 43_048_923)
        }
        let offset = try document(#"\oddsidemargin=2pt\hoffset=-1pt\voffset=3pt\headheight=4pt\headsep=5pt"#)
        let first = try XCTUnwrap(offset.pages.first?.runs.first)
        XCTAssertEqual(first.xSP, 4_736_287 + 65_536)
        XCTAssertEqual(first.ySP, 5_391_647 + 12 * 65_536)
        let vertical = try document(#"\topmargin=-3pt"#)
        XCTAssertEqual(vertical.pages.first?.runs.first?.ySP, 5_391_647 - 3 * 65_536)
        let raw = try document(#"\oddsidemargin=-2pt\evensidemargin=4pt"#)
        XCTAssertEqual(raw.pages.first?.runs.first?.ySP, 5_391_647)
        XCTAssertEqual(raw.pages.first?.runs.first?.xSP, 4_736_287 - 2 * 65_536)
        let scoped = try document(#"{\leftmargin=1pt\topmargin=2pt}"#)
        XCTAssertEqual(scoped.pages.first?.runs.first?.xSP, 4_736_287)
        XCTAssertEqual(scoped.pages.first?.runs.first?.ySP, 5_391_647)
        let global = try document(#"{\global\topmargin=4pt\topmargin=1pt}"#)
        XCTAssertEqual(global.pages.first?.runs.first?.ySP, 5_391_647 + 4 * 65_536)
        let direct = try document(#"\leftmargin=25pt\topmargin=45pt"#)
        let demo = try XCTUnwrap(direct.pages.first?.runs.first)
        XCTAssertEqual(demo.xSP, 25 * 65_536)
        XCTAssertEqual(demo.ySP, 45 * 65_536)
    }

    func testRawColumnGeometryReceivesExternalClassMediaBeforeMeasurement() throws {
        let cls = #"""
        \oddsidemargin=-20pt \evensidemargin=-10pt
        \textwidth=510pt \textheight=660pt
        \topmargin=-40pt \headheight=10pt \headsep=20pt
        """#
        func doc(_ preamble: String) throws -> PageDocument {
            try Baren.compile(entry: "main.tex", files: ["example.cls": cls,
                "main.tex": #"\documentclass{example}"# + preamble
                    + #"\begin{document}\setbox0\hbox{Measured}\noindent\box0\end{document}"#])
        }
        let standard = try XCTUnwrap(doc("").pages.first)
        XCTAssertEqual(standard.widthSP, texDimension("8.5in"))
        XCTAssertEqual(standard.heightSP, texDimension("11in"))
        XCTAssertEqual(standard.runs.first?.xSP, 4_736_287 - 20 * 65536)
        let explicit = try XCTUnwrap(doc(#"\paperwidth=650pt\paperheight=800pt"#).pages.first)
        XCTAssertEqual(explicit.widthSP, 650 * 65536)
        XCTAssertEqual(explicit.heightSP, 800 * 65536)
        XCTAssertEqual(explicit.runs.first?.xSP, standard.runs.first?.xSP)
    }

    func testCounterSyntaxUsesRealRegistersAndRecursiveResetLists() throws {
        let doc = try compile(#"""
        \makeatletter\let\savedLeaf\c@leaf\makeatother
        \setcounter{parent}{1}\setcounter{child}{4}\setcounter{leaf}{7}
        \typeout{ID=\theHleaf}
        \stepcounter{parent}\typeout{RESET=\theparent/\thechild/\theleaf}
        \addtocounter{leaf}{5}\advance\savedLeaf 2 \typeout{LEAF=\the\value{leaf}}
        {\setcounter{parent}{3}\stepcounter{child}}\typeout{GROUP=\theparent/\thechild/\theleaf}X
        """#,preamble:#"\newcounter{parent}\newcounter{child}[parent]\newcounter{leaf}[child]"#)
        XCTAssertEqual(doc.messages,["ID=1.4.7","RESET=2/0/0","LEAF=7","GROUP=3/1/0"])
    }

    func testNamedCounterAllocationAndReservedPool() throws {
        let doc = try compile(#"""
        \makeatletter\typeout{LAST=\the\count10,\the\allocationnumber}
        \count196=14 \count199=7 \count266=9 \count267=3
        \typeout{ALIASES=\the\first,\the\fourth,\the\fifth,\arabic{chapterx}}X
        """#,preamble:#"\newcount\first\newcount\second\newcount\third\newcount\fourth\newcount\fifth\newcounter{chapterx}"#)
        XCTAssertEqual(doc.messages,["LAST=267,267","ALIASES=14,7,9,3"])
    }

    func testOverflowingLastBoxWaitsForANewBreakpointBeforeShipout() throws {
        let input = #"""
        \documentclass{proof}\newcounter{sidebar}[page]
        \setlength{\textheight}{25pt}\setlength{\parskip}{0pt}
        \begin{document}\setcounter{sidebar}{4}
        \noindent Alpha\par\noindent Bravo\par\noindent Charlie\par
        \typeout{AFTER=\thepage/\thesidebar}\thispagestyle{plain}
        Delta\typeout{ENTER=\thepage/\thesidebar}\par\clearpage
        \typeout{NEXT=\thepage}\noindent Echo\end{document}
        """#
        let cls = #"\renewcommand\normalsize{\fontsize{10pt}{12pt}\selectfont}"#
        let doc = try Baren.compile(entry:"main.tex", files:["main.tex":input,"proof.cls":cls])
        XCTAssertEqual(doc.messages,["AFTER=1/4","ENTER=2/0","NEXT=3"])
        XCTAssertEqual(footers(doc),["1",nil,nil])
    }

    func testShipoutResetsNamedChildrenThroughRegisterAliasesAndGroups() throws {
        let doc = try compile(#"""
        \makeatletter\let\L\c@linegroup\makeatother
        \setcounter{sheet}{3}{\L=7 A\newpage
        \typeout{A=\arabic{sheet}/\the\L}\advance\L 2 }\typeout{B=\the\L}
        \setcounter{linegroup}{5}X\typeout{C=\the\L}
        """#,preamble:#"\newcounter{sheet}[page]\newcounter{linegroup}[sheet]"#)
        XCTAssertEqual(doc.messages,["A=0/0","B=0","C=5"])
    }

    func testInvalidCountsAndCounterRepresentations() throws {
        XCTAssertThrowsError(try compile("X",preamble:#"\newcounter{x}\newcounter{x}"#))
        XCTAssertThrowsError(try compile("X",preamble:#"\newcounter{x}[unknown]"#))
        XCTAssertThrowsError(try compile("X",preamble:#"\newcounter{x}\makeatletter\@addtoreset{x}{x}\makeatother"#))
        XCTAssertThrowsError(try compile(#"\setcounter{x}{27}\Alph{x}"#,preamble:#"\newcounter{x}"#))
        XCTAssertThrowsError(try compile(#"\setcounter{page}{2147483647}X"#))
    }

    func testUnsupportedPlainFooterDiagnosesOnlyPagesUsingIt() throws {
        let custom = #"\makeatletter\def\ps@plain{\ps@empty\def\@oddfoot{Left\hfill Right}\let\@evenfoot\@oddfoot}\makeatother"#
        XCTAssertThrowsError(try compile(#"\pagestyle{plain}X"#, preamble: custom)) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported plain page head or footer template"))
        }
        let doc = try compile(#"\pagestyle{plain}\thispagestyle{empty}X"#, preamble: custom)
        XCTAssertEqual(footers(doc), [nil])
    }

    func testBundledCenteredFolioUsesTheSelectedFaceForItsAdvanceAndPosition() throws {
        // Digit advances from the bundled 10pt metrics. The slanted
        // face is a control with the same digit width as the regular face.
        let samples: [(String, BarenFontFace, Int64)] = [
            ("bfseries", .bold, 376_831), ("itshape", .italic, 334_960),
            ("scshape", .smallCaps, 362_265), ("slshape", .slanted, 327_680)
        ]
        for (selector, face, advance) in samples {
            let preamble = #"""
            \makeatletter\def\ps@plain{\ps@empty
            \def\@oddfoot{\hfil{\\#(selector)\thepage}\hfil}\let\@evenfoot\@oddfoot}\makeatother
            \textwidth=300pt\pagestyle{plain}
            """#
            let document = try compile(#"\setcounter{page}{11}\noindent{\\#(selector) 11}"#, preamble: preamble)
            let page = try XCTUnwrap(document.pages.first)
            let body = try XCTUnwrap(page.runs.first { $0.role == "body" })
            let footer = try XCTUnwrap(page.runs.first { $0.role == "footer" })
            XCTAssertEqual(footer.text, "11")
            XCTAssertEqual(body.fontFace, face)
            XCTAssertEqual(footer.fontFace, face)
            XCTAssertEqual(footer.glyphOffsetsSP, [0, advance])
            XCTAssertEqual(footer.glyphOffsetsSP, body.glyphOffsetsSP)
            XCTAssertEqual(footer.advanceSP, 2 * advance)
            XCTAssertEqual(footer.advanceSP, body.advanceSP)
            XCTAssertEqual(footer.xSP, body.xSP + (300 * scaledPointsPerPoint - body.advanceSP + 1) / 2)
        }
    }

    func testCenteredFolioUsesClassFontAndRestoresTheOuterStyle() throws {
        let preamble = #"""
        \makeatletter\def\MyPlain{\ps@empty\def\@oddfoot{\hfill{\small\thepage}\hfill}\let\@evenfoot\@oddfoot}
        \def\small{\fontsize{8}{11}\selectfont}\makeatother
        """#
        let body = #"""
        \pagestyle{plain}A\newpage
        {\makeatletter\let\ps@plain\MyPlain\makeatother\pagestyle{plain}B\newpage}C
        """#
        let doc = try compile(body, preamble: preamble)
        XCTAssertEqual(doc.pages.map { $0.runs.first { $0.role == "footer" }?.sizeSP }, [655360, 524288, 655360])
    }
}
