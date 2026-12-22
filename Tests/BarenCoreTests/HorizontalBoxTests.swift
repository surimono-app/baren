import XCTest
@testable import BarenCore

final class HorizontalBoxTests: XCTestCase {
    private let sp: Int64 = 65_536

    private func compile(_ body: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source])
    }

    // Individual glyph positions remain queryable even when a source group
    // starts midway through a coalesced text run.
    private func glyphs(_ doc: PageDocument) -> [(Character, Int64, Int64)] {
        doc.pages.flatMap { page in page.runs.flatMap { run in
            zip(run.text, run.glyphOffsetsSP ?? [0]).map { ($0, run.xSP + $1, run.ySP) }
        } }
    }

    func testBoxScannerSkipsRelaxAndNoexpandedMacros() throws {
        let doc = try compile(#"""
        \let\quiet\relax\def\bad{BAD}
        \setbox0=\quiet\noexpand\bad\hbox\relax{X}
        \noindent A\raise2pt\quiet\copy0\lower1pt \noexpand\bad\hbox{Y}B\par
        """#)
        let ink = glyphs(doc)
        XCTAssertEqual(String(ink.map(\.0)), "AXYB")
        let start = try XCTUnwrap(ink.first).2
        XCTAssertEqual(ink.map { $0.2 - start }, [0, -2 * sp, sp, 0])
        // Without the space after "pt", the dimension scanner has
        // already read and put back the macro, consuming \noexpand.
        XCTAssertThrowsError(try compile(#"\def\bad{BAD}\noindent A\raise2pt\noexpand\bad\hbox{X}"#))
        // A noexpanded unexpandable token is still a real command.
        XCTAssertThrowsError(try compile(#"\setbox0=\noexpand\kern1pt\hbox{X}"#))
    }

    func testRaisedMathOperandCanBeARobustOverlapMacro() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \DeclareRobustCommand\overlap[1]{\hbox to0pt{#1\hss}}
        \noindent A$\raise1pt\overlap{X}Y$B\par
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        let ink = glyphs(doc)
        XCTAssertEqual(String(ink.map(\.0)), "AXYB")
        let x = try XCTUnwrap(ink.first { $0.0 == "X" })
        let y = try XCTUnwrap(ink.first { $0.0 == "Y" })
        XCTAssertEqual(x.1, y.1)
        XCTAssertEqual(y.2 - x.2, sp)
    }

    func testDiscretionaryInsidePackedAndMeasuredBoxes() throws {
        let doc = try compile(#"\noindent X\hbox to60pt{A\-B\hfil}Y\par\newdimen\foo\settowidth\foo{A\-B\penalty50}\newdimen\barwidth\settowidth\barwidth{AB}\ifdim\barwidth=\foo\message{BOX-MATCH}\fi"#)
        XCTAssertEqual(glyphs(doc).map(\.0), Array("XABY"))
        XCTAssertTrue(doc.messages.contains("BOX-MATCH"))
    }

    func testLastSkipAfterInlineMath() throws {
        let doc = try compile(#"\noindent A\hskip3pt$x$\ifdim\lastskip=0pt GOOD\else WRONG\fi\par"#)
        XCTAssertTrue(String(glyphs(doc).map(\.0)).hasSuffix("GOOD"))
    }

    func testEnskipUsesTheCurrentEmAndIsRemovableGlue() throws {
        for size in ["", #"\fontsize{12}{14}\selectfont"#, #"\fontsize{9}{11}\selectfont"#] {
            let prefix = #"\noindent "# + size + #"\hbox{A"#
            let suffix = "B}C"
            let named = glyphs(try compile(prefix + #"\enskip "# + suffix))
            let explicit = glyphs(try compile(prefix + #"\hskip.5em\relax "# + suffix))
            let removed = glyphs(try compile(prefix + #"\enskip\unskip "# + suffix))
            let tight = glyphs(try compile(prefix + suffix))
            XCTAssertEqual(named.map(\.0), Array("ABC"))
            XCTAssertEqual(named.map(\.1), explicit.map(\.1))
            XCTAssertEqual(removed.map(\.1), tight.map(\.1))
            XCTAssertGreaterThan(try XCTUnwrap(named.last?.1), try XCTUnwrap(tight.last?.1))
        }
    }

    func testEnskipExpandsInHeadingDefinitionsAndObservesLocalChanges() throws {
        let doc = try compile(#"""
            \edef\heading{A\enskip B}
            \def\expected{A\hskip.5em\relax B}
            \ifx\heading\expected\typeout{expanded}\fi
            \noindent{\def\enskip{X}A\enskip B}\heading
            """#)
        XCTAssertEqual(doc.messages, ["expanded"])
        XCTAssertEqual(glyphs(doc).map(\.0), Array("AXBAB"))
    }

    func testUnskipRemovesAdjacentControlSpacesOneAtATime() throws {
        let doc = try compile(#"\noindent A\ \ \unskip\ifdim\lastskip>0pt \typeout{ONE}\fi\unskip\ifdim\lastskip=0pt \typeout{ZERO}\fi B\par"#)
        XCTAssertTrue(doc.messages.contains("ONE"))
        XCTAssertTrue(doc.messages.contains("ZERO"))
        XCTAssertEqual(glyphs(doc).map(\.0), Array("AB"))
    }

    func testPackedAnchorFollowsGlyphAndMeasurementHasNoDestination() throws {
        let doc = try compile(#"\newdimen\w\settowidth\w{A\null\hypertarget{inside}{B}C}\noindent X\hbox to60pt{A\hypertarget{inside}{B}C\hfil}Y\par"#)
        let letters = glyphs(doc)
        XCTAssertEqual(letters.map(\.0), Array("XABCY"))
        let target = try XCTUnwrap(doc.pages.first?.anchors.first)
        XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.id), ["inside"])
        XCTAssertEqual(target.xSP, letters[2].1)
        XCTAssertEqual(target.ySP, letters[2].2)
    }

    func testFixedNestedAndSpreadBoxesSetTheirOwnFilGlue() throws {
        let doc = try compile(#"\noindent\hbox to60pt{\hss A\hss}\hbox spread4pt{B\hfil}C\par"#)
        let marks = glyphs(doc)
        XCTAssertEqual(marks.map(\.0), Array("ABC"))
        let metrics = try EngineJob.fixedFontMetrics.get()
        let a = try XCTUnwrap(metrics.width(of: 65, at: 10*sp))
        let b = try XCTUnwrap(metrics.width(of: 66, at: 10*sp))
        XCTAssertEqual(marks[0].1, 25*sp + (60*sp - a + 1)/2)
        XCTAssertEqual(marks[1].1, 85*sp)
        XCTAssertEqual(marks[2].1, 89*sp + b)
        let nested = glyphs(try compile(#"\noindent\hbox to40pt{\hfil\hbox to10pt{A\hfil}}B\par"#))
        XCTAssertEqual(nested.map(\.1), [55,65].map { $0*sp })
    }

    func testBoxedMathLeadersShareTheOuterGlueRatioAndOrigin() throws {
        for command in ["leaders", "cleaders", "xleaders"] {
            let start = #"\noindent\let\tile=\"# + command + #"\hbox to65pt{\kern3pt"#
            let fill = #"\hfil\kern1pt\tile\relax\hbox to8pt{.\hfil}\relax\hfil\kern2pt"#
            let end = #"\hfil}X\par"#
            let plain = glyphs(try compile(start + fill + end))
            let math = glyphs(try compile(start + "$" + fill + "$" + end))
            XCTAssertEqual(plain.map(\.0), Array("..X"))
            XCTAssertEqual(math.map(\.0), plain.map(\.0), command)
            XCTAssertEqual(math.map(\.1), plain.map(\.1), command)
            XCTAssertEqual(math.map(\.2), plain.map(\.2), command)
        }
    }

    func testBoxedMathLeadersKeepTheFieldsAroundEachGlue() throws {
        let doc = try compile(#"""
        \noindent\setbox0=\hbox to6pt{.\hss}%
        \hbox to49pt{$\hbox to5pt{A\hss}\cleaders\copy0\hfill
          \hbox to5pt{B\hss}\xleaders\box0\hskip12pt\hbox to5pt{C\hss}$}D\par
        """#)
        let ink = glyphs(doc)
        XCTAssertEqual(ink.map(\.0), Array("A...B..CD"))
        let origin = try XCTUnwrap(ink.first).1
        XCTAssertEqual(ink.filter { $0.0 != "." }.map { $0.1 - origin }, [0, 27, 44, 49].map { $0 * sp })
        XCTAssertEqual(ink[1].1 - origin, 7 * sp + 5)
    }

    func testBoxedMathLeadersRespectUnskipVoidBoxesAndChoice() throws {
        let doc = try compile(#"""
        \noindent\hbox{$\cleaders\hbox{X}\hskip30pt
          \edef\width{\number\lastskip}\typeout{LAST:\width}\unskip
          \cleaders\box12\hskip2pt
          \mathchoice{\cleaders\hbox{Y}\hskip15pt}
                     {\cleaders\hbox to5pt{T\hss}\hskip10pt}{}{}$}Z\par
        """#)
        XCTAssertTrue(doc.messages.contains("LAST:1966080"))
        let ink = glyphs(doc)
        XCTAssertEqual(ink.map(\.0), Array("TTZ"))
        XCTAssertEqual(ink.map { $0.1 - 25 * sp }, [2 * sp + 5, 7 * sp + 5, 12 * sp])
    }

    func testBoxedMathLeadersInAMSCDArrays() throws {
        let base = try ReferenceTeX.current.distribution().appendingPathComponent("tex/latex")
        let source = #"""
        \documentclass{article}\usepackage{amscd}
        \begin{document}
        \[\begin{CD}A @>f>> B\\@VVgV @VVhV \\C @>i>> D\end{CD}\]
        \end{document}
        """#
        var files = ["main.tex": source]
        for file in ["base/article.cls", "base/size10.clo", "amsmath/amscd.sty", "amsmath/amsgen.sty"] {
            let url = base.appendingPathComponent(file)
            files[url.lastPathComponent] = try String(contentsOf: url, encoding: .utf8)
        }
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        let page = try XCTUnwrap(doc.pages.first)
        // DVI positions from the standard 10pt article and amscd.
        // Each 30pt arrow starts with the copied minus, then three tiles.
        let arrows = page.runs.filter { $0.texFont == "cmsy10" }
        let x: [Int64] = [19_098_683, 19_389_953, 19_754_047, 20_118_141, 20_409_402]
        XCTAssertEqual(arrows.map(\.xSP), x + x)
        XCTAssertEqual(arrows.map(\.texSlot), [0, 0, 0, 0, 33, 0, 0, 0, 0, 33])
        XCTAssertEqual(arrows.map(\.ySP), Array(repeating: 10_372_518, count: 5)
            + Array(repeating: 13_046_436, count: 5))
        XCTAssertEqual(page.runs.filter { $0.texFont == "cmmi7" }.map(\.text), ["f", "g", "h", "i"])
    }

    func testBoxedMathLeaderColorsAndSurround() throws {
        let doc = try compile(#"""
        \noindent\mathsurround=3pt
        \hbox{$\special{color push rgb 1 0 0}\cleaders
           \hbox to5pt{.\special{color push rgb 0 0 1},\special{color pop}\hss}\hskip10pt
           \hbox to6pt{B\hss}\special{color pop}$}Z\par
        """#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text), [".", ",", ".", ",", "B", "Z"])
        XCTAssertEqual(runs.map(\.fillRGB), [0xff0000, 0x0000ff, 0xff0000, 0x0000ff, 0xff0000, nil])
        XCTAssertEqual(runs.first?.xSP, 28 * sp + 5)
        XCTAssertEqual(runs.last?.xSP, 47 * sp)
    }

    func testBoxedMathLeadersSuppressWritesAndRepackOnUnboxing() throws {
        let doc = try compile(#"""
        \setbox0=\hbox to4pt{.\write16{LEADER:tile}\hss}%
        \setbox2=\hbox to8pt{$\cleaders\copy0\hfill$}%
        \noindent\copy2\hbox to16pt{\unhbox2}\box0\write16{LEADER:tail}\par
        """#)
        XCTAssertEqual(glyphs(doc).map(\.0), Array("......."))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("LEADER:") }, ["LEADER:tile", "LEADER:tail"])
    }

    func testBoxedMathLeaderHeightCountsEvenWhenNoTileFits() throws {
        let doc = try compile(#"""
        \setbox2=\hbox{$\cleaders\hbox{\vrule width20pt height14pt depth3pt}\hskip4pt$}%
        \typeout{EXTENT:\number\wd2/\number\ht2/\number\dp2}%
        \noindent\box2 X\par
        """#)
        XCTAssertTrue(doc.messages.contains("EXTENT:262144/917504/196608"))
        XCTAssertEqual(doc.pages.flatMap(\.rules).count, 0)
    }

    func testBoxedMathLeadersCheckTheAxisAndReplicationLimit() throws {
        for (input, diagnostic) in [
            (#"\noindent\hbox{$\leaders\hrule\hskip10pt$}"#, "Expected a box for a math leader"),
            (#"\noindent$X\leaders\hbox{.}\hfill Y$"#, "math leader"),
            (#"\setbox0=\vbox{\hsize40pt\noindent$a\leaders\hbox{.}\hfill b$}\box0"#, "math leader"),
            (#"\[\cleaders\hbox{.}\hskip10pt\]"#, "math leader"),
            (#"\noindent\hbox{$\cleaders\hbox{X}\vfil$}"#, "Expected horizontal glue"),
            (#"\noindent\hbox to2pt{$\cleaders\hbox to1sp{X}\hfill$}"#, "Horizontal leader replication limit"),
            (#"\noindent\hbox to20000sp{$\cleaders\hbox to1sp{\special{color push Red}X\special{color pop}}\hfill$}"#,
             "Horizontal leader replication limit"),
            (#"\noindent\hbox{$\frac{\cleaders\hbox{X}\hskip20pt}{1}$}"#, "math leader"),
        ] {
            XCTAssertThrowsError(try compile(input)) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), "\(error)")
            }
        }
    }

    func testLeadersAlignToTheirParentBoxAndKeepTheDeclaredAdvance() throws {
        let stamps = glyphs(try compile(#"\noindent\hbox to35pt{\kern3pt\leaders\hbox to8pt{.\hfil}\hfill}X\par"#))
        XCTAssertEqual(stamps.map(\.0), Array("...X"))
        XCTAssertEqual(stamps.map(\.1), [33,41,49,60].map { $0*sp })
        let tooSmall = glyphs(try compile(#"\noindent A\hbox to2pt{\leaders\hbox to6pt{.\hfil}\hfill}B\par"#))
        XCTAssertEqual(tooSmall.map(\.0), Array("AB"))
    }

    func testBoxTokensObeyGroupingAndReadCategoryChangesAsTheyExecute() throws {
        let doc = try compile(#"\noindent\def\token{A}\hbox{\def\token{B}\token\catcode`\!=13 \def!{C}!}\token\par"#)
        XCTAssertEqual(glyphs(doc).map(\.0), Array("BCA"))
    }

    func testNaturalBoxOverflowDoesNotAdvanceTheFollowingTextPastItsWidth() throws {
        let marks = glyphs(try compile(#"\noindent\hbox to1pt{WW}Z\par"#))
        XCTAssertEqual(marks.last?.1, 26*sp)
        XCTAssertGreaterThan(marks[1].1, marks[2].1)
    }

    func testSentenceSpaceAndExplicitSpaceComeFromTheCurrentFont() throws {
        let normal = glyphs(try compile(#"\noindent\hbox{End. X}\par"#))
        let french = glyphs(try compile(#"\noindent{\frenchspacing\hbox{End. X}}\par"#))
        let control = glyphs(try compile(#"\noindent\hbox{End.\ X}\par"#))
        let metrics = try EngineJob.fixedFontMetrics.get()
        XCTAssertEqual(normal.last!.1 - french.last!.1, metrics.extraSpace(at: 10*sp))
        XCTAssertEqual(french.last!.1, control.last!.1)
    }

    func testSpaceFactorSurvivesOrdinaryGroupsAndResetsAfterABox() throws {
        let doc = try compile(#"\noindent X\message{SF=\the\spacefactor}{\sfcode`\X=2100 \spacefactor=1000 X\message{SF=\the\spacefactor}}\message{SF=\the\spacefactor}\hbox{.}\message{SF=\the\spacefactor}Y\par"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SF=") }, ["SF=999","SF=2100","SF=2100","SF=1000"])
    }

    func testNegativeAndEmptyLeaderBoxesAdvanceWithoutInk() throws {
        let doc = try compile(#"\noindent\hbox to12pt{\leaders\hbox to-1pt{X}\hfill}A\hbox to8pt{\leaders\hbox{}\hfill}B\par"#)
        let marks = glyphs(doc)
        XCTAssertEqual(marks.map(\.0), Array("AB"))
        XCTAssertEqual(marks[0].1, 37*sp)
        let a = try XCTUnwrap(EngineJob.fixedFontMetrics.get().width(of: 65, at: 10*sp))
        XCTAssertEqual(marks[1].1, 45*sp + a)
    }

    func testRepeatedLeaderBudgetIsSharedByAllBoxes() throws {
        let small = #"\hbox to4000sp{\leaders\hbox to1sp{.}\hfill}"#
        let sample = #"\noindent "# + String(repeating: small, count: 10) + #"\par"#
        XCTAssertThrowsError(try compile(sample)) { error in
            XCTAssertTrue(String(describing: error).contains("Horizontal leader replication limit exceeded"))
            XCTAssertTrue(String(describing: error).contains("main.tex:"))
        }
    }

    func testInnerVerticalCommandsAndNestedLeadersHaveSourceDiagnostics() throws {
        for input in [#"\noindent\hbox{A\vskip1pt B}"#, #"\noindent\leaders\hbox{X\leaders\hbox{.}\hskip1pt}\hfil"#] {
            XCTAssertThrowsError(try compile(input)) { error in XCTAssertTrue(String(describing: error).contains("main.tex:")) }
        }
    }

    func testBreakDiscardsConsecutiveGlueAndPrecedingKern() throws {
        let doc = try compile(#"\textwidth=21pt\rightskip=0pt plus1fil\noindent A\kern2pt\hskip7pt\hskip5pt WWW\par"#)
        let a = try XCTUnwrap(glyphs(doc).first)
        let w = try XCTUnwrap(glyphs(doc).first(where: { $0.0 == "W" }))
        XCTAssertGreaterThan(w.2, a.2)
        XCTAssertEqual(w.1, a.1)
    }

    func testMalformedHorizontalInputReportsTheActualOrigin() throws {
        for (text, error) in [(#"\noindent\hbox to10pt X"#, "Expected an opening brace for hbox"),
                              (#"\noindent\leaders\hbox{.}X"#, "Expected horizontal glue after a leader box"),
                              (#"\noindent\spacefactor=0 X"#, "Space factor must be in 1...32767")] {
            XCTAssertThrowsError(try compile(text)) { failure in
                XCTAssertTrue(String(describing: failure).contains(error), String(describing: failure))
            }
        }
    }
}
