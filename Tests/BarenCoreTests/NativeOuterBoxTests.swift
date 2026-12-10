import Foundation
import XCTest
@testable import BarenCore

final class NativeOuterBoxTests: XCTestCase {
    private struct Reference: Decodable {
        struct Run: Decodable, Equatable {
            let texFont: String?
            let texSlot: Int?
            let sizeSP, xSP, ySP, advanceSP: Int64
        }
        struct Rule: Decodable, Equatable {
            let xSP, ySP, widthSP, heightSP: Int64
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
            let referenceDocument: Document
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
            .appendingPathComponent("Fixtures/native-outer-box")
    }
    private func compile(_ name: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
    }

    func testVBoxBetweenNativeParagraphsKeepsOrderAndExecutesWriteOnce() throws {
        let document = try compile("01-vbox-copy.tex")
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "BeforeBoxgqAfter")
        XCTAssertEqual(document.messages.filter { $0 == "OUTER:write" }.count, 1)
    }

    func testVtopCopiesPreserveTheirOwnDimensionSnapshots() throws {
        let document = try compile("02-vtop-dimension-snapshots.tex")
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "BeforeTopgqTopgqAfter")
        XCTAssertFalse(document.pages.flatMap(\.runs).map(\.text).joined().contains("Replaced"))
    }

    func testEachPhysicalOutputCopyOwnsEveryStoredWrite() throws {
        let document = try compile("03-copied-output-writes.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() },
            ["BeforeAAAfter", "BeforeAAAfter"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("OUTER:box=") },
            ["OUTER:box=first", "OUTER:box=first", "OUTER:box=second", "OUTER:box=second"])
    }

    func testDiscardedProvisionalOuterBoxDoesNotExecuteWrite() throws {
        let document = try compile("04-discarded-output-writes.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["After"])
        XCTAssertFalse(document.messages.contains("OUTER:discarded"))
    }

    func testLastboxReturnsVBoxAndVsplitSeesItsOriginalChildren() throws {
        let document = try compile("05-lastbox-vsplit.tex")
        XCTAssertTrue(document.messages.contains("OUTER:vertical"))
        XCTAssertFalse(document.messages.contains("OUTER:wrong-type"))
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["One", "Two"])
    }

    func testInnerMarkStaysInsideTheBoxUntilVsplit() throws {
        let document = try compile("06-inner-marks.tex")
        XCTAssertTrue(document.messages.contains("OUTER:page-mark="))
        XCTAssertTrue(document.messages.contains("OUTER:split-mark=INNER"))
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["One", "Two"])
    }

    func testEmptyVBoxIsPresentButVoidRegisterContributesNothing() throws {
        let document = try compile("07-empty-and-void.tex")
        XCTAssertTrue(document.messages.contains("OUTER:empty-vbox"))
        XCTAssertTrue(document.messages.contains("OUTER:dims=0/196608/0"))
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "Before")
    }

    func testNaturalPageCarryKeepsEveryOriginalOuterBoxOnce() throws {
        let document = try compile("08-natural-page-carry.tex")
        XCTAssertGreaterThan(document.pages.count, 1)
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "BeforeOneTwoOneTwoAfter")
    }

    func testMixedCarryKeepsBoxOccurrencesSeparateFromPhysicalOutputCopies() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("13-mixed-adjustment-carry.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                            fontProfile: .computerModern)
        try job.advanceLayoutProbe()
        var columns: [NativeColumnMaterial] = []
        job.pageProbe?.captureNativeColumnMaterial = { columns.append($0) }
        _ = try job.run("main.tex")
        let document = try XCTUnwrap(job.renderedDocument)
        let boxes = columns.flatMap(\.nodes).compactMap { node -> NativeStoredBoxMaterial? in
            if case .box(let material) = node { return material }; return nil
        }
        XCTAssertEqual(columns.count, 5)
        XCTAssertTrue(columns.allSatisfy { $0.unsupportedReasons.isEmpty })
        XCTAssertEqual(document.pages.count, columns.count * 2)
        XCTAssertEqual(columns.flatMap(\.nodes).filter {
            if case .penalty(50) = $0 { return true }; return false
        }.count, 2)
        XCTAssertEqual(boxes.count, 2)
        XCTAssertEqual(boxes.first?.box.material, boxes.last?.box.material)
        XCTAssertEqual(boxes.map { $0.pendingOperations.count }, [1, 1])
        XCTAssertEqual(Set(boxes.flatMap(\.pendingOperations)).count, 2)
        for material in boxes {
            XCTAssertTrue(Set(material.pendingOperations).isDisjoint(with: material.box.writes))
            let list = try XCTUnwrap(material.box.verticalList)
            XCTAssertEqual(list.filter { if case .mark = $0 { return true }; return false }.count, 1)
        }
        for phase in ["first", "second"] {
            XCTAssertEqual(document.messages.filter { $0 == "OUTER:box=" + phase }.count, 2)
            XCTAssertEqual(document.messages.filter { $0 == "OUTER:line=" + phase }.count, 1)
            XCTAssertEqual(document.messages.filter { $0 == "OUTER:following=" + phase }.count, 1)
        }
        XCTAssertFalse(document.messages.filter { $0.hasPrefix("OUTER:cycle=") }.contains { $0.contains("INNER") })
    }

    func testOuterRuleDoesNotTurnIntoALastbox() throws {
        let document = try compile("09-rule-tail.tex")
        // Expansion in typeout's write sees TeX's temporary empty list.
        // The following lastbox still observes the actual rule tail.
        XCTAssertTrue(document.messages.contains("OUTER:tail=-1"))
        XCTAssertTrue(document.messages.contains("OUTER:rule-not-box"))
        XCTAssertFalse(document.messages.contains("OUTER:wrong-rule-box"))
        XCTAssertEqual(document.pages.flatMap(\.rules).count, 1)
    }

    func testHBoxCopiesKeepOriginalMaterialAfterRegisterReplacement() throws {
        let document = try compile("10-hbox-snapshots.tex")
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "BeforeABABAfter")
    }

    func testReaderScalesOuterBoxAndParagraphCoordinatesTogether() throws {
        let raw = try compile("01-vbox-copy.tex")
        let baseline = try XCTUnwrap(raw.pages.first)
        let origin = PageCoordinateOrigin.physicalOneInchSP
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let document = try compile("01-vbox-copy.tex", reader: reader)
                let page = try XCTUnwrap(document.pages.first)
                XCTAssertEqual(page.widthSP, frame.width)
                XCTAssertEqual(page.heightSP, frame.height)
                XCTAssertEqual(page.runs.map(\.text), baseline.runs.map(\.text))
                XCTAssertEqual(page.runs.map(\.xSP), baseline.runs.map { frame.physical(frame.left + $0.xSP - origin) })
                XCTAssertEqual(page.runs.map(\.ySP), baseline.runs.map { frame.physical(frame.top + $0.ySP - origin) })
                XCTAssertEqual(document.messages.filter { $0 == "OUTER:write" }.count, 1)
            }
        }
    }

    func testFullFixtureTraceAndDVIPositionsMatchThePinnedOriginal() throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        XCTAssertFalse(expected.cases.isEmpty)
        for name in expected.cases.keys.sorted() {
            let reference = try XCTUnwrap(expected.cases[name])
            let document = try compile(name)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("OUTER:") }, reference.trace, name)
            XCTAssertEqual(document.pages.count, reference.referenceDocument.pages.count, name)
            for (page, original) in zip(document.pages, reference.referenceDocument.pages) {
                XCTAssertEqual(page.widthSP, original.widthSP, name)
                XCTAssertEqual(page.heightSP, original.heightSP, name)
                XCTAssertEqual(page.runs.map {
                    Reference.Run(texFont: $0.texFont, texSlot: $0.texSlot.map(Int.init), sizeSP: $0.sizeSP,
                                  xSP: $0.xSP, ySP: $0.ySP, advanceSP: $0.advanceSP)
                }, original.runs, name)
                XCTAssertEqual(page.rules.map {
                    Reference.Rule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP)
                }, original.rules, name)
                XCTAssertEqual(page.paintOrder ?? page.runs.indices.map { PaintStep(kind: "run", index: $0) },
                               original.paintOrder, name)
                XCTAssertTrue(page.anchors.isEmpty, name)
            }
        }
    }
}
