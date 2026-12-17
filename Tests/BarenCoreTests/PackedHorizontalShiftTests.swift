import Foundation
import XCTest
@testable import BarenCore

final class PackedHorizontalShiftTests: XCTestCase {
    private struct Reference: Decodable {
        struct Run: Decodable, Equatable {
            let texFont: String?
            let texSlot: Int?
            let sizeSP, xSP, ySP, advanceSP: Int64
            let fillRGB: Int?
        }
        struct Rule: Decodable, Equatable {
            let xSP, ySP, widthSP, heightSP: Int64
            let fillRGB: Int?
        }
        struct Page: Decodable {
            let widthSP, heightSP: Int64
            let runs: [Run]
            let rules: [Rule]
            let paintOrder: [PaintStep]
        }
        struct Document: Decodable { let pages: [Page] }
        struct Case: Decodable {
            let trace: [String]
            let referenceDocument: Document?
        }
        let cases: [String: Case]
    }

    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{empty}
    """#

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/packed-horizontal-shift")
    }

    private func compile(_ name: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
    }

    func testCompleteOriginalTraceAndDVIPositionsMatch() throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let supported = expected.cases.filter { $0.value.referenceDocument != nil }
        XCTAssertEqual(supported.count, 12)
        for name in supported.keys.sorted() {
            let original = try XCTUnwrap(supported[name])
            let reference = try XCTUnwrap(original.referenceDocument)
            let document = try compile(name)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("MOVE:") }, original.trace, name)
            XCTAssertEqual(document.pages.count, reference.pages.count, name)
            for (page, originalPage) in zip(document.pages, reference.pages) {
                XCTAssertEqual(page.widthSP, originalPage.widthSP, name)
                XCTAssertEqual(page.heightSP, originalPage.heightSP, name)
                XCTAssertEqual(page.runs.map {
                    Reference.Run(texFont: $0.texFont, texSlot: $0.texSlot.map(Int.init), sizeSP: $0.sizeSP,
                                  xSP: $0.xSP, ySP: $0.ySP, advanceSP: $0.advanceSP, fillRGB: $0.fillRGB)
                }, originalPage.runs, name)
                XCTAssertEqual(page.rules.map {
                    Reference.Rule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP,
                                   fillRGB: $0.fillRGB)
                }, originalPage.rules, name)
                XCTAssertEqual(page.paintOrder ?? page.runs.indices.map { PaintStep(kind: "run", index: $0) },
                               originalPage.paintOrder, name)
                XCTAssertTrue(page.anchors.isEmpty, name)
            }
        }
    }

    func testCopyAndConsumeKeepEveryPhysicalWriteWithoutExecutingVoidBoxes() throws {
        let document = try compile("02-copy-consume-void.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["QQQ", "QQQ"])
        XCTAssertEqual(document.messages.filter { $0 == "MOVE:write" }.count, 6)
        XCTAssertTrue(document.messages.contains("MOVE:consumed"))
        XCTAssertFalse(document.messages.contains("MOVE:wrong-live"))
    }

    func testLastboxClearsOnlyThePlacementAndPreservesBoxDimensions() throws {
        let document = try compile("03-lastbox-resets-shift.tex")
        XCTAssertTrue(document.messages.contains("MOVE:empty=0/0/0"))
        XCTAssertTrue(document.messages.contains("MOVE:detached=400498/447828/0"))
        let page = try XCTUnwrap(document.pages.first)
        XCTAssertEqual(page.runs.map(\.text), ["Z", "Z"])
        XCTAssertEqual(page.runs.map(\.xSP), [PageCoordinateOrigin.physicalOneInchSP,
            PageCoordinateOrigin.physicalOneInchSP - 2 * 65_536])
    }

    func testVsplitRetainsChildMovementAndTheOriginalMarkAndWrite() throws {
        let document = try compile("04-vsplit-retains-shift.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertTrue(document.messages.contains("MOVE:mark=HEAD/HEAD"))
        XCTAssertEqual(document.messages.filter { $0 == "MOVE:rest" }.count, 1)
    }

    func testStoredWritesRemainOwnedByEachShippedOccurrence() throws {
        let document = try compile("07-write-copy-discard.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("MOVE:") },
            ["MOVE:write=first", "MOVE:write=second"])
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "A"])
    }

    func testAliasIdentityAndAftergroupArePreserved() throws {
        let document = try compile("10-alias-and-aftergroup.tex")
        XCTAssertEqual(Array(document.messages.filter { $0.hasPrefix("MOVE:") }.prefix(3)),
            ["MOVE:primitive-right", "MOVE:primitive-left", "MOVE:aftergroup"])
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testReaderScalesShiftedGlyphsRulesAndIndependentMarginsTogether() throws {
        for (name, output) in [("stock", ""), ("custom-standard", #"\output{\@makecol\@outputpage\typeout{MOVE:custom-output}}"#)] {
            // Reader pages use the standard physical frame. The direct
            // shipout fixtures above deliberately have a different contract.
            let source = #"""
            \documentclass{probe}\makeatletter
            \newtoks\SavedOutput\SavedOutput=\output
            """# + output + #"""

