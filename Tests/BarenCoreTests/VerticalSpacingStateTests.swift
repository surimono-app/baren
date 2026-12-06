import Foundation
import XCTest
@testable import BarenCore

final class VerticalSpacingStateTests: XCTestCase {
    private func specimen(_ name: String, paragraphSkip: String? = nil) throws -> CompilationOutput {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var input = try String(contentsOf: root.appendingPathComponent("Examples/\(name)/main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{spacing}"#)
        if let paragraphSkip {
            input = input.replacingOccurrences(of: #"\parskip=0pt"#, with: "\\parskip=" + paragraphSkip)
        }
        let cls = #"""
        \ProvidesClass{spacing}
        \paperheight=400pt\textwidth=150pt\textheight=335pt\onecolumn
        \topsep=8pt plus2pt minus4pt\partopsep=2pt plus1pt minus1pt
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "spacing.cls": cls],
                                        fontProfile: .computerModern)
    }

    func testCenterAfterHeadingPreservesTheHeadingAfterSkip() throws {
        // Original article.cls: heading A -> centered B = 4pt after-skip
        // plus 12pt baseline; the normal 10pt center topsep is suppressed.
        let result = try specimen("center-after-heading")
        XCTAssertEqual(result.document.pages.count, 1)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABC")
        let origin = try XCTUnwrap(runs.first).ySP
        XCTAssertEqual(runs.map { $0.ySP - origin }, [0, 1048576, 2490368])
    }

    func testFloatConsumesTheEarlierVerticalGlueBeforeFollowingAddVSpace() throws {
        // Original pdfTeX sees lastskip=0 after the float's output cycle,
        // for both zero and nonzero parskip. The earlier 6pt skip survives
        // above the float and must not be subtracted a second time below it.
        for paragraphSkip in ["0pt", "3pt plus1pt minus2pt"] {
            let result = try specimen("float-following-vspace", paragraphSkip: paragraphSkip)
            XCTAssertEqual(result.document.pages.count, 1)
            let runs = result.document.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "ABC")
            let origin = try XCTUnwrap(runs.first).ySP
            XCTAssertEqual(runs.map { $0.ySP - origin }, [0, 1627476, 3724628])
            XCTAssertEqual(result.document.messages, ["BAREN-SPACING:LASTSKIP=0"])
        }
    }

    func testHereFloatConsumesTheHeadingNoBreakStateBeforeAnotherCenter() throws {
        // Original addtocurcol clears the heading state when the here-float
        // is placed. The following center therefore has its usual topsep.
        let result = try specimen("center-after-heading-float")
        XCTAssertEqual(result.document.pages.count, 1)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "AXBC")
        let origin = try XCTUnwrap(runs.first).ySP
        XCTAssertEqual(runs.map { $0.ySP - origin }, [0, 1496404, 3724628, 5166420])
    }

    func testDiscardedGlueCanBeObservedWithoutChangingThePageOrigin() throws {
        let result = try specimen("vertical-glue-observation")
        XCTAssertEqual(result.document.pages.count, 2)
        let first = try XCTUnwrap(result.document.pages.first)
        let second = try XCTUnwrap(result.document.pages.last)
        XCTAssertEqual(first.runs.map(\.text).joined(), "AB")
        XCTAssertEqual(second.runs.map(\.text).joined(), "C")
        let origin = try XCTUnwrap(first.runs.first).ySP
        XCTAssertEqual(try XCTUnwrap(first.runs.last).ySP - origin, 20 * 65536)
        XCTAssertEqual(try XCTUnwrap(second.runs.first).ySP, origin)
        XCTAssertEqual(result.document.messages, [
            "BAREN-SPACING:TOP=393216", "BAREN-SPACING:TOP-GROW=655360",
            "BAREN-SPACING:TOP-KEEP=655360", "BAREN-SPACING:TOP-REDUCE=524288",
            "BAREN-SPACING:TOP-KERN=0", "BAREN-SPACING:BODY=393216",
            "BAREN-SPACING:BODY-GROW=655360", "BAREN-SPACING:BODY-REDUCE=524288",
            "BAREN-SPACING:NEW-PAGE=458752", "BAREN-SPACING:NEW-PAGE-GROW=589824"])
    }
}
