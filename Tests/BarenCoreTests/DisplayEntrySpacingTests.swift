import Foundation
import XCTest
@testable import BarenCore

final class DisplayEntrySpacingTests: XCTestCase {
    private func specimen(_ name: String) throws -> CompilationOutput {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let input = try String(contentsOf: root.appendingPathComponent("Examples/\(name)/main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#,
                                  with: #"\documentclass{baren}\paperheight=400pt\textheight=335pt"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": input], fontProfile: .computerModern)
    }

    func testDisplayAlignmentChangesOnlyTheFollowingRows() throws {
        // pdfTeX 1.40.26, unmodified article.cls and Computer Modern TFM.
        // A vertical-mode display must also create its empty paragraph before
        // openup changes the baseline, line-skip and line-skip-limit registers.
        let result = try specimen("display-entry-spacing")
        XCTAssertEqual(result.document.pages.count, 1)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABCDEFGHIJ")
        let origin = try XCTUnwrap(runs.first).ySP
        XCTAssertEqual(runs.map { $0.ySP - origin },
                       [0, 786432, 1572864, 3211264, 4194304, 5636096,
                        6422528, 8847360, 9830400, 11272192])
        XCTAssertEqual(result.document.messages, ["BAREN-SPACING:PREVGRAF=0",
            "BAREN-SPACING:BASELINE=786432", "BAREN-SPACING:RESTORED=786432"])
    }

    func testEveryDisplayRunsAfterThePrecedingParagraphHasBeenPacked() throws {
        // The 17pt everydisplay baseline affects formula placement; the two
        // preceding body lines still have their original 12pt baseline.
        let result = try specimen("display-entry-everydisplay")
        XCTAssertEqual(result.document.pages.count, 1)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABCxDEyF")
        let origin = try XCTUnwrap(runs.first).ySP
        XCTAssertEqual(runs.map { $0.ySP - origin },
                       [0, 786432, 1572864, 2686976, 3866624, 4653056, 6553600, 7733248])
        XCTAssertEqual(result.document.messages, ["BAREN-SPACING:RESTORED=786432"])
    }
}
