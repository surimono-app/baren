import Foundation
import XCTest
@testable import BarenCore

final class ExplStringVariantTests: XCTestCase {
    // Expected messages were recorded with upLaTeX, LaTeX 2024-11-01 PL2
    // and l3kernel 2025-01-18. Neither TeX Live nor a Japanese class is
    // required to run the native regression.
    private func checkReference(_ name: String) throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-jlreq")
        let input = try String(contentsOf: folder.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let expected = try String(contentsOf: folder.appendingPathComponent(name + ".expected"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let main = #"\documentclass{baren}\begin{document}\input{probe.tex}X\end{document}"#
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex": main, "probe.tex": input],
                                       engineProfile: .upTeX)
        XCTAssertEqual(output.messages.filter { $0.hasPrefix("TEST-") }, expected)
    }

    func testStringsGeneratedVariantsAndPropertyTokensMatchUpLaTeX() throws {
        try checkReference("operations")
    }

    func testNestedConditionsDuringDimensionIntegerAndCaseLookaheadMatchTeX() throws {
        try checkReference("conditionals")
    }

    func testPropertyAndSequenceCollectionsMatchUpLaTeX() throws {
        try checkReference("collections")
    }

    func testPageStyleAndConditionalConstructionMatchUpLaTeX() throws {
        try checkReference("page-style")
    }

    func testUnsupportedConversionCannotReuseAnExistingAdapter() {
        let source = #"\ExplSyntaxOn\cs_new:Nn\sample:NN{}\cs_generate_variant:Nn\sample:NN{VN}\ExplSyntaxOff"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported expl3 variant"))
        }
    }

    func testDualMathAlphabetKeepsBothFamiliesSelectedInsideItsArgument() throws {
        let source = #"""
        \documentclass{baren}
        \DeclareSymbolFont{mymincho}{JY2}{mc}{m}{n}
        \DeclareSymbolFontAlphabet{\SpecialLatin}{operators}
        \DeclareSymbolFontAlphabet{\SpecialJP}{mymincho}
        \reDeclareMathAlphabet{\Together}{\SpecialLatin}{\SpecialJP}
        \begin{document}
        $\Together{\typeout{TEST-alphabet=\ifnum\fam=\symoperators L\else?\fi/\ifnum\jfam=\symmymincho J\else?\fi}X}$
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], engineProfile: .upTeX)
        XCTAssertEqual(doc.messages, ["TEST-alphabet=L/J"])
    }
}
