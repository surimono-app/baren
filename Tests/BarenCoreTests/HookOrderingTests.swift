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

    func testRuleUpdatesInvalidateOnlyTheAffectedHook() throws {
        let code = labels + #"""
        \NewHook{k}\AddToHook{k}[A]{\typeout{ka}}\AddToHook{k}[B]{\typeout{kb}}
        \DeclareHookRule{k}{B}{incompatible-warning}{A}
        \UseHook{k}\UseHook{h}
        \DeclareHookRule{h}{B}{before}{A}
        \UseHook{k}\UseHook{h}
        \DeclareDefaultHookRule{C}{before}{B}
        """#
        let warning = "Incompatible LaTeX hook labels in k: A, B"
        XCTAssertEqual(try run(code, #"\UseHook{k}\UseHook{h}"#),
                       [warning, "ka", "kb", "A", "B", "C",
                        "ka", "kb", "B", "C", "A",
                        warning, "ka", "kb", "C", "B", "A"])
    }

    func testReversedOrderingAfterClearAndRegistrationChanges() throws {
        let code = #"""
        \NewReversedHook{h}
        \AddToHook{h}[A]{\typeout{A}}\AddToHook{h}[B]{\typeout{B}}\AddToHook{h}[C]{\typeout{C}}
        \DeclareHookRule{h}{A}{before}{C}
        """#
        let body = #"""
        \UseHook{h}\ClearHookRule{h}{A}{C}\UseHook{h}
        \RemoveFromHook{h}[B]\AddToHook{h}[B]{\typeout{newB}}\UseHook{h}
        """#
        XCTAssertEqual(try run(code, body), ["A", "C", "B", "C", "B", "A", "newB", "C", "A"])
    }

    func testRunningHeadInheritsRulesWithoutSuppressingItsFirstWarning() throws {
        let source = #"\documentclass{baren}"# + labels + #"""
        \DeclareHookRule{h}{A}{incompatible-warning}{B}
        \DeclareHookRule{h}{C}{before}{A}
        \begin{document}\UseHook{h}X\end{document}
        """#
        let project = try ProjectInputs(files: ["main.tex": source])
        let parent = EngineJob(project: project, fontProfile: .computerModern)
        _ = try parent.run("main.tex")
        let child = EngineJob(project: project, fontProfile: .computerModern)
        child.hookRegistry = parent.hookRegistry.forRunningHead
        for job in [parent, child, child, parent] {
            XCTAssertEqual(try job.orderedLabels(["A", "B", "C"], for: "h", reversed: false), ["B", "C", "A"])
        }
        let warning = "Incompatible LaTeX hook labels in h: A, B"
        XCTAssertEqual(parent.messages, [warning, "B", "C", "A"])
        XCTAssertEqual(child.messages, [warning])
    }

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

    func testAftergroupTokensRunBeforeTheAfterHook() throws {
        let definitions = #"""
        \def\valuebox{old}
        \def\announce{\def\valuebox{ready}\typeout{aftergroup}}
        \newenvironment{storeit}{\aftergroup\announce}{}
        \AddToHook{env/storeit/after}{\typeout{hook-\valuebox}}
        """#
        XCTAssertEqual(try run(definitions, #"\begin{storeit}A\end{storeit}"#), ["aftergroup", "hook-ready"])
    }

    func testAftergroupCanInstallThePendingEnvironmentHook() throws {
        let definitions = #"""
        \def\announce{\AddToHookNext{env/storeit/after}{\typeout{once}}\ignorespacesafterend}
        \newenvironment{storeit}{\aftergroup\announce}{}
        """#
        XCTAssertEqual(try run(definitions, #"\begin{storeit}A\end{storeit} B"#), ["once"])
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

    func testCollectorCanSupplyTheClosingGroupFromItsEndMacro() throws {
        let preamble = #"""
        \makeatletter
        \def\stage{outside}
        \def\release{\typeout{released-\stage}}
        \newenvironment{transfer}
          {\endgroup\def\@currenvir{transfer}\def\stage{body}}
          {\typeout{in-\stage}\begingroup\aftergroup\release\def\stage{closing}}
        \AddToHook{env/transfer/after}{\typeout{after-\stage}}
        \makeatother
        """#
        let outer = #"\begingroup\begin{transfer}Body\end{transfer}\typeout{enclosing-\stage}\endgroup"#
        let expected = ["in-body", "released-body", "after-body", "enclosing-body"]
        XCTAssertEqual(try run(preamble, outer + #"\typeout{restored-\stage}"#), expected + ["restored-outside"])
        let nested = #"\begingroup\begin{transfer}"# + outer + #"\end{transfer}\typeout{enclosing-\stage}\endgroup"#
        XCTAssertEqual(try run(preamble, nested + outer), expected + expected + expected)
    }

    func testClosingGroupRequiresALocallyRebuiltEnvironmentAndOneSemiSimpleLevel() {
        let body = #"\begingroup\begin{transfer}A\end{transfer}\endgroup"#
        let inherited = #"\makeatletter\begingroup\def\@currenvir{transfer}"# + body + #"\endgroup"#
        let rebuild = #"\endgroup\def\@currenvir{transfer}"#
        let unclosed = "Unclosed group at end of environment"
        for (start, finish, input, reason) in [
            ("", #"\begingroup"#, body, unclosed),
            (#"\endgroup"#, #"\begingroup"#, body, "Mismatched end environment: expected document, got transfer"),
            (#"\endgroup"#, #"\begingroup"#, inherited, unclosed),
            (#"\endgroup\def\@currenvir{other}"#, #"\begingroup"#, body, "Mismatched end environment: expected other, got transfer"),
            (rebuild, #"\begingroup\begingroup"#, body, unclosed),
            (rebuild, #"\bgroup"#, body, unclosed),
            (rebuild, #"\begingroup\def\@currenvir{transfer}"#, body, unclosed),
            (rebuild, #"\gdef\@currenvir{transfer}\begingroup"#, body, unclosed)
        ] {
            let preamble = #"\makeatletter\newenvironment{transfer}{"# + start + "}{" + finish + #"}\makeatother"#
            XCTAssertThrowsError(try run(preamble, input), preamble) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(error)")
            }
        }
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
