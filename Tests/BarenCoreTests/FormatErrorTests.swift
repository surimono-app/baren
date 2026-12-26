import XCTest
@testable import BarenCore

final class FormatErrorTests: XCTestCase {
    private func evaluate(_ body: String) throws -> [String] {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": #"\makeatletter "# + body]).messages
    }

    func testDiscardedErrorsDoNotPutHelpTextIntoAnUnsetTitle() throws {
        // PDF string conversion temporarily discards all four arguments.
        // A title supplied after that conversion must still work normally.
        let messages = try evaluate(#"""
        \let\saved\@latex@error
        \begingroup
          \let\GenericError\@gobblefour
          \edef\first{[\@title]}
          \def\@latex@error#1#2{local}
          \edef\second{[\@title][\saved{\undefinedMessage}{\undefinedHelp}]}
          \typeout{\first\second}
        \endgroup
        \title{Actual Title}
        \typeout{[\@title]}
        """#)
        XCTAssertEqual(messages, ["[][local][]", "[Actual Title]"])
    }

    func testLocalHandlerReceivesTheFourKernelArgumentsDuringExpansionAndExecution() throws {
        let messages = try evaluate(#"""
        \begingroup
          \def\GenericError#1#2#3#4{<#1|#2|#3|#4>}
          \edef\result{\@latex@error{A{B}}{Help}}
          \typeout{\result}
        \endgroup
        \begingroup
          \def\GenericError#1#2#3#4{\typeout{#2 (#4)}}
          \@latex@error{Direct}{Detail}
        \endgroup
        """#)
        XCTAssertEqual(messages, [
            "<               |LaTeX Error: A{B}|See the LaTeX manual or LaTeX Companion for explanation.|Help>",
            "LaTeX Error: Direct (Detail)"
        ])
    }

    func testSavedHandlersConsultTheLiveBindingAndResumeNormalDiagnostics() throws {
        for command in [#"\@latex@error"#, #"\saved"#] {
            let source = #"""
            \let\saved\@latex@error
            \begingroup
              \let\GenericError\@gobblefour
              \saved{Suppressed}{}
            \endgroup
            """# + command + "{Expected}{}"
            XCTAssertThrowsError(try evaluate(source)) { error in
                guard let diagnostic = error as? EngineDiagnostic else { return XCTFail("\(error)") }
                XCTAssertEqual(diagnostic.reason, "LaTeX error: Expected")
                XCTAssertEqual(diagnostic.operation, .errorMessage)
                XCTAssertNil(diagnostic.requirement)
            }
        }
    }

    func testSavingAndRestoringTheHandlerByNameDoesNotSilenceErrors() throws {
        for command in [#"\@latex@error"#, #"\saved"#] {
            let source = #"""
            \let\saved\@latex@error
            \expandafter\let\expandafter\snapshot\csname GenericError\endcsname
            {\let\GenericError\@gobblefour \saved{Suppressed}{}}
            \let\GenericError\snapshot
            """# + command + "{Expected}{Help}"
            XCTAssertThrowsError(try evaluate(source)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason, "LaTeX error: Expected")
            }
        }
    }

    func testExplicitBindingsAfterLookupAndNoexpandAreRespected() throws {
        let messages = try evaluate(#"""
        \expandafter\let\expandafter\snapshot\csname GenericError\endcsname
        \let\GenericError\relax
        \edef\result{\@latex@error{Expected}{Help}}
        \typeout{\meaning\result}
        \let\GenericError\@gobblefour
        \edef\deferred{\noexpand\@latex@error{Msg}{Help}}
        \typeout{\meaning\deferred}
        \deferred
        """#)
        XCTAssertEqual(messages, [
            #"macro:->\GenericError {               }{LaTeX Error: Expected}{See the LaTeX manual or LaTeX Companion for explanation.}{Help}"#,
            #"macro:->\@latex@error {Msg}{Help}"#
        ])
    }

    func testWrapperCanCallAStoredGenericError() throws {
        let body = #"""
        \let\original\GenericError
        \def\GenericError#1#2#3#4{\original{#1}{#2}{#3}{#4}}
        \@latex@error{Expected}{Help}
        """#
        XCTAssertThrowsError(try evaluate(body)) { error in
            let report = error as? EngineDiagnostic
            XCTAssertEqual(report?.reason, "LaTeX Error: Expected")
            XCTAssertEqual(report?.operation, .errorMessage)
            XCTAssertEqual(report?.inputStack.last?.file, "main.tex")
            XCTAssertEqual(report?.inputStack.last?.line, 3)
        }
    }

    func testAHandlerCanTurnAnErrorIntoAWarningAndContinue() throws {
        let messages = try evaluate(#"""
        \def\GenericError#1#2#3#4{\@latex@warning{continued: #2}}
        \@latex@error{Demo}{Help}
        \typeout{After}
        """#)
        XCTAssertEqual(messages, ["\nLaTeX Warning: continued: LaTeX Error: Demo on input line 2.\n", "After"])
    }

    func testAnErrorFromAWrapperDoesNotClaimTheOriginalUnicodeOperation() throws {
        let files = [
            "main.tex": #"""
            \documentclass{wrapper}
            \begin{document}
            \makeatletter
            \let\saved\GenericError
            \def\GenericError#1#2#3#4{\saved{#1}{#2}{#3}{#4}}
            湖
            \end{document}
            """#,
            "wrapper.cls": #"\ProvidesClass{wrapper}\LoadClass{baren}"#
        ]
        let inspection = try TeXEngine.inspect(entry: "main.tex", files: files, fontProfile: .computerModern,
                                               engineProfile: .pdfTeX) { _ in .stop }
        let issue = try XCTUnwrap(inspection.diagnostics.first)
        XCTAssertTrue(issue.reason.contains("Unicode character"), issue.reason)
        XCTAssertTrue(issue.inputStack.contains { $0.file == "main.tex" && $0.line == 6 })
        XCTAssertEqual(issue.operation, .errorMessage)
        XCTAssertNil(issue.requirement)
        XCTAssertNil(issue.missingInput)
    }

    func testRobustHandlerAndItsInternalBindingMayBeReplacedSeparately() throws {
        let messages = try evaluate(#"""
        \begingroup
          \expandafter\def\csname GenericError \endcsname#1#2#3#4{\typeout{Inner #2}}
          \@latex@error{First}{Help}
        \endgroup
        \begingroup
          \protected\def\replacement#1#2#3#4{\typeout{Outer #2}}
          \global\let\GenericError\replacement
        \endgroup
        \edef\report{\@latex@error{Second}{Help}}
        \report
        \MakeRobust\@latex@error
        \@latex@error{Third}{Help}
        """#)
        XCTAssertEqual(messages, [
            "Inner LaTeX Error: First",
            "Outer LaTeX Error: Second",
            "Outer LaTeX Error: Third"
        ])
    }

    func testRestoredDirectErrorKeepsItsNestedInputLocation() throws {
        let main = #"""
        \documentclass{baren}
        \begin{document}
        \makeatletter
        {\def\GenericError#1#2#3#4{\typeout{GE:forwarded=[#4]}}\@latex@error{Muted}{Local help}}
        \input{child}
        \end{document}
        """#
        let child = #"""
        \def\GEfire{\@latex@error{Nested report}{Nested help}}
        \GEfire
        """#
        let report = try TeXEngine.inspect(entry: "main.tex", files: ["main.tex": main, "child.tex": child + "\n"],
                                          fontProfile: .computerModern, engineProfile: .pdfTeX) { _ in .stop }
        XCTAssertEqual(report.messages, ["GE:forwarded=[Local help]"])
        XCTAssertEqual(report.diagnostics.map(\.reason), ["LaTeX error: Nested report"])
        let issue = try XCTUnwrap(report.diagnostics.first)
        XCTAssertEqual(issue.point, SourcePoint(file: "child.tex", line: 1, column: 53))
        XCTAssertEqual(issue.inputStack, [
            SourcePoint(file: "child.tex", line: 2, column: 1),
            SourcePoint(file: "main.tex", line: 5, column: 13)
        ])
        XCTAssertEqual(issue.operation, .errorMessage)
        XCTAssertNil(issue.requirement)
        XCTAssertNil(issue.missingInput)
    }
}
