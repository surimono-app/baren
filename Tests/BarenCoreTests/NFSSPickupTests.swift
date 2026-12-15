import Foundation
import XCTest
@testable import BarenCore

final class NFSSPickupTests: XCTestCase {
    private func compile(_ source: String, files: [String: String] = [:],
                         fontProfile: BarenFontProfile = .computerModern,
                         engineProfile: BarenEngineProfile = .standard, readerLayout: ReaderPageLayout? = nil) throws -> PageDocument {
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        var project = files
        project["main.tex"] = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                         with: #"\documentclass{probe}"#)
        project["probe.cls"] = initial
        return try Baren.compile(entry: "main.tex", files: project, fontProfile: fontProfile,
                                 engineProfile: engineProfile, readerLayout: readerLayout)
    }

    private func compare(_ filename: String, in directory: String = "nfss-pickup",
                         expected: [String], font: String) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/" + directory + "/" + filename + ".tex")
        let document = try compile(String(contentsOf: file, encoding: .utf8))
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, expected)
        XCTAssertEqual(document.pages.count, 1)
        let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text).joined(), "X")
        XCTAssertEqual(body.first?.texFont, font)
    }

    private let declaredTimes = #"""
    \DeclareFontFamily{T1}{ptm}{}
    \DeclareFontShape{T1}{ptm}{m}{n}{<->ptmr8t}{}
    \DeclareFontShape{T1}{ptm}{m}{it}{<->ptmri8t}{}
    \renewcommand{\encodingdefault}{T1}
    \renewcommand{\rmdefault}{ptm}
    """#

    private let timesPickupObserver = #"""
    \newcount\loads
    \let\oldpick\pickup@font \let\olddefine\define@newfont
    \def\define@newfont{\global\advance\loads by1\relax\olddefine}
    \def\pickup@font{\oldpick
      \typeout{TP:pickup=\the\loads/\fontname\font/\expandafter\fontname\font@name}}
    """#

    func testDeclaredT1TimesBeginPickupUsesOriginalCacheAndSizedMiss() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \AtBeginDocument{\#(timesPickupObserver)
          \selectfont
          {\fontsize{9}{11}\selectfont\noindent\char233\par}
          \let\pickup@font\oldpick \let\define@newfont\olddefine}
        \begin{document}
        \typeout{TP:outside=\the\loads/\fontname\font}
        \noindent ffi\par
        \end{document}
        """#
        let doc = try compile(source, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=0/ptmr8t/ptmr8t",
            "TP:pickup=1/ptmr8t/ptmr8t at 9.0pt",
            "TP:outside=1/ptmr8t"
        ])
        let runs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(runs.map(\.texFont), ["ptmr8t", "ptmr8t"])
        XCTAssertEqual(runs.map(\.texSlot), [233, 30])
        XCTAssertEqual(runs.map(\.sizeSP), [589824, 655360])
        let data = try doc.classicDVI()
        XCTAssertNotNil(data.range(of: Data("ptmr8t".utf8)))
    }

    func testDeclaredT1TimesBodyPickupReusesGlobalCacheAfterGroup() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \begin{document}
        \#(timesPickupObserver)
        {\fontsize{9}{11}\selectfont\typeout{TP:9pt-A=\number\fontcharwd\font65}}
        \fontsize{9}{11}\selectfont
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \noindent A\par
        \end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/ptmr8t/ptmr8t at 9.0pt",
            "TP:9pt-A=425851",
            "TP:pickup=1/ptmr8t/ptmr8t at 9.0pt"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).last?.sizeSP, 589824)
    }

    func testDeclaredT1TimesPickupDoesNotEnableOtherRequestsOrCallbacks() throws {
        let cases = [
            (#"\fontshape{it}\selectfont"#, "changed NFSS pickup outside direct roman"),
            (#"\def\pickup@font{\selectfont}\selectfont"#, "Reentrant selectfont"),
            (#"\def\pickup@font{\@gobble}\selectfont"#, "Inspecting an NFSS body acquisition continuation"),
            (#"\def\pickup@font{\global\expandafter\font\font@name=ptmr8t at 10pt\relax}\fontsize{9}{11}\selectfont"#,
             "Unsupported declared T1 Times pickup font"),
            (#"\def\pickup@font{\oldpick\hyphenchar\font@name=-1\relax}\fontsize{9}{11}\selectfont"#,
             "Hyphenchar assignment outside bounded body font extraction"),
            (#"\defaulthyphenchar=-1\relax\fontsize{9}{11}\selectfont"#, "Unsupported control sequence"),
            (#"\defaultskewchar=65\relax\fontsize{9}{11}\selectfont"#, "Unsupported control sequence"),
            (#"$x$"#, "unsupported: pickup@font"),
            (#"\selectfont X\clearpage"#, "redefined pickup@font during standard page output")
        ]
        for (body, failure) in cases {
            let source = #"""
            \documentclass{article}\makeatletter
            \#(declaredTimes)
            \begin{document}
            \#(timesPickupObserver)
            \#(body)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \noindent X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), body) {
                XCTAssertTrue(String(describing: $0).contains(failure), "\(body): \($0)")
            }
        }
    }

    func testDeclaredT1TimesPickupPreservesReaderAndAlteredDeclarationBoundaries() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \#(declaredTimes)
        \begin{document}
        \#(timesPickupObserver)
        \selectfont
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \noindent X\end{document}
        """#
        let reader = ReaderPageLayout(paperWidthMM: 210, paperHeightMM: 297,
                                      marginsMM: .init(top: 12, right: 12.5, bottom: 12, left: 12.5),
                                      textScalePercent: 117)
        XCTAssertThrowsError(try compile(source, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported declared T1 Times pickup context"), "\($0)")
        }
        for declaration in [
            #"\DeclareFontShape{T1}{ptm}{m}{n}{<->ptmr7t}{}"#,
            #"\expandafter\def\csname T1+ptm\endcsname{\relax}"#
        ] {
            let altered = source.replacingOccurrences(of: #"\begin{document}"#, with: #"\begin{document}"# + declaration)
            XCTAssertThrowsError(try compile(altered), declaration) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported declared T1 Times pickup context or declaration"), "\($0)")
            }
        }
    }

    func testDeclaredT1TimesCannotTreatAFontAcquiredByOutputAsAProvenMiss() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \newtoks\SavedRoutine\SavedRoutine=\output
        \output{\setbox8\hbox{\fontsize{9}{11}\selectfont F}\the\SavedRoutine}
        \begin{document}
        \noindent A\par\newpage
        \output\SavedRoutine
        \#(timesPickupObserver)
        \fontsize{9}{11}\selectfont
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \noindent B\par\end{document}
        """#
        // Original: native custom output loads 9pt and the later body
        // wrapper observes a hit. A measured face is not a proved selector.
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Unproven cached selector during declared T1 Times pickup"), "\($0)")
        }
    }

    func testTwoPartAppendRunsBeforeSelectionEvenForCacheHits() throws {
        try compare("01-append", expected: [
            "PU:expected=yes", "PU:pre=1/0/cmr10/cmr10/inner",
            "PU:pre=2/1/cmr10/cmr9/inner", "PU:post=cmr9/outer",
            "PU:pre=3/1/cmr9/cmr9/inner", "PU:pre=4/1/cmr10/cmr9/inner",
            "PU:end=4/1/cmr9/outer"
        ], font: "cmr9")
    }

    func testExplicitPickupLoadsWithoutSelectingAndRestoresOuterKey() throws {
        try compare("02-public", expected: [
            "PU:afterload=cmr10/cmr9", "PU:loaded=1/cmr10/cmr9",
            "PU:hit=1/cmr10/cmr9", "PU:outside=1/cmr10/cmr10"
        ], font: "cmr10")
    }

    func testSavedAliasesAndIndependentNewFontWrapper() throws {
        try compare("03-request", expected: [
            "PU:key=9/1/1/cmr10/cmr9", "PU:key=12/2/2/cmr9/cmr12",
            "PU:key=9/3/2/cmr9/cmr9", "PU:end=3/3/cmr8"
        ], font: "cmr12")
    }

    func testSelectionHookSeesNewPhysicalFontBeforeBaselineUpdate() throws {
        try compare("04-order", expected: [
            "PU:pickup=cmr10/cmr9/12.0pt", "PU:hook=cmr9/12.0pt", "PU:after=cmr9/11.0pt"
        ], font: "cmr9")
    }

    func testGlobalKeyChangeMaskedByAnEqualLocalDefinitionSurvivesSelection() throws {
        try compare("05-outer-key", expected: ["PU:outer=changed"], font: "cmr10")
    }

    func testDeferredBoldMergeStillRunsPickupAfterShapeCheck() throws {
        try compare("06-series", expected: [
            "PU:expectednew=yes", "PU:pick=bx/n/10/cmr10/cmbx10", "PU:end=1/2/cmbx10/12.0pt"
        ], font: "cmbx10")
    }

    func testGroupAcquisitionRetainsGlobalSelectorButNotPhysicalSelection() throws {
        try compare("07-group-reselect", expected: [
            "PU:pick=m/n/12/cmr10/cmr12", "PU:pick=m/n/12/cmr10/cmr12", "PU:end=2/1/cmr12/14.0pt"
        ], font: "cmr12")
    }

    func testManualPreloadCannotBePromotedToARecordedBodyCache() throws {
        // The original selects cmr9 without another load. A public call
        // outside selectfont has no tracked acquisition in this adapter.
        for pickup in ["", #"\let\original\pickup@font \def\pickup@font{\original\relax}"#] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \begingroup
            \expandafter\def\expandafter\font@name\expandafter{\csname OT1/cmr/m/n/9\endcsname}
            \pickup@font
            \endgroup
            \let\loader\try@load@fontshape
            \def\try@load@fontshape{\relax\loader}
            \#(pickup)
            \fontsize{9}{11}\selectfont
            X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), pickup) {
                XCTAssertTrue(String(describing: $0).contains("redefined NFSS body font cache"), "\($0)")
            }
        }
    }

    func testBeginHookCanAppendAGroupedObserverBeforeAStockHit() throws {
        try compare("01-hook-hit", in: "nfss-begin-pickup", expected: [
            "PU:begin=cmr10/cmr10", "PU:body=cmr10/12.0pt"
        ], font: "cmr10")
    }

    func testBeginHookAcquiresOnceAndReusesTheSelectorOutsideItsGroup() throws {
        try compare("02-hook-miss", in: "nfss-begin-pickup", expected: [
            "PU:pickup=1/cmr10/cmr9/12.0pt", "PU:selected=cmr9/12.0pt", "PU:outside=cmr10/cmr9",
            "PU:pickup=1/cmr10/cmr9/12.0pt", "PU:body=1/cmr9/11.0pt"
        ], font: "cmr9")
    }

    func testBeginHookMayWrapOnlyTheDefinition() throws {
        try compare("03-hook-definition", in: "nfss-begin-pickup", expected: [
            "PU:cached=0/cmr10", "PU:loaded=1/cmr12", "PU:body=1/cmr12/14.0pt"
        ], font: "cmr12")
    }

    // Reference probes use the unmodified article class with pdfTeX in DVI mode.
    private func hookProbe(_ registration: String, afterBegin: String = "") -> String {
        #"""
        \documentclass{article}
        \makeatletter
        \def\wrap{\let\origpick\pickup@font
          \def\pickup@font{\origpick
            \typeout{PU:pickup=\fontname\font/\expandafter\fontname\font@name/\the\baselineskip}}}
        \def\restore{\let\pickup@font\origpick}
        \def\inside{\fontsize{9}{11}\selectfont
          \typeout{PU:inside=\fontname\font/\the\baselineskip}}
        \def\tailpick{\fontsize{9}{11}\selectfont}
        \#(registration)
        \begin{document}\#(afterBegin)
        \typeout{PU:body=\fontname\font/\the\baselineskip}
        \noindent X\end{document}
        """#
    }

    func testExecutingHookKeepsPickupThroughNestedBoxAndInputFrames() throws {
        for (step, body) in [
            (#"\setbox0=\hbox{\inside}"#, "cmr10/12.0pt"),
            (#"\sbox0{\inside}"#, "cmr10/12.0pt"),
            (#"\input{pu-child.cfg}"#, "cmr9/11.0pt"),
            (#"\InputIfFileExists{pu-child.cfg}{}{\typeout{PU:no}}"#, "cmr9/11.0pt")
        ] {
            let source = hookProbe(#"\AtBeginDocument{\wrap \#(step)\restore}"#)
            let doc = try compile(source, files: ["pu-child.cfg": "\\inside%\n"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
                "PU:pickup=cmr10/cmr9/12.0pt", "PU:inside=cmr9/11.0pt", "PU:body=" + body
            ], step)
        }
    }

    func testMacroAtHookTailAndLateNamedHookCanSelectTheBodyFont() throws {
        // Next-use code runs after the regular contributions. The final
        // macro's expansion must still see an executing hook frame.
        for registration in [#"\AddToHook{begindocument}[zz]"#, #"\AddToHookNext{begindocument}"#,
                             #"\AddToHook{begindocument/end}[zz]"#] {
            let source = hookProbe(registration + #"{\wrap\tailpick}"#, afterBegin: #"\restore"#)
            let doc = try compile(source)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
                "PU:pickup=cmr10/cmr9/12.0pt", "PU:body=cmr9/11.0pt"
            ], registration)
            XCTAssertEqual(doc.pages.flatMap(\.runs).first { $0.role == "body" }?.texFont, "cmr9")
        }
    }

    func testBeforeHookAndUnsupportedProfilesDoNotGainPickupAccess() throws {
        let before = hookProbe(#"\AddToHook{begindocument/before}[zz]{\wrap\selectfont\restore}"#)
        let ordinary = hookProbe(#"\AddToHook{begindocument}[zz]{\wrap\tailpick}"#, afterBegin: #"\restore"#)
        for (source, font, engine) in [
            (before, BarenFontProfile.computerModern, BarenEngineProfile.standard),
            (ordinary, .bundled, .standard), (ordinary, .computerModern, .upTeX),
            (ordinary, .computerModern, .pTeX)
        ] {
            XCTAssertThrowsError(try compile(source, fontProfile: font, engineProfile: engine)) {
                XCTAssertTrue(String(describing: $0).contains("changed NFSS pickup outside direct roman"),
                              "\(font), \(engine): \($0)")
            }
        }
    }

    func testWarmMathKeepsDirectSelectionSeparateFromNestedTextInBothContexts() throws {
        // The first formula initializes the families before installing the
        // wrapper. The math parser rejects direct selection; a nested text
        // hbox can select and must run the live callback exactly once.
        func probe(_ step: String, inHook: Bool) -> String {
            let action = #"\setbox0=\hbox{$ $\wrap$\#(step)$\restore}"#
            return inHook ? hookProbe(#"\AtBeginDocument{\#(action)}"#) : hookProbe("", afterBegin: action)
        }
        for inHook in [true, false] {
            XCTAssertThrowsError(try compile(probe(#"\selectfont"#, inHook: inHook))) {
                XCTAssertTrue(String(describing: $0).contains(#"Unsupported math command: \selectfont"#), "\($0)")
            }
            let doc = try compile(probe(#"\hbox{\selectfont}"#, inHook: inHook))
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
                "PU:pickup=cmr10/cmr10/12.0pt", "PU:body=cmr10/12.0pt"
            ])
        }
    }

    func testNestedTextAfterMathSetupCannotInspectThePrivatePickupContinuation() throws {
        // The original futurelet sees font@name. The adapter must not expose
        // its private continuation in place of that token.
        for step in [#"\futurelet\peek\inspect"#, #"\@gobble"#] {
            let source = #"""
            \documentclass{article}\makeatletter
            \def\inspect{\ifx\peek\font@name\typeout{PU:key}\else\typeout{PU:other}\fi}
            \AtBeginDocument{\setbox0=\hbox{$ $\let\origpick\pickup@font
              \def\pickup@font{\origpick\#(step)}$\hbox{\selectfont}$}}
            \begin{document}X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), step) {
                XCTAssertTrue(String(describing: $0).contains("Inspecting an NFSS body acquisition continuation"),
                              "\(step): \($0)")
            }
        }
    }

    func testScheduledBeginHookDoesNotAuthorizeEarlyFontInitialization() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \AtBeginDocument{\typeout{PU:hook}}
        \def\normalsize{\let\original\pickup@font
          \def\pickup@font{\original\relax}%
          \fontsize{10}{12}\selectfont
          \let\pickup@font\original}
        \begin{document}X\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("changed NFSS pickup outside direct roman"), "\($0)")
        }
    }

    func testBeginHookDoesNotAuthorizeReentryOrInspection() throws {
        for (change, reason) in [
            (#"\selectfont"#, "Reentrant selectfont"),
            (#"\@gobble"#, "Inspecting an NFSS body acquisition continuation")
        ] {
            let source = #"""
            \documentclass{article}\makeatletter
            \AtBeginDocument{\let\original\pickup@font
              \def\pickup@font{\original\#(change)}%
              \selectfont
              \let\pickup@font\original}
            \begin{document}X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), change) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(change): \($0)")
            }
        }
    }

    func testBeginHookDoesNotExtendPickupToUnmodeledContexts() throws {
        for (step, reason) in [
            (#"\ttfamily"#, "changed NFSS pickup outside direct roman"),
            (#"\selectfont $x$"#, "unsupported: pickup@font"),
            (#"\selectfont X\clearpage"#, "redefined pickup@font during standard page output")
        ] {
            let source = #"""
            \documentclass{article}\makeatletter
            \AtBeginDocument{\let\original\pickup@font
              \def\pickup@font{\original\relax}%
              \#(step)
              \let\pickup@font\original}
            \begin{document}X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), step) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(step): \($0)")
            }
        }
    }

    func testPickupCannotReclaimAnOverwrittenSelector() throws {
        for size in ["9", "10"] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \let\original\pickup@font
            \def\pickup@font{\original
              \expandafter\let\expandafter\copied\font@name
              \global\expandafter\let\font@name\copied}
            \fontsize{\#(size)}{11}\selectfont
            \let\pickup@font\original
            X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), size) {
                XCTAssertTrue(String(describing: $0).contains("redefined NFSS body font cache"), "\($0)")
            }
        }
    }

    func testOnlyTheUnchangedRomanHyphenCharacterIsAccepted() throws {
        let source = #"""
        \documentclass{article}\makeatletter\begin{document}
        \hyphenchar\font=-1\relax X\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Hyphenchar assignment outside bounded"), "\($0)")
        }
    }

    func testMathSetupDoesNotSkipChangedPickup() throws {
        let source = #"""
        \documentclass{article}\makeatletter\begin{document}
        \let\original\pickup@font
        \def\pickup@font{\original\typeout{PU:math}}
        $x$
        \let\pickup@font\original
        \end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("unsupported: pickup@font"), "\($0)")
        }
    }

    func testUnpublishedMathSelectorsCannotTriggerANewBodyDefinition() throws {
        // With the stock article class the first formula defines both
        // roman selectors globally. The original retains M, not N.
        let optical = #"\DeclareMathSizes{10}{10}{7.5}{5}"#
        for (size, declaration) in [("7", ""), ("5", ""), ("7.5", optical), ("7", optical)] {
            let source = #"""
            \documentclass{article}\makeatletter
            \#(declaration)
            \begin{document}
            \noindent $x^2$%
            \gdef\marker{M}\let\orignew\define@newfont
            \def\define@newfont{\gdef\marker{N}\orignew}%
            {\fontsize{\#(size)}{9}\selectfont X}%
            \let\define@newfont\orignew
            \marker\end{document}
            """#
            XCTAssertThrowsError(try compile(source), size) {
                XCTAssertTrue(String(describing: $0).contains("unpublished math selector: OT1/cmr/m/n/" + size), "\($0)")
            }
        }
    }

    func testChangedPickupCannotSkipFirstMathAlphabetActivation() throws {
        for command in [#"\pickup@font"#, #"\define@newfont"#] {
            // The original invokes each helper three times for the first
            // independent alphabet load, but never on a same-size reuse.
            let source = #"""
            \documentclass{article}\makeatletter\newcount\picks
            \begin{document}
            \noindent $x^2$%
            \let\original\#(command)
            \def\#(command){\global\advance\picks1\relax\original}%
            $\mathbf{X}$%
            \let\#(command)\original
            \typeout{PU:after=\the\picks}
            Y\end{document}
            """#
            XCTAssertThrowsError(try compile(source), command) {
                XCTAssertTrue(String(describing: $0).contains("unsupported: " + command.dropFirst()), "\($0)")
            }
            let reuse = source.replacingOccurrences(of: "$x^2$", with: #"$\mathbf{x}$"#)
            let document = try compile(reuse)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, ["PU:after=0"])
        }
    }

    func testOrdinarySelectionsAndProvenTextCachesRemainAvailableAfterMath() throws {
        let source = #"""
        \documentclass{article}\makeatletter\newcount\loads
        \begin{document}
        \noindent $x^2$%
        {\fontsize{7}{9}\selectfont Z}%
        \let\orignew\define@newfont
        \def\define@newfont{\global\advance\loads1\relax\orignew}%
        {\fontsize{7}{9}\selectfont X}%
        \typeout{PU:hit=\the\loads}%
        {\fontsize{9}{11}\selectfont Y}%
        \typeout{PU:miss=\the\loads}%
        \let\define@newfont\orignew
        \end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, ["PU:hit=0", "PU:miss=1"])
    }

    func testPickupCannotChangeRequestOrSwallowContinuation() throws {
        for (change, message) in [
            (#"\def\f@size{12}"#, "Changing the request"),
            (#"\def\font@name{bad}"#, "Changing the font key"),
            (#"\selectfont"#, "Reentrant selectfont"),
            (#"\afterassignment\relax"#, "altered NFSS"),
            (#"\@gobble"#, "Inspecting an NFSS body acquisition continuation"),
            (#"\futurelet\look\relax"#, "Inspecting an NFSS body acquisition continuation")
        ] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \let\original\pickup@font
            \def\pickup@font{\original\#(change)}
            \fontsize{9}{11}\selectfont
            \let\pickup@font\original
            X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), change) {
                XCTAssertTrue(String(describing: $0).contains(message), "\(change): \($0)")
            }
        }
    }

    func testRunningPagePickupRemainsAnExplicitBoundary() throws {
        let source = #"""
        \documentclass{article}\makeatletter\begin{document}
        \let\original\pickup@font
        \def\pickup@font{\original\typeout{PU:page}}
        X\clearpage\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("redefined pickup@font during standard page output"), "\($0)")
        }
    }
}
