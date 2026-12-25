import Foundation
import XCTest
@testable import BarenCore

final class StandardSectionTests: XCTestCase {
    private func compile(_ preamble: String = "", _ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": "\\documentclass{spec}\n" + preamble + "\n\\begin{document}\n" + body + "\n\\end{document}",
            "spec.cls": #"""
            \ProvidesClass{spec}
            \newcounter{sec}
            \setcounter{secnumdepth}{1}
            \def\s{\@startsection{sec}{1}{0pt}{-2pt}{4pt}{\bfseries}}
            """#
        ])
    }

    func testNumberedHeadingKeepsTheCounterTokensForReferencesAndContents() throws {
        // The kernel passes the original #1 through to both commands. Packages
        // compare it by meaning with a name from a parent's reset list.
        let setup = #"""
        \makeatletter
        \newcounter{rootz}
        \@addtoreset{sec}{rootz}
        {\def\@elt#1{\gdef\stored{#1}}\cl@rootz}
        \let\savedstep\refstepcounter
        \def\refstepcounter#1{\def\seen{#1}%
          \ifx\seen\stored\typeout{STEP=letter}\else\typeout{STEP=other}\fi
          \savedstep{#1}}
        \def\addcontentsline#1#2#3{\def\seen{#2}%
          \ifx\seen\stored\typeout{TOC=letter}\else\typeout{TOC=other}\fi}
        \def\countername{sec}
        \def\runin{\@startsection{\countername}{1}{0pt}{2pt}{-4pt}{\bfseries}}
        \makeatother
        """#
        let doc = try compile(setup, #"""
        \s{First}Body.\par\runin{Next}More.\par
        \setcounter{secnumdepth}{0}\s{Unnumbered}Last.
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("STEP=") || $0.hasPrefix("TOC=") },
                       ["STEP=letter", "TOC=letter", "STEP=other", "TOC=other", "TOC=letter"])
    }

    func testDisplayedHeadingsRunTheCurrentParagraphEndBeforeLeavingTheirStyle() throws {
        let setup = #"""
        \makeatletter
        \let\savedpar\@@par
        \def\@@par{\ifhmode\typeout{PFX:heading=\the\interlinepenalty}\fi\savedpar}
        \makeatother
        """#
        let doc = try compile(setup, #"\s{One}Body.\par\s*{Two}More."#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:heading=10000", "PFX:heading=10000"])
        let original = try compile("", #"\s{One}Body.\par\s*{Two}More."#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.xSP), original.pages.flatMap(\.runs).map(\.xSP))
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.ySP), original.pages.flatMap(\.runs).map(\.ySP))
    }

    func testIndentFirstAliasesApplyToNumberedAndStarredSections() throws {
        let preamble = #"\makeatletter\let\@afterindentfalse\@afterindenttrue\makeatother"#
        for start in [#"\s{Heading}"#, #"\s*{Heading}"#, #"\s{One}\s*{Two}"#] {
            func offset(_ commands: String, _ body: String) throws -> Int64 {
                let doc = try compile(commands, #"\parindent=17pt "# + start + body)
                return try XCTUnwrap(doc.pages.first?.runs.first { $0.text.hasPrefix("Z") }?.xSP)
            }
            let origin = try offset("", "Z")
            XCTAssertEqual(try offset(preamble, "Z"), origin + 17 * 65536, start)
            XCTAssertEqual(try offset(preamble, #"\noindent Z"#), origin, start)
        }
    }

    func testSectionIndentSettersExecuteInOrderAndCanBeRestoredLocally() throws {
        let setup = #"""
        \makeatletter
        \let\enable\@afterindenttrue\let\disable\@afterindentfalse
        \def\@afterindenttrue{\typeout{ENABLED}\enable}
        \def\@afterindentfalse{\typeout{DISABLED}\disable}
        \def\secmark#1{\typeout{MARK=\if@afterindent yes\else no\fi}}
        \def\forceindent{\let\@afterindentfalse\relax}
        \makeatother
        """#
        let doc = try compile(setup, #"{\forceindent\s{A}X\par}\s{B}Y"#)
        XCTAssertEqual(doc.messages, ["ENABLED", "MARK=yes", "ENABLED", "DISABLED", "MARK=no"])
    }

    func testSectionSkipAssignmentPrecedesSettersAndTheSignTest() throws {
        let setup = #"""
        \makeatletter
        \def\probe{\typeout{FIRST=\number\@tempskipa}}
        \let\enable\@afterindenttrue
        \let\disable\@afterindentfalse
        \def\@afterindenttrue{\typeout{ON=\number\@tempskipa}\enable}
        \def\@afterindentfalse{\typeout{OFF=\number\@tempskipa}\disable}
        \def\positive{\@startsection{sec}{1}{0pt}{3pt}{4pt}{\bfseries}}
        \def\runin{\@startsection{sec}{1}{0pt}{2pt}{-4pt}{\bfseries}}
        \makeatother
        """#
        let doc = try compile(setup, #"\afterassignment\probe\s{A}X\par\positive{B}Y\par\runin{C}Z"#)
        XCTAssertEqual(doc.messages, ["FIRST=-131072", "ON=-131072", "OFF=131072", "ON=196608", "ON=131072"])
    }

    func testBrokenSectionIndentSetterDoesNotSilentlySucceed() {
        for setter in [#"\notdefined"#, #"\begingroup"#, #"\iftrue"#, #"\let\if@afterindent\relax"#,
                       #"\endgroup"#, #"\fi"#, #"\else"#, #"\global"#, #"X"#, #"\char65"#, #"\shipout\hbox{}"#, #"\s{X}"#] {
            let setup = #"\makeatletter\def\@afterindentfalse{"# + setter + #"}\makeatother"#
            XCTAssertThrowsError(try compile(setup, #"\s{Title}Z"#), setup)
        }
    }

    private let sectionWrappers = #"""
        \makeatletter
        \let\savedSect\@sect
        \let\savedStar\@ssect
        \def\@sect#1#2#3#4#5#6[#7]#8{%
          \typeout{HOOK=#1/#2/#7/#8}%
          \savedSect{#1}{#2}{#3}{#4}{#5}{#6}[{#7}]{X#8}}
        \def\@ssect#1#2#3#4#5{%
          \typeout{STAR=#5}%
          \savedStar{#1}{#2}{#3}{#4}{Y#5}}
        \def\secmark#1{\typeout{MARK=#1}}
        \def\r{\@startsection{sec}{1}{0pt}{2pt}{-4pt}{\bfseries}}
        \makeatother
        """#

    func testSavedCompositorReceivesShortTitleAndMarksAfterTypesetting() throws {
        let doc = try compile(sectionWrappers, #"""
            \s[Short]{Long}Body.\par\s*{Plain}Next.\par
            \s{Last}Final.\par\typeout{COUNT=\thesec}
            """#)
        XCTAssertEqual(doc.messages, ["HOOK=sec/1/Short/Long", "MARK=Short", "STAR=Plain",
                                       "HOOK=sec/1/Last/Last", "MARK=Last", "COUNT=2"])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.role == "heading" }.map(\.text).joined(), "1XLongYPlain2XLast")
        XCTAssertEqual(runs.filter { $0.role == "body" }.map(\.text).joined(), "Body.Next.Final.")
    }

    func testWrappedSectionRetainsProtectedClosingBracketAndRespectsNumberDepth() throws {
        let doc = try compile(sectionWrappers,
            #"\setcounter{secnumdepth}{0}\s[{Short]}]{Long}Body.\par\typeout{COUNT=\thesec}"#)
        XCTAssertEqual(doc.messages, ["HOOK=sec/1/Short]/Long", "MARK=Short]", "COUNT=0"])
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "XLongBody.")
    }

    func testSavedRunInCompositorDefersMarkUntilFollowingParagraph() throws {
        let doc = try compile(sectionWrappers, #"""
            \r[Short]{Long}\typeout{PENDING=\thesec}Text.\par
            \r*{Plain}Next.\par\typeout{COUNT=\thesec}
            """#)
        XCTAssertEqual(doc.messages, ["HOOK=sec/1/Short/Long", "PENDING=1", "MARK=Short",
                                       "STAR=Plain", "COUNT=1"])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.role == "heading" }.map(\.text).joined(), "1XLongYPlain")
        XCTAssertEqual(runs.filter { $0.role == "body" }.map(\.text).joined(), "Text.Next.")
    }

    func testUndefinedCompositorCannotSilentlyFallBackToTheDefault() {
        for (control, invocation) in [("@sect", #"\s{Title}"#), ("@ssect", #"\s*{Title}"#)] {
            XCTAssertThrowsError(try compile(#"\makeatletter\let\"# + control + #"\undefined\makeatother"#,
                                             invocation + "Body.")) { error in
                XCTAssertTrue(String(describing: error).contains(control), "\(error)")
            }
        }
    }

    func testForwardingOrRestoringTheCompositorPreservesBreaksAndPositions() throws {
        let base = #"""
            \textheight=54pt \textwidth=100pt \parskip=0pt
            \makeatletter
            \let\secmark\@gobble
            \let\savedSect\@sect\let\savedStar\@ssect
            \def\r{\@startsection{sec}{1}{0pt}{2pt}{-4pt}{\bfseries}}
            """#
        let forward = #"\def\@sect{\savedSect}\def\@ssect{\savedStar}"#
        let restore = #"\let\@sect\savedSect\let\@ssect\savedStar"#
        let body = #"""
            A\par\s[Short]{Title}First paragraph.\par
            \s*{Plain}Second paragraph.\par\r{Run}Final paragraph.\par
            """#
        func positions(_ setup: String) throws -> [[String]] {
            let doc = try compile(base + setup + #"\makeatother"#, body)
            return doc.pages.map { page in
                page.runs.map { "\($0.text) \($0.role) \($0.xSP) \($0.ySP) \($0.advanceSP)" }
            }
        }
        let original = try positions("")
        XCTAssertGreaterThan(original.count, 1)
        XCTAssertEqual(try positions(forward), original)
        XCTAssertEqual(try positions(forward + restore), original)
    }

    func testWrappedContentsUseShortTitleAndEvaluateRunInDepthWhenWritten() throws {
        let writer = #"""
            \makeatletter
            \def\addcontentsline#1#2#3{\typeout{TOC=#1/#2/#3}}
            \makeatother
            """#
        let doc = try compile(sectionWrappers + writer, #"""
            \s[Short]{Long}Body.\par
            \r[Run]{Head}\setcounter{secnumdepth}{0}Text.\par
            """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TOC=") },
                       [#"TOC=toc/sec/\numberline{1}Short"#, "TOC=toc/sec/Run"])
    }

    func testDisplayedSectionPreservesThePreviousSkipAcrossItsPenalty() throws {
        func heading(_ before: String) throws -> Int64 {
            let doc = try compile(#"\parskip=0pt"#, #"\noindent Ag"# + before + #"\s*{Title}After"#)
            return try XCTUnwrap(doc.pages[0].runs.first { $0.text.hasPrefix("T") }).ySP
        }
        let normal = try heading(#"\par"#)
        XCTAssertEqual(try heading(#"\par\vskip1pt"#), normal)
        XCTAssertEqual(try heading(#"\par\vskip7pt"#), normal + 5 * 65536)
        XCTAssertEqual(try heading(#"\vadjust{\vskip7pt}\par"#), normal + 5 * 65536)
    }

    func testSectionDispatchAcceptsGroupedActionsAndLeavesStarredInputToTheClass() throws {
        let source = #"""
        \makeatletter
        \def\numbered[#1]#2{\typeout{short=#1, long=#2}}
        \def\starred#1/#2;{\typeout{star=#1/#2}}
        \def\custom{\secdef{\typeout{numbered}\numbered}{\typeout{plain}\starred}}
        \makeatother
        """#
        let result = try compile(source, #"\custom[Small]{Full}\custom{Long]}\custom*alpha/beta;X"#)
        XCTAssertEqual(result.messages, ["numbered","short=Small, long=Full",
                                         "numbered","short=Long], long=Long]","plain","star=alpha/beta"])
    }

    func testNFSSRestoresInputCategoriesAfterReadingFontDeclarations() throws {
        let result = try compile(#"""
        \makeatletter
        \begingroup
        \catcode42=13\relax\nfss@catcodes
        \typeout{NFSS=\the\catcode32/\the\catcode9/\the\catcode13/\the\catcode42}
        \DeclareErrorFont{OT1}{cmr}{m}{n}{11}
        \endgroup
        \typeout{restored=\the\catcode32, fallback=\default@family/\default@series/\default@shape}
        \makeatother
        """#, "A")
        XCTAssertEqual(result.messages, ["NFSS=9/9/9/12","restored=10, fallback=cmr/m/n"])
    }

    func testNestedEnvironmentArgumentsAndClosingGroup() throws {
        let doc = try compile(#"""
          \makeatletter
          \newenvironment{note}[2][Default]{\def\nm{#2}\typeout{begin #1/\nm/\@currenvir}}{\typeout{end \nm/\@currenvir}}
          \makeatother
          """#, #"""
          \begin{note}{A}X\begin{note}[Nested]{B}Y\end{note}Z\end{note}
          """#)
        XCTAssertEqual(doc.messages, ["begin Default/A/note","begin Nested/B/note","end B/note","end A/note"])
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "XYZ")
        XCTAssertThrowsError(try compile(#"\newenvironment{x}{}{}"#, #"\begin{x}X\end{y}"#))
        XCTAssertThrowsError(try compile(#"\newenvironment{x}{}{}"#, #"\begin{x}X"#))
    }

    func testWrapperClosesItsInnerEnvironmentBeforeCheckingItsOwnName() throws {
        let setup = #"""
        \makeatletter
        \newenvironment{panel}{\@checkend{panel}\def\local{P}}{\typeout{inner/\@currenvir/\local}}
        \newenvironment{drawer}{\def\local{D}\begin{panel}}{\end{panel}\typeout{outer/\@currenvir/\local}}
        \makeatother
        """#
        let document = try compile(setup, #"\begin{drawer}A\end{drawer}B"#)
        XCTAssertEqual(document.messages, ["inner/panel/P", "outer/drawer/D"])
        XCTAssertEqual(document.pages[0].runs.map(\.text).joined(), "AB")
        XCTAssertThrowsError(try compile(setup, #"\begin{drawer}X\end{missing}"#))
    }

    func testTextLineBreakRetainsParagraphIndentAndAddsSpaceAfterItsOwnLine() throws {
        let doc = try compile(#"\parindent=8pt\parskip=17pt"#, #"A\\[3pt]B\newline C"#)
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.text), ["A","B","C"])
        XCTAssertEqual(runs[0].xSP - runs[1].xSP, 8 * 65_536)
        XCTAssertEqual(runs[1].xSP, runs[2].xSP)
        XCTAssertEqual(runs[1].ySP - runs[0].ySP, runs[2].ySP - runs[1].ySP + 3 * 65_536)
        XCTAssertThrowsError(try compile("", #"\\X"#))
    }

    func testClassCanPatchTheLiveOptionalAndStarredBreakHelpers() throws {
        let doc = try compile("", #"""
        \makeatletter
        \def\marker{\typeout{patched}}
        \edef\@xnewline{\noexpand\marker\unexpanded\expandafter{\@xnewline}}
        \let\savedoption\@newline
        \def\@newline[#1]{\typeout{option=#1}\savedoption[4pt]}
        \let\savedspace\@vspace@calcify
        \def\@vspace@calcify#1{\typeout{space=#1}\savedspace{2pt}}
        \noindent A\\*[7pt]B\\C
        """#)
        XCTAssertEqual(doc.messages, ["patched", "option=7pt", "space=4pt", "patched"])
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.text), ["A", "B", "C"])
        guard runs.count == 3 else { return }
        XCTAssertEqual(runs[1].ySP - runs[0].ySP, runs[2].ySP - runs[1].ySP + 2 * 65_536)
    }

    func testRedefinedBreakCommandsAndAftergroupMaterialAreNotFoldedAway() throws {
        let doc = try compile("", #"""
        \makeatletter
        \let\savedbreak\break
        \def\break{\typeout{end}\savedbreak}
        \let\savedno\nobreak
        \def\nobreak{\typeout{no}\savedno}
        \noindent A\\*B
        \let\break\savedbreak\let\nobreak\savedno
        \def\marker{\typeout{after}}
        \def\@vspace@calcify#1{\aftergroup\marker\vskip#1\relax}
        \\[1pt]C
        \def\@gnewline#1{\typeout{live}}
        \\D
        """#)
        XCTAssertEqual(doc.messages, ["no", "no", "end", "after", "live"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABCD")
    }

    func testAdjustedLineBreakInInternalVerticalLists() throws {
        for kind in [#"\vbox"#, #"\vtop"#] {
            let doc = try compile("", #"\setbox0=\#(kind){\hsize=100pt\noindent A\\*[3pt]B\\C\par}\box0"#)
            let runs = doc.pages[0].runs
            XCTAssertEqual(runs.map(\.text), ["A", "B", "C"])
            guard runs.count == 3 else { continue }
            XCTAssertEqual(runs[1].ySP - runs[0].ySP, runs[2].ySP - runs[1].ySP + 3 * 65_536)
        }
        XCTAssertThrowsError(try compile("", #"\hbox{A\\[2pt]B}"#))
    }

    func testRenewEnvironmentAndUnusedOptionalClosingDefinitions() throws {
        let doc = try compile(#"\newenvironment{note}{A}{B}\renewenvironment*{note}[1]{[#1]}{!}"#,
                              #"\begin{note}{Z}\end{note}"#)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "[Z]!")
        XCTAssertThrowsError(try compile(#"\renewenvironment{missing}{}{}"#, "X"))
    }

    func testMathCharacterAndCountAliasesShareQuantitySemantics() throws {
        let doc = try compile(#"""
        \makeatletter
        \mathchardef\largecode=10000 \chardef\A=65 \mathchardef\B=65
        \count193=44 \advance\@lowpenalty by 3
        \typeout{\the\@lowpenalty/\the\count193/\the\largecode/\the\@M}
        \ifx\A\B\typeout{wrong}\else\typeout{different}\fi
        \ifx\largecode\@M\typeout{same}\fi
        \makeatother
        """#, "X")
        XCTAssertEqual(doc.messages, ["47/47/10000/10000", "different", "same"])
        XCTAssertThrowsError(try compile(#"\mathchardef\bad=32768"#, "X"))
    }

    func testFixedFacesInsideAWordRestoreSelectionAndAdvance() throws {
        let doc = try compile("", #"I{\bfseries MM}I"#)
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.text), ["I","MM","I"])
        XCTAssertEqual(runs.map(\.textFace), [nil, .bold, nil])
        let bold = try EngineJob.boldFontMetrics.get()
        let advance = try XCTUnwrap(bold.width(of: 77, at: 655360))
        XCTAssertEqual(runs[1].advanceSP, 2 * advance)
        XCTAssertEqual(runs[1].glyphOffsetsSP, [0, advance])
        XCTAssertEqual(runs[2].xSP, runs[1].xSP + runs[1].advanceSP)
    }

    func testSectionNumbersStylesOptionalTitleAndFollowingParagraph() throws {
        let doc = try compile(#"\parindent=10pt"#, #"\s[Short]{Long}Body.\s*{Other}More.\s{Last}End."#)
        let headings = doc.pages.flatMap(\.runs).filter { $0.role == "heading" }
        XCTAssertEqual(headings.map(\.text), ["1","Long","Other","2","Last"])
        XCTAssertTrue(headings.allSatisfy { $0.fontFace == .bold })
        let body = try XCTUnwrap(doc.pages[0].runs.first { $0.text == "Body." })
        XCTAssertEqual(body.xSP, headings[0].xSP)
        XCTAssertNil(body.fontFace)
    }
    func testDisplayedHeadingAndItsLabelMoveWithTheFollowingParagraph() throws {
        let preamble = #"\textwidth=70pt\textheight=54pt \parskip=0pt\parindent=0pt"#
        for label in ["", #"\label{sec}"#] {
            let document = try compile(preamble, #"Z\par Z\par \s{Mark}"# + label +
                "First paragraph follows the heading and comes before the end.")
            XCTAssertEqual(document.pages.count, 3)
            let first = document.pages[0], second = document.pages[1]
            XCTAssertFalse(first.runs.contains { $0.role == "heading" })
            XCTAssertTrue(second.runs.contains { $0.role == "heading" && $0.text == "Mark" })
            XCTAssertTrue(second.runs.contains { $0.text == "First" })
            XCTAssertEqual(second.anchors.map(\.id), label.isEmpty ? [] : ["sec"])
        }
    }

    func testExplicitPageBreakAfterHeadingRestoresParagraphIndentation() throws {
        let preamble = #"\parindent=15pt"#
        func firstBodyX(_ body: String) throws -> Int64 {
            let doc = try compile(preamble, body)
            return try XCTUnwrap(doc.pages.flatMap(\.runs).first { $0.text == "Body." }).xSP
        }
        let normal = try firstBodyX("Body.")
        let afterHeading = try firstBodyX(#"\s{A}Body."#)
        XCTAssertEqual(normal - afterHeading, 15 * 65_536)
        for pageBreak in [#"\newpage"#, #"\clearpage"#, #"\cleardoublepage"#] {
            XCTAssertEqual(try firstBodyX(#"\s{A}"# + pageBreak + " Body."), normal)
        }
    }

    func testTextQuadInvokesEveryParBeforeItAddsHorizontalGlue() throws {
        let doc = try compile(#"\parindent=15pt"#, #"""
            \setbox0=\hbox{X}
            \s{A}\copy0\quad\copy0\par
            \s{B}\copy0\hskip1em\copy0\par
            \everypar{\typeout{start}}\quad\quad\copy0\par
            """#)
        let runs = doc.pages.flatMap(\.runs).filter { $0.text == "X" }
        XCTAssertEqual(runs.count, 5)
        guard runs.count == 5 else { return }
        XCTAssertEqual(runs[1].xSP, runs[3].xSP)
        XCTAssertEqual(runs[1].xSP - runs[0].xSP, 10 * 65_536)
        XCTAssertEqual(doc.messages, ["start"])
    }

    func testDisplayedHeadingInstallsReplaceableScopedEveryPar() throws {
        let doc = try compile(#"\parindent=15pt\makeatletter"#, #"""
            \s{A}\if@nobreak\typeout{pending}\fi\everypar{X}Body.\par
            \s{B}{\newpage}\if@nobreak\typeout{stale}\fi Next.
            """#)
        XCTAssertEqual(doc.messages, ["pending"])
        let first = try XCTUnwrap(doc.pages[0].runs.first { $0.text.contains("Body.") })
        let next = try XCTUnwrap(doc.pages[1].runs.first { $0.text.contains("Next.") })
        XCTAssertEqual(first.xSP, next.xSP)
        XCTAssertTrue(doc.pages[0].runs.map(\.text).joined().contains("XBody."))
    }

    func testRunInHeadingSurvivesSpaceAfterAssignmentAndFlushesAtPageEnd() throws {
        let doc = try compile(#"""
            \makeatletter\def\r{\@startsection{sec}{1}{0pt}{2pt}{-4pt}{\bfseries}}
            \let\secmark\@gobble\makeatother
            """#, #"""
            \r{First}\setcounter{sec}{5} Body.\par\r*{Second}\newpage
            Tail.\par\r*{Third}
            """#)
        XCTAssertEqual(doc.pages.count, 2)
        let text = doc.pages.map { $0.runs.map(\.text).joined() }
        XCTAssertTrue(text[0].contains("1FirstBody."))
        XCTAssertTrue(text[0].contains("Second"))
        XCTAssertTrue(text[1].contains("Tail."))
        XCTAssertTrue(text[1].contains("Third"))
    }

    func testCenterAndInlineTabularUseRealStrutAndRestoreBodyAlignment() throws {
        let doc = try compile(#"\makeatletter\tabcolsep=6pt\makeatother"#,
            #"\begin{center}\begin{tabular}[t]{c}Two words\end{tabular}\end{center}Body"#)
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.text), ["Two", "words", "Body"])
        XCTAssertEqual(runs[0].ySP, runs[1].ySP)
        XCTAssertGreaterThan(runs[0].xSP, runs[2].xSP)
        XCTAssertGreaterThan(runs[2].ySP, runs[1].ySP)
        XCTAssertThrowsError(try compile("", #"\begin{tabular}[t]{cc}X&Y&Z\end{tabular}"#))
        let cell = try compile("", #"\begin{tabular}[t]{c}X\par Y\end{tabular}"#)
        XCTAssertEqual(cell.pages[0].runs.map(\.text).joined(), "XY")
    }

    func testPrintedFontSelectionShipsOnlyTheDocumentFaces() throws {
        let plain = try Baren.html(compile("", "A"))
        let bold = try Baren.html(compile("", #"{\bfseries A}"#))
        let slanted = try Baren.html(compile("", #"{\slshape A}"#))
        XCTAssertFalse(plain.contains("font/ttf;base64,"))
        XCTAssertTrue(bold.contains("font-weight:700;src:url(data:font/ttf;base64,"))
        XCTAssertFalse(bold.contains("font-style:oblique;src:url(data:font/ttf;base64,"))
        XCTAssertTrue(slanted.contains("font-style:oblique;src:url(data:font/ttf;base64,"))
        XCTAssertFalse(slanted.contains("font-weight:700;src:url(data:font/ttf;base64,"))
    }

    func testPlainAndEmptyStylesSuppressMarkArgumentsAndRestoreOnGroupExit() throws {
        let result = try compile(#"""
            \makeatletter\def\@mkboth#1#2{\typeout{mark #1/#2}}
            """#, #"""
            {\pagestyle{plain}\@mkboth{\undefinedA}{\undefinedB}}
            \@mkboth{A}{B}
            {\pagestyle{empty}\@mkboth{\undefinedA}{\undefinedB}}
            \thispagestyle{plain}\@mkboth{C}{D}X
            """#)
        XCTAssertEqual(result.messages, ["mark A/B", "mark C/D"])
    }

}
