import BarenParagraph
import XCTest
@testable import BarenCore

final class DisplayParagraphTests: XCTestCase {
    private let skips = DisplaySkips(above: TeXGlue(widthSP: 8), below: TeXGlue(widthSP: 9),
                                     aboveShort: TeXGlue(widthSP: 3), belowShort: TeXGlue(widthSP: 4))
    private let line = LineMeasure(indentSP: 0, widthSP: 64)
    private let interline = InterlineSpacing(leading: 13, lineSkip: 2, limit: 0)

    private func row(left: Bool? = nil) throws -> DisplayMathRow {
        let formula = MathBox(widthSP: 20, ascentSP: 8, descentSP: 2, runs: [])
        let number = left.map { DisplayMathRow.Number(box: formula, left: $0, symbolQuad: 25) }
        return try DisplayMathRow(formula: formula, measure: 64, number: number, usesDisplaySkips: true)
    }

    func testDisplayDoesNotCountTheRightBoundaryKernAsInk() throws {
        // The double quote in ecrm1000 is followed by a TFM boundary
        // kern. A packed box still contributes its entire width.
        for (before, short) in [("''", true), (#"''\kern0pt"#, true),
                                (#"\hbox{''}"#, false), ("''A", false)] {
            try checkBoundaryKern(before, widthSP: 53 * 65_536, height: short ? 2_482_976 : 3_597_088)
        }
    }

    func testDisplayAfterThePostBreakListAndAClosingQuote() throws {
        for (tail, short) in [("''", true), (#"\hbox{''}"#, false),
                              (#"\setbox2=\hbox{''}\unhbox2"#, true)] {
            let before = #"\looseness=1 \hyphenpenalty=-10000 \exhyphenpenalty=-10000 "#
                + #"AAAAAAA\discretionary{}{efficient}{}"# + tail
            try checkBoundaryKern(before, widthSP: 7_899_520, height: short ? 3_269_408 : 4_383_520)
        }
    }

    func testStretchBeforeAClosingQuoteCanForceNormalDisplaySkips() throws {
        for before in [#"\hfil ''"#, #"\hfill ''"#, #"\setbox2=\hbox{\hfil''}\unhbox2"#] {
            try checkBoundaryKern(before, widthSP: 53 * 65_536, height: 3_597_088)
        }
        // A higher order of stretch after the quote leaves this glue fixed.
        try checkBoundaryKern(#"\parfillskip=0pt plus1fill\hfil ''"#,
                              widthSP: 53 * 65_536, height: 2_482_976)
    }

    func testNonprintingParagraphTailIsDistinctFromAnEmptyBox() throws {
        for tail in [#"\penalty0"#, #"\discretionary{}{}{}"#, #"\hskip0pt\kern0pt"#, #"\vadjust{}"#] {
            try checkBoundaryKern("''" + tail, widthSP: 53 * 65_536, height: 2_482_976)
        }
        try checkBoundaryKern(#"''\hbox{}"#, widthSP: 53 * 65_536, height: 3_597_088)
    }

    func testDisplayAfterAnUnprintedBreakMarker() throws {
        // A discretionary followed by glue and an explicit kern followed
        // by glue each preserve a breakpoint, even if no break is taken.
        for before in [#"''\discretionary{-}{}{} "#, #"''\- "#,
                       #"''\hskip0pt\kern0pt\hskip0pt\kern0pt"#,
                       #"\setbox2=\hbox{''\discretionary{}{}{}}\unhbox2"#,
                       #"\setbox2=\hbox{''\-}\unhbox2"#] {
            try checkBoundaryKern(before, widthSP: 53 * 65_536, height: 2_482_976)
        }
        for before in [#"''\null"#, #"\setbox2=\hbox{''\hbox{}}\unhbox2"#,
                       #"\setbox2=\hbox{''\discretionary{}{}{A}}\unhbox2"#] {
            try checkBoundaryKern(before, widthSP: 53 * 65_536, height: 3_597_088)
        }
    }

    func testDisplayTreatsSharedStretchAsVariableBeforeTheQuote() throws {
        // Only one eleventh of the free width goes to the first glue.
        // TeX still uses the full display skips when that glue stretches.
        let before = #"\parfillskip=0pt plus10fil \hfil ''"#
        try checkBoundaryKern(before, widthSP: 200 * 65_536, height: 3_597_088)
    }

    func testDisplayAfterJapaneseDisplacementOrInhibitedSpacing() throws {
        let profiles: [BarenEngineProfile] = [.pTeX, .upTeX]
        // A Japanese discretionary inserts a displacement node. It can
        // survive another discretionary or explicit glue, but adds no ink.
        for tail in [#"\discretionary{}{}{}\discretionary{}{}{}"#,
                     #"\discretionary{}{}{}\hskip0pt"#, #"\inhibitglue"#] {
            try checkBoundaryKern("''" + tail, widthSP: 53 * 65_536, height: 2_482_976, profiles: profiles)
        }
        try checkBoundaryKern(#"\hbox{''}\inhibitglue"#, widthSP: 53 * 65_536,
                              height: 3_597_088, profiles: profiles)
    }

    func testDisplayDistinguishesEmptyMathFromABoxInMath() throws {
        for tail in [#"$ $"#, #"$\kern0pt$"#, #"$\mskip0mu$"#] {
            try checkBoundaryKern("''" + tail, widthSP: 53 * 65_536, height: 2_482_976)
        }
        try checkBoundaryKern(#"\mathsurround=2pt ''$ $"#, widthSP: 53 * 65_536, height: 2_482_976)
        for tail in [#"${}$"#, #"$\hbox{}$"#] {
            try checkBoundaryKern("''" + tail, widthSP: 53 * 65_536, height: 3_597_088)
        }
    }

    func testUnboxedInlineMathOnlyExtendsTheDisplayEdgeForVisibleNodes() throws {
        let profiles: [BarenEngineProfile] = [.dvi, .pdfTeX, .pTeX, .upTeX]
        // Short skips reduce the total height by 17pt. Even a zero-size
        // box or rule can make TeX choose the normal skips here.
        let write = #"\write16{ABC}"#
        let nonprinting = [" ", #"\kern0pt"#, #"\kern20pt"#, #"\mkern0mu"#, #"\mskip6mu"#,
                           #"\displaystyle"#, #"\special{}"#, write,
                           #"\discretionary{}{}{}"#, #"\penalty0"#]
        let visible = [#"\hbox{}"#, #"\mathord{}"#, "{}", #"\vrule width0pt height0pt depth0pt"#]
        for body in nonprinting + visible {
            let text = "''$" + body + "$"
            let output = body == write ? ["ABC"] : []
            let expected = visible.contains(body) ? 3_597_088 : 2_482_976
            try checkBoundaryKern(text, widthSP: 53 * 65_536, height: expected,
                                  profiles: profiles, shipoutMessages: output)
            let box = #"\hbox{"# + text + "}"
            try checkBoundaryKern(box, widthSP: 53 * 65_536, height: 3_597_088,
                                  profiles: profiles, shipoutMessages: output)
            try checkBoundaryKern(#"\setbox2="# + box + #"\unhbox2"#, widthSP: 53 * 65_536,
                                  height: expected, profiles: profiles, shipoutMessages: output)
        }
    }

    func testDisplaySkipsAfterCopiedOrNestedBoxesAndMathLeaders() throws {
        let profiles: [BarenEngineProfile] = [.dvi, .pdfTeX, .pTeX, .upTeX]
        let empty = #"\setbox2=\hbox{''$ $}"#
        // Copying or reboxing the list preserves the quote's visible edge.
        for before in [empty + #"\unhcopy2"#,
                       empty + #"\setbox4=\hbox{\unhbox2}\unhbox4"#,
                       #"\mathsurround=2pt "# + empty + #"\unhbox2"#] {
            try checkBoundaryKern(before, widthSP: 53 * 65_536, height: 2_482_976, profiles: profiles)
        }
        // A leader advances the edge even when its tile paints nothing.
        for before in [#"\setbox2=\hbox{''$\leaders\hbox to2pt{}\hskip4pt$}\unhbox2"#,
                       #"\setbox2=\hbox{''$\hbox{}\penalty0$}\unhbox2"#,
                       #"''\hbox{$ $}"#] {
            try checkBoundaryKern(before, widthSP: 53 * 65_536, height: 3_597_088, profiles: profiles)
        }
    }

    func testClosingQuoteAfterHyphenationOrAReplacementList() throws {
        try checkBoundaryKern("efficient''", widthSP: 121 * 65_536, height: 2_482_976)
        try checkBoundaryKern(#"\discretionary{}{}{\hbox{''}}"#, widthSP: 53 * 65_536, height: 3_597_088)
        try checkBoundaryKern(#"\discretionary{}{}{\hbox{}}''"#, widthSP: 53 * 65_536, height: 2_482_976)
    }

    func testDisplayObservesShrinkOnlyBeforeTheLastVisibleNode() throws {
        try checkBoundaryKern(#"\hskip0pt minus10pt ''\hskip52pt\kern0pt"#,
                              widthSP: 53 * 65_536, height: 3_597_088)
        try checkBoundaryKern(#"''\hskip52pt minus10pt\kern0pt"#,
                              widthSP: 53 * 65_536, height: 2_482_976)
    }

    func testDisplayAfterTrailingSpaceOnAnUnadjustedLine() throws {
        // Measured with pdfTeX in DVI mode. The glue order that justifies
        // this line occurs only after its last visible node.
        try checkBoundaryKern(#"A\kern-5pt"#, widthSP: 59 * 65_536, height: 3_593_556, font: "cmr10")
        for before in [#"A\kern5pt"#, #"A\hskip5pt\penalty100"#, #"A$\kern5pt$"#,
                       #"$A\kern5pt$"#, #"$A\hskip5pt$"#] {
            try checkBoundaryKern(before, widthSP: 65 * 65_536, height: 2_479_444, font: "cmr10")
        }
        // An empty box, a rule or leaders still establishes a new edge.
        for before in [#"A\kern5pt\hbox{}"#, #"A\kern5pt\vrule width0pt height0pt depth0pt"#,
                       #"A\leaders\hbox{.}\hskip5pt\kern0pt"#, #"A$\kern5pt\hbox{}$"#,
                       #"\hbox{A\kern5pt}"#] {
            try checkBoundaryKern(before, widthSP: 65 * 65_536, height: 3_593_556, font: "cmr10")
        }
    }

    func testJapaneseCharactersContributeToTheEdgeBeforeADisplay() throws {
        // The two JFMs have different heights. A short display pair
        // reduces either vbox height by exactly 17pt.
        let fonts: [(BarenEngineProfile, String, Int)] = [
            (.pTeX, "min10", 3_655_328), (.upTeX, "upjisr-h", 3_722_444)
        ]
        for (profile, face, normal) in fonts {
            let select = #"\jfont\J="# + face + #" at 10pt\relax \J "#
            for (before, measure, short) in [
                ("日日日日日日日日日", 100, false), ("日本", 100, true),
                ("A日本", 82, false), ("日本。", 82, false),
                (#"日本文\kern8pt"#, 106, true), (#"日本文\kern-10pt"#, 92, false)
            ] {
                try checkBoundaryKern(select + before, widthSP: measure * 65_536,
                                      height: normal - (short ? 17 * 65_536 : 0),
                                      font: "cmr10", profiles: [profile])
            }
        }
    }

    func testEncodedGlyphsContributeToTheEdgeBeforeADisplay() throws {
        try checkBoundaryKern(#"\'e"#, widthSP: 54 * 65_536, height: 3_600_839, font: "cmr10")
        try checkBoundaryKern(#"caf\'e"#, widthSP: 75 * 65_536, height: 3_600_839, font: "cmr10")
        try checkBoundaryKern(#"caf\'e"#, widthSP: 92 * 65_536, height: 2_486_727, font: "cmr10")
        try checkBoundaryKern(#"\char233"#, widthSP: 54 * 65_536, height: 3_566_148)
    }

    func testCenteredLinesAndInvisibleBoxesBeforeADisplay() throws {
        // The left skip moves visible text. A box counts even when empty.
        for before in [#"\centering A"#,
                       #"\leftskip=0pt plus 1fil \rightskip=0pt plus 1fil \parfillskip=0pt A"#] {
            try checkBoundaryKern(before, widthSP: 100 * 65_536, height: 3_593_556, font: "cmr10")
        }
        for before in [#"A\hphantom{BBB}"#, #"A\makebox[20pt]{}"#] {
            try checkBoundaryKern(before, widthSP: 78 * 65_536, height: 3_593_556, font: "cmr10")
        }
    }

    func testMissingAccentKeepsTheOriginalNucleusAtTheDisplayEdge() throws {
        // Slot 255 is absent in cmr10. With no accent to stack, the
        // original character field leaves an italic correction kern.
        let prefix = #"\tracinglostchars=0 "#
        for body in [#"$\mathaccent"00FF f$"#, #"$\mathord{\mathaccent"00FF f}$"#] {
            try checkBoundaryKern(prefix + body, widthSP: 3_637_710, height: 3_600_839, font: "cmr10")
            try checkBoundaryKern(prefix + body, widthSP: 3_637_711, height: 2_486_727, font: "cmr10")
        }
        // A second accent makes the outer nucleus a list, even if
        // both accents are missing. A packed hbox also keeps its width.
        for body in [#"$\mathaccent"00FF{\mathaccent"00FF f}$"#,
                     #"$\hbox{$\mathaccent"00FF f$}$"#] {
            try checkBoundaryKern(prefix + body, widthSP: 3_637_711, height: 3_600_839, font: "cmr10")
        }
    }

    func testDiscretionaryReplacementKeepsBoxBoundariesBeforeADisplay() throws {
        // Replacement material is spliced into the preceding word if
        // the break is not selected. Only the outermost box edge counts.
        for part in [#"\hbox{B\kern5pt}"#, #"\hbox to20pt{}"#, #"\hbox{B\hskip5pt}"#,
                     #"\hbox{B}\hbox{\kern5pt}"#, #"B\kern5pt\hbox{}"#,
                     #"\hbox{B\kern5pt}\kern-5pt"#] {
            try checkBoundaryKern(#"A\discretionary{}{}{"# + part + "}", widthSP: 80 * 65_536,
                                  height: 3_593_556, font: "cmr10")
        }
        try checkBoundaryKern(#"A\discretionary{}{}{\hbox{B}\kern5pt}"#, widthSP: 80 * 65_536,
                              height: 2_479_444, font: "cmr10")
        try checkBoundaryKern(#"A\discretionary{}{}{\hbox{B\kern-5pt}}"#, widthSP: 70 * 65_536,
                              height: 2_479_444, font: "cmr10")
        try checkBoundaryKern(#"efficient\hbox{B\kern5pt}"#, widthSP: 130 * 65_536,
                              height: 3_600_839, font: "cmr10")
    }

    func testPostBreakMaterialShiftsTheFollowingBoxesBeforeADisplay() throws {
        let force = #"\hyphenpenalty=-10000 \exhyphenpenalty=-10000 "#
        for text in [#"C\discretionary{-}{A}{}\hbox{B\kern5pt}"#,
                     #"C\discretionary{-}{A\hbox{B\kern5pt}}{}\kern-5pt"#,
                     #"C\discretionary{-}{A\hbox{B}}{}\hbox{\kern5pt}"#,
                     #"C\discretionary{-}{A}{}\hbox to20pt{}"#] {
            try checkBoundaryKern(force + text, widthSP: 80 * 65_536, height: 4_379_988, font: "cmr10")
        }
        try checkBoundaryKern(force + #"C\discretionary{-}{A}{}B\kern5pt"#, widthSP: 80 * 65_536,
                              height: 3_265_876, font: "cmr10")
    }

    func testImplicitZeroIndentCountsBeforeAWideDisplay() throws {
        // A 70pt display starts at 15pt, less than two quads past
        // the invisible indent box. The same line without it is short.
        for before in [#"\hskip0pt"#, #"\hskip5pt"#, #"\ "#, #"$ $"#, #"$\kern5pt$"#] {
            for indent in [true, false] {
                try checkBoundaryKern(before, widthSP: 100 * 65_536, height: indent ? 3_145_728 : 2_031_616,
                                      font: "cmr10", implicitIndent: indent, display: #"\hbox to70pt{}"#)
            }
        }
    }

    func testInlineDisplayEdgeAtOneScaledPointOfClearance() throws {
        // For an unscripted f the last character ends at 320,855sp.
        // Two quads and the width of the centered x give the equality
        // case below. At the next scaled point TeX rounds the offset up.
        for before in [#"$f$"#, #"$f\hskip0pt plus1fil$"#, #"$f\kern-5pt$"#] {
            try checkBoundaryKern(before, widthSP: 3_637_710, height: 3_600_839, font: "cmr10")
            try checkBoundaryKern(before, widthSP: 3_637_711, height: 2_486_727, font: "cmr10")
        }
        for before in [#"$\hskip0pt plus1fil f$"#, #"$f\hskip0pt plus1fil$A"#] {
            try checkBoundaryKern(before, widthSP: 180 * 65_536, height: 3_600_839, font: "cmr10")
        }
        try checkBoundaryKern(#"$f^2\kern5pt$"#, widthSP: 4_366_802, height: 3_679_193, font: "cmr10")
        try checkBoundaryKern(#"$f^2\kern5pt$"#, widthSP: 4_366_803, height: 2_565_081, font: "cmr10")
    }

    func testTrailingKernCanMoveTheLineAfterADisplayToAnotherPage() throws {
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for (width, kern, expected) in [(65, 5, ["AxZ"]), (59, -5, ["Ax", "Z"])] {
            let source = #"""
            \documentclass{probe}\textheight=43pt\onecolumn\pagestyle{empty}
            \begin{document}
            \font\F=cmr10\F \hsize=\#(width)pt
            \parindent=0pt \parskip=0pt \baselineskip=12pt
            \abovedisplayskip=12pt \belowdisplayskip=12pt
            \abovedisplayshortskip=0pt \belowdisplayshortskip=7pt
            \noindent A\kern\#(kern)pt$$x$$Z\par
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                            fontProfile: .computerModern, engineProfile: profile)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, expected, "\(width) pt")
            }
        }
    }

    func testAnEmptyBoxStillSetsTheEdgeBeforeADisplay() throws {
        try checkBoundaryKern(#"A\kern5pt\null"#, widthSP: 65 * 65_536, height: 3_593_556, font: "cmr10")
        try checkBoundaryKern(#"A\kern-5pt\null"#, widthSP: 59 * 65_536, height: 2_479_444, font: "cmr10")

        // In vertical mode the LaTeX kernel supplies an empty .6\linewidth
        // box before \[. A kern of exactly that width has a different effect.
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for (body, height) in [(#"\[x\]"#, 48), (#"\indent\kern .6\linewidth$$x$$"#, 31)] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \begin{document}
            \font\F=cmr10\F
            \setbox0=\vbox{\hsize=100pt \linewidth=100pt
            \parindent=15pt \parskip=0pt \baselineskip=12pt
            \abovedisplayskip=12pt \belowdisplayskip=12pt
            \abovedisplayshortskip=0pt \belowdisplayshortskip=7pt
            \#(body)Z\par}
            \message{BOX(\number\wd0,\number\ht0,\number\dp0)}\box0
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                            fontProfile: .computerModern, engineProfile: profile)
                XCTAssertEqual(doc.messages, ["BOX(6553600,\(height * 65_536),0)"], body)
            }
        }
    }

    func testMathClassesAndPackedFieldsSetDifferentDisplayEdges() throws {
        // TeX emits a bare nucleus directly for these classes. The italic
        // correction after f is then a trailing kern. An operator or a
        // group around a binary atom keeps the correction inside its box.
        for before in [#"$\mathord{f}\kern2pt$"#, #"$\mathbin f\kern2pt$"#, #"$\mathrel{f}\kern2pt$"#] {
            try checkBoundaryKern(before, widthSP: 3_637_710, height: 3_600_839, font: "cmr10")
            try checkBoundaryKern(before, widthSP: 3_637_711, height: 2_486_727, font: "cmr10")
        }
        for before in [#"$\mathop{f}\kern2pt$"#, #"${\mathbin{f}}\kern2pt$"#] {
            try checkBoundaryKern(before, widthSP: 3_778_796, height: 3_600_839, font: "cmr10")
            try checkBoundaryKern(before, widthSP: 3_778_797, height: 2_486_727, font: "cmr10")
        }
    }

    private func checkBoundaryKern(_ before: String, widthSP: Int, height: Int,
                                   font: String = "ecrm1000",
                                   profiles: [BarenEngineProfile] = [.dvi, .pdfTeX],
                                   shipoutMessages: [String] = [],
                                   implicitIndent: Bool = false, display: String = "x",
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        let start = implicitIndent ? "" : #"\noindent "#
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \hyphenation{ef-fi-cient}
        \begin{document}
        \font\F=\#(font)\F
        \setbox0=\vbox{\hsize=\#(widthSP)sp
        \parindent=0pt \parskip=0pt \baselineskip=12pt \lineskip=1pt \lineskiplimit=0pt
        \pretolerance=-1 \tolerance=10000 \spaceskip=3pt plus 3pt minus 2pt
        \abovedisplayskip=12pt \belowdisplayskip=12pt
        \abovedisplayshortskip=0pt \belowdisplayshortskip=7pt
        \#(start)\#(before)$$\#(display)$$Z\par}
        \message{BOX(\number\wd0,\number\ht0,\number\dp0)}\box0
        \end{document}
        """#
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for profile in profiles {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.messages, ["BOX(\(widthSP),\(height),0)"] + shipoutMessages,
                           before, file: file, line: line)
        }
    }

    func testAdjustedTextUsesItsLastVisibleNodeForDisplaySpacing() throws {
        // latex and pdflatex, 10pt article. A final kern or the right
        // margin does not extend the visible part of the preceding line.
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for (measure, before, short) in [
            (60, "A.", false), (68, "A.", true), (76, "A A", false), (96, "A A", true),
            (76, #"A.\kern16pt"#, true), (96, #"A\hbox{b}\kern15pt"#, true),
            (96, #"A\hbox to24pt{b\hfil}"#, false),
            (126, #"\leftskip=0pt plus1fil A."#, false),
            (126, #"\rightskip=0pt plus1fil A."#, true)
        ] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \begin{document}
            \lpcode\font65=100 \rpcode\font46=350 \rpcode\font65=150
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \hsize=\#(measure)pt
            \abovedisplayskip=16pt \abovedisplayshortskip=2pt
            \belowdisplayskip=13pt \belowdisplayshortskip=5pt
            \noindent \#(before)$$x$$\pdfprotrudechars=0 \pdfadjustspacing=0 B\par
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = try XCTUnwrap(doc.pages.first).runs
                let origin = try XCTUnwrap(runs.first).ySP
                XCTAssertEqual(runs.suffix(2).map(\.text), ["x", "B"])
                XCTAssertEqual(runs.suffix(2).map { $0.ySP - origin },
                               short ? [917_504, 2_031_616] : [1_835_008, 3_473_408], "\(measure)pt \(before)")
            }
        }
    }

    func testShortSkipRequiresClearanceBeyondTheTwoQuads() throws {
        let paragraph = DisplayParagraph(horizontal: true, width: 12, line: line, textQuad: 5)
        let formula = try row()
        XCTAssertEqual(formula.formulaOffset, 22)
        for indent: Int64 in [-1, 0, 1] {
            let spacing = paragraph.spacing(for: formula, skips: skips, displayIndent: indent,
                                             paragraphIndent: 6, bracketWidth: nil)
            XCTAssertEqual(spacing.above, indent > 0 ? skips.aboveShort : skips.above)
            XCTAssertEqual(spacing.below, indent > 0 ? skips.belowShort : skips.below)
        }
    }

    func testImplicitParagraphAddsIndentToTheBracketWidthBeforeComparing() throws {
        let paragraph = DisplayParagraph(horizontal: false, width: nil, line: line, textQuad: 5)
        let formula = try row()
        for bracket: Int64? in [nil, 7] {
            // The leading edge is 22. The normal skip still applies
            // at exactly the paragraph width plus two 5sp quads.
            let indent = 12 - (bracket ?? 0)
            for delta: Int64 in [-1, 0, 1] {
                let spacing = paragraph.spacing(for: formula, skips: skips, displayIndent: delta,
                                                paragraphIndent: indent, bracketWidth: bracket)
                XCTAssertEqual(spacing.above, delta > 0 ? skips.aboveShort : skips.above)
                XCTAssertEqual(spacing.below, delta > 0 ? skips.belowShort : skips.below)
            }
        }
    }

    func testSeparateNumbersSuppressOnlyTheirOwnSkip() throws {
        let paragraph = DisplayParagraph(horizontal: true, width: nil, line: line, textQuad: 5)
        let left = paragraph.spacing(for: try row(left: true), skips: skips, displayIndent: 0,
                                     paragraphIndent: 0, bracketWidth: nil)
        XCTAssertNil(left.above)
        XCTAssertEqual(left.below, skips.below)
        let right = paragraph.spacing(for: try row(left: false), skips: skips, displayIndent: 0,
                                      paragraphIndent: 0, bracketWidth: nil)
        XCTAssertEqual(right.above, skips.aboveShort)
        XCTAssertNil(right.below)
        let zero = paragraph.spacing(for: try row(), skips: DisplaySkips(), displayIndent: 0,
                                     paragraphIndent: 0, bracketWidth: nil)
        XCTAssertEqual(zero.above, TeXGlue())
        XCTAssertEqual(zero.below, TeXGlue())
    }

    func testFirstBaselineDistinguishesEmptyListIndentAndBracket() throws {
        var position = ColumnBodyPosition()
        position.previousLine = (40, 3, 6)
        func baseline(_ horizontal: Bool, width: Int64? = nil, bracket: Int64? = nil) throws -> Int64 {
            let paragraph = DisplayParagraph(horizontal: horizontal, width: width, line: line, textQuad: 5)
            let spacing = paragraph.spacing(for: try row(), skips: skips, displayIndent: 0,
                                            paragraphIndent: 0, bracketWidth: bracket)
            return spacing.baseline(height: 8, firstBaseline: 10, position: position, interline: interline)
        }
        XCTAssertEqual(try baseline(true, width: 12), 40 + 8 + 13)
        XCTAssertEqual(try baseline(true), 40 + 6 + 3 + 13)
        XCTAssertEqual(try baseline(false), 40 + 6 + 13 + 3 + 13)
        XCTAssertEqual(try baseline(false, bracket: 30), 40 + 6 + 3 + 8 + 13)
        position.previousLine = nil
        position.y = 47
        XCTAssertEqual(try baseline(true, width: 12), 10)
        XCTAssertEqual(try baseline(true), 10)
        XCTAssertEqual(try baseline(false), 47 + 3 + 13)
    }
}
