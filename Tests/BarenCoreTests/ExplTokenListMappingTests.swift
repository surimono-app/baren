import XCTest
@testable import BarenCore

final class ExplTokenListMappingTests: XCTestCase {
    private func compile(_ input: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\ExplSyntaxOn"# + "\n" + input
            + #"\typeout{SIZE=\number\wd0/\number\ht0/\number\dp0}\box0\ExplSyntaxOff\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Expansion results and box dimensions are from the pinned LaTeX format.
    func testMathRescanRestoresLocalTokensAndCommitsGlobalOnes() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{Z}\tl_gset:Nn\g_tmpa_tl{W}
        \setbox0=\hbox{$\tl_set_rescan:Nnn\l_tmpa_tl{}{A+B}
          \tl_gset_rescan:Nnn\g_tmpa_tl{}{C+D}\tl_use:N\l_tmpa_tl$}
        \typeout{TOKENS=\tl_use:N\l_tmpa_tl/\tl_use:N\g_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["TOKENS=Z/C+D", "SIZE=1822488/447828/54613"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A+B")
    }

    func testMathDefinitionsRespectGroupingAndProtectedCalls() throws {
        let page = try compile(#"""
        \cs_set:Nn\demo_fn:n{R#1}
        \setbox0=\hbox{$\cs_set_protected:Nn\demo_fn:n{#1+S}
          \cs_new:Nn\demo_new:n{N#1}\cs_gset:Nn\demo_global:n{G#1}
          \demo_fn:n{A}$}
        \typeout{RESTORE=\demo_fn:n{X}/\demo_new:n{Y}/\demo_global:n{Z}}
        """#)
        XCTAssertEqual(page.messages, ["RESTORE=RX/NY/GZ", "SIZE=1732147/447828/54613"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A+S")
    }

    func testMathMappingReturnsTokensToTheCurrentList() throws {
        let page = try compile(#"""
        \seq_set_from_clist:Nn\l_tmpa_seq{A,B,C}
        \prop_new:N\l_demo_prop\prop_put:Nnn\l_demo_prop{X}{Y}
        \setbox0=\hbox{$\clist_map_inline:nn{A,B}{\seq_map_inline:Nn\l_tmpa_seq{#1+##1}}$}
        \setbox2=\hbox{$\prop_map_inline:Nn\l_demo_prop{#1+#2}$}
        \typeout{PROP=\number\wd2}\box2
        """#)
        XCTAssertEqual(page.messages, ["PROP=1921473", "SIZE=10943982/447828/54613"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "X+YA+AA+BA+CB+AB+BB+C")
    }

    func testAssignmentsCanFollowADisplayAlignmentWithoutAddingMath() throws {
        let page = try compile(#"""
        \cs_set:Nn\demo:n{X}
        $$\halign{#\cr X\cr}\clist_map_inline:nn{A}{\cs_gset:Nn\demo:n{#1}}$$
        \typeout{VALUE=\demo:n{B}}\setbox0=\hbox{X}
        """#)
        XCTAssertEqual(page.messages.first, "VALUE=A")
    }

    func testInvalidMathTokenOperationsDoNotDisappear() {
        for (input, reason) in [
            (#"$\cs_new:Nn\demo:n{A}\cs_new:Nn\demo:n{B}$"#, "already defined"),
            (#"$\clist_map_inline:nn{A,B}{\undefinedOperation{#1}}$"#, #"\undefinedOperation"#),
            (#"$X^\cs_set:Nn\demo:n{#1}Y$"#, "Expected a math field"),
            (#"$X^\tl_set_rescan:Nnn\l_tmpa_tl{}{Q}Y$"#, "Expected a math field"),
            (#"$$\halign{#\cr X\cr}\clist_map_inline:nn{A}{#1}$$"#, "Material after display alignment"),
            (#"$$\halign{#\cr X\cr}\tl_gset_rescan:Nnn\g_tmpa_tl{}{A}$$"#, "Material after display alignment"),
        ] {
            XCTAssertThrowsError(try compile(input), input) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(input): \(error)")
            }
        }
    }

    func testCountUnexpandedItemsAndSkipSpaces() throws {
        let page = try compile(#"""
        \def\forbidden{\never}
        \edef\A{\tl_count:n{{AB}~\forbidden~~A{}{\forbidden Q}}}
        \typeout{COUNT=\A/\tl_count:n{}/\tl_count:n{~~~~~~~~}}
        \setbox0=\hbox{\A}
        """#)
        XCTAssertEqual(page.messages, ["COUNT=5/0/0", "SIZE=327681/422343/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "5")
    }

    func testVariableAndExpansionForms() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{A~~{BC}D~\undefined}
        \typeout{LIST=\tl_count:N\l_tmpa_tl/\tl_count:c{l_tmpa_tl}/\tl_count:V\l_tmpa_tl/\tl_count:v{l_tmpa_tl}}
        \def\temp{XYZ}\def\more{\temp\temp}
        \typeout{EXPAND=\tl_count:n{\more}/\tl_count:o{\more}/\tl_count:e{\more}}
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, ["LIST=4/4/4/4", "EXPAND=1/2/6", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testItemUsesItsOwnSentinelAndPreservesTheChosenToken() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{\q_recursion_tail~{BC}D}
        \typeout{ITEM=\tl_item:Nn\l_tmpa_tl{2}/\tl_item:cn{l_tmpa_tl}{-1}}
        \typeout{LIMIT=[\tl_item:nn{A}{0}][\tl_item:nn{A}{2}][\tl_item:nn{A}{-2}]}
        \edef\saved{\tl_item:nn{A{\later}}{2}}\def\later{A}
        \setbox0=\hbox{\saved}
        """#)
        XCTAssertEqual(page.messages, ["ITEM=BC/D", "LIMIT=[][][]", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testFunctionMapTreatsAGroupAsOneItem() throws {
        let page = try compile(#"""
        \def\print#1{[#1]}
        \tl_set:Nn\l_tmpa_tl{A~{BC}{}DEFGHI{JK}}
        \typeout{MAP=\tl_map_function:NN\l_tmpa_tl\print}
        \setbox0=\hbox{\tl_map_function:cN{l_tmpa_tl}\print}
        """#)
        XCTAssertEqual(page.messages, ["MAP=[A][BC][][D][E][F][G][H][I][JK]", "SIZE=8533355/491520/163840"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "[A][BC][][D][E][F][G][H][I][JK]")
    }

    func testResultOnEarlyExit() throws {
        let page = try compile(#"""
        \def\print#1{#1\tl_map_break:n{Z}}
        \edef\output{\tl_map_function:nN{ABC\undefined}\print}
        \typeout{BREAK=\output}
        \setbox0=\hbox{\output}
        """#)
        XCTAssertEqual(page.messages, ["BREAK=AZ", "SIZE=892019/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AZ")
    }

    func testNestedInlineBreakRestoresMapCounter() throws {
        let page = try compile(#"""
        \def\output{}
        \tl_map_inline:nn{A~{BC}D}{
          \tl_map_inline:nn{XYZ}{\edef\output{\output[#1##1]}\tl_map_break:}}
        \typeout{NEST=\output}
        \typeout{RESTORE=\number\g__kernel_prg_map_int}
        \setbox0=\hbox{\output}
        """#)
        XCTAssertEqual(page.messages, ["NEST=[AX][BCX][DX]", "RESTORE=0", "SIZE=4478303/491520/163840"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "[AX][BCX][DX]")
    }

    func testNamedInlineAndBreakValue() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{A{BC}D}
        \setbox0=\hbox{\tl_map_inline:cn{l_tmpa_tl}{#1\tl_map_break:n{E}}F}
        \typeout{RESTORE=\number\g__kernel_prg_map_int}
        """#)
        XCTAssertEqual(page.messages, ["RESTORE=0", "SIZE=1365337/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AEF")
    }

    func testParameterInsideStoredDefinition() throws {
        let page = try compile(#"""
        \def\body#1{\tl_map_inline:nn{#1}{[##1]}}
        \setbox0=\hbox{\body{A~B{}C{DE}}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=4196135/491520/163840"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "[A][B][][C][DE]")
    }

    func testBreakBeforeNextBlock() throws {
        let page = try compile(#"""
        \def\stop#1{\tl_map_break:}
        \setbox0=\hbox{A\tl_map_function:nN{ABCDEFGH\undefined}\stop B}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testMapInsideAFunctionCallback() throws {
        let page = try compile(#"""
        \def\flat#1{#1}\def\outer#1{\tl_map_function:nN{#1}\flat}
        \setbox0=\hbox{\tl_map_function:nN{{ABC}DE{FG}H}\outer}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=3791083/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABCDEFGH")
    }

    func testCountAcrossEightItemBoundary() throws {
        let page = try compile(#"""
        \typeout{BLOCKS=\tl_count:n{1234567}/\tl_count:n{12345678}/\tl_count:n{123456789}/\tl_count:n{1234567890abcdef}/\tl_count:n{1234567890abcdefg}}
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, ["BLOCKS=7/8/9/16/17", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testEmptyInlineAndSpaceOnlyLists() throws {
        let page = try compile(#"""
        \def\output{}\tl_map_inline:nn{ABC}{\edef\output{\output#1}}
        \setbox0=\hbox{\output\tl_map_inline:nn{}{X}\tl_map_inline:nn{~~~}{X}}
        \typeout{NEST=\output/\number\g__kernel_prg_map_int}
        """#)
        XCTAssertEqual(page.messages, ["NEST=ABC/0", "SIZE=1429052/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testRejectUndefinedParameter() {
        XCTAssertThrowsError(try compile(#"""
        \setbox0=\hbox{\tl_map_inline:nn{ABC}{#2}}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Undefined parameter"))
        }
    }

    func testIntegerBreakScopeRestoresMapDepth() throws {
        let page = try compile(#"""
        \tl_map_inline:nn{AB}{\int_step_inline:nn{3}{\tl_map_break:}}
        \typeout{RESTORE=\number\g__kernel_prg_map_int}
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, ["RESTORE=0", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testParagraphTokenRemainsASingleItem() throws {
        let page = try compile(#"""
        \def\output{}
        \tl_map_inline:nn{A\par B}{\edef\output{\output[\detokenize{#1}]}}
        \typeout{LONG=\output}
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, [#"LONG=[A][\par ][B]"#, "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testNestedDefinitionReceivesDoubledParameters() throws {
        let page = try compile(#"""
        \def\doit#1{\tl_map_inline:nn{#1}{\def\pair####1{##1####1}\pair X}}
        \setbox0=\hbox{\doit{AB}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1938778/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AXBX")
    }

    func testTokenListBreakRestoresCommaListMapper() throws {
        let page = try compile(#"""
        \def\output{}
        \tl_map_inline:nn{AB}{\clist_map_inline:nn{1,2}{\edef\output{\output#1##1}\tl_map_break:}}
        \typeout{RESTORE=\number\g__kernel_prg_map_int}
        \setbox0=\hbox{\output}
        """#)
        XCTAssertEqual(page.messages, ["RESTORE=0", "SIZE=819202/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A1")
    }

    func testTokenListBreakRestoresSequenceMapper() throws {
        let page = try compile(#"""
        \seq_clear:N\l_tmpa_seq\seq_put_right:Nn\l_tmpa_seq{1}\seq_put_right:Nn\l_tmpa_seq{2}
        \def\output{}
        \tl_map_inline:nn{AB}{\seq_map_inline:Nn\l_tmpa_seq{\edef\output{\output#1##1}\tl_map_break:}}
        \typeout{RESTORE=\number\g__kernel_prg_map_int}
        \setbox0=\hbox{\output}
        """#)
        XCTAssertEqual(page.messages, ["RESTORE=0", "SIZE=819202/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A1")
    }
}
