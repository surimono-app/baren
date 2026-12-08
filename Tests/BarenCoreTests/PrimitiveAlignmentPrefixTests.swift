import XCTest
@testable import BarenCore

final class PrimitiveAlignmentPrefixTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body +
            #"\typeout{DIM=\number\wd0/\number\ht0/\number\dp0}\box0\end{document}"#],
            fontProfile: .computerModern)
    }

    func testLookaheadPrefixMayOpenAnImplicitHorizontalBox() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup\cr A\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=491521/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testLookaheadPrefixMayOpenAnImplicitSimpleGroup() throws {
        let result = try compile(#"\def\Start{\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup\cr A\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=491521/447828/0"])
    }

    func testLookaheadPrefixLeavesColumnAndRowTerminatorsVisible() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup&\Peek#\egroup\cr A&B\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=955736/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testLookaheadOfEmptyFirstCellRunsItsSuffixBeforeTheNextCell() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup&\Peek#\egroup\cr &B\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=464215/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "B")
    }

    func testImplicitPrefixGroupsStillRestoreLocalAssignments() throws {
        let result = try compile(#"\count255=7\def\Start{\bgroup\count255=9}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup\cr A\cr}}\typeout{OUTER=\the\count255}"#)
        XCTAssertEqual(result.document.messages, ["OUTER=7", "DIM=491521/447828/0"])
    }

    func testNestedAlignmentHasItsOwnInputBraceState() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup&\Peek#\egroup\cr \vbox{\halign{#&#\cr A&B\cr}}&C\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=1429052/447828/0"])
    }

    func testRepeatedTemplateStartsAnIndependentEntryState() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup&&\Peek#\egroup\cr A&B&C\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=1429052/447828/0"])
    }

    func testPrefixCanConsumeItsFirstEntryTokenAsAnArgument() throws {
        let result = try compile(#"\def\Start#1{\hbox\bgroup#1}\setbox0=\vbox{\halign{\Start#\egroup&#\cr A&B\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=955736/447828/0"])
    }

    func testUnbalancedExplicitBracesCannotMasqueradeAsCompleteGroups() throws {
        for body in [#"\setbox0=\vbox{\halign{#&#\cr {A\egroup&B\cr}}"#,
                     #"\setbox0=\vbox{\halign{#&#\cr \bgroup A}&B\cr}}"#] {
            XCTAssertThrowsError(try compile(body))
        }
    }

    func testRowEndingLookaheadMayInspectTheClosingAlignmentBrace() throws {
        let result = try compile(#"\def\Finish{\cr}\def\EndRow{\futurelet\Next\Finish}\setbox0=\vbox{\halign{#\cr A\EndRow}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=491521/447828/0"])
    }

    func testEndMarkerCannotCloseAnExtraImplicitBox() throws {
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\halign{#&#\cr \hbox\bgroup A&B\egroup\cr}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unclosed group at end of alignment entry"))
        }
    }

    func testReadBracesCanBeConsumedByLetAndReusedThroughAliases() throws {
        for body in [#"\setbox0=\vbox{\halign{#\cr \let\Open={\Open A}\cr}}"#,
                     #"\setbox0=\vbox{\halign{#\cr {A\let\Close=}\Close\cr}}"#] {
            XCTAssertEqual(try compile(body).document.messages, ["DIM=491521/447828/0"])
        }
    }

    func testLocalSharedAndRepeatedMacroArgumentsKeepBalancedBraceInput() throws {
        let result = try compile(#"\setbox0=\vbox{\halign{#&#\cr \def\Identity#1{#1}\def\Twice#1{#1#1}\Identity{{A}}\Twice{{B}}&C\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=1893267/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABBC")
    }

    func testTemplateEndCannotLeakAnAssignmentPrefixIntoTheNextCell() throws {
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\halign{#&#\cr A\global&\count255=3 B\cr}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Invalid assignment prefix at end of alignment entry"))
        }
    }

    func testTemplateEndDoesNotUseARedefinedEgroupMeaning() throws {
        let result = try compile(#"\let\SavedEnd\egroup\outer\def\egroup{X}\setbox0=\vbox{\halign{\hbox\bgroup#\SavedEnd\cr A\cr}}\let\egroup\SavedEnd"#)
        XCTAssertEqual(result.document.messages, ["DIM=491521/447828/0"])
    }

    func testStoredTokenListsAndDocumentArgumentsAreFreshExpansionInput() throws {
        let result = try compile(#"\setbox0=\vbox{\halign{#&#\cr \toks0={{A}}\the\toks0\the\toks0\NewDocumentCommand\Twice{m}{#1#1}\Twice{{B}}&C\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=2384788/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "AABBC")
    }

    func testHashBraceDelimitersSeparateConsumedAndReinsertedBraces() throws {
        let definitions = #"\def\Start#{A}\def\Once#1#{#1}\def\Twice#1#{#1#1}"#
        let calls = #"\Start{B}\Once A{B}\Twice A{B}"#
        for inside in [false, true] {
            let result = try compile((inside ? "" : definitions) +
                #"\setbox0=\vbox{\halign{#\cr "# + (inside ? definitions : "") + calls + #"\cr}}"#)
            XCTAssertEqual(result.document.messages, ["DIM=3358729/447828/0"])
            XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABABAAB")
        }
    }

    func testMacroScannersCannotConsumeOrReturnThePrivateTemplateEnd() throws {
        for body in [#"\setbox0=\vbox{\halign{#\cr \def\Gobble#1{}\Gobble\cr}}}"#,
                     #"\setbox0=\vbox{\halign{#\cr \def\Identity#1{#1}\Identity\cr}}"#] {
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains("Forbidden alignment template end while scanning"))
            }
        }
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\halign{#\cr \let\Hold=\cr\Hold}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Alignment template end was not executed"))
        }
    }

    func testInspectingThePrivateTemplateEndRemainsAnExplicitBoundary() throws {
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\halign{#\cr \def\After{\ifx\Peek\egroup X\else Y\fi}\futurelet\Peek\After\cr}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Inspecting alignment template completion is unsupported"))
        }
    }

    func testNoexpandStillAllowsThePrivateTemplateEndToExecute() throws {
        let result = try compile(#"\setbox0=\vbox{\halign{#\cr \noexpand\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=0/0/0"])
    }
}
