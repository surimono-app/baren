import Foundation
import XCTest
@testable import BarenCore

final class XeTeXCharacterFormatTests: XCTestCase {
    private func run(_ body: String, format: XeCharacterFormat? = .latex,
                     documentClass: String = "baren", text: String = "X") throws -> [String] {
        let source = #"""
        \documentclass{\#(documentClass)}
        \endlinechar=-1\relax\newlinechar=-1\relax
        \#(body)
        \begin{document}\#(text)\end{document}
        """#
        let project = try ProjectInputs(files: [
            "main.tex": source,
            "proof.cls": #"\ProvidesClass{proof}\LoadClass{baren}\def\inputencodingname{utf8}"#
        ])
        let job = EngineJob(project: project, fontProfile: .computerModern, outputProduct: .events,
                            xeInput: format == nil ? nil : XeTeXInputSession(),
                            xeCharacterFormat: format ?? .latex)
        return try job.run("main.tex").messages
    }

    func testUnicode17ScalarTables() {
        let boundaries = XeCharacterTables.boundaries, cases = XeCharacterTables.cases
        XCTAssertEqual(boundaries.count, 2857)
        XCTAssertEqual(cases.count, 2988 * 3)
        var data = Data()
        for word in boundaries + cases {
            withUnsafeBytes(of: word.bigEndian) { data.append(contentsOf: $0) }
        }
        XCTAssertEqual(DisplayCatalogDigest.sha256(data),
                       "ba5ba9e081a96353417ef1d47dd98c586c9c190dc9941a83bd44d2c98727f8a8")
    }

    func testInitialAssignmentsDependOnFormatEvenBeforeTheFirstGroup() throws {
        let codes = #"""
        \message{\the\catcode0:\the\catcode1:\the\catcode11:\the\catcode12:\the\catcode173 }
        \message{\the\lccode1:\the\lccode45:\the\sfcode125 }
        """#
        XCTAssertEqual(try run(codes, format: .plain), ["9:8:7:13:12", "13:0:0"])
        XCTAssertEqual(try run(codes), ["15:15:15:13:13", "0:45:0"])
        XCTAssertThrowsError(try run("\u{1}")) { error in
            XCTAssertTrue(String(describing: error).lowercased().contains("invalid"))
        }
    }

    func testSingleScalarMappingsAndNonletterExceptions() throws {
        let codes = #"""
        \def\probe#1{\message{\the\catcode#1:\the\lccode#1:\the\uccode#1:\the\sfcode#1 }}
        \probe{192}\probe{255}\probe{837}\probe{931}\probe{8544}\probe{12297}
        \probe{93856}\probe{66600}\probe{128512}\probe{1114111}
        """#
        // U+0345 is a combining mark. U+2160 has a lowercase value but
        // category 12. U+16EA0 was added to Unicode in version 17.
        let expected = ["11:224:192:999", "11:255:376:1000", "11:837:837:1000",
                        "11:963:931:999", "12:8560:0:1000", "12:0:0:0",
                        "11:93883:93856:999", "11:66600:66560:1000",
                        "12:0:0:1000", "12:0:0:1000"]
        XCTAssertEqual(try run(codes, format: .plain), expected)
        XCTAssertEqual(try run(codes), expected)
    }

    func testScalarControlWordsSurviveClassInputAndRemainDistinct() throws {
        let definitions = #"""
        \def\Aé{a}\def\Aé{b}\def\αβ{c}\def\日本語{d}\def\A𐐨{e}
        \message{\Aé\Aé\αβ\日本語\A𐐨}
        \ifdefined\DeclareUnicodeCharacter\bad\fi
        """#
        XCTAssertEqual(try run(definitions, documentClass: "proof"), ["abcde"])
        XCTAssertEqual(try run(definitions, format: .plain), ["abcde"])
    }

    func testFormatOverridesAreScopedAndUseTheAssignedCategory() throws {
        let input = #"""
        \def\probe{\message{\the\catcode931:\the\lccode931:\the\uccode963:\the\sfcode931 }}
        \probe
        {\catcode931=12 \lccode931=97 \uccode963=65 \sfcode931=4321 \probe
         \lowercase{\message{Σ}}\uppercase{\message{σ}}
         {\global\sfcode931=0 \global\lccode931=0 }\probe}
        \probe
        """#
        XCTAssertEqual(try run(input), ["11:963:931:999", "12:97:65:4321", "a", "A",
                                        "12:0:65:0", "11:0:931:0"])
        XCTAssertEqual(try run(#"\message{\the\sfcode931:\the\lccode931 }"#), ["999:963"])
    }

    func testCaseConversionDoesNotApplyExpandingStringMappings() throws {
        let input = #"""
        \uppercase{\message{ßσ𐐨}}\lowercase{\message{ÀΣ𐐀}}
        \def\probe#1{\ifcat A#1\message{letter}\else\message{other}\fi}
        \probe é\probe 〉\probe あ\probe ⅰ
        """#
        XCTAssertEqual(try run(input), ["ßΣ𐐀", "àσ𐐨", "letter", "other", "letter", "other"])
    }

    func testOrdinaryInputRemainsIndependentOfFormatPreference() throws {
        let probe = #"\message{\the\catcode931:\the\sfcode931:\the\sfcode125 }"#
        XCTAssertEqual(try run(probe, format: nil), ["12:1000:1000"])
        XCTAssertEqual(try run(probe), ["11:999:0"])
        XCTAssertEqual(try run(probe, format: nil), ["12:1000:1000"])
    }

    func testActiveCharactersFollowTheFormatEvenAfterCategoryChanges() throws {
        let input = #"""
        \def\grab{\let\F= }
        \def\probe#1{\expandafter\grab\Ucharcat#1 13 \message{\meaning\F}}
        \probe{9}\probe{13}\probe{173}
        \def\par{changed}\probe{13}
        """#
        XCTAssertEqual(try run(input), ["macro:-> ", #"\par"#, #"macro:->\-"#, #"\par"#])
        XCTAssertEqual(try run(input, format: .plain), ["undefined", #"\par"#, "undefined", #"\par"#])
        XCTAssertThrowsError(try run(#"\def\A{^^L}"#, format: .plain)) { error in
            XCTAssertTrue(String(describing: error).contains("Forbidden outer control sequence"))
        }
        XCTAssertEqual(try run(#"\def\A{^^L}\message{ok}"#), ["ok"])
    }

    func testFormatCodesReachParagraphEventsAndInheritedState() throws {
        for format in [XeCharacterFormat.plain, .latex] {
            let input = #"""
            \documentclass{baren}\begin{document}
            X{\lccode45=127 \sfcode192=1 Y}Z\end{document}
            """#
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": input]),
                                outputProduct: .events, xeInput: XeTeXInputSession(),
                                xeCharacterFormat: format)
            let result = try job.run("main.tex")
            let lowercase = result.events.compactMap { event -> Int? in
                guard case .paragraphParameters(let p) = event else { return nil }
                return p.lowercaseCode(forByte: 45)
            }
            let spacing = result.events.compactMap { event -> Int? in
                guard case .spaceFactorCodes(let codes) = event else { return nil }
                return codes[192]
            }
            let expected = format == .plain ? 0 : 45
            XCTAssertEqual(lowercase.first, expected)
            XCTAssertTrue(lowercase.contains(127))
            XCTAssertEqual(lowercase.last, expected)
            XCTAssertEqual(spacing.first, 999)
            XCTAssertTrue(spacing.contains(1))
            XCTAssertEqual(spacing.last, 999)
            let child = EngineJob(project: try ProjectInputs(files: [:]))
            child.inheritTeXState(from: job)
            XCTAssertEqual(child.characterCaseCode(45, upper: false), expected)
            XCTAssertEqual(child.state.spaceFactorCodes[192], 999)
        }
    }

    func testActiveZeroIsAnErrorOnlyWhenExpanded() throws {
        let capture = #"""
        \def\grab{\let\F= }\expandafter\grab\Ucharcat 0 13\relax
        \ifdefined\F\message{defined}\else\message{absent}\fi
        """#
        XCTAssertEqual(try run(capture), ["defined"])
        XCTAssertEqual(try run(capture, format: .plain), ["absent"])
        // With no endline character, the scanner expands the conditional
        // while looking for the end of 13, before the let takes effect.
        let early = capture.replacingOccurrences(of: #"\relax"#, with: "")
        XCTAssertEqual(try run(early), ["absent"])
        XCTAssertThrowsError(try run(capture + #"\F"#)) { error in
            XCTAssertTrue(String(describing: error).contains("kernel/bad-exp-end-f"))
        }
    }
}
