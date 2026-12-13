import XCTest
@testable import BarenCore

final class PostScriptRGBTests: XCTestCase {
    private let blue = #"\special{ps: 0 0 1 setrgbcolor}"#
    private let start = #"\special{ps: }\special{ps::[begin]}\special{ps:: pgfo}"#
    private let suspend = #"\special{ps:: pgfs}\special{ps::[end]}"#
    private let resume = #"\special{ps::[begin]}\special{ps:: pgfr}"#
    private let end = #"\special{ps:: pgfc}\special{ps::[end]}"#
    private func draw(_ body: String) -> String { #"\special{ps:: "# + body + "}" }
    private func compile(_ body: String, profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "#
                + body + #"\end{document}"#], fontProfile: .computerModern,
            engineProfile: profile, readerLayout: reader)
    }

    func testAllEightBinaryRGBColorsKeepExactInk() throws {
        let triples = ["0 0 0", "1 0 0", "0 1 0", "0 0 1", "0 1 1", "1 0 1", "1 1 0", "1 1 1"]
        let inks = [0, 0xff0000, 0x00ff00, 0x0000ff, 0x00ffff, 0xff00ff, 0xffff00, 0xffffff]
        let body = zip(triples, "ABCDEFGH").map { #"\special{ps: "# + $0 + " setrgbcolor}" + String($1) }.joined()
        let page = try compile(body).pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGB), inks.map(Optional.some))
        XCTAssertEqual(page.runs.map(\.text).joined(), "ABCDEFGH")
        XCTAssertTrue(page.paintOrder?.allSatisfy { $0.kind == "run" } == true)
    }

    func testRawRGBKeepsTheLogicalStackAndRulesInPhysicalOrder() throws {
        let page = try compile(#"\special{color rgb 0 0 0}\special{color push rgb 1 0 0}A"# + blue
            + #"B\vrule width4pt height6pt depth0pt\special{color push rgb 0 1 0}C"#
            + #"\special{color pop}D\special{color pop}E"#).pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0x0000ff, 0x00ff00, 0xff0000, 0])
        XCTAssertEqual(page.rules.map(\.fillRGB), [0x0000ff])
        XCTAssertEqual(page.paintOrder?.map(\.kind), ["run", "run", "rule", "run", "run", "run"])
    }

    func testRepeatingTheLogicalColorOverridesAnInterveningRawRGB() throws {
        let page = try compile(#"\special{color rgb 1 0 0}A"# + blue
            + #"B\special{color rgb 1 0 0}C\special{ps: 0 1 0 setrgbcolor}D"#).pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0x0000ff, 0xff0000, 0x00ff00])
    }

    func testCopiedConsumedAndDiscardedBoxesExecuteAtShipout() throws {
        let body = #"\setbox0=\hbox{"# + blue + #"X}\setbox1=\hbox{"# + blue
            + #"B}\special{color rgb 1 0 0}A\copy1 C\special{color push rgb 0 1 0}D\box1 E\special{color pop}F"#
        let page = try compile(body).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D", "B", "E", "F"])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0x0000ff, 0x0000ff, 0x00ff00, 0x0000ff, 0x0000ff, 0xff0000])
        let discarded = try compile(#"\setbox0=\hbox{"# + blue + #"X}\special{color rgb 1 0 0}A"#).pages[0]
        XCTAssertEqual(discarded.runs.map(\.text), ["A"])
        XCTAssertEqual(discarded.runs.map(\.fillRGB), [0xff0000])
    }

    func testVerticalBoxesKeepRawEventsWithoutChangingLayout() throws {
        let body = #"\setbox0=\vbox{"# + blue + #"\hbox{B}}\special{color rgb 1 0 0}A\copy0 C"#
        let actual = try compile(body).pages[0]
        let control = try compile(body.replacingOccurrences(of: blue, with: "")).pages[0]
        XCTAssertEqual(actual.runs.map(\.fillRGB), [0xff0000, 0x0000ff, 0x0000ff])
        XCTAssertEqual(actual.runs.map(\.xSP), control.runs.map(\.xSP))
        XCTAssertEqual(actual.runs.map(\.ySP), control.runs.map(\.ySP))
    }

    func testPageSetupRestoresTheLogicalColorOrDefaultBlack() throws {
        for prefix in ["", #"\special{color rgb 1 0 0}"#] {
            let document = try compile(prefix + "A" + blue + #"B\newpage C"#)
            let expected: Int? = prefix.isEmpty ? nil : 0xff0000
            XCTAssertEqual(document.pages.count, 2)
            XCTAssertEqual(document.pages[0].runs.map(\.fillRGB), [expected, 0x0000ff])
            XCTAssertEqual(document.pages[1].runs.map(\.fillRGB), [expected])
        }
    }

    func testDirectPDFKeepsTheFiniteObservedNoEffectSemantics() throws {
        let body = #"\special{color rgb 1 0 0}A"# + blue + #"B\vrule width4pt height6pt depth0pt"#
        let page = try compile(body, profile: .standard).pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0xff0000])
        XCTAssertEqual(page.rules.map(\.fillRGB), [0xff0000])
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertThrowsError(try compile(body, profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("requires the latex or pdflatex profile"))
            }
        }
    }

    func testRawRGBInSuspendedPGFTextRestoresAtPgfrAndPictureEnd() throws {
        let picture = start + draw("1 0 0 setrgbcolor 0 0 moveto 8 0 lineto pgfstr")
            + suspend + "B" + blue + #"C\vrule width2pt height4pt depth0pt"# + resume
            + draw("0 2 moveto 8 2 lineto pgfstr") + end
        let body = #"\special{color rgb 0 1 0}A"# + picture + "D"
        let page = try compile(body).pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGB), [0x00ff00, 0xff0000, 0x0000ff, 0x00ff00])
        XCTAssertEqual(page.rules.map(\.fillRGB), [0x0000ff])
        XCTAssertEqual(page.paths?.map(\.rgb), [0xff0000, 0xff0000])
        let direct = try compile(body, profile: .standard).pages[0]
        XCTAssertEqual(direct.runs.map(\.fillRGB), [0x00ff00, 0xff0000, 0xff0000, 0x00ff00])
    }

    func testPGFLogicalColorPushStillColorsStandardProfileText() throws {
        let picture = start + suspend + blue + #"\special{color push rgb 0 0 1}B\special{color pop}"#
            + resume + end
        for profile in [BarenEngineProfile.dvi, .standard] {
            let page = try compile("A" + picture + "C", profile: profile).pages[0]
            XCTAssertEqual(page.runs.map(\.fillRGB), [nil, 0x0000ff, nil])
        }
    }

    func testFollowingPGFPathsSelectBlackAndRestoreRawEntryInk() throws {
        let body = #"\special{color rgb 1 0 0}A"# + blue + start
            + draw("0 0 moveto 8 0 lineto pgfstr") + end + "B"
        let page = try compile(body).pages[0]
        // The fixed dvips @beginspecial / normalscale prolog selects black.
        XCTAssertEqual(page.paths?.map(\.rgb), [nil])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0x0000ff])
        XCTAssertThrowsError(try compile(start + blue + end)) {
            XCTAssertTrue(String(describing: $0).contains("inside an active PGF section"))
        }
    }

    func testDecimalComponentsStayDistinctFromTheLogicalStackAndPackedProjection() throws {
        let raw = #"\special{ps: 0 0.5 0 setrgbcolor}"#
        let green = try RGBComponents(red: 0, green: 0.5, blue: 0)
        let result = try compile(#"\special{color rgb 1 0 0}A\special{color push Blue}B"# + raw
            + #"C\vrule width1pt height1pt\special{color pop}D"# + raw + #"E\newpage F"#)
        let page = result.pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0x0000ff, 0x008000, 0xff0000, 0x008000])
        XCTAssertEqual(page.runs.map(\.fillRGBComponents), [nil, nil, green, nil, green])
        XCTAssertEqual(page.rules.map(\.fillRGBComponents), [green])
        XCTAssertEqual(result.pages[1].runs.map(\.fillRGB), [0xff0000])
        let encoded = try JSONEncoder().encode(result)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: encoded)
        let dvi = String(decoding: try decoded.classicDVI(), as: UTF8.self)
        XCTAssertTrue(dvi.contains("color rgb 0.0 0.5 0.0"))
        XCTAssertFalse(dvi.contains("0.50196078"))
        XCTAssertFalse(dvi.contains("setrgbcolor"))
    }

    func testRawDecimalInPGFTextRestoresOnResumeAndPictureEnd() throws {
        let raw = #"\special{ps: .25 .5 .75 setrgbcolor}"#
        let outer = try RGBComponents(red: 0.25, green: 0.5, blue: 0.75)
        let inner = try RGBComponents(red: Double(Float(0.2)), green: Double(Float(0.4)), blue: Double(Float(0.6)))
        let picture = start + draw(".25 .5 .75 setrgbcolor 0 0 moveto 8 0 lineto pgfstr")
            + suspend + "B" + #"\special{ps: 0.2 0.4 0.6 setrgbcolor}C\vrule width2pt height4pt depth0pt"#
            + resume + draw("0 2 moveto 8 2 lineto pgfstr") + end
        let body = raw + "A" + picture + "D"
        let page = try compile(body).pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGBComponents), [outer, outer, inner, outer])
        XCTAssertEqual(page.rules.map(\.fillRGBComponents), [inner])
        XCTAssertEqual(page.paths?.map(\.rgbComponents), [outer, outer])
    }

    func testRawDecimalCopiedBoxesKeepBinary32ValuesAndProfileBehavior() throws {
        let raw = #"\special{ps: 0.2 0.4 0.6 setrgbcolor}"#
        let rgb = try RGBComponents(red: Double(Float(0.2)), green: Double(Float(0.4)), blue: Double(Float(0.6)))
        let body = #"\setbox0=\vbox{"# + raw + #"\hbox{B}}A\copy0 C"#
        let page = try compile(body).pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGBComponents), [nil, rgb, rgb])
        let direct = try compile(body, profile: .standard).pages[0]
        XCTAssertEqual(direct.runs.map(\.text), ["A", "B", "C"])
        XCTAssertTrue(direct.runs.allSatisfy { $0.fillRGBComponents == nil && $0.fillRGB == nil })
        XCTAssertThrowsError(try compile(body, profile: .pdfTeX)) {
            XCTAssertTrue(String(describing: $0).contains("DVI specials are unsupported in the pdftex profile"))
        }
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertThrowsError(try compile(body, profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("requires the latex or pdflatex profile"))
            }
        }
    }

    func testMalformedNumbersOrAdditionalPostScriptAreRejected() throws {
        XCTAssertEqual(DVIColorSpecial.parse("\tps:\r0\n1\t0\u{c}setrgbcolor"), .postScriptRGB(0x00ff00))
        for payload in ["ps: 0.0 0 1 setrgbcolor", "ps: 0 0 1.0 setrgbcolor"] {
            XCTAssertEqual(DVIColorSpecial.parse(payload), .postScriptRGB(0x0000ff))
        }
        XCTAssertEqual(DVIColorSpecial.parse("ps: 0 .5 1 setrgbcolor"),
                       .postScriptComponents(try RGBComponents(red: 0, green: 0.5, blue: 1)))
        XCTAssertEqual(DVIColorSpecial.parse("ps: 0 .99999999 1 setrgbcolor"), .postScriptRGB(0x00ffff))
        XCTAssertNil(DVIColorSpecial.parse("ps: .5 setgray"))
        XCTAssertNil(DVIColorSpecial.parse("ps: 0.0 setgray"))
        for word in ["+0", "-.1", ".5e0", "5E-1", "0x1", "0.", ".", "00.5", ".2.5", "1.0000000000000001",
                     "0.12345678901234567", "nan", "inf", "1.1", "2", ".５"] {
            XCTAssertNil(DVIColorSpecial.parse("ps: 0 " + word + " 1 setrgbcolor"), word)
        }
        for payload in ["ps: -1 2 .5 setrgbcolor", "ps: 0 .5 1 setrgbcolor pop",
                        "ps: 0 1 setrgbcolor", "ps: 0 0 0 1 setrgbcolor", "ps: 0 0 1 setrgbcolor pop",
                        "ps: 0 0 1 setrgbcolor%comment", "ps:: 0 0 1 setrgbcolor", "ps:0 0 1 setrgbcolor",
                        "ps:\u{a0}0 0 1 setrgbcolor", "ps: 0 NaN 1 setrgbcolor",
                        String(repeating: " ", count: 129) + "ps: 0 0 1 setrgbcolor"] {
            XCTAssertNil(DVIColorSpecial.parse(payload), payload)
        }
        for profile in [BarenEngineProfile.dvi, .standard] {
            XCTAssertThrowsError(try compile(#"A\special{ps: 0 .5 1 setrgbcolor pop}B"#, profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported DVI special"))
            }
        }
    }

    func testRotationAndArbitraryGraphicsStateRemainExplicitBoundaries() throws {
        let rotation = #"\special{ps: gsave currentpoint currentpoint translate 90 neg rotate neg exch neg exch translate}"#
        let restore = #"\special{ps: currentpoint grestore moveto}"#
        for body in [blue + rotation + "A" + restore, rotation + blue + "A" + restore,
                     rotation + "A" + restore + blue,
                     #"\special{ps: 0 .5 0 setrgbcolor}"# + rotation + "A" + restore] {
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains("combined with graphics rotation"))
            }
        }
        XCTAssertThrowsError(try compile(#"\special{ps: gsave}"# + blue + #"A\special{ps: grestore}"#))
    }

    func testResolvedRGBSurvivesReaderJSONAndDVI() throws {
        let body = #"\special{color rgb 1 0 0}A"# + blue + #"B\vrule width2pt height4pt depth0pt"#
        let normal = try compile(body)
        let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
            marginsMM: .init(top: 12.5, right: 11.25, bottom: 10.75, left: 9.5), textScalePercent: 150)
        let resized = try compile(body, reader: reader)
        XCTAssertEqual(normal.pages[0].runs.map(\.fillRGB), resized.pages[0].runs.map(\.fillRGB))
        let encoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(normal))
        XCTAssertEqual(encoded.pages[0].runs.map(\.fillRGB), normal.pages[0].runs.map(\.fillRGB))
        let dvi = String(decoding: try normal.classicDVI(), as: UTF8.self)
        XCTAssertTrue(dvi.contains("color rgb 0.0 0.0 1.0"))
        XCTAssertFalse(dvi.contains("setrgbcolor"))
    }
}
