import XCTest
@testable import BarenCore

final class AuxiliaryWriteConvergenceTests: XCTestCase {
    private func compile(_ body: String, limit: Int = 5, files: [String: String] = [:],
                         preamble: String = "") throws -> CompilationOutput {
        var inputs = files
        inputs["main.tex"] = #"\documentclass{baren}\makeatletter\def\saved{0}"# + preamble
            + #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: inputs, maxPasses: limit)
    }

    // Original pdfTeX runs of these custom records produce 0, 1, 1;
    // the incrementing case produces 0, 1, 2, 2 without using ref/newlabel.
    private let recordOne = #"\string\gdef\string\saved{1}"#

    func testImmediateAndShippedCustomRecordsRepeatUntilTheirBytesStabilize() throws {
        for prefix in [#"\immediate"#, ""] {
            let source = #"\typeout{value:\saved}\noindent\saved"#
                + prefix + #"\write\@auxout{"# + recordOne + "}"
            let limited = try compile(source, limit: 1)
            XCTAssertEqual(limited.auxiliary.status, .passLimit)
            XCTAssertEqual(limited.auxiliary.passes, 1)
            XCTAssertTrue(limited.document.messages.contains("value:0"))
            let settled = try compile(source)
            XCTAssertEqual(settled.auxiliary.status, .stable)
            XCTAssertEqual(settled.auxiliary.passes, 2)
            XCTAssertTrue(settled.document.messages.contains("value:1"))
            XCTAssertEqual(settled.auxiliary.files["main.aux"], "\\gdef\\saved{1}\n")
        }
    }

