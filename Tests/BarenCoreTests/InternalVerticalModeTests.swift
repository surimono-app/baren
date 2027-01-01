import XCTest
@testable import BarenCore

final class InternalVerticalModeTests: XCTestCase {
    func testNextEntrySeesAnEmptyListBeforeItsTemplate() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \def\emptyentry{\ifnum\lastnodetype=-1 \omit\message{empty}\fi}
        \setbox0=\vbox{\halign{#&\message{template}#&#\cr
          A\kern1pt&\emptyentry B&\ifnum\lastnodetype=-1 \message{third}\fi C\cr
          D&\ifnum\spacefactor=1000 \emptyentry\fi E&F\cr
          G&\ifnum\lastnodetype=11 \omit\fi H&I\cr
        }}
        \end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])
        XCTAssertEqual(document.messages, ["empty", "third", "empty", "template"])
    }

    func testNameCreatedDuringLookaheadIsLocalToTheNewCell() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \setbox0=\vbox{\halign{#&#&#\cr A&
          \csname newincell\endcsname\ifcsname newincell\endcsname\message{local}\fi B&
          \ifcsname newincell\endcsname\message{leaked}\else\message{gone}\fi C\cr}}
        \end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])
        XCTAssertEqual(document.messages, ["local", "gone"])
    }

    func testUnfinishedOmittedEntryReportsTheAlignmentStart() {
        for entry in [#"\omit"#, #"A&\omit"#, #"A&\iftrue\omit"#] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \setbox0=\vbox{\halign{#&#\cr
            \#(entry)
            """#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
                files: ["main.tex": source, "probe.cls": ""])) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.reason, "Unexpected end of input while reading end of alignment cell")
                XCTAssertEqual(diagnostic?.point, SourcePoint(file: "main.tex", line: 2, column: 16))
            }
        }
    }

    func testRejectedCellLookaheadPreservesTheOriginalDiagnostic() {
        let source = #"""
        \documentclass{probe}\begin{document}
        \setbox0=\hbox{\vbox{\halign{#\cr A&
        \ifnum\spacefactor=1000 B\fi\cr}}}
        \end{document}
        """#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
            files: ["main.tex": source, "probe.cls": ""])) { error in
            let diagnostic = error as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.reason, "Extra alignment tab in halign")
            XCTAssertEqual(diagnostic?.point, SourcePoint(file: "main.tex", line: 3, column: 25))
        }
    }

    func testOmitCanDependOnTheNewCellsSpaceFactor() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \def\choose{\ifnum\spacefactor=1000 \omit\fi}
        \setbox0=\hbox{\spacefactor=1520\relax\vbox{%
          \halign{#&\message{template}#\cr
            \vbox{\halign{#&#\cr A&\choose B\cr}}&\choose C\cr
            D&\relax E\cr
          }}}
        \end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])
        XCTAssertEqual(document.messages, ["template"])
    }

    func testAnExtraTabStillReportsTheNextEntry() {
        let source = #"""
        \documentclass{probe}\begin{document}
        \setbox0=\vbox{\halign{#\cr A&
           B\cr}}
        \end{document}
        """#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
            files: ["main.tex": source, "probe.cls": ""])) { error in
            let diagnostic = error as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.reason, "Extra alignment tab in halign")
            XCTAssertEqual(diagnostic?.point, SourcePoint(file: "main.tex", line: 3, column: 4))
        }
    }

    func testAlignmentPeeksInTheListOfTheNewCell() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \def\factor{\ifnum\spacefactor=1000 \message{initial}\else\message{other}\fi}
        \def\mode{\ifhmode\message{horizontal}\else\message{vertical}\fi}
        \setbox0=\hbox{\spacefactor=1555\relax\vbox{%
          \halign{#&#&#\cr
            \mode A\spacefactor=1444\relax&\factor B&\mode C\cr
            A\spacefactor=1444\relax\span\factor B&\factor C\cr
            A&\the\spacefactor&\omit\factor\cr
          }}}
        \end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])
        XCTAssertEqual(document.messages, ["vertical", "initial", "horizontal", "other", "initial", "initial"])
    }

    func testAlignmentPeeksBeforeTheTemplateButAfterStartingTheHorizontalList() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \let\sf\spacefactor
        \setbox0=\vbox{\halign{#&\spacefactor=1456\relax#\cr
          A&\ifnum\sf=1000 \message{fresh}\fi\relax
            \ifnum\sf=1456 \message{template}\fi B\cr}}
        \end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])
        XCTAssertEqual(document.messages, ["fresh", "template"])
    }

    func testHorizontalAlignmentRejectsModeSpecificReadsInTheWrongList() {
        for body in [#"\the\spacefactor&B\cr"#, #"A&B\cr\the\spacefactor&C\cr"#,
                     #"A&B\cr\noalign{\global\spacefactor=1777\relax}"#,
                     #"A&\ifdim\prevdepth<0pt B\fi\cr"#] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \setbox0=\hbox{\vtop{\halign{#&#\cr \#(body)}}}
            \end{document}
            """#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
                files: ["main.tex": source, "probe.cls": ""])) { error in
                let reason = body.contains("prevdepth")
                    ? "Previous depth is defined only in vertical mode" : "Space factor is defined only in horizontal mode"
                XCTAssertEqual((error as? EngineDiagnostic)?.reason, reason, body)
            }
        }
    }

    func testSpaceFactorCannotReachThroughAnInternalVerticalList() throws {
        for command in [#"\edef\saved{\the\spacefactor}"#, #"\spacefactor=1777\relax"#] {
            for prefix in ["", #"\noindent X\par"#] {
                let source = #"""
                \documentclass{probe}\begin{document}
                \setbox0=\hbox{\vbox{\#(prefix)\#(command)}}
                \end{document}
                """#
                XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
                    files: ["main.tex": source, "probe.cls": ""])) { error in
                    XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                                   "Space factor is defined only in horizontal mode")
                }
            }
        }
    }

    func testSpaceFactorUsesTheInnerParagraphOrHorizontalBox() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \def\save{\spacefactor=1777\relax\edef\saved{\the\spacefactor}\typeout{SF=\saved}}
        \setbox0=\hbox{\vbox{\hbox{\save}\noindent X\save\par}}
        \end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])
        XCTAssertEqual(document.messages, ["SF=1777", "SF=1777"])
    }

    func testParagraphBoundaryPredicatesUseTheOwningGroup() {
        let mode = InternalVerticalMode(group: 3, packingNodes: true)
        for (category, name) in [(2, ""), (0, "egroup")] {
            XCTAssertTrue(mode.closes(at: 3, category: category, name: name))
            XCTAssertFalse(mode.closes(at: 4, category: category, name: name))
        }
        XCTAssertFalse(mode.closes(at: 3, category: 1, name: nil))
        let bound = TeXToken(symbol: .control("bound"), point: point)
        for category in [3, 11, 12, 16, 17, 18, 19] {
            let character = TeXSymbol.character("A", category)
            let token = TeXToken(symbol: character, point: point)
            XCTAssertTrue(EngineJob.startsParagraphAsCharacter(token, meaning: nil))
            XCTAssertTrue(EngineJob.startsParagraphAsCharacter(bound, meaning: .alias(character)))
        }
        XCTAssertTrue(EngineJob.startsParagraphAsCharacter(bound, meaning: .characterConstant(65)))
        XCTAssertTrue(EngineJob.startsParagraphAsCharacter(bound, meaning: .japaneseCharacterConstant(0x467C)))
        XCTAssertFalse(EngineJob.startsParagraphAsCharacter(bound, meaning: .alias(.character(" ", 10))))
        XCTAssertFalse(EngineJob.startsParagraphAsCharacter(bound, meaning: nil))
        for command in FixedGlue.allCases {
            XCTAssertEqual(InternalVerticalMode.startsParagraph(name: command.rawValue),
                           command.axis == .horizontal)
            XCTAssertEqual(InternalVerticalMode.endsParagraph(before: command.rawValue),
                           command.axis == .vertical)
        }
        XCTAssertTrue(InternalVerticalMode.startsParagraph(name: "unhcopy"))
        XCTAssertTrue(InternalVerticalMode.endsParagraph(before: "unvcopy"))
        XCTAssertFalse(InternalVerticalMode.startsParagraph(name: "prevdepth"))
        XCTAssertFalse(InternalVerticalMode.endsParagraph(before: "vspace"))
        XCTAssertFalse(InternalVerticalMode.endsParagraph(before: "par"))
        XCTAssertFalse(InternalVerticalMode.endsParagraph(before: nil))
    }

    func testPackedParagraphAcrossNestedBracesAndAnAliasedEndGroup() throws {
        for (lead, height) in [("", 1_693_012), (#"\penalty0"#, 1_955_156)] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \begin{document}
            \let\finish\egroup\setbox7=\vbox\bgroup
              \baselineskip=12pt\parskip=4pt\relax\#(lead)
              \noindent g\vadjust{\kern3pt}{a}B\par\noindent Q\finish
            \edef\sample{\number\ht7/\number\dp7}\typeout{BOX:\sample}\box7
            \end{document}
            """#
            let files = ["main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\onecolumn"#]
            let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
            // A leading node adds one parskip. The adjustment contributes
            // 3pt after the line without changing the depth used for Q.
            XCTAssertTrue(doc.messages.contains("BOX:\(height)/127431"), lead)
            let runs = try XCTUnwrap(doc.pages.first).runs
            XCTAssertEqual(runs.map(\.text).joined(), "gaBQ")
            let first = try XCTUnwrap(runs.first)
            XCTAssertTrue(runs.dropLast().allSatisfy { $0.ySP == first.ySP })
            XCTAssertEqual(try XCTUnwrap(runs.last).ySP - first.ySP, 19 * 65_536)
        }
    }

    private let point = SourcePoint(file: "box.tex", line: 5, column: 2)
    private let gap = TeXGlue(widthSP: 30, stretch: .init(amountSP: 2, order: 1))

    func testAlignmentDepthAndRuleDoNotCreateSpuriousInterlineGlue() {
        var mode = InternalVerticalMode(group: 3, packingNodes: true)
        let child = StoredHorizontalBox(id: 7, material: 7, writes: [], width: 13, height: 9, depth: 4)
        var depths: [Int64] = []
        func spacing(_ depth: Int64, _ height: Int64) -> TeXGlue? {
            depths.append(depth)
            XCTAssertEqual(height, child.height)
            return depth == InterlineGap.ignoredDepth ? nil : gap
        }
        mode.contribute(.previousDepth(3), interline: spacing)
        XCTAssertTrue(mode.nodes.isEmpty)
        mode.contribute(.box(child), interline: spacing)
        XCTAssertEqual(mode.previousDepth, 4)
        mode.contribute(.rule(width: nil, height: 0, depth: 1, point: point), interline: spacing)
        mode.contribute(.box(child), interline: spacing)
        XCTAssertEqual(depths, [3, InterlineGap.ignoredDepth])
        XCTAssertEqual(mode.nodes.count, 4)
        guard case .glue(let spacing, _)? = mode.nodes.first else { return XCTFail("Missing interline glue") }
        XCTAssertEqual(spacing, gap)
    }

    func testSpaceHasARealZeroGlueAndRetainsDepthUntilTheNextBox() {
        for star in [true, false] {
            var mode = InternalVerticalMode(group: 1, previousDepth: 7)
            mode.appendSpace(.init(starred: star, glue: gap, point: point))
            XCTAssertEqual(mode.nodes.count, star ? 4 : 2)
            mode.removeLast(.penalty)
            mode.removeLast(.kern)
            guard case .glue(let zero, _)? = mode.nodes.last else { return XCTFail("Missing final glue") }
            XCTAssertEqual(zero, TeXGlue())
            mode.removeLast(.glue)
            mode.refreshLastSkip()
            XCTAssertEqual(mode.lastSkip, gap)
            mode.removeLast(.glue)
            mode.refreshLastSkip()
            XCTAssertEqual(mode.lastSkip, TeXGlue())
            if star {
                guard case .penalty(10_000)? = mode.nodes.last else { return XCTFail("Missing penalty") }
                mode.removeLast(.penalty)
                guard case .rule(nil, 0, 0, let source)? = mode.nodes.first else { return XCTFail("Missing rule") }
                XCTAssertEqual(source, point)
            } else {
                XCTAssertTrue(mode.nodes.isEmpty)
            }
            XCTAssertEqual(mode.previousDepth, 7)
            let box = StoredHorizontalBox(id: 1, material: 1, writes: [], width: 10, height: 20, depth: 3)
            var input: Int64?
            mode.contribute(.box(box)) { depth, _ in
                input = depth
                return nil
            }
            XCTAssertEqual(input, 7)
            XCTAssertEqual(mode.previousDepth, 3)
        }
    }

    func testBoxAndParagraphUseTheSameSpaceWithAnAscenderAfterADescender() throws {
        for content in [#"\hbox{g}\vspace{3pt}"#, #"\hbox{g}\vspace*{3pt}"#,
                        #"\noindent g\vspace{3pt}\par"#, #"\noindent g\vspace*{3pt}\par"#] {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}
            \begin{document}
            \setbox0=\vtop{\hsize68pt\baselineskip=12pt\parskip0pt\relax\#(content)\hbox{B}}
            \noindent X\copy0 Y\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            let runs = doc.pages.flatMap(\.runs)
            let start = try XCTUnwrap(runs.first { $0.text == "X" })
            let first = try XCTUnwrap(runs.first { $0.text == "g" })
            let second = try XCTUnwrap(runs.first { $0.text == "B" })
            XCTAssertEqual(first.ySP, start.ySP, content)
            XCTAssertEqual(second.ySP - first.ySP, 983_040, content)
        }
    }
}
