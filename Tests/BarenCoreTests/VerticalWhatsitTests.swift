import Foundation
import XCTest
@testable import BarenCore

final class VerticalWhatsitTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String]; let generatedFiles: [String: String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/vertical-whatsits")
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name + ".tex"])
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        // Use the same article defaults as the original observations. The
        // external verifier also loads the actual unchanged article class.
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\raggedbottom\pagestyle{plain}
        """#
        for engine in [BarenEngineProfile.standard, .dvi] {
            let output = try Baren.compileProject(entry: "main.tex", files: [
                "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                         with: #"\documentclass{probe}"#),
                "probe.cls": initial
            ], fontProfile: .computerModern, engineProfile: engine)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("BAREN-VIO:") },
                           expected.trace, name + "/" + engine.rawValue)
            XCTAssertEqual(output.auxiliary.files.filter { $0.key != "main.aux" }, expected.generatedFiles,
                           name + "/" + engine.rawValue)
            XCTAssertTrue(output.document.pages.allSatisfy { $0.rules.allSatisfy { $0.deferredIO == nil } })
            XCTAssertNoThrow(try output.document.classicDVI())
        }
    }

    func testNaturalBoxKeepsDepthAndPhysicalPositions() throws { try compare("01-natural-depth") }
    func testWhatsitOnlyBoxIsNotVoidAndRunsWhenShipped() throws { try compare("02-only-whatsits") }
    func testLeadingWhatsitDeterminesVTopReferencePoint() throws { try compare("03-vtop-first-node") }
    func testVerticalGlueStretchMovesOnlyFollowingOperations() throws { try compare("04-stretch-position") }
    func testEachCopyExpandsWritesAtItsOwnShipout() throws { try compare("05-copy-delayed-expansion") }
    func testDestructiveAndNondestructiveUnboxingKeepOrder() throws { try compare("06-unvbox-and-copy") }
    func testChangedDimensionsPreservePackedInternalPositions() throws { try compare("07-mutated-dimensions") }
    func testSplitPreservesWhatsitsBeforePrunedTopGlue() throws { try compare("08-vsplit-prefix") }
    func testSplitRetainsAWhatsitOnlyRemainder() throws { try compare("09-vsplit-only-tail") }
    func testDiscardedDeferredNodesDoNotRunAndImmediateWritesDo() throws { try compare("10-discard-and-immediate") }
    func testStreamPathsAreScannedEarlyAndContentsExpandedLate() throws { try compare("11-stream-operations") }
    func testSavedAliasesAndImmediatePrefixRetainDeferredPosition() throws { try compare("12-aliases-immediate-prefix") }
    func testWhatsitsBlockLastBoxAndUnskipWithoutChangingDepth() throws { try compare("13-tail-observables") }
    func testUnboxingAndFollowingWhatsitsPreserveReceiverPreviousDepth() throws { try compare("14-prevdepth-unvbox") }
    func testGlueAfterAWhatsitIsALegalVerticalSplit() throws { try compare("15-glue-break-after-whatsit") }
    func testOuterUnboxingPreservesReceiverDepthAndOperationOrder() throws { try compare("16-unbox-outer-page") }
}
