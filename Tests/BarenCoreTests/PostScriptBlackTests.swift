import XCTest
@testable import BarenCore

final class PostScriptBlackTests: XCTestCase {
    private let black = #"\special{ps: 0 setgray}"#
    private func compile(_ body: String, profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "#
                + body + #"\end{document}"#],
            fontProfile: .computerModern, engineProfile: profile, readerLayout: reader)
    }

    func testRawBlackDoesNotOverwriteTheDvipsLogicalColorStack() throws {
        let page = try compile(#"\special{color rgb 0 0 0}\special{color push rgb 1 0 0}A"#
            + black + #"B\vrule width4pt height6pt depth0pt\special{color push rgb 0 0 1}C"#
            + #"\special{color pop}D\special{color pop}E"#).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0, 0x0000ff, 0xff0000, 0])
        XCTAssertEqual(page.rules.map(\.fillRGB), [0])
        XCTAssertTrue(page.paintOrder?.allSatisfy { ["run", "rule"].contains($0.kind) } == true)
    }

    func testDvipsPageSetupRestoresLogicalColorAfterRawBlack() throws {
        let document = try compile(#"\special{color push rgb 1 0 0}A"# + black
            + #"B\newpage C\special{color pop}D"#)
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertEqual(document.pages[0].runs.map(\.fillRGB), [0xff0000, 0])
        XCTAssertEqual(document.pages[1].runs.map(\.fillRGB), [0xff0000, nil])
    }

    func testSavedCopiedConsumedAndDiscardedBoxesUseShipoutOrder() throws {
        let page = try compile(#"\setbox0=\hbox{"# + black + #"X}\setbox1=\hbox{"# + black
            + #"B}\special{color push rgb 1 0 0}A\copy1 C\special{color pop}"#
            + #"\special{color push rgb 0 0 1}D\box1 E\special{color pop}F"#).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D", "B", "E", "F"])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0, 0, 0x0000ff, 0, 0, nil])
    }

    func testPackedVerticalBoxRetainsRawBlackWithoutChangingItsDimensions() throws {
        let box = #"\setbox0=\vbox{"# + black + #"\hbox{B}}\special{color push rgb 1 0 0}A\copy0 C\special{color pop}"#
        let actual = try compile(box).pages[0]
        let control = try compile(box.replacingOccurrences(of: black, with: "")).pages[0]
        XCTAssertEqual(actual.runs.map(\.text), ["A", "B", "C"])
        XCTAssertEqual(actual.runs.map(\.fillRGB), [0xff0000, 0, 0])
        XCTAssertEqual(actual.runs.map(\.xSP), control.runs.map(\.xSP))
        XCTAssertEqual(actual.runs.map(\.ySP), control.runs.map(\.ySP))
    }

    func testDirectPDFProfileRetainsTheObservedNoEffectSemantics() throws {
        let body = #"\special{color push rgb 1 0 0}A"# + black
            + #"B\vrule width4pt height6pt depth0pt\special{color pop}C"#
        let page = try compile(body, profile: .standard).pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0xff0000, nil])
        XCTAssertEqual(page.rules.map(\.fillRGB), [0xff0000])
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertThrowsError(try compile("A" + black + "B", profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("requires the latex or pdflatex profile"))
            }
        }
    }

    func testFollowingPGFPathsSelectBlackAndKeepTheirPaintOrder() throws {
        let start = #"\special{ps: }\special{ps::[begin]}\special{ps:: pgfo}"#
        let line = #"\special{ps:: 0 0 moveto 8 0 lineto pgfstr}"#
        let end = #"\special{ps:: pgfc}\special{ps::[end]}"#
        let document = try compile(#"\special{color push rgb 1 0 0}A"# + black + start + line + end
            + #"B\special{color pop}C"#)
        let page = document.pages[0]
        // The original PGF canvas selects its default black independently of
        // the surrounding raw assignment; closing it restores that assignment.
        XCTAssertEqual(page.paths?.map(\.rgb), [nil])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0, nil])
        XCTAssertEqual(page.paintOrder?.map(\.kind), ["run", "path", "run", "run"])
        let output = String(decoding: try document.classicDVI(), as: UTF8.self)
        let pathInk = try XCTUnwrap(output.range(of: "0.0 0.0 0.0 setrgbcolor"))
        XCTAssertTrue(output[..<pathInk.lowerBound].contains("color rgb 1.0 0.0 0.0"))
        XCTAssertTrue(output[pathInk.upperBound...].contains("stroke grestore"))
        XCTAssertTrue(output[pathInk.upperBound...].contains("color rgb 0.0 0.0 0.0"))
        XCTAssertThrowsError(try compile("A" + start + black + line + end)) {
            XCTAssertTrue(String(describing: $0).contains("inside an active PGF section"))
        }
    }

    func testRotationCombinationRemainsAnExplicitBoundary() throws {
        let rotation = #"\special{ps: gsave currentpoint currentpoint translate 90 neg rotate neg exch neg exch translate}"#
        let restore = #"\special{ps: currentpoint grestore moveto}"#
        for body in [black + rotation + "A" + restore, rotation + black + "A" + restore,
                     rotation + "A" + restore + black] {
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains("combined with graphics rotation"))
            }
        }
    }

    func testOnlyTheBoundedBlackGrammarIsAccepted() throws {
        XCTAssertEqual(DVIColorSpecial.parse("\tps:\r\n0\tsetgray\u{c}"), .postScriptBlack)
        for payload in ["ps: .5 setgray", "ps: 1 setgray", "ps: +0 setgray", "ps: 0.0 setgray",
                        "ps: 0 setgray pop", "ps: 0 setgray%comment", "ps:: 0 setgray",
                        "ps:\u{a0}0 setgray", "ps:0 setgray", String(repeating: " ", count: 129) + "ps: 0 setgray"] {
            XCTAssertNil(DVIColorSpecial.parse(payload), payload)
        }
        XCTAssertThrowsError(try compile(#"A\special{ps: 0 setgray pop}B"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported DVI special"))
        }
    }

    func testNormalizedDVIAndReaderScalingKeepTheResolvedInk() throws {
        let body = #"\special{color push rgb 1 0 0}A"# + black + #"B\special{color pop}C"#
        let plain = try compile(body)
        let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
            marginsMM: .init(top: 12.5, right: 11.25, bottom: 10.75, left: 9.5), textScalePercent: 150)
        let adjusted = try compile(body, reader: reader)
        XCTAssertEqual(plain.pages[0].runs.map(\.fillRGB), adjusted.pages[0].runs.map(\.fillRGB))
        let dvi = String(decoding: try plain.classicDVI(), as: UTF8.self)
        XCTAssertTrue(dvi.contains("color rgb 1.0 0.0 0.0"))
        XCTAssertTrue(dvi.contains("color rgb 0.0 0.0 0.0"))
        XCTAssertFalse(dvi.contains("ps: 0 setgray"))
        let roundTrip = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(plain))
        XCTAssertEqual(roundTrip.pages[0].runs.map(\.fillRGB), plain.pages[0].runs.map(\.fillRGB))
    }
}
