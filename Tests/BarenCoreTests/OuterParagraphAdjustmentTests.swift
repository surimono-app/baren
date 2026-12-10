import Foundation
import XCTest
@testable import BarenCore

final class OuterParagraphAdjustmentTests: XCTestCase {
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\pagestyle{empty}
    """#
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/outer-paragraph-adjustments")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compile(_ name: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex": source(name), "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
    }

    private func texts(_ document: PageDocument) -> [String] {
        document.pages.map { $0.runs.map(\.text).joined() }
    }

    private func outputPenalties(_ document: PageDocument) -> [Int] {
        document.messages.compactMap { message in
            guard message.hasPrefix("BAREN-OUTER-ADJ:output=") else { return nil }
            return Int(message.dropFirst("BAREN-OUTER-ADJ:output=".count).split(separator: ";")[0])
        }
    }

    func testForcedAdjustmentWaitsForItsEntireContainingLine() throws {
        let document = try compile("forced-first-line")
        XCTAssertEqual(texts(document), ["Alphabeta", "Followingline"])
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
        XCTAssertEqual(document.pages.map { $0.runs.first?.ySP }, [
            PageCoordinateOrigin.physicalOneInchSP + 10 * 65536,
            PageCoordinateOrigin.physicalOneInchSP + 10 * 65536
        ])
    }

    func testEmptyAdjustmentContributesNoPaintAndNoExtraPage() throws {
        let document = try compile("empty")
        XCTAssertEqual(texts(document), ["AB"])
        XCTAssertEqual(outputPenalties(document), [-10000])
    }

    func testSeveralPenaltiesInOneAdjustmentDoNotCreateBlankPages() throws {
        let document = try compile("multiple-penalties")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
    }

    func testSeveralAdjustmentsKeepTheirEncounterOrderWithinOneLine() throws {
        let document = try compile("multiple-adjustments")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(outputPenalties(document), [-10001, -10000])
    }

    func testEachFollowingLineCanSupplyAnotherForcedAdjustment() throws {
        let document = try compile("successive-lines")
        XCTAssertEqual(texts(document), ["A", "B", "C"])
        XCTAssertEqual(outputPenalties(document), [-10001, -10002, -10000])
    }

    func testMigratingMarksKeepTheirOrderOnEitherSideOfTheBreak() throws {
        let document = try compile("mark-order")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-OUTER-ADJ:output=") }, [
            "BAREN-OUTER-ADJ:output=-10005;first=before;bottom=before",
            "BAREN-OUTER-ADJ:output=-10000;first=after;bottom=after"
        ])
    }

    func testDeferredWritesRemainInsideTheirLineAndRunOnceAtShipout() throws {
        let document = try compile("line-write")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-OUTER-ADJ:") }, [
            "BAREN-OUTER-ADJ:output=-10005;first=;bottom=",
            "BAREN-OUTER-ADJ:line-write",
            "BAREN-OUTER-ADJ:output=-10000;first=;bottom=",
            "BAREN-OUTER-ADJ:following-write"
        ])
    }

    func testCopiedOutputDoesNotReplayTheAdjustmentAndOwnsEachWriteCopy() throws {
        let input = try source("line-write").replacingOccurrences(of: #"\shipout\box255"#,
            with: #"\shipout\copy255\shipout\box255"#)
        let document = try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern).document
        XCTAssertEqual(texts(document), ["AB", "AB", "C", "C"])
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
        XCTAssertEqual(document.messages.filter { $0 == "BAREN-OUTER-ADJ:line-write" }.count, 2)
        XCTAssertEqual(document.messages.filter { $0 == "BAREN-OUTER-ADJ:following-write" }.count, 2)
    }

    func testDiscardedAdjustedPageDoesNotReviveItsWritesOrConsumeTheFollowingLine() throws {
        let input = try source("line-write").replacingOccurrences(of: #"\shipout\box255"#,
            with: #"\setbox0\box255\global\output\SavedOutput"#)
        let document = try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern).document
        XCTAssertEqual(texts(document), ["C"])
        XCTAssertEqual(outputPenalties(document), [-10005])
        XCTAssertFalse(document.messages.contains("BAREN-OUTER-ADJ:line-write"))
        XCTAssertEqual(document.messages.filter { $0 == "BAREN-OUTER-ADJ:following-write" }.count, 1)
    }

    func testAdjustmentScopeClosesBeforeAftergroupAndPhysicalOutput() throws {
        let document = try compile("group-scope")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(Array(document.messages.filter { $0.hasPrefix("BAREN-OUTER-ADJ:") }.prefix(2)), [
            "BAREN-OUTER-ADJ:inside=inside", "BAREN-OUTER-ADJ:after=outside"
        ])
    }

    func testLeadingAndOtherwiseEmptyMarkersStillBelongToALine() throws {
        XCTAssertEqual(texts(try compile("leading-adjustment")), ["AB", "C"])
        let only = try compile("only-adjustment")
        XCTAssertEqual(texts(only), ["", "C"])
        XCTAssertEqual(outputPenalties(only), [-10005, -10000])
    }

    func testMarkerAfterAnUnbrokenFirstWordKeepsTheFollowingLine() throws {
        let document = try compile("hyphenation")
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertTrue(texts(document)[0].replacingOccurrences(of: "-", with: "").contains("hyphenation"))
        XCTAssertFalse(texts(document)[0].contains("next"))
        XCTAssertEqual(texts(document)[1], "nextword")
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
    }

    func testMarkerFollowsTheFinalPieceOfAnActuallyHyphenatedWord() throws {
        let document = try compile("hyphenation-tail")
        XCTAssertEqual(document.pages.count, 2)
        let runs = try XCTUnwrap(document.pages.first).runs
        let start = try XCTUnwrap(runs.first { $0.text == "h" })
        let tail = try XCTUnwrap(runs.first { $0.text == "a" })
        XCTAssertGreaterThan(tail.ySP, start.ySP)
        XCTAssertEqual(texts(document)[0].replacingOccurrences(of: "-", with: ""), "Xhyphenationnext")
        XCTAssertEqual(texts(document)[1], "word")
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
    }

    func testStandardOutputUsesTheContainingLineBoundaryForAnOrdinaryForcedBreak() throws {
        let document = try compile("standard-output")
        XCTAssertEqual(texts(document), ["AB", "C"])
        for page in document.pages {
            XCTAssertEqual(page.runs.first?.xSP, PageCoordinateOrigin.physicalOneInchSP + 62 * 65536)
        }
    }

    func testStandardSpecialOutputIsDiagnosedInsteadOfBecomingAnOrdinaryBreak() throws {
        XCTAssertThrowsError(try compile("negative/standard-specialoutput")) { error in
            XCTAssertTrue(String(describing: error).contains(
                "LaTeX special output penalties in an outer paragraph vertical adjustment are unsupported"),
                String(describing: error))
        }
    }

    func testSpecialOutputGuardUsesTheRoutineRestoredByAnEarlierAdjustedLine() throws {
        XCTAssertThrowsError(try compile("negative/standard-after-custom")) { error in
            XCTAssertTrue(String(describing: error).contains(
                "LaTeX special output penalties in an outer paragraph vertical adjustment are unsupported"),
                String(describing: error))
        }
    }

    func testForbiddenPenaltyDoesNotForceAnOutputCycle() throws {
        let document = try compile("no-break")
        XCTAssertEqual(texts(document), ["ABC"])
        XCTAssertEqual(outputPenalties(document), [-10000])
    }

    func testNaturalBreakCarriesMarksAndPenaltiesFromAnEarlierSelectedCut() throws {
        let document = try compile("natural-carry-marks")
        let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        let reference = try XCTUnwrap(cases["natural-carry-marks.tex"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-OUTER-ADJ:") },
                       try XCTUnwrap(reference["trace"] as? [String]))
        let referenceDocument = try XCTUnwrap(reference["referenceDocument"] as? [String: Any])
        XCTAssertEqual(document.pages.count, try XCTUnwrap(referenceDocument["pages"] as? [Any]).count)
        XCTAssertEqual(texts(document).joined(), "AgBgCgDg")
    }

    func testNativeMaterialKeepsUnselectedPenaltyAndConsumesTheSelectedBreak() throws {
        let job = EngineJob(project: try ProjectInputs(files: [
            "main.tex": source("multiple-penalties"), "probe.cls": initial
        ]), fontProfile: .computerModern)
        try job.advanceLayoutProbe()
        var columns: [NativeColumnMaterial] = []
        job.pageProbe?.captureNativeColumnMaterial = { columns.append($0) }
        _ = try job.run("main.tex")
        XCTAssertEqual(columns.count, 2)
        let first = try XCTUnwrap(columns.first)
        XCTAssertEqual(first.outputPenalty, -10005)
        XCTAssertEqual(first.nodes.compactMap { node -> Int64? in
            if case .penalty(let value) = node { return value }; return nil
        }, [123])
        XCTAssertTrue(columns.allSatisfy { $0.unsupportedReasons.isEmpty })
    }

    func testReaderPaperScaleAndIndependentFractionalMarginsSurviveTheBreak() throws {
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let document = try compile("successive-lines", reader: reader)
                XCTAssertEqual(texts(document), ["A", "B", "C"])
                for page in document.pages {
                    XCTAssertEqual(page.widthSP, frame.width)
                    XCTAssertEqual(page.heightSP, frame.height)
                    XCTAssertEqual(page.runs.first?.xSP, frame.physical(frame.left))
                    XCTAssertEqual(page.runs.first?.ySP, frame.physical(frame.top + 10 * 65536))
                }
            }
        }
    }

    func testNonPenaltyMaterialIsDiagnosedInsteadOfDropped() throws {
        for material in [#"\kern1pt"#, #"\vskip1pt"#, #"\mark{M}"#,
                         #"\write16{must-not-ship}"#, #"\hbox{visible}"#] {
            let input = #"\documentclass{probe}\begin{document}A\vadjust{"# + material + #"}B\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                                                  fontProfile: .computerModern), material) { error in
                XCTAssertTrue(String(describing: error).contains("Non-penalty material in an outer paragraph vertical adjustment is unsupported"), String(describing: error))
            }
        }
    }
}
