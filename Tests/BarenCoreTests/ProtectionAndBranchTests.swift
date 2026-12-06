import Foundation
import XCTest
@testable import BarenCore

final class ProtectionAndBranchTests: XCTestCase {
    private func run(_ source: String) throws -> EngineResult {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":source])
    }

    private func checkReferenceFixture(_ folder: String) throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/" + folder)
        let source = try String(contentsOf: path.appendingPathComponent("probe.tex"), encoding: .utf8)
        let expected = try String(contentsOf: path.appendingPathComponent("expected.txt"), encoding: .utf8)
        XCTAssertEqual(try run(source).messages, expected.split(separator: "\n").map(String.init))
    }

    func testMacroProtectionAndAssignmentOrderMatchReference() throws {
        try checkReferenceFixture("protection")
    }

    func testNumberedDimensionsAndAllocatorMatchReference() throws {
        try checkReferenceFixture("numbered-dimensions")
    }

    func testCaseAndOddMarkersMatchReference() throws {
        try checkReferenceFixture("case-branches")
    }

    func testTypesettingExecutesProtectedCommandAndOptionalRobustArgument() throws {
        let result = try run(#"\protected\def\stamp{old}\edef\frozen{\stamp}\protected\def\stamp{new}\DeclareRobustCommand*\word[2][yes]{#1:#2}\frozen/\word{a}/\word[no]{b}\bye"#)
        let texts = result.events.compactMap { event -> String? in
            if case .text(let text,_) = event { return text }
            return nil
        }.joined()
        XCTAssertEqual(texts, "new/yes:a/no:b")
    }

    func testExpandedPrefixOrderAndGroupRestoration() throws {
        let source = #"\def\alpha{X}{\global\protected\long\def\work{\alpha}}\edef\copy{\work}\def\alpha{Y}\copy\bye"#
        let result = try run(source)
        XCTAssertTrue(result.events.contains { if case .text("Y",_) = $0 { return true }; return false })
    }

    func testOuterControlAndProtectedTextScanning() throws {
        let source = #"\outer\def\O{X}\edef\saved{\noexpand\O}\message{\noexpand\O}\protected\def\word{Title}\section{\word}\bye"#
        let result = try run(source)
        XCTAssertEqual(result.messages, [#"\O "#])
        XCTAssertTrue(result.events.contains { if case .heading("Title", _) = $0 { return true }; return false })
        for text in [#"\outer\def\O{X}\def\save{\O}"#, #"\def\save{\O}\outer\def\O{X}\message{\save}"#,
                     #"\outer\def\O{X}\iffalse\O\fi"#, #"\outer\def\O{X}\def\take#1{}\take{\O}"#] {
            XCTAssertThrowsError(try run(text)) { error in XCTAssertTrue(String(describing:error).contains("outer"), text) }
        }
    }

    func testFontRelativeUnitsMatchTheFixedFontMetrics() throws {
        try checkReferenceFixture("font-relative")
    }

    func testUnexpectedBranchesAndInvalidPrefixesReportErrors() {
        for source in [#"\or"#, #"\iftrue text\or more\fi"#, #"\ifcase-1x\else y\or z\fi"#,
                       #"\protected\count0=1"#, #"\protected"#, #"\afterassignment"#,
                       #"\aftergroup"#, #"\MakeRobust\nosuchcontrol"#] {
            XCTAssertThrowsError(try run(source), source)
        }
    }
}
