import Foundation
import XCTest
@testable import BarenCore

final class FontEncodingTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/hyperref-nfss")
    }

    private func check(_ name: String) throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let expected = try JSONDecoder().decode([String].self,
            from: Data(contentsOf: fixtures.appendingPathComponent(name + ".expected.json")))
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN:") }, expected)
    }

    func testEncodingRequestUpdateDispatchAndGroupRestorationMatchLaTeX() throws {
        try check("encoding")
    }

    func testSelectionUpdatesSizeBeforeEncodingEvenWithoutMetricChanges() throws {
        try check("selection")
    }

    func testSelectfontHookRunsBeforeSizeAndEncodingAndConsumesNextOnce() throws {
        try check("selection-hook")
    }

    func testLoadedMathFamilySkewCharactersMatchLaTeX() throws {
        try check("skewchar")
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\skewchar\textfont1=12"#]))
    }

    func testUncachedArgumentTakingFallbackInEdefMatchesLaTeX() throws {
        try check("fallback-edef")
    }

    func testUnavailableEncodingAndSymbolsFailExplicitly() throws {
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\fontencoding{Unknown}"#])) {
            XCTAssertTrue(String(describing: $0).contains("Unknown font encoding"))
        }
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\DeclareTextCommand\OnlyThere{OT1}{X}\DeclareFontEncoding{Xx}{}{}\begin{document}\makeatletter\fontencoding{Xx}\enc@update\OnlyThere\end{document}"#])) {
            XCTAssertTrue(String(describing: $0).contains("unavailable in encoding Xx"))
        }
    }

    func testNormalfontRestoresEncodingDispatch() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\makeatletter
        \DeclareFontEncoding{Xx}{}{}
        \DeclareTextCommand\Word{OT1}{A}
        \DeclareTextCommand\Word{Xx}{B}
        \begin{document}\fontencoding{Xx}\enc@update\Word\normalfont\Word\end{document}
        """#], fontProfile: .computerModern)
        XCTAssertEqual(document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined(), "BA")
    }
}
