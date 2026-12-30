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

    func testPlainCharacterClassTable() {
        let classes = XeCharacterTables.plainClasses
        XCTAssertEqual(classes.count, 381)
        var data = Data()
        for word in classes {
            withUnsafeBytes(of: word.bigEndian) { data.append(contentsOf: $0) }
        }
        XCTAssertEqual(DisplayCatalogDigest.sha256(data),
                       "5b71fcc05c4602fd147e3430bd928def4dd290c48a41c8a7a6f356ecac525d0c")
    }

    func testPlainAndLaTeXStartWithDifferentCharacterClasses() throws {
        let probe = #"""
        \message{\the\XeTeXcharclass`日/\the\XeTeXcharclass`〈/\the\XeTeXcharclass`。}
        \message{\the\XeTeXcharclass"3099 /\the\XeTeXcharclass"20000 /\the\XeTeXcharclass"10FFFF }
        """#
        XCTAssertEqual(try run(probe, format: .plain), ["1/2/3", "256/1/0"])
        XCTAssertEqual(try run(probe), ["0/0/0", "0/0/0"])
        XCTAssertEqual(try run(#"\message{\meaning\XeTeXcharclass}"#, format: nil), ["undefined"])
    }

    func testAnExplicitZeroOverridesAndRestoresThePlainDefault() throws {
        let body = #"""
        {\XeTeXcharclass"4E00=0\relax
         \message{\the\XeTeXcharclass"4E00 /\the\XeTeXcharclass"4E01 }}
        \message{\the\XeTeXcharclass"4E00 }
        """#
        XCTAssertEqual(try run(body, format: .plain), ["0/1", "1"])
    }

    func testGlobalAssignmentsRetainBothHalvesOfTheCharacterWord() throws {
        let probe = #"""
        \def\readpair{\message{\the\XeTeXcharclass65 /\the\sfcode65 }}
        {\sfcode65=1001\relax {\sfcode65=500\relax \global\XeTeXcharclass65=11\relax }}
        \readpair
        {\XeTeXcharclass65=1\relax {\XeTeXcharclass65=12\relax \global\sfcode65=200\relax }}
        \readpair
        {\globaldefs=-1\relax \global\XeTeXcharclass65=4095\relax \readpair}\readpair
        """#
        XCTAssertEqual(try run(probe), ["11/500", "12/200", "4095/200", "12/200"])
    }

    func testClassAssignmentSupportsAliasesAndAfterAssignment() throws {
        let probe = #"""
        \let\C\XeTeXcharclass
        \def\showclass{\message{class=\the\C"20000 }}
        \afterassignment\showclass\C"20000=4096\relax
        \def\XeTeXcharclass{changed}
        \ifprimitive\C\message{wrong}\fi
        \C"20000=\numexpr\C"20000-1\relax \showclass
        \ExplSyntaxOn\message{\the\tex_XeTeXcharclass:D"20000 }\ExplSyntaxOff
        """#
        XCTAssertEqual(try run(probe), ["class=4096", "class=4095", "4095"])
    }

    func testCharacterClassOperandAndValueLimits() throws {
        for code in [-1, 0xd800, 0xdfff, 0x110000] {
            XCTAssertThrowsError(try run(#"\XeTeXcharclass\#(code)=1\relax"#))
            XCTAssertThrowsError(try run(#"\message{\the\XeTeXcharclass\#(code) }"#))
        }
        for value in [-1, 4097] {
            XCTAssertThrowsError(try run(#"\XeTeXcharclass65=\#(value)\relax"#)) { error in
                XCTAssertTrue(String(describing: error).contains("0...4096"))
            }
        }
        XCTAssertEqual(try run(#"\XeTeXcharclass"10FFFF=4096\relax \message{\the\XeTeXcharclass"10FFFF }"#),
                       ["4096"])
    }

    func testClassRangesSplitJoinAndOnlyChargeForDistinctRuns() throws {
        let full = (0..<4096).map { "\\XeTeXcharclass\($0 * 2)=7\\relax" }.joined(separator: "\n")
        XCTAssertThrowsError(try run(full + "\n" + #"\XeTeXcharclass8192=9\relax"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Too many XeTeX character class ranges"))
        }
        let edit = #"""
        \XeTeXcharclass1=7\relax \XeTeXcharclass8192=9\relax
        \XeTeXcharclass3=7\relax \XeTeXcharclass5=7\relax \XeTeXcharclass3=0\relax
        \message{\the\XeTeXcharclass2 /\the\XeTeXcharclass3 /\the\XeTeXcharclass4 /\the\XeTeXcharclass8192 }
        """#
        XCTAssertEqual(try run(full + "\n" + edit), ["7/0/7/9"])
    }

    func testContiguousCJKClassesCanCoverAnEntireBlock() throws {
        let body = #"""
        \count255="4E00\relax
        \loop\XeTeXcharclass\count255=1\relax
        \advance\count255 by 1\relax
        \ifnum\count255<"A000\relax\repeat
        \message{\the\XeTeXcharclass"4DFF /\the\XeTeXcharclass"4E00 /\the\XeTeXcharclass"9FFF /\the\XeTeXcharclass"A000 }
        """#
        XCTAssertEqual(try run(body), ["0/1/1/0"])
    }

    func testGlobalClassRecordsTheSharedPunctuationReset() throws {
        let job = EngineJob(project: .memory([:]), outputProduct: .events, xeInput: XeTeXInputSession())
        let frame = RunningPagePacking(baselineRegister: 11, replayParagraph: true,
                                       colored: false, paragraphTarget: nil)
        job.runningPagePacking = frame
        job.beginGroup(.semiSimple, semi: true)
        job.state.spaceFactorCodes[46] = 512
        try job.push(job.symbolList("46=23 ", job.point))
        try job.assignXeCharacterClass(global: true)
        XCTAssertEqual(frame.resetAssignment, "sfcode 46")
        XCTAssertEqual(job.saved.last?.spaceFactorCodes[46], 512)
    }

    func testClassRangeEditsAgreeWithAnUncompressedTable() {
        var actual = XeCharacterClasses()
        var expected = [Int](repeating: 0, count: 73)
        var seed: UInt32 = 912
        for step in 0..<4096 {
            seed = 1664525 &* seed &+ 1013904223
            let code = seed % UInt32(expected.count)
            let value = Int(seed >> 30)
            if let change = actual.edit(code, value: value) {
                XCTAssertTrue(actual.fits(change))
                actual.apply(change)
            }
            expected[Int(code)] = value
            if step % 16 == 15 {
                XCTAssertEqual(expected.indices.map { actual.value(UInt32($0), format: .latex) }, expected)
            }
        }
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
