import XCTest
@testable import BarenCore

final class NoexpandReadTests: XCTestCase {
    private func compile(_ input: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\ExplSyntaxOn"# + "\n" + input
            + #"\typeout{SIZE=\number\wd0/\number\ht0/\number\dp0}\box0\ExplSyntaxOff\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Expansion results and box dimensions are from the pinned LaTeX format.
    func testProtectedMacroBecomesAnInhibitedRelaxOnlyForThisRead() throws {
        let page = try compile(#"""
        \protected\def\P{A}\expandafter\let\expandafter\Y\noexpand\P
        \typeout{RESULT=\meaning\Y}
        \setbox0=\hbox{B\Y C\P}
        """#)
        XCTAssertEqual(page.messages, ["RESULT=\\relax", "SIZE=1429052/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "BCA")
    }

    func testInhibitedRelaxComparesAsControlButIsNotOrdinaryRelax() throws {
        let page = try compile(#"""
        \def\X{A}\expandafter\let\expandafter\Y\noexpand\X
        \setbox0=\hbox{\ifcat\Y\relax Y\else N\fi\if\Y\relax Y\else N\fi\ifx\Y\relax Y\else N\fi}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1474563/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "YYN")
    }

    func testTextCommandStoresItsGroupedArgument() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\textbf\expandafter{\noexpand\X}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=569796/449650/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testImmediateWriteStoresBeforeExpansion() throws {
        let page = try compile(#"""
        \def\X{A}\def\W{\immediate\write16}
        \expandafter\W\expandafter{\noexpand\X=VALUE}
        \setbox0=\hbox{Z}
        """#)
        XCTAssertEqual(page.messages, ["A=VALUE", "SIZE=400498/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Z")
    }

    func testTypeoutStoresBeforeExpansion() throws {
        let page = try compile(#"""
        \def\X{A}\def\W{\typeout}
        \expandafter\W\expandafter{\noexpand\X=VALUE}
        \setbox0=\hbox{Z}
        """#)
        XCTAssertEqual(page.messages, ["A=VALUE", "SIZE=400498/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Z")
    }

    func testStoredRegisterPrefixDoesNotReinstateSuppression() throws {
        let page = try compile(#"""
        \def\X{A}\def\W{\toks0}
        \expandafter\W\expandafter{\noexpand\X}
        \def\doit{\toks0\expandafter{\the\toks0 B}}\doit
        \setbox0=\hbox{\the\toks0}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testDeferredWriteStoresBeforeShipout() throws {
        let page = try compile(#"""
        \def\X{A}\def\W{\write16}
        \expandafter\W\expandafter{\noexpand\X=VALUE}
        \setbox0=\hbox{Z}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=400498/447828/0", "A=VALUE"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Z")
    }

    func testExpandableCommandReinsertsTheArgumentAfterScanning() throws {
        let page = try compile(#"""
        \def\X{A}\NewExpandableDocumentCommand\fooo{sm}{#2}
        \setbox0=\hbox{\expandafter\fooo\expandafter{\noexpand\X}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testMessageExpandsDuringItsOriginalRead() throws {
        let page = try compile(#"""
        \def\X{A}\def\W{\message}
        \expandafter\W\expandafter{\noexpand\X=VALUE}
        \setbox0=\hbox{Z}
        """#)
        XCTAssertEqual(page.messages, ["\\X =VALUE", "SIZE=400498/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Z")
    }

    func testUnbracedArgumentMayExpandAfterTheRead() throws {
        let page = try compile(#"""
        \def\X{A}\def\return#1{#1}
        \setbox0=\hbox{\expandafter\return\noexpand\X}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testRepeatedArgumentLosesSuppressionOnce() throws {
        let page = try compile(#"""
        \def\X{A}\def\return#1{#1#1}
        \setbox0=\hbox{\expandafter\return\noexpand\X}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=983042/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AA")
    }

    func testDelimitedArgumentDoesNotRetainSuppression() throws {
        let page = try compile(#"""
        \def\X{A}\def\return#1\enditem{#1}
        \setbox0=\hbox{\expandafter\return\noexpand\X\enditem}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testBalancedArgumentDoesNotRetainSuppression() throws {
        let page = try compile(#"""
        \def\X{A}\def\return#1{#1}
        \setbox0=\hbox{\expandafter\return\expandafter{\noexpand\X}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testMacroArgumentReexpandsInEdef() throws {
        let page = try compile(#"""
        \def\X{A}\def\return#1{#1}
        \edef\test{\expandafter\return\noexpand\X}
        \def\X{B}\typeout{RESULT=\test}\setbox0=\hbox{\test}
        """#)
        XCTAssertEqual(page.messages, ["RESULT=A", "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testDirectNoexpandPreservesIdentityInEdef() throws {
        let page = try compile(#"""
        \def\X{A}
        \edef\test{\noexpand\X}
        \def\X{B}\typeout{RESULT=\test}\setbox0=\hbox{\test}
        """#)
        XCTAssertEqual(page.messages, ["RESULT=B", "SIZE=464215/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "B")
    }

    func testExplicitSecondNoexpandInsideMacro() throws {
        let page = try compile(#"""
        \def\X{A}\def\return#1{\noexpand#1}
        \edef\test{\expandafter\return\noexpand\X}
        \def\X{B}\typeout{RESULT=\test}\setbox0=\hbox{\test}
        """#)
        XCTAssertEqual(page.messages, ["RESULT=B", "SIZE=464215/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "B")
    }

    func testExpandafterBacksUpFirstOperand() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\expandafter\noexpand\X B}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testExpandafterBacksUpUnexpandedSecondOperand() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\expandafter\expandafter B\noexpand\X}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "BA")
    }

    func testStoredMacroReplacementKeepsIdentity() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\def\expandafter\Y\expandafter{\noexpand\X}\def\X{B}\Y}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=464215/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "B")
    }

    func testSuppressDirectExecutionForOneRead() throws {
        let page = try compile(#"""
        \def\X{A}\def\return#1{#1}
        \setbox0=\hbox{B\noexpand\X C}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=937531/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "BC")
    }

    func testFutureletCopiesInhibitedMeaningButReplaysOriginal() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\futurelet\expandafter\Y\expandafter\relax\noexpand\X
        \ifx\X\Y Y\else N\fi}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=983042/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AN")
    }

    func testLetSeesTheTemporaryCommand() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\let\expandafter\Y\noexpand\X
        \ifx\X\Y Y\else N\fi\Y}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "N")
    }

    func testMacroArgumentAfterCondition() throws {
        let page = try compile(#"""
        \def\X{A}\def\return#1{#1}
        \setbox0=\hbox{\ifx\X\X T\fi\expandafter\return\noexpand\X}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=910223/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "TA")
    }

    func testIfxComparesCurrentCommand() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\ifx\expandafter\X\noexpand\X Y\else N\fi}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "N")
    }

    func testIfxDistinguishesInhibitedCommandFromRelax() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\ifx\expandafter\relax\noexpand\X Y\else N\fi}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "N")
    }

    func testCopiedMeaningIsDefinedButDistinctFromRelax() throws {
        let page = try compile(#"""
        \def\X{A}
        \expandafter\let\expandafter\Y\noexpand\X
        \typeout{COPY=\meaning\Y}
        \ifx\Y\relax\typeout{SAME=Y}\else\typeout{SAME=N}\fi
        \ifdefined\Y\typeout{DEF=Y}\else\typeout{DEF=N}\fi
        \setbox0=\hbox{A\Y B}
        """#)
        XCTAssertEqual(page.messages, [#"COPY=\relax"#, "SAME=N", "DEF=Y", "SIZE=955736/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testDifferentSuppressedMacrosHaveTheSameCurrentCommand() throws {
        let page = try compile(#"""
        \def\X{A}\def\Y{B}
        \expandafter\let\expandafter\Z\noexpand\X
        \expandafter\let\expandafter\W\noexpand\Y
        \setbox0=\hbox{\ifx\Z\W Y\else N\fi}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Y")
    }

    func testMeaningSeesTheSuppression() throws {
        let page = try compile(#"""
        \def\X{A}
        \edef\out{\expandafter\meaning\noexpand\X}
        \typeout{SHOW=\out}
        \setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, [#"SHOW=\relax"#, "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testUndefinedOperandCanBeSuppressed() throws {
        let page = try compile(#"""
        \expandafter\let\expandafter\X\noexpand\Undefined
        \typeout{UNDEF=\meaning\X}
        \setbox0=\hbox{\ifdefined\X Y\else N\fi\X}
        """#)
        XCTAssertEqual(page.messages, [#"UNDEF=\relax"#, "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Y")
    }

    func testNonexpandableMeaningIsUnaffected() throws {
        let page = try compile(#"""
        \expandafter\let\expandafter\X\noexpand\hbox
        \typeout{BOX=\meaning\X}
        \setbox0=\X{A}
        """#)
        XCTAssertEqual(page.messages, [#"BOX=\hbox"#, "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testNestedGroupDoesNotRetainTheMarker() throws {
        let page = try compile(#"""
        \def\X{A}
        \def\collect#1{#1}
        \setbox0=\hbox{\expandafter\collect\expandafter{\expandafter X\noexpand\X}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=983042/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XA")
    }

    func testAftergroupSavesTokenIdentity() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{B{\expandafter\aftergroup\noexpand\X}C}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1410847/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "BAC")
    }

    func testAfterassignmentSavesTokenIdentity() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{B\expandafter\afterassignment\noexpand\X\let\Y=ZC}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1410847/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "BAC")
    }

    func testIfdefinedSeesSuppressedUndefinedControl() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\ifdefined\noexpand\Undefined Y\else N\fi}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Y")
    }

    func testMissingOptionalArgumentReturnsOriginalOperand() throws {
        let page = try compile(#"""
        \def\X{A}\newcommand\foo[1][d]{#1}
        \setbox0=\hbox{\expandafter\foo\noexpand\X}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=855611/455111/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "dA")
    }

    func testMeaningOfSuppressedUndefinedControl() throws {
        let page = try compile(#"""
        \edef\out{\expandafter\meaning\noexpand\Undefined}
        \typeout{SHOW=\out}\setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, [#"SHOW=\relax"#, "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testMeaningOfSuppressedActiveControl() throws {
        let page = try compile(#"""
        \catcode33=13\relax
        \edef\out{\expandafter\meaning\noexpand!}
        \typeout{ACTIVE=\out}\setbox0=\hbox{A}
        """#)
        XCTAssertEqual(page.messages, [#"ACTIVE=\relax"#, "SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testTokenRegisterStoresIdentity() throws {
        let page = try compile(#"""
        \def\X{A}
        \toks0=\expandafter{\noexpand\X}
        \setbox0=\hbox{\the\toks0}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testUppercaseReplaysControl() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\uppercase\expandafter{\noexpand\X}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testGlobalPrefixSkipsCopiedRelax() throws {
        let page = try compile(#"""
        \def\X{A}
        \expandafter\let\expandafter\Y\noexpand\X
        {\global\Y\def\Z{Q}}
        \setbox0=\hbox{\Z}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=509726/447828/127431"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "Q")
    }

    func testHorizontalBoxSkipsCopiedRelax() throws {
        let page = try compile(#"""
        \def\X{A}
        \expandafter\let\expandafter\Y\noexpand\X
        \setbox0=\hbox\Y{A}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testFutureletBacksUpBothControls() throws {
        let page = try compile(#"""
        \def\X{A}\def\Y{B}
        \setbox0=\hbox{\expandafter\futurelet\expandafter\Z\expandafter\X\noexpand\Y
        \ifx\Z\relax T\else F\fi}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1383542/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABF")
    }

    func testActiveControlExpandsAfterArgumentRead() throws {
        let page = try compile(#"""
        \catcode33=13\relax
        \def!{X}\def\go#1{#1#1}
        \setbox0=\hbox{\expandafter\go\noexpand!}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=983042/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XX")
    }

    func testLowercaseReplaysControl() throws {
        let page = try compile(#"""
        \def\X{A}
        \setbox0=\hbox{\expandafter\lowercase\expandafter{\noexpand\X}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=491521/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testUnexpandedArgumentInEdef() throws {
        let page = try compile(#"""
        \def\X{A}
        \edef\out{\expandafter\unexpanded\expandafter{\noexpand\X}}
        \def\X{B}
        \typeout{UNEXP=\out}
        \setbox0=\hbox{\out}
        """#)
        XCTAssertEqual(page.messages, ["UNEXP=B", "SIZE=464215/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "B")
    }

    func testSuppressedControlBeforeLongLiteralRun() throws {
        let page = try compile(#"""
        \def\X{A}
        \def\replay#1{#1}
        \setbox0=\hbox{\expandafter\replay\expandafter{\noexpand\X BCDEFGHIJ}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=4364524/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABCDEFGHIJ")
    }

    func testCopiedAndImmediateSuppressionCompareEqual() throws {
        let page = try compile(#"""
        \def\X{A}
        \expandafter\let\expandafter\Z\noexpand\X
        \setbox0=\hbox{\expandafter\ifx\expandafter\Z\noexpand\X T\else F\fi}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=473316/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "T")
    }
}
