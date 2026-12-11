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
}
