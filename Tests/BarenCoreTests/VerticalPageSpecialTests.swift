import XCTest
@testable import BarenCore

final class VerticalPageSpecialTests: XCTestCase {
    private let paper = #"\special{papersize=90mm,120mm}"#
    private let view = #"\special{ps:SDict begin [/PageMode /UseThumbs /Page 1 /View [/Fit] /DOCVIEW pdfmark end}"#
    private let catalog = #"\special{ps:SDict begin [ {Catalog}<<>> /PUT pdfmark end}"#

    private func compile(_ body: String, preamble: String = "", profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = #"\documentclass{probe}\pagestyle{empty}"# + "\n" + preamble + "\n"
            + #"\begin{document}"# + "\n" + body + "\n" + #"\end{document}"#
        let probe = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \textwidth=345pt\textheight=550pt\headheight=12pt\headsep=25pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\raggedbottom
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": probe],
            fontProfile: .computerModern, engineProfile: profile, readerLayout: reader).document
    }

    private func assertSelected(_ document: PageDocument, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(document.pages.isEmpty, file: file, line: line)
        for page in document.pages {
            XCTAssertEqual(page.mediaWidthSP, texDimension("90mm"), file: file, line: line)
            XCTAssertEqual(page.mediaHeightSP, texDimension("120mm"), file: file, line: line)
            XCTAssertTrue(page.rules.isEmpty, file: file, line: line)
        }
        XCTAssertEqual(document.documentView?.pageMode, .useThumbs, file: file, line: line)
        XCTAssertEqual(document.documentView?.destination?.kind, .fit, file: file, line: line)
        XCTAssertEqual(document.documentView?.destination?.page, 1, file: file, line: line)
    }

    func testListSpecialsRetainTheirIdentityAcrossModes() throws {
        let material = #"\special{}"# + paper + view + catalog
        for body in [material + #"\hbox{A}"#,
                     #"\vbox{"# + material + #"\hbox{A}}"#,
                     #"\hbox{$"# + material + #"A$}"#] {
            let doc = try compile(body)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.mediaWidthSP, texDimension("90mm"), body)
            XCTAssertEqual(page.mediaHeightSP, texDimension("120mm"), body)
            XCTAssertEqual(doc.documentView?.pageMode, .useThumbs, body)
            XCTAssertEqual(doc.dviEmptyCatalogPuts, [1], body)
            XCTAssertEqual(page.rules.filter { $0.dviEmptySpecial != nil }.count, 1, body)
        }
    }

    func testOnlyTheTypesetMathChoiceCanSelectPageSettings() throws {
        let choice = #"\mathchoice{"# + paper + "D}{" + catalog + "T}{" + view + #"S}{\special{}Q}"#
        let text = try compile("$a" + choice + "b$")
        XCTAssertEqual(text.dviEmptyCatalogPuts, [1])
        XCTAssertNil(text.documentView)
        XCTAssertNil(text.pages[0].mediaWidthSP)
        XCTAssertTrue(text.pages[0].rules.isEmpty)
        let script = try compile("$a^{" + choice + "}$")
        XCTAssertNil(script.dviEmptyCatalogPuts)
        XCTAssertEqual(script.documentView?.pageMode, .useThumbs)
        XCTAssertNil(script.pages[0].mediaWidthSP)
        let display = try compile(#"\[a"# + choice + #"b\]"#)
        XCTAssertEqual(display.pages[0].mediaWidthSP, texDimension("90mm"))
        XCTAssertNil(display.documentView)
        XCTAssertNil(display.dviEmptyCatalogPuts)
    }

    func testMathSettingsTravelWithBoxCopiesAndFractionFields() throws {
        let setup = #"\setbox0=\hbox{$x"# + paper + view + catalog + "$}"
        let unused = try compile(setup + "B")
        XCTAssertNil(unused.documentView)
        XCTAssertNil(unused.dviEmptyCatalogPuts)
        XCTAssertNil(unused.pages[0].mediaWidthSP)
        let copied = try compile(setup + #"\noindent A\copy0\newpage\noindent B\box0"#)
        assertSelected(copied)
        XCTAssertEqual(copied.dviEmptyCatalogPuts, [1, 2])
        let fraction = try compile(#"$\frac{1"# + catalog + "}{2" + catalog + "}$")
        XCTAssertEqual(fraction.dviEmptyCatalogPuts, [1, 1])
        XCTAssertEqual(fraction.pages[0].rules.count, 1)
    }

    func testDiscardedVBoxCannotChangeThePhysicalPage() throws {
        let doc = try compile(#"\setbox0=\vbox{"# + paper + view + catalog + #"\hbox{Omitted}}Text."#)
        XCTAssertNil(doc.pages[0].mediaWidthSP)
        XCTAssertNil(doc.documentView)
        XCTAssertNil(doc.dviEmptyCatalogPuts)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "Text.")
    }

    func testPackedSpecialsKeepTheirVerticalNodeTypeWithoutChangingDimensions() throws {
        let body = #"\setbox0=\vbox{\hbox{A}"# + paper + view + catalog
            + #"\edef\captured{\number\lastnodetype}\typeout{LAST=\captured/\number\lastnodetype}\hbox{B}}\typeout{BOX=\number\wd0/\number\ht0/\number\dp0}\box0"#
        let doc = try compile(body)
        let plain = try compile(#"\setbox0=\vbox{\hbox{A}\hbox{B}}\typeout{BOX=\number\wd0/\number\ht0/\number\dp0}\box0"#)
        assertSelected(doc)
        // The list in the box ends in a whatsit. A write expands in a
        // separate empty list, as in the reference log.
        XCTAssertEqual(doc.messages, ["LAST=9/-1"] + plain.messages)
        XCTAssertEqual(doc.pages[0].runs.map(\.ySP), plain.pages[0].runs.map(\.ySP))
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [1])
    }

    func testLastShippedPaperAndViewWinInReverseConstructionOrder() throws {
        let first = #"\setbox0=\vbox{"# + paper + view + catalog + #"\hbox{Last}}"#
        let second = #"""
            \setbox2=\vbox{\special{papersize=100mm,190mm}%
                \special{ps:SDict begin [/PageMode /UseNone /DOCVIEW pdfmark end}\hbox{First}}
            """#
        let doc = try compile(first + second + #"\box2\newpage\copy0\newpage\box0"#)
        assertSelected(doc)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["First", "Last", "Last"])
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [2, 3])
    }

    func testUnboxingPreservesEveryOccurrenceIncludingUnvcopy() throws {
        let setup = #"\setbox0=\vbox{"# + paper + view + catalog + #"\hbox{A}}"#
        let doc = try compile(setup + #"\unvcopy0\unvbox0"#)
        assertSelected(doc)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "AA")
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [1, 1])
    }

    func testSplitTailOwnsSpecialsBeforeItsFirstBox() throws {
        let split = #"\setbox0=\vbox{\hbox{A}\penalty-10000 "# + paper + view + catalog
            + #"\hbox{B}}\setbox2=\vsplit0 to 10pt "#
        let top = try compile(split + #"\box2"#)
        XCTAssertEqual(top.pages[0].runs.map(\.text).joined(), "A")
        XCTAssertNil(top.documentView)
        XCTAssertNil(top.pages[0].mediaWidthSP)
        XCTAssertNil(top.dviEmptyCatalogPuts)
        let tail = try compile(split + #"\box0"#)
        assertSelected(tail)
        XCTAssertEqual(tail.pages[0].runs.map(\.text).joined(), "B")
        XCTAssertEqual(tail.dviEmptyCatalogPuts, [1])
    }

    func testNestedSpecialUsesTheActiveBindingAndStaysInItsBox() throws {
        let definitions = #"\let\savedSpecial\special\def\sizePair{90mm,120mm}"#
        let box = #"\setbox2=\vbox{\vbox{\savedSpecial{papersize=\sizePair}\hbox{N}}}"#
        let discarded = try compile(box + #"\hbox{A}"#, preamble: definitions)
        XCTAssertNil(discarded.pages.first?.mediaWidthSP)
        XCTAssertEqual(discarded.pages.flatMap(\.runs).map(\.text).joined(), "A")
        let shipped = try compile(box + #"\box2"#, preamble: definitions)
        XCTAssertEqual(shipped.pages.first?.mediaWidthSP, texDimension("90mm"))
        XCTAssertEqual(shipped.pages.first?.mediaHeightSP, texDimension("120mm"))
        XCTAssertEqual(shipped.pages.flatMap(\.runs).map(\.text).joined(), "N")
    }

    func testPackedDispatcherAdmitsCounterAndRegisterBindingsOnlyInScope() throws {
        let bindings = #"\countdef\tally=74\tally=11\relax\let\skipPage\newpage"#
        let doc = try compile(#"""
        \setbox7=\vbox{\setcounter{figure}{2}\tally=5\relax
            \begingroup\advance\tally by3\relax\typeout{INNER:\number\tally}\endgroup
            \typeout{BOX:\number\tally}\hbox{A}}
        \typeout{OUTER:\number\tally/\arabic{figure}}\box7
        """#, preamble: bindings)
        XCTAssertEqual(doc.messages, ["INNER:8", "BOX:5", "OUTER:11/2"])
        XCTAssertThrowsError(try compile(#"\vbox{\skipPage\hbox{B}}"#, preamble: bindings)) { error in
            XCTAssertTrue(String(describing: error).contains(#"Unsupported material in a packed vbox: \skipPage"#),
                          String(describing: error))
        }
    }

    func testUnsupportedNestedSpecialAndCommandNeverDisappear() {
        for (material, detail) in [(#"\special{unknown-payload}"#, #"\special (unknown-payload)"#),
                                   (#"\unknowncommand"#, #"\unknowncommand"#)] {
            XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\vbox{"# + material + #"}}\hbox{A}"#)) { error in
                XCTAssertTrue(String(describing: error).contains("Unsupported material in a packed vbox: " + detail),
                              String(describing: error))
            }
        }
    }

    func testNativeOutputRoutineCanReturnTheSourceColumnWithItsDeclarations() throws {
        let preamble = #"\newtoks\SavedOutput\SavedOutput=\output\output{\unvbox255}"#
        let doc = try compile(paper + view + catalog + #"\noindent A\newpage\output\SavedOutput"#, preamble: preamble)
        assertSelected(doc)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "A")
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [1])
    }

    func testDirectPDFRetainsTheRejectionOfNonemptyDVISpecials() {
        for item in [paper, view, catalog] {
            XCTAssertThrowsError(try compile(#"\vbox{"# + item + #"\hbox{A}}"#, profile: .pdfTeX)) { error in
                XCTAssertTrue(String(describing: error).contains("DVI specials are unsupported"), "\(error)")
            }
        }
    }

    func testReaderOverridesVerticalPaperWithoutDroppingTheView() throws {
        for scale in [80, 137, 200] {
            let settings = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                marginsMM: .init(top: 12.125, right: 10.5, bottom: 8.25, left: 9.75),
                textScalePercent: scale)
            let doc = try compile(#"\vbox{"# + paper + view + #"\hbox{A}}"#, reader: settings)
            XCTAssertEqual(doc.pages[0].widthSP, 19_579_138)
            XCTAssertEqual(doc.pages[0].heightSP, 27_597_261)
            XCTAssertNil(doc.pages[0].mediaWidthSP)
            XCTAssertEqual(doc.documentView?.pageMode, .useThumbs)
        }
    }

    func testEmptyCustomClearPageShipsOrDiscardsItsOwnDeclarations() throws {
        for ship in [true, false] {
            let consume = ship ? #"\shipout\box255"# : #"\setbox0=\box255"#
            let preamble = #"\newtoks\SavedOutput\SavedOutput=\output\output{"# + consume
                + #"\global\output\SavedOutput}"#
            let doc = try compile(paper + view + catalog + #"\clearpage\output\SavedOutput\noindent B"#,
                                  preamble: preamble)
            if ship {
                assertSelected(doc)
                XCTAssertEqual(doc.pages.count, 2)
                XCTAssertEqual(doc.dviEmptyCatalogPuts, [1])
            } else {
                XCTAssertEqual(doc.pages.count, 1)
                XCTAssertNil(doc.pages.first?.mediaWidthSP)
                XCTAssertNil(doc.documentView)
                XCTAssertNil(doc.dviEmptyCatalogPuts)
            }
        }
    }

    func testReturnedPageDeclarationsWaitForNextStandardBody() throws {
        let preamble = #"\newtoks\SavedOutput\SavedOutput=\output\output{"# + paper + view + catalog
            + #"\shipout\box255\global\output\SavedOutput}"#
        let doc = try compile(#"\hbox{A}\penalty-10000\output\SavedOutput\hbox{B}"#, preamble: preamble)
        assertSelected(doc)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [2])
    }

    func testRestoringStandardOutputBeforeFirstBoxTransfersThePendingSpecials() throws {
        let setup = #"\newtoks\SavedOutput\SavedOutput=\output\output{\shipout\box255}"#
        let doc = try compile(paper + view + catalog + #"\output\SavedOutput\hbox{A}"#, preamble: setup)
        assertSelected(doc)
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [1])
    }

    func testDiscardedSourceColumnDoesNotLeakItsVerticalDeclarations() throws {
        let setup = #"\newtoks\SavedOutput\SavedOutput=\output\output{\setbox0=\box255\global\output\SavedOutput}"#
        for box in [#"\noindent A"#, #"\hbox{A}"#] {
            let doc = try compile(paper + view + catalog + box + #"\newpage\output\SavedOutput\hbox{B}"#, preamble: setup)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["B"])
            XCTAssertNil(doc.pages.first?.mediaWidthSP)
            XCTAssertNil(doc.documentView)
            XCTAssertNil(doc.dviEmptyCatalogPuts)
        }
    }

    func testVTopWithLeadingPageDeclarationHasZeroHeight() throws {
        let doc = try compile(#"\setbox0=\vtop{"# + paper + view + catalog +
            #"\hbox{A}}\typeout{T=\number\ht0/\number\dp0}\box0"#)
        assertSelected(doc)
        XCTAssertEqual(doc.messages, ["T=0/447828"])
    }

    func testFloatOnlyPageCannotTakeTheOuterListsPageDeclarations() throws {
        let float = #"\begin{figure}[p]\centering\hbox{F}\end{figure}"#
        for lead in [paper + view + catalog + float, float + paper + view + catalog] {
            let doc = try compile(lead + #"\clearpage\noindent B"#)
            assertSelected(doc)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["F", "B"])
            XCTAssertEqual(doc.dviEmptyCatalogPuts, [2])
        }
    }

    func testPageDeclarationInsideAFloatShipsOnItsOwnPage() throws {
        let doc = try compile(#"\begin{figure}[p]"# + paper + view + catalog +
            #"\hbox{F}\end{figure}\noindent A\clearpage\noindent B"#)
        assertSelected(doc)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "F", "B"])
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [2])
    }

    func testBothColumnsContributeOnceToTheSamePhysicalPage() throws {
        let doc = try compile(#"\twocolumn "# + paper + catalog + #"\noindent A\newpage "# +
            view + catalog + #"\noindent B"#)
        assertSelected(doc)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB"])
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [1, 1])
    }

    func testRepeatedRunningHeadShipsItsOwnCatalogUpdateEachTime() throws {
        let head = #"\makeatletter\def\ps@vtest{\def\@oddhead{\vbox{"# + view + catalog
            + #"\hbox{H}}\hfil}\let\@oddfoot\@empty}\pagestyle{vtest}\makeatother"#
        let doc = try compile(#"\noindent A\newpage\noindent B"#, preamble: head)
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [1, 2])
        XCTAssertEqual(doc.documentView?.pageMode, .useThumbs)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["HA", "HB"])
    }

    func testMathSettingsSurviveNestedMaterialAndRepeatedRunningHeads() throws {
        for source in [#"\sqrt{x*}"#, #"\left(1+2*\right)"#, #"\overline{x*}"#, #"\underline{x*}"#,
                       #"\hat{x*}"#, #"\mathop{a}\limits_{b*}^{c*}"#, #"\begin{array}{cc}a*&b\\c&d*\end{array}"#] {
            let formula = source.replacingOccurrences(of: "*", with: catalog)
            let doc = try compile("$" + formula + "$")
            XCTAssertEqual(doc.dviEmptyCatalogPuts?.count, source.filter { $0 == "*" }.count, source)
        }
        let head = #"\makeatletter\def\ps@mtest{\def\@oddhead{$"# + view + catalog
            + #"H$\hfil}\let\@oddfoot\@empty}\pagestyle{mtest}\makeatother"#
        let doc = try compile(#"\noindent A\newpage\noindent B"#, preamble: head)
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [1, 2])
        XCTAssertEqual(doc.documentView?.pageMode, .useThumbs)
    }

    func testPageSettingsInLeadersFollowTheNumberOfPhysicalTiles() throws {
        let setting = view + catalog + paper + "x"
        for content in [setting, "$" + setting + "$"] {
            try assertLeaderSettings(#"\leaders\hbox{"# + content + "}")
        }
        XCTAssertThrowsError(try compile(#"\vbox to 30pt{\leaders\hbox{$\special{}x$}\vfil}"#)) {
            XCTAssertTrue(String(describing: $0).contains("leader"), String(describing: $0))
        }
    }

    private func assertLeaderSettings(_ tile: String) throws {
        let horizontal = try compile(#"\hbox to 30pt{"# + tile + #"\hfil}\hbox{A}"#)
        let vertical = try compile(#"\vbox to 30pt{"# + tile + #"\vfil}\hbox{A}"#)
        assertSelected(horizontal)
        assertSelected(vertical)
        XCTAssertEqual(horizontal.dviEmptyCatalogPuts, Array(repeating: 1, count: 5))
        XCTAssertEqual(vertical.dviEmptyCatalogPuts, Array(repeating: 1, count: 6))
        for body in [#"\hbox to 1pt{"# + tile + #"\hfil}"#, #"\vbox to 1pt{"# + tile + #"\vfil}"#] {
            let unplaced = try compile(body + #"\hbox{A}"#)
            XCTAssertNil(unplaced.documentView)
            XCTAssertNil(unplaced.dviEmptyCatalogPuts)
            XCTAssertNil(unplaced.pages[0].mediaWidthSP)
        }
    }

    func testSpecialInsideAMathHBoxStaysWithItsPhysicalOutput() throws {
        let setup = #"\newtoks\SavedOutput\SavedOutput=\output\output{\shipout\box255\global\output\SavedOutput}"#
        let doc = try compile(#"\noindent A$\hbox{"# + paper + view + catalog
            + #"B}x$ tail.\newpage\output\SavedOutput\noindent B"#, preamble: setup)
        assertSelected(doc)
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [1])
    }

    func testRestoringTheOutputRoutineAtGroupEndKeepsTheOriginalOrder() throws {
        let prefix = #"{\output{\shipout\box255}"# + paper + view + catalog + "}"
        let doc = try compile(prefix + #"\hbox{A}\par B"#)
        assertSelected(doc)
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [1])
        let other = try compile(prefix + #"\hbox{A}\special{papersize=104mm,140mm}\hbox{B}"#)
        XCTAssertEqual(other.pages.first?.mediaWidthSP, texDimension("104mm"))
        XCTAssertEqual(other.dviEmptyCatalogPuts, [1])
    }

    func testGlobalRestoreInsideADiscardedBoxCannotCaptureOuterDeclarations() throws {
        let preamble = #"\newtoks\SavedOutput\SavedOutput=\output\output{\shipout\box255}"#
        for box in [#"\vbox"#, #"\hbox"#] {
            let doc = try compile(paper + view + catalog + #"\setbox0="# + box
                + #"{\global\output\SavedOutput}\hbox{A}\par B"#, preamble: preamble)
            assertSelected(doc)
            XCTAssertEqual(doc.dviEmptyCatalogPuts, [1])
        }
    }

    func testLeadingDeclarationsRemainVisibleToLastNodeTypeBeforeFirstBox() throws {
        let preamble = #"\newtoks\SavedOutput\SavedOutput=\output\output{\shipout\box255}"#
        let doc = try compile(paper + view + catalog +
            #"\edef\node{\number\lastnodetype}\typeout{NEW=\node}\output\SavedOutput\hbox{A}"#, preamble: preamble)
        XCTAssertEqual(doc.messages, ["NEW=9"])
        assertSelected(doc)
    }

    func testOrdinaryClearPageBeforeFirstBoxKeepsPageDeclarationsOnce() throws {
        for command in [#"\clearpage"#, #"\onecolumn"#, #"\twocolumn"#, #"\clearpage\clearpage"#] {
            let doc = try compile(paper + view + catalog + command + #"\noindent B"#)
            assertSelected(doc)
            XCTAssertEqual(doc.dviEmptyCatalogPuts, [1])
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["B"])
        }
    }

    func testClearPageBlankRightColumnConsumesOuterDeclarations() throws {
        let controls = paper + view + catalog
        for body in [controls + #"\begin{figure}[p]\hbox{F}\end{figure}"#, #"\noindent A\newpage "# + controls] {
            let doc = try compile(#"\twocolumn "# + body + #"\clearpage\noindent B"#)
            assertSelected(doc)
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertEqual(doc.dviEmptyCatalogPuts, [1])
        }
    }

    func testRightFloatColumnLeavesOuterDeclarationsForTheFollowingSheet() throws {
        let doc = try compile(#"\twocolumn\noindent A\newpage "# + paper + view + catalog
            + #"\begin{figure}[p]\hbox{F}\end{figure}\clearpage\noindent B"#)
        assertSelected(doc)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AF", "B"])
        XCTAssertEqual(doc.dviEmptyCatalogPuts, [2])
    }

    func testInvalidPaperAndViewAreRejectedDuringPacking() {
        for text in ["papersize=1em,120mm", "ps:SDict begin [/PageMode /Unknown /DOCVIEW pdfmark end",
                     "ps:SDict begin [ {Catalog}<< /X 1 >> /PUT pdfmark end", "unrecognized-page-action"] {
            XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\special{"# + text + "}}A"))
        }
    }
}
