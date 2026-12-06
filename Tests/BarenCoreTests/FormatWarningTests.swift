import Foundation
import XCTest
@testable import BarenCore

final class FormatWarningTests: XCTestCase {
    private func run(_ source: String) throws -> EngineResult {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
    }

    func testWarningSuffixCanBeConsumedByPackageMacros() throws {
        let result = try run(#"""
        \makeatletter\def\on@line{ ON-LINE}
        \PackageWarning{probe}{With line}
        \PackageWarningNoLine{probe}{Without line}
        \PackageWarning{caption}{Caption.^^JExplanation\@gobbletwo}
        \def\MT@warning#1{\PackageWarning{microtype}{#1\@gobble}}
        \MT@warning{Microtype}
        """#)
        XCTAssertEqual(result.messages, ["\nPackage probe Warning: With line ON-LINE.\n",
            "\nPackage probe Warning: Without line.\n", "\nPackage caption Warning: Caption.\nExplanation\n",
            "\nPackage microtype Warning: Microtype.\n"])
    }

    func testWarningMacrosRespectSavedAliasesAndLocalGenericReplacement() throws {
        let result = try run(#"""
        \makeatletter\def\on@line{ ON-LINE}\def\MessageBreak{RESTORED}
        \let\saved\PackageWarning
        {\def\GenericWarning#1#2{\typeout{\detokenize{#2}}}\saved{probe}{Local}}
        \saved{probe}{After\MessageBreak break}
        \typeout{\MessageBreak}
        """#)
        XCTAssertEqual(result.messages, ["Package probe Warning: Local",
            "\nPackage probe Warning: After\n(probe)                break ON-LINE.\n", "RESTORED"])
    }

    func testTypeoutUsesReservedStreamProtectsRobustCommandsAndRestoresParagraph() throws {
        let source = #"""
        \makeatletter\newwrite\capture\immediate\openout\capture=warnings.txt
        \DeclareRobustCommand\sampleprotected{NO-EXPANSION}
        {\let\@unused\capture\typeout{A\par B\sampleprotected}}
        \immediate\closeout\capture\typeout{Visible}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.document.messages, ["Visible"])
        XCTAssertEqual(result.auxiliary.files["warnings.txt"], "A\n\nB\\sampleprotected \n")
    }

    func testWarningExpansionStillRejectsUndefinedCommands() throws {
        XCTAssertThrowsError(try run(#"\PackageWarning{probe}{\undefinedWarningContent}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("undefinedWarningContent"))
        }
    }

    func testImmediateStreamsRunOnceWhenPackingEvenIfABoxIsCopiedOrDiscarded() throws {
        let source = #"""
        \makeatletter\newwrite\capture
        \def\phase{packing}
        \setbox0=\vbox{\immediate\openout\capture=box.txt
          \immediate\write\capture{DIRECT=\phase}
          \let\@unused\capture\typeout{TYPEOUT=\phase}
          \setbox2=\vbox{\typeout{NESTED=\phase}}\copy2\copy2
          \immediate\closeout\capture}
        \def\phase{after}\copy0\copy0
        \setbox0=\vbox{\typeout{DISCARDED=once}}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.document.messages, ["DISCARDED=once"])
        XCTAssertEqual(result.auxiliary.files["box.txt"], "DIRECT=packing\nTYPEOUT=packing\nNESTED=packing\n")
    }
}
