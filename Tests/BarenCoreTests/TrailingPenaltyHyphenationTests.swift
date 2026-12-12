import Foundation
import XCTest
@testable import BarenCore

final class TrailingPenaltyHyphenationTests: XCTestCase {
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{empty}
    """#

    private func lines(_ document: PageDocument) -> [String] {
        document.pages.flatMap { page in
            Dictionary(grouping: page.runs, by: \.ySP).sorted { $0.key < $1.key }
                .map { $0.value.map(\.text).joined() }
        }
    }

    private func penaltyDocument(_ penalty: Int, measure: Int, profile: BarenFontProfile) throws -> PageDocument {
        let source = #"\documentclass{probe}\parindent=0pt\textwidth="# + String(measure)
            + #"pt\pretolerance=-1\rightskip=0pt plus1fil\hyphenation{abc-def-ghi-jkl}"#
            + #"\begin{document}\noindent X abcdefghijkl\penalty"# + String(penalty)
            + #"\ Y\par\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                 fontProfile: profile)
    }

    func testTrailingPenaltyKeepsItsSignAfterAnUnbrokenHyphenationPass() throws {
        for profile in [BarenFontProfile.bundled, .computerModern] {
            for penalty in [-10_000, -50, 0, 50, 10_000] {
                let document = try penaltyDocument(penalty, measure: 200, profile: profile)
                // With infinite right stretch, a negative penalty selects
                // this break even though the complete paragraph fits.
                XCTAssertEqual(lines(document), penalty < 0 ? ["Xabcdefghijkl", "Y"] : ["XabcdefghijklY"],
                               "\(profile), penalty \(penalty)")
            }
        }
    }

    func testNobreakProtectsTheSuffixWithoutDisablingInternalHyphens() throws {
        for profile in [BarenFontProfile.bundled, .computerModern] {
            let protected = lines(try penaltyDocument(10_000, measure: 32, profile: profile))
            XCTAssertTrue(protected.contains { $0.contains("-") }, "\(profile)")
            XCTAssertTrue(try XCTUnwrap(protected.last).hasSuffix("jklY"), "\(profile)")
            XCTAssertEqual(protected.joined().replacingOccurrences(of: "-", with: ""), "XabcdefghijklY")

            let forced = lines(try penaltyDocument(-10_000, measure: 32, profile: profile))
            XCTAssertTrue(forced.contains { $0.contains("-") }, "\(profile)")
            XCTAssertEqual(forced.last, "Y", "\(profile)")
            XCTAssertTrue(forced.dropLast().last?.hasSuffix("jkl") == true, "\(profile)")
            XCTAssertEqual(forced.joined().replacingOccurrences(of: "-", with: ""), "XabcdefghijklY")
        }
    }

    func testReaderKeepsOriginalHyphenationBeforeShiftedNobreakBoxes() throws {
        let paragraph = #"""
        \noindent Alpha~\vbox{\moveright7.25pt\hbox{Shifted}\write16{CUSTOM-READER:shift=\number\count0}} beta gamma delta epsilon zeta eta theta. Alpha~\vbox{\moveleft2.125pt\hbox{Left}} beta gamma delta epsilon zeta eta theta.
        """# + " " + Array(repeating: "Alpha beta gamma delta epsilon zeta eta theta.", count: 6).joined(separator: " ")
            + #" \write16{CUSTOM-READER:write=1/\number\count0/\number\deadcycles}\par"#
        // These complete first-paragraph line choices were frozen by the
        // original pdfTeX Reader runs before this fix. In both failing
        // layouts the original breaks Al- / pha before the second box.
        let cases: [(Double, Double, Int, [String])] = [
            (105, 148, 200, [
                "AlphaShiftedbetagamma", "deltaepsilonzetaetatheta.Al-",
                "phaLeftbetagammadeltaep-", "silonzetaetatheta.Alphabeta",
                "gammadeltaepsilonzetaeta", "theta.Alphabetagammadelta",
                "epsilonzetaetatheta.Alpha", "betagammadeltaepsilonzeta",
                "etatheta.Alphabetagamma", "deltaepsilonzetaetatheta.Al-",
                "phabetagammadeltaepsilon", "zetaetatheta.Alphabetagamma",
                "deltaepsilonzetaetatheta."
            ]),
            (148, 210, 137, [
                "AlphaShiftedbetagammadeltaepsilonzetaetatheta.Al-",
                "phaLeftbetagammadeltaepsilonzetaetatheta.Alphabeta",
                "gammadeltaepsilonzetaetatheta.Alphabetagammadelta",
                "epsilonzetaetatheta.Alphabetagammadeltaepsilonzetaeta",
                "theta.Alphabetagammadeltaepsilonzetaetatheta.Alpha",
                "betagammadeltaepsilonzetaetatheta.Alphabetagamma",
                "deltaepsilonzetaetatheta."
            ])
        ]
        for customOutput in [false, true] {
            let output = customOutput ? #"\output{\@makecol\@outputpage\typeout{CUSTOM-READER:output}}"# : ""
            let source = #"""
            \documentclass{probe}\makeatletter
            \parindent=0pt\clubpenalty=0\widowpenalty=0
            \hoffset=7pt\voffset=-3pt
            \newtoks\SavedOutput\SavedOutput=\output
            """# + output + #"\begin{document}"# + paragraph
                + #"\newpage\output\SavedOutput\end{document}"#
            for (width, height, percent, expected) in cases {
                let reader = ReaderPageLayout(paperWidthMM: width, paperHeightMM: height,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: percent)
                let document = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                    maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
                let name = "\(width) mm, \(percent)%, custom=\(customOutput)"
                XCTAssertEqual(lines(document), expected, name)
                XCTAssertEqual(document.messages.filter { $0 == "CUSTOM-READER:shift=1" }.count, 1, name)
                XCTAssertEqual(document.messages.filter { $0 == "CUSTOM-READER:output" }.count, customOutput ? 1 : 0, name)
            }
        }
    }

    func testAutomaticHyphenationStopsAtExplicitKernAndKeepsTheSuffix() throws {
        for (width, suffix, expected, x) in [
            (37, #"\kern3pt Y"#, ["X", "abcdef-", "ghijklY"], 10_598_124),
            (37, #"\kern-2pt Y"#, ["X", "abcdef-", "ghijklY"], 10_270_444),
            (37, #"\kern3pt\kern-1pt Y"#, ["X", "abcdef-", "ghijklY"], 10_532_588),
            (37, #".\kern3pt{\itshape Y}"#, ["Xabc-", "defghi-", "jkl.Y"], 9_906_353),
            (200, #"\kern3pt Y"#, ["XabcdefghijklY"], 13_164_956)
        ] {
            let source = #"""
            \documentclass{probe}\textwidth=\#(width)pt
            \pretolerance=-1\rightskip=0pt plus 1fil\hyphenation{abc-def-ghi-jkl}
            \begin{document}\noindent X abcdefghijkl\#(suffix)\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern)
            XCTAssertEqual(lines(doc), expected, suffix)
            XCTAssertEqual(doc.pages.first?.runs.last?.xSP, Int64(x), suffix)
        }
    }

    func testHyphenatedItalicHeadingPreservesTheFollowingRomanText() throws {
        let source = #"""
        \documentclass{probe}\textwidth=148pt
        \pretolerance=-1\tolerance=9999
        \begin{document}
        \noindent{\fontsize{8}{10}\selectfont {\itshape 2020 Mathematics Subject Classification.}\enspace Primary 05B45\par}
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                    fontProfile: .computerModern)
        XCTAssertEqual(lines(doc), ["2020MathematicsSubjectClassifica-", "tion.Primary05B45"])
        let runs = try XCTUnwrap(doc.pages.first).runs
        let hyphen = try XCTUnwrap(runs.first { $0.text == "-" })
        XCTAssertEqual(hyphen.texFont, "cmti8")
        XCTAssertEqual(hyphen.xSP, 18_297_505)
        XCTAssertEqual(runs.last?.texFont, "cmr8")
        XCTAssertEqual(runs.last?.xSP, 13_634_313)
    }

    func testHyphenationCollectsLettersOnlyInTheInitialFontInstance() throws {
        for (word, expected, tailFont, tailX) in [
            (#"{\itshape abcdefghijkl},"#, ["X", "abcdef-", "ghijkl,"], "cmr10", 10_306_837),
            (#"abcdefghijkl{\itshape Y}"#, ["X", "abcdef-", "ghijklY"], "cmti10", 10_401_516),
            (#"abcdefghijkl{\fontsize{9}{10}\selectfont Y}"#, ["X", "abcdef-", "ghijklY"], "cmr9", 10_401_516),
            (#"abcd{\itshape efghijkl}"#, ["X", "abcdefghijkl"], "cmti10", 12_007_133),
            (#"abcdef{\itshape ghijkl}"#, ["Xabc-", "defghijkl"], "cmti10", 10_994_968),
            (#"{\itshape abcdefghijkl},\kern2pt{\bfseries Y}"#, ["X", "abcdef-", "ghijkl,Y"], "cmbx10", 10_619_954),
            (#"{\itshape abcdefghijkl}ff,"#, ["X", "abcdef-", "ghijklff,"], "cmr10", 10_689_132),
            (#"abcdefghijkl\hbox{,}"#, ["X", "abcdefghijkl,"], "cmr10", 12_258_374)
        ] {
            let source = #"""
            \documentclass{probe}\textwidth=37pt
            \pretolerance=-1\rightskip=0pt plus 1fil\hyphenation{abc-def-ghi-jkl abc-def}
            \begin{document}\noindent X \#(word)\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern)
            XCTAssertEqual(lines(doc), expected, word)
            let tail = try XCTUnwrap(doc.pages.first?.runs.last)
            XCTAssertEqual(tail.texFont, tailFont, word)
            XCTAssertEqual(tail.xSP, Int64(tailX), word)
        }
    }
}
