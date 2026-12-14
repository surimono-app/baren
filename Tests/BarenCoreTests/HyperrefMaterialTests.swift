import Foundation
import XCTest
@testable import BarenCore

final class HyperrefMaterialTests: XCTestCase {
    private func compile(_ body: String, profile: BarenEngineProfile = .dvi,
                         layout: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = #"""
        \documentclass{proof}\pagestyle{empty}
        \def\setup{\special{\#(DVIHyperrefSpecial.prolog)}}
        \def\hs{\special{ps:SDict begin H.S end}}
        \def\ha{\special{ps:SDict begin 12 H.A end}}
        \def\hr{\special{ps:SDict begin H.R end}}
        \def\dest#1{\special{ps:SDict begin [/View [/XYZ H.V]/Dest (#1) cvn /DEST pdfmark end}}
        \def\ptarget#1{\hs\ha\dest{#1}}
        \begin{document}\#(body)\end{document}
        """#
        let format = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "proof.cls": format],
                                        fontProfile: .computerModern, engineProfile: profile, readerLayout: layout).document
    }

    func testFormulaDestinationsAreResolvedInTheShippedListOnly() throws {
        let doc = try compile(#"\setup\noindent A$a\mathchoice{\ptarget{omit}}{\ptarget{eq}}{}{}=b$C"#)
        let target = try XCTUnwrap(doc.dviHyperrefDestinations?.first)
        XCTAssertEqual(doc.dviHyperrefDestinations?.count, 1)
        XCTAssertEqual(target.nameHex, "6571")
        let markers = doc.pages[0].rules.filter { $0.dviHyperref?.kind == .start }
        let start = try XCTUnwrap(markers.first)
        XCTAssertEqual(markers.count, 1)
        let a = try XCTUnwrap(doc.pages[0].runs.first { $0.text == "a" })
        let equal = try XCTUnwrap(doc.pages[0].runs.first { $0.text == "=" })
        XCTAssertEqual(start.xSP, a.xSP + a.advanceSP)
        XCTAssertEqual(start.ySP, a.ySP)
        XCTAssertLessThan(start.xSP, equal.xSP)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(doc))
        XCTAssertEqual(try decoded.classicDVI(), try doc.classicDVI())
    }

    func testNestedBoxesRestoreTheCursorBeforeTheNextDestination() throws {
        for material in [
            #"\noindent F\hbox{ii\hbox{iiiiii\ptarget{inner}iiiiii}\ptarget{after}iiii}\ptarget{end}X"#,
            #"\setbox1=\hbox{iiiiii\ptarget{inner}iiiiii}\setbox2=\hbox{ii\copy1\ptarget{after}iiii}\noindent F\box2\ptarget{end}X"#
        ] {
            let doc = try compile(#"\setup"# + material)
            let names = try XCTUnwrap(doc.dviHyperrefDestinations)
            XCTAssertEqual(names.count, 3)
            // The flattened list produces 179.320953 here.
            let after = try XCTUnwrap(names.first { $0.nameHex == "6166746572" })
            XCTAssertEqual(after.xBP, 179.441391)
            XCTAssertEqual(after.yBP, 716.894531)
            let spans = try XCTUnwrap(doc.pages.first?.dviBoxRanges)
            XCTAssertEqual(spans.count, 2)
            XCTAssertLessThan(spans[0].first, spans[1].first)
            XCTAssertGreaterThan(spans[0].last, spans[1].last)
            let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(doc))
            XCTAssertEqual(try decoded.classicDVI(), try doc.classicDVI())
        }
    }

    func testOnlyNestedBoxRemainsAfterUnboxing() throws {
        let doc = try compile(#"\setup\setbox1=\hbox{ii\hbox{iii\ptarget{a}}}\noindent F\unhbox1\ptarget{b}"#)
        XCTAssertEqual(doc.pages.first?.dviBoxRanges, [DVIBoxRange(first: 4, last: 9)])
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.xBP), [154.387787, 154.387787])
        let discarded = try compile(#"\setup\setbox0=\hbox{\ptarget{x}}\noindent X"#)
        XCTAssertEqual(discarded.dviHyperrefDestinations, [])
        _ = try discarded.classicDVI()
    }

    func testColorChangesDoNotSplitBoxesOrPaintTheirPositionMarkers() throws {
        let doc = try compile(#"""
        \setup\noindent X\special{color push rgb 0 0 1}%
        \hbox{ii\special{color push rgb 1 0 0}i\special{color pop}iii\ptarget{test}i}%
        \special{color pop}\ptarget{outer}X
        """#)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(page.dviBoxRanges?.count, 1)
        XCTAssertEqual(page.runs.map(\.fillRGB), [nil, 255, 255, 0xff0000, 255, 255, 255, 255, nil])
        XCTAssertTrue(page.rules.allSatisfy { $0.fillRGB == nil })
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.xBP), [160.89209, 158.12175])
        _ = try doc.classicDVI()
    }

    func testRepeatedMathDestinationUsesTheLastShippedCopy() throws {
        let doc = try compile(#"\setup\setbox0=\hbox{$x\ptarget{eq}$}\noindent\copy0\newpage\noindent\box0"#)
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.page), [2])
        for page in doc.pages {
            XCTAssertEqual(page.rules.filter { $0.dviHyperref?.kind == .destination }.count, 1)
        }
    }

    func testOnlyShippedInstructionsCountAndTheLastByteNameWins() throws {
        let doc = try compile(#"""
        \setbox0=\hbox{\ptarget{discard}}\setbox0=\hbox{\ptarget{used}X}
        \noindent\copy0\newpage\noindent\kern40pt\copy0\box0\setup
        """#)
        let values = try XCTUnwrap(doc.dviHyperrefDestinations)
        XCTAssertEqual(values.map(\.nameHex), ["75736564"])
        XCTAssertEqual(values.first?.page, 2)
        let specials = doc.pages.flatMap { $0.rules.compactMap(\.dviHyperref) }
        XCTAssertEqual(specials.filter { $0.kind == .destination }.count, 3)
        XCTAssertEqual(specials.filter { $0.kind == .prolog }.count, 1)
        XCTAssertTrue(specials.allSatisfy { $0.source.file == "main.tex" })
        let empty = try compile(#"\setbox0=\hbox{\setup\ptarget{x}}\noindent X"#)
        XCTAssertNil(empty.dviHyperrefDestinations)
        XCTAssertNil(empty.dviHyperrefDefaultA4)
        XCTAssertNil(empty.pages.first?.dviBoxRanges)
    }

    func testVerticalSplitAndUnboxingPreservePhysicalOrder() throws {
        let doc = try compile(#"""
        \setup\setbox0=\vbox{\hbox{A\ptarget{first}}\penalty-10000\ptarget{second}\hbox{B\ptarget{third}}}
        \setbox1=\vsplit0 to 16pt\box1\newpage\unvbox0\ptarget{after}Z
        """#)
        XCTAssertEqual(doc.pages.count, 2)
        let values = try XCTUnwrap(doc.dviHyperrefDestinations)
        XCTAssertEqual(values.map(\.page), [2, 1, 2, 2])
        let last = try XCTUnwrap(doc.pages.last)
        let b = try XCTUnwrap(last.runs.first { $0.text == "B" })
        let z = try XCTUnwrap(last.runs.first { $0.text == "Z" })
        XCTAssertEqual(z.ySP - b.ySP, 786_432)
        XCTAssertNoThrow(try doc.classicDVI())
    }

    func testReaderMapsAbsolutePositionsBeforeResolvingTheDriver() throws {
        var horizontal = Set<Double>()
        for scale in [80, 137, 200] {
            let frame = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                marginsMM: .init(top: 6.25, right: 8.5, bottom: 9.75, left: 7.125), textScalePercent: scale)
            let doc = try compile(#"\setup\noindent A\kern10pt\ptarget{point}B"#, layout: frame)
            let value = try XCTUnwrap(doc.dviHyperrefDestinations?.first)
            XCTAssertEqual(value.nameHex, "706f696e74")
            XCTAssertNil(doc.dviHyperrefDefaultA4)
            let rules = try XCTUnwrap(doc.pages.first?.rules)
            XCTAssertEqual(rules.compactMap(\.dviHyperref).first { $0.kind == .anchor }?.operand, 12)
            horizontal.insert(value.xBP)
            XCTAssertNoThrow(try doc.classicDVI())
        }
        XCTAssertEqual(horizontal.count, 3)
    }

    func testInvalidLifetimesUnsupportedEffectsAndProfilesStop() throws {
        for input in [#"\setbox0=\hbox{\setup}\noindent X\ptarget{unshipped}"#,
                      #"\setup\noindent X\hs\dest{missing}"#,
                      #"\setup\noindent X\hs\newpage Y\ha\dest{cross}"#,
                      #"\setup\noindent X\special{ps:SDict begin 12 H.L end}"#,
                      #"\setup\noindent X\special{ps:SDict begin [/View [/Fit]/Dest (x) cvn /DEST pdfmark end}"#,
                      #"\setup\hbox to 30pt{\leaders\hbox{\ptarget{x}X}\hfil}"#,
                      #"\setup\hbox to 30pt{\leaders\hbox{$\ptarget{x}X$}\hfil}"#,
                      #"\setup\vbox to 30pt{\leaders\hbox{$\ptarget{x}X$}\vfil}"#,
                      #"\setup\vbox to 30pt{\leaders\hbox{\ptarget{x}X}\vfil}"#] {
            XCTAssertThrowsError(try compile(input), input)
        }
        for profile in [BarenEngineProfile.standard, .pdfTeX] {
            XCTAssertThrowsError(try compile(#"\setup\noindent X\ptarget{x}"#, profile: profile))
        }
    }
}
