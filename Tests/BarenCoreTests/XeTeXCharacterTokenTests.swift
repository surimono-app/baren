import Foundation
import XCTest
@testable import BarenCore

final class XeTeXCharacterTokenTests: XCTestCase {
    private func run(_ body: String, xe: Bool = true) throws -> [String] {
        let source = #"""
        \documentclass{baren}
        \endlinechar=-1\relax\newlinechar=-1\relax
        \#(body)
        \begin{document}X\end{document}
        """#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]),
                            fontProfile: .computerModern, outputProduct: .events,
                            xeInput: xe ? XeTeXInputSession() : nil)
        return try job.run("main.tex").messages
    }

    func testOrdinaryJobsDoNotAcquireEitherConversion() throws {
        let names = #"\ifdefined\Uchar\message{a}\fi\ifdefined\Ucharcat\message{b}\fi"#
        XCTAssertEqual(try run(names), ["a", "b"])
        XCTAssertEqual(try run(names, xe: false), [])
        for command in [#"\Uchar 65 "#, #"\Ucharcat 97 11 "#] {
            XCTAssertThrowsError(try run(command, xe: false)) { error in
                XCTAssertTrue(String(describing: error).contains("Unsupported control sequence"))
            }
        }
    }

    func testUcharIgnoresCurrentCatcodesAndCombinesNoScalars() throws {
        let input = #"""
        \def\letterA{A}\edef\otherA{\Uchar65 }
        \ifx\letterA\otherA\bad\fi
        \def\spaceA{ }\edef\spaceB{\Uchar32 }
        \ifx\spaceA\spaceB\else\bad\fi
        \edef\out{\Uchar"65 \Uchar"301 \Uchar"1F680 \Uchar"10FFFF }
        \message{\out}
        """#
        let value = try XCTUnwrap(run(input).first)
        XCTAssertEqual(value.unicodeScalars.map(\.value), [0x65, 0x301, 0x1F680, 0x10FFFF])
    }

    func testUcharcatCreatesOneCharacterWithTheRequestedCategory() throws {
        // Supply an explicit space after the equals sign, so \let will
        // retain even a space token with a nonstandard character code.
        let letOne = #"\def\grab{\let\Q= }\expandafter\grab\Ucharcat 65 "#
        let labels = [1: "begin-group character", 2: "end-group character",
                      3: "math shift character", 4: "alignment tab character",
                      6: "macro parameter character", 7: "superscript character",
                      8: "subscript character", 10: "blank space", 11: "the letter", 12: "the character"]
        for (category, label) in labels {
            let input = letOne + String(category) + #" \message{\meaning\Q}"#
            XCTAssertEqual(try run(input), [label + " A"], "\(category)")
        }
        XCTAssertEqual(try run(#"\def~{active}\edef\x{\Ucharcat126 13 }\message{\x}"#), ["active"])
        XCTAssertEqual(try run(#"\catcode"1F600=13\relax\def😀{active}\message{\Ucharcat"1F600 13 }"#), ["active"])
    }

    func testOnlyAnOrdinarySpaceIsSkippedAtTheStartOfAMacroArgument() throws {
        let input = #"""
        \def\scan#1#2\stop{\message{[#1]}}
        \expandafter\scan\Ucharcat 65 10 B\stop
        \expandafter\scan\Ucharcat 32 10 B\stop
        \expandafter\scan\Ucharcat 32 12 B\stop
        \expandafter\scan\Ucharcat "1F680 10 B\stop
        """#
        XCTAssertEqual(try run(input), ["[A]", "[B]", "[ ]", "[🚀]"])
    }

    func testExpansionScansBothIntegersAndPreservesBranchDelimiters() throws {
        let input = #"""
        \let\saved\Ucharcat\def\Ucharcat{changed}
        \count9=11 \def\code{"6F22}
        \edef\m{\iftrue\saved\code \count9\else bad\fi}
        \message{\m/\Ucharcat}
        \edef\m{\iftrue\Uchar"41\else bad\fi}\message{\m}
        \expandafter\def\csname m\Uchar"1F600 \endcsname{OK}
        \message{\csname m😀\endcsname}
        """#
        XCTAssertEqual(try run(input), ["漢/changed", "A", "OK"])
    }

    func testAliasesRetainTheirExpandableMeaning() throws {
        let input = #"""
        \let\convert\Uchar
        \edef\m{\noexpand\convert 65 }\message{\meaning\m}
        \ifcat\noexpand\convert\relax\message{relax}\else\bad\fi
        \ifx\convert\Uchar\else\bad\fi
        \let\Uchar\relax\message{\convert 66 }
        """#
        XCTAssertEqual(try run(input), ["macro:->\\convert 65 ", "relax", "B"])
    }

    func testInvalidOperandsReportTheGeneratingCommand() throws {
        for code in [-1, 0xD800, 0xDFFF, 0x110000, 2_147_483_647] {
            for name in ["Uchar", "Ucharcat"] {
                try reject(#"\edef\m{\\#(name) \#(code) 11}"#, "Invalid XeTeX Unicode scalar: \(code)")
            }
        }
        for category in [-1, 0, 5, 9, 14, 15, 16, 255, 2_147_483_647] {
            try reject(#"\edef\m{\Ucharcat 65 \#(category) }"#, "Invalid XeTeX Ucharcat category: \(category)")
        }
    }

    private func reject(_ body: String, _ reason: String) throws {
        XCTAssertThrowsError(try run(body)) { error in
            guard let diagnostic = error as? EngineDiagnostic else { return XCTFail("\(error)") }
            XCTAssertEqual(diagnostic.reason, reason)
            XCTAssertEqual(diagnostic.point.file, "main.tex")
            XCTAssertEqual(diagnostic.point.line, 3)
        }
    }
}
