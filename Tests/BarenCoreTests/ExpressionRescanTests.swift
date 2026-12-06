import Foundation
import XCTest
@testable import BarenCore

final class ExpressionRescanTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/expression-rescan")
    }

    private func evaluate(_ source: String) throws -> EngineResult {
        let source = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                 with: #"\documentclass{probe}"#)
        let initial = #"\def\normalsize{\fontsize{10}{12}\selectfont}\normalsize"#
        return try EngineJob(project: ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                             fontProfile: .computerModern).run("main.tex")
    }

    func testExpressionsRescanOperandsAndConsumeTerminatorsLikeOriginal() throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in cases.keys.sorted() where cases[name]?["exit"] as? Int == 0 {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            let trace = try evaluate(source).messages.filter { $0.hasPrefix("BAREN-") }
            XCTAssertEqual(trace, cases[name]?["trace"] as? [String], name)
        }
    }

    func testUndefinedRescanAndDirectIntegerBoundariesRemainErrors() throws {
        for (name, reason) in [
            "undefined": "Undefined control sequence",
            "opening-parenthesis": "Expected integer",
            "direct-integer": "Expected integer",
            "direct-leading-point": "Expected integer",
            "direct-internal-unit": "Expected a dimension unit",
            "direct-octal-fraction": "Expected dimension and supported physical unit",
            "oversized-box-integer": "Integer outside supported range",
            "oversized-box-unit": "Dimension overflow",
            "box-advance": "Box dimensions are not arithmetic registers",
            "box-multiply": "Box dimensions are not arithmetic registers",
            "box-divide": "Box dimensions are not arithmetic registers"
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"), encoding: .utf8)
            XCTAssertThrowsError(try evaluate(source), name) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(name): \(error)")
            }
        }
    }

    func testNoexpandUsesTheActivePrimitiveProfile() throws {
        let standard = try EngineJob(project: ProjectInputs(files: [:]), fontProfile: .computerModern)
        var fixed = standard.controlToken("DeclareFixedFont")
        fixed.protected = true
        XCTAssertTrue(standard.actsAsRelaxAfterNoexpand(fixed))
        let japanese = try EngineJob(project: ProjectInputs(files: [:]), fontProfile: .computerModern, engineProfile: .pTeX)
        japanese.pageProfileActive = true
        XCTAssertFalse(japanese.actsAsRelaxAfterNoexpand(fixed))
        for name in ["jis", "kuten", "euc", "sjis", "ucs", "toucs", "tojis", "kansuji", "ptexrevision", "uptexrevision"] {
            var token = japanese.controlToken(name)
            token.protected = true
            XCTAssertTrue(japanese.actsAsRelaxAfterNoexpand(token), name)
        }
        for name in ["kchar", "kcatcode", "ptexversion", "jfont", "skewchar"] {
            var token = japanese.controlToken(name)
            token.protected = true
            XCTAssertFalse(japanese.actsAsRelaxAfterNoexpand(token), name)
        }
    }
}
