import XCTest
@testable import BarenCore

final class ExplTokenListReplacementTests: XCTestCase {
    private func compile(_ input: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\ExplSyntaxOn"# + "\n" + input
            + #"\typeout{SIZE=\number\wd0/\number\ht0/\number\dp0}\box0\ExplSyntaxOff\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Expansion results and box dimensions are from the pinned LaTeX format.
    func testSkipNestedBraces() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{AB{AB}ABBA}
        \tl_replace_all:Nnn\l_tmpa_tl{AB}{X}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=X{AB}XBA", "SIZE=2894514/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XABXBA")
    }

    func testFirstThenNonOverlappingMatches() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{aaaaba}
        \tl_replace_once:Nnn\l_tmpa_tl{aa}{AAA}
        \tl_replace_all:Nnn\l_tmpa_tl{aa}{aaZaa}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=AAAaaZaaba", "SIZE=3877556/455111/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AAAaaZaaba")
    }

    func testGlobalVersusLocal() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{ABA}
        {\tl_replace_once:Nnn\l_tmpa_tl{A}{C}\typeout{LOCAL=\l_tmpa_tl}}
        \typeout{OUTER=\l_tmpa_tl}
        {\tl_greplace_all:cnn{l_tmpa_tl}{A}{B}}
        \typeout{GLOBAL=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["LOCAL=CBA", "OUTER=ABA", "GLOBAL=BBB", "SIZE=1392645/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "BBB")
    }

    func testNamedVariableAndExpansionForms() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{abcabc}
        \tl_set:Nn\l_tmpb_tl{bc}\def\what{A}
        \tl_replace_all:NVn\l_tmpa_tl\l_tmpb_tl{\what}
        \def\what{B}
        \tl_replace_once:cne{l_tmpa_tl}{a}{\what}
        \def\what{C}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=BCaC", "SIZE=1738528/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "BCaC")
    }

    func testCompareTokenIdentity() throws {
        let page = try compile(#"""
        \def\first{X}\let\second\first
        \tl_set:Nn\l_tmpa_tl{\second\first{\first}\first}
        \tl_replace_all:Nnn\l_tmpa_tl{\first}{A}
        \def\first{Y}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=XA{Y}A", "SIZE=1966084/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XAYA")
    }

    func testReplaceSpaceTokens() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{~~~~a~~a~a}
        \tl_replace_all:Nnn\l_tmpa_tl{~}{X}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=XaXaXa", "SIZE=2457606/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XaXaXa")
    }

    func testRemoveFirstAndAll() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{AAABABA}
        \tl_remove_once:Nn\l_tmpa_tl{A}
        \tl_remove_all:cn{l_tmpa_tl}{AB}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=AA", "SIZE=983042/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AA")
    }

    func testObservePendingAssignment() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{abc}
        \def\Hook{\typeout{DURING=\l_tmpa_tl}}
        \afterassignment\Hook\tl_replace_all:Nnn\l_tmpa_tl{a}{X}
        \typeout{AFTER=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["DURING=abc", "AFTER=Xbc", "SIZE=1165087/455111/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Xbc")
    }

    func testEmptyPatternFails() {
        XCTAssertThrowsError(try compile(#"""
        \tl_set:Nn\l_tmpa_tl{AB}
        \tl_replace_all:Nnn\l_tmpa_tl{}{x}
        \setbox0=\hbox{A}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Empty search pattern"))
        }
    }

    func testSearchMarker() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{A\q__tl_mark BA\q__tl_mark}
        \tl_replace_all:Nnn\l_tmpa_tl{\q__tl_mark}{Z}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=AZBAZ", "SIZE=2248253/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AZBAZ")
    }

    func testExistingMarkerInValue() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{\q__tl_mark A\q__tl_mark B}
        \tl_replace_all:Nnn\l_tmpa_tl{A}{C}
        \tl_replace_all:Nnn\l_tmpa_tl{\q__tl_mark}{Z}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=ZCZB", "SIZE=1738527/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ZCZB")
    }

    func testNestedReplacement() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{ABC}
        \tl_replace_all:Nnn\l_tmpa_tl{B}{{XY}}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=A{XY}C", "SIZE=1947879/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AXYC")
    }

    func testGlobalNamedVariantsSurviveGroups() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{ABACADAB}
        {\tl_greplace_once:cnn{l_tmpa_tl}{A}{X}}
        {\tl_gremove_once:Nn\l_tmpa_tl{B}}
        {\tl_gremove_all:cn{l_tmpa_tl}{A}}
        \typeout{GLOBAL=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["GLOBAL=XCDB", "SIZE=1911470/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XCDB")
    }

    func testPatternAndInputMayContainInternalMarkers() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{\q__tl_mark A\q__tl_nil B\q__tl_mark}
        \tl_replace_all:Nnn\l_tmpa_tl{\q__tl_nil}{C}
        \tl_replace_all:Nnn\l_tmpa_tl{\q__tl_mark}{X}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=XACBX", "SIZE=2393889/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XACBX")
    }

    func testSearchForTheMarkToken() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{\?A\q__tl_mark B}
        \tl_replace_all:Nnn\l_tmpa_tl{\q__tl_mark}{X}
        \tl_replace_all:Nnn\l_tmpa_tl{\?}{Z}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=ZAXB", "SIZE=1847755/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ZAXB")
    }

    func testSameScalarWithDifferentCategoryDoesNotMatch() throws {
        let page = try compile(#"""
        \tl_set:Ne\l_tmpa_tl{A\token_to_str:N :B}
        \tl_replace_all:Nnn\l_tmpa_tl{:}{X}
        \typeout{OUT=\l_tmpa_tl}
        \setbox0=\hbox{\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["OUT=A:B", "SIZE=1137781/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A:B")
    }

    func testRepeatedPairsAreReplacedOnceEach() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{\#(String(repeating: "AB", count: 2048))}
        \tl_replace_all:Nnn\l_tmpa_tl{AB}{Z}
        \typeout{SIZE2=\tl_count:N\l_tmpa_tl}
        \setbox0=\hbox{Z}
        """#)
        XCTAssertEqual(page.messages, ["SIZE2=2048", "SIZE=400498/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Z")
    }
}
