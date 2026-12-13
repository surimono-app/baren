import XCTest
@testable import BarenCore

final class HookOrderingTests: XCTestCase {
    func run(_ preamble: String, _ body: String) throws -> [String] {
        let source = #"\documentclass{baren}"# + preamble + #"\begin{document}"# + body + #" X\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source]).messages
    }

    let labels = #"""
    \NewHook{h}\AddToHook{h}[A]{\typeout{A}}
    \AddToHook{h}[B]{\typeout{B}}\AddToHook{h}[C]{\typeout{C}}
    """#

    func testLocalRuleOverridesDefaultAndClearRestoresDefault() throws {
        let hooks = labels + #"""
        \DeclareDefaultHookRule{C}{before}{A}
        \DeclareHookRule{h}{A}{before}{C}
        """#
        XCTAssertEqual(try run(hooks, #"\UseHook{h}\ClearHookRule{h}{A}{C}\UseHook{h}"#),
                       ["A", "B", "C", "B", "C", "A"])
    }

    func testVoidKeepsTheOtherContributorsAndMissingLabelsHaveNoEffect() throws {
        let hooks = labels + #"""
        \DeclareHookRule{h}{C}{voids}{B}
        \DeclareHookRule{h}{missing}{voids}{A}
        """#
        XCTAssertEqual(try run(hooks, #"\UseHook{h}"#), ["A", "C"])
    }

    func testConflictingRulesReportTheHookAndDoNotSilentlyDropCode() {
        let cycle = labels + #"\DeclareHookRule{h}{A}{<}{B}\DeclareHookRule{h}{B}{<}{C}\DeclareHookRule{h}{C}{<}{A}"#
        XCTAssertThrowsError(try run(cycle, #"\UseHook{h}"#)) { XCTAssertTrue(String(describing: $0).contains("Cyclic")) }
        XCTAssertThrowsError(try run(labels + #"\DeclareHookRule{h}{A}{incompatible-error}{B}"#, #"\UseHook{h}"#))
    }

    func testBodyCollectorClosesItsOwnGroupBeforeTheOuterEndHook() throws {
        let preamble = #"""
        \makeatletter
        \def\restored{\typeout{again=\@currenvir}}
        \long\def\collect#1\end#2{#1\@checkend{#2}\aftergroup\restored\endgroup}
        \newenvironment{wrapper}{}{\typeout{wrapper end}}
        \newenvironment{collecting}{\collect}{\errmessage{not called}}
        \AddToHook{env/collecting/after}{\typeout{not called either}}
        \AddToHook{env/wrapper/after}{\typeout{wrapper after}}
        \makeatother
        """#
        let body = #"""
        \begin{wrapper}
        \begin{collecting}\begingroup A\endgroup\end{collecting}
        \begin{collecting}B\end{collecting}
        \end{wrapper}
        """#
        XCTAssertEqual(try run(preamble, body), ["again=wrapper", "again=wrapper", "wrapper end", "wrapper after"])
    }

    func testEnvironmentMismatchAndUnclosedGroupsRemainErrors() {
        let preamble = #"\newenvironment{outerenv}{}{}\newenvironment{innerenv}{}{}"#
        for body in [#"\begin{outerenv}\begingroup X\end{outerenv}"#,
                     #"\begin{outerenv}Y\end{innerenv}"#,
                     #"\begin{outerenv}\begin{innerenv}\endgroup\end{innerenv}\end{outerenv}"#,
                     #"\begin{outerenv}Z"#] {
            XCTAssertThrowsError(try run(preamble, body), body)
        }
    }

    func testCollectedEnvironmentMayInstallItsClosingGroupInThePreambleAndBody() throws {
        let definitions = #"""
        \makeatletter
        \newenvironment{restart}{\endgroup\begingroup\def\@currenvir{restart}}{\typeout{end \@currenvir}}
        \AddToHook{env/restart/after}{\typeout{restored}}
        \makeatother
        """#
        let pair = #"\begin{restart}\end{restart}"#
        let nested = #"\begin{restart}"# + pair + #"\end{restart}"#
        XCTAssertEqual(try run(definitions + pair, nested),
                       ["end restart", "restored", "end restart", "restored", "end restart", "restored"])
    }

    func testRebuiltGroupRequiresTheLocalMatchingName() {
        for replacement in [#"\def\@currenvir{wrong}"#, "", #"\let\@currenvir\relax"#,
                            #"\def\@currenvir{restart}\gdef\@currenvir{restart}"#] {
            let macros = #"\makeatletter\newenvironment{restart}{\endgroup\begingroup"# +
                replacement + #"}{}\makeatother"#
            XCTAssertThrowsError(try run(macros, #"\begin{restart}A\end{restart}"#), replacement)
            XCTAssertThrowsError(try run(macros + #"\begin{restart}\end{restart}"#, ""), replacement)
        }
    }
}