    func testCustomRecordMayRequireMoreThanTwoPasses() throws {
        let body = #"""
        \typeout{value:\saved}\noindent\saved
        \count255=\saved\relax\ifnum\count255<2\relax\advance\count255 1\relax\fi
        \immediate\write\@auxout{\string\gdef\string\saved{\the\count255}}
        """#
        let output = try compile(body)
        XCTAssertEqual(output.auxiliary.status, .stable)
        XCTAssertEqual(output.auxiliary.passes, 3)
        XCTAssertTrue(output.document.messages.contains("value:2"))
        XCTAssertEqual(output.auxiliary.files["main.aux"], "\\gdef\\saved{2}\n")
    }

    func testCycleOutranksPassLimitOnItsFinalStep() throws {
        let body = #"""
        \noindent\saved
        \count255=\saved\relax
        \ifnum\count255<2\relax\advance\count255 1\relax
          \immediate\write\@auxout{\string\gdef\string\saved{\the\count255}}\fi
        """#
        let earlier = try compile(body, limit: 2, files: ["main.aux": ""])
        XCTAssertEqual(earlier.auxiliary.status, .passLimit)
        XCTAssertNil(earlier.auxiliary.cycleLength)
        XCTAssertTrue(earlier.document.messages.contains("Cross-references did not stabilize by pass 2"))
        let cycle = try compile(body, limit: 3, files: ["main.aux": ""])
        XCTAssertEqual(cycle.auxiliary.status, .cycle)
        XCTAssertEqual(cycle.auxiliary.cycleLength, 3)
        XCTAssertEqual(cycle.auxiliary.unstableFiles, ["main.aux"])
        XCTAssertTrue(cycle.document.messages.contains("Cross-reference cycle detected"))
        XCTAssertFalse(cycle.document.messages.contains("Cross-references did not stabilize by pass 3"))
    }

    func testEquivalentStringsWithDifferentUTF8StillNeedANewPass() throws {
        let composed = "\u{E9}", decomposed = "e\u{301}"
        XCTAssertEqual(composed, decomposed)
        XCTAssertFalse(composed.utf8.elementsEqual(decomposed.utf8))
        let initial = "\\gdef\\saved{" + decomposed + "}\n"
        let final = "\\gdef\\saved{" + composed + "}\n"
        let source = #"\noindent X\immediate\write\@auxout{\string\gdef\string\saved{"# + composed + "}}"
        let first = try compile(source, limit: 1, files: ["main.aux": initial])
        XCTAssertEqual(first.auxiliary.status, .passLimit)
        XCTAssertEqual(first.auxiliary.unstableFiles, ["main.aux"])
        let last = try compile(source, limit: 2, files: ["main.aux": initial])
        XCTAssertEqual(last.auxiliary.status, .stable)
        XCTAssertEqual(last.auxiliary.passes, 2)
        XCTAssertNil(last.auxiliary.unstableFiles)
        let contents = try XCTUnwrap(last.auxiliary.files["main.aux"])
        XCTAssertTrue(contents.utf8.elementsEqual(final.utf8))
    }

    func testCustomRecordsDetectCyclesIncludingAPassWithNoNewWrite() throws {
        let always = #"""
        \noindent\saved
        \ifnum\saved=0\relax
          \immediate\write\@auxout{\string\gdef\string\saved{1}}
        \else\immediate\write\@auxout{\string\gdef\string\saved{0}}\fi
        """#
        let conditional = #"""
        \noindent\saved
        \ifnum\saved=0\relax
          \immediate\write\@auxout{\string\gdef\string\saved{1}}\fi
        """#
        for (source, passes) in [(always, 3), (conditional, 2)] {
            let output = try compile(source)
            XCTAssertEqual(output.auxiliary.status, .cycle)
            XCTAssertEqual(output.auxiliary.passes, passes)
            XCTAssertEqual(output.auxiliary.cycleLength, 2)
            XCTAssertEqual(output.auxiliary.unstableFiles, ["main.aux"])
        }
    }

    func testUnshippedWritesUnrelatedFilesAndUnusedLabelsStaySinglePass() throws {
        let cases = [
            #"\setbox0=\hbox{\write\@auxout{"# + recordOne + #"}}X"#,
            #"\newwrite\out\immediate\openout\out=record.txt\immediate\write\out{data}X"#,
            #"\label{unused}X"#,
            "X"
        ]
        for body in cases {
            let output = try compile(body)
            XCTAssertEqual(output.auxiliary.status, .singlePass)
            XCTAssertEqual(output.auxiliary.passes, 1)
        }
    }

    func testAnAuxNamedFileWithoutALatexDocumentDoesNotEnableReplay() throws {
        let source = #"\immediate\openout0=main.aux\immediate\write0{data}\immediate\closeout0 X"#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.auxiliary.status, .singlePass)
        XCTAssertEqual(output.auxiliary.passes, 1)
        XCTAssertEqual(output.auxiliary.files["main.aux"], "data\n")
    }

    func testMatchingInitialCustomRecordSettlesOnTheFirstPass() throws {
        let body = #"\typeout{value:\saved}X\immediate\write\@auxout{"# + recordOne + "}"
        let output = try compile(body, files: ["main.aux": "\\gdef\\saved{1}\n"])
        XCTAssertEqual(output.auxiliary.status, .stable)
        XCTAssertEqual(output.auxiliary.passes, 1)
        XCTAssertTrue(output.document.messages.contains("value:1"))
    }

    func testNoFilesRetainsTheSinglePassContract() throws {
        let body = #"\typeout{value:\saved}X\immediate\write\@auxout{"# + recordOne + "}"
        let output = try compile(body, files: ["main.aux": "\\gdef\\saved{1}\n"], preamble: #"\nofiles"#)
        XCTAssertEqual(output.auxiliary.status, .singlePass)
        XCTAssertEqual(output.auxiliary.passes, 1)
        XCTAssertEqual(output.auxiliary.files, [:])
        XCTAssertTrue(output.document.messages.contains("value:1"))
    }

    func testCustomRecordsWrittenIntoIncludedPartsAreReplayed() throws {
        let output = try compile(#"\include{part}\typeout{value:\saved}X"#,
                                 files: ["part.tex": #"\immediate\write\@auxout{"# + recordOne + "}"])
        XCTAssertEqual(output.auxiliary.status, .stable)
        XCTAssertEqual(output.auxiliary.passes, 2)
        XCTAssertTrue(output.document.messages.contains("value:1"))
        XCTAssertTrue(output.auxiliary.files["part.aux"]?.contains("\\gdef\\saved{1}") == true)
    }

    func testNamespacedRecordReaderStoresGlobalUnexpandedTokensAndWarnsOnDuplicates() throws {
        let preamble = #"""
        \def\value{A}\begingroup\@newl@bel{record}{key}{{\value}{2}}\endgroup\def\value{B}
        \let\savedRecord\@newl@bel
        """#
        let body = #"""
        \typeout{global:\csname record@key\endcsname}
        \savedRecord{record}{body}{C}\savedRecord{record}{body}{D}
        \typeout{body:\csname record@body\endcsname}X
        """#
        let output = try compile(body, preamble: preamble)
        XCTAssertTrue(output.document.messages.contains("global:{B}{2}"))
        XCTAssertTrue(output.document.messages.contains("body:D"))
        XCTAssertTrue(output.document.messages.contains { $0.contains("Label `body' multiply defined") })
    }

    func testNamespacedRecordReaderRetainsItsPreambleOnlyRestriction() throws {
        XCTAssertThrowsError(try compile(#"\@newl@bel{record}{body}{X}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Command can be used only in the preamble"))
        }
    }
}
