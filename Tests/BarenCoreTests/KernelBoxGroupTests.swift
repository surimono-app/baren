import Foundation
import XCTest
@testable import BarenCore

final class KernelBoxGroupTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/kernel-box-groups")
    }
    private func compile(_ name: String, profile: BarenEngineProfile) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        return try Baren.compile(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#),
            "probe.cls": #"""
            \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
            \paperwidth=8.5in\paperheight=11in
            \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
            \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
            \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
            \onecolumn\pagestyle{plain}
            """#
        ], fontProfile: .computerModern, engineProfile: profile)
    }
    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let row = try XCTUnwrap(expected.cases[name])
        XCTAssertEqual(row.exit, 0)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let document = try compile(name, profile: profile)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-KBOX:") }, row.trace, name)
            XCTAssertEqual(document.pages.count, 1, name)
        }
    }
    func testColorGroupsRestoreLocalStateAndExposeTheirRealGroupKind() throws { try compare("group-scope.tex") }
    func testColorGroupUsesTheCurrentBeginHelper() throws { try compare("current-begin.tex") }
    func testSavedWrapperRetainsItsBodyAndUsesTheCurrentBeginHelper() throws { try compare("saved-wrapper.tex") }
    func testColorGroupUsesTheCurrentEndgrafHelper() throws { try compare("current-endgraf.tex") }
    func testNestedColorGroupsRunAftergroupAfterRestoringTheirState() throws { try compare("aftergroup.tex") }
    func testCopiedBoxesWriteTwiceAndDiscardedBoxesNeverWrite() throws { try compare("box-copy-discard.tex") }
    func testCounterAdditionInAVerticalBoxUsesTheGlobalAssignment() throws { try compare("counter-vbox.tex") }
    func testCountersUseTheCurrentRegisterAlias() throws { try compare("counter-current-register.tex") }
    func testEachCounterAssignmentRunsItsPendingHook() throws { try compare("counter-assignment-hook.tex") }
    func testNegativeGlobaldefsMakesCounterAssignmentsLocal() throws { try compare("counter-negative-globaldefs.tex") }
    func testPositiveGlobaldefsPreservesCounterAssignments() throws { try compare("counter-positive-globaldefs.tex") }
    func testCounterAssignmentsInsideEveryvboxFollowOrdinaryExecution() throws { try compare("counter-vbox-hook.tex") }
    func testAnUndefinedCounterRemainsAnExplicitError() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try compile("negative/undefined-counter.tex", profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Undefined LaTeX counter: missing"))
            }
        }
    }
}
