import XCTest
@testable import BarenCore

final class ExplBoxTests: XCTestCase {
    private func compile(_ input: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\baselineskip=12pt\ExplSyntaxOn"# + "\n" + input
            + #"\typeout{SIZE=\number\wd0/\number\ht0/\number\dp0}\box0\ExplSyntaxOff\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Sizes in sp from the pinned LaTeX format. The built-in test class
    // uses the pre-backend allocation state (no l3backend-pdftex.def).
    func testFixedRegistersAndMeanings() throws {
        let page = try compile(#"""
        \typeout{IDS=\number\c_empty_box/\number\l_tmpa_box/\number\l_tmpb_box/\number\g_tmpa_box/\number\g_tmpb_box}
        \typeout{UNPACK=\meaning\hbox_unpack:N/\meaning\hbox_unpack_drop:N/\meaning\vbox_unpack:N}
        \typeout{INIT=\ifvoid\c_empty_box VOID\else NONVOID\fi}
        \typeout{RESERVED=\number\count14}
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, ["IDS=12/13/14/15/16", #"UNPACK=\unhcopy/\unhbox/\unvcopy"#, "INIT=VOID", "RESERVED=51", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testRaisingABoxEvaluatesTheDimensionAndPreservesItsContents() throws {
        for (amount, expected) in [
            ("1pt+2pt*3", "SIZE=1021272/589824/0"),
            ("-2pt", "SIZE=1021272/447828/327680"),
            (#"\dim_eval:n{1pt+5sp}"#, "SIZE=1021272/447828/131067")
        ] {
            let page = try compile(#"""
            \setbox0=\hbox{A\box_move_up:nn{\#(amount)}{\hbox:n{\vrule width1pt height2pt depth3pt}}B}
            """#)
            XCTAssertTrue(page.messages.contains(expected), String(describing: page.messages))
            XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
            XCTAssertEqual(page.pages.flatMap(\.rules).count, 1)
        }
    }

    func testRaisedCopyKeepsTheSourceRegisterAndChangesOnlyOneBaseline() throws {
        let page = try compile(#"""
        \hbox_set:Nn\l_tmpa_box{X}
        \setbox0=\hbox{\box_move_up:nn{2pt}{\box_use:N\l_tmpa_box}\box_use:N\l_tmpa_box}
        """#)
        let runs = page.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "XX")
        XCTAssertEqual(try XCTUnwrap(runs.first).ySP + 2 * 65_536, try XCTUnwrap(runs.last).ySP)
    }

    func testUnpackingAVoidBoxStartsAParagraph() throws {
        let page = try compile(#"""
        \parindent=17pt
        \hbox_unpack:N \c_empty_box
        \ifhmode\typeout{ENTER=H}\else\typeout{ENTER=V}\fi
        \setbox0=\lastbox
        \typeout{INDENT=\number\wd0}
        \setbox0=\hbox{B}
        """#)
        XCTAssertEqual(page.messages, ["ENTER=H", "INDENT=1114112", "SIZE=464215/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "B")
    }

    func testHorizontalUnpackRetainsOrDropsStorage() throws {
        let page = try compile(#"""
        \hbox_set:Nn\l_tmpa_box{Ag}
        \typeout{DIMS=\number\box_wd:N\l_tmpa_box/\number\box_ht:c{l_tmpa_box}/\number\box_dp:N\l_tmpa_box}
        \setbox0=\hbox{\hbox_unpack:N\l_tmpa_box
          \box_if_horizontal:NTF\l_tmpa_box{B}{X}
          \hbox_unpack_drop:c{l_tmpa_box}
          \box_if_empty:cTF{l_tmpa_box}{C}{Y}}
        """#)
        XCTAssertEqual(page.messages, ["DIMS=819202/447828/127431", "SIZE=2575935/447828/127431"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AgBAgC")
    }

    func testVerticalUnpackRetainsOrDropsStorage() throws {
        let page = try compile(#"""
        \vbox_set:cn{l_tmpb_box}{\hbox{A}\kern2pt\hbox{g}}
        \setbox0=\vbox{\vbox_unpack:c{l_tmpb_box}
          \box_if_vertical:NT\l_tmpb_box{\hbox{B}}
          \vbox_unpack_drop:N\l_tmpb_box
          \box_if_vertical:cF{l_tmpb_box}{\hbox{C}}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/4219786/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AgBAgC")
    }

    func testGlobalAndLocalCopies() throws {
        let page = try compile(#"""
        \hbox_set:Nn\l_tmpa_box{A}
        {\hbox_set:Nn\l_tmpa_box{B}
          \box_gset_eq:Nc\g_tmpa_box{l_tmpa_box}
          \hbox_gset:cn{g_tmpb_box}{C}}
        \setbox0=\hbox{\box_use:c{l_tmpa_box}\box_use_drop:N\g_tmpa_box
          \box_use_drop:c{g_tmpb_box}\box_use:N\l_tmpa_box}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1920573/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABCA")
    }

    func testMoveToNamedBoxAndTestExistence() throws {
        let page = try compile(#"""
        \box_clear_new:c{l_my_box}
        \hbox_set:cn{l_my_box}{A}
        \box_set_eq_drop:cN{l_tmpa_box}\l_my_box
        \setbox0=\hbox{\box_if_exist:cT{l_my_box}{B}
        \box_if_empty:NT\l_my_box{C}
        \box_use_drop:N\l_tmpa_box
        \box_if_exist:cF{l_absent_box}{D}}
        \ifdefined\l_absent_box\typeout{MISSING=created}\else\typeout{MISSING=absent}\fi
        """#)
        XCTAssertEqual(page.messages, ["MISSING=absent", "SIZE=1929675/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "BCAD")
    }

    func testLocalAndGlobalClearing() throws {
        let page = try compile(#"""
        \hbox_set:Nn\l_tmpa_box{A}
        {\box_clear:N\l_tmpa_box\box_if_empty:NT\l_tmpa_box{\typeout{CLR=OK}}}
        \box_set_eq:NN\l_tmpb_box\l_tmpa_box
        {\box_gclear:c{l_tmpb_box}}
        \setbox0=\hbox{\box_use_drop:N\l_tmpa_box\box_if_empty:cT{l_tmpb_box}{B}}
        """#)
        XCTAssertEqual(page.messages, ["CLR=OK", "SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testRejectVerticalContentsInHorizontalList() {
        XCTAssertThrowsError(try compile(#"""
        \vbox_set:Nn\l_tmpa_box{\hbox{A}}
        \setbox0=\hbox{\hbox_unpack_drop:N\l_tmpa_box}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("vertical box"))
        }
    }

    func testRejectHorizontalContentsInVerticalList() {
        XCTAssertThrowsError(try compile(#"""
        \hbox_set:Nn\l_tmpa_box{B}
        \setbox0=\vbox{\vbox_unpack:N\l_tmpa_box}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("horizontal box"))
        }
    }

    func testSavedUnpackKeepsPrimitiveMeaning() throws {
        let page = try compile(#"""
        \let\saved\hbox_unpack:N
        \let\tex_unhcopy:D\relax\let\hbox_unpack:N\relax\let\unhcopy\relax
        \setbox2=\hbox{A}\setbox0=\hbox{\saved2\relax\saved2\relax}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=983042/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AA")
    }

    func testZeroWidthOverlapsPreserveMaterial() throws {
        let page = try compile(#"""
        \typeout{ZERO=\meaning\c_zero_dim}
        \setbox0=\hbox{\hbox:n{A}\hbox_overlap_right:n{B}\hbox_overlap_left:n{C}\hbox_overlap_center:n{D}E}
        """#)
        XCTAssertEqual(page.messages, [#"ZERO=\dimen14"#, "SIZE=937531/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABCDE")
    }

    func testGlobalMoveClearsOnlyLocalSource() throws {
        let page = try compile(#"""
        \hbox_set:Nn\l_tmpa_box{A}
        {\hbox_set:Nn\l_tmpa_box{B}\box_gset_eq_drop:NN\g_tmpb_box\l_tmpa_box
        \box_if_empty:NT\l_tmpa_box{\typeout{MOVE=VOID}}}
        \setbox0=\hbox{\box_use:N\l_tmpa_box\box_use:N\g_tmpb_box}
        """#)
        XCTAssertEqual(page.messages, ["MOVE=VOID", "SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testGlobalVerticalAssignmentAndUnpack() throws {
        let page = try compile(#"""
        \box_gclear_new:N\g_tmpa_box
        {\vbox_gset:Nn\g_tmpa_box{\hbox{A}\kern2pt\hbox{B}}}
        \setbox0=\vbox{\box_use:N\g_tmpa_box\vbox:n{\hbox{C}}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/2151764/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testZeroWidthBoxKeepsItsMaterial() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\hbox_to_zero:n{ABC}}
        \typeout{OVERLAP=\number\wd0}
        """#)
        XCTAssertEqual(page.messages, ["OVERLAP=0", "SIZE=0/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testFreshAllocationsLeaveKernelRegistersUntouched() throws {
        let page = try compile(#"""
        \newbox\mine \newdimen\size
        \setbox\mine=\hbox{X}\size=1pt
        \ifdim\c_zero_dim=0pt\typeout{ZERO=OK}\fi
        \ifvoid\c_empty_box\typeout{EMPTY=OK}\fi
        \ifnum\count11>14\typeout{DIMENS=OK}\fi
        \ifnum\count14>16\typeout{BOXES=OK}\fi
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, ["ZERO=OK", "EMPTY=OK", "DIMENS=OK", "BOXES=OK", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testNewRegistersNeverAliasKernelConstants() throws {
        let page = try compile(#"""
        \newbox\mine\newdimen\size
        \ifnum\mine=\c_empty_box\typeout{BOX=BAD}\else\typeout{BOX=OK}\fi
        \ifx\size\c_zero_dim\typeout{DIMEN=BAD}\else\typeout{DIMEN=OK}\fi
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, ["BOX=OK", "DIMEN=OK", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }
}
