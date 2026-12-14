import XCTest
@testable import BarenCore

final class ExplTokenListSelectionTests: XCTestCase {
    private func compile(_ input: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\ExplSyntaxOn"# + "\n" + input
            + #"\typeout{SIZE=\number\wd0/\number\ht0/\number\dp0}\box0\ExplSyntaxOff\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Expansion results and box dimensions are from the pinned LaTeX format.
    func testProtectUnexpandedMaterial() throws {
        let page = try compile(#"""
        \def\A{X}\def\B{Y}
        \edef\left{\tl_head:n{~~{\A\B}\undefined}}
        \edef\right{\tl_tail:n{~~{\undefined}\A{\B}}}
        \def\A{A}\def\B{B}
        \typeout{KEEP=\left/\right}
        \setbox0=\hbox{\left\right}
        """#)
        XCTAssertEqual(page.messages, ["KEEP=AB/A{B}", "SIZE=1911472/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABAB")
    }

    func testEmptyAndBlankLists() throws {
        let page = try compile(#"""
        \typeout{EMPTY=(\tl_head:n{})(\tl_tail:n{~~~})(\tl_head:n{~{}A})(\tl_tail:n{~A})}
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, ["EMPTY=()()()()", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testReadVariablesByNameOrToken() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{{AB}CD}
        \typeout{READ=\tl_head:V\l_tmpa_tl/\tl_head:v{l_tmpa_tl}/\tl_head:N\l_tmpa_tl}
        \typeout{NEXT=\tl_tail:V\l_tmpa_tl/\tl_tail:v{l_tmpa_tl}/\tl_tail:N\l_tmpa_tl}
        \setbox0=\hbox{\tl_head:N\l_tmpa_tl\tl_tail:N\l_tmpa_tl}
        """#)
        XCTAssertEqual(page.messages, ["READ=AB/AB/AB", "NEXT=CD/CD/CD", "SIZE=1929675/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABCD")
    }

    func testExpandLeadingMacro() throws {
        let page = try compile(#"""
        \def\A{XY}\def\B{\A Z}
        \typeout{FIRST=\tl_head:f{\B}/\tl_tail:f{\B}}
        \setbox0=\hbox{\tl_head:f{\B}\tl_tail:f{\B}}
        """#)
        XCTAssertEqual(page.messages, ["FIRST=X/YZ", "SIZE=1383540/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XYZ")
    }

    func testCompareTokensWithoutExpansion() throws {
        let page = try compile(#"""
        \def\A{A}
        \setbox0=\hbox{\tl_if_eq:nnF{\A}{A}{X}\tl_if_eq:nnT{\A}{\A}{Y}
          \tl_if_eq:nnTF{{A}}{A}{Q}{Z}\tl_if_eq:nnF{\never}{\never}{W}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1383540/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XYZ")
    }

    func testVariantForms() throws {
        let page = try compile(#"""
        \tl_set:Nn\l_tmpa_tl{AB}\def\C{AB}
        \setbox0=\hbox{\tl_if_eq:nVT{AB}\l_tmpa_tl{A}\tl_if_eq:VnF\l_tmpa_tl{C}{B}
          \tl_if_eq:eeTF{\C}{\l_tmpa_tl}{C}{X}\tl_if_eq:nxT{AB}{\C}{D}
          \tl_if_eq:xxT{\C}{\l_tmpa_tl}{E}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=2375685/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABCDE")
    }

    func testSavedComparisonAndTemporaryStorage() throws {
        let page = try compile(#"""
        \tl_set:Nn\l__tl_internal_a_tl{A}
        \tl_set:Nn\l__tl_internal_b_tl{B}
        \let\saved\tl_if_eq:nnF \def\tl_if_eq:nnTF#1#2#3#4{W}
        \setbox0=\hbox{\saved{A}{a}{C}\l__tl_internal_a_tl\l__tl_internal_b_tl}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1429052/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "CAB")
    }

    func testTailRetainsOriginalBlankTest() throws {
        let page = try compile(#"""
        \def\A{A}\def\B{B}
        \let\tl_if_blank:nTF\undefined
        \edef\Y{\tl_tail:n{\A\B}}
        \def\B{C}
        \setbox0=\hbox{\Y}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=473316/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "C")
    }

    func testCompareSpaces() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\tl_if_eq:nnTF{a~b}{ab}{X}{A}
        \tl_if_eq:nnT{a~b}{a~b}{B}\tl_if_eq:nnF{a~}{a}{C}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1429052/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testDistinguishControlSequenceNames() throws {
        let page = try compile(#"""
        \def\X{AB}\let\Y\X
        \setbox0=\hbox{\tl_if_eq:nnF{\X}{\Y}{A}
        \tl_if_eq:enT{\X}{AB}{B}\tl_if_eq:neT{AB}{\Y}{C}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1429052/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }
}
