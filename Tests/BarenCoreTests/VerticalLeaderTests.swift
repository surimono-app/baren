import XCTest
@testable import BarenCore

final class VerticalLeaderTests: XCTestCase {
    private func typeset(_ body: String) throws -> PageDocument {
        let input = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": input],
                                        fontProfile: .computerModern).document
    }

    // Deltas in sp from plain LaTeX DVI, relative to the enclosing baseline.
    func testLeaderOriginsIncludeTheKernAndUseTheTileDepth() throws {
        let cases: [(String, [Int64])] = [
            ("leaders", [-2_435_756, -1_856_856, -1_277_956]),
            ("cleaders", [-2_632_355, -2_053_455, -1_474_555, -895_655]),
            ("xleaders", [-2_665_127, -2_064_379, -1_463_631, -862_883])
        ]
        for (name, expected) in cases {
            let doc = try typeset(#"\noindent A\vbox{\kern5pt\\#(name)\hbox{\vrule width7pt height6pt depth2pt Xg}\vskip37pt\kern4pt\hbox{Z}}B"#)
            let page = try XCTUnwrap(doc.pages.first)
            let base = try XCTUnwrap(page.runs.first).ySP
            XCTAssertEqual(page.runs.filter { $0.text == "X" }.map { $0.ySP - base }, expected, name)
            XCTAssertEqual(page.rules.count, expected.count)
            XCTAssertEqual(page.runs.last?.ySP, base)
        }
    }

    func testRelaxBeforeTheTileOrGlueDoesNotChangeTheLeader() throws {
        let doc = try typeset(#"""
        \let\aftertile\relax
        \noindent L\vbox{\cleaders\relax\hbox{X}\aftertile\aftertile\vskip20pt}
        \hbox to40pt{A\leaders\aftertile\hbox{x}\relax\hfill B}R
        """#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.text == "X" }.count, 2)
        XCTAssertGreaterThan(runs.filter { $0.text == "x" }.count, 1)
    }

    func testFarEdgeToleranceDoesNotChangeGlueMovement() throws {
        for (span, tiles) in [(655_351, 1), (655_350, 1), (655_349, 0)] {
            let doc = try typeset(#"\setbox0=\hbox{X}\ht0=10pt\noindent A\vbox{\cleaders\copy0\vskip\#(span)sp\hbox{B}}"#)
            let runs = try XCTUnwrap(doc.pages.first).runs
            XCTAssertEqual(runs.filter { $0.text == "X" }.count, tiles)
            XCTAssertEqual(runs.first?.ySP, runs.last?.ySP)
        }
    }

    func testRepackingUsesEachNewStretchRatio() throws {
        let doc = try typeset(#"\setbox0\vbox{\hrule height0pt width15pt\kern3pt\cleaders\hbox{A}\vfill\kern4pt\hbox{Z}}\noindent A\vbox to50pt{\unvcopy0}\vbox to28pt{\unvbox0}B"#)
        let runs = try XCTUnwrap(doc.pages.first).runs
        let base = try XCTUnwrap(runs.first).ySP
        XCTAssertEqual(runs.map { $0.ySP - base }, [
            0, -2_566_819, -2_118_991, -1_671_163, -1_223_335, -775_507, 0, -1_174_181, -726_353, 0, 0
        ])
    }

    func testRunningRuleTakesBoxWidthAndReplacesBothVerticalDimensions() throws {
        let doc = try typeset(#"\noindent A\vbox{\hbox{ABCD}\kern3pt\leaders\hrule height7pt depth5pt\vskip12pt\hbox{Z}}B"#)
        let rules = doc.pages.flatMap(\.rules)
        XCTAssertEqual(rules.map(\.widthSP), [1_929_675])
        XCTAssertEqual(rules.map(\.heightSP), [12 * 65_536])
    }

    func testUnskipRemovesTheLeaderAndItsGlue() throws {
        let doc = try typeset(#"\noindent A\vbox{\cleaders\hbox{Xg}\vskip18pt\relax\ifdim\lastskip=18pt\unskip\hbox{T}\else\hbox{F}\fi}B"#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ATB")
    }

    func testWidthSurvivesAnEmptySpanAndBoxOperandsMoveOrCopy() throws {
        for (source, expected) in [
            (#"\setbox0=\vbox{\leaders\hbox to37pt{\vrule height9pt width7pt\hfil}\vskip1pt}\noindent \ifdim\wd0=37pt T\else F\fi\box0 B"#, "TB"),
            (#"\setbox0=\hbox{Ag}\noindent A\vbox{\cleaders\box0\vskip42pt}\ifvoid0T\else F\fi B"#, "AAgAgAgAgTB"),
            (#"\setbox0=\hbox{Ag}\noindent A\vbox{\cleaders\copy0\vskip42pt}\box0B"#, "AAgAgAgAgAgB"),
            (#"\setbox0=\vbox{\hbox{A}\nobreak\cleaders\hbox{Ag}\vskip31pt\penalty-10000\hbox{Z}}\noindent\setbox2\vsplit0 to43pt\box2\box0"#, "AAgAgAgZ")
        ] {
            let doc = try typeset(source)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), expected)
        }
    }

    func testWrongGlueAxisAndExcessiveReplicationStopExplicitly() {
        for (source, diagnostic) in [
            (#"\noindent A\vbox{\leaders\hbox{X}\hskip2pt}"#, "Vertical leaders require vertical glue"),
            (#"\setbox0\hbox{}\ht0=1sp\noindent A\vbox{\cleaders\copy0\vskip40000sp}B"#, "Vertical leader replication limit"),
            (#"\noindent A\vbox{\cleaders\hbox{Xg\label{repeated}}\vskip44pt}B"#, "vertical leaders is unsupported")
        ] {
            XCTAssertThrowsError(try typeset(source)) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), "\(error)")
            }
        }
    }

    func testHorizontalLeaderOffsetsFollowThePackedOrigin() throws {
        let cases: [(String, [Int64])] = [
            ("leaders", [1_294_338, 1_982_467, 2_670_596]),
            ("cleaders", [1_130_501, 1_818_630, 2_506_759, 3_194_888]),
            ("xleaders", [1_110_839, 1_812_076, 2_513_313, 3_214_550])
        ]
        for (name, expected) in cases {
            let doc = try typeset(#"\noindent L\hbox{A\\#(name)\hbox{\vrule width3pt height5pt depth2pt X}\hskip43pt B}R"#)
            let runs = try XCTUnwrap(doc.pages.first).runs
            let left = try XCTUnwrap(runs.first).xSP
            XCTAssertEqual(runs.filter { $0.text == "X" }.map { $0.xSP - left }, expected, name)
        }
    }

    func testExpandedLeadersPreserveNestedVerticalBoxes() throws {
        let doc = try typeset(#"\noindent L\hbox to64pt{X\xleaders\vtop{\hbox{P}\kern3pt\hbox{Z}}\hfill g}R"#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.text == "P" }.count, 7)
        XCTAssertEqual(runs.filter { $0.text == "Z" }.count, 7)
    }

    func testStreamWritesAreSuppressedOnlyInsideTheRepeatedTiles() throws {
        let doc = try typeset(#"""
        \setbox0=\hbox{X\write16{PROBE:normal}}
        \noindent A\vbox{\xleaders\copy0\vskip30pt}\copy0
        \vbox{\cleaders\hbox{$X\write16{PROBE:math}$}\vskip25pt}B
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE:") }, ["PROBE:normal"])
        XCTAssertGreaterThan(doc.pages.flatMap(\.runs).filter { $0.text == "X" }.count, 3)
    }

    func testWidthEditAffectsOnlyTheRulesOwnedByThatVBox() throws {
        let doc = try typeset(#"\setbox0=\vbox{\hbox{Z}\leaders\hrule\vskip7pt\hrule height3pt}\wd0=34pt\setbox2=\vbox{\copy0\kern5pt\leaders\hrule\vskip8pt\box0}\wd2=45pt\noindent A\box2 B"#)
        let rules = doc.pages.flatMap(\.rules)
        XCTAssertEqual(rules.map(\.widthSP), [34, 34, 45, 34, 34].map { Int64($0) * 65_536 })
        XCTAssertEqual(rules.map(\.heightSP), [7, 3, 8, 7, 3].map { Int64($0) * 65_536 })
    }

    func testRunningRulesCanBecomeVisibleAndDisappearAcrossCopies() throws {
        let stacked = try typeset(#"\setbox0=\vbox{\leaders\hrule\vskip10pt\kern2pt\leaders\hrule\vskip3pt}\wd0=15pt\noindent L\vbox{\cleaders\copy0\vskip50pt}R"#)
        XCTAssertEqual(stacked.pages.flatMap(\.rules).map(\.widthSP), Array(repeating: 15 * 65_536, count: 6))
        let changed = try typeset(#"\setbox0=\vbox{\hbox{AB}\leaders\hrule\vskip10pt}\noindent A\copy0\wd0=34pt\copy0\wd0=-1pt\box0 B"#)
        XCTAssertEqual(changed.pages.flatMap(\.rules).map(\.widthSP), [955_736, 34 * 65_536])
    }
}
