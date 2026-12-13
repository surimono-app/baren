import XCTest
@testable import BarenCore

final class PGFRGBComponentsTests: XCTestCase {
    private let start = #"\special{ps: }\special{ps::[begin]}\special{ps:: pgfo}"#
    private let suspend = #"\special{ps:: pgfs}\special{ps::[end]}"#
    private let resume = #"\special{ps::[begin]}\special{ps:: pgfr}"#
    private let end = #"\special{ps:: pgfc}\special{ps::[end]}"#
    private func draw(_ commands: String) -> String { #"\special{ps:: "# + commands + "}" }
    private let line = "0 0 moveto 8 0 lineto pgfstr"
    private func compile(_ body: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "#
                + body + #"\end{document}"#], fontProfile: .computerModern,
            engineProfile: .dvi, readerLayout: reader)
    }
    private func color(_ r: Double, _ g: Double, _ b: Double) throws -> RGBComponents {
        try RGBComponents(red: r, green: g, blue: b)
    }

    func testFractionalPathUsesOriginalRealComponents() throws {
        let page = try compile("A" + start + draw(".25 .5 .75 setrgbcolor " + line) + end).pages[0]
        let path = try XCTUnwrap(page.paths?.first)
        XCTAssertEqual(path.rgbComponents, try color(0.25, 0.5, 0.75))
        XCTAssertEqual(path.rgb, 0x4080bf)
        XCTAssertNotEqual(path.rgbComponents, RGBComponents(packed: path.rgb!))
    }

    func testPostScriptDecimalUsesBinary32WithoutEightBitQuantization() throws {
        let path = try XCTUnwrap(compile(start + draw("1 .7 .4 setrgbcolor " + line) + end).pages[0].paths?.first)
        XCTAssertEqual(path.rgbComponents?.values, [1, Double(Float(0.7)), Double(Float(0.4))])
        XCTAssertEqual(path.rgb, 0xffb266)
    }

    func testBinaryPaletteOmitsNewFieldsAndRetainsLegacyProjection() throws {
        let body = start + draw("1 0 0 setrgbcolor " + line) + suspend
            + #"A\vrule width2pt height4pt"# + resume + end
        let result = try compile(body)
        XCTAssertNil(result.pages[0].paths?.first?.rgbComponents)
        XCTAssertTrue(result.pages[0].runs.allSatisfy { $0.fillRGBComponents == nil })
        XCTAssertTrue(result.pages[0].rules.allSatisfy { $0.fillRGBComponents == nil })
        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertFalse(json.contains("fillRGBComponents"))
        XCTAssertFalse(json.contains("rgbComponents"))
    }

    func testPreciseTextAndRuleColorRestoresAfterPGFTextAndPicture() throws {
        let body = #"\special{color rgb 0 0 1}A"# + start + draw(".25 .5 .75 setrgbcolor")
            + suspend + #"B\vrule width2pt height4pt\special{color push Red}C\special{color pop}"#
            + resume + draw(line) + end + "D"
        let page = try compile(body).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D"])
        XCTAssertEqual(page.runs.map(\.fillRGBComponents), [nil, try color(0.25, 0.5, 0.75), nil, nil])
        XCTAssertEqual(page.rules.map(\.fillRGBComponents), [try color(0.25, 0.5, 0.75)])
        XCTAssertEqual(page.paths?.first?.rgbComponents, try color(0.25, 0.5, 0.75))
        XCTAssertEqual(page.runs.last?.fillRGB, 0x0000ff)
    }

    func testSavedColorProceduresAndGraphicsStateRetainPrecision() throws {
        let body = start + draw("""
            .25 .5 .75 setrgbcolor save
            gsave /pgfsc{.5 0 .5 setrgbcolor}def grestore
            pgfsc \(line) restore \(line)
            """) + end
        let paths = try XCTUnwrap(compile(body).pages[0].paths)
        XCTAssertEqual(paths.map(\.rgbComponents), [try color(0.5, 0, 0.5), try color(0.25, 0.5, 0.75)])
    }

