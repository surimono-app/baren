import XCTest
@testable import BarenCore

final class ExplTokenLookaheadTests: XCTestCase {
    private func compile(_ input: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\ExplSyntaxOn"# + "\n" + input
            + #"\typeout{SIZE=\number\wd0/\number\ht0/\number\dp0}\box0\ExplSyntaxOff\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Expansion results and box dimensions are from the pinned LaTeX format.
    func testActiveControlMatchesItsOwnCategoryAndCode() throws {
        let page = try compile(#"""
        \catcode33=13\relax\def!{A}
        \setbox0=\hbox{\peek_charcode:NTF !{Y}{N}!\peek_catcode:NTF !{Y}{N}!}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1856856/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YAYA")
    }

    func testActiveControlIsNotExpandedDuringCodeAndCategoryLookahead() throws {
        let page = try compile(#"""
        \catcode33=13\relax\def!{A}
        \setbox0=\hbox{\peek_charcode:NTF A{Y}{N}!\peek_catcode:NTF A{Y}{N}!}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1966084/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "NANA")
    }

    func testProtectedMacroRetainsIdentityAsTheSearchToken() throws {
        let page = try compile(#"""
        \def\X{A}\protected\def\P{A}
        \setbox0=\hbox{\expandafter\peek_meaning:NTF\noexpand\P{Y}{N}\P}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=928428/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YA")
    }

    func testMeaningKeepsMatchingAndMismatchingLetters() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_meaning:NTF A{Y}{N}A\peek_meaning:NTF B{Y}{N}C}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1893265/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YANC")
    }

    func testLetAliasIsObservedWithoutExpandingIt() throws {
        let page = try compile(#"""
        \def\X{AB}\let\Y=\X
        \setbox0=\hbox{\peek_meaning:NTF\X{Y}{N}\Y\peek_meaning_remove:NTF\X{P}{Q}\Y R}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=2321071/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YABPR")
    }

    func testMeaningDoesNotExpandAMacroToItsFirstLetter() throws {
        let page = try compile(#"""
        \def\M{A}
        \setbox0=\hbox{\peek_meaning:NF A{N}\M\peek_meaning:NT A{Y}A}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1911470/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "NAYA")
    }

    func testCharacterAndCategoryAreDifferentTests() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_charcode:NTF a{Y}{N}b\peek_catcode:NTF a{Y}{N}b}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1711222/455111/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "NbYb")
    }

    func testMeaningRemovalConsumesOnlyOneMatch() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_meaning_remove:NTF A{Y}{N}AA\peek_meaning_remove:NF A{P}B}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1838653/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YAPB")
    }

    func testSpaceCanBeMatchedAndRemoved() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_meaning_remove:NTF\c_space_token{Y}{N}~A}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=928428/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YA")
    }

    func testRemoveSpacesLeavesTheFirstLetter() throws {
        let page = try compile(#"""
        \setbox0=\hbox{A\peek_remove_spaces:n{B}~C}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1429052/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testLocalLookaheadReplaysInput() throws {
        let page = try compile(#"""
        \def\test{\ifx\l_peek_token A Y\else N\fi}
        \setbox0=\hbox{\peek_after:Nw\test A}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=928428/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YA")
    }

    func testGlobalLookaheadSurvivesGroup() throws {
        let page = try compile(#"""
        \def\test{\ifx\g_peek_token A Y\else N\fi}
        \setbox0=\hbox{{\peek_gafter:Nw\test A}\test}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1419949/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YAY")
    }

    func testNestedMatchMayConsumeTheOriginalToken() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_meaning:NTF\relax{\peek_meaning_remove:NTF\relax{A}{B}}{C}\relax D}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=992144/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AD")
    }

    func testOnlySuccessfulCategoryMatchRemoves() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_catcode_remove:NTF a{Y}{N}bC\peek_charcode_remove:NTF a{Y}{N}bC}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=2293764/455111/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YCNbC")
    }

    func testBeginGroupIsNotAnOrdinaryLetter() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_meaning:NTF A{Y}{N}{A}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=983042/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "NA")
    }

    func testRemoveFillerSkipsExpandedSpacesAndRelax() throws {
        let page = try compile(#"""
        \def\filler{~\relax~}
        \setbox0=\hbox{A\peek_remove_filler:n{B}\filler C}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1429052/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testLookaheadInsideAMacro() throws {
        let page = try compile(#"""
        \def\map#1{\peek_meaning:NTF#1{hit}{miss}}
        \setbox0=\hbox{\map A A\map B C}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=3011021/455111/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "hitAmissC")
    }

    func testSafePeekAtTheEndOfAnAlignmentCell() throws {
        let page = try compile(#"""
        \setbox0=\vbox{\halign{#&#\cr P\peek_meaning:NF X{A}&B\cr}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1401746/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "PAB")
    }

    func testScriptTokensEnterAndLeaveMathMode() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\c_math_toggle_token x\c_math_subscript_token{2}\c_math_superscript_token{3}\c_math_toggle_token}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=668559/533465/162667"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "x32")
    }

    func testMathToggleSelectsScriptStyle() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\c_math_toggle_token\scriptstyle Hg\c_math_toggle_token}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=736440/313481/89201"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Hg")
    }

    func testOpeningBraceMeaning() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_meaning:NTF\c_group_begin_token{Y}{N}{G}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1005797/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YG")
    }

    func testClosingBraceMeaning() throws {
        let page = try compile(#"""
        \setbox0=\hbox{{\peek_meaning:NTF\c_group_end_token{Y}{N}}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Y")
    }

    func testMathShiftCategoryMatchesDollar() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_catcode:NTF\c_math_toggle_token{Y}{N}$x$}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=866077/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Yx")
    }

    func testMathShiftCharacterIsAsterisk() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_charcode:NTF\c_math_toggle_token{Y}{N}$x$}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=866077/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Nx")
    }

    func testUnsafeAlignmentDelimiterInArgumentsIsRejected() {
        XCTAssertThrowsError(try compile(#"""
        \setbox0=\vbox{\halign{#&#\cr P\peek_catcode:NTF\c_alignment_token{A}{B}&Q\cr}}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Forbidden alignment template end"))
        }
    }

    func testTokenConstantMeanings() throws {
        let page = try compile(#"""
        \typeout{M=\meaning\c_math_toggle_token}
        \typeout{S=\meaning\c_math_subscript_token}
        \typeout{A=\meaning\c_alignment_token}
        \typeout{P=\meaning\c_parameter_token}
        \typeout{SPACE=\meaning\c_space_token}
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, ["M=math shift character *", "S=subscript character *", "A=alignment tab character *", "P=macro parameter character #", "SPACE=blank space  ", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testCategoryAndCharacterPeekRestoreMacroExpansion() throws {
        let page = try compile(#"""
        \def\one{A}\def\two{A}
        \setbox0=\hbox{\peek_catcode:NTF\one{Y}{N}\two\peek_charcode:NTF\one{P}{Q}\two}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1811345/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YAPA")
    }

    func testRemovingAMacroDoesNotConsumeItsParameter() throws {
        let page = try compile(#"""
        \def\consume#1{#1}
        \setbox0=\hbox{\peek_meaning_remove:NTF\consume{Y}{N}\consume A}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=928428/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YA")
    }

    func testSpaceRemovalAcrossInputFrames() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\def\useit{\peek_remove_spaces:n{A}~}
        \useit~B}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testRemovalExecutesCallbackOnRemainingTokens() throws {
        let page = try compile(#"""
        \def\done#1{<#1>}
        \setbox0=\hbox{\peek_meaning_remove:NTF+{\done}{N}+B}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/127431"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "¡B¿")
    }

    func testLetterAliasComparesBothCategoryAndCharacter() throws {
        let page = try compile(#"""
        \let\letter=a\def\useit{\peek_meaning:NTF\letter{Y}{N}}
        \setbox0=\hbox{\useit a\useit A}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1747630/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YaNA")
    }

    func testOrdinaryLetterIsNType() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_N_type:TF{Y}{N}A}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=928428/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YA")
    }

    func testExplicitBraceIsNotNType() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_N_type:TF{Y}{N}{B}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "NB")
    }

    func testSpaceIsNotNType() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_N_type:TF{Y}{N}~C}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1183290/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "NC")
    }

    func testControlIsNType() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\peek_N_type:TF{Y}{N}\X}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=928428/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YA")
    }

    func testImplicitBraceIsNotNType() throws {
        let page = try compile(#"""
        \let\op=\bgroup
        \setbox0=\hbox{\peek_N_type:TF{Y}{N}\op B\egroup}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "NB")
    }

    func testClosingBraceIsNotNType() throws {
        let page = try compile(#"""
        \setbox0=\hbox{{\peek_N_type:TF{Y}{N}}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "N")
    }

    func testNameContainingOuterIsNType() throws {
        let page = try compile(#"""
        \def\outermost{P}
        \setbox0=\hbox{\peek_N_type:TF{Y}{N}\outermost}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=937531/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YP")
    }

    func testSingleBranchForms() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\peek_N_type:T{P}\relax\peek_N_type:F{Q}{B}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1419951/447828/127431"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "PQB")
    }
}
