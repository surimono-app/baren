import Foundation
import XCTest
@testable import BarenCore

final class NFSSPickupTests: XCTestCase {
    private func compile(_ source: String) throws -> PageDocument {
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                    with: #"\documentclass{probe}"#),
            "probe.cls": initial
        ], fontProfile: .computerModern)
    }

    private func compare(_ filename: String, expected: [String], font: String) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nfss-pickup/" + filename + ".tex")
        let document = try compile(String(contentsOf: file, encoding: .utf8))
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, expected)
        XCTAssertEqual(document.pages.count, 1)
        let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text).joined(), "X")
        XCTAssertEqual(body.first?.texFont, font)
    }

    func testTwoPartAppendRunsBeforeSelectionEvenForCacheHits() throws {
        try compare("01-append", expected: [
            "PU:expected=yes", "PU:pre=1/0/cmr10/cmr10/inner",
            "PU:pre=2/1/cmr10/cmr9/inner", "PU:post=cmr9/outer",
            "PU:pre=3/1/cmr9/cmr9/inner", "PU:pre=4/1/cmr10/cmr9/inner",
            "PU:end=4/1/cmr9/outer"
        ], font: "cmr9")
    }

    func testExplicitPickupLoadsWithoutSelectingAndRestoresOuterKey() throws {
        try compare("02-public", expected: [
            "PU:afterload=cmr10/cmr9", "PU:loaded=1/cmr10/cmr9",
            "PU:hit=1/cmr10/cmr9", "PU:outside=1/cmr10/cmr10"
        ], font: "cmr10")
    }

    func testSavedAliasesAndIndependentNewFontWrapper() throws {
        try compare("03-request", expected: [
            "PU:key=9/1/1/cmr10/cmr9", "PU:key=12/2/2/cmr9/cmr12",
            "PU:key=9/3/2/cmr9/cmr9", "PU:end=3/3/cmr8"
        ], font: "cmr12")
    }

    func testSelectionHookSeesNewPhysicalFontBeforeBaselineUpdate() throws {
        try compare("04-order", expected: [
            "PU:pickup=cmr10/cmr9/12.0pt", "PU:hook=cmr9/12.0pt", "PU:after=cmr9/11.0pt"
        ], font: "cmr9")
    }

    func testGlobalKeyChangeMaskedByAnEqualLocalDefinitionSurvivesSelection() throws {
        try compare("05-outer-key", expected: ["PU:outer=changed"], font: "cmr10")
    }

    func testDeferredBoldMergeStillRunsPickupAfterShapeCheck() throws {
        try compare("06-series", expected: [
            "PU:expectednew=yes", "PU:pick=bx/n/10/cmr10/cmbx10", "PU:end=1/2/cmbx10/12.0pt"
        ], font: "cmbx10")
    }

    func testGroupAcquisitionRetainsGlobalSelectorButNotPhysicalSelection() throws {
        try compare("07-group-reselect", expected: [
            "PU:pick=m/n/12/cmr10/cmr12", "PU:pick=m/n/12/cmr10/cmr12", "PU:end=2/1/cmr12/14.0pt"
        ], font: "cmr12")
    }

    func testManualPreloadCannotBePromotedToARecordedBodyCache() throws {
        // The original selects cmr9 without another load. A public call
        // outside selectfont has no tracked acquisition in this adapter.
        for pickup in ["", #"\let\original\pickup@font \def\pickup@font{\original\relax}"#] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \begingroup
            \expandafter\def\expandafter\font@name\expandafter{\csname OT1/cmr/m/n/9\endcsname}
            \pickup@font
            \endgroup
            \let\loader\try@load@fontshape
            \def\try@load@fontshape{\relax\loader}
            \#(pickup)
            \fontsize{9}{11}\selectfont
            X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), pickup) {
                XCTAssertTrue(String(describing: $0).contains("redefined NFSS body font cache"), "\($0)")
            }
        }
    }

    func testPickupCannotReclaimAnOverwrittenSelector() throws {
        for size in ["9", "10"] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \let\original\pickup@font
            \def\pickup@font{\original
              \expandafter\let\expandafter\copied\font@name
              \global\expandafter\let\font@name\copied}
            \fontsize{\#(size)}{11}\selectfont
            \let\pickup@font\original
            X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), size) {
                XCTAssertTrue(String(describing: $0).contains("redefined NFSS body font cache"), "\($0)")
            }
        }
    }

    func testOnlyTheUnchangedRomanHyphenCharacterIsAccepted() throws {
        let source = #"""
        \documentclass{article}\makeatletter\begin{document}
        \hyphenchar\font=-1\relax X\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Hyphenchar assignment outside bounded"), "\($0)")
        }
    }

    func testMathSetupDoesNotSkipChangedPickup() throws {
        let source = #"""
        \documentclass{article}\makeatletter\begin{document}
        \let\original\pickup@font
        \def\pickup@font{\original\typeout{PU:math}}
        $x$
        \let\pickup@font\original
        \end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("unsupported: pickup@font"), "\($0)")
        }
    }

    func testUnpublishedMathSelectorsCannotTriggerANewBodyDefinition() throws {
        // With the stock article class the first formula defines both
        // roman selectors globally. The original retains M, not N.
        let optical = #"\DeclareMathSizes{10}{10}{7.5}{5}"#
        for (size, declaration) in [("7", ""), ("5", ""), ("7.5", optical), ("7", optical)] {
            let source = #"""
            \documentclass{article}\makeatletter
            \#(declaration)
            \begin{document}
            \noindent $x^2$%
            \gdef\marker{M}\let\orignew\define@newfont
            \def\define@newfont{\gdef\marker{N}\orignew}%
            {\fontsize{\#(size)}{9}\selectfont X}%
            \let\define@newfont\orignew
            \marker\end{document}
            """#
            XCTAssertThrowsError(try compile(source), size) {
                XCTAssertTrue(String(describing: $0).contains("unpublished math selector: OT1/cmr/m/n/" + size), "\($0)")
            }
        }
    }

    func testChangedPickupCannotSkipFirstMathAlphabetActivation() throws {
        for command in [#"\pickup@font"#, #"\define@newfont"#] {
            // The original invokes each helper three times for the first
            // independent alphabet load, but never on a same-size reuse.
            let source = #"""
            \documentclass{article}\makeatletter\newcount\picks
            \begin{document}
            \noindent $x^2$%
            \let\original\#(command)
            \def\#(command){\global\advance\picks1\relax\original}%
            $\mathbf{X}$%
            \let\#(command)\original
            \typeout{PU:after=\the\picks}
            Y\end{document}
            """#
            XCTAssertThrowsError(try compile(source), command) {
                XCTAssertTrue(String(describing: $0).contains("unsupported: " + command.dropFirst()), "\($0)")
            }
            let reuse = source.replacingOccurrences(of: "$x^2$", with: #"$\mathbf{x}$"#)
            let document = try compile(reuse)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, ["PU:after=0"])
        }
    }

    func testOrdinarySelectionsAndProvenTextCachesRemainAvailableAfterMath() throws {
        let source = #"""
        \documentclass{article}\makeatletter\newcount\loads
        \begin{document}
        \noindent $x^2$%
        {\fontsize{7}{9}\selectfont Z}%
        \let\orignew\define@newfont
        \def\define@newfont{\global\advance\loads1\relax\orignew}%
        {\fontsize{7}{9}\selectfont X}%
        \typeout{PU:hit=\the\loads}%
        {\fontsize{9}{11}\selectfont Y}%
        \typeout{PU:miss=\the\loads}%
        \let\define@newfont\orignew
        \end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, ["PU:hit=0", "PU:miss=1"])
    }

    func testPickupCannotChangeRequestOrSwallowContinuation() throws {
        for (change, message) in [
            (#"\def\f@size{12}"#, "Changing the request"),
            (#"\def\font@name{bad}"#, "Changing the font key"),
            (#"\selectfont"#, "Reentrant selectfont"),
            (#"\afterassignment\relax"#, "altered NFSS"),
            (#"\@gobble"#, "Inspecting an NFSS body acquisition continuation"),
            (#"\futurelet\look\relax"#, "Inspecting an NFSS body acquisition continuation")
        ] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \let\original\pickup@font
            \def\pickup@font{\original\#(change)}
            \fontsize{9}{11}\selectfont
            \let\pickup@font\original
            X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), change) {
                XCTAssertTrue(String(describing: $0).contains(message), "\(change): \($0)")
            }
        }
    }

    func testRunningPagePickupRemainsAnExplicitBoundary() throws {
        let source = #"""
        \documentclass{article}\makeatletter\begin{document}
        \let\original\pickup@font
        \def\pickup@font{\original\typeout{PU:page}}
        X\clearpage\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("redefined pickup@font during standard page output"), "\($0)")
        }
    }
}
