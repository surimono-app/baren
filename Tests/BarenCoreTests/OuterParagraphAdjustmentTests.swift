import Foundation
import XCTest
@testable import BarenCore

final class OuterParagraphAdjustmentTests: XCTestCase {
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\pagestyle{empty}
    """#
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/outer-paragraph-adjustments")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compile(_ name: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex": source(name), "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
    }

    private func texts(_ document: PageDocument) -> [String] {
        document.pages.map { $0.runs.map(\.text).joined() }
    }

    private func outputPenalties(_ document: PageDocument) -> [Int] {
        document.messages.compactMap { message in
            guard message.hasPrefix("BAREN-OUTER-ADJ:output=") else { return nil }
            return Int(message.dropFirst("BAREN-OUTER-ADJ:output=".count).split(separator: ";")[0])
        }
    }

    func testForcedAdjustmentWaitsForItsEntireContainingLine() throws {
        let document = try compile("forced-first-line")
        XCTAssertEqual(texts(document), ["Alphabeta", "Followingline"])
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
        XCTAssertEqual(document.pages.map { $0.runs.first?.ySP }, [
            PageCoordinateOrigin.physicalOneInchSP + 10 * 65536,
            PageCoordinateOrigin.physicalOneInchSP + 10 * 65536
        ])
    }

    func testEmptyAdjustmentContributesNoPaintAndNoExtraPage() throws {
        let document = try compile("empty")
        XCTAssertEqual(texts(document), ["AB"])
        XCTAssertEqual(outputPenalties(document), [-10000])
    }

    func testSeveralPenaltiesInOneAdjustmentDoNotCreateBlankPages() throws {
        let document = try compile("multiple-penalties")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
    }

    func testSeveralAdjustmentsKeepTheirEncounterOrderWithinOneLine() throws {
        let document = try compile("multiple-adjustments")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(outputPenalties(document), [-10001, -10000])
    }

    func testEachFollowingLineCanSupplyAnotherForcedAdjustment() throws {
        let document = try compile("successive-lines")
        XCTAssertEqual(texts(document), ["A", "B", "C"])
        XCTAssertEqual(outputPenalties(document), [-10001, -10002, -10000])
    }

    private func migratedMarks(_ body: String) throws -> PageDocument {
        let input = #"""
        \documentclass{probe}\makeatletter\pagestyle{empty}%
        \newtoks\SavedOutput\SavedOutput=\output
        \output{\typeout{PFX:o:\number\outputpenalty:\topmark/\firstmark/\botmark}%
          \typeout{PFX:m:\topmarks1/\firstmarks1/\botmarks1}\shipout\box255}%
        \begin{document}\noindent A\#(body)B\\C\par
        \newpage\output\SavedOutput\end{document}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                                 fontProfile: .computerModern)
    }

    func testProtectionBoxesKeepOutputMessagesOnDistinctPages() throws {
        // A protected mark is sent through a page, including when there
        // is no visible text there. Removing either spacer loses a turn.
        let packet = #"""
        \setbox0\vbox to1986sp{\vfil}%
        \nointerlineskip\copy0\penalty-10005
        \nointerlineskip\copy0\mark{M}\penalty-10007
        \setbox2\hbox{}\dp2=2pt\ht2=-2pt\nointerlineskip\box2\penalty-10019
        """#
        for body in [packet, #"\setbox4\vbox{\#(packet)}\unvbox4"#] {
            let doc = try migratedMarks(#"\vadjust{\#(body)}"#)
            XCTAssertEqual(texts(doc), ["AB", "", "", "C"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:o:") }, [
                "PFX:o:-10005://", "PFX:o:-10007:/M/M", "PFX:o:-10019:M/M/M", "PFX:o:-10000:M/M/M"
            ])
        }
    }

    func testApparentSpacerCannotDropInkOrDeferredOperations() throws {
        for child in [
            #"\hbox to0pt{X\hss}"#,
            #"\hbox{\write16{must-not-ship}}"#,
            #"\vbox{\hbox to0pt{X\hss}}"#,
            #"\vbox{\write16{must-not-ship}}"#,
            #"\setbox0\hbox{X}\wd0=0pt\copy0"#,
            #"\vbox{\mark{nested}}"#
        ] {
            XCTAssertThrowsError(try migratedMarks(#"\vadjust{\#(child)}"#), child) { error in
                XCTAssertTrue(String(describing: error).contains("outer adjustment spacers") ||
                    String(describing: error).contains("Outer paragraph vertical adjustments"), "\(child): \(error)")
            }
        }
    }

    func testMigratedNodeTypeAndParagraphDepthUnderStandardOutput() throws {
        for (nodes, kind) in [
            (#"\mark{M}"#, 5),
            (#"\mark{M}\vbox to1986sp{\vfil}"#, 2),
            (#"\vbox to1986sp{\vfil}\mark{M}"#, 5),
            (#"\setbox0\hbox{}\dp0=2pt\ht0=-2pt\nointerlineskip\box0"#, 1),
            (#"\mark{M}\penalty713"#, 13)
        ] {
            let input = #"""
            \documentclass{probe}\begin{document}%
            \noindent Ag\vadjust{\#(nodes)}\par
            \edef\last{\number\lastnodetype/\number\prevdepth}%
            \typeout{PFX:t:\last}\noindent B\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                                        fontProfile: .computerModern)
            XCTAssertEqual(texts(doc), ["AgB"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:t:\(kind)/127431"], nodes)
        }
    }

    func testOutputPackingDoesNotReplaceTheRemainingLinesOrTheirMigrations() throws {
        // latex, pdflatex (DVI), platex and uplatex agreed on the marks and
        // baselines. The output routine makes its own paragraph at each cut.
        func run(_ paragraph: String) throws -> PageDocument {
            let source = #"""
            \documentclass{probe}\makeatletter\pagestyle{empty}%
            \newtoks\SavedOutput\SavedOutput=\output
            \output{\setbox4=\vbox{\hsize=45pt\noindent Inner box\par}%
              \typeout{PFX:o:\number\outputpenalty:\topmark/\firstmark/\botmark}\shipout\box255}%
            \begin{document}\noindent \#(paragraph)\par
            \noindent Z\par\newpage\output\SavedOutput\end{document}
            """#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                     fontProfile: .computerModern, engineProfile: .dvi)
        }

        let prefix = #"A\mark{P}\vadjust{\mark{M}\penalty-10005\mark{N}}\mark{Q}B"#
        let split = try run(prefix + #"\\[3pt]D\vadjust{\mark{W}\vskip2pt}\mark{E}g\\F"#)
        XCTAssertEqual(texts(split), ["AB", "DgFZ"])
        XCTAssertEqual(split.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:o:-10005:/P/M", "PFX:o:-10000:M/N/E"
        ])
        XCTAssertEqual(split.pages.last?.runs.map(\.ySP), [5_391_647, 5_391_647, 6_309_151, 7_095_583])

        let again = try run(prefix + #"\\D\vadjust{\mark{W}\penalty-10007\mark{S}}\mark{E}g\\F"#)
        XCTAssertEqual(texts(again), ["AB", "Dg", "FZ"])
        XCTAssertEqual(again.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:o:-10005:/P/M", "PFX:o:-10007:M/N/W", "PFX:o:-10000:W/S/E"
        ])

        let spacer = #"\setbox0\hbox{}\dp0=2pt\ht0=-2pt\nointerlineskip\box0\mark{P}"#
        let depth = try run(#"Ag\vadjust{"# + spacer + #"\vskip3.25pt}\mark{M}\\Dg\vadjust{\vskip1.125pt}\mark{Q}\\F"#)
        XCTAssertEqual(texts(depth), ["AgDgFZ"])
        XCTAssertEqual(depth.pages.first?.runs.map(\.ySP), [
            5_391_647, 5_391_647, 6_391_071, 6_391_071, 7_251_231, 8_037_663
        ])
    }

    func testAdjustmentMarksStraddleTheMigratedOutputPenalty() throws {
        // article on latex and pdflatex. Output sees only the marks
        // preceding the chosen penalty. The rest belong to the next page.
        let doc = try migratedMarks(
            #"\mark{P}\marks1{V}\vadjust{\marks1{X}\mark{M}\penalty-10005 \mark{N}\marks1{Y}}\marks1{W}\mark{Q}"#)
        XCTAssertEqual(texts(doc), ["AB", "C"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:o:-10005:/P/M", "PFX:m:/V/X", "PFX:o:-10000:M/N/Q", "PFX:m:X/Y/W"
        ])
    }

    func testAdjustmentMarksRetainExpandedTokensAndEmptyFirstMark() throws {
        for (body, expected) in [
            (#"\def\inner{inside}\mark{\inner}\def\inner{other}"#, "PFX:o:-10000:/inside/inside"),
            (#"\mark{}\mark{N}"#, "PFX:o:-10000://N"),
            (#"\mark{M}\vskip3pt\mark{N}"#, "PFX:o:-10000:/M/N")
        ] {
            let doc = try migratedMarks(#"\vadjust{"# + body + "}")
            XCTAssertEqual(texts(doc), ["ABC"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [expected, "PFX:m://"], body)
        }
    }

    func testMigratingMarksKeepTheirOrderOnEitherSideOfTheBreak() throws {
        let document = try compile("mark-order")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-OUTER-ADJ:output=") }, [
            "BAREN-OUTER-ADJ:output=-10005;first=before;bottom=before",
            "BAREN-OUTER-ADJ:output=-10000;first=after;bottom=after"
        ])
    }

    func testDeferredWritesRemainInsideTheirLineAndRunOnceAtShipout() throws {
        let document = try compile("line-write")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-OUTER-ADJ:") }, [
            "BAREN-OUTER-ADJ:output=-10005;first=;bottom=",
            "BAREN-OUTER-ADJ:line-write",
            "BAREN-OUTER-ADJ:output=-10000;first=;bottom=",
            "BAREN-OUTER-ADJ:following-write"
        ])
    }

    func testCopiedOutputDoesNotReplayTheAdjustmentAndOwnsEachWriteCopy() throws {
        let input = try source("line-write").replacingOccurrences(of: #"\shipout\box255"#,
            with: #"\shipout\copy255\shipout\box255"#)
        let document = try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern).document
        XCTAssertEqual(texts(document), ["AB", "AB", "C", "C"])
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
        XCTAssertEqual(document.messages.filter { $0 == "BAREN-OUTER-ADJ:line-write" }.count, 2)
        XCTAssertEqual(document.messages.filter { $0 == "BAREN-OUTER-ADJ:following-write" }.count, 2)
    }

    func testDiscardedAdjustedPageDoesNotReviveItsWritesOrConsumeTheFollowingLine() throws {
        let input = try source("line-write").replacingOccurrences(of: #"\shipout\box255"#,
            with: #"\setbox0\box255\global\output\SavedOutput"#)
        let document = try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern).document
        XCTAssertEqual(texts(document), ["C"])
        XCTAssertEqual(outputPenalties(document), [-10005])
        XCTAssertFalse(document.messages.contains("BAREN-OUTER-ADJ:line-write"))
        XCTAssertEqual(document.messages.filter { $0 == "BAREN-OUTER-ADJ:following-write" }.count, 1)
    }

    func testAdjustmentScopeClosesBeforeAftergroupAndPhysicalOutput() throws {
        let document = try compile("group-scope")
        XCTAssertEqual(texts(document), ["AB", "C"])
        XCTAssertEqual(Array(document.messages.filter { $0.hasPrefix("BAREN-OUTER-ADJ:") }.prefix(2)), [
            "BAREN-OUTER-ADJ:inside=inside", "BAREN-OUTER-ADJ:after=outside"
        ])
    }

    func testLeadingAndOtherwiseEmptyMarkersStillBelongToALine() throws {
        XCTAssertEqual(texts(try compile("leading-adjustment")), ["AB", "C"])
        let only = try compile("only-adjustment")
        XCTAssertEqual(texts(only), ["", "C"])
        XCTAssertEqual(outputPenalties(only), [-10005, -10000])
    }

    func testMarkerAfterAnUnbrokenFirstWordKeepsTheFollowingLine() throws {
        let document = try compile("hyphenation")
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertTrue(texts(document)[0].replacingOccurrences(of: "-", with: "").contains("hyphenation"))
        XCTAssertFalse(texts(document)[0].contains("next"))
        XCTAssertEqual(texts(document)[1], "nextword")
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
    }

    func testMarkerFollowsTheFinalPieceOfAnActuallyHyphenatedWord() throws {
        let document = try compile("hyphenation-tail")
        XCTAssertEqual(document.pages.count, 2)
        let runs = try XCTUnwrap(document.pages.first).runs
        let start = try XCTUnwrap(runs.first { $0.text == "h" })
        let tail = try XCTUnwrap(runs.first { $0.text == "a" })
        XCTAssertGreaterThan(tail.ySP, start.ySP)
        XCTAssertEqual(texts(document)[0].replacingOccurrences(of: "-", with: ""), "Xhyphenationnext")
        XCTAssertEqual(texts(document)[1], "word")
        XCTAssertEqual(outputPenalties(document), [-10005, -10000])
    }

    func testStandardOutputUsesTheContainingLineBoundaryForAnOrdinaryForcedBreak() throws {
        let document = try compile("standard-output")
        XCTAssertEqual(texts(document), ["AB", "C"])
        for page in document.pages {
            XCTAssertEqual(page.runs.first?.xSP, PageCoordinateOrigin.physicalOneInchSP + 62 * 65536)
        }
    }

    func testStandardSpecialOutputIsDiagnosedInsteadOfBecomingAnOrdinaryBreak() throws {
        XCTAssertThrowsError(try compile("negative/standard-specialoutput")) { error in
            XCTAssertTrue(String(describing: error).contains(
                "LaTeX special output penalties in an outer paragraph vertical adjustment are unsupported"),
                String(describing: error))
        }
    }

    func testSpecialOutputGuardUsesTheRoutineRestoredByAnEarlierAdjustedLine() throws {
        XCTAssertThrowsError(try compile("negative/standard-after-custom")) { error in
            XCTAssertTrue(String(describing: error).contains(
                "LaTeX special output penalties in an outer paragraph vertical adjustment are unsupported"),
                String(describing: error))
        }
    }

    func testForbiddenPenaltyDoesNotForceAnOutputCycle() throws {
        let document = try compile("no-break")
        XCTAssertEqual(texts(document), ["ABC"])
        XCTAssertEqual(outputPenalties(document), [-10000])
    }

    func testNaturalBreakCarriesMarksAndPenaltiesFromAnEarlierSelectedCut() throws {
        let document = try compile("natural-carry-marks")
        let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        let reference = try XCTUnwrap(cases["natural-carry-marks.tex"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-OUTER-ADJ:") },
                       try XCTUnwrap(reference["trace"] as? [String]))
        let referenceDocument = try XCTUnwrap(reference["referenceDocument"] as? [String: Any])
        XCTAssertEqual(document.pages.count, try XCTUnwrap(referenceDocument["pages"] as? [Any]).count)
        XCTAssertEqual(texts(document).joined(), "AgBgCgDg")
    }

    func testAdjustmentEventKeepsItsCompactFormAndTheOrderOfMixedLists() throws {
        let input = #"""
        \documentclass{probe}\begin{document}
        \noindent A\vadjust{}\vadjust{\penalty11\penalty22}B%
        \vadjust{\penalty33\penalty44\vskip2pt\mark{m}\penalty55}C\par
        \end{document}
        """#
        let files = ["main.tex": input, "probe.cls": initial]
        let result = try EngineJob(project: ProjectInputs(files: files), fontProfile: .computerModern).run("main.tex")
        let adjustments = result.events.filter {
            switch $0 {
            case .outerParagraphAdjustment, .outerParagraphMaterial: return true
            default: return false
            }
        }
        guard adjustments.count == 3,
              case .outerParagraphAdjustment(let emptyID, let empty, _) = adjustments[0],
              case .outerParagraphAdjustment(let plainID, let plain, _) = adjustments[1],
              case .outerParagraphMaterial(let mixedID, let nodes, _) = adjustments[2] else {
            return XCTFail("Expected empty and penalty-only adjustments before the mixed list")
        }
        XCTAssertEqual(Set([emptyID, plainID, mixedID]).count, 3)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(plain, [11, 22])
        guard nodes.count == 5, case .penalty(33) = nodes[0], case .penalty(44) = nodes[1],
              case .glue(let skip) = nodes[2], case .mark(let mark, _) = nodes[3], case .penalty(55) = nodes[4] else {
            return XCTFail("A penalty prefix, mark or trailing penalty disappeared or moved")
        }
        XCTAssertEqual(skip.widthSP, 2 * 65_536)
        XCTAssertEqual(mark.number, 0)
        XCTAssertEqual(mark.tokens.map(\.symbol.notation), ["m"])
    }

    func testNativeMaterialKeepsUnselectedPenaltyAndConsumesTheSelectedBreak() throws {
        let job = EngineJob(project: try ProjectInputs(files: [
            "main.tex": source("multiple-penalties"), "probe.cls": initial
        ]), fontProfile: .computerModern)
        try job.advanceLayoutProbe()
        var columns: [NativeColumnMaterial] = []
        job.pageProbe?.captureNativeColumnMaterial = { columns.append($0) }
        _ = try job.run("main.tex")
        XCTAssertEqual(columns.count, 2)
        let first = try XCTUnwrap(columns.first)
        XCTAssertEqual(first.outputPenalty, -10005)
        XCTAssertEqual(first.nodes.compactMap { node -> Int64? in
            if case .penalty(let value) = node { return value }; return nil
        }, [123])
        XCTAssertTrue(columns.allSatisfy { $0.unsupportedReasons.isEmpty })
    }

    func testReaderPaperScaleAndIndependentFractionalMarginsSurviveTheBreak() throws {
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let document = try compile("successive-lines", reader: reader)
                XCTAssertEqual(texts(document), ["A", "B", "C"])
                for page in document.pages {
                    XCTAssertEqual(page.widthSP, frame.width)
                    XCTAssertEqual(page.heightSP, frame.height)
                    XCTAssertEqual(page.runs.first?.xSP, frame.physical(frame.left))
                    XCTAssertEqual(page.runs.first?.ySP, frame.physical(frame.top + 10 * 65536))
                }
            }
        }
    }

    func testAdjustmentGlueKernAndMarkKeepTheOriginalLine() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in ["negative/nonpenalty-glue", "negative/nonpenalty-kern", "negative/nonpenalty-mark"] {
            let doc = try compile(name)
            let reference = try XCTUnwrap(cases[name + ".tex"]?["referenceDocument"] as? [String: Any])
            let pages = try XCTUnwrap(reference["pages"] as? [[String: Any]])
            XCTAssertEqual(doc.pages.count, pages.count)
            let glyphs = try XCTUnwrap(pages.first?["runs"] as? [[String: Any]])
            XCTAssertEqual(doc.pages.first?.runs.map(\.xSP), glyphs.compactMap { $0["xSP"] as? Int64 })
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), glyphs.compactMap { $0["ySP"] as? Int64 })
            XCTAssertEqual(texts(doc), ["AB"])
        }
    }

    func testPlainAdjustmentGlueMovesOnlyTheFollowingLine() throws {
        for (material, extra) in [(#"\vskip1pt"#, 1), (#"\penalty10000\vskip3pt plus2pt minus1pt"#, 3),
                                  (#"\vskip5pt\penalty10000\vskip-2pt"#, 3), (#"\vskip-1pt"#, -1)] {
            let input = #"\documentclass{probe}\begin{document}\noindent A\vadjust{"# + material
                + #"}B\hfil\break C\hfil\break D\end{document}"#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                                        fontProfile: .computerModern)
            let runs = doc.pages[0].runs
            XCTAssertEqual(texts(doc), ["ABCD"])
            let a = try XCTUnwrap(runs.first), c = try XCTUnwrap(runs.first { $0.text == "C" })
            let d = try XCTUnwrap(runs.last)
            XCTAssertEqual(c.ySP - a.ySP, d.ySP - c.ySP + Int64(extra) * 65536, material)
        }
    }

    // The probe class sets 16pt top margin, 12pt head, 25pt head separation.
    private var firstBaseline: Int64 { PageCoordinateOrigin.physicalOneInchSP + (16 + 12 + 25 + 10) * 65536 }

    private func adjusted(_ body: String, height: Int = 550) throws -> PageDocument {
        let input = #"\documentclass{probe}\textheight="# + String(height)
            + #"pt\clubpenalty=0\widowpenalty=0\interlinepenalty=0\begin{document}\noindent "#
            + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                                 fontProfile: .computerModern)
    }

    func testNonpaintingAdjustmentsKeepPackingStateWithoutPerBreakRendererBoxes() throws {
        func stores(_ fragment: String) throws -> Int {
            let source = #"\documentclass{probe}\begin{document}\noindent A\setbox0=\hbox to30pt{X}\edef\before{\the\badness}"#
                + fragment + #"\edef\after{\the\badness}\typeout{PACK=\before/\after}B\end{document}"#
            let job = EngineJob(project: try ProjectInputs(files: [
                "main.tex": source, "probe.cls": initial
            ]), fontProfile: .computerModern)
            let result = try job.run("main.tex")
            let after = fragment.isEmpty ? "10000" : "0"
            XCTAssertTrue(result.messages.contains("PACK=10000/\(after)"), "\(result.messages)")
            if fragment.hasPrefix(#"\\"#) {
                // Lock the kernel body and resume positions used by the
                // specialized break path, in addition to its visual result.
                XCTAssertEqual(result.events.filter {
                    if case .adjustedTextLineBreak = $0 { return true }; return false
                }.count, 1)
            }
            return result.events.filter { if case .storeMeasuredBox = $0 { return true }; return false }.count
        }
        let baseline = try stores("")
        for fragment in [#"\vadjust{}"#, #"\vadjust{\vskip3pt}"#, #"\vadjust{\penalty10000}"#,
                         #"\\*"#, #"\\[2pt]"#, #"\\*[2pt]"#, String(repeating: #"\vadjust{\vskip0pt}"#, count: 256)] {
            XCTAssertEqual(try stores(fragment), baseline)
        }
        XCTAssertThrowsError(try adjusted(#"A\vadjust{\vskip16000pt\vskip500pt}B"#))
    }

    func testInternalKernMigratesWithoutCreatingAnExtraRendererBox() throws {
        func metrics(_ material: String) throws -> (stores: Int, positions: [Int64]) {
            let source = #"\documentclass{probe}\begin{document}\setbox0=\vbox{\hsize=120pt\noindent A\vadjust{"#
                + material + #"}\hfil\break B\par}\box0\end{document}"#
            let files = ["main.tex": source, "probe.cls": initial]
            let result = try EngineJob(project: try ProjectInputs(files: files), fontProfile: .computerModern).run("main.tex")
            let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
            XCTAssertEqual(texts(doc), ["AB"])
            return (result.events.filter { if case .storeMeasuredBox = $0 { return true }; return false }.count,
                    doc.pages[0].runs.map(\.ySP))
        }
        let empty = try metrics(""), kern = try metrics(#"\kern3pt"#)
        XCTAssertEqual(kern.stores, empty.stores)
        XCTAssertEqual(kern.positions.first, empty.positions.first)
        XCTAssertEqual(kern.positions.last, try XCTUnwrap(empty.positions.last) + 3 * 65536)
    }

    func testAdjustmentKernWaitsForOneMoreNodeWithoutChangingPreviousDepth() throws {
        let probe = #"\edef\result{\number\lastnodetype/\number\lastkern/\number\prevdepth/\number\pagetotal}\typeout{TAIL=\result}"#
        for (material, expected) in [
            (#"\kern0pt"#, "12/0/127431/655360"),
            (#"\kern3pt"#, "12/196608/127431/655360"),
            (#"\kern-2pt"#, "12/-131072/127431/655360"),
            (#"\kern1pt\kern2pt"#, "12/131072/127431/848327"),
            (#"\vskip2pt\kern1pt"#, "12/65536/127431/913863"),
            (#"\kern1pt\vskip2pt"#, "11/0/127431/979399"),
            (#"\kern3pt\penalty10000"#, "13/0/127431/979399"),
            (#"\kern3pt\mark{M}"#, "5/0/127431/979399"),
            (#"\kern1pt}\vadjust{\kern2pt"#, "12/131072/127431/848327")
        ] {
            let body = #"g\vadjust{"# + material + #"}a\par"# + probe + #"\noindent Q\par"#
            let document = try adjusted(body)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("TAIL=") }, ["TAIL=" + expected], material)
            XCTAssertEqual(texts(document), ["gaQ"], material)
        }
    }

    func testKernBeforeALineMarkIsNoLongerHeldForTheNextSkip() throws {
        let probe = #"\edef\result{\number\lastnodetype/\number\lastkern/\number\prevdepth/\number\pagetotal}\typeout{TAIL=\result}"#
        for mark in [#"\vadjust{\kern3pt\mark{M}}"#, #"\vadjust{\kern3pt}\mark{M}"#] {
            let first = try adjusted("g" + mark + #"a\par"# + probe + #"\noindent Q\par"#)
            XCTAssertTrue(first.messages.contains("TAIL=5/0/127431/979399"), mark)
            let second = try adjusted("g" + mark + #"\vadjust{\vskip2pt}a\par"# + probe + #"\noindent Q\par"#)
            XCTAssertTrue(second.messages.contains("TAIL=11/0/127431/1110471"), mark)
            let page = try XCTUnwrap(second.pages.first)
            XCTAssertEqual(try XCTUnwrap(page.runs.last).ySP - XCTUnwrap(page.runs.first).ySP, 17 * 65_536, mark)
        }
    }

    func testMarkIncludesThePreviousKernInThePageBreakCost() throws {
        // At 24pt the first two lines would fit if the mark incorrectly
        // let the following glue break before the 3pt kern.
        for material in [#"\vadjust{\kern3pt\mark{M}\vskip2pt}"#, #"\vadjust{\kern3pt}\mark{M}\vadjust{\vskip2pt}"#] {
            let body = #"U\par\noindent g"# + material + #"a\par\noindent Q\par\noindent R\par\noindent Z\par"#
            XCTAssertEqual(texts(try adjusted(body, height: 24)), ["U", "ga", "QR", "Z"], material)
        }
    }

    func testFinalAdjustmentGlueIsVisibleToLastskipAndAddvspace() throws {
        for (skip, amount, gap) in [(5, 8, 8), (5, 2, 5), (-2, 8, 8)] {
            let doc = try adjusted(#"A\vadjust{\vskip\#(skip)pt}B\par\edef\capture{\the\lastskip}\typeout{BAREN-LAST=\capture}\addvspace{\#(amount)pt}\noindent C\par\noindent D"#)
            XCTAssertTrue(doc.messages.contains("BAREN-LAST=\(skip).0pt"), "\(doc.messages)")
            let runs = doc.pages[0].runs
            let a = try XCTUnwrap(runs.first), c = try XCTUnwrap(runs.first { $0.text == "C" })
            let d = try XCTUnwrap(runs.last)
            XCTAssertEqual(c.ySP - a.ySP, d.ySP - c.ySP + Int64(gap) * 65536)
        }
        let penalty = try adjusted(#"A\vadjust{\vskip5pt\penalty10000}B\par\edef\capture{\the\lastskip}\typeout{BAREN-LAST=\capture}C"#)
        XCTAssertTrue(penalty.messages.contains("BAREN-LAST=0.0pt"))
    }

    func testTailAdjustmentGlueContributesBeforeTheFirstReadAfterPar() throws {
        for (skip, shrink) in [("5pt", "0.0pt"), ("5pt minus 2pt", "2.0pt")] {
            let doc = try adjusted(#"""
            \vrule width0pt height515pt B\vadjust{\vskip\#(skip)}\par
            \typeout{OBS=\the\pagetotal/\the\pageshrink}
            \ifdim\pagetotal>517pt \hbox{G}\else \hbox{H}\fi
            """#)
            XCTAssertEqual(texts(doc), ["BG"])
            XCTAssertTrue(doc.messages.contains("OBS=520.0pt/\(shrink)"), "\(doc.messages)")
        }
    }

    func testOrdinaryVerticalGlueStillWaitsForItsOwnBuildPageTrigger() throws {
        let doc = try adjusted(#"""
        \vrule width0pt height515pt B\par\vskip5pt minus2pt
        \typeout{PENDING=\the\pagetotal/\the\pageshrink}
        \par\typeout{SEEN=\the\pagetotal/\the\pageshrink}
        """#)
        XCTAssertTrue(doc.messages.contains("PENDING=515.0pt/0.0pt"), "\(doc.messages)")
        XCTAssertTrue(doc.messages.contains("SEEN=520.0pt/2.0pt"), "\(doc.messages)")
    }

    func testGlueAfterAForcedPenaltyIsDiscardedAtTheNextPageTop() throws {
        let doc = try adjusted(#"A\vadjust{\penalty-10000\vskip8pt}B\hfil\break C\par\noindent D"#)
        XCTAssertEqual(texts(doc), ["AB", "CD"])
        XCTAssertEqual(doc.pages.map { $0.runs.first?.ySP }, [firstBaseline, firstBaseline])
    }

    func testHigherOrderAdjustmentGlueRetainsItsOrderAtTheParagraphTail() throws {
        let doc = try adjusted(#"A\vadjust{\vskip0pt plus1fil}B\par\edef\capture{\the\lastskip}\typeout{BAREN-LAST=\capture}\vfill\noindent C"#)
        XCTAssertTrue(doc.messages.contains("BAREN-LAST=0.0pt plus 1.0fil"), "\(doc.messages)")
        XCTAssertEqual(texts(doc), ["ABC"])
    }

    func testMigratedGlueAndMarksChangeTheAvailablePageBreaks() throws {
        for (adjustment, height, expected) in [
            (#"\vadjust{\vskip5pt}"#, 26, ["AB", "CD", "EF"]),
            (#"\vadjust{\vskip18pt}"#, 35, ["AB", "CDE", "F"]),
            (#"\vadjust{\penalty10000}\mark{M}"#, 21, ["AB", "C", "D", "E", "F"]),
            (#"\vadjust{\vskip5pt}\mark{M}"#, 26, ["AB", "CD", "EF"])
        ] {
            let doc = try adjusted("A" + adjustment + #"B\hfil\break C\hfil\break D\hfil\break E\par\noindent F"#,
                                   height: height)
            XCTAssertEqual(texts(doc), expected, adjustment)
            XCTAssertTrue(doc.pages.allSatisfy {
                $0.runs.first?.ySP == firstBaseline
            })
        }
    }

    func testOtherMaterialIsDiagnosedInsteadOfDropped() throws {
        for material in [#"\kern1pt\hbox{visible}"#, #"\mark{M}\write16{must-not-ship}"#,
                         #"\write16{must-not-ship}"#, #"\hbox{visible}"#] {
            let input = #"\documentclass{probe}\begin{document}A\vadjust{"# + material + #"}B\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                                                  fontProfile: .computerModern), material) { error in
                XCTAssertTrue(String(describing: error).contains("Outer paragraph vertical adjustments support only penalties and plain glue"), String(describing: error))
            }
        }
    }
}
