import XCTest
@testable import BarenCore

final class MathLabelTests: XCTestCase {
    // Reference positions from a zero-ink special immediately before
    // each label in 10pt article. Compare with the unmarked DVI as well.
    private func compile(_ body: String, settings: String = "",
                         profile: BarenEngineProfile = .dvi) throws -> CompilationOutput {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=118pt
        \oddsidemargin=62pt\evensidemargin=\oddsidemargin
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt\arraycolsep=5pt
        \abovedisplayskip=10pt plus2pt minus5pt\abovedisplayshortskip=0pt plus3pt
        \belowdisplayskip=\abovedisplayskip\belowdisplayshortskip=6pt plus3pt minus3pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        let input = #"""
        \documentclass{probe}
        \def\L#1{\noindent#1\strut\par}
        \#(settings)
        \begin{document}
        \#(body)
        \L{Z}\end{document}
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "probe.cls": cls],
                                        maxPasses: 1, fontProfile: .computerModern, engineProfile: profile)
    }

    func testEquationLabelStaysAtItsPositionInsideTheFormula() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (math, x) in [(#"\label{eq}x+y=z"#, 18_740_592), (#"x+\label{eq}y=z"#, 19_770_506),
                              (#"x+y=z\label{eq}"#, 21_468_366)] {
                let result = try compile(#"\L{A}\begin{equation}"# + math + #"\end{equation}"#, profile: profile)
                let anchors = result.document.pages.flatMap(\.anchors)
                XCTAssertEqual(anchors.map(\.id), ["eq"])
                XCTAssertEqual(anchors.map(\.xSP), [Int64(x)])
                XCTAssertEqual(anchors.map(\.ySP), [10_437_919])
                XCTAssertEqual(result.auxiliary.files["main.aux"], "\\newlabel{eq}{{1}{1}{}{equation.1}{}}\n")
            }
        }
    }

    func testScriptWritesFollowBoxOrderAndNotScanOrder() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let out = try compile(#"\noindent A$x_{a\label{low}}^{b\label{high}}+y=z$B\par"#, profile: profile)
            let anchors = out.document.pages.flatMap(\.anchors)
            XCTAssertEqual(anchors.map(\.id), ["high", "low"])
            XCTAssertEqual(anchors.map(\.xSP), [9_896_064, 9_949_868])
            XCTAssertEqual(anchors.map(\.ySP), [8_627_230, 9_027_071])
            XCTAssertEqual(out.auxiliary.files["main.aux"],
                           "\\newlabel{high}{{}{1}{}{}{}}\n\\newlabel{low}{{}{1}{}{}{}}\n")
        }
    }

    func testChoiceAndUnusedBoxesOnlyWriteSelectedLabels() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let out = try compile(#"\noindent A$\mathchoice{D\label{unused}}{T\label{b}}{S\label{other}}{X}$B\label{unused}\par"#, profile: profile)
            XCTAssertEqual(out.document.pages.flatMap(\.anchors).map(\.id), ["b", "unused"])
            XCTAssertEqual(out.auxiliary.files["main.aux"],
                           "\\newlabel{b}{{}{1}{}{}{}}\n\\newlabel{unused}{{}{1}{}{}{}}\n")
            let same = try compile(#"\noindent A$\mathchoice{D\label{a}}{T\label{a}}{S\label{a}}{X\label{a}}$B\par"#, profile: profile)
            XCTAssertEqual(same.document.pages.flatMap(\.anchors).map(\.xSP), [9_765_039])
            XCTAssertEqual(same.document.messages, [])
            XCTAssertEqual(same.auxiliary.files["main.aux"], "\\newlabel{a}{{}{1}{}{}{}}\n")
            let unused = try compile(#"\setbox0=\hbox{$x+\label{unused}y$}\noindent A\label{unused}B\par"#, profile: profile)
            XCTAssertEqual(unused.document.pages.flatMap(\.anchors).map(\.xSP), [9_291_040])
            XCTAssertEqual(unused.auxiliary.files["main.aux"], "\\newlabel{unused}{{}{1}{}{}{}}\n")
        }
    }

    func testLabelHookExecutesOnceAndNoFilesStillKeepsTheDestination() throws {
        let out = try compile(#"\noindent A$x+y\label{a}$B\par"#, settings: #"\AddToHook{label}{\typeout{PFX:H}}"#)
        XCTAssertEqual(out.document.messages.filter { $0 == "PFX:H" }.count, 1)
        XCTAssertEqual(out.document.pages.flatMap(\.anchors).map(\.xSP), [10_811_410])
        XCTAssertEqual(out.auxiliary.files["main.aux"], "\\newlabel{a}{{}{1}{}{}{}}\n")
        let plain = try compile(#"\L{A}\begin{equation}x=y\label{eq}\end{equation}"#, settings: #"\nofiles"#)
        XCTAssertEqual(plain.document.pages.flatMap(\.anchors).map(\.xSP), [20_901_072])
        XCTAssertNil(plain.auxiliary.files["main.aux"])
    }

    func testLabelsFollowTheTwoRowsOfAnArray() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let out = try compile(#"\noindent A$\begin{array}{cc}x\label{x}&a\\y&b\label{b}\end{array}$B\par"#,
                                  profile: profile)
            let anchors = out.document.pages.flatMap(\.anchors)
            XCTAssertEqual(anchors.map(\.id), ["x", "b"])
            XCTAssertEqual(anchors.map(\.xSP), [9_993_276, 10_962_473])
            XCTAssertEqual(anchors.map(\.ySP), [8_760_195, 9_546_627])
            XCTAssertEqual(out.auxiliary.files["main.aux"],
                           "\\newlabel{x}{{}{1}{}{}{}}\n\\newlabel{b}{{}{1}{}{}{}}\n")
        }
    }

    func testReprintingABoxCannotSilentlyLoseADuplicateDestination() {
        XCTAssertThrowsError(try compile(#"\setbox0=\hbox{$x\label{k}$}\noindent\copy0\box0\par"#)) { error in
            XCTAssertTrue(String(describing: error).contains("duplicate anchor"), String(describing: error))
        }
    }
}
