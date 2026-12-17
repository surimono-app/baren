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

    func testOneTimeUseDoesNotDeclareAnUnknownHook() throws {
        let document = try run(#"""
        \UseOneTimeHookWithArguments{future}{1}{\errorDiscarded}
        \AddToHook{future}{\typeout{LATE}}
        \AddToHookNext{future}{\typeout{LATE-NEXT}}
        \UseHook{future}
        \UseOneTimeHookWithArguments{future}{1}{\typeout{SECOND}}
        """#, preamble: #"""
        \AddToHook{future}{\typeout{EARLY}}
        \AddToHookNext{future}{\typeout{NEXT}}
        """#)
        XCTAssertEqual(document.messages, ["LATE", "SECOND"])
        XCTAssertThrowsError(try run(#"\UseOneTimeHook{unknown}\NewHook{unknown}"#)) {
            XCTAssertTrue(String(describing: $0).contains("already been declared"))
        }
    }

    func testDocumentHooksCanBeConsumedBeforeTheirAutomaticCall() throws {
        let document = try run(#"""
        \AddToHook{begindocument}{\typeout{LATE-BEGIN}}
        \UseOneTimeHook{enddocument}
        \AddToHook{enddocument}{\typeout{LATE-END}}
        \typeout{BODY}
        """#, preamble: #"""
        \AddToHook{begindocument}{\typeout{BEGIN}}
        \AddToHookNext{begindocument}{\typeout{NEXT-BEGIN}}
        \AddToHook{enddocument}{\typeout{END}}
        \AddToHookNext{enddocument}{\typeout{NEXT-END}}
        \UseOneTimeHook{begindocument}
        \typeout{PREAMBLE}
        """#)
        XCTAssertEqual(document.messages, ["BEGIN", "NEXT-BEGIN", "PREAMBLE", "LATE-BEGIN",
                                           "END", "NEXT-END", "LATE-END", "BODY"])
        XCTAssertEqual(document.pages.count, 1)
    }

    func testDocumentNextCodeWaitsForAnOrdinaryCallAfterManualUse() throws {
        let document = try run(#"""
        \typeout{BODY}
        \UseHook{begindocument}
        """#, preamble: #"""
        \UseOneTimeHook{begindocument}
        \AtBeginDocument{\typeout{AT}}
        \AddToHookNext{begindocument}{\typeout{NEXT}}
        \typeout{PREAMBLE}
        """#)
        XCTAssertEqual(document.messages, ["AT", "PREAMBLE", "BODY", "NEXT"])
        XCTAssertThrowsError(try run(#"\AtBeginDocument{X}"#))
    }

    func testKernelAndGenericHooksKeepTheirOrder() throws {
        for name in ["include/end", "include/after", "class/after", "package/after", "file/after",
                     "package/a/after/x", "env//after"] {
            let code = #"""
            \AddToHook{\#(name)}[first]{\typeout{FIRST}}
            \AddToHook{\#(name)}[second]{\typeout{SECOND}}
            \UseHook{\#(name)}
            """#
            XCTAssertEqual(try run(code).messages, ["SECOND", "FIRST"], name)
        }
        let code = #"""
        \AddToHook{env/x/after}[first]{\typeout{FIRST}}
        \AddToHook{env/x/after}[second]{\typeout{SECOND}}
        """#
        let declare = #"\NewHook{env/x/after}"#
        let use = #"\UseHook{env/x/after}"#
        XCTAssertEqual(try run(use, preamble: code + declare).messages, ["SECOND", "FIRST"])
        XCTAssertEqual(try run(use, preamble: declare + code).messages, ["FIRST", "SECOND"])
    }

    func testGenericHookRequiresTheRightFamilyAndPathComponent() throws {
        let document = try run(#"""
        \UseOneTimeHook{include/part/end}
        \UseOneTimeHook{include/dir/part/end}
        \UseOneTimeHook{unknown/part/end}
        """#, preamble: #"""
        \AddToHook{include/part/end}[first]{\typeout{FIRST}}
        \AddToHook{include/part/end}[second]{\typeout{SECOND}}
        \AddToHook{include/part/end}{\typeout{TOP}}
        \AddToHookNext{include/part/end}{\typeout{NEXT}}
        \AddToHookNext{include/dir/part/end}{\typeout{WRONG-PATH}}
        \AddToHook{unknown/part/end}{\typeout{WRONG-FAMILY}}
        """#)
        XCTAssertEqual(document.messages, ["TOP", "SECOND", "FIRST", "NEXT"])
    }

    func testKernelDeclarationsDifferFromGenericHookNames() throws {
        for name in ["begindocument", "begindocument/end", "enddocument", "enddocument/afteraux",
                     "class/before", "package/after", "file/before", "file/after", "include/before",
                     "selectfont", "shipout/firstpage", "shipout/lastpage", "rmfamily", "class/after",
                     "include/end", "include/after", "include/excluded", "enddocument/info", "enddocument/end",
                     "enddocument/afterlastpage", "begindocument/before", "package/before", "normalfont",
                     "sffamily", "ttfamily", "shipout", "shipout/before", "shipout/after", "shipout/foreground",
                     "shipout/background", "bfseries", "mdseries", "bfseries/defaults", "mdseries/defaults",
                     "label", "expand@font@defaults"] {
            XCTAssertThrowsError(try run("", preamble: #"\NewHook{"# + name + "}"), name) { error in
                XCTAssertTrue(String(describing: error).contains("already been declared"), "\(name) \(error)")
            }
        }
        XCTAssertNoThrow(try run("", preamble: #"\NewHook{file/input.tex/before}\NewHook{env/example/before}"#))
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
