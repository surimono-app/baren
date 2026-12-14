import XCTest
@testable import BarenCore

final class ExplSequenceListTests: XCTestCase {
    private func compile(_ input: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\ExplSyntaxOn"# + "\n" + input
            + #"\typeout{SIZE=\number\wd0/\number\ht0/\number\dp0}\box0\ExplSyntaxOff\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Expansion results and box dimensions are from the pinned LaTeX format.
    func testTokenListBreakRestoresNestedSequenceMapper() throws {
        let page = try compile(#"""
        \seq_set_from_clist:Nn\l_tmpa_seq{1,2}
        \def\output{}
        \tl_map_inline:nn{AB}{\seq_map_inline:Nn\l_tmpa_seq{\edef\output{\output#1##1}\tl_map_break:}}
        \typeout{RESTORE=\number\g__kernel_prg_map_int}
        \setbox0=\hbox{\output}
        """#)
        XCTAssertEqual(page.messages, ["RESTORE=0", "SIZE=819202/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A1")
    }

    func testMapPreservesBraceProtectedSpacesAndEmptyItems() throws {
        let page = try compile(#"""
        \def\F#1{[#1]}
        \edef\out{\clist_map_function:nN{ , ~a~, {b,c}, , {}, {~D~},E,,}\F}
        \typeout{LIST=\out}
        \setbox0=\hbox{\out}
        """#)
        XCTAssertEqual(page.messages, ["LIST=[a][b,c][][ D ][E]", "SIZE=4369076/491520/163840"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "[a][b,c][][D][E]")
    }

    func testOnlyTopLevelCommasSeparateSequenceItems() throws {
        let page = try compile(#"""
        \def\out{}
        \seq_set_from_clist:Nn\l_tmpa_seq{A,{B,C},{},D,,}
        \seq_map_inline:Nn\l_tmpa_seq{\edef\out{\out[#1]}}
        \typeout{ITEMS=\out}
        \setbox0=\hbox{\out}
        """#)
        XCTAssertEqual(page.messages, ["ITEMS=[A][B,C][][D]", "SIZE=3568080/491520/163840"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "[A][B,C][][D]")
    }

    func testGlobalAssignmentFromNamedCommaList() throws {
        let page = try compile(#"""
        \def\out{}
        \clist_set:Nn\l_tmpa_clist{ A,~{BC},~,D}
        {\seq_gset_from_clist:cc{g_tmpa_seq}{l_tmpa_clist}}
        \seq_map_inline:Nn\g_tmpa_seq{\edef\out{\out[#1]}}
        \typeout{ITEMS=\out}
        \setbox0=\hbox{\out}
        """#)
        XCTAssertEqual(page.messages, ["ITEMS=[A][BC][D]", "SIZE=3021945/491520/163840"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "[A][BC][D]")
    }

    func testAssignmentPreservesUnexpandedTokens() throws {
        let page = try compile(#"""
        \def\out{}
        \def\later{Q}\seq_set_from_clist:cn{l_tmpa_seq}{\later,~B~, C, {D,E}}
        \def\later{A}
        \seq_map_inline:Nn\l_tmpa_seq{\edef\out{\out[#1]}}
        \typeout{ITEMS=\out}
        \setbox0=\hbox{\out}
        """#)
        XCTAssertEqual(page.messages, ["ITEMS=[A][B][C][D,E]", "SIZE=4014090/491520/163840"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "[A][B][C][D,E]")
    }

    func testEarlyBreakDiscardsUnvisitedItems() throws {
        let page = try compile(#"""
        \def\F#1{#1\clist_map_break:n{X}}
        \edef\out{\clist_map_function:nN{A,\never,B}\F}
        \typeout{SHORT=\out}
        \setbox0=\hbox{\out}
        """#)
        XCTAssertEqual(page.messages, ["SHORT=AX", "SIZE=983042/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AX")
    }
}
