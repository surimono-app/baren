import XCTest
@testable import BarenCore

final class FixedGlueTests: XCTestCase {
    func testAxesShareOrdersAndSignsButCannotSubstituteForEachOther() {
        let fil = TeXGluePart(amountSP: 65_536, order: 1)
        let pairs: [(String, TeXGlue)] = [
            ("fil", TeXGlue(stretch: fil)),
            ("fill", TeXGlue(stretch: .init(amountSP: 65_536, order: 2))),
            ("filneg", TeXGlue(stretch: .init(amountSP: -65_536, order: 1))),
            ("ss", TeXGlue(stretch: fil, shrink: fil))
        ]
        let job = EngineJob(project: .memory([:]))
        XCTAssertEqual(FixedGlue.names.count, 8)
        for (suffix, value) in pairs {
            for (prefix, axis) in [("h", FixedGlue.Axis.horizontal), ("v", .vertical)] {
                let name = prefix + suffix
                XCTAssertTrue(job.isOriginalPrimitive(job.controlToken(name)), name)
                XCTAssertEqual(FixedGlue(name, along: axis)?.value, value, name)
                XCTAssertNil(FixedGlue(name, along: axis == .horizontal ? .vertical : .horizontal), name)
            }
        }
        XCTAssertNil(FixedGlue("vskip", along: .vertical))
        XCTAssertNil(FixedGlue("hskip", along: .horizontal))
    }

    func testLeaderRequiresGlueOnTheSameAxisEvenThroughAliases() throws {
        for (axis, name, other) in [(FixedGlue.Axis.horizontal, "hfilneg", "vss"),
                                   (.vertical, "vss", "hfill")] {
            let job = EngineJob(project: .memory([:]))
            let alias = job.controlToken("savedskip")
            job.assign(alias.symbol, .alias(.control(name)), global: false)
            try job.push([job.controlToken("relax"), alias])
            XCTAssertEqual(try job.scanLeaderGlue(axis), FixedGlue(rawValue: name)?.value)
            job.assign(alias.symbol, .alias(.control(other)), global: false)
            try job.push([alias])
            XCTAssertThrowsError(try job.scanLeaderGlue(axis)) {
                let reason = axis == .horizontal ? "Expected horizontal glue after a leader box"
                                                 : "Vertical leaders require vertical glue"
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }

    func testLaTeXStretchUsesTheLiveAmountAndSecondOrderGlue() throws {
        // Measured from latex DVI at 10pt. Retaining the macro, its
        // terminator and the glue order matters even for negative amounts.
        for (amount, b) in [(".5", 1_413_272), ("1", 1_874_147), ("-.5", -2_273_731)] {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}
            \begin{document}
            \def\amount{\#(amount)}\let\saved\stretch
            \def\stretch#1{3pt}
            \setbox8=\hbox to 64pt{A\hskip\saved{\amount}B\hfill C}
            \box8
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            let glyphs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertEqual(glyphs.map(\.text).joined(), "ABC")
            let x = try XCTUnwrap(glyphs.first?.xSP)
            XCTAssertEqual(glyphs.map { $0.xSP - x }, [0, Int64(b), 3_720_988])
        }
    }

    func testStretchTerminatorDoesNotConsumeTheFollowingLetter() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}
        \hbox to 64pt{A\hskip\stretch{1}l\hfill C}
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "AlC")
    }

    func testLaTeXStretchSurvivesEdefAndVerticalPacking() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}
        \baselineskip=12pt % article at 10pt
        \def\factor{.5}\edef\saved{\stretch{\factor}}\def\factor{2}
        \skip0=\saved\typeout{GLUE:\the\skip0}
        \setbox8=\vbox to 56pt{\hbox{A}\vskip\saved\hbox{B}\vfill\hbox{C}}
        \box8
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertTrue(doc.messages.contains("GLUE:0.0pt plus 0.5fill"))
        let glyphs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
        let y = try XCTUnwrap(glyphs.first?.ySP)
        XCTAssertEqual(glyphs.map { $0.ySP - y }, [0, 1_336_207, 3_222_188])
    }

    func testSavedVerticalFillEndsPackedParagraphAndRetainsItsOrder() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \let\savedfill\vfill \def\vfill{X}
        \setbox4=\vbox{\noindent A\savedfill
          \edef\trace{FILL=\number\gluestretch\lastskip/\number\gluestretchorder\lastskip}
          \typeout{\trace}\hbox{B}}
        \noindent\box4
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FILL=") }, ["FILL=65536/2"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined(), "AB")
    }

    func testNegativeFilCanStartAParagraphInsideAVerticalBox() throws {
        for engine in [BarenEngineProfile.dvi, .pdfTeX, .pTeX, .upTeX] {
            for (setup, skip) in [("", #"\hfilneg"#),
                                  (#"\let\savedskip\hfilneg\def\hfilneg{X}"#, #"\savedskip"#)] {
                let source = #"""
                \documentclass{baren}\pagestyle{empty}
                \begin{document}
                \begingroup\#(setup)
                \global\setbox4=\vbox{\hsize=90pt\parindent=7pt\#(skip)
                  \edef\trace{FILL=\number\gluestretch\lastskip/\number\gluestretchorder\lastskip}
                  \typeout{\trace}\hskip0pt plus1fill\relax B\par}
                \endgroup
                \noindent Q\box4 Z\par
                \end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                             fontProfile: .computerModern, engineProfile: engine)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FILL=") }, ["FILL=-65536/1"])
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text).joined(), "QBZ")
                let start = try XCTUnwrap(runs.first { $0.text == "Q" })
                let inner = try XCTUnwrap(runs.first { $0.text == "B" })
                // The reference places B flush with the end of the 90pt box.
                XCTAssertEqual(inner.xSP - start.xSP, 5_943_751)
                XCTAssertEqual(inner.ySP, start.ySP)
            }
        }
    }

    func testNegativeFilMovesInkWhenOtherSkipsHaveTheSameOrder() throws {
        for (body, distance) in [(#"\hfil B"#, Int64(968_478)),
                                 (#"\hskip0pt plus2fil\relax B"#, 3_456_115),
                                 (#"B\hfil C"#, -3_533_479)] {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}
            \begin{document}
            \setbox4=\vtop{\hsize=90pt\parindent=7pt\hfilneg \#(body)\par}
            \noindent Q\box4 Z\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            let runs = doc.pages.flatMap(\.runs)
            let start = try XCTUnwrap(runs.first { $0.text == "Q" })
            let inner = try XCTUnwrap(runs.first { $0.text == "B" })
            XCTAssertEqual(inner.xSP - start.xSP, distance, body)
        }
    }

    func testMathAcceptsOnlyHorizontalFillAndKeepsLastSkipInPoints() throws {
        let job = EngineJob(project: .memory([:]))
        var captured: [ScannedMathGlue] = []
        for command in FixedGlue.allCases {
            let count = captured.count
            let previous = job.mathLastSkip
            var family: Int?
            let text = try job.mathCommandFragment(command.rawValue, scannedGlues: &captured, extendedFamily: &family)
            XCTAssertNil(family)
            if command.axis == .horizontal {
                XCTAssertEqual(text, ScannedMathGlue.marker)
                XCTAssertEqual(captured.count, count + 1)
                XCTAssertEqual(captured.last?.value, command.value)
                XCTAssertEqual(job.mathLastSkip?.value, command.value)
                XCTAssertEqual(job.mathLastSkip?.mu, false)
            } else {
                XCTAssertNil(text)
                XCTAssertEqual(captured.count, count)
                XCTAssertEqual(job.mathLastSkip, previous)
            }
        }
    }
}
