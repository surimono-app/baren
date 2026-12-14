import XCTest
@testable import BarenCore

final class MathDeclarationsTests: XCTestCase {
    private func compile(preamble: String = "", _ body: String) throws -> PageDocument {
        let source = #"\documentclass{baren}"# + preamble + #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    func testMathItalicCorrectionLeavesAZeroKernInAnOtherwiseEmptyScript() throws {
        let italicCorrection = try compile(#"{\ttfamily$\fam0\textfont0\font a\mathchar45\sb{\/}b$}"#)
        let explicit = try compile(#"{\ttfamily$\fam0\textfont0\font a\mathchar45_{\kern0pt}b$}"#)
        let actual = italicCorrection.pages[0].runs.filter { $0.role == "math" }
        let expected = explicit.pages[0].runs.filter { $0.role == "math" }
        XCTAssertEqual(actual.map(\.text).joined(), "a-b")
        XCTAssertEqual(actual.map(\.xSP), expected.map(\.xSP))
        XCTAssertEqual(actual.map(\.ySP), expected.map(\.ySP))
    }

    func testSavedMathItalicCorrectionSeparatesLigaturesAndFontKerns() throws {
        let ligature = try compile(#"$\mathrm{ff}$"#)
        let separated = try compile(#"\let\saved\/\def\/{X}$\mathrm{f\saved f}$"#)
        let joined = ligature.pages[0].runs.filter { $0.role == "math" }
        let split = separated.pages[0].runs.filter { $0.role == "math" }
        XCTAssertEqual(joined.map(\.text), ["ff"])
        XCTAssertEqual(split.map(\.text), ["f", "f"])
        let kerned = try compile(#"$\mathrm{AT}$"#).pages[0].runs.filter { $0.role == "math" }
        let plain = try compile(#"$\mathrm{A\/T}$"#).pages[0].runs.filter { $0.role == "math" }
        XCTAssertEqual(kerned.map { $0.xSP - kerned[0].xSP }, [0, 436907])
        XCTAssertEqual(plain.map { $0.xSP - plain[0].xSP }, [0, 491521])
    }

    func testTypewriterAlphabetExposesTheLogicalTextOfItsOT1Slots() throws {
        let doc = try compile(#"$\mathtt{\mathchar"703C\mathchar"707E\mathchar"7027}$"#)
        let runs = doc.pages[0].runs.filter { $0.role == "math" }
        XCTAssertEqual(runs.map(\.text), ["<", "~", "’"])
        XCTAssertEqual(runs.map(\.texSlot), [60, 126, 39])
        XCTAssertEqual(runs.compactMap(\.texFont), Array(repeating: "cmtt10", count: 3))
    }

    func testFormatScriptAliasesKeepTheirCategoryAndWorkAfterCatcodeChanges() throws {
        let doc = try compile(#"\ifx\sp^\ifx\sb_\message{aliases}\fi\fi\catcode`\^=12 \catcode`\_=12 $X\sb{1}\sp{2}$"#)
        XCTAssertTrue(doc.messages.contains("aliases"))
        let actual = doc.pages[0].runs.filter { $0.role == "math" }
        let expected = try compile(#"$X_{1}^{2}$"#).pages[0].runs.filter { $0.role == "math" }
        XCTAssertEqual(actual.count, 3)
        XCTAssertEqual(actual.map(\.texSlot), expected.map(\.texSlot))
        XCTAssertEqual(actual.map(\.xSP), expected.map(\.xSP))
        XCTAssertEqual(actual.map(\.ySP), expected.map(\.ySP))
        XCTAssertEqual(actual.map(\.sizeSP), expected.map(\.sizeSP))
    }

    func testMathAndDelimiterTablesRespectGroupsAndAfterassignment() throws {
        let doc = try compile(preamble: #"\DeclareMathSymbol{\alternate}{\mathord}{letters}{"00}"#,
            #"\typeout{BEFORE=\meaning\alternate/\the\mathcode`A}\def\done{\message{AFTER}}{\afterassignment\done\mathcode`!="2202\relax\delcode`?=\delcode`( A$x!\alternate\left?x\right)$}\message{END=\the\delcode`?}"#)
        XCTAssertTrue(doc.messages.contains(#"BEFORE=\mathchar"100/28993"#))
        XCTAssertTrue(doc.messages.contains("AFTER"))
        XCTAssertTrue(doc.messages.contains("END=-1"))
        let math = doc.pages[0].runs.filter { $0.role == "math" }
        XCTAssertEqual(math.map(\.texSlot), [120, 2, 0, 40, 120, 41])
        XCTAssertEqual(math[2].text, "Γ")
    }

    func testExplicitVariableMathCharUsesCurrentFamily() throws {
        let doc = try compile(#"$ {\fam=0 \mathchar"7141} + {\fam=1 \mathchar"7042}$"#)
        let letters = doc.pages[0].runs.filter { $0.texSlot == 65 || $0.texSlot == 66 }
        XCTAssertEqual(letters.map(\.texFont), ["cmr10", "cmmi10"])
        let grouped = try compile(#"\mathchardef\testmath="7141 $\fam=0 \testmath {\fam=1 \testmath} \testmath \mathchar"7141$."#)
        XCTAssertEqual(grouped.pages[0].runs.filter { $0.texSlot == 65 }.map(\.texFont),
                       ["cmr10", "cmmi10", "cmr10", "cmr10"])
    }

    func testCaseConversionsPreserveUnexpandedCommandsAndActiveCategory() throws {
        let doc = try compile(#"\def\keep{q}{\catcode`!=13 \catcode`?=13 \def?{X}\uccode`!=`?\uppercase{a!\keep}}\message{CODE=\the\uccode`!}"#)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "AXq")
        XCTAssertTrue(doc.messages.contains("CODE=0"))
    }

    func testHashBraceDelimiterRestoresTheActualOpeningToken() throws {
        let doc = try compile(#"\def\with#1#{[#1]}\def\next#{*}\message{A=\with alpha{one}/\next{two}}"# + "A")
        XCTAssertTrue(doc.messages.contains("A=[alpha]{one}/*{two}"))
    }

    func testRepeatHasTheMeaningOfFiWhenSkippingLoopBodies() throws {
        let doc = try compile(#"\iffalse\loop\ifnum3>2 z\repeat\else\count0=0\loop\advance\count0 by 1 \ifnum\count0<3 x\repeat\fi A\message{N=\number\count0}"#)
        XCTAssertTrue(doc.messages.contains("N=3"))
    }

    func testMuRegisterIdentityAndArithmeticStaySeparateFromPhysicalGlue() throws {
        let doc = try compile(#"\muskipdef\A=22 \skipdef\B=22 \A=2.5mu plus 1fil minus 2mu \advance\A by1mu \B=9pt \message{G=\the\A/\the\B}A$1\mkern-\A 2$"#)
        XCTAssertTrue(doc.messages.contains("G=3.5mu plus 1.0fil minus 2.0mu/9.0pt"))
        XCTAssertThrowsError(try compile(#"\skip0=\thinmuskip A"#))
        XCTAssertThrowsError(try compile(#"\muskip0=1pt A"#))
    }

    func testInvalidValuesAndDuplicateControlSequencesHaveDiagnostics() {
        for source in [#"\mathcode`A=32769"#, #"\delcode`?=16777216"#, #"\uccode256=0"#,
                       #"\DeclareMathSymbol{\foo}{\mathord}{unknown}{0}"#,
                       #"\def\foo{abc}\DeclareMathSymbol{\foo}{\mathord}{letters}{1}"#] {
            XCTAssertThrowsError(try compile(preamble: source, "A"), source)
        }
    }

    func testStockSymbolTablesDoNotOverrideEachOther() {
        let base = Set(MathSymbol.baseSymbols.keys)
        let circled = Set(MathSymbol.circledOperators.keys)
        let additional = Set(MathSymbol.binaryAndRelationSymbols.keys)
        XCTAssertTrue(base.isDisjoint(with: circled))
        XCTAssertTrue(base.isDisjoint(with: additional))
        XCTAssertTrue(circled.isDisjoint(with: additional))
    }
}
