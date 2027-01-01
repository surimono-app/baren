#if !os(WASI)
import Foundation
import XCTest
@testable import BarenCore

final class NativeArticleTests: XCTestCase {
    private let pt: Int64 = 65_536
    private let paths = [Array("Serif".utf8): "/fonts/serif.ttf", Array("Sans".utf8): "/fonts/sans.ttf"]

    private func article(_ body: String, preamble: String = "") -> Data {
        Data(#"""
        \documentclass[10pt,a5paper]{article}
        \usepackage{fontspec}
        \setmainfont[Renderer=OpenType,Script=Latin]{Serif}
        \pagestyle{empty}
        \XeTeXgenerateactualtext=1
        \XeTeXinputnormalization=0
        \setlength{\oddsidemargin}{0pt}
        \setlength{\topmargin}{0pt}
        \setlength{\headheight}{0pt}
        \setlength{\headsep}{0pt}
        \#(preamble)
        \begin{document}
        \#(body)
        \end{document}
        """#.utf8)
    }

    // A single glyph per word makes every placement observable without
    // depending on host fonts, HarfBuzz, ICU or a Python interpreter.
    private func metrics(_ request: NativeArticleRequest) -> [NativeArticleMetrics] {
        request.words.map { word in
            let size = request.fonts[word.font].sizeSP
            return .init(widthSP: Int64(word.text.unicodeScalars.count) * size / 2,
                         heightSP: size * 7 / 10, depthSP: size / 5, spaceSP: 3 * pt,
                         glyphs: [.init(id: 1, xSP: 10, ySP: -7)])
        }
    }

    private func read(_ body: String, preamble: String = "") throws -> XDVInspection {
        let result = try NativeArticle.typeset(source: article(body, preamble: preamble), paths: paths,
                                               measure: metrics)
        return try XDVInspection.inspect(result.data)
    }

    func testExplicitPagesKeepBackgroundOffsetsCountersAndTopSkip() throws {
        let records = try read(#"\noindent One\newpage\fontsize{20}{24}\selectfont\noindent Two"#,
                               preamble: #"""
        \setlength{\hoffset}{2pt}
        \setlength{\voffset}{-1pt}
        \AddToHook{shipout/background}{\put(0,0){\special{papersize=148mm,210mm}}}
        """#)
        XCTAssertEqual(records.pages.count, 2)
        XCTAssertEqual(records.maximumWidthSP, 278 * pt)
        XCTAssertEqual(records.maximumHeightSP, 375 * pt)
        for (i, page) in records.pages.enumerated() {
            XCTAssertEqual(page.counters, [Int64(i + 1)] + Array(repeating: 0, count: 9))
            XCTAssertEqual(page.order?.map(\.rawValue), ["special", "special", "run"])
            let background = try XCTUnwrap(page.specials.last)
            XCTAssertEqual(background.payload, Data("papersize=148mm,210mm".utf8))
            XCTAssertEqual(background.xSP, 2 * pt - 4_736_286)
            XCTAssertEqual(background.ySP, -pt - 4_736_286)
            let run = try XCTUnwrap(page.runs.first)
            XCTAssertEqual(run.xSP, 2 * pt)
            XCTAssertEqual(run.ySP, (i == 0 ? 9 : 13) * pt)
            XCTAssertEqual(run.glyphs.first?.xSP, run.xSP + 10)
            XCTAssertEqual(run.glyphs.first?.ySP, run.ySP - 7)
        }
    }

    func testScopedFamiliesPreserveDistinctFontRolesAndActualText() throws {
        let records = try read(#"""
        \noindent A {\Hebrew\beginR ש 12 ם\endR} {\Arabic\beginR ب 34 ت\endR}
        {\XeTeXgenerateactualtext=0\relax Q} Z
        """#, preamble: #"""
        \TeXXeTstate=1
        \newfontfamily\Hebrew[Script=Hebrew]{Sans}
        \newfontfamily\Arabic[Script=Arabic]{Sans}
        """#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.map(\.actualText), ["A", "ם", "12", "ש", "ت", "34", "ب", nil, "Z"])
        XCTAssertEqual(records.fonts.count, 3)
        XCTAssertEqual(runs.map(\.fontID), [0, 1, 1, 1, 2, 2, 2, 0, 0])
    }

    func testEquivalentSpellingsKeepDistinctUnicodeSequencesAndMetrics() throws {
        let records = try read("\\noindent caf\u{e9} cafe\u{301}")
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.compactMap { $0.actualText?.utf8.count }, [5, 6])
        XCTAssertEqual(runs.map(\.widthSP), [20 * pt, 25 * pt])
    }

    func testTeXPunctuationAndOpenTypeLigaturesAreIndependent() throws {
        var captured: [NativeArticleRequest] = []
        let data = article(#"\noindent -- {\Alt --} ---"#, preamble: #"""
        \newfontfamily\Alt[Script=Latin,Ligatures=NoCommon]{Sans}
        """#)
        let output = try NativeArticle.typeset(source: data, paths: paths) { request in
            captured.append(request)
            return self.metrics(request)
        }
        let result = try XDVInspection.inspect(output.data)
        XCTAssertEqual(result.pages.first?.runs.compactMap(\.actualText), ["–", "--", "—"])
        XCTAssertEqual(captured.count, 1)
        XCTAssertEqual(captured.first?.fonts.map(\.features), [[], ["liga=0"]])
    }

    func testExpandedKernelPunctuationRemainsInTheCharacterRun() throws {
        let doc = try read(#"\noindent A-\empty-B A-\empty--B A\lq\lq B\rq\rq C"#)
        let text = try XCTUnwrap(doc.pages.first).runs.compactMap(\.actualText)
        XCTAssertEqual(text, ["A–B", "A—B", "A“B”C"])
    }

    func testFormatMacrosReachedThroughCsnameJoinAdjacentPunctuation() throws {
        let doc = try read(#"""
        \noindent A-\csname @empty\endcsname-B A-\csname @firstoftwo\endcsname{-}{}B
        A-\csname @secondoftwo\endcsname{}{-}B A-\csname @gobble\endcsname{,}-B
        A-\csname @firstofone\endcsname{--}B
        A`\csname @empty\endcsname`B'\csname @firstoftwo\endcsname{'}{!}C
        """#)
        let text = try XCTUnwrap(doc.pages.first).runs.compactMap(\.actualText)
        XCTAssertEqual(text, ["A–B", "A–B", "A–B", "A–B", "A—B", "A“B”C"])
    }

    func testPunctuationStopsAtGroupsButTextStillShapesTogether() throws {
        let doc = try read(#"""
        \noindent --- -{-}- {-}{-}{-} {\Q}{\Q} of{f}ice
        \par\noindent !`` ?``` !‘ << >> ,, " -\emptyword- -\relax-
        """#, preamble: #"\def\emptyword{}\def\Q{`}"#)
        let text = try XCTUnwrap(doc.pages.first).runs.compactMap(\.actualText)
        XCTAssertEqual(text, ["—", "---", "---", "‘‘", "office",
                              "¡‘", "¿“", "!‘", "«", "»", "„", "”", "–", "--"])
    }

    func testParagraphGlueIndentAndExplicitSpaceAreNotCollapsed() throws {
        let records = try read(#"Ab.\space\space C\par\noindent D"#, preamble: #"\setlength{\parskip}{3pt}"#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.map(\.xSP), [15 * pt, 38 * pt, 0])
        XCTAssertEqual(runs.map(\.ySP), [10 * pt, 10 * pt, 25 * pt])
    }

    func testLeadingGlueDependsOnHorizontalModeAndCanShrink() throws {
        let records = try read(#"""
        \noindent\space A\par
        \noindent\ B\par
        \noindent\space\space C\par
        \noindent\space\unskip D\par
        \space E\par
        \ F\par
        \noindent\begin{minipage}[t]{70pt}\space G\end{minipage}\par
        \noindent\begin{minipage}[t]{70pt}\noindent\space H\end{minipage}\par
        """#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.map(\.xSP), [3, 3, 6, 0, 15, 18, 0, 3].map { $0 * pt })
        let tight = try read(#"\noindent\space a bb\par"#, preamble: #"\setlength{\textwidth}{19pt}"#)
        XCTAssertEqual(tight.pages.first?.runs.map(\.xSP), [2 * pt, 9 * pt])
    }

    func testAnEmptyParagraphSeparatesVerticalSkips() throws {
        let records = try read(#"""
        A\par\addvspace{10pt}\noindent\par\addvspace{8pt}\noindent A\par
        \noindent\space\par\noindent B\par
        \noindent\space\space\par\noindent C
        """#, preamble: #"\setlength{\parskip}{4pt}"#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.map(\.ySP), [10, 48, 68, 100].map { $0 * pt })
    }

    func testTrailingSpacesCanLeaveALineWithNoPrintedGlyphs() throws {
        let records = try read(#"""
        \noindent\space one word\space\space\par
        \noindent A\par\ \par\noindent B
        """#, preamble: #"\setlength{\textwidth}{40pt}"#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.compactMap(\.actualText), ["one", "word", "A", "B"])
        XCTAssertEqual(runs.map(\.ySP), [10, 10, 34, 58].map { $0 * pt })
        XCTAssertEqual(runs.first?.xSP, pt * 5 / 2)
    }

    func testLiteralHyphenCanBreakAtAFontChangeButStyleAloneCannot() throws {
        let records = try read(#"""
        \noindent A well-{\fontsize{12}{14}\selectfont tested}\par
        \noindent X{\fontsize{12}{14}\selectfont Y}
        """#, preamble: #"\setlength{\textwidth}{33pt}"#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.compactMap(\.actualText), ["A", "well-", "tested", "X", "Y"])
        XCTAssertEqual(runs.map(\.xSP), [0, 8, 0, 0, 5].map { $0 * pt })
        XCTAssertEqual(runs.map(\.ySP), [10, 10, 22, 34, 34].map { $0 * pt })
    }

    func testBeginDocumentSelectsTheNormalFaceAndSize() throws {
        let input = try NativeArticleInput.read(article(#"A\par\selectfont B"#, preamble: #"""
        \fontspec[Ligatures=NoCommon]{Sans}\fontsize{16}{20}\selectfont
        \fontsize{17}{21}
        """#))
        XCTAssertEqual(input.paragraphs.map(\.baseline), [12 * pt, 12 * pt])
        let fonts = input.paragraphs.flatMap(\.items).map(\.font)
        XCTAssertEqual(fonts.map(\.sizeSP), [10 * pt, 10 * pt])
        XCTAssertEqual(fonts.map(\.face.family), ["Serif", "Serif"])
        XCTAssertTrue(fonts.allSatisfy { $0.face.mapPunctuation })
    }

    func testLengthsAndMessagesFollowLocalBaselineSelection() throws {
        let data = article(#"""
        \typeout{\the\baselineskip}A\par
        {\fontsize{15}{18}\selectfont\typeout{\the\baselineskip}%
        \addvspace{.5\baselineskip}\noindent B\par
        \fontsize{12}{\baselineskip}\selectfont C\par
        \normalsize\typeout{\the\baselineskip}D\par}%
        \addvspace{\baselineskip}E\par
        """#, preamble: #"\setlength{\baselineskip}{17pt}\typeout{\the\baselineskip}"#)
        let input = try NativeArticleInput.read(data)
        XCTAssertEqual(input.messages, ["17.0pt", "12.0pt", "18.0pt", "12.0pt"])
        XCTAssertEqual(input.paragraphs.map(\.baseline), [12 * pt, 18 * pt, 18 * pt, 12 * pt, 12 * pt])
        XCTAssertEqual(input.paragraphs.map(\.topSpacing), [0, 9 * pt, 0, 0, 12 * pt])
    }

    func testClosingAGroupRestoresTheBaselineRegister() throws {
        let doc = try read(#"""
        A\par{\fontsize{15}{18}\selectfont\addvspace{\baselineskip}B\par}%
        \addvspace{\baselineskip}C\par
        """#)
        XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [10 * pt, 46 * pt, 70 * pt])
    }

    func testPaperRegistersAndPreambleWidthsMatchTheArticleClass() throws {
        let source = article(#"\typeout{\the\linewidth}X"#, preamble: #"""
        \typeout{\the\paperwidth,\the\paperheight}
        \setlength{\textwidth}{.25\paperwidth}\typeout{\the\linewidth}
        """#)
        let input = try NativeArticleInput.read(source)
        XCTAssertEqual(input.sheet["textwidth"], 6_899_315)
        XCTAssertEqual(input.paragraphs.first?.width, 6_899_315)
        XCTAssertEqual(input.messages.prefix(2), ["421.10078pt,597.50787pt", "276.0pt"])
        let assigned = try NativeArticleInput.read(article("X", preamble: #"""
        \setlength{\paperwidth}{140mm}\setlength{\paperheight}{195mm}
        \setlength{\textwidth}{.5\paperwidth}\setlength{\textheight}{\paperheight}
        """#))
        XCTAssertEqual(assigned.sheet["textheight"], texDimension("195mm"))
        XCTAssertEqual(assigned.sheet["textwidth"], assigned.sheet["paperwidth"] / 2)
    }

    func testUnknownRegistersCannotSupplyArticleDimensions() throws {
        for length in [#"\vsize"#, #"\dimen0"#, #".5\leftmargin"#, #"\tolerance pt"#] {
            XCTAssertThrowsError(try NativeArticleInput.read(article("Text", preamble:
                #"\setlength{\textwidth}{\#(length)}"#)), length)
        }
    }

    func testDirectionMarkerAfterNativeWordPreventsAutomaticHyphenation() throws {
        for (ending, expected) in [(#"\beginR\endR"#, ["A", "mathematics"]),
                                   ("", ["A", "mathe-", "matics"])] {
            let doc = try read(#"\noindent\begin{minipage}[t]{38pt}A mathematics\#(ending)\end{minipage}"#,
                               preamble: #"\TeXXeTstate=1"#)
            let runs = try XCTUnwrap(doc.pages.first?.runs)
            XCTAssertEqual(runs.count, expected.count)
            XCTAssertEqual(runs.compactMap(\.actualText), expected)
        }
    }

    func testArticleAndMinipageWidthsAreScoped() throws {
        let input = try NativeArticleInput.read(article(#"""
        \newcommand\tracewidth{\typeout{\the\textwidth,\the\columnwidth,\the\linewidth,\the\hsize,\the\parindent}}
        \tracewidth
        \noindent\begin{minipage}[t]{.5\linewidth}\tracewidth A\end{minipage}\par
        \tracewidth
        {\fontsize{+20}{+24}\selectfont\def\wide{8.25em}%
        \noindent\begin{minipage}[t]{\wide}\tracewidth B\end{minipage}\par}
        \tracewidth C
        """#, preamble: #"\setlength{\textwidth}{130pt}"#))
        let outer = "130.0pt,130.0pt,130.0pt,130.0pt,15.0pt"
        XCTAssertEqual(input.messages, [outer, "65.0pt,65.0pt,65.0pt,65.0pt,0.0pt",
                                        outer, "165.0pt,165.0pt,165.0pt,165.0pt,0.0pt", outer])
        XCTAssertEqual(input.paragraphs.map(\.width), [65 * pt, 165 * pt, 130 * pt])
        XCTAssertEqual(input.paragraphs.map(\.baseline), [12 * pt, 24 * pt, 12 * pt])
        for width in ["2ex", "1empt", "0em", "-1em", "9999999999999999999999em", #"\dimexpr8em\relax"#] {
            let source = article(#"\begin{minipage}[t]{\#(width)}A\end{minipage}\par"#)
            XCTAssertThrowsError(try NativeArticleInput.read(source), width)
        }
    }

    func testArticleUsesLocalActiveDefinitionsAndAnImplicitRelax() throws {
        let result = try read(#"\noindent {\def~{X}A~B}{\def~{Y}C~D}E\csname unknown\endcsname F"#)
        let runs = try XCTUnwrap(result.pages.first?.runs)
        XCTAssertEqual(runs.compactMap(\.actualText).joined(), "AXBCYDEF")
    }

    func testTheArticleClassUsesItsPaperOptionOrder() throws {
        let data = article(#"\fontsize{10}{0pt}\selectfont A"#,
                           preamble: #"\setlength{\parindent}{-4pt}\setlength{\parskip}{-2pt}"#)
        let source = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "a5paper", with: "a5paper,a4paper,oneside,onecolumn")
        let input = try NativeArticleInput.read(Data(source.utf8))
        XCTAssertEqual(input.sheet["textwidth"], 276 * pt)
        XCTAssertEqual(input.sheet["parskip"], -2 * pt)
        XCTAssertEqual(input.paragraphs.first?.indent, -4 * pt)
        XCTAssertEqual(input.paragraphs.first?.baseline, 0)
    }

    func testHookTrailingSpaceAndBracesInArticleMessages() throws {
        let input = article(#"\typeout{Coordinates {1,2}}X"#, preamble: #"""
        \AddToHook{shipout/background}{
            \put(0,0){
                \special{papersize=148mm,210mm}
            }
        }
        """#)
        let result = try NativeArticle.typeset(source: input, paths: paths, measure: metrics)
        XCTAssertEqual(result.messages, ["Coordinates {1,2}"])
        let extra = article("A", preamble: #"\AddToHook{shipout/background}{\put(0,0){\special{papersize=10pt,10pt}}X}"#)
        XCTAssertThrowsError(try NativeArticleInput.read(extra))
    }

    func testTypewriterWordsHaveFixedSpacesAndNoHyphenCharacter() throws {
        let records = try read(#"""
        \noindent End. Next\par
        \noindent\ttfamily End. Next\par
        \noindent\begin{minipage}[t]{23pt}aaa-bbb-ccc\end{minipage}\par
        \noindent\begin{minipage}[t]{34pt}A mathematics\end{minipage}\par
        \noindent\begin{minipage}[t]{23pt}aaa—bbb–ccc\end{minipage}\par
        """#, preamble: #"\setmonofont{Sans}"#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.prefix(4).map(\.xSP), [0, 24 * pt, 0, 23 * pt])
        XCTAssertEqual(runs.dropFirst(4).map(\.actualText),
                       ["aaa-bbb-ccc", "A", "mathematics", "aaa—", "bbb–", "ccc"])
        XCTAssertEqual(Set(runs.suffix(3).map(\.ySP)).count, 3)
    }

    func testHyphenationSkipsNonlettersAtTheFrontAndKeepsTheirSpelling() throws {
        for prefix in ["”", "¿", "3", "»", "¡", "9."] {
            let word = prefix + "mathematics"
            let page = try read(#"\noindent\begin{minipage}[t]{43pt}A \#(word) and\end{minipage}"#)
            let runs = try XCTUnwrap(page.pages.first?.runs)
            let start = try XCTUnwrap(runs.dropFirst().first?.actualText)
            XCTAssertTrue(start.hasPrefix(prefix + "math"), start)
            XCTAssertTrue(start.hasSuffix("-"), start)
            let joined = runs.dropFirst().dropLast().compactMap(\.actualText).joined()
            XCTAssertEqual(joined.replacingOccurrences(of: "-", with: ""), word)
        }
    }

    func testFinalDashPreventsPatternMatchingWithAndWithoutFollowingGlue() throws {
        for mark in ["-", "–", "—"] {
            for tail in ["", " and"] {
                let word = "mathematics" + mark
                let doc = try read(#"\noindent\begin{minipage}[t]{43pt}A \#(word)\#(tail)\end{minipage}"#)
                XCTAssertEqual(doc.pages.first?.runs.dropFirst().first?.actualText, word)
            }
        }
    }

    func testDirectionMarkerStartsAnIndentedParagraph() throws {
        let doc = try read(#"""
        {\Hebrew\beginR\space ש\endR}Z\par
        {\Hebrew\beginR\noindent ש\endR}\par
        \noindent{\Hebrew\beginR\space ש\endR}Z
        """#, preamble: #"""
        \TeXXeTstate=1
        \newfontfamily\Hebrew[Script=Hebrew]{Sans}
        """#)
        let runs = try XCTUnwrap(doc.pages.first?.runs)
        XCTAssertEqual(runs.map(\.actualText), ["ש", "Z", "ש", "ש", "Z"])
        XCTAssertEqual(runs.map(\.xSP), [15 * pt, 23 * pt, 15 * pt, 0, 8 * pt])
    }

    func testUnskipStopsAtEitherDirectionMarker() throws {
        let doc = try read(#"""
        \noindent{\Hebrew\beginR ש \endR}\unskip Z\par
        \noindent A {\Hebrew\beginR\unskip ש\endR}\par
        \noindent A {\Hebrew\beginR\space\unskip\unskip ש\endR}\par
        \noindent A \beginR\endR\unskip Z
        """#, preamble: #"""
        \TeXXeTstate=1
        \newfontfamily\Hebrew[Script=Hebrew]{Sans}
        """#)
        let runs = try XCTUnwrap(doc.pages.first?.runs)
        XCTAssertEqual(runs.map(\.actualText), ["ש", "Z", "A", "ש", "A", "ש", "A", "Z"])
        XCTAssertEqual(runs.map(\.xSP), [3 * pt, 8 * pt, 0, 8 * pt, 0, 8 * pt, 0, 8 * pt])
    }

    func testEvenAnEmptyDirectionPairSeparatesRunsAndOccupiesALine() throws {
        let doc = try read(#"""
        \noindent f\beginR\endR i\par
        \noindent\beginR\endR\par
        \noindent Z
        """#, preamble: #"\TeXXeTstate=1"#)
        let runs = try XCTUnwrap(doc.pages.first?.runs)
        XCTAssertEqual(runs.map(\.actualText), ["f", "i", "Z"])
        XCTAssertEqual(runs.map(\.ySP), [10 * pt, 10 * pt, 34 * pt])
    }

    func testDirectFontCommandIgnoresSpacesAfterEitherArgumentForm() throws {
        for spec in [#"\fontspec{Sans}"#, #"\fontspec[Script=Latin]{Sans}"#, #"\fontspec{Sans}[Script=Latin]"#] {
            for (suffix, x) in [(" B", 5), (#"\space B"#, 5), (#"\ B"#, 8), ("{} B", 8)] {
                let doc = try read(#"\noindent A"# + spec + suffix)
                XCTAssertEqual(doc.pages.first?.runs.last?.xSP, Int64(x) * pt, spec + suffix)
            }
        }
    }

    func testTerminalDashesLeaveTheLastLineWhenOverfull() throws {
        for mark in ["-", "–", "—"] {
            let doc = try read(#"\noindent aaaaaaaa\#(mark)\par\noindent B"#,
                               preamble: #"\setlength{\textwidth}{20pt}"#)
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [10 * pt, 34 * pt])
        }
        let bare = try read(#"\noindent aaaaaaaa\par\noindent B"#, preamble: #"\setlength{\textwidth}{20pt}"#)
        XCTAssertEqual(bare.pages.first?.runs.last?.ySP, 22 * pt)
    }

    func testFinalHyphenCanDiscourageASecondHyphenatedLine() throws {
        // The overfull first line ends with a flagged break. Another
        // at ccc- costs an extra 10,000 demerits.
        let doc = try read(#"""
        \noindent\begin{minipage}[t]{50pt}aaaaaaaaaaa- 11111 ccc-ddddd\end{minipage}
        """#)
        XCTAssertEqual(doc.pages.first?.runs.map(\.actualText), ["aaaaaaaaaaa-", "11111", "ccc-ddddd"])
        XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [10 * pt, 22 * pt, 34 * pt])
    }

    func testZeroWidthIndentBoxCanBeTheEntireFirstLine() throws {
        let indented = try read(#"\noindent\begin{minipage}[t]{25pt}\ 12345\end{minipage}"#)
        let flush = try read(#"\noindent\begin{minipage}[t]{25pt}\noindent\ 12345\end{minipage}"#)
        XCTAssertEqual(indented.pages.first?.runs.first?.xSP, 0)
        XCTAssertEqual(indented.pages.first?.runs.first?.ySP, 22 * pt)
        XCTAssertEqual(flush.pages.first?.runs.first?.ySP, 10 * pt)
    }

    func testFontOptionsDoNotSelectOtherHyphenationPatterns() throws {
        for options in ["Script=Cyrillic", "Script=Latin,Language=Polish"] {
            let doc = try read(#"\noindent\begin{minipage}[t]{38pt}\Alt A mathematics\end{minipage}"#,
                               preamble: #"\newfontfamily\Alt[\#(options)]{Sans}"#)
            let words = try XCTUnwrap(doc.pages.first).runs.compactMap(\.actualText)
            XCTAssertEqual(words, ["A", "mathe-", "matics"], options)
        }
    }

    func testEndRAfterSpaceCanKeepThatSpaceOnTheLine() throws {
        let doc = try read(#"""
        \noindent\begin{minipage}[t]{24pt}a a {\Hebrew\beginR ש \endR} bbbb\end{minipage}
        """#, preamble: #"""
        \TeXXeTstate=1
        \newfontfamily\Hebrew[Script=Hebrew]{Sans}
        """#)
        let runs = try XCTUnwrap(doc.pages.first?.runs)
        XCTAssertEqual(runs.map(\.actualText), ["a", "a", "ש", "bbbb"])
        XCTAssertEqual(runs.map(\.ySP), [10 * pt, 10 * pt, 10 * pt, 22 * pt])
        XCTAssertEqual(runs.map(\.xSP), [0, 8 * pt, 19 * pt, 0])
    }

    func testPageLimitCountsDepthBelowTheFivePointAllowance() throws {
        // The second baseline is at 50pt and its depth is 8pt.
        let body = #"A\par\fontsize{40}{40}\selectfont g"#
        let page = try read(body, preamble: #"\setlength{\textheight}{53pt}"#)
        XCTAssertEqual(page.pages.first?.runs.last?.ySP, 50 * pt)
        XCTAssertThrowsError(try read(body, preamble: #"\setlength{\textheight}{52.99998pt}"#))
        XCTAssertThrowsError(try read(body, preamble: #"\setlength{\textheight}{50pt}"#))
    }

    func testPageLimitTreatsTheWholeMinipageAsOneBox() throws {
        // A box at 10pt with depth 26pt contributes 31pt to the page.
        let body = #"\noindent\begin{minipage}[t]{7pt}A B C\end{minipage}\par"#
        let page = try read(body, preamble: #"\setlength{\textheight}{31pt}"#)
        XCTAssertEqual(page.pages.first?.runs.map(\.ySP), [10 * pt, 22 * pt, 34 * pt])
        XCTAssertThrowsError(try read(body, preamble: #"\setlength{\textheight}{30.99998pt}"#))
        let more = try read(body + " D")
        XCTAssertEqual(more.pages.first?.runs.last?.ySP, 44 * pt)
    }

    private func measuredArticle(_ body: String, space: Int64, widths: [String: Int64]) throws -> [XDVInspection.Run] {
        // Only horizontal measurements affect these probes. Keep a
        // single synthetic glyph per run and the usual test heights.
        let result = try NativeArticle.typeset(source: article(body), paths: paths) { request in
            try zip(request.words, metrics(request)).map { word, m in
                let width = try XCTUnwrap(widths[word.text] ?? (word.text == " " ? space : nil), word.text)
                return .init(widthSP: width, heightSP: m.heightSP, depthSP: m.depthSP,
                             spaceSP: space, glyphs: m.glyphs)
            }
        }
        let doc = try XDVInspection.inspect(result.data)
        return try XCTUnwrap(doc.pages.first?.runs)
    }

    func testBreaksUseSeparateWidthsButThePrinterRestoresKerning() throws {
        // XeLaTeX, DejaVu Serif at 10pt. AA- and VA separately add
        // up to 2,070,080sp. The kerned word is only 2,022,400sp.
        let runs = try measuredArticle(#"""
        \noindent\begin{minipage}[t]{2038784sp}AA-VA go\end{minipage}\par
        \noindent AA-VA go
        """#, space: 208320, widths: ["AA-VA": 2022400, "AA-": 1168000, "VA": 902080, "go": 814080])
        XCTAssertEqual(runs.map(\.actualText), ["AA-", "VA", "go", "AA-VA", "go"])
        XCTAssertEqual(runs.map(\.ySP), [10 * pt, 22 * pt, 34 * pt, 44 * pt, 44 * pt])
        XCTAssertEqual(runs.last?.xSP, 2022400 + 208320)
    }

    func testAutomaticBreakCandidatesSplitALigatureForTheSecondPass() throws {
        // XeLaTeX, CMU Serif at 10pt. The first pass fails on
        // hyphenation. Separating suf, fi and cient adds 17,695sp,
        // more than the remaining 16,384sp of shrink on line one.
        let runs = try measuredArticle(#"""
        \noindent\begin{minipage}[t]{3020554sp}a sufficient hyphenation\end{minipage}
        """#, space: 218235, widths: [
            "a": 327680, "sufficient": 2531000, "hyphenation": 3527803, "-": 218235,
            "suf": 821821, "fi": 363725, "cient": 1363149, "suf-": 1040056,
            "suffi-": 1386086, "fi-": 581960, "ficient": 1726874,
            "hy": 690749, "phen": 1382154, "ation": 1454899, "hy-": 908984,
            "phen-": 1600389, "hyphen-": 2291139, "phenation": 2837054
        ])
        XCTAssertEqual(runs.map(\.actualText), ["a", "suf-", "ficient", "hyphen-", "ation"])
        XCTAssertEqual(runs.map(\.ySP), [10 * pt, 10 * pt, 22 * pt, 34 * pt, 46 * pt])
    }

    func testUnmappedAdjacentHyphensEachOfferABreak() throws {
        let page = try read(#"""
        \noindent\begin{minipage}[t]{20pt}\Bare aaa--bbb\end{minipage}\par
        \noindent\Bare aaa--bbb
        """#, preamble: #"\newfontfamily\Bare[Script=Latin]{Serif}"#)
        let runs = try XCTUnwrap(page.pages.first?.runs)
        XCTAssertEqual(runs.map(\.actualText), ["aaa-", "-bbb", "aaa--bbb"])
        XCTAssertEqual(runs.map(\.ySP), [10 * pt, 22 * pt, 32 * pt])
    }

    func testSecondPassDoesNotReturnToPretoleranceWithSplitWidths() throws {
        // At 97.6pt the first pass fails (badness 103). Repeating
        // pretolerance with the new 0.2pt of width from the individual
        // fragments would spuriously accept the break after mathematics.
        let whole: [String: Int64] = [
            "a": 5, "-": 3, "zz": 10, "mathematics": 50, "math": 20, "e": 5, "mat": 15,
            "math-": 23, "mathe-": 28, "mathemat-": 43, "e-": 8, "emat-": 23, "mat-": 18,
            "hyphenation": 40, "hy": 5, "phen": 15, "ation": 20, "hy-": 8, "hyphen-": 23,
            "phen-": 18, "phenation": 35
        ]
        var widths = whole.mapValues { $0 * pt }
        for (text, size) in ["ics": 10, "matics": 25, "ematics": Int64(30)] {
            widths[text] = size * pt + 13_107
        }
        let lines = try measuredArticle(#"""
        \noindent\begin{minipage}[t]{97.6pt}a a a a a mathematics hyphenation zz\end{minipage}
        """#, space: 3 * pt, widths: widths)
        XCTAssertEqual(lines.suffix(3).map(\.actualText), ["hy-", "phenation", "zz"])
        XCTAssertEqual(lines.suffix(3).map(\.ySP), [10 * pt, 22 * pt, 22 * pt])
    }

    func testTrailingGlueCanForceTheHyphenatedPass() throws {
        let doc = try read(#"\noindent\begin{minipage}[t]{63.5pt}A mathematics\space\space\end{minipage}\par"#)
        XCTAssertEqual(doc.pages.first?.runs.map(\.actualText), ["A", "mathemat-", "ics"])
    }

    func testLaterPassMeasuresPunctuationEvenWithoutAPatternBreak() throws {
        // XeLaTeX, DejaVu Serif at 10pt. In a later pass, separating
        // the comma costs 87,040sp. Separating the quote costs 84,480sp.
        // The boundary in each case is the full amount of space shrink.
        let widths: [String: Int64] = [
            "a": 390720, "story,": 1799040, "story": 1677760, ",": 208320,
            "‘Away": 1889600, "‘": 208320, "Away": 1765760, "-": 221440,
            "educational": 3877120, "ed": 807360, "u": 422080, "ca": 757760,
            "tional": 1889920, "ed-": 1028800, "edu-": 1450880, "educa-": 2208640,
            "u-": 643520, "uca-": 1401280, "ucational": 3069760, "ca-": 979200, "cational": 2647680
        ]
        for (word, boundary) in [("story,", 2415680), ("‘Away", 2503680)] {
            for width in [boundary - 1, boundary] {
                let runs = try measuredArticle(#"""
                \noindent\begin{minipage}[t]{\#(width)sp}a \#(word) educational\end{minipage}
                """#, space: 208320, widths: widths)
                XCTAssertEqual(runs.prefix(2).map(\.actualText), ["a", word])
                XCTAssertEqual(runs.prefix(2).map(\.ySP), [10 * pt, (width == boundary ? 10 : 22) * pt])
            }
        }
    }

    func testLongWordStillTriesPatternsOnTheFirst63Units() throws {
        let word = "mathematics" + String(repeating: "x", count: 60)
        let input = article(#"\noindent A \#(word)"#, preamble: #"\setlength{\textwidth}{33pt}"#)
        var words: [String] = []
        _ = try NativeArticle.typeset(source: input, paths: paths) { request in
            words += request.words.map(\.text)
            return metrics(request)
        }
        XCTAssertTrue(words.contains("math-"))
        XCTAssertTrue(words.contains(String(word.dropFirst(4))))
    }

    func testDashesAllowBreaksInsideAndBetweenStyleRuns() throws {
        let doc = try read(#"""
        \noindent\begin{minipage}[t]{23pt}aaa---bbb--ccc\end{minipage}\par
        \noindent\begin{minipage}[t]{23pt}aaa—{\Alt bbb–}ccc\end{minipage}
        """#, preamble: #"\newfontfamily\Alt{Sans}"#)
        let runs = try XCTUnwrap(doc.pages.first?.runs)
        XCTAssertEqual(runs.map(\.actualText), ["aaa—", "bbb–", "ccc", "aaa—", "bbb–", "ccc"])
        XCTAssertEqual(Set(runs.map(\.ySP)).count, 6)
    }

    func testHyphenationUsesCompleteLetterSequencesAndUTF8Boundaries() throws {
        let input = article(#"\noindent A éducation text."#, preamble: #"\setlength{\textwidth}{32pt}"#)
        var words: [String] = []
        _ = try NativeArticle.typeset(source: input, paths: paths) { request in
            words += request.words.map(\.text)
            return metrics(request)
        }
        XCTAssertTrue(words.contains("éducation"))
        XCTAssertTrue(words.contains { $0.hasPrefix("é") && $0.hasSuffix("-") })
        XCTAssertFalse(words.contains { $0.contains("\u{fffd}") })
    }

    func testHyphenationAndInitialWordsShareTheStringLimit() throws {
        let input = try NativeArticleInput.read(article(#"\noindent A mathematics"#,
                                                       preamble: #"\setlength{\textwidth}{33pt}"#))
        let source = try XCTUnwrap(input.paragraphs.first)
        let font = try XCTUnwrap(source.items.first?.font)
        let shaper = NativeArticleShaper(paths: paths)
        for i in 0..<8189 { _ = try shaper.register(font, "word\(i)") }
        var paragraph = try NativeArticleParagraph(source, shaper: shaper)
        try shaper.measurePending(metrics)
        _ = try shaper.register(font, "mathematics")
        XCTAssertThrowsError(try paragraph.prepare()) { error in
            XCTAssertTrue(String(describing: error).contains("shaping limit"), String(describing: error))
        }
    }

    func testXDVRecordLimitIncludesGlyphsRunsAndAllPagesSpecials() throws {
        // Two page specials, three runs, two repeated 50,000-glyph runs
        // and one last run fill the writer's 150,000-record allowance.
        func render(_ last: Int) throws -> NativeArticle.Output {
            let source = article(#"\noindent A A\newpage\noindent B"#)
            return try NativeArticle.typeset(source: source, paths: paths) { request in
                request.words.map { word in
                    let count = word.text == "A" ? 50_000 : (word.text == "B" ? last : 1)
                    return .init(widthSP: pt, heightSP: pt, depthSP: 0, spaceSP: pt,
                                 glyphs: Array(repeating: .init(id: 1, xSP: 0, ySP: 0), count: count))
                }
            }
        }
        let result = try render(49_995)
        XCTAssertEqual(result.glyphs, 149_995)
        XCTAssertEqual(try XDVInspection.inspect(result.data).pages.count, 2)
        XCTAssertThrowsError(try render(49_996)) { error in
            XCTAssertTrue(String(describing: error).contains("150,000 XDV records"), String(describing: error))
        }
    }

    func testTheSecondMeasurementUsesOnlyTheRemainingGlyphAllowance() throws {
        let input = article(#"\noindent A mathematics\par"#, preamble: #"\setlength{\textwidth}{33pt}"#)
        var batches = 0, used = 0
        _ = try NativeArticle.typeset(source: input, paths: paths) { request in
            XCTAssertEqual(request.remainingGlyphs, 262_144 - used)
            batches += 1
            let batch = metrics(request)
            used += batch.reduce(0) { $0 + $1.glyphs.count }
            return batch
        }
        XCTAssertEqual(batches, 2)
    }

    func testMacroSelectedStyleAndBoxCloseInTheirOwnScope() throws {
        let input = article(#"""
        \begin{panel}{51pt}{Tall}abcd efgh ij\end{panel}
        \par\addvspace{3pt}\noindent X
        """#, preamble: #"""
        \newcommand\TallStyle{\fontsize{12}{16}\selectfont}
        \newenvironment{panel}[2]{\par\noindent\begin{minipage}[t]{#1}%
          \csname #2Style\endcsname\noindent\ignorespaces}%
          {\par\typeout{WIDTH=\number\hsize}\end{minipage}\par}
        """#)
        let result = try NativeArticle.typeset(source: input, paths: paths, measure: metrics)
        XCTAssertEqual(result.messages, ["WIDTH=3342336"])
        let records = try XDVInspection.inspect(result.data)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.map(\.ySP), [10 * pt, 10 * pt, 26 * pt, 37 * pt + 12 * pt / 5])
        XCTAssertEqual(runs.map(\.widthSP), [24 * pt, 24 * pt, 12 * pt, 5 * pt])
    }

    func testMinipageUsesSloppyBreaksAndOuterFontForEmergencyStretch() throws {
        let body = #"""
        \noindent\begin{minipage}[t]{55pt}Field notes at dawn\end{minipage}\par
        {\fontsize{16}{20}\selectfont\noindent\begin{minipage}[t]{100pt}%
        \normalsize Note\end{minipage}\par}
        After
        """#
        let input = try NativeArticleInput.read(article(body))
        XCTAssertEqual(input.paragraphs.map(\.emergencyStretch), [30 * pt, 48 * pt, 0])
        let records = try read(body)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.prefix(4).map(\.ySP), [10 * pt, 10 * pt, 22 * pt, 22 * pt])
        XCTAssertEqual(runs[1].xSP, 30 * pt)
    }

    func testControlSpaceAndExpandableSpaceDifferAfterPunctuation() throws {
        let records = try read(#"""
        \noindent End. Next\par
        \noindent End.\ Next\par
        \noindent End.\ \space Next\par
        \noindent End\ignorespaces\Gap Next
        """#, preamble: #"\newcommand\Gap{\space}"#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.map(\.xSP), [0, 24 * pt, 0, 23 * pt, 0, 27 * pt, 0])
        XCTAssertEqual(runs.last?.actualText, "EndNext")
    }

    func testPendingSizesApplyOnSelectionAndStayLocal() throws {
        let records = try read(#"""
        \noindent {\fontsize{16}{20}A} {\fontsize{16}{20}\sffamily B}
        {\fontsize{16}{20}\noteFace C} {\fontsize{16}{20}\fontspec{Sans} D}
        {\fontsize{16}{20}\normalfont E} F
        """#, preamble: #"""
        \setsansfont{Sans}
        \newfontfamily\noteFace{Sans}
        """#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.map(\.widthSP), [5, 8, 8, 8, 8, 5].map { $0 * pt })
    }

    func testEmptyAndBoxedParagraphsUseTheOuterSpacingAtPar() throws {
        let records = try read(#"""
        H\par\noindent\par H\par
        \noindent\begin{minipage}[t]{50pt}H\par\end{minipage}\fontsize{10}{29}\selectfont\par
        \normalsize\noindent H
        """#, preamble: #"\setlength{\parskip}{4pt}"#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.map(\.xSP), [15 * pt, 15 * pt, 0, 0])
        XCTAssertEqual(runs.map(\.ySP), [10 * pt, 30 * pt, 63 * pt, 79 * pt])
    }

    func testDeclaredFamiliesAndNativeCommandsFollowDefinitions() throws {
        let records = try read(#"""
        {\def\noindent{X }\noindent A}\par
        \noindent {\def\myface{Y }\myface B} {\myface C}\par
        \renewcommand\myface[1][D]{#1}
        \noindent\myface{} \myface[E]
        """#, preamble: #"\newfontfamily\myface{Sans}"#)
        let runs = try XCTUnwrap(records.pages.first?.runs)
        XCTAssertEqual(runs.compactMap(\.actualText), ["X", "A", "Y", "B", "C", "D", "E"])
        XCTAssertEqual(runs.first?.xSP, 15 * pt)
        XCTAssertEqual(runs[2].xSP, 0)
        XCTAssertNotEqual(runs[3].fontID, runs[4].fontID)
        XCTAssertEqual(runs[3].fontID, runs[5].fontID)
    }

    func testExpansionBudgetAlsoAppliesToScanners() {
        for body in [#"\def\again{\again}\again"#, #"\def\again{\again}\typeout{\again}A"#] {
            XCTAssertThrowsError(try NativeArticleInput.read(article(body))) { error in
                XCTAssertTrue(String(describing: error).contains("limit"), String(describing: error))
            }
        }
    }

    func testInvalidInputsDoNotReachMeasurement() throws {
        for input in [
            article("A", preamble: #"\usepackage{tikz}"#),
            article("A", preamble: #"\setmainfont{Undeclared}"#),
            article("A", preamble: #"\setsansfont[Shape=Italic]{Sans}"#),
            article(#"\begin{minipage}[t]{30pt}A\end{minipage}B"#),
            article("A", preamble: #"\newfontfamily\myface{Sans}\newcommand\myface{}"#),
            article("A", preamble: #"\newcommand\setsansfont[1]{}"#),
            article(#"\beginR A"#), article(#"\endR"#), article(#"\end{panel}"#),
            article(#"\begin{minipage}[t]{100pt}A\par B\end{minipage}"#),
            article(#"\input{other.tex}"#), article(#"\special{outside-profile}"#),
            article(#"\unknown{unavailable}"#), article(#"\fontsize{0}{10}\selectfont B"#),
            article("A", preamble: #"\setlength{\textheight}{0pt}"#),
            article(String(repeating: "a", count: 65_536)),
            Data(repeating: 65, count: 262_145)
        ] {
            XCTAssertThrowsError(try NativeArticle.typeset(source: input, paths: paths) { _ in
                XCTFail("Invalid input reached measurement")
                return []
            })
        }
    }

    func testOutOfRangeMeasurementsIncompleteBatchesAndOversizedPagesFail() {
        XCTAssertThrowsError(try NativeArticle.typeset(source: article("A"), paths: paths) { _ in [] })
        for id in [Int64(-1), 0, 65_536] {
            XCTAssertThrowsError(try NativeArticle.typeset(source: article("A"), paths: paths) { _ in
                [.init(widthSP: 4, heightSP: 4, depthSP: 0, spaceSP: 1, glyphs: [.init(id: id, xSP: 0, ySP: 0)])]
            })
        }
        let body = article(#"A\par B"#, preamble: #"\setlength{\textheight}{15pt}"#)
        XCTAssertThrowsError(try NativeArticle.typeset(source: body, paths: paths, measure: metrics))
    }
}
#endif
