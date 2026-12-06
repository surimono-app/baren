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
