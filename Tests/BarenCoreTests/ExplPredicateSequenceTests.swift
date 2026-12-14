import XCTest
@testable import BarenCore

final class ExplPredicateSequenceTests: XCTestCase {
    private func compile(_ input: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\ExplSyntaxOn"# + "\n" + input
            + #"\typeout{SIZE=\number\wd0/\number\ht0/\number\dp0}\box0\ExplSyntaxOff\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Expansion results and box dimensions are from the pinned LaTeX format.
    func testStopAtFirstDecisivePredicate() throws {
        let page = try compile(#"""
        \edef\Y{\bool_lazy_any:nTF{{\c_false_bool}{\c_true_bool}{\never}}{A}{X}
          \bool_lazy_all:nTF{{\c_true_bool}{\c_false_bool}{\never}}{X}{B}}
        \typeout{SHORT=\Y}
        \setbox0=\hbox{\Y}
        """#)
        XCTAssertEqual(page.messages, ["SHORT=AB", "SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testEmptyListIdentities() throws {
        let page = try compile(#"""
        \edef\Y{\bool_lazy_all:nT{}{A}\bool_lazy_any:nF{}{B}}
        \typeout{IDENTITY=\Y}
        \setbox0=\hbox{\Y}
        """#)
        XCTAssertEqual(page.messages, ["IDENTITY=AB", "SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testNestListPredicates() throws {
        let page = try compile(#"""
        \bool_set_true:N\l_tmpa_bool
        \bool_set_false:N\l_tmpb_bool
        \setbox0=\hbox{\bool_lazy_all:nT{{\l_tmpa_bool}{!\l_tmpb_bool}}{A}
          \bool_lazy_any:nF{{\l_tmpb_bool}{!\l_tmpa_bool}}{B}
          \bool_if:nT{\bool_lazy_any_p:n{{\l_tmpb_bool}{\bool_lazy_all_p:n{{\l_tmpa_bool}}}}}{C}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1429052/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testReadAllWhenNecessary() throws {
        let page = try compile(#"""
        \def\B{\bool_lazy_any:nTF{{\c_false_bool}{\c_false_bool}{\c_true_bool}}{Y}{N}}
        \setbox0=\hbox{\B\bool_lazy_all:nTF{{\c_true_bool}{\c_true_bool}}{A}{X}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=928428/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YA")
    }

    func testFailWhenAnyReachesUndefined() {
        XCTAssertThrowsError(try compile(#"""
        \setbox0=\hbox{\bool_lazy_any:nTF{{\c_false_bool}{\never}}{A}{B}}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Undefined control sequence"))
        }
    }

    func testFailWhenAllReachesUndefined() {
        XCTAssertThrowsError(try compile(#"""
        \setbox0=\hbox{\bool_lazy_all:nT{{\c_true_bool}{\never}}{A}}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Undefined control sequence"))
        }
    }

    func testVerticalAndRestrictedHorizontal() throws {
        let page = try compile(#"""
        \mode_if_vertical:T{\typeout{BEFORE=V}}
        \setbox0=\hbox{\mode_if_horizontal:T{H}\mode_if_inner:T{I}\mode_if_math:F{A}}
        """#)
        XCTAssertEqual(page.messages, ["BEFORE=V", "SIZE=1219700/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "HIA")
    }

    func testInlineMathMode() throws {
        let page = try compile(#"""
        \setbox0=\hbox{$\mode_if_math:TF{A}{B}\mode_if_inner:T{C}\mode_if_vertical:F{D}$}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1567585/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ACD")
    }

    func testCategoryAliasesDoNotExpandMacros() throws {
        let page = try compile(#"""
        \def\X{Y}\let\Z=a
        \edef\A{\token_if_letter:NTF A{A}{X}\token_if_other:NT 1{B}
        \token_if_letter:NF \X{C}\token_if_letter:NT \Z{D}\token_if_other:NF !{Y}}
        \typeout{CAT=\A}
        \setbox0=\hbox{\A}
        """#)
        XCTAssertEqual(page.messages, ["CAT=ABCD", "SIZE=1929675/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABCD")
    }

    func testLetterOtherAndUndefined() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\token_if_letter:NTF :{A}{X}
          \token_if_other:NF \undefined{B}
          \bool_if:nT{\token_if_letter_p:N _}{C}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1429052/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testSavedIfcatBindings() throws {
        let page = try compile(#"""
        \let\letter\token_if_letter:NTF
        \let\ifcat\relax \let\tex_ifcat:D\relax
        \setbox0=\hbox{\letter X{A}{Z}\letter 1{Z}{B}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testSpacingAndPenaltyPrimitives() throws {
        let page = try compile(#"""
        \typeout{PRIM=\meaning\tex_penalty:D/\meaning\tex_raise:D/\meaning\tex_hfil:D/\meaning\tex_cr:D}
        \setbox0=\hbox{A\tex_penalty:D 10000\scan_stop:\tex_raise:D 2pt\hbox{B}\tex_hfil:D C}
        """#)
        XCTAssertEqual(page.messages, [#"PRIM=\penalty/\raise/\hfil/\cr"#, "SIZE=1429052/578900/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testAlignmentPrimitive() throws {
        let page = try compile(#"""
        \setbox0=\vbox{\halign{#&#\tex_cr:D A&B\tex_cr:D}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }
}
