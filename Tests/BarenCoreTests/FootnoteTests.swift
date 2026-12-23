import XCTest
@testable import BarenCore

final class FootnoteTests: XCTestCase {
    func testClassReceivesOriginalMarkAndFootnoteBody() throws {
        let document = #"""
        \documentclass{probe}\begin{document}
        A\footnote{one}\footnotemark[7]\footnotetext[7]{seven}\footnotemark
        \typeout{COUNT=\arabic{footnote}}
        \end{document}
        """#
        let cls = #"""
        \ProvidesClass{probe}
        \def\@makefnmark{\typeout{MARK=\@thefnmark}}
        \long\def\@footnotetext#1{\typeout{BODY=\@thefnmark/#1}}
        """#
        let pages = try Baren.compile(entry: "main.tex", files: ["main.tex": document, "probe.cls": cls])
        let records = pages.messages.filter { $0.contains("=") }
        XCTAssertEqual(records, ["MARK=1", "BODY=1/one", "MARK=7", "BODY=7/seven", "MARK=2", "COUNT=2"])
    }

    private func compileInsertions(_ body: String, engineProfile: BarenEngineProfile = .standard) throws -> CompilationOutput {
        let source = "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source,
            "probe.cls": #"""
            \ProvidesClass{probe}
            \def\note#1{\insert\footins{\hbox{#1}}}
            \def\footnoterule{\kern-2pt\hrule width20pt height1pt\kern1pt}
            """#
        ], fontProfile: .computerModern, engineProfile: engineProfile)
    }

    func testFootnoteRuleExpansionsPublishTheirSavedMatch() throws {
        let output = try compileInsertions(#"""
        \edef\tmp{\pdfmatch{b}{ab}}
        \def\footnoterule{\ifnum\pdfmatch{F}{abcF}=1 \kern-2pt\hrule width20pt height1pt\kern1pt\fi}
        A\note{hello}\newpage\typeout{RULE=\pdflastmatch0}B
        """#)
        XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("RULE=") }, ["RULE=3->F"])
    }

    func testInlineAndVerticalInsertionKeepTheBodyAndShipWithTheirCall() throws {
        let output = try compileInsertions(#"""
        A\note{X}B\par\note{Y}\newpage C\note{Z}D
        """#)
        let pages = output.document.pages
        XCTAssertEqual(pages.count, 2)
        guard pages.count == 2 else { return }
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "footnote" }.map(\.text).joined() }, ["XY", "Z"])
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "body" }.map(\.text).joined() }, ["AB", "CD"])
        XCTAssertEqual(pages.map { $0.rules.map(\.widthSP) }, [[20 * 65_536], [20 * 65_536]])
        XCTAssertEqual(pages[0].runs.first { $0.text == "A" }?.ySP, pages[0].runs.first { $0.text == "B" }?.ySP)
    }

    func testTopSkipCanBreakAfterLeadingInsertionsBeforeFirstLine() throws {
        let output = try compileInsertions(#"""
        \pagestyle{empty}\textheight=50pt\parindent=0pt
        \topskip=10pt\skip\footins=9pt plus2pt minus4pt\onecolumn
        \note{X}\note{Y}\write16{TOP:\thepage}\noindent\rule{0pt}{35pt}A\par B
        """#)
        XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("TOP:") }, ["TOP:1"])
        let pages = output.document.pages
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "body" }.map(\.text).joined() }, ["", "AB"])
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "footnote" }.map(\.text).joined() }, ["XY", ""])
        XCTAssertEqual(pages.map { $0.rules.map(\.widthSP) }, [[20 * 65_536], []])
    }

    func testTopSkipBreakLeavesStandaloneNoteInLeftColumn() throws {
        let output = try compileInsertions(#"""
        \pagestyle{empty}\textheight=50pt\parindent=0pt
        \topskip=10pt\skip\footins=9pt plus2pt minus4pt\twocolumn
        \note{X}\noindent\rule{0pt}{42pt}A
        """#)
        let pages = output.document.pages
        XCTAssertEqual(pages.count, 1)
        let note = try XCTUnwrap(pages.first?.runs.first { $0.text == "X" })
        let body = try XCTUnwrap(pages.first?.runs.first { $0.text == "A" })
        XCTAssertLessThan(note.xSP, body.xSP)
        XCTAssertEqual(pages.first?.rules.first?.xSP, note.xSP)
    }

    func testCarriedVerticalNoteKeepsItsPositionAfterTheCarriedLine() throws {
        let output = try compileInsertions(#"""
        \pagestyle{empty}\textheight=60pt\parindent=0pt\onecolumn
        \baselineskip=12pt\topskip=10pt\parskip=0pt plus1pt\skip\footins=9pt
        \noindent E\par\noindent\rule{0pt}{32pt}A\par
        \insert\footins{\hbox{\vrule height8pt depth0pt width0pt X}}\penalty10000
        \noindent C\par D
        """#)
        let pages = output.document.pages
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "body" }.map(\.text).joined() }, ["E", "AC", "D"])
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "footnote" }.map(\.text).joined() }, ["", "X", ""])
    }

    func testTopSkipAfterLeadingMarksAndNotesCanLoseToALaterBreak() throws {
        let output = try compileInsertions(#"""
        \pagestyle{empty}\textheight=50pt\parindent=0pt\onecolumn
        \topskip=10pt\skip\footins=9pt plus2pt minus4pt
        \write16{BEFORE:\thepage}\mark{Title}\note{X}\noindent A
        """#)
        XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("BEFORE:") }, ["BEFORE:1"])
        XCTAssertEqual(output.document.pages.map { $0.runs.map(\.text).joined() }, ["AX"])
    }

    func testDiscardedTopSpacingDoesNotSeparateLeadingFootnotes() throws {
        let output = try compileInsertions(#"""
        \pagestyle{empty}\textheight=56pt\parindent=0pt\onecolumn
        \topskip=10pt\skip\footins=9pt plus2pt minus4pt
        \note{X}\vskip5pt\penalty-100\write16{MID:\thepage}\note{Y}
        \noindent\rule{0pt}{40pt}A
        """#)
        XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("MID:") }, ["MID:1"])
        XCTAssertEqual(output.document.pages.map { $0.runs.map(\.text).joined() }, ["XY", "A"])
    }

    func testIndivisibleFootnoteStaysWithItsOverfullCarriedLine() throws {
        let output = try compileInsertions(#"""
        \pagestyle{empty}\textheight=30pt\onecolumn
        \noindent E\par\noindent\rule{0pt}{80pt}A\note{X}B\par\noindent C
        """#)
        let pages = output.document.pages
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "body" }.map(\.text).joined() }, ["E", "AB", "C"])
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "footnote" }.map(\.text).joined() }, ["", "X", ""])
    }

    func testEarlierBreakMovesMultilineFootnoteWithItsLine() throws {
        for columns in [#"\onecolumn"#, #"\twocolumn"#] {
            let output = try compileInsertions(#"""
            \pagestyle{empty}\textheight=59pt\parindent=0pt
            \baselineskip=12pt\topskip=10pt\parskip=0pt plus1pt
            \skip\footins=9pt plus2pt minus4pt\#(columns)
            A\par B\par C\par D\par
            g\insert\footins{\hbox{X}\write16{CARRIED:\thepage}\hbox{Y}}\par F\par G
            """#)
            let pages = output.document.pages
            let paired = columns == #"\twocolumn"#
            XCTAssertEqual(pages.count, paired ? 1 : 2)
            let runs = pages.flatMap(\.runs)
            XCTAssertEqual(runs.filter { $0.role == "body" }.map(\.text).joined(), "ABCDgFG")
            XCTAssertEqual(runs.filter { $0.role == "footnote" }.map(\.text).joined(), "XY")
            let d = try XCTUnwrap(runs.first { $0.text == "D" })
            let g = try XCTUnwrap(runs.first { $0.text == "g" })
            let x = try XCTUnwrap(runs.first { $0.text == "X" })
            XCTAssertEqual(x.xSP, g.xSP)
            XCTAssertGreaterThan(x.ySP, g.ySP)
            if paired { XCTAssertGreaterThan(g.xSP, d.xSP) }
            else { XCTAssertTrue(pages[0].runs.allSatisfy { $0.role != "footnote" }) }
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("CARRIED:") },
                           [paired ? "CARRIED:1" : "CARRIED:2"])
        }
    }

    func testSplitDepthLimitDoesNotClipTheUnboxedFootnoteDepth() throws {
        func positions(_ depth: Int) throws -> [Int64] {
            let output = try compileInsertions(#"""
            \pagestyle{empty}\textheight=59pt\parindent=0pt
            \baselineskip=12pt\topskip=10pt\parskip=0pt plus1pt
            \skip\footins=9pt plus2pt minus4pt\twocolumn
            A\par B\par C\par D\par
            g\insert\footins{\splitmaxdepth=\#(depth)pt\hbox{p}\hbox{q}}\par F\par G
            """#)
            let notes = output.document.pages.flatMap(\.runs).filter { $0.role == "footnote" }
            XCTAssertEqual(notes.map(\.text), ["p", "q"])
            return notes.map(\.ySP)
        }
        XCTAssertEqual(try positions(0), try positions(4))
    }

    func testUnboxedFootnoteGlueSharesTheColumnRoundingAccumulator() throws {
        // Relative to g in the right column, observed with pLaTeX and
        // upLaTeX. The flexible skip in the note and the skips above it
        // must share a ratio. The last line G moves to the next page.
        let output = try compileInsertions(#"""
        \pagestyle{empty}\textheight=59pt\parindent=0pt
        \baselineskip=12pt\topskip=10pt\parskip=0pt plus1pt
        \skip\footins=9pt plus2pt minus4pt\twocolumn
        A\par B\par C\par D\par
        g\insert\footins{\hbox{X}\vskip3pt plus1pt minus1pt\hbox{Y}}\par F\par G
        """#)
        let pages = output.document.pages
        XCTAssertEqual(pages.count, 2)
        let runs = try XCTUnwrap(pages.first).runs
        let g = try XCTUnwrap(runs.first { $0.text == "g" })
        XCTAssertEqual(runs.filter { ["F", "X", "Y"].contains($0.text) }.map { $0.ySP - g.ySP },
                       [887467, 2127189, 3211264])
        XCTAssertEqual(pages.last?.runs.map(\.text).joined(), "G")
    }

    func testUnboxedInsertionsShareOneRatioAcrossNotes() throws {
        // Two separate insertions. Each note begins at the cumulative
        // adjustment left by its predecessor. A and X are in column one.
        let output = try compileInsertions(#"""
        \pagestyle{empty}\textheight=102pt\parindent=0pt
        \baselineskip=12pt\topskip=10pt\parskip=0pt plus1pt
        \skip\footins=9pt plus2pt minus4pt\twocolumn
        A\par B\insert\footins{\hbox{X}\vskip2pt plus2pt minus1pt\hbox{Y}}\par
        C\insert\footins{\hbox{U}\vskip5pt plus3pt minus1pt\hbox{V}}\par D\par E\par F
        """#)
        let runs = try XCTUnwrap(output.document.pages.first).runs
        XCTAssertEqual(runs.map(\.text).joined(), "ABCDXYUVEF")
        let start = try XCTUnwrap(runs.first).ySP
        XCTAssertEqual(runs.filter { ["X", "Y", "U", "V"].contains($0.text) }.map { $0.ySP - start },
                       [3473408, 4421496, 4869324, 6029312])
    }

    func testInfiniteShrinkInFootnotesIsDiagnosedDuringStockOutput() throws {
        // Even when the entire note fits, the LaTeX kernel \vsplit
        // used to extract marks fails here with -halt-on-error.
        for mode in [#"\onecolumn"#, #"\twocolumn"#] {
            XCTAssertThrowsError(try compileInsertions(#"""
            \pagestyle{empty}\textheight=150pt\parindent=0pt
            \baselineskip=12pt\topskip=10pt\parskip=0pt plus1pt
            \skip\footins=9pt plus2pt minus4pt\#(mode)
            A\insert\footins{\hbox{X}\vskip6pt minus1fil\hbox{Y}}\par C\par D
            """#)) {
                XCTAssertTrue(String(describing: $0).contains("Infinite shrink in an unboxed insertion"), "\($0)")
            }
        }
    }

    func testJapaneseFootnotesFollowBottomFloatsAndBottomFill() throws {
        let cls = #"""
        \ProvidesClass{probe}
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \def\footnoterule{\kern-2pt\hrule width20pt height1pt\kern1pt}
        """#
        let src = #"""
        \documentclass{probe}\pagestyle{empty}
        \textwidth=345pt\textheight=120pt\onecolumn\parindent=0pt\baselineskip=12pt\topskip=10pt\parskip=0pt plus1pt
        \skip\footins=9pt plus2pt minus4pt\raggedbottom
        \begin{document}
        A\par
        \begin{figure}[b]\noindent P\write16{ORDER:P}\par\end{figure}
        C\insert\footins{\hbox{X}\write16{ORDER:X}\hbox{Y}}\par F\par G
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pTeX, .upTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": src, "probe.cls": cls],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.pages.count, 1)
            let runs = try XCTUnwrap(doc.pages.first).runs
            XCTAssertEqual(runs.map(\.text).joined(), profile.isJapanese ? "ACFGPXY" : "ACFGXYP")
            let p = try XCTUnwrap(runs.first { $0.text == "P" })
            let x = try XCTUnwrap(runs.first { $0.text == "X" })
            XCTAssertEqual(p.ySP < x.ySP, profile.isJapanese)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("ORDER:") },
                           profile.isJapanese ? ["ORDER:P", "ORDER:X"] : ["ORDER:X", "ORDER:P"])
        }
    }

    func testActualSplitIsNotReplacedByMovingTheWholeNote() throws {
        for height in [70, 80] {
            XCTAssertThrowsError(try compileInsertions(#"""
            \pagestyle{empty}\textheight=\#(height)pt\parindent=0pt
            \baselineskip=12pt\topskip=10pt\parskip=0pt plus1pt
            \skip\footins=9pt plus2pt minus4pt\twocolumn
            A\par B\par C\par D\par g\insert\footins{\hbox{X}\hbox{Y}}\par F\par G
            """#)) { error in
                XCTAssertTrue(String(describing: error).contains("splitting or deferral"), String(describing: error))
            }
        }
    }

    func testOverfullCarriedLineCannotHideASplitOrAnotherInsertion() throws {
        for note in [#"\insert\footins{\hbox{X}\vskip4pt}"#, #"\insert\footins{\hbox{X}\hbox{Y}}"#,
                     #"\note{X}\note{Y}"#, #"\dimen\footins=1pt\note{X}"#] {
            XCTAssertThrowsError(try compileInsertions(#"""
            \pagestyle{empty}\textheight=30pt\onecolumn
            \noindent E\par\noindent\rule{0pt}{80pt}A\#(note)B\par\noindent C
            """#), note) {
                XCTAssertTrue(String(describing: $0).contains("splitting or deferral"), String(describing: $0))
            }
        }
    }

    func testEndOfInsertionPenaltyAffectsOnlyFiniteNonForcedBreaks() throws {
        // The tall line and its note still fit on the first page once the
        // later glue is allowed to shrink. At -100 the ordinary candidate
        // wins even against the subsequent forced break. With 0 it loses.
        for (penalty, expected) in [(-100, ["EABX", "D", "F"]), (0, ["EABDX", "F"])] {
            let output = try compileInsertions(#"""
            \pagestyle{empty}\textheight=30pt\onecolumn
            \noindent E\par\noindent\rule{0pt}{80pt}A\note{X}B\par
            \nobreak\vskip0pt minus200pt\penalty\#(penalty)\relax
            \noindent D\par\penalty-10000\noindent F
            """#)
            XCTAssertEqual(output.document.pages.map { $0.runs.map(\.text).joined() }, expected)
        }
    }

    func testZeroHeightNoteDoesNotEarnAnEndOfInsertionPenalty() throws {
        let output = try compileInsertions(#"""
        \pagestyle{empty}\textheight=30pt\onecolumn
        \noindent E\par\noindent\rule{0pt}{80pt}A\note{}B\par
        \nobreak\vskip0pt minus200pt\penalty-100\relax
        \noindent D\par\penalty-10000\noindent F
        """#)
        XCTAssertEqual(output.document.pages.map { $0.runs.map(\.text).joined() }, ["EABD", "F"])
    }

    func testSplitInsertionRejectsSpecialOutputPenalty() throws {
        XCTAssertThrowsError(try compileInsertions(#"""
        \pagestyle{empty}\textheight=30pt\onecolumn
        \noindent E\par\noindent\rule{0pt}{80pt}A\note{X}B\par
        \nobreak\vskip0pt minus200pt\penalty-15000\relax\noindent D
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("Special output penalty after a split insertion"),
                          String(describing: $0))
        }
    }

    func testFixedSeparatorGlueRetainsPositionAndVerticalTailAtShipout() throws {
        let base = try compileInsertions(#"""
        \def\footnoterule{\kern-2pt\hrule width20pt height1pt\kern1pt}
        A\note{X}
        """#).document
        let glued = try compileInsertions(#"""
        \let\spaceBeforeRule\vskip\skip0=0pt
        \def\footnoterule{\spaceBeforeRule-1pt\vskip\lastskip
          \kern0pt\relax\vskip\skip0 \ifnum\lastnodetype=11 \hrule width20pt height1pt\relax\else BAD\fi
          \ifdim\lastskip=0pt \kern1pt\relax\else BAD\fi
          \ifdim\lastkern=1pt \vskip0pt\else BAD\fi}
        A\note{X}
        """#).document
        func rectangles(_ doc: PageDocument) -> [[Int64]] {
            doc.pages.flatMap(\.rules).map { [$0.xSP, $0.ySP, $0.widthSP, $0.heightSP] }
        }
        XCTAssertEqual(rectangles(glued), rectangles(base))
        XCTAssertEqual(glued.pages.flatMap(\.runs).map(\.ySP), base.pages.flatMap(\.runs).map(\.ySP))
        let extra = try compileInsertions(#"""
        \def\footnoterule{\kern-2pt\hrule width20pt height1pt\kern1pt\vskip1.5pt}
        A\note{X}
        """#).document
        let first = try XCTUnwrap(base.pages.first?.rules.first)
        let raised = try XCTUnwrap(extra.pages.first?.rules.first)
        XCTAssertEqual(raised.ySP, first.ySP - 98_304)
    }

    func testInsertionSkipIsVisibleUntilTheColorDriverOrTheNextNode() throws {
        let body = #"""
        \skip\footins=3pt
        \def\footnoterule{\ifdim\lastskip=3pt \hrule width11pt height1pt\relax
            \else\ifnum\lastnodetype=9 \hrule width8pt height1pt\relax\else BAD\fi\fi
            \kern5pt\relax\vskip2pt \ifdim\lastkern=5pt \hrule width9pt height1pt\relax\else BAD\fi}
        A\note{X}
        """#
        let driver = #"""
        \makeatletter
        \def\default@color{gray 0}
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \makeatother
        """#
        for (prefix, first) in [("", Int64(11)), (driver, Int64(8))] {
            for profile in [BarenEngineProfile.dvi, .standard] {
                let result = try compileInsertions(prefix + "\n" + body, engineProfile: profile)
                XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.widthSP), [first * 65_536, 9 * 65_536])
                XCTAssertTrue(result.document.pages.flatMap(\.rules).allSatisfy { $0.fillRGB == nil })
                XCTAssertTrue(result.document.pages.flatMap(\.runs).allSatisfy { $0.fillRGB == nil })
            }
        }
        for profile in [BarenEngineProfile.standard, .dvi] {
            let red = #"\makeatletter\def\default@color{rgb 1 0 0}\makeatother "#
            let output = try compileInsertions(driver + red + body, engineProfile: profile)
            XCTAssertEqual(output.document.pages.flatMap(\.rules).map(\.fillRGB), [0xff0000, 0xff0000])
            for rule in ["", #"\def\footnoterule{}"#] {
                let source = driver + red + rule + #"\special{color push rgb 0 0 1}A\note{X}\newpage B\special{color pop}"#
                let notes = try compileInsertions(source, engineProfile: profile).document.pages
                let runs = notes.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text), ["A", "X", "B"])
                XCTAssertEqual(runs.map(\.fillRGB), [255, 0xff0000, 255])
                let reset = source.replacingOccurrences(of: red, with: "")
                let black = try compileInsertions(reset, engineProfile: profile).document.pages
                XCTAssertEqual(black.flatMap(\.runs).map(\.fillRGB), [255, 0, 255])
                XCTAssertEqual(black.flatMap(\.rules).map(\.fillRGB), rule.isEmpty ? [0] : [])
            }
        }
        let hooked = #"""
        \makeatletter
        \def\XC@default@color{D}\let\XC@bcolor\relax\let\XC@ecolor\relax
        \def\XC@mcolor{\typeout{HOOK}}
        \def\XC@display{\XC@bcolor\XC@mcolor\set@color\XC@ecolor\ignorespaces}
        \protected\def\normalcolor{\let\current@color\default@color
          \let\XC@current@color\XC@default@color\XC@display}
        \makeatother
        """#
        XCTAssertThrowsError(try compileInsertions(driver + "\n" + hooked + "\n" + body, engineProfile: .standard)) {
            XCTAssertTrue(String(describing: $0).contains("implicit column color"), "\($0)")
        }
    }

    func testRulelessFootnoteResetKeepsImplicitPaintOrder() throws {
        let driver = #"""
        \makeatletter
        \def\default@color{gray 0}
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \makeatother
        \def\footnoterule{}
        """#
        for profile in [BarenEngineProfile.standard, .dvi] {
            let body = #"B\note{X}"#
            let plain = try compileInsertions(driver + body, engineProfile: profile).document.pages
            XCTAssertEqual(plain.flatMap(\.runs).map(\.text), ["B", "X"])
            XCTAssertNil(try XCTUnwrap(plain.first).paintOrder)
            let carried = #"\special{color push rgb 0 0 1}A\newpage "# + body + #"\newpage C\special{color pop}"#
            let pages = try compileInsertions(driver + carried, engineProfile: profile).document.pages
            XCTAssertEqual(pages.count, 3)
            XCTAssertEqual(pages.flatMap(\.runs).map(\.fillRGB), [255, 255, 0, 255])
            XCTAssertNil(try XCTUnwrap(pages.dropFirst().first).paintOrder)
            XCTAssertNotNil(pages.first?.paintOrder)
            XCTAssertNotNil(pages.last?.paintOrder)
        }
    }

    func testModifiedFootnoteColorCannotLookLikeAnAbsentDriver() throws {
        let driver = #"""
        \makeatletter
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \chardef\main@pdfcolorstack=0\def\@pdfcolorstack{\main@pdfcolorstack}
        \def\set@color{\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color}
        \def\reset@color{\pdfcolorstack\@pdfcolorstack pop\relax}
        \def\default@color{0 g 0 G}
        """#
        let body = #"""
        \def\footnoterule{\ifnum\lastnodetype=9 \hrule width8pt height1pt\relax\else\hrule width1pt\relax\fi}
        \makeatother A\note{X}
        """#
        let output = try compileInsertions(driver + body, engineProfile: .pdfTeX)
        XCTAssertEqual(output.document.pages.flatMap(\.rules).map(\.widthSP), [8 * 65_536])
        let source = #"\documentclass{probe}\begin{document}"# + driver + #"""
        \def\default@color{1 0 0 rg 1 0 0 RG}
        \makeatother\pdfcolorstack0 push{0 0 1 rg 0 0 1 RG}A\note{X}
        \newpage B\pdfcolorstack0 pop\end{document}
        """#
        let files = ["main.tex": source, "probe.cls": #"\def\note#1{\insert\footins{\hbox{#1}}}\def\footnoterule{\hrule width8pt}"#]
        let job = EngineJob(project: try ProjectInputs(files: files), fontProfile: .computerModern,
                            engineProfile: .pdfTeX, outputProduct: .events)
        var result = try job.run("main.tex")
        let pages = try XCTUnwrap(job.renderedDocument?.pages)
        XCTAssertEqual(pages.flatMap(\.runs).map(\.fillRGB), [255, 0xff0000, 255])
        XCTAssertEqual(pages.flatMap(\.rules).map(\.fillRGB), [0xff0000])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var layout = try ParagraphLayout.start(profile: .computerModern)
        XCTAssertEqual(try encoder.encode(pages), try encoder.encode(layout.build(result).pages))
        result.events.removeLast()
        var edited = try ParagraphLayout.start(profile: .computerModern)
        XCTAssertThrowsError(try edited.build(result)) {
            XCTAssertTrue(String(describing: $0).contains("editing"), "\($0)")
        }
        for change in [#"\def\set@color{\typeout{HOOK}\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color}"#,
                       #"\def\reset@color{}"#, #"\def\default@color{unknown}"#, #"\def\normalcolor{EDIT}"#] {
            XCTAssertThrowsError(try compileInsertions(driver + change + body, engineProfile: .pdfTeX)) {
                XCTAssertTrue(String(describing: $0).contains("footnote"), "\(change) \($0)")
            }
        }
    }

    func testColumnResetExpandsOnlyTheLocalColorSelectionBeforeReadingTheRule() throws {
        let driver = #"""
        \makeatletter
        \def\current@color{gray 1}\def\default@color{gray 0}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \protected\def\normalcolor{\let\current@color\default@color
          \let\XC@current@color\XC@default@color\XC@display}
        \def\XC@default@color{D}\let\XC@bcolor\relax\def\XC@mcolor{}\let\XC@ecolor\relax
        \def\XC@let@cN#1{\expandafter\let\csname#1\endcsname}
        \def\XC@display{\XC@bcolor\XC@let@cN{\string\color@.}\XC@current@color
          \ifnum\checkcolor>2 \typeout{CHANGED}\fi\XC@mcolor\set@color\XC@ecolor\ignorespaces}
        \def\checkcolor{0}
        \def\footnoterule{\ifx\current@color\default@color
          \expandafter\ifx\csname\string\color@.\endcsname\XC@default@color
          \hrule width8pt height1pt\relax\else BAD\fi\else BAD\fi}
        """#
        let pdf = #"""
        \chardef\main@pdfcolorstack=0\def\@pdfcolorstack{\main@pdfcolorstack}
        \def\set@color{\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color}
        \def\reset@color{\pdfcolorstack\@pdfcolorstack pop\relax}
        \def\default@color{0 g 0 G}
        """#
        let body = #"\makeatother A\note{X}"#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            let setup = profile == .pdfTeX ? driver + pdf : driver
            let result = try compileInsertions(setup + body, engineProfile: profile)
            XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.widthSP), [8 * 65_536])
            for change in [#"\def\checkcolor{3}"#, #"\def\XC@let@cN#1{\let\other}"#, #"\def\XC@let@cN#1{EDIT}"#,
                           #"\def\checkcolor{\ifnum\lastnodetype=11 3\else0\fi}"#,
                           #"\skip\footins=3pt \def\checkcolor{\ifdim\lastskip=3pt 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\currentgrouptype>0 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\currentiflevel>2 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\currentiftype=0 3\else0\fi}"#,
                           #"\let\branch\currentifbranch\def\checkcolor{\ifnum\branch=1 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\inputlineno>1 3\else0\fi}"#] {
                XCTAssertThrowsError(try compileInsertions(setup + change + body, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("implicit column color"), "\(change) \($0)")
                }
            }
        }
    }

    func testStretchAndShrinkCannotDisappearInAFootnoteSeparator() throws {
        for glue in ["0pt plus1fil", "1pt minus2pt"] {
            XCTAssertThrowsError(try compileInsertions(#"\def\footnoterule{\vskip"# + glue + #"}A\note{X}"#)) {
                XCTAssertTrue(String(describing: $0).contains("Flexible glue in footnote separator"), "\($0)")
            }
        }
    }

    func testSeparatorIsEvaluatedAtEachShipout() throws {
        let output = try compileInsertions(#"""
        A\note{X}\def\footnoterule{\hrule width27pt height1pt}\newpage
        B\note{Y}\def\footnoterule{}C
        """#)
        XCTAssertEqual(output.document.pages.map { $0.rules.map(\.widthSP) }, [[27 * 65_536], []])
    }

    func testUnrecognizedInsertionClassAndScaledInsertionReportTheCause() throws {
        for (body, expected) in [(#"\insert42{\hbox{X}}"#, "insertion class"),
                                 (#"\count\footins=500 A\note{X}"#, "scaled footnote")] {
            XCTAssertThrowsError(try compileInsertions(body)) { error in
                XCTAssertTrue(String(describing: error).contains(expected), String(describing: error))
            }
        }
    }
}
