import XCTest
@testable import BarenCore

final class KernelHookSocketTests: XCTestCase {
    private func run(_ body: String, preamble: String = "") throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"\documentclass{baren}"# + preamble
            + #"\begin{document}"# + body + #" X\end{document}"#])
    }

    func testLabelHookSeesRawKeyAndUpdatesLocalReferenceFields() throws {
        let document = try run(#"\label{\key}\typeout{OUT=\key/\title}"#, preamble: #"""
        \def\key{OUTER}\def\title{outer}
        \AddToHookWithArguments{label}{\def\key{INNER}\def\title{inside}\typeout{KEY=#1/\title}}
        """#)
        XCTAssertEqual(document.messages, ["KEY=INNER/inside", "OUT=OUTER/outer"])
    }

    func testOneTimeHookRepeatsAndMixesNestedDefinitions() throws {
        let document = try run(#"""
        \UseOneTimeHookWithArguments{once}{1}{A}
        \AddToHook{once}{\typeout{LATE}}
        \UseOneTimeHookWithArguments{once}{1}{\typeout{SECOND}}
        """#, preamble: #"""
        \AddToHookWithArguments{once}{\def\x##1{##1/#1}\typeout{USE=\x{one}}}
        \NewHookWithArguments{once}{1}
        """#)
        XCTAssertEqual(document.messages, ["USE=one/A", "LATE", "SECOND"])
    }

    func testUndefinedAndInvalidHookParameters() throws {
        XCTAssertNoThrow(try run(#"\UseHookWithArguments{unused}{2}{\errorA}{\errorB}"#))
        for code in [#"\NewHook{h}\AddToHookWithArguments{h}{X}"#,
                     #"\NewHookWithArguments{h}{10}"#,
                     #"\NewHookWithArguments{h}{1}\AddToHookWithArguments{h}{#2}"#,
                     #"\AddToHookWithArguments{h}{#2}\NewHookWithArguments{h}{1}"#,
                     #"\NewHookWithArguments{label}{1}"#] {
            XCTAssertThrowsError(try run("", preamble: code), code)
        }
    }

    func testCounterSocketsCanOverrideTargetOrSkipCounterStep() throws {
        let doc = try run(#"""
        \refstepcounter{test}\typeout{CTR=\thetest/\@currentHref}
        {\AssignSocketPlug{refstepcounter/target}{custom}
         \refstepcounter{test}\typeout{CTR=\thetest/\@currentHref}}
        {\AssignSocketPlug{refstepcounter}{noop}\refstepcounter{test}}
        \refstepcounter{test}\typeout{CTR=\thetest/\@currentHref}
        """#, preamble: #"""
        \makeatletter\newcounter{test}
        \NewSocketPlug{refstepcounter/target}{custom}{\xdef\@currentHref{custom-#1}}
        """#)
        XCTAssertEqual(doc.messages, ["CTR=1/test.1", "CTR=2/custom-test", "CTR=3/test.3"])
    }

    func testInvalidSocketDeclarationsAndAssignments() throws {
        for code in [#"\NewSocket{s}{10}"#, #"{\NewSocket{s}{1}}"#,
                     #"\NewSocket{s}{1}\NewSocket{s}{2}"#,
                     #"\NewSocket{s}{1}\NewSocketPlug{s}{identity}{X}"#,
                     #"\NewSocket{s}{1}\NewSocketPlug{s}{bad}{#2}"#,
                     #"\NewSocket{s}{1}\AssignSocketPlug{s}{missing}"#,
                     #"\NewSocketPlug{unknown}{missing}{X}"#,
                     #"\AssignSocketPlug{unknown}{missing}"#] {
            XCTAssertThrowsError(try run("", preamble: code), code)
        }
    }
}