            \makeatother\begin{document}
            \noindent Lead \vbox{\offinterlineskip
            \moveright7.25pt\hbox{\special{color push rgb 1 0 0}A\vrule width2pt height4pt depth1pt\special{color pop}}
            \kern3.5pt
            \moveleft2.125pt\hbox{\special{color push rgb 0 0 1}B\vrule width3pt height2pt\special{color pop}}
            \hbox{C\write16{MOVE:reader}}}\par
            \newpage\output\SavedOutput\end{document}
            """#
            func document(reader: ReaderPageLayout? = nil) throws -> PageDocument {
                do {
                    return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                        maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
                } catch {
                    XCTFail("\(name), Reader \(String(describing: reader)): \(error)")
                    throw error
                }
            }
            let baseline = try XCTUnwrap(document().pages.first)
            let originX = PageCoordinateOrigin.physicalOneInchSP + 62 * 65_536
            let originY = PageCoordinateOrigin.physicalOneInchSP + (16 + 12 + 25) * 65_536
            for scale in [80, 137, 200] {
                for paper in [(105.0, 148.0), (148.0, 210.0)] {
                    let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                        marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                    let frame = try ReaderPageFrame(reader)
                    let result = try document(reader: reader)
                    let page = try XCTUnwrap(result.pages.first)
                    XCTAssertEqual(result.pages.count, 1, name)
                    XCTAssertEqual(result.messages.filter { $0 == "MOVE:reader" }.count, 1, name)
                    XCTAssertEqual(result.messages.filter { $0 == "MOVE:custom-output" }.count,
                                   name == "custom-standard" ? 1 : 0, name)
                    XCTAssertEqual(page.widthSP, frame.width, name)
                    XCTAssertEqual(page.heightSP, frame.height, name)
                    XCTAssertEqual(page.runs.map(\.text), baseline.runs.map(\.text), name)
                    XCTAssertEqual(page.runs.map(\.xSP), baseline.runs.map { frame.physical(frame.left + $0.xSP - originX) }, name)
                    XCTAssertEqual(page.runs.map(\.ySP), baseline.runs.map { frame.physical(frame.top + $0.ySP - originY) }, name)
                    XCTAssertEqual(page.runs.map(\.sizeSP), baseline.runs.map { frame.physical($0.sizeSP) }, name)
                    XCTAssertEqual(page.runs.map(\.advanceSP), baseline.runs.map { frame.physical($0.advanceSP) }, name)
                    XCTAssertEqual(page.runs.map(\.fillRGB), baseline.runs.map(\.fillRGB), name)
                    XCTAssertEqual(page.rules.map(\.xSP), baseline.rules.map { frame.physical(frame.left + $0.xSP - originX) }, name)
                    XCTAssertEqual(page.rules.map(\.ySP), baseline.rules.map { frame.physical(frame.top + $0.ySP - originY) }, name)
                    XCTAssertEqual(page.rules.map(\.widthSP), baseline.rules.map { frame.physical($0.widthSP) }, name)
                    XCTAssertEqual(page.rules.map(\.heightSP), baseline.rules.map { frame.physical($0.heightSP) }, name)
                    XCTAssertEqual(page.rules.map(\.fillRGB), baseline.rules.map(\.fillRGB), name)
                    XCTAssertEqual(page.paintOrder, baseline.paintOrder, name)
                }
            }
        }
    }

    func testPackedParagraphLineShiftScalesOnceInTheReaderFrame() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\parindent=0pt
        \begin{document}
        \setbox0=\vbox{\hsize=35pt\rightskip=0pt plus1fil\pretolerance=10000\relax
        \parshape=2 -2.25pt 36pt 1.5pt 31pt \noindent Ag\penalty-10000 By\par}
        \noindent\copy0\par\noindent Z\par\end{document}
        """#
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                    maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
                XCTAssertEqual(result.pages.count, 1)
                let page = try XCTUnwrap(result.pages.first)
                XCTAssertEqual(page.widthSP, frame.width)
                XCTAssertEqual(page.heightSP, frame.height)
                for (letter, shift) in [("A", -147_456), ("B", 98_304), ("Z", 0)] {
                    let run = try XCTUnwrap(page.runs.first { $0.text.hasPrefix(letter) })
                    XCTAssertEqual(run.xSP, frame.physical(frame.left + Int64(shift)), "\(letter), \(scale)%")
                }
            }
        }
    }

    func testCustomOutputKeepsShiftsAcrossQueuedParagraphLines() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\parindent=0pt
        \makeatletter\newtoks\SavedOutput\SavedOutput=\output
        \output{\typeout{PFX:pen=\number\outputpenalty}\shipout\box255}
        \begin{document}
        \setbox2=\vbox{\hsize=35pt\rightskip=0pt plus1fil\pretolerance=10000\relax
        \parshape=1 -1.25pt 29pt \noindent Ag\par}
        \setbox0=\vbox{\unvcopy2\penalty-10000\unvcopy2\penalty-10000\unvcopy2}
        \noindent C\par\unvbox0
        \noindent Z\par
        \newpage\output\SavedOutput\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                    fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, Array(repeating: "PFX:pen=-10000", count: 3))
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["CAg", "Ag", "AgZ"])
        // latex, pdflatex in DVI mode, platex and uplatex. The indent is
        // relative to the line box at each cut, including the carried copy.
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.xSP) }, [
            [4_736_287, 4_654_367, 5_145_888], [4_654_367, 5_145_888], [4_654_367, 5_145_888, 4_736_287]
        ])
    }

    func testUnsupportedOuterMovementAndUnboxingRemainExplicit() throws {
        for (name, reason) in [
            ("negative/outer-move.tex", "Horizontal box movement outside a packed vertical list is unsupported"),
            ("negative/outer-unbox.tex", "A horizontally shifted box on the outer vertical list is unsupported"),
            ("negative/horizontal-move.tex", "Horizontal box movement outside a packed vertical list is unsupported"),
            ("negative/nonbox.tex", "Expected a stored box, copy, or vbox"),
        ] {
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(reason), String(describing: error))
            }
        }
    }
}
