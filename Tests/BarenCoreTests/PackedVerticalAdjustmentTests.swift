import Foundation
import XCTest
@testable import BarenCore

final class PackedVerticalAdjustmentTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/packed-vertical-adjustments")

    private func compile(_ name: String) throws -> PageDocument {
        let original = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let source = original.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                 fontProfile: .computerModern)
    }

    private func expected(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
        let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return (root["cases"] as! [String: [String: Any]])[name + ".tex"]!
    }

    private func check(_ name: String, pages: Int) throws {
        let result = try compile(name)
        XCTAssertEqual(result.pages.count, pages, name)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-ADJ:") },
                       try expected(name)["trace"] as! [String], name)
    }

    func testAdjustmentsFollowTheContainingLineWithoutChangingItsDimensions() throws {
        try check("boxed-kern-rule", pages: 1)
        try check("boxed-multiline", pages: 1)
    }

    func testMultipleAndNestedAdjustmentsPreserveListOrder() throws {
        try check("multiple-adjustments", pages: 1)
        try check("nested-adjustments", pages: 1)
    }

    func testAdjustmentGroupRestoresLocalsRunsAftergroupAndOmitsEveryvbox() throws {
        try check("group-aftergroup", pages: 1)
    }

    func testParentPreviousDepthRemainsThatOfTheParagraphLine() throws {
        try check("previous-depth-state", pages: 1)
    }

    func testCopiedAndUnusedBoxesKeepTheirAdjustmentMaterial() throws {
        try check("copied-adjustments", pages: 1)
        try check("unshipped-adjustment", pages: 0)
    }

    func testAnOtherwiseEmptyLineRetainsItsFullWidthBeforeItsAdjustment() throws {
        try check("only-adjustment", pages: 1)
        let document = try compile("only-adjustment")
        let note = try XCTUnwrap(document.pages.first?.runs.first)
        XCTAssertEqual(note.xSP, 8_799_519)
    }

    func testHorizontalUnboxingStartsAPackedParagraphAndConsumesOnlyUnhboxSources() throws {
        try check("unbox-strut-paragraph", pages: 1)
        try check("unbox-copy-remove", pages: 1)
        try check("unbox-empty-and-void", pages: 1)
        try check("unbox-zero-indent", pages: 1)
    }

    func testHorizontalUnboxingRunsEveryparBeforeReadingItsSource() throws {
        try check("unbox-everypar-before-source", pages: 1)
        try check("unbox-everypar-before-register", pages: 1)
        try check("unbox-everypar-void", pages: 1)
    }

    func testUnboxedMaterialPreservesBreaksFontAndCurrentSpaceFactor() throws {
        try check("unbox-breakable-material", pages: 1)
        try check("unbox-font-and-spacefactor", pages: 1)
    }

    func testRepeatedUnboxingCopiesDelayedPositionsAndKeepsFollowingAdjustments() throws {
        try check("unbox-delayed-adjustments", pages: 2)
    }

    func testHorizontalUnboxingRejectsAVerticalSource() throws {
        let name = "unbox-vertical-source"
        let diagnostic = try expected(name)["diagnostic"] as! String
        XCTAssertThrowsError(try compile(name)) { error in
            XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
        }
    }

    func testOtherModesAndInvalidExtentRemainExplicitBoundaries() throws {
        for name in ["restricted-hbox", "vertical-mode", "extent-to"] {
            let diagnostic = try expected(name)["diagnostic"] as! String
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }

    func testOuterParagraphKeepsNonPenaltyMaterialAsAnExplicitBoundary() throws {
        XCTAssertThrowsError(try compile("outer-paragraph")) { error in
            XCTAssertTrue(String(describing: error).contains("Non-penalty material in an outer paragraph vertical adjustment is unsupported"), String(describing: error))
        }
    }

    func testPunctuationAndLeadingAdjustmentKeepOriginalHyphenation() throws {
        try check("adjustment-word", pages: 1)
        try check("word-punctuation-control", pages: 1)
    }

    func testTrailingAdjustmentsFollowTheLastHyphenatedWordPiece() throws {
        for name in ["hyphenation-before-adjustment", "hyphenation-before-two-adjustments",
                     "word-adjustment-punctuation", "punctuation-adjustment"] {
            try check(name, pages: 1)
            let runs = try compile(name).pages.flatMap(\.runs)
            let note = try XCTUnwrap(runs.first { $0.text == "Z" })
            // Computer Modern output retains individual glyph runs. The
            // unique 'a' starts the final piece of hy-phen-ation.
            let suffix = try XCTUnwrap(runs.first { $0.text == "a" })
            let prefix = try XCTUnwrap(runs.first { $0.text == "h" })
            XCTAssertGreaterThan(suffix.ySP, prefix.ySP)
            XCTAssertGreaterThan(note.ySP, suffix.ySP)
        }
    }
}
