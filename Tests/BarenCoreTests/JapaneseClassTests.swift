import XCTest
@testable import BarenCore

final class JapaneseClassTests: XCTestCase {
    func run(_ source: String, class body: String = "", profile: BarenEngineProfile = .upTeX) throws -> [String] {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "probe.cls": body], engineProfile: profile).messages
    }

    func testJapaneseAndRomanSeriesRemainSeparateUntilSelection() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \def\report#1{\typeout{S-#1=\f@series/\k@series}}
        \begin{document}
        \report{N}{\fontseries{bx}\report{pending}\selectfont\report{B}
        {\kanjiseries{m}\selectfont\report{L}}
        \romanseries{m}\selectfont\report{K}}\report{end}
        \end{document}
        """#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let messages = try run(source, profile: profile)
            XCTAssertEqual(messages.filter { $0.hasPrefix("S-") },
                           ["S-N=m/m", "S-pending=m/m", "S-B=bx/bx", "S-L=bx/m", "S-K=m/bx", "S-end=m/m"])
        }
    }

    func testJapaneseSeriesRequestsExpandOnSelectionAndSurviveOtherAlphabetUseFont() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \def\report#1{\typeout{S-#1=\f@series/\k@series}}
        \begin{document}
        \def\weight{m}\fontseries\weight\def\weight{bx}\selectfont\report{B}
        \fontseries{m}\kanjiseries{bx}\usefont{OT1}{cmr}{m}{n}\report{K}
        \fontseries{bx}\usefont{\k@encoding}{mc}{m}{n}\report{L}
        \fontseries{bx}\normalfont\report{reset}
        \end{document}
        """#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let messages = try run(source, profile: profile)
            XCTAssertEqual(messages.filter { $0.hasPrefix("S-") },
                           ["S-B=bx/bx", "S-K=m/bx", "S-L=bx/m", "S-reset=m/m"])
        }
    }

    func testJapaneseDeclarationsApplyTheFamilyWeightAfterTheSharedRequest() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \def\report{\typeout{S-\f@series/\k@family/\k@series}}
        \begin{document}
        {\bfseries\report\mdseries\report}
        {\def\bfseries@mc{m}\bfseries\report}
        {\gtfamily\def\bfseries@gt{m}\bfseries\report}
        \end{document}
        """#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let messages = try run(source, profile: profile)
            XCTAssertEqual(messages.filter { $0.hasPrefix("S-") },
                           ["S-bx/mc/bx", "S-m/mc/m", "S-bx/mc/m", "S-bx/gt/m"])
        }
    }

    func testNormalFontCancelsBothPendingSeriesBeforeASecondSelection() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \begin{document}
        \fontseries{bx}\normalfont\selectfont\typeout{P-\f@series/\k@series}
        \fontseries{bx}\normalfont\fontsize{9}{11}\selectfont\typeout{P-\f@series/\k@series}
        \end{document}
        """#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertEqual(try run(source, profile: profile).filter { $0.hasPrefix("P-") }, ["P-m/m", "P-m/m"])
        }
    }

    func testJapaneseSeriesHaveMergedByTheTimeTheSelectorRecalculatesLineSpread() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \begin{document}
        \let\saved@size\set@fontsize
        \def\set@fontsize#1#2#3{\typeout{P-\f@series/\k@series}\saved@size{#1}{#2}{#3}}
        \def\baselinestretch{1.2}\fontseries{bx}\selectfont
        \let\set@fontsize\saved@size\def\baselinestretch{}
        \end{document}
        """#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertEqual(try run(source, profile: profile).filter { $0.hasPrefix("P-") }, ["P-bx/bx"])
        }
    }

    func testJapaneseSeriesSelectThePhysicalHorizontalAndVerticalFontsTogether() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \def\report{\typeout{P-\fontname\jfont/\fontname\tfont}}
        \begin{document}
        {\fontseries{bx}\selectfont\report\romanseries{m}\selectfont\report}
        \report\end{document}
        """#
        let messages = try run(source).filter { $0.hasPrefix("P-") }
        let gothic = "P-upjisg-h at 9.6222pt/upjisg-v at 9.6222pt"
        XCTAssertEqual(messages, [gothic, gothic, "P-upjisr-h at 9.6222pt/upjisr-v at 9.6222pt"])
        XCTAssertEqual(try run(source, profile: .pTeX).filter { $0.hasPrefix("P-") },
                       ["P-goth10/tgoth10", "P-goth10/tgoth10", "P-min10/tmin10"])
    }

    func testPhysicalCountersHaveDistinctJapaneseFormatSlotsBeforeTheClass() throws {
        let input = #"""
        \makeatletter
        \def\slots{\typeout{SLOTS:\meaning\@secpenalty/\meaning\c@secnumdepth/\meaning\c@tocdepth/%
        \meaning\c@footnote/\meaning\c@mpfootnote/\meaning\ReadonlyShipoutCounter/\meaning\c@totalpages}}
        \slots\makeatother\documentclass{probe}\makeatletter\slots
        \c@footnote=7 \c@mpfootnote=8 \c@secnumdepth=9 \c@tocdepth=10 \@multicnt=11
        \typeout{SLOTS:\the\c@footnote/\the\c@mpfootnote/\the\c@secnumdepth/\the\c@tocdepth/%
        \the\ReadonlyShipoutCounter/\thetotalpages}
        \begin{document}A\end{document}
        """#
        let slots = #"SLOTS:\count164/\count165/\count166/\count168/\count169/\count172/\count173"#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let messages = try run(input, profile: profile)
            XCTAssertEqual(messages.filter { $0.hasPrefix("SLOTS:") }, [slots, slots, "SLOTS:7/8/9/10/0/0"])
        }
    }

    func testJapaneseFloatPlacementUsesItsOwnFormatRegisters() throws {
        let input = #"""
        \documentclass{probe}\makeatletter
        \typeout{SLOTS:\meaning\@dbltopnum/\meaning\@currtype/\meaning\@fpstype/\meaning\c@topnumber}
        \begin{document}A\end{document}
        """#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let messages = try run(input, profile: profile)
            XCTAssertEqual(messages.filter { $0.hasPrefix("SLOTS:") },
                           [#"SLOTS:\count176/\count179/\count180/\count181"#])
        }
    }

    func testFormatComparisonUsesTheRequestedFormatDate() throws {
        let body = #"""
        \NeedsTeXFormat{pLaTeX2e}[2023/02/14]
        \NeedsTeXFormat{pLaTeX2e}[2024/01/01]
        \NeedsTeXFormat{LaTeX2e}[2024/11/01]
        \@ifl@t@r\pfmtversion{2023/02/14}{\typeout{p-format OK}}{\typeout{wrong date}}
        """#
        let input = #"\documentclass{probe}\begin{document}A\end{document}"#
        XCTAssertEqual(try run(input, class: body), [
            "Requested pLaTeX2e 2024/01/01 exceeds the Baren profile reference date 2023-02-14u04", "p-format OK"
        ])
        XCTAssertThrowsError(try run(input, class: body, profile: .standard))
    }

    func testClassReplacesTheMinchoScaleAndMeasuresTheCharacterFromTheJISIndex() throws {
        let body = #"""
        \NeedsTeXFormat{pLaTeX2e}
        \typeout{pre=\fontname\jfont}
        \DeclareFontShape{JY2}{mc}{m}{n}{<-> s * [0.924690] upjisr-h}{}
        \selectfont
        \setbox0=\hbox{\char\jis"3441}
        \Cwd=\wd0 \Cht=\ht0 \Cdp=\dp0
        \typeout{font=\fontname\jfont/\fontname\tfont}
        \typeout{box=\number\Cwd/\number\Cht/\number\Cdp}
        """#
        XCTAssertEqual(try run(#"\documentclass{probe}\begin{document}A\end{document}"#, class: body), [
            "pre=upjisr-h at 9.6222pt","font=upjisr-h at 9.24683pt/upjisr-v at 9.6222pt","box=606000/533280/72719"
        ])
    }

    func testKanjiEncodingRequestsBecomeCurrentOnSelectionAndRestoreWithTheGroup() throws {
        let body = #"""
        \def\report#1{\typeout{#1=\k@encoding/\ck@encoding/\cy@encoding/\ct@encoding}}
        \report{initial}
        {\kanjiencoding{JT2}\report{requested}\selectfont\report{selected}}
        \report{restored}
        {\fontencoding{JT2}\selectfont\typeout{japan=\k@encoding/latin=\f@encoding}}
        """#
        XCTAssertEqual(try run(#"\documentclass{probe}\begin{document}A\end{document}"#, class: body), [
            "initial=JY2/JY2/JY2/JT2", "requested=JT2/JY2/JY2/JT2", "selected=JT2/JT2/JY2/JT2",
            "restored=JY2/JY2/JY2/JT2", "japan=JT2/latin=OT1"
        ])
    }

    func testFixedJapaneseFontsUseTheDeclaredSizeRuleInEachDirection() throws {
        let body = #"""
        \DeclareFontShape{JY2}{mc}{m}{n}{<5><7>s*[0.8]upjisr-h<10>s*[0.91]upjisr-h<->s*[0.96]upjisr-h}{}
        {\DeclareFixedFont{\Jsmall}{JY2}{mc}{m}{n}{7}}
        \DeclareFixedFont{\Jvert}{JT2}{gt}{m}{n}{9}
        \typeout{fixed=\fontname\Jsmall/\fontname\Jvert}
        {\fontsize{8.25}{10}\selectfont\typeout{fallback=\fontname\jfont}
         \Jsmall\typeout{selected=\fontname\jfont/\f@size}}
        """#
        XCTAssertEqual(try run(#"\documentclass{probe}\begin{document}A\end{document}"#, class: body), [
            "fixed=upjisr-h at 5.60002pt/upjisg-v at 8.65997pt", "fallback=upjisr-h at 7.92004pt",
            "selected=upjisr-h at 5.60002pt/8.25"
        ])
    }

    func testNoMathFontGuardIssuesAWarningOnlyInMath() throws {
        let source = #"\documentclass{probe}\makeatletter\begin{document}\@nomath\tiny A$\@nomath\tiny x$B\end{document}"#
        let messages = try run(source)
        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue(messages[0].contains(#"Command \tiny invalid in math mode"#), messages[0])
    }

    func testJapaneseDirectionTestsNestInsideSkippedBranches() throws {
        let source = #"""
        \iffalse\ifydir bad\else bad\fi\ifmdir bad\else bad\fi\fi
        \typeout{\ifydir y\else t\fi/\iftdir t\else y\fi}
        \end
        """#
        XCTAssertEqual(try run(source), ["y/y"])
        XCTAssertEqual(try run(#"\typeout{\ifdefined\ifydir yes\else no\fi}\end"#, profile: .standard), ["no"])
    }

    func testClockAssignmentsAndHourMinuteRegistersStayIndependentOfClassPenalties() throws {
        let source = #"""
        \documentclass{probe}
        \time=812 \year=2025 \month=12 \day=2
        \hour=\time \divide\hour by60
        \minute=\time \advance\minute-\numexpr\hour*60\relax
        {\time=0 \year=2000 \global\advance\day by1 }
        \makeatletter\@lowpenalty=51 \@medpenalty=151
        \typeout{\the\year/\the\month/\the\day/\the\hour/\the\minute/\the\time}
        \begin{document}A\end{document}
        """#
        XCTAssertEqual(try run(source), ["2025/12/3/13/32/812"])
    }

    func testRepeatableHooksKeepClassThenDocumentOrder() throws {
        // LaTeX stores code for an undeclared hook but does not run it yet.
        let body = #"\NewHook{probe}\AddToHook{probe}[first]{\typeout{first}}"#
        let source = #"""
        \documentclass{probe}
        \AddToHook{probe}{\typeout{top}}
        \AddToHook{probe}[second]{\typeout{second}}
        \UseHook{probe}\UseHook{probe}
        \begin{document}A\end{document}
        """#
        XCTAssertEqual(try run(source, class: body), ["first","second","top","first","second","top"])
    }

    func testClassFontSubstitutionSwitchesPhysicalJapaneseOutlinesAndRestoresOnGroupExit() throws {
        let source = #"""
        \documentclass{probe}
        \typeout{\fontname\jfont}
        {\bfseries\typeout{\fontname\jfont/\fontname\tfont}}
        \typeout{\fontname\jfont}
        {\gtfamily\typeout{\fontname\jfont}
         \mcfamily\typeout{\fontname\jfont}}
        \begin{document}A\end{document}
        """#
        XCTAssertEqual(try run(source), [
            "upjisr-h at 9.6222pt","upjisg-h at 9.6222pt/upjisg-v at 9.6222pt",
            "upjisr-h at 9.6222pt","upjisg-h at 9.6222pt","upjisr-h at 9.6222pt"
        ])
    }

    func testCyclicJapaneseShapeSubstitutionProducesADiagnostic() {
        let body = #"\DeclareFontShape{JY2}{mc}{m}{n}{<->ssub*mc/m/n}{}\selectfont"#
        XCTAssertThrowsError(try run(#"\documentclass{probe}\begin{document}A\end{document}"#, class: body)) {
            XCTAssertTrue(String(describing: $0).contains("Cyclic Japanese font substitution"))
        }
    }
}
