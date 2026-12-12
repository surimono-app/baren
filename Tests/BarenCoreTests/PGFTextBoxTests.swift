import XCTest
@testable import BarenCore

final class PGFTextBoxTests: XCTestCase {
    private let start = #"\special{ps: }\special{ps::[begin]}\special{ps:: pgfo}"#
    private let suspend = #"\special{ps:: pgfs}\special{ps::[end]}"#
    private let resume = #"\special{ps::[begin]}\special{ps:: pgfr}"#
    private let end = #"\special{ps:: pgfc}\special{ps::[end]}"#
    private let reset = #"\special{ps: /pgfsc{}def/pgffc{}def }"#
    private let black = #"\special{ps: 0 setgray}"#
    private func draw(_ body: String) -> String { #"\special{ps:: "# + body + "}" }
    private func sp(_ bp: Double) -> Int64 { Int64((bp * (72.27 / 72 * 65536)).rounded()) }
    private func compile(_ body: String, profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "#
                + body + #"\end{document}"#], fontProfile: .computerModern,
            engineProfile: profile, readerLayout: reader)
    }
    private func picture(_ text: String, transform: String = "") -> String {
        start + draw(transform + " 1 0 0 setrgbcolor 0 0 moveto 8 0 lineto pgfstr")
            + suspend + text + resume + draw("0 2 moveto 8 2 lineto pgfstr") + end
    }

    func testTranslationMovesTextAndRulesButNotFollowingMaterial() throws {
        let label = #"B\vrule width2pt height4pt depth0pt"#
        let base = try compile("A" + picture(label) + "D").pages[0]
        let moved = try compile("A" + picture(label, transform: "[1 0 0 1 12 8] concat") + "D").pages[0]
        XCTAssertEqual(moved.runs.map(\.text), ["A", "B", "D"])
        XCTAssertEqual(moved.runs.map(\.fillRGB), [nil, 0xff0000, nil])
        XCTAssertEqual(moved.rules.map(\.fillRGB), [0xff0000])
        XCTAssertEqual(moved.runs[1].xSP, base.runs[1].xSP + sp(12))
        XCTAssertEqual(moved.runs[1].ySP, base.runs[1].ySP - sp(8))
        XCTAssertEqual(moved.rules[0].xSP, base.rules[0].xSP + sp(12))
        XCTAssertEqual(moved.rules[0].ySP, base.rules[0].ySP - sp(8))
        for i in [0, 2] {
            XCTAssertEqual(moved.runs[i].xSP, base.runs[i].xSP)
            XCTAssertEqual(moved.runs[i].ySP, base.runs[i].ySP)
        }
        XCTAssertEqual(moved.paintOrder?.map(\.kind), ["run", "path", "run", "rule", "path", "run"])
        let paths = try XCTUnwrap(moved.paths)
        XCTAssertEqual(paths.map(\.rgb), [0xff0000, 0xff0000])
        XCTAssertEqual(paths[0].segments[0].pointsSP, [moved.runs[1].xSP, moved.runs[1].ySP])
    }

    func testRawBlackInsideTextIsRestoredByPgfrAndPictureEnd() throws {
        let label = "B" + black + #"C\vrule width2pt height4pt depth0pt"#
        let body = #"\special{color rgb 0 0 1}A"# + picture(label) + "D"
        let page = try compile(body).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D"])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0x0000ff, 0xff0000, 0, 0x0000ff])
        XCTAssertEqual(page.rules.map(\.fillRGB), [0])
        XCTAssertEqual(page.paths?.map(\.rgb), [0xff0000, 0xff0000])
        let standard = try compile(body, profile: .standard).pages[0]
        XCTAssertEqual(standard.runs.map(\.fillRGB), [0x0000ff, 0xff0000, 0xff0000, 0x0000ff])
        XCTAssertEqual(standard.rules.map(\.fillRGB), [0xff0000])
    }

    private var definitions: String {
        draw("1 0 0 setrgbcolor /pgfsc{0 0 1 setrgbcolor}def /pgffc{0 1 0 setrgbcolor}def")
    }
    private var paint: String {
        draw("pgfsc 0 0 moveto 8 0 lineto pgfstr pgffc 2 4 0 3 pgfe pgffill")
    }

    func testBoxColorResetClearsBothProceduresForNestedPicturesUntilRestore() throws {
        let nested = start + paint + end
        let label = "B" + nested + reset + "C" + nested + "D"
        let body = #"\special{color rgb 1 0 1}A"# + start + definitions + suspend
            + label + resume + paint + end + "E"
        for profile in [BarenEngineProfile.dvi, .standard] {
            let page = try compile(body, profile: profile).pages[0]
            XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D", "E"])
            XCTAssertEqual(page.runs.map(\.fillRGB), [0xff00ff, 0xff0000, 0xff0000, 0xff0000, 0xff00ff])
            XCTAssertEqual(page.paths?.map(\.rgb), [0x0000ff, 0x00ff00, 0, 0, 0x0000ff, 0x00ff00])
        }
    }

