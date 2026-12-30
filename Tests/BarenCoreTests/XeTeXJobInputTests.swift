import Foundation
import XCTest
@testable import BarenCore

final class XeTeXJobInputTests: XCTestCase {
    private let header = #"\documentclass{baren}\endlinechar=-1\relax\newlinechar=-1\relax"#
    private let trailer = #"\begin{document}X\end{document}"#
    private let letters = #"\catcode"0301=11\relax\catcode"E9=11\relax"#

    private func source(_ lines: [String]) -> Data {
        Data((([header] + lines + [trailer]).joined(separator: "\n") + "\n").utf8)
    }

    private func compile(_ data: Data, input: XeTeXInputSession? = XeTeXInputSession(),
                         files: [String: Data] = [:]) throws -> EngineResult {
        var bytes = files
        bytes["main.tex"] = data
        let project = try ProjectInputs(files: [:], byteFiles: bytes)
        let job = EngineJob(project: project, fontProfile: .computerModern, outputProduct: .events, xeInput: input)
        return try job.run("main.tex")
    }

    func testOrdinaryJobKeepsItsPrimitivesAndDiagnostics() throws {
        let query = source([#"\ifdefined\XeTeXinputencoding\message{open}\else\message{closed}\fi"#,
                            #"\ifdefined\XeTeXinputnormalization\message{levels}\else\message{none}\fi"#])
        XCTAssertEqual(try compile(query, input: nil).messages, ["closed", "none"])
        XCTAssertEqual(try compile(query).messages, ["open", "levels"])
        for name in ["XeTeXinputencoding", "XeTeXdefaultencoding"] {
            let text = source([#"\\#(name) "bytes"\relax"#])
            XCTAssertThrowsError(try compile(text, input: nil)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Unsupported control sequence \\" + name)
            }
        }
    }

    func testNextPhysicalLineChangesEncodingOnlyInTheCurrentFile() throws {
        let session = XeTeXInputSession()
        let parent = source([
            #"\XeTeXdefaultencoding "bytes"\relax\input child.tex\relax\message{parent:\the\inputlineno:é}"#,
            #"\message{after:\the\inputlineno:é}"#
        ])
        let child = #"\message{child:\the\inputlineno:é}\XeTeXinputencoding "utf8"\relax\message{same:é}"#
            + "\r\n" + #"\message{new:\the\inputlineno:é}"# + "\r\n"
        let result = try compile(parent, input: session, files: ["child.tex": Data(child.utf8)])
        XCTAssertEqual(result.inputs, ["main.tex", "child.tex"])
        XCTAssertEqual(result.messages, ["child:1:Ã©", "same:Ã©", "new:2:é", "parent:2:é", "after:3:é"])
        XCTAssertEqual(session.lines, 6)
        XCTAssertEqual(session.defaultEncoding, .bytes)
    }

    func testEndInputFinishesTheLineWithoutDecodingTheNextOne() throws {
        let session = XeTeXInputSession()
        var child = Data(#"\message{child}\endinput\message{finish}"#.utf8)
        child.append(contentsOf: [10, 0xff, 10])
        let result = try compile(source([#"\input child.tex\relax\message{back:\the\inputlineno}"#]),
                                 input: session, files: ["child.tex": child])
        XCTAssertEqual(result.messages, ["child", "finish", "back:2"])
        XCTAssertEqual(session.lines, 4)
        XCTAssertTrue(session.warnings.isEmpty)
        XCTAssertEqual(session.replacements, 0)
    }

    func testWarningsUseByteOffsetsInTheFileThatWasRead() throws {
        let session = XeTeXInputSession()
        var child = Data(#"\message{"#.utf8)
        child.append(contentsOf: [0xff, 0xfe, 125, 10])
        let result = try compile(source([#"\input child.tex\relax"#]), input: session, files: ["child.tex": child])
        XCTAssertEqual(result.messages, ["\u{FFFD}\u{FFFD}"])
        XCTAssertEqual(session.replacements, 2)
        XCTAssertEqual(session.warnings, [.init(file: "child.tex", line: 1, firstByte: 9, count: 2)])
    }

    func testFileSignatureSetsByteOrderBeforeReadingTheFirstLine() throws {
        let text = [header, #"\message{L\the\inputlineno:漢😀}"#, trailer].joined(separator: "\n") + "\n"
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            var bytes = Data(encoding == .utf16LittleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF])
            bytes.append(try XCTUnwrap(text.data(using: encoding)))
            XCTAssertEqual(try compile(bytes).messages, ["L2:漢😀"])
        }
    }

    func testGroupedNormalizationActsAtLineBoundaries() throws {
        let mark = "\u{301}"
        let result = try compile(source([
            #"\begingroup\XeTeXinputnormalization=1\relax\message{a:e\#(mark)}"#,
            #"\message{b:e\#(mark)}\XeTeXinputnormalization=2\relax"#,
            #"\message{c:é}\endgroup"#,
            #"\message{d:é:e\#(mark)}"#
        ]))
        let expected = ["a:e" + mark, "b:é", "c:e" + mark, "d:é:e" + mark]
        XCTAssertEqual(result.messages.map { Array($0.utf8) }, expected.map { Array($0.utf8) })
    }

    func testDistinctUnicodeNamesSurviveCommandAndFontCreation() throws {
        let split = "e\u{301}"
        let result = try compile(source([letters,
            #"\newcommand{\é}[1][1]{\message{a#1}}\newcommand{\\#(split)}[1][2]{\message{b#1}}"#,
            #"\é\\#(split)"#,
            #"\font\é=cmr10\relax\font\\#(split)=cmr7\relax"#,
            #"\message{\fontname\é|\fontname\\#(split)}"#
        ]))
        XCTAssertEqual(result.messages, ["a1", "b2", "cmr10|cmr7"])
    }

    func testAResetChainCanContainBothUnicodeSpellings() throws {
        let split = "e\u{301}"
        let show = #"\message{\arabic{é}|\arabic{\#(split)}}"#
        let result = try compile(source([letters,
            #"\newcounter{Top}\newcounter{é}[Top]\newcounter{\#(split)}[é]"#,
            #"\setcounter{é}{11}\setcounter{\#(split)}{27}"#,
            show, #"\stepcounter{Top}"#, show
        ]))
        XCTAssertEqual(result.messages, ["11|27", "0|0"])
        XCTAssertThrowsError(try compile(source([#"\makeatletter\newcounter{A}\newcounter{B}[A]\@addtoreset{A}{B}"#]))) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Cycle in counter reset lists")
        }
    }

    func testEnvironmentHooksKeepEachSpellingAndItsNextUseSeparate() throws {
        let split = "e\u{301}"
        let document = [
            header, letters,
            #"\newenvironment{é}{\message{one}}{}"#,
            #"\newenvironment{\#(split)}{\message{two}}{}"#,
            #"\AddToHookNext{env/é/before}{\message{next one}}"#,
            #"\AddToHook{env/é/end}{\message{end one}}"#,
            #"\AddToHook{env/\#(split)/end}{\message{end two}}"#,
            #"\AddToHook{env/é/after}{\message{after one}}"#,
            #"\RemoveFromHook{env/\#(split)/after}[*]"#,
            #"\begin{document}\begin{\#(split)}X\end{\#(split)}\begin{é}Y\end{é}\end{document}"#
        ].joined(separator: "\n")
        let expected = ["LaTeX hooks Warning: Cannot remove label '*' from hook 'env/" + split + "/after'",
                        "two", "end two", "next one", "one", "end one", "after one"]
        XCTAssertEqual(try compile(Data(document.utf8)).messages.map { Array($0.utf8) },
                       expected.map { Array($0.utf8) })
    }

    func testLocalHookOrderingRulesDoNotCrossSpellings() throws {
        let split = "e\u{301}"
        let result = try compile(source([letters,
            #"\NewHook{é}\NewHook{\#(split)}"#,
            #"\AddToHook{é}[a]{\message{1a}}\AddToHook{é}[b]{\message{1b}}"#,
            #"\AddToHook{\#(split)}[a]{\message{2a}}\AddToHook{\#(split)}[b]{\message{2b}}"#,
            #"\DeclareHookRule{é}{b}{before}{a}"#,
            #"\UseHook{é}\UseHook{\#(split)}\UseHook{é}"#
        ]))
        XCTAssertEqual(result.messages, ["1b", "1a", "2a", "2b", "1b", "1a"])
    }

    func testContributorLabelsKeepTheirOwnRulesAndLifetimes() throws {
        let split = "e\u{301}"
        let result = try compile(source([letters,
            #"\NewHook{X}\AddToHook{X}[é]{\message{a}}\AddToHook{X}[q]{\message{q}}"#,
            #"\AddToHook{X}[\#(split)]{\message{b}}\UseHook{X}"#,
            #"\DeclareHookRule{X}{\#(split)}{before}{é}\UseHook{X}"#,
            #"\DeclareHookRule{X}{é}{voids}{\#(split)}\UseHook{X}"#,
            #"\RemoveFromHook{X}[é]\UseHook{X}"#
        ]))
        XCTAssertEqual(result.messages, ["a", "q", "b", "q", "b", "a", "a", "q", "q", "b"])
    }

    func testRuleForAbsentLabelDoesNotMoveACanonicallyEquivalentLabel() throws {
        let split = "e\u{301}"
        let result = try compile(source([letters,
            #"\NewHook{X}\AddToHook{X}[q]{\message{q}}\AddToHook{X}[\#(split)]{\message{b}}"#,
            #"\DeclareHookRule{X}{é}{before}{q}\UseHook{X}"#
        ]))
        XCTAssertEqual(result.messages, ["q", "b"])
    }

    func testClosedExpansionInheritsNameLookupWithoutBorrowingTheFileCursor() throws {
        let session = XeTeXInputSession()
        let project = try ProjectInputs(files: ["child.tex": "abc"])
        let parent = EngineJob(project: project, xeInput: session)
        let child = EngineJob(project: project)
        let split = "e\u{301}"
        XCTAssertEqual(child.generatedControl("é"), child.generatedControl(split))
        parent.state.escapeCharacter = 945
        parent.state.newLineCharacter = 945
        parent.state.xeInputNormalization = 2
        parent.setTokenMacro("é", [])
        child.inheritTeXState(from: parent)
        XCTAssertTrue(child.usesXeTokens)
        XCTAssertTrue(child.isDefined(.control("XeTeXinputnormalization")))
        XCTAssertEqual(child.state.xeInputNormalization, 2)
        XCTAssertEqual(child.transcriptLine("xαy"), "x\ny")
        XCTAssertTrue(child.isDefined(child.generatedControl("é")))
        XCTAssertFalse(child.isDefined(child.generatedControl(split)))
        XCTAssertEqual(child.controlEscape, "α")
        XCTAssertNil(child.xeInput)
        XCTAssertThrowsError(try child.readFile("absent.tex", conditional: true)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Cannot read input: absent.tex")
        }
        XCTAssertThrowsError(try child.readFile("child.tex")) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "XeTeX file input requires the owning job")
        }
        XCTAssertEqual(session.lines, 0)
    }

    func testWildcardRemovalClearsAllContributionsAndTheNextUse() throws {
        let text = source([letters,
            #"\NewHook{X}\AddToHook{X}[é]{\message{old}}\AddToHookNext{X}{\message{once}}"#,
            #"\RemoveFromHook{X}[*]\AddToHook{X}[a]{\message{new}}\UseHook{X}"#
        ])
        XCTAssertEqual(try compile(text).messages, ["new"])
    }

    func testContentsReplayReadsTheChapterAuxiliaryWithTheSameInputBudget() throws {
        let main = #"\documentclass{baren}\begin{document}\makeatletter\@starttoc{toc}\makeatother A\include{chap}Y\end{document}"# + "\n"
        let chapter = #"\message{chap}B\addtocontents{toc}{é}"# + "\n"
        let project = try ProjectInputs(files: ["main.tex": main, "chap.tex": chapter])
        let session = XeTeXInputSession()
        let job = EngineJob(project: project, fontProfile: .computerModern, outputProduct: .events, xeInput: session)
        XCTAssertEqual(try job.run("main.tex").messages, ["chap"])
        XCTAssertEqual(job.io.files["main.toc"], "é\n")
        let mainAux = try XCTUnwrap(job.io.files["main.aux"])
        let chapterAux = try XCTUnwrap(job.io.files["chap.aux"])
        let decoded = main.utf8.count + chapter.utf8.count + mainAux.utf8.count + chapterAux.utf8.count
        XCTAssertEqual(session.decodedBytes, decoded)
        XCTAssertGreaterThanOrEqual(job.inputBudget.bytesRead, decoded)
        XCTAssertThrowsError(try compile(Data(main.utf8), input: XeTeXInputSession(decodedLimit: decoded - 1),
                                         files: ["chap.tex": Data(chapter.utf8)])) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.point.file, "chap.aux")
        }
    }

    func testAuxiliaryReplayOpensAnIndependentStreamWithTheJobEncoding() throws {
        let main = #"""
        \documentclass{baren}\begin{document}\makeatletter\@starttoc{toc}
        \XeTeXdefaultencoding "bytes"\relax
        \immediate\write\@auxout{\string\openin5=absent.tex\string\relax\string\ifeof5\string\message{closed}\string\fi}
        \immediate\write\@auxout{\string\openin5=child.tex\string\relax\string\read5 to\string\sample\string\message{\string\sample}}
        \makeatother Y\end{document}
        """#
        for (data, expected) in [(Data("é\n".utf8), "Ã© "), (Data([0xe9, 10]), "é ")] {
            let project = try ProjectInputs(files: ["main.tex": main], byteFiles: ["child.tex": data])
            let job = EngineJob(project: project, outputProduct: .events, xeInput: XeTeXInputSession())
            job.io.capture = PortableInputCapture()
            let result = try job.run("main.tex")
            XCTAssertEqual(result.messages, ["closed", expected])
            XCTAssertEqual(result.inputs, ["main.tex", "child.tex"])
            let packet = try XCTUnwrap(job.io.capture?.project(entry: "main.tex"))
            // A lossless UTF-8 file travels as text, other input as bytes.
            let child = packet.byteFiles?["child.tex"] ?? packet.files["child.tex"].map { Data($0.utf8) }
            XCTAssertEqual(child, data)
            XCTAssertEqual(packet.files.count + (packet.byteFiles?.count ?? 0), 2)
            let saved = try ProjectInputs(files: packet.files, byteFiles: packet.byteFiles ?? [:])
            let replay = EngineJob(project: saved, outputProduct: .events, xeInput: XeTeXInputSession())
            XCTAssertEqual(try replay.run(packet.entry).messages, result.messages)
        }
    }

    func testReplayContinuesAnAlreadyOpenStreamAndPublishesItsNewPosition() throws {
        let main = #"""
        \documentclass{baren}\begin{document}\makeatletter\@starttoc{toc}
        \openin5=child.tex\relax\read5 to\foo\message{\foo}
        \immediate\write\@auxout{\unexpanded{\ifeof5\message{closed}\else\read5 to\bar\message{\bar}\fi}}
        \makeatother Y\end{document}
        """#
        let project = try ProjectInputs(files: ["main.tex": main, "child.tex": "first\nsecond\nthird\n"])
        let job = EngineJob(project: project, outputProduct: .events, xeInput: XeTeXInputSession())
        let result = try job.run("main.tex")
        XCTAssertEqual(result.messages, ["first ", "second "])
        XCTAssertEqual(result.inputs, ["main.tex", "child.tex"])
        XCTAssertEqual(job.io.readers[5]?.xeFile?.input.nextLineNumber, 3)
    }

    func testLaterVirtualWriteDoesNotHideAnExternalReadDuringReplay() throws {
        let main = #"""
        \documentclass{baren}\begin{document}\makeatletter\@starttoc{toc}
        \immediate\write\@auxout{\unexpanded{\openin5=child.tex\relax\read5 to\foo\closein5\relax\message{\foo}}}
        \immediate\write\@auxout{\unexpanded{\immediate\openout3=child.tex\relax\immediate\write3{new}\immediate\closeout3\relax}}
        \makeatother Y\end{document}
        """#
        let result = try compile(Data(main.utf8), files: ["child.tex": Data("old\n".utf8)])
        XCTAssertEqual(result.messages, ["old "])
        XCTAssertEqual(result.inputs, ["main.tex", "child.tex"])
    }

    func testFailedReplayDoesNotPublishItsCursorOrNewInputs() throws {
        let project = try ProjectInputs(files: ["one.tex": "a\nb\n", "two.tex": "other\n"])
        let session = XeTeXInputSession()
        let job = EngineJob(project: project, xeInput: session)
        job.io.entry = "main.tex"
        job.io.capture = PortableInputCapture()
        job.refs.initialLists["main.toc"] = ""
        job.io.files["main.aux"] = #"\read5 to\foo\openin6=two.tex\relax\undefinedcommand"#
        let file = try XCTUnwrap(job.virtualSource("one.tex"))
        let cursor = try job.openXeSource(file, in: session, asStream: true)
        job.io.readers[5] = .init(path: file.path, lines: [], lineOctets: [:], pngEnvelope: false, xeFile: cursor)
        XCTAssertThrowsError(try job.finishContents()) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Unsupported control sequence \\undefinedcommand")
        }
        XCTAssertEqual(job.io.readers[5]?.xeFile?.input.nextLineNumber, 1)
        XCTAssertNil(job.io.readers[6])
        XCTAssertNil(job.io.capture?.files["two.tex"])
    }

    func testLimitFailureDoesNotCommitTheRejectedLine() throws {
        let text = source([#"\message{first}"#, #"\message{later}"#])
        let budget = header.utf8.count + 1
        let session = XeTeXInputSession(decodedLimit: budget)
        XCTAssertThrowsError(try compile(text, input: session)) { error in
            let diagnostic = error as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.point.line, 2)
            XCTAssertEqual(diagnostic?.reason, "XeTeX decoded input exceeds job budget")
        }
        XCTAssertEqual(session.lines, 1)
        XCTAssertEqual(session.decodedBytes, budget)
    }

    func testEmptyFileUsesOneSyntheticLineWithoutChargingForIt() throws {
        for empty in [Data(), Data([0xef, 0xbb, 0xbf]), Data([0xfe, 0xff])] {
            let session = XeTeXInputSession()
            let body = source([
                #"\begingroup\def\par{\message{par:\the\inputlineno}}\endlinechar=13\relax"# +
                #"\everyeof{\message{eof:\the\inputlineno}}\input child.tex\relax\endgroup"#
            ])
            let result = try compile(body, input: session, files: ["child.tex": empty])
            XCTAssertEqual(result.messages, ["par:1", "eof:2"])
            XCTAssertEqual(session.lines, 3)
            XCTAssertEqual(session.decodedBytes, body.count)
        }
    }

    func testFirstRefillMayBelongToTheFileOpenedOnTheSameLine() throws {
        let session = XeTeXInputSession()
        let main = source([#"\everyeof{\message{eof:\the\inputlineno}}\input child.tex\relax\everyeof{}"#])
        let child = [#"\message{head}"#, #"\endinput\input grand.tex\relax\message{tail}"#,
                     #"\message{last:\the\inputlineno}"#].joined(separator: "\n")
        var grand = Data(#"\message{first:\the\inputlineno}"#.utf8)
        grand.append(contentsOf: [10, 0xff, 10])
        let result = try compile(main, input: session, files: [
            "child.tex": Data(child.utf8), "grand.tex": grand
        ])
        XCTAssertEqual(result.messages, ["head", "first:1", "tail", "last:3", "eof:4"])
        XCTAssertEqual(session.lines, 7)
        XCTAssertTrue(session.warnings.isEmpty)
    }

    func testGlobalNormalizationSurvivesBothGroups() throws {
        let show = #"\message{\the\XeTeXinputnormalization:é}"#
        let result = try compile(source([
            #"\begingroup\XeTeXinputnormalization=1\relax\begingroup"#,
            #"\global\XeTeXinputnormalization=2\relax\endgroup"#,
            show + #"\endgroup"#, show
        ]))
        XCTAssertEqual(result.messages.map { Array($0.utf8) }, Array(repeating: Array("2:e\u{301}".utf8), count: 2))
    }

    func testInvalidEncodingDoesNotConsumeAnotherLine() throws {
        for encoding in ["auto", "invalid-encoding"] {
            let session = XeTeXInputSession()
            let data = source([#"\XeTeXinputencoding "\#(encoding)"\relax"#, #"\message{later}"#])
            XCTAssertThrowsError(try compile(data, input: session)) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.point.line, 2)
                XCTAssertTrue(diagnostic?.reason.hasPrefix("Invalid XeTeX input encoding: " + encoding) == true)
            }
            XCTAssertEqual(session.lines, 2)
            XCTAssertNil(session.defaultEncoding)
        }
    }

    func testEscapeCharacterAboveTheByteRange() throws {
        let result = try compile(source([
            letters,
            #"\escapechar=945\relax\message{\string\é|\string\alpha}"#,
            #"\escapechar=-1\relax\message{\string\é|\string\alpha}"#
        ]))
        XCTAssertEqual(result.messages, ["αé|αalpha", "é|alpha"])
    }

    func testEncodingAtEOFStillRefersToTheChildFile() throws {
        let session = XeTeXInputSession()
        let main = source([
            #"\everyeof{\XeTeXinputencoding "bytes"\relax\message{at eof}}\input child.tex\relax\everyeof{}"#,
            #"\message{back:é}"#
        ])
        let child = Data("\\message{child}\n".utf8)
        let result = try compile(main, input: session, files: ["child.tex": child])
        XCTAssertEqual(result.messages, ["child", "at eof", "back:é"])
        XCTAssertEqual(session.lines, 5)
    }

    func testTranscriptNewlinesAndInputEndlinesHaveDifferentRanges() throws {
        let result = try compile(source([
            #"\newlinechar="3B1\relax\message{aαb}"#,
            #"\newlinechar="1F600\relax\message{c😀d}"#,
            #"\newlinechar=-1\relax\endlinechar="3B1\relax"#,
            #"\message{e"#, #"f}\endlinechar=-1\relax"#
        ]))
        XCTAssertEqual(result.messages, ["a\nb", "c\nd", "ef"])
    }

    func testPseudoFilePreservesDistinctNamesAndReadsSuperscriptsByLine() throws {
        let split = "e\u{301}"
        let session = XeTeXInputSession()
        let result = try compile(source([
            letters + "\\def\\é{one}\\def\\\(split){two}",
            #"\newlinechar=33\relax\catcode94=12\relax"#,
            #"\scantokens{\catcode94=7\relax!\message{\é:\\#(split):^^^^03b1:\the\inputlineno}}"#
        ]), input: session)
        XCTAssertEqual(result.messages, ["one:two:α:2"])
        // Pseudo-files consume the ordinary job budget, not another physical decoding pass.
        XCTAssertEqual(session.lines, 5)
    }

    func testPseudoFileSplitsOnOneUTF16UnitAndDoesNotNormalizeAgain() throws {
        let result = try compile(source([
            #"\newlinechar="3B1\relax\scantokens{\def\a{AαB}}"#,
            #"\newlinechar="E9\relax\scantokens{\def\b{AéB}}"#,
            #"\newlinechar="1F600\relax\scantokens{\def\c{A😀B}}"#,
            #"\newlinechar=-1\relax\XeTeXinputnormalization=1\relax\scantokens{\message{\a|\b|\c|e\#("\u{301}")}}"#
        ]))
        XCTAssertEqual(result.messages.map { Array($0.utf8) }, [Array("AB|AB|A😀B|e\u{301}".utf8)])
    }

    func testPseudoFileStopsAnEscapeBeforeTheNextLine() throws {
        let result = try compile(source([
            #"\newlinechar=33\relax\catcode94=12\relax"#,
            #"\scantokens{\catcode94=7\relax!\def\XXX{a^^4!1}}\message{\XXX}"#
        ]))
        XCTAssertEqual(result.messages, ["at1"])
    }

    func testPseudoFileRefusesToSplitASurrogatePair() throws {
        for code in [0xD83D, 0xDE00] {
            let setting = "\\newlinechar=\(code)\\relax"
            let bad = source([setting + #"\scantokens{\message{a😀b}}"#])
            XCTAssertThrowsError(try compile(bad)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                               "XeTeX newline character would split a surrogate pair")
            }
            let good = source([setting + #"\scantokens{\message{a漢b}}"#])
            XCTAssertEqual(try compile(good).messages, ["a漢b"])
        }
    }

    func testGeneratedFileIsReadWithItsOwnDecoder() throws {
        let text = [
            #"\documentclass{baren}"#,
            #"\begin{filecontents*}{child.tex}"#,
            #"\message{漢😀}"#,
            #"\end{filecontents*}"#,
            #"\begin{document}A\input{child.tex}\end{document}"#
        ].joined(separator: "\n") + "\n"
        let session = XeTeXInputSession()
        XCTAssertEqual(try compile(Data(text.utf8), input: session).messages.last, "漢😀")
        XCTAssertEqual(session.lines, 6)
    }

    func testInputRecursionStopsAtTheSecondFile() throws {
        let session = XeTeXInputSession()
        let main = source([#"\input child.tex\relax"#])
        let child = Data(#"\input main.tex\relax"#.utf8)
        XCTAssertThrowsError(try compile(main, input: session, files: ["child.tex": child])) { error in
            let diagnostic = error as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.point.file, "child.tex")
            XCTAssertEqual(diagnostic?.point.line, 1)
            XCTAssertEqual(diagnostic?.reason, "Recursive input: main.tex")
        }
        XCTAssertEqual(session.lines, 3)
    }
}
