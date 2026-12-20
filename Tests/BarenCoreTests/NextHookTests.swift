import Foundation
import XCTest
@testable import BarenCore

final class NextHookTests: XCTestCase {
    private func run(_ preamble: String, _ body: String = "X") throws -> [String] {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"\documentclass{baren}"# + preamble
            + #"\begin{document}"# + body + #"\end{document}"#]).messages
    }

    func testNextCodeOrderingDynamicRegistrationAndDeferredDeclaration() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Fixtures/expandable-document-commands/next-hooks.tex"), encoding: .utf8)
        let expected = ["base", "next-one", "next-two", "base", "dynamic-base", "same-call",
                        "dynamic-base", "same-call", "once", "following", "reverse-top", "reverse-b", "reverse-a",
                        "reverse-next", "future-before-declaration", "future-next", "parameter=inner/outer",
                        "expl-next", "one-time-next", "late-next", "underscore", "expanded-name", "relative-name"].map { "BAREN:" + $0 }
        XCTAssertEqual(try run(source), expected)
    }

    func testItemHookPatchesTheCurrentMeaningOnlyOnce() throws {
        let before = #"""
        \def\item{\typeout{early}}
        \let\saved\item
        \AddToHook{cmd/item/before}{\typeout{before}}
        \def\item{\typeout{current}}
        """#
        let body = #"""
        \let\copy\item
        \AddToHookNext{cmd/item/before}{\typeout{next}}
        \saved\copy\item
        \AddToHookNext{cmd/item/before}{\typeout{cleared}}
        \ClearHookNext{cmd/item/before}\item
        \RemoveFromHook{cmd/item/before}[*]\copy X
        """#
        XCTAssertEqual(try run(before, body), ["early", "before", "next", "current", "before", "current",
                                             "before", "current", "current"])
    }

    func testItemCanScheduleTheNextParagraphTarget() throws {
        let body = #"""
        \def\item{\typeout{item}}
        \let\saved\item
        \begingroup
        \AddToHookNext{cmd/item/before}{\AddToHookNext{para/begin}{\typeout{target}}}
        \endgroup
        \saved\noindent Z\par\typeout{after-saved}
        \item\setbox0=\vbox{\everypar{}\RawNoindent Q\par}
        \noindent A\par\item B\par
        """#
        XCTAssertEqual(try run("", body), ["item", "after-saved", "item", "target", "item"])
    }

    func testItemRegistrationDuringDocumentInitializationAndLocalReplacement() throws {
        let preamble = #"""
        \def\item{\typeout{initial}}
        \AtBeginDocument{\AddToHook{cmd/item/before}{\typeout{before}}}
        \AddToHook{begindocument/end}{\item}
        """#
        XCTAssertEqual(try run(preamble, #"\item X"#), ["before", "initial", "before", "initial"])

        // The kernel globally patches the meaning visible at registration,
        // including a local replacement introduced by the surrounding group.
        let body = #"""
        {\def\item{\typeout{local}}\AddToHookNext{cmd/item/before}{\typeout{before}}}
        \item\item X
        """#
        XCTAssertEqual(try run(#"\def\item{\typeout{outer}}"#, body), ["before", "local", "local"])
    }

    func testItemHookStopsForParameterizedReplacement() {
        XCTAssertThrowsError(try run(#"\def\item#1{#1}\AddToHookNext{cmd/item/before}{Q}"#, #"\item{X}"#)) {
            XCTAssertTrue(String(describing: $0).contains("parameterless item"), "\($0)")
        }
    }

    func testNextCodeRunsAtDocumentEntryAndExit() throws {
        let result = try run(#"""
        \AddToHook{begindocument}[base]{\typeout{begin-base}\AddToHookNext{begindocument}{\typeout{begin-added}}}
        \AddToHookNext{begindocument}{\typeout{begin-next}}
        \AddToHookNext{enddocument}{\typeout{end-next}}
        \AddToHook{enddocument}[base]{\typeout{end-base}}
        """#)
        XCTAssertEqual(result, ["begin-base", "begin-next", "begin-added", "end-base", "end-next"])
    }

    func testNextCodeClearsBeforeReentrantInvocationAndCanBeClearedByPermanentCode() throws {
        let result = try run(#"""
        \NewHook{h}\AddToHookNext{h}{\typeout{next}\UseHook{h}}\UseHook{h}
        \NewHook{clear}\AddToHookNext{clear}{\typeout{removed}}
        \AddToHook{clear}{\ClearHookNext{clear}\typeout{base}}\UseHook{clear}
        """#)
        XCTAssertEqual(result, ["next", "base"])
    }

    func testNextArgumentErrorsAndNormalizedRegistration() throws {
        XCTAssertEqual(try run(#"\NewHook{ spaced }\AddToHookNext{ spaced }{\typeout{ok}}\UseHook{spaced}"#), ["ok"])
        for source in [
            #"\NewHook{h}\AddToHookNextWithArguments{h}{X}"#,
            #"\NewHookWithArguments{h}{1}\AddToHookNextWithArguments{h}{#2}"#,
            #"\AddToHookNextWithArguments{h}{#2}\NewHookWithArguments{h}{1}"#,
            #"\AddToHookNextWithArguments{begindocument}{X}"#
        ] { XCTAssertThrowsError(try run(source), source) }
    }
}