    func testBoxColorResetFollowsTheShippedBoxAndDoesNotSelectBlack() throws {
        let boxes = #"\setbox0=\hbox{"# + reset + "B}" + #"\setbox1=\hbox{"# + reset + "}"
        let outer = #"\special{color rgb 1 0 1}A"# + start + definitions + suspend
        let label = #"\copy0\box0"# + black + "C"
        let page = try compile(boxes + outer + label + resume + paint + end + "E").pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "B", "C", "E"])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff00ff, 0xff0000, 0xff0000, 0, 0xff00ff])
        XCTAssertEqual(page.paths?.map(\.rgb), [0x0000ff, 0x00ff00])
    }

    func testBoxColorResetRecognizesOnlyTheEmittedWhitespace() throws {
        let source = SourcePoint(file: "box.tex", line: 1, column: 1)
        let payload = "ps: /pgfsc{}def/pgffc{}def"
        for suffix in ["", " ", "  "] {
            XCTAssertEqual(try PGFSpecial.parse(payload + suffix, at: source)?.body, .resetTextColorProcedures)
        }
        for suffix in ["\t", "\n", " %"] {
            XCTAssertNil(try PGFSpecial.parse(payload + suffix, at: source))
        }
        XCTAssertThrowsError(try PGFSpecial.parse(payload + " \u{00a0}", at: source)) {
            XCTAssertTrue(String(describing: $0).contains("Non-ASCII"))
        }
    }

    func testBoxColorResetRequiresTheSuspendedTextPhase() throws {
        for body in [
            "A" + reset, start + reset + end,
            start + draw("pgfs") + reset + #"\special{ps::[end]}"# + resume + end,
            start + suspend + #"\special{ps::[begin]}"# + reset + draw("pgfr") + end,
            start + suspend + resume + reset + end,
            #"\setbox0=\hbox{"# + reset + "}" + picture(#"\copy0"#) + #"\box0"#
        ] {
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains("requires a suspended text box"), "\($0)")
            }
        }
    }

    func testBoxColorResetDoesNotAcceptPartialDefinitionsOrExtraPrograms() throws {
        for payload in ["ps: /pgfsc{}def", "ps: /pgffc{}def/pgfsc{}def",
                        "ps: /pgfsc{}def/pgffc{0 setgray}def", "ps: /pgfsc{}def/pgffc{}def pgfstr",
                        "ps: /pgfsc{}def/pgffc{}defX"] {
            let input = picture("\\special{" + payload + "}A")
            XCTAssertThrowsError(try compile(input)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported DVI special"), "\($0)")
            }
        }
    }

    func testLogicalColorChangesInsideTextSurviveThePostScriptRestoreAtPageSetup() throws {
        let document = try compile(#"\special{color rgb 0 1 0}A"#
            + picture(#"\special{color push rgb 0 0 1}B"#) + #"C\newpage D\special{color pop}E"#)
        XCTAssertEqual(document.pages[0].runs.map(\.fillRGB), [0x00ff00, 0x0000ff, 0x00ff00])
        XCTAssertEqual(document.pages[0].paths?.map(\.rgb), [0xff0000, 0xff0000])
        XCTAssertEqual(document.pages[1].runs.map(\.fillRGB), [0x0000ff, 0x00ff00])
    }

    func testMultipleTextBoxesSaveCurrentPhysicalInkIndependently() throws {
        let body = start + draw("1 0 0 setrgbcolor") + suspend + "A" + black + "B" + resume
            + draw("0 0 1 setrgbcolor") + suspend + "C" + resume
            + draw("0 0 moveto 8 0 lineto pgfstr") + end + "D"
        let page = try compile(body).pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0, 0x0000ff, nil])
        XCTAssertEqual(page.paths?.map(\.rgb), [0x0000ff])
    }

    func testCopiedAndDiscardedTextBoxesResolveOnlyWhenPainted() throws {
        let box = picture("B" + black + "C", transform: "3 4 translate")
        let page = try compile(#"\setbox0=\hbox{"# + box + #"}\copy0\kern12pt\box0 D"#).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["B", "C", "B", "C", "D"])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0, 0xff0000, 0, nil])
        XCTAssertEqual(page.paths?.count, 4)
        let unused = try compile(#"\setbox0=\hbox{"# + start + suspend + #"B}A"#)
        XCTAssertEqual(unused.pages[0].runs.map(\.text), ["A"])
        XCTAssertNil(unused.pages[0].paths)
    }

    func testTextRequiresSuspendedSectionAndBalancedResume() throws {
        for (body, reason) in [
            (start + "A" + end, "DVI text or rules inside an active PGF section"),
            (start + draw("pgfr") + end, "without its matching saved state"),
            (start + draw("pgfs 0 0 moveto") + end, "requires section end"),
            (start + suspend + "A" + draw("pgfr") + end, "outside a picture section"),
            (start + suspend + "A" + #"\special{ps::[begin]}"# + end, "requires section end"),
            (start + suspend + "A" + resume + draw("pgfr") + end, "without its matching saved state"),
            (start + suspend + "A", "Unclosed PGF picture"),
            (start + suspend + start + "A", "DVI text or rules inside an active PGF section"),
            (start + draw("{} pgfs") + #"\special{ps::[end]}"#, "Clipped or pending")
        ] {
            XCTAssertThrowsError(try compile(body), body) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }

    func testNontranslationAndClippedTextRemainExplicitBoundaries() throws {
        for transform in ["[2 0 0 2 0 0] concat", "[0 1 -1 0 0 0] concat", "[1 0 1 1 0 0] concat"] {
            XCTAssertThrowsError(try compile(start + draw(transform) + suspend + "A" + resume + end)) {
                XCTAssertTrue(String(describing: $0).contains("translation-only transform"))
            }
        }
        XCTAssertThrowsError(try compile(start + draw("4 8 0 0 pgfe clip newpath") + suspend + "A" + resume + end)) {
            XCTAssertTrue(String(describing: $0).contains("Clipped or pending"))
        }
    }

    func testTextProtocolCannotAppearInObjectProceduresOrTakeOperands() throws {
        for payload in ["ps:: 1 pgfs", "ps:: 1 pgfr", "ps:: {pgfs} pgf1", "! /pgf1{gsave exec pgfs grestore} bind def"] {
            XCTAssertThrowsError(try PGFSpecial.parse(payload, at: SourcePoint(file: "main.tex", line: 1, column: 1)))
        }
    }

    func testTextBoxCannotRemainOpenAcrossPageOutput() throws {
        XCTAssertThrowsError(try compile(start + suspend + #"A\newpage B"# + resume + end)) {
            XCTAssertTrue(String(describing: $0).contains("Unclosed PGF picture"))
        }
    }

    func testLinksAndDestinationAnchorsInsideTextAreExplicitBoundaries() throws {
        for (label, reason) in [(#"\href{https://example.org}{B}"#, "Links inside a PGF text box"),
                                (#"\hypertarget{target}{B}"#, "Positioned metadata inside a PGF text box")] {
            XCTAssertThrowsError(try compile(picture(label))) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }

    func testSavedPositionsRetainTheTeXLocationBeforeDriverTranslation() throws {
        let label = #"B\pdfsavepos\write16{PGF-TEXT-POS:\the\pdflastxpos,\the\pdflastypos}"#
        let plain = try compile("A" + picture(label) + "D")
        let translated = try compile("A" + picture(label, transform: "12 8 translate") + "D")
        let first = plain.messages.filter { $0.hasPrefix("PGF-TEXT-POS:") }
        let second = translated.messages.filter { $0.hasPrefix("PGF-TEXT-POS:") }
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first, second)
        XCTAssertEqual(translated.pages[0].runs[1].xSP, plain.pages[0].runs[1].xSP + sp(12))
    }

    func testReaderAndJSONPreserveResolvedTextAndPathState() throws {
        let normal = ReaderPageLayout(paperWidthMM: 90, paperHeightMM: 120,
            marginsMM: .init(top: 10, right: 10, bottom: 10, left: 10))
        let large = ReaderPageLayout(paperWidthMM: 180, paperHeightMM: 240,
            marginsMM: .init(top: 20, right: 20, bottom: 20, left: 20), textScalePercent: 200)
        let body = "A" + picture("B" + black + "C", transform: "12 8 translate") + "D"
        let first = try compile(body, reader: normal).pages[0]
        let scaled = try compile(body, reader: large)
        let second = scaled.pages[0]
        XCTAssertEqual(second.runs.map(\.xSP), first.runs.map { $0.xSP * 2 })
        XCTAssertEqual(second.runs.map(\.ySP), first.runs.map { $0.ySP * 2 })
        XCTAssertEqual(second.runs.map(\.fillRGB), first.runs.map(\.fillRGB))
        XCTAssertEqual(second.paths, first.paths?.map { $0.mapDimensions { $0 * 2 } })
        XCTAssertEqual(second.paintOrder, first.paintOrder)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(scaled))
        XCTAssertEqual(decoded.pages[0].paths, second.paths)
        XCTAssertEqual(decoded.pages[0].runs.map(\.fillRGB), second.runs.map(\.fillRGB))
    }
}
