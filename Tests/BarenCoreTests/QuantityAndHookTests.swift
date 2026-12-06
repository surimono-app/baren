import Foundation
import XCTest
@testable import BarenCore

final class QuantityAndHookTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
    }

    private func checkOracle(_ folder: String, entry: String = "probe.tex", expected: String = "expected.txt") throws {
        let root = fixtures.appendingPathComponent(folder)
        let expected = try String(contentsOf: root.appendingPathComponent(expected), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let result = try TeXEngine.evaluate(entry: entry, root: root)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN:") }, expected)
    }

    func testQuantityExpressionsAgainstRealPdfLaTeX() throws {
        try checkOracle("extended-expressions")
    }

    func testConditionalStacksAndQuantitiesAgainstPinnedEngines() throws {
        let root = fixtures.appendingPathComponent("quantity-conditionals")
        for profile: BarenEngineProfile in [.standard, .upTeX] {
            var names = ["conditional-stack", "conditional-types", "list-modes", "integer-dimension", "math-glue", "primitive-identity"]
            if profile == .upTeX { names.append("uptex-conditionals") }
            for name in names {
                let expected = try String(contentsOf: root.appendingPathComponent(name + ".expected"), encoding: .utf8)
                    .split(separator: "\n").map(String.init)
                let result = try Baren.compileProject(entry: name + ".tex", root: root,
                                                      fontProfile: .computerModern, engineProfile: profile)
                XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN:") }, expected, name)
            }
        }
    }

    func testReleaseLabelsAndDateSelectionAgainstKernel() throws {
        for entry in ["current","by-date","by-label","named-current","recent"] {
            try checkOracle("release-selection", entry: entry + ".tex", expected: entry + ".txt")
        }
    }

    func testLookaheadOptionalCommandBodiesMetadataAndAllocations() throws {
        try checkOracle("kernel-lookahead")
    }

    func testFontDefinitionRegistrationsAndFileLoading() throws {
        try checkOracle("nfss-declarations")
    }

    func testQuantityErrorsHaveSourceLocations() throws {
        let expressions = [
            #"\the\dimexpr 1pt/0\relax"#, #"\the\dimexpr 16383pt*2\relax"#,
            #"\the\glueexpr 1pt plus 8192fil*2\relax"#, #"\the\dimexpr(1pt+2pt\relax"#,
            #"\the\glueexpr 1pt*(1+2\relax"#,
            #"\the\dimexpr"# + String(repeating: "(", count: 80) + "1pt" + String(repeating: ")", count: 80)
        ]
        for expression in expressions {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry:"bad.tex", files:["bad.tex":expression]), expression) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.point.file, "bad.tex")
            }
        }
    }

    func testClassOptionQueriesAndDocumentHookOrderAgainstRealKernel() throws {
        try checkOracle("loader-hooks")
        try checkOracle("loader-hooks", entry: "order.tex", expected: "order.txt")
        try checkOracle("loader-hooks", entry: "tails.tex", expected: "tails.txt")
    }

    func testLateBeginRegistrationAndRecursiveEndAreDiagnosed() throws {
        for (source, expected) in [
            (#"\documentclass{baren}\begin{document}\AtBeginDocument{X}\end{document}"#, "only in the preamble"),
            (#"\documentclass{baren}\AtEndDocument{\end{document}}\begin{document}\end{document}"#, "Recursive document hook")
        ] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry:"hook.tex", files:["hook.tex":source])) {
                XCTAssertTrue(String(describing:$0).contains(expected), "\($0)")
            }
        }
    }
}