    func testCopiedAndDiscardedBoxesKeepTheirPhysicalColorEffects() throws {
        let picture = start + draw(".25 .5 .75 setrgbcolor " + line) + suspend + "B" + resume + end
        let page = try compile(#"\setbox0=\hbox{"# + picture + #"}A\copy0\kern12pt\box0C"#).pages[0]
        XCTAssertEqual(page.paths?.count, 2)
        XCTAssertEqual(page.paths?.map(\.rgbComponents), [try color(0.25, 0.5, 0.75), try color(0.25, 0.5, 0.75)])
        XCTAssertEqual(page.runs.map(\.fillRGBComponents), [nil, try color(0.25, 0.5, 0.75), try color(0.25, 0.5, 0.75), nil])
        let discarded = try compile(#"\setbox0=\hbox{"# + picture + "}A").pages[0]
        XCTAssertNil(discarded.paths)
        XCTAssertNil(discarded.runs.first?.fillRGBComponents)
    }

    func testNestedPictureAndPageResetRestoreExactParentInk() throws {
        let child = start + draw(".5 0 .5 setrgbcolor") + suspend + "C" + resume + end
        let parent = start + draw(".25 .5 .75 setrgbcolor") + suspend + "B" + child + "D" + resume + end
        let result = try compile("A" + parent + #"E\newpage F"#)
        XCTAssertEqual(result.pages[0].runs.map(\.text), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(result.pages[0].runs.map(\.fillRGBComponents),
            [nil, try color(0.25, 0.5, 0.75), try color(0.5, 0, 0.5), try color(0.25, 0.5, 0.75), nil])
        XCTAssertNil(result.pages[1].runs.first?.fillRGBComponents)
    }

    func testReaderScalingAndJSONRoundTripPreserveEveryPreciseInk() throws {
        let reader = ReaderPageLayout(paperWidthMM: 180, paperHeightMM: 240,
            marginsMM: .init(top: 20.25, right: 18.5, bottom: 22.75, left: 15.125), textScalePercent: 200)
        let body = start + draw(".25 .5 .75 setrgbcolor " + line) + suspend
            + #"A\vrule width2pt height4pt"# + resume + end
        let result = try compile(body, reader: reader)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(result))
        let expected = try color(0.25, 0.5, 0.75)
        XCTAssertEqual(decoded.pages[0].paths?.first?.rgbComponents, expected)
        XCTAssertEqual(decoded.pages[0].runs.first?.fillRGBComponents, expected)
        XCTAssertEqual(decoded.pages[0].rules.first?.fillRGBComponents, expected)
    }

    func testQuarterTurnPreservesPrecisePathTextAndRuleInk() throws {
        let body = #"\special{ps: gsave currentpoint currentpoint translate 90 neg rotate neg exch neg exch translate}"#
            + start + draw(".25 .5 .75 setrgbcolor " + line) + suspend
            + #"B\vrule width2pt height4pt"# + resume + end
            + #"\special{ps: currentpoint grestore moveto}"#
        let page = try compile(body).pages[0]
        let expected = try color(0.25, 0.5, 0.75)
        XCTAssertEqual(page.runs.first?.quarterTurns, .left)
        XCTAssertEqual(page.paths?.first?.rgbComponents, expected)
        XCTAssertEqual(page.runs.first?.fillRGBComponents, expected)
        XCTAssertEqual(page.rules.first?.fillRGBComponents, expected)
    }

    func testClassicDVIPreservesColorForTextOnlyPGFPicture() throws {
        let result = try compile(start + draw(".25 .5 .75 setrgbcolor")
            + suspend + #"A\vrule width2pt height4pt"# + resume + end)
        let bytes = try result.classicDVI()
        XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("color rgb 0.25 0.5 0.75"))
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("0.5019607843137255"))
    }

    func testClassicDVIRejectsInconsistentFallbackInsteadOfLosingPrecision() throws {
        let base = try compile("A")
        var page = base.pages[0]
        page.runs[0].fillRGB = 0
        page.runs[0].fillRGBComponents = try color(0.25, 0.5, 0.75)
        let changed = PageDocument(version: base.version, units: base.units, producer: base.producer,
            pages: [page], inputs: base.inputs, messages: base.messages)
        XCTAssertThrowsError(try changed.classicDVI()) {
            XCTAssertTrue(String(describing: $0).contains("packed projection"))
        }
    }

    func testMalformedPreciseColorJSONIsRejected() throws {
        for value in ["[]", "[0,1]", "[0,1,0,1]", "[-0.1,0,0]", "[0,0,1.1]", "[0,null,0]", "[0,\".5\",1]"] {
            XCTAssertThrowsError(try JSONDecoder().decode(RGBComponents.self, from: Data(value.utf8)), value)
        }
        XCTAssertThrowsError(try color(.infinity, 0, 0))
        XCTAssertThrowsError(try color(.nan, 0, 0))
        XCTAssertEqual(try color(-0.0, 0, 1).red.sign, .plus)
    }

    func testRawFractionalPostScriptIsPreciseOutsideAnActiveSection() throws {
        let raw = #"\special{ps: .25 .5 .75 setrgbcolor}"#
        let page = try compile("A" + raw + "B").pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGBComponents), [nil, try color(0.25, 0.5, 0.75)])
        XCTAssertThrowsError(try compile(start + raw + end)) {
            XCTAssertTrue(String(describing: $0).contains("active PGF section"))
        }
    }
}
