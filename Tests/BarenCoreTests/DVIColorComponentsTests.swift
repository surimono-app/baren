import Foundation
import XCTest
@testable import BarenCore

final class DVIColorComponentsTests: XCTestCase {
    private let start = #"\special{ps: }\special{ps::[begin]}\special{ps:: pgfo}"#
    private let suspend = #"\special{ps:: pgfs}\special{ps::[end]}"#
    private let resume = #"\special{ps::[begin]}\special{ps:: pgfr}"#
    private let end = #"\special{ps:: pgfc}\special{ps::[end]}"#
    private let line = #"\special{ps:: 0 0 moveto 8 0 lineto pgfstr}"#

    private func color(_ r: Double, _ g: Double, _ b: Double) throws -> RGBComponents {
        try RGBComponents(red: Double(Float(r)), green: Double(Float(g)), blue: Double(Float(b)))
    }

    private func compile(_ body: String, reader: ReaderPageLayout? = nil,
                         profile: BarenEngineProfile = .dvi) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "#
                + body + #"\end{document}"#], fontProfile: .computerModern,
            engineProfile: profile, readerLayout: reader)
    }

    func testOrdinaryRGBAndGrayKeepDriverRealPrecision() throws {
        for (payload, expected) in [
            ("color rgb 1 .7 .4", try color(1, 0.7, 0.4)),
            ("color gray .5", try color(0.5, 0.5, 0.5)),
            ("color rgb .60000001 .0000001 .49999999", try color(0.60000001, 0.0000001, 0.49999999)),
        ] {
            let page = try compile("\\special{" + payload + "}A\\vrule width2pt height4pt").pages[0]
            XCTAssertEqual(page.runs.first?.fillRGBComponents, expected)
            XCTAssertEqual(page.rules.first?.fillRGBComponents, expected)
            XCTAssertEqual(page.runs.first?.fillRGB, expected.packed)
        }
    }

    func testNestedStackAndDirectSetRestoreUnquantizedInk() throws {
        let page = try compile(#"\special{color rgb .1 .2 .3}A\special{color push rgb .5 .25 .75}B\special{color push Red}C\special{color pop}D\special{color pop}E"#).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(page.runs.map(\.fillRGBComponents),
            [try color(0.1, 0.2, 0.3), try color(0.5, 0.25, 0.75), nil,
             try color(0.5, 0.25, 0.75), try color(0.1, 0.2, 0.3)])
    }

    func testCopiedConsumedAndDiscardedBoxesApplyColorOnlyAtUse() throws {
        let page = try compile(#"\setbox0=\hbox{\special{color push rgb .5 .25 .75}B\special{color pop}}\setbox1=\hbox{\special{color rgb .9 .8 .7}X}\special{color rgb .1 .2 .3}A\copy0 C\box0 D"#).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "B", "D"])
        XCTAssertEqual(page.runs.map(\.fillRGBComponents),
            [try color(0.1, 0.2, 0.3), try color(0.5, 0.25, 0.75), try color(0.1, 0.2, 0.3),
             try color(0.5, 0.25, 0.75), try color(0.1, 0.2, 0.3)])
    }

    func testLogicalInkSurvivesPageWithoutColorSpecials() throws {
        let pages = try compile(#"\special{color rgb .1 .2 .3}A\newpage B"#).pages
        XCTAssertEqual(pages.count, 2)
        for page in pages { XCTAssertEqual(page.runs.first?.fillRGBComponents, try color(0.1, 0.2, 0.3)) }
    }

    func testCarriedColorOnlyPrefixKeepsBothGlobalAndPushedComponents() throws {
        let source = #"\documentclass{baren}\pagestyle{empty}\textheight=20pt\begin{document}\noindent A\par\vskip0pt plus1fil\penalty-300\special{color rgb .25 .5 .75}\special{color push gray .5}\write16{BAREN-CARRY:retained}\vskip100pt\penalty0\noindent B\special{color pop}C\special{color rgb 0 0 0}D\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "BCD"])
        let second = try XCTUnwrap(document.pages.dropFirst().first)
        XCTAssertEqual(second.runs.map(\.fillRGBComponents),
                       [try color(0.5, 0.5, 0.5), try color(0.25, 0.5, 0.75), nil])
        XCTAssertEqual(document.messages.filter { $0 == "BAREN-CARRY:retained" }.count, 1)
    }

    func testNewPGFPictureSelectsBlackAndRestoresPrecisePageStartInk() throws {
        let pages = try compile(#"\special{color rgb .5 0 .5}A\newpage B"# + start + line + end + "C").pages
        XCTAssertEqual(pages.count, 2)
        let page = try XCTUnwrap(pages.last)
        let path = try XCTUnwrap(page.paths?.first)
        XCTAssertNil(path.rgbComponents)
        XCTAssertNil(path.rgb)
        XCTAssertEqual(page.runs.map(\.fillRGBComponents),
                       [try color(0.5, 0, 0.5), try color(0.5, 0, 0.5)])
    }

    func testOrdinaryColorReassertsInkAfterPGFChangeEvenWhenValueRepeats() throws {
        let body = #"\special{color rgb .5 0 .5}"# + start + line
            + #"\special{ps:: 0 1 0 setrgbcolor}"# + line
            + #"\special{color rgb .5 0 .5}"# + line + end
        let paths = try XCTUnwrap(compile(body).pages[0].paths)
        XCTAssertEqual(paths.map(\.rgbComponents), [nil, nil, try color(0.5, 0, 0.5)])
        XCTAssertEqual(paths.map(\.rgb), [nil, 0x00ff00, 0x800080])
    }

    func testTextBoxGraphicsStateAndLogicalStackRemainDistinct() throws {
        let body = #"\special{color rgb .5 0 .5}A"# + start
            + #"\special{ps:: .25 .5 .75 setrgbcolor}"# + suspend
            + #"B\special{color push rgb .1 .2 .3}C\special{color pop}D"#
            + resume + line + end + "E"
        let page = try compile(body).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(page.runs.map(\.fillRGBComponents),
            [try color(0.5, 0, 0.5), try color(0.25, 0.5, 0.75), try color(0.1, 0.2, 0.3),
             try color(0.5, 0, 0.5), try color(0.5, 0, 0.5)])
        XCTAssertEqual(page.paths?.first?.rgbComponents, try color(0.25, 0.5, 0.75))
    }

    func testRawPostScriptResetRestoresPreciseLogicalInkOnNextPage() throws {
        let pages = try compile(#"\special{color rgb .1 .2 .3}A\special{ps: 0 setgray}B\newpage C"#).pages
        XCTAssertEqual(pages[0].runs.map(\.fillRGBComponents), [try color(0.1, 0.2, 0.3), nil])
        XCTAssertEqual(pages[0].runs.last?.fillRGB, 0)
        XCTAssertEqual(pages[1].runs.first?.fillRGBComponents, try color(0.1, 0.2, 0.3))
    }

    func testClassicDVIAndJSONPreservePreciseOrdinaryColor() throws {
        let result = try compile(#"\special{color rgb .25 .5 .75}A\vrule width2pt height4pt"#)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(result))
        XCTAssertEqual(decoded.pages[0].runs.first?.fillRGBComponents, try color(0.25, 0.5, 0.75))
        XCTAssertEqual(decoded.pages[0].rules.first?.fillRGBComponents, try color(0.25, 0.5, 0.75))
        let bytes = String(decoding: try decoded.classicDVI(), as: UTF8.self)
        XCTAssertTrue(bytes.contains("color rgb 0.25 0.5 0.75"))
        XCTAssertFalse(bytes.contains("0.5019607843137255"))
        XCTAssertTrue(decoded.pages.flatMap { $0.paintOrder ?? [] }.allSatisfy { ["run", "rule"].contains($0.kind) })
    }

    func testReaderAndQuarterTurnKeepPreciseOrdinaryInk() throws {
        let reader = ReaderPageLayout(paperWidthMM: 180, paperHeightMM: 240,
            marginsMM: .init(top: 20.25, right: 18.5, bottom: 22.75, left: 15.125), textScalePercent: 200)
        let body = #"\special{color rgb .25 .5 .75}\special{ps: gsave currentpoint currentpoint translate 90 neg rotate neg exch neg exch translate}A\vrule width2pt height4pt\special{ps: currentpoint grestore moveto}"#
        let page = try compile(body, reader: reader).pages[0]
        XCTAssertEqual(page.runs.first?.quarterTurns, .left)
        XCTAssertEqual(page.runs.first?.fillRGBComponents, try color(0.25, 0.5, 0.75))
        XCTAssertEqual(page.rules.first?.fillRGBComponents, try color(0.25, 0.5, 0.75))
    }

    func testFractionalDefaultInkIsRetainedForRunningFolio() throws {
        let result = try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\usepackage{color}\pagestyle{plain}\begin{document}A\newpage B\end{document}"#,
            "color.sty": #"\ProvidesPackage{color}\def\default@color{rgb .25 .5 .75}"#,
        ], fontProfile: .computerModern)
        let folios = result.pages.flatMap(\.runs).filter { $0.role == "footer" }
        XCTAssertEqual(folios.count, 2)
        XCTAssertTrue(folios.allSatisfy { $0.fillRGBComponents == (try? color(0.25, 0.5, 0.75)) })
        XCTAssertTrue(result.pages.flatMap(\.runs).filter { $0.text == "A" || $0.text == "B" }.allSatisfy { $0.fillRGB == nil })
    }

    func testBinaryPaletteAndExistingModelBoundariesRemainExplicit() throws {
        let result = try compile(#"\special{color push rgb 1 0 0}A\special{color pop}B"#)
        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertFalse(json.contains("fillRGBComponents"))
        XCTAssertEqual(DVIColorSpecial.parse("color push cmyk 0 0 .25 0"), .push(0xffffbf))
        XCTAssertEqual(DVIColorSpecial.parse("color push hsb .5 1 1"), .push(0x00ffff))
        for payload in ["color rgb -0.1 0 0", "color rgb 0 1.1 0", "color gray nan", "color gray inf",
                        "color rgb 0 0", "color rgb 0 0 0 0", "color pop red", "ps: .5 0 .5 setrgbcolor 1"] {
            XCTAssertNil(DVIColorSpecial.parse(payload), payload)
        }
    }

    func testDecimalPostScriptInCarriedPrefixKeepsItsPhysicalInk() throws {
        let source = #"\documentclass{baren}\pagestyle{empty}\textheight=20pt\begin{document}\noindent A\par\vskip0pt plus1fil\penalty-300\special{ps: 0.2 0.4 0.6 setrgbcolor}\write16{BAREN-RAW:retained}\vskip100pt\penalty0\noindent B\special{color rgb 0 0 0}C\end{document}"#
        for profile in [BarenEngineProfile.dvi, .standard] {
            let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                            fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "BC"])
            let second = try XCTUnwrap(document.pages.dropFirst().first)
            let raw = try color(Double(Float(0.2)), Double(Float(0.4)), Double(Float(0.6)))
            XCTAssertEqual(second.runs.map(\.fillRGBComponents), [profile == .dvi ? raw : nil, nil])
            XCTAssertEqual(document.messages.filter { $0 == "BAREN-RAW:retained" }.count, 1)
        }
    }

    func testGlobalColorChangesInsidePushedScopesAreExplicitBoundaries() throws {
        for color in ["rgb .1 .2 .3", "Blue"] {
            XCTAssertThrowsError(try compile("\\special{color push Red}A\\special{color " + color + "}B")) {
                XCTAssertTrue(String(describing: $0).contains(
                    "A global DVI color change inside a pushed color scope is unsupported"))
            }
        }
    }

    func testTransientPaintInkHasValueEqualityAndIsNeverExported() throws {
        let first = PaintStep(kind: "colorSet", index: 0x4080bf, ink: try color(0.25, 0.5, 0.75))
        let same = PaintStep(kind: "colorSet", index: 0x4080bf, ink: try color(0.25, 0.5, 0.75))
        let different = PaintStep(kind: "colorSet", index: 0x4080bf, ink: try color(0.25001, 0.5, 0.75))
        XCTAssertEqual(first, same)
        XCTAssertNotEqual(first, different)
        XCTAssertEqual(first.rebased(runs: 7, rules: 9), first)
        let data = try JSONEncoder().encode(first)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["kind", "index"])
        XCTAssertNil(try JSONDecoder().decode(PaintStep.self, from: data).ink)
    }
}
