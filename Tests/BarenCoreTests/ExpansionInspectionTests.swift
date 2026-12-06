import Foundation
import XCTest
@testable import BarenCore

final class ExpansionInspectionTests: XCTestCase {
    func testLayoutFailureDuringBoxMeasurementRemainsInspectable() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}\footskip=5000pt\setbox0\hbox{Measured}\end{document}
        """#
        let report = try TeXEngine.inspect(entry: "main.tex", files: ["main.tex": source]) { _ in
            XCTFail("A structural layout failure cannot resume the token stream")
            return .resume
        }
        XCTAssertEqual(report.status, .failed)
        XCTAssertEqual(report.diagnostics.last?.reason, "Layout dimension out of range: footskip")
        XCTAssertEqual(report.diagnostics.last?.point.file, "main.tex")
        XCTAssertTrue(report.inputs.contains("main.tex"))
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source]))
    }

    func testInsertAtErrorKeepsMacroStateAndSourceLine() throws {
        let source = #"""
        \def\log#1{\immediate\write16{BAREN:#1}}
        {\count9=7 \errmessage{fix}
        \ecode\log{value=\the\count9}}\log{outer=\the\count9}
        """#
        var replies: [ExpansionReply] = [.insert(#"\advance\count9 by 5 \log{inserted=\the\inputlineno}"#), .resume]
        let report = try TeXEngine.inspect(entry: "main.tex", files: ["main.tex": source]) { _ in replies.removeFirst() }
        XCTAssertEqual(report.status, .completed)
        XCTAssertEqual(report.diagnostics.map(\.point.line), [2,3])
        XCTAssertEqual(report.messages, ["BAREN:inserted=2","BAREN:value=12","BAREN:outer=0"])
    }

    func testTerminalInsertionDisplaysItsOwnColumnAndTheCallingInput() throws {
        let source = "% comment\n% comment\n" + #"\errmessage{Initial}"#
        var replies: [ExpansionReply] = [.insert(#"\relax   \undefinedInserted"#), .stop]
        let report = try TeXEngine.inspect(entry: "main.tex", files: ["main.tex":source]) { _ in replies.removeFirst() }
        let diag = try XCTUnwrap(report.diagnostics.last)
        XCTAssertEqual(report.status, .stopped)
        XCTAssertEqual(diag.point, SourcePoint(file: "<inserted input>", line: 3, column: 10))
        XCTAssertEqual(diag.inputStack.first, diag.point)
        XCTAssertEqual(diag.inputStack.last?.file, "main.tex")
        XCTAssertEqual(diag.inputStack.last?.line, 3)
    }

    func testLetAndBothFutureletOperandsConsumeOneTeXToken() throws {
        let source = #"""
        \catcode94=7 \def\drop#1{}\def\discard#1\endprobe{}
        \afterassignment\drop\let\one=é\relax
        \ifx\one ^^c3\typeout{let lead}\fi
        \def\peek{\ifx\one ^^c3\typeout{futurelet lead}\fi\discard}
        \futurelet\one\peek é\endprobe
        \afterassignment\discard\futurelet\one é\endprobe
        \ifx\one ^^a9\typeout{futurelet tail}\fi
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":source])
        XCTAssertEqual(result.messages, ["let lead","futurelet lead","futurelet tail"])
    }

    func testDeleteAndInsertResumeTheSameEdef() throws {
        let source = #"\edef\word{a\missing XYZ}\typeout{\word}"#
        var replies: [ExpansionReply] = [.deleteTokens(2), .insert(" B ")]
        let report = try TeXEngine.inspect(entry: "main.tex", files: ["main.tex": source]) { _ in replies.removeFirst() }
        XCTAssertEqual(report.status, .completed)
        XCTAssertEqual(report.diagnostics.count, 1)
        XCTAssertEqual(report.messages, ["a BZ"])
    }

    func testRunawayArgumentIsAbandonedAndParagraphIsReread() throws {
        let source = #"\def\a#1!{\errmessage{wrong}}\def\par{\typeout{PAR}}\a A\par\typeout{after}"#
        let report = try TeXEngine.inspect(entry:"main.tex",files:["main.tex":source]) { _ in .insert(#"\typeout{inserted}"#) }
        XCTAssertEqual(report.status, .completed)
        XCTAssertEqual(report.diagnostics.count, 1)
        XCTAssertEqual(report.messages, ["inserted","PAR","after"])
    }

    func testStopAndStructuralFailureHaveDifferentResultsAndOrdinaryBuildStillFails() throws {
        let broken = ["main.tex":#"\errmessage{stop}\typeout{unreached}"#]
        let stopped = try TeXEngine.inspect(entry:"main.tex",files:broken) { _ in .stop }
        XCTAssertEqual(stopped.status, .stopped)
        XCTAssertTrue(stopped.messages.isEmpty)
        XCTAssertThrowsError(try Baren.compile(entry:"main.tex", files:broken))
        let structural = try TeXEngine.inspect(entry:"main.tex",files:["main.tex":"{"]) { _ in XCTFail(); return .resume }
        XCTAssertEqual(structural.status,.failed)
        XCTAssertEqual(structural.diagnostics.last?.reason, "Unclosed group")
        let clean = try TeXEngine.inspect(entry:"main.tex",files:["main.tex":#"\typeout{ok}"#]) { _ in XCTFail(); return .stop }
        XCTAssertEqual(clean.status,.completed)
        XCTAssertTrue(clean.diagnostics.isEmpty)
    }

    func testRepeatedFaultyInsertionHasABoundAndLaterJobsRemainIndependent() throws {
        let source = ["main.tex": #"\errmessage{before}"#]
        let report = try TeXEngine.inspect(entry:"main.tex",files:source) { _ in .insert(#"\againUndefined"#) }
        XCTAssertEqual(report.status,.failed)
        XCTAssertTrue(["Input stack limit exceeded", "Stream transcript limit exceeded"].contains(report.diagnostics.last?.reason ?? ""))
        XCTAssertGreaterThan(report.diagnostics.count,1)
        XCTAssertThrowsError(try TeXEngine.evaluate(entry:"main.tex",files:source))
    }

    func testRawUTF8AndCaretSpellingSelectTheSameByteCategoryInStandard() throws {
        let source = #"""
        \def\a{é}\def\b{^^c3^^a9}
        \ifcat éA\typeout{same}\else\typeout{different}\fi
        \ifx\a\b\typeout{same macro}\else\typeout{different macro}\fi
        """#
        let result = try TeXEngine.evaluate(entry:"main.tex",files:["main.tex":source])
        XCTAssertEqual(result.messages,["same","same macro"])
    }
}
