import XCTest
@testable import BarenCore

final class FontExpansionParameterTests: XCTestCase {
    private func compile(_ source: String, _ engine: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                          fontProfile: .computerModern, engineProfile: engine)
    }

    func testSpacingParameterFollowsAssignmentAndGrouping() throws {
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try compile(#"""
            \let\adjust\pdfadjustspacing
            \def\showlevel{\typeout{A\number\adjust}}
            \showlevel{\afterassignment\showlevel\adjust=2\relax
              \advance\adjust by1\relax\showlevel}\showlevel
            {\global\adjust=-3\relax}\showlevel
            \multiply\adjust by 2\relax\showlevel
            \ifpdfprimitive\pdfadjustspacing\else\bad\fi X\bye
            """#, mode)
            XCTAssertEqual(document.messages, ["A0", "A2", "A3", "A0", "A-3", "A-6"])
        }
    }

    func testCodesUsePhysicalSizeAndSurviveAGroup() throws {
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try compile(#"""
            \font\A=cmr10 \font\other=cmr10 \font\B=cmr10 at 11pt
            \let\factor\efcode
            \def\showcodes{\typeout{\the\factor\A65/\the\efcode\font65/\the\efcode\B65}}
            \A\showcodes{\afterassignment\showcodes\factor\other65=500\relax}\showcodes
            \global\efcode\A65=-100\relax\showcodes
            \efcode\A65=1023\relax\showcodes
            \efcode\nullfont65=300\relax
            \typeout{\the\efcode\nullfont65/\the\efcode\A66}
            X\bye
            """#, mode)
            // pdfTeX clamps the weight. A different size and another slot
            // both retain the initial value of 1000.
            XCTAssertEqual(document.messages, ["1000/1000/1000", "500/500/1000", "500/500/1000",
                                               "0/0/1000", "1000/1000/1000", "300/1000"])
        }
    }

    func testWeightsAloneDoNotStretchLetters() throws {
        let source = #"\font\A=cmr10 \A\hsize=120pt\noindent One two three four five six seven eight nine.\par\bye"#
        let plain = try compile(source)
        let configured = try compile(#"\pdfadjustspacing=2\efcode\font65=0\relax "# + source)
        XCTAssertEqual(configured.pages.flatMap(\.runs).map(\.xSP), plain.pages.flatMap(\.runs).map(\.xSP))
        XCTAssertEqual(configured.pages.flatMap(\.runs).map(\.ySP), plain.pages.flatMap(\.runs).map(\.ySP))
        XCTAssertThrowsError(try compile(#"\efcode\font256=0 X\bye"#)) { error in
            XCTAssertTrue(String(describing: error).contains("eight-bit character code"), "\(error)")
        }
    }

    func testExpansionPrimitivesAreProfileSpecific() throws {
        let source = #"\ifdefined\pdfadjustspacing\bad\fi\ifdefined\efcode\bad\fi\ifdefined\pdffontexpand\bad\fi X\bye"#
        _ = try compile(source, .pTeX)
        _ = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                              fontProfile: .bundled, engineProfile: .pdfTeX)
    }

    func testAutoexpandUsesFontIdentityAndDoesNotCompleteAnAssignment() throws {
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try compile(#"""
            \font\A=cmr10 \font\alias=cmr10 \font\B=cmr10 at 11pt
            \let\expandfont\pdffontexpand
            \def\observe{\typeout{C\number\count105}}
            \count105=3\relax\afterassignment\observe
            \expandfont\A=41 49 10 AuToExPaNd\relax\count105=9\relax
            \setbox0=\vbox{\pdffontexpand\alias 40 40 10 autoexpand\relax}
            \font\C=cmr10 at 12pt
            \pdffontexpand\C 5 20 10 autoexpand\relax
            \pdffontexpand\C 0 20 10 autoexpand\relax
            \pdffontexpand\B 1200 901 121 autoexpand\relax
            \pdffontexpand\B 1000 500 100 autoexpand\relax
            \ifpdfprimitive\pdffontexpand\else\bad\fi X\bye
            """#, mode)
            XCTAssertEqual(document.messages, ["C9"])
        }
    }

    func testExpansionUsesTheParagraphLevelAndTheFontSurvivesGroups() throws {
        let declarations = [
            #"\pdfadjustspacing=2\relax\setup"#,
            #"\setup\relax\pdfadjustspacing=1"#,
            #"\pdfadjustspacing=1\relax{\pdfadjustspacing=0\relax\setup\relax}"#,
            #"\setbox0=\vbox{\setup\relax}\pdfadjustspacing=2"#
        ]
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            for declarations in declarations {
                let source = #"\font\A=cmr10 \A\def\setup{\pdffontexpand\A 20 20 1 autoexpand}"#
                    + declarations + #"\relax\parindent=0pt \parfillskip=0pt \hsize=914523sp "#
                    + #"\noindent AV\par{\pdfadjustspacing=0 \noindent AV\par}\noindent AV\par\bye"#
                let document = try compile(source, mode)
                let runs = document.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.horizontalPermille), [1005, 1005, nil, nil, 1005, 1005])
                XCTAssertEqual(runs.map(\.advanceSP), [493_979, 493_979, 491_521, 491_521, 493_979, 493_979])
                guard runs.count == 6 else { return XCTFail("Expected three AV pairs") }
                XCTAssertEqual(runs[1].xSP - runs[0].xSP, 421_160)
                if mode == .dvi {
                    XCTAssertNotNil(try document.classicDVI().range(of: Data("cmr10+5".utf8)))
                }
            }
        }
    }

    func testExplicitDirectMeasureBeforeAndWithoutExpansion() throws {
        let plain = #"\hsize=1179650sp \parindent=0pt \spaceskip=3pt \noindent A A A\par\bye"#
        let expanded = #"\hsize=914523sp \parindent=0pt \parfillskip=0pt \font\A=cmr10 \A"#
            + #"\pdffontexpand\A 20 20 1 autoexpand\relax\pdfadjustspacing=2 \noindent AV\par\bye"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let runs = try compile(plain, profile).pages.flatMap(\.runs)
            let first = try XCTUnwrap(runs.first)
            XCTAssertEqual(runs.map { $0.xSP - first.xSP }, [0, 688_129, 0])
            let scaled = try compile(expanded, profile).pages.flatMap(\.runs)
            XCTAssertEqual(scaled.map(\.horizontalPermille), [1005, 1005])
        }
    }

    func testOutputCannotChangePassiveFontPropertiesWithoutAnEvent() throws {
        for declaration in [false, true] {
            let job = EngineJob(project: .memory([:]), fontProfile: .computerModern, engineProfile: .pdfTeX)
            job.isMeasuringNativeColumn = true
            let selector = job.controlToken("F")
            job.assign(selector.symbol, .textFont(.init(name: "cmr10", size: 655_360)), global: false)
            let input = declaration ? "20 20 1 autoexpand" : "65=500"
            try job.push([selector] + input.unicodeScalars.map {
                TeXToken(symbol: .character($0, $0 == " " ? 10 : 12), point: job.point)
            } + [job.controlToken("relax")])
            XCTAssertThrowsError(try declaration ? job.declareFontExpansion() : job.assignExpansionCode()) {
                XCTAssertTrue(String(describing: $0).contains("running page material"), "\($0)")
            }
            XCTAssertTrue(job.expansionFonts.isEmpty)
            XCTAssertTrue(job.expansionCodes.isEmpty)
        }
    }

    func testUnreplayedChildPropertiesCannotDesynchronizeTheLayout() throws {
        let parent = EngineJob(project: .memory([:]), fontProfile: .computerModern, engineProfile: .pdfTeX)
        let child = EngineJob(project: .memory([:]), fontProfile: .computerModern, engineProfile: .pdfTeX)
        child.inheritTeXState(from: parent)
        XCTAssertNoThrow(try parent.adoptFontStateAndMatches(from: child))
        child.expansionCodes[.init(font: .init(name: "cmr10", size: 655_360), slot: 65)] = 0
        XCTAssertThrowsError(try parent.adoptFontStateAndMatches(from: child)) {
            XCTAssertTrue(String(describing: $0).contains("outside the page event stream"))
        }
        XCTAssertTrue(parent.expansionCodes.isEmpty)
    }

    func testDirectLocalWidthReturnsToOuterMeasure() throws {
        let document = try compile(#"""
        \hsize=1179650sp \parindent=0pt \spaceskip=3pt
        \setbox0=\vbox{\hsize=491521sp \noindent A A\par}\box0
        \noindent A A\par\bye
        """#)
        let runs = document.pages.flatMap(\.runs)
        let first = try XCTUnwrap(runs.first)
        XCTAssertEqual(runs.map { $0.xSP - first.xSP }, [0, 0, 0, 688_129])
    }

    func testExpansionCodeChangesInNestedBoxesReachLaterParagraphs() throws {
        let document = try compile(#"""
        \font\A=cmr10 \A\pdffontexpand\A 20 20 1 autoexpand\relax
        \pdfadjustspacing=2 \parindent=0pt \parfillskip=0pt \hsize=500000sp
        \noindent A\par
        \setbox0=\vbox{\efcode\A65=0\relax}\noindent A\par
        {\efcode\A65=1000\relax}\noindent A\par\bye
        """#)
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.horizontalPermille), [1017, nil, 1017])
    }

    func testExpansionOnFirstLineAndProtrusionOnBothLines() throws {
        let document = try compile(#"""
        \font\F=cmr10 \F\pdffontexpand\F 20 10 5 autoexpand\relax
        \pdfadjustspacing=2 \pdfprotrudechars=2
        \lpcode\F65=40 \rpcode\F65=60
        \parindent=0pt \spaceskip=3pt plus 4000sp minus 4000sp \hsize=1123943sp
        \noindent A A A\par\bye
        """#)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.horizontalPermille), [1010, 1010, nil])
        let first = try XCTUnwrap(runs.first)
        XCTAssertEqual(runs.map { $0.xSP - first.xSP }, [0, 693_043, 0])
    }

    func testAutoexpandRejectsConflictsAndUnimplementedUse() throws {
        for (body, reason) in [
            (#"\pdffontexpand\nullfont 40 40 10 autoexpand"#, "Invalid font identifier"),
            (#"\pdffontexpand\A 40 40 0 autoexpand"#, "step"),
            (#"\pdffontexpand\A -5 9 10 autoexpand"#, "limits"),
            (#"\pdffontexpand\A 5 5 10 autoexpand"#, "limits"),
            (#"\global\setup"#, "global prefix"),
            (#"\let\e\pdffontexpand\setbox0=\vbox{\e\A 40 40 10 autoexpand}\pdffontexpand\A 30 30 10 autoexpand"#, "Conflicting"),
            (#"\pdffontexpand\A 40 40 10 \relax"#, "Pre-expanded"),
            (#"{\setup\relax}\pdffontexpand\font 40 30 10 autoexpand"#, "Conflicting"),
            (#"\setup\relax\pdfadjustspacing=2\parindent=0pt\noindent A$\alpha$V\par"#, "ordinary text")
        ] {
            let source = #"\font\A=cmr10 \A\def\setup{\pdffontexpand\A 40 40 10 autoexpand}"#
            XCTAssertThrowsError(try compile(source + body + #"\relax X\bye"#)) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(body) \(error)")
            }
        }
    }
}
