import Foundation
import XCTest
@testable import BarenCore

final class ExplicitOutputRoutineTests: XCTestCase {
    func testForcedOutputCapturesBoxesMarksAndRestoresTheOutputGroup() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/output-routine-capture")
        let source = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTPUT:") }, expected)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "AgBq")
    }

    func testOutputIntegersRespectTheirDifferentScopeRules() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \outputpenalty=17 \deadcycles=3 \maxdeadcycles=5
        {\outputpenalty=21 \deadcycles=4 \maxdeadcycles=6}
        \message{SCOPE=\the\outputpenalty/\the\deadcycles/\the\maxdeadcycles}
        \let\limit\maxdeadcycles\let\cycles\deadcycles
        {\global\advance\limit2\advance\cycles1}
        \message{GLOBAL=\the\outputpenalty/\the\cycles/\the\limit}
        \deadcycles=0 X\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages, ["SCOPE=17/4/5", "GLOBAL=17/5/7"])
    }

    func testUnconsumedOutputBoxIsDiagnosed() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \output{\relax}\setbox0\vbox{\hbox{A}\penalty-12000}\unvbox0\penalty0
        \end{document}
        """#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) {
            XCTAssertTrue(String(describing: $0).contains("Output routine did not use all of box 255"), String(describing: $0))
        }
    }
}

extension ExplicitOutputRoutineTests {
    func testEmptyVerticalMaterialPreservesDimensionsTypeAndDetachedBoxes() throws {
        // The minimal baren class does not select article's initial font/strut.
        try checkOutputFixture("empty-material", prefix: "EMPTY:", pages: 1, text: "ABCDE",
                               setup: #"\fontsize{10}{12}\selectfont"#)
    }

    func testConsumedOutputNodesDoNotExhaustTheLiveContributionBudget() throws {
        try checkOutputFixture("live-budget", prefix: "RESULT=", pages: 1, text: "X")
    }

    func testDiscardedPrefixDoesNotConsumeTheLiveOutputBudget() throws {
        try checkOutputFixture("live-budget-padded", prefix: "RESULT=", pages: 1, text: "X")
    }

    func testAnOuterBoxCannotBeShadowedByAnEmptyCustomPageTail() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/output-routine-tail-shadow")
        let source = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let result = try TeXEngine.inspect(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern) { _ in .stop }
        XCTAssertNotEqual(result.status, .completed)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("RESULT:") }, ["RESULT:A=3.0pt", "RESULT:B=0.0pt"])
        XCTAssertTrue(result.diagnostics.contains { $0.reason == "Custom TeX output routine is not supported at page output" })
    }

    func testStandardOutputRestoresTheTailBeforeFollowingGlueAndGroupChanges() throws {
        try checkOutputFixture("restore-tail", prefix: "RESTORE:", pages: 3, text: "ABC")
    }

    func testNaturalCustomOutputKeepsTheBestEarlierBreakAndTransfersRemainingMarks() throws {
        try checkOutputFixture("natural", prefix: "NATURAL:", pages: 2, text: "ABCD")
    }

    func testCustomOutputTailDoesNotLeakIntoHorizontalLists() throws {
        try checkOutputFixture("tail-modes", prefix: "MODES:", pages: 1, text: "A")
    }

    private func checkOutputFixture(_ name: String, prefix: String, pages: Int, text: String, setup: String = "") throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/output-routine-" + name)
        let source = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let prepared = source.replacingOccurrences(of: #"\begin{document}"#, with: #"\begin{document}"# + setup)
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": prepared], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix(prefix) }, expected)
        XCTAssertEqual(doc.pages.count, pages)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), text)
    }

    func testCustomOutputTailUsesContributionsThenThePageBuilderCache() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/output-routine-tail")
        let source = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TAIL:") }, expected)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testWriteExpansionLastPenaltyHasNoCurrentList() throws {
        let source = #"\documentclass{baren}\begin{document}\setbox0=\vbox{\hbox{A}\penalty321\edef\Read{\number\lastpenalty}\typeout{ACTUAL=\Read}\typeout{WRITE=\number\lastpenalty}}\box0\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages, ["ACTUAL=321", "WRITE=0"])
    }

    func testPendingCustomPageDimensionsRemainVisible() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/output-routine-page-queries")
        let source = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages, ["SEM-PENDING=2621440/655360"])
    }

    func testStockShipoutResetsCyclesAfterWritesAndGlueDoesNotTriggerOutput() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures")
        for (name, prefix) in [("shipout", "SHIP:"), ("trigger", "TRIGGER:"), ("trigger-box", "BOXTRIGGER:")] {
            let root = fixtures.appendingPathComponent("output-routine-" + name)
            let source = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
            let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
                .split(separator: "\n").map(String.init)
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix(prefix) }, expected, name)
            XCTAssertEqual(doc.pages.count, name == "shipout" ? 2 : 1, name)
        }
    }

    func testOutputDepthPendingContributionsAndPriorPageMarks() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures")
        for (name, prefix) in [("depth", "DEPTH:"), ("prior-marks", "PRIOR:"), ("contributions", "CONTRIB:")] {
            let root = fixtures.appendingPathComponent("output-routine-" + name)
            let source = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
            let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
                .split(separator: "\n").map(String.init)
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix(prefix) }, expected, name)
            XCTAssertEqual(doc.pages.count, name == "prior-marks" ? 2 : 1, name)
        }
    }

    func testFormatOutputBoxesHaveIndependentStorage() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/output-format-boxes")
        let source = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BOXES:") }, expected)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "OutHoldLeft")
    }

    func testReturnedMaterialRunsBeforeTheFollowingInputAndOutputPenaltyIsGlobal() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/output-routine-return")
        let source = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("RETURN:") }, expected)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "Returned")
    }

    func testDeadCycleLimitAndUnsupportedOutputBoundaryDoNotLoseMaterial() throws {
        func compile(_ routine: String, tail: String = #"\penalty0"#) throws -> PageDocument {
            let source = #"\documentclass{baren}\begin{document}\deadcycles=0\maxdeadcycles=2\output{"#
                + routine + #"}\setbox0\vbox{\hbox{A}\penalty-12000}\unvbox0"# + tail + #"\end{document}"#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        }
        XCTAssertThrowsError(try compile(#"\unvbox255\penalty-12000"#)) {
            XCTAssertTrue(String(describing: $0).contains("2 consecutive dead cycles"), String(describing: $0))
        }
        XCTAssertThrowsError(try compile(#"\aftergroup\relax\setbox0\box255"#)) {
            XCTAssertTrue(String(describing: $0).contains("Aftergroup at the output-routine boundary"), String(describing: $0))
        }
        XCTAssertThrowsError(try compile(#"\setbox0\box255"#, tail: "\\endinput\n")) {
            XCTAssertTrue(String(describing: $0).contains("Unprocessed custom output material"), String(describing: $0))
        }
        XCTAssertThrowsError(try compile(#"\setbox0\box255"#, tail: #"\unskip\penalty0"#)) {
            XCTAssertTrue(String(describing: $0).contains("Removing pending custom output nodes"), String(describing: $0))
        }
    }
}
