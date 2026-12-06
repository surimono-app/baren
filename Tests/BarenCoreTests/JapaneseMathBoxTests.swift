import XCTest
@testable import BarenCore

final class JapaneseMathBoxTests: XCTestCase {
    private func compile(_ material: String, font: String, profile: BarenEngineProfile) throws -> [GlyphRun] {
        let source = #"\documentclass{probe}\pagestyle{empty}\begin{document}\jfont\ja="#
            + font + #" at 10pt \ja\noindent "# + material + #"\par\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                         fontProfile: .computerModern, engineProfile: profile)
        return document.pages.flatMap(\.runs)
    }

    func testPackedJapaneseTextKeepsVirtualFontDataAndGlyphPositions() throws {
        for (profile, font) in [(BarenEngineProfile.pTeX, "jis"), (.upTeX, "upjisr-h")] {
            let reference = try compile(#"\hbox{「日」}"#, font: font, profile: profile)
            let formula = try compile(#"$\hbox{「日」}$"#, font: font, profile: profile)
            XCTAssertEqual(formula.map(\.text), ["「", "日", "」"])
            XCTAssertEqual(formula.map(\.japaneseFont), [font, font, font])
            XCTAssertEqual(formula.map(\.xSP), reference.map(\.xSP))
            XCTAssertEqual(formula.map(\.ySP), reference.map(\.ySP))
            XCTAssertEqual(formula.map(\.advanceSP), reference.map(\.advanceSP))
            XCTAssertEqual(formula.map(\.inkOffsetSP), reference.map(\.inkOffsetSP))
            XCTAssertEqual(formula.map(\.outlineSizeSP), reference.map(\.outlineSizeSP))
            XCTAssertEqual(formula.map(\.japaneseDVICharacter), reference.map(\.japaneseDVICharacter))
            if profile == .pTeX {
                let day = try XCTUnwrap(formula.first { $0.text == "日" })
                XCTAssertEqual(day.japaneseDVICharacter, 18044)
                XCTAssertNotNil(day.outlineSizeSP)
            }
        }
    }
}
