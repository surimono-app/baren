import Foundation
import XCTest
@testable import BarenCore

final class NativeReturnedOutputTests: XCTestCase {
    private struct Reference: Decodable {
        struct Run: Decodable, Equatable {
            let texFont: String?
            let texSlot: Int?
            let sizeSP, xSP, ySP, advanceSP: Int64
        }
        struct Rule: Decodable, Equatable {
            let xSP, ySP, widthSP, heightSP: Int64
        }
        struct Page: Decodable {
            let widthSP, heightSP: Int64
            let runs: [Run]
            let rules: [Rule]
            let paintOrder: [PaintStep]
        }
        struct Document: Decodable { let pages: [Page] }
        struct Case: Decodable {
            let trace: [String]
            let referenceDocument: Document?
        }
        let cases: [String: Case]
    }
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{plain}
    """#
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/native-returned-output")
    }
    private func compile(_ name: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
    }

    func testProtectedWriteUsesTheActualPageAfterTheColumnReturns() throws {
        let input = #"""
        \documentclass{probe}\makeatletter
        \newtoks\SavedOutput\SavedOutput=\output
        \def\Scope{outside}
        \output{\global\output\SavedOutput\unvbox255
          \def\Scope{inside}
          \protected@write{16}{}{PFX:\Scope-\thepage}
          \protected@write\@auxout{}{\string\newlabel{line}{{2}{\thepage}}}}
        \begin{document}
        \noindent A\write16{PFX:body=\thepage}\newpage
        \typeout{PFX:after=\thepage}
        \setcounter{page}{5}\newpage\output\SavedOutput
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:after=1", "PFX:body=5", "PFX:inside-5"])
            XCTAssertEqual(result.auxiliary.files["main.aux"], "\\newlabel{line}{{2}{5}}\n")
            XCTAssertEqual(result.document.pages.count, 1)
            XCTAssertEqual(result.document.pages.first?.runs.map(\.text).joined(), "A5")
        }
        let changed = input.replacingOccurrences(of: #"\def\Scope{inside}"#, with: #"\global\let\thepage\relax"#)
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": changed, "probe.cls": initial],
                                              fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("Persistent layout changes"), String(describing: $0))
        }
    }

    func testReturnedSourceBoxIsShippedOnceAfterTheRoutineIsRestored() throws {
        let document = try compile("01-return-source.tex")
        XCTAssertEqual(document.pages.count, 1)
        XCTAssertEqual(document.pages[0].runs.map(\.text).joined(), "A")
    }

    func testReturnedBoxPrecedesTheFollowingParagraph() throws {
        let document = try compile("03-prefix-before-paragraph.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "HeaderB"])
    }

    func testForcedReturnedPenaltyRunsOutputBeforeTheNextInputToken() throws {
        let document = try compile("05-forced-reentry.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "Returned", "C"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:cycle=1/penalty=-10000", "RETURN:cycle=2/penalty=-10000", "RETURN:after=2"])
    }

    func testReturnedWritesUseTheRestoredScopeAtThePhysicalShipout() throws {
        let document = try compile("06-returned-writes.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:after", "RETURN:body=outside", "RETURN:outer=outside"])
    }

    func testEveryReturnedCopyOwnsItsWriteOnce() throws {
        let document = try compile("07-copy-box-writes.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "BoxBox"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:copy=body", "RETURN:copy=body"])
    }

    func testReturnedPrefixDoesNotConsumeTheSuspendedParagraph() throws {
        let document = try compile("12-suspended-paragraph.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["Before", "HeaderAfter"])
    }

    func testNestedOutputReturnPrecedesTheUnprocessedEarlierReturn() throws {
        let document = try compile("13-reentry-prefix-order.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "First", "MiddleLast"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:cycle=1", "RETURN:cycle=2", "RETURN:after=2"])
    }

    func testReturnedPrefixPrecedesAlreadyComposedParagraphLines() throws {
        let document = try compile("15-composed-lines.tex")
        XCTAssertTrue(document.pages.count > 1)
        XCTAssertEqual(document.pages.first?.runs.map(\.text).joined(), "First")
        XCTAssertTrue(document.pages.dropFirst().flatMap(\.runs).map(\.text).joined().hasPrefix("ReturnedSecond"))
    }

    func testComposedSuffixKeepsItsExistingPendingOperations() throws {
        let boxes = try compile("22-composed-nonpainting.tex")
        XCTAssertEqual(boxes.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:box=after/10802011/45729504", "RETURN:suffix=after/Second/8799518/45729504"])
        let lines = try compile("17-composed-line-writes.tex")
        XCTAssertEqual(lines.messages.filter { $0.hasPrefix("RETURN:") }, ["RETURN:line=after"])
    }

    func testUnkernOnlyChangesTheUnprocessedTailOfASplicedList() throws {
        func run(_ tail: String, _ removal: String, observe: Bool = true) throws -> PageDocument {
            let observation = observe ? #"""
            \edef\T{\number\lastnodetype/\number\lastkern/\number\lastskip/\number\lastpenalty}
            \typeout{RETURN:queued=\T}\noindent
            """# : ""
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \makeatletter\newtoks\SavedOutput\SavedOutput=\output
            \output{\typeout{RETURN:output=\number\outputpenalty}\shipout\box255}
            \begin{document}
            \setbox0=\vbox{\hbox{A}\penalty-10000\hbox{B}}
            \setbox1=\vbox{\hbox{X}\#(tail)}
            \noindent C\par\unvbox0\unvbox1\#(removal)
            \#(observation) Z\par
            \newpage\output\SavedOutput\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi).document
        }
        let plain = try run("", "")
        let baselines = plain.pages.flatMap(\.runs).map(\.ySP)
        let last = try XCTUnwrap(baselines.last)
        let cases: [(String, String, String, Int64)] = [
            (#"\kern5pt"#, #"\unkern"#, "1/0/0/0", 0),
            (#"\kern0pt"#, #"\unkern"#, "1/0/0/0", 0),
            (#"\kern2pt\kern-5pt"#, #"\unkern"#, "12/131072/0/0", 2),
            (#"\kern2pt\kern-5pt"#, #"\unkern\unkern"#, "1/0/0/0", 0),
            (#"\vskip3pt"#, #"\unkern"#, "11/0/196608/0", 3),
            (#"\penalty83"#, #"\unkern"#, "13/0/0/83", 0),
            (#"\kern5pt\vskip3pt"#, #"\unskip\unkern"#, "1/0/0/0", 0),
            ("", #"\kern5pt\unkern"#, "1/0/0/0", 0),
            (#"\kern5pt"#, #"\setbox3=\hbox{Q\kern6pt\unkern}"#, "12/327680/0/0", 5),
            (#"\kern5pt"#, #"\setbox3=\vbox{\unkern}"#, "12/327680/0/0", 5),
            (#"\kern5pt"#, #"\mark{M}\unkern"#, "5/0/0/0", 5),
            (#"\kern5pt"#, #"\vskip3pt\unkern"#, "11/0/196608/0", 8),
            (#"\kern5pt"#, #"\immediate\write16{now}\unkern"#, "1/0/0/0", 0),
            ("", #"\unkern"#, "1/0/0/0", 0)
        ]
        for (tail, action, observed, spacing) in cases {
            let document = try run(tail, action)
            let input = tail + action
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") },
                ["RETURN:queued=" + observed, "RETURN:output=-10000", "RETURN:output=-10000"], input)
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["CA", "BXZ"], input)
            XCTAssertEqual(document.pages.flatMap(\.runs).map(\.ySP),
                Array(baselines.dropLast()) + [last + spacing * 65_536], input)
        }
        for action in [#"\noindent\unkern"#, #"\leavevmode\unkern"#] {
            let document = try run(#"\kern5pt"#, action, observe: false)
            XCTAssertEqual(document.pages.flatMap(\.runs).map(\.ySP),
                Array(baselines.dropLast()) + [last + 5 * 65_536], action)
        }
        XCTAssertThrowsError(try run(#"\kern5pt"#, #"\penalty5\unkern"#)) {
            XCTAssertTrue(String(describing: $0).contains("Removing a kern from the outer vertical page builder"))
        }
        let write = try run(#"\write16{RETURN:shipped}\kern5pt"#, #"\unkern\unkern"#)
        XCTAssertEqual(write.messages.filter { $0.hasPrefix("RETURN:") }, [
            "RETURN:queued=9/0/0/0", "RETURN:output=-10000", "RETURN:output=-10000", "RETURN:shipped"
        ])
    }

    func testSourceGlueWaitsForARealPageBuilderTrigger() throws {
        let document = try compile("26-source-glue-timing.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") }, [
            "RETURN:point=before-skip", "RETURN:point=after-skip", "RETURN:point=after-definition",
            "RETURN:output=after/0", "RETURN:box=after/10802011/45729504",
            "RETURN:suffix=after/Second/8799518/45729504", "RETURN:point=after-third"
        ])
    }

    func testSourceCoalescingPreservesTheActualGluePredecessors() throws {
        let lookahead = try compile("30-source-coalescing-lookahead.tex")
        XCTAssertEqual(lookahead.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:before=5.0pt/11", "RETURN:after=3.0pt/11"])
        let delimited = try compile("31-source-coalescing-tail.tex")
        XCTAssertEqual(delimited.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:before=5.0pt/11", "RETURN:after=-3.0pt/11"])
    }

    func testAnEarlierSelectedPenaltyDoesNotBreakTheReturnedPrefixAgain() throws {
        let document = try compile("24-earlier-penalty.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["First", "HeaderSecond", "Third"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:cycle=1/-100", "RETURN:cycle=2/10000"])
    }

    func testTheCurrentForcedPenaltyIsReexaminedAfterAnEarlierBreak() throws {
        let document = try compile("25-current-forced-penalty.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["First", "HeaderSecond", "Third"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:cycle=1/-100", "RETURN:cycle=2/-10000", "RETURN:after=2"])
    }

    func testRepeatedOutputReturnsPrecedeTheSameComposedSuffix() throws {
        let document = try compile("23-returned-header-suffix-reentry.tex")
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() },
            ["First", "Header", "Header", "Second", "ThirdFourth"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") },
            ["RETURN:cycle=1/10000", "RETURN:cycle=2/10000", "RETURN:cycle=3/10000"])
    }

    func testFirstPageDvipsRepackingRecomputesOnlyTheOutermostWidth() throws {
        // The original LaTeX backend unboxes page one when prepending its
        // special. pdfLaTeX and page two keep the assignment to box 255.
        let source = #"""
        \documentclass{probe}
        \pagestyle{empty}\makeatletter
        \newtoks\SavedOutput\SavedOutput=\output
        \output{\wd255=94pt\shipout\box255}
        \begin{document}\hrule height1pt\hbox to62pt{R\hfil}\hrule\newpage
        \hrule\hbox to33pt{S\hfil}\hrule\newpage
        \output\SavedOutput\end{document}
        """#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            for nested in [false, true] {
                let input = nested ? source.replacingOccurrences(of: #"\shipout\box255"#,
                    with: #"\shipout\vbox{\box255}"#) : source
                let document = try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": input, "probe.cls": initial],
                    maxPasses: 1, fontProfile: .computerModern, engineProfile: profile).document
                let first: Int64 = nested || profile == .pdfTeX ? 94 : 62
                XCTAssertEqual(document.pages.map { $0.rules.map(\.widthSP) },
                    [[first * 65536, first * 65536], [94 * 65536, 94 * 65536]], profile.rawValue)
            }
        }
    }

    func testClasslessExplicitOutputDoesNotUseTheLaTeXBackend() throws {
        // Plain pdfTeX puts a rule of width 6160384 sp. Only a LaTeX
        // backend wrapper would unpack it back to its natural 62pt.
        let source = #"\output{\wd255=94pt\shipout\box255}\hrule\hbox to62pt{}\vfil\penalty-10000\end"#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            let document = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                maxPasses: 1, fontProfile: .computerModern, engineProfile: profile).document
            XCTAssertEqual(document.pages.map { $0.rules.map(\.widthSP) }, [[6_160_384]])
        }
    }

    func testDirectShipoutRepackingResetsGlueButPreservesTheSourceOfACopy() throws {
        let source = #"""
        \documentclass{probe}
        \pagestyle{empty}\makeatletter
        \newtoks\SavedOutput\SavedOutput=\output
        \output{\wd255=94pt\ht255=83pt\shipout\copy255\typeout{W:\the\wd255}\shipout\box255}
        \begin{document}\hrule height1pt\hbox to62pt{R\hfil}\vfill\hbox{J}\hrule\newpage
        \hrule\hbox to33pt{S\hfil}\vfill\hbox{K}\hrule\newpage
        \output\SavedOutput\end{document}
        """#
        let document = try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": source, "probe.cls": initial], maxPasses: 1,
            fontProfile: .computerModern, engineProfile: .dvi).document
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("W:") }, ["W:94.0pt", "W:94.0pt"])
        // Original DVI coordinates. The wrapper re-packs the copy to 83pt.
        // Its source still has the original stretch when shipped on page two.
        XCTAssertEqual(document.pages.map { $0.rules.first?.widthSP },
            [4_063_232, 6_160_384, 6_160_384, 6_160_384])
        XCTAssertEqual(document.pages.map { $0.rules.last?.ySP },
            [10_149_561, 40_754_873, 40_754_873, 40_754_873])
        XCTAssertEqual(document.pages.map { $0.runs.last?.ySP }, document.pages.map { $0.rules.last?.ySP })
    }

    func testGraphicsDriverRewrapsEveryPDFPageWithInactiveBackground() throws {
        let dist = try ReferenceTeX.current.distribution()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = #"""
        \documentclass{article}
        \usepackage{color}
        \pagestyle{empty}\makeatletter
        \newtoks\SavedOutput\SavedOutput=\output
        \output{\wd255=94pt\ht255=180pt\shipout\box255}
        \begin{document}\hrule height1pt\hbox to62pt{R\hfil}\vfill\hbox{J}\hrule\newpage
        \hrule\hbox to33pt{S\hfil}\vfill\hbox{K}\hrule\newpage
        \output\SavedOutput\end{document}
        """#
        func run(_ input: String) throws -> PageDocument {
            try input.write(to: dir.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
            return try Baren.compileProject(entry: "main.tex", root: dir, maxPasses: 1, texmf: dist,
                fontProfile: .computerModern, engineProfile: .pdfTeX).document
        }
        let document = try run(source)
        XCTAssertTrue(document.inputs.contains("pdftex.def"))
        XCTAssertEqual(document.pages.map { $0.rules.first?.widthSP }, [62 * 65536, 33 * 65536])
        XCTAssertEqual(document.pages.map { $0.rules.last?.ySP }, [16_506_553, 16_506_553])
        let active = source.replacingOccurrences(of: #"\begin{document}"#, with: #"\begin{document}\GPT@pagecolortrue"#)
        XCTAssertThrowsError(try run(active)) { error in
            XCTAssertTrue(String(describing: error).contains("active or unknown page color"), String(describing: error))
        }
    }

    func testDirectPDFBackgroundSkipsOnlyAnEntireInactiveConditional() throws {
        let dist = try ReferenceTeX.current.distribution()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func run(_ change: String) throws -> PageDocument {
            let source = #"""
            \documentclass{article}
            \usepackage{color}
            \pagestyle{empty}\makeatletter
            \newtoks\SavedOutput\SavedOutput=\output
            \output{\shipout\box255}
            \begin{document}
            \#(change)
            \hbox{X}\newpage\output\SavedOutput\end{document}
            """#
            try source.write(to: dir.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
            return try Baren.compileProject(entry: "main.tex", root: dir, maxPasses: 1, texmf: dist,
                fontProfile: .computerModern, engineProfile: .pdfTeX).document
        }
        let inactive = #"\def\@kernel@before@shipout@background{\ifGPT@pagecolor\errmessage{never}\fi}"#
        XCTAssertEqual(try run(inactive).pages.count, 1)
        for change in [
            #"\g@addto@macro\@kernel@before@shipout@background{\typeout{visible}}"#,
            #"\let\put\else"#,
            #"\let\put\fi"#,
            #"\let\put\iftrue"#,
            #"\def\@kernel@before@shipout@background#1{\ifGPT@pagecolor#1\fi}"#,
            #"\def\@kernel@after@shipout@background{\typeout{after}}"#,
            #"\def\@kernel@before@shipout@background{\ifGPT@pagecolor\else\typeout{active}\fi}"#
        ] {
            XCTAssertThrowsError(try run(change), change) { error in
                XCTAssertTrue(String(describing: error).contains("changed kernel shipout hook"), String(describing: error))
            }
        }
    }

    func testRepackedCopyKeepsItsColorAndExecutesEachDeferredWriteOnce() throws {
        let dist = try ReferenceTeX.current.distribution()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = #"""
        \documentclass{article}
        \usepackage{color}
        \pagestyle{empty}\makeatletter
        \newtoks\SavedOutput\SavedOutput=\output
        \output{\setbox1=\vbox{\hrule\write16{W:outer}\hbox to62pt{\textcolor{red}{R}\write16{W:inner}\hfil}\hrule}\wd1=94pt\shipout\copy1\shipout\box1\setbox2=\box255}
        \begin{document}\noindent J\par\newpage
        \output\SavedOutput\end{document}
        """#
        func run(_ input: String, _ profile: BarenEngineProfile) throws -> PageDocument {
            try input.write(to: dir.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
            return try Baren.compileProject(entry: "main.tex", root: dir, maxPasses: 1, texmf: dist,
                fontProfile: .computerModern, engineProfile: profile).document
        }
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try run(source, profile)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("W:") },
                ["W:outer", "W:inner", "W:outer", "W:inner"])
            XCTAssertEqual(document.pages.map { $0.runs.first?.fillRGB }, [0xff0000, 0xff0000])
            let second: Int64 = profile == .dvi ? 94 : 62
            XCTAssertEqual(document.pages.map { $0.rules.first?.widthSP }, [62 * 65536, second * 65536])
            for callback in [#"\everyvbox{\relax}"#, #"\everyhbox{\relax}"#] {
                let changed = source.replacingOccurrences(of: #"\wd1="#, with: callback + #"\wd1="#)
                XCTAssertThrowsError(try run(changed, profile)) { error in
                    XCTAssertTrue(String(describing: error).contains("nonempty box callbacks"), String(describing: error))
                }
            }
        }
        let observation = source.replacingOccurrences(of: #"\shipout\copy1\shipout\box1"#,
            with: #"\ht1=97pt\shipout\copy1\typeout{W:badness=\the\badness}\shipout\box1\typeout{W:badness=\the\badness}"#)
        let result = try run(observation, .pdfTeX)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("W:") },
            ["W:outer", "W:inner", "W:badness=10000", "W:outer", "W:inner", "W:badness=10000"])
    }

    func testReturnedRunningWidthUsesTheReceivingBoxAndReaderScale() throws {
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let document = try compile("33-return-before-wide-box.tex", reader: reader)
                XCTAssertEqual(document.pages.count, 2)
                let page = try XCTUnwrap(document.pages.last)
                XCTAssertEqual(page.widthSP, frame.width)
                XCTAssertEqual(page.heightSP, frame.height)
                XCTAssertEqual(page.rules.map(\.xSP), Array(repeating: frame.physical(frame.left), count: 2))
                XCTAssertEqual(page.rules.map(\.widthSP), Array(repeating: frame.physical(67 * 65536), count: 2))
                XCTAssertEqual(page.runs.map(\.text), ["B"])
            }
        }
    }

    func testUnrepresentedMaterialAndUnboundedLoopsRemainExplicit() throws {
        for (name, diagnostic) in [
            ("explicit-standard-continuation", "Unsupported material in a packed vbox: \\@opcol"),
            ("outer-lastpenalty", "Last penalty in the outer vertical page builder is unsupported"),
            ("nonpositive-goal", "Returned native output material requires a positive page goal"),
            ("returned-deadcycles", "2 consecutive dead cycles"),
            ("pending-source-shipout", "Direct shipout requires a single-column explicit output routine"),
            ("pending-source-center", "This vertical operation with pending native source contributions is unsupported"),
            ("pending-source-unvbox", "Outer vertical unboxing with pending native source contributions is unsupported"),
            ("pending-source-rule", "An outer rule with pending native source contributions is unsupported"),
            ("pending-source-page-total", "Page-total observation after deferred native source spacing is unsupported")
        ] {
            XCTAssertThrowsError(try compile("negative/" + name + ".tex"), name) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        }
    }

    func testVerticalDestinationInTheRetainedSuffixMovesWithItsBox() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \newtoks\SavedOutput\SavedOutput=\output
        \output{\shipout\box255\hbox{Header}\global\output\SavedOutput}
        \begin{document}\vsize=18pt\noindent First\par
        \vskip0pt plus8pt\penalty-100\hypertarget{suffix}{}\hbox{Second}\vskip0pt
        \hbox{Third}\newpage\output\SavedOutput\end{document}
        """#
        let doc = try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": source, "probe.cls": initial], maxPasses: 1, fontProfile: .computerModern).document
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [[], ["suffix"], []])
        let anchor = try XCTUnwrap(doc.pages.flatMap(\.anchors).first)
        XCTAssertEqual(anchor.xSP, 8_799_519)
        XCTAssertEqual(anchor.ySP, 8_865_055)
    }

    func testCompleteTracesAndDVIPositionsMatchTheIndependentOriginal() throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for name in expected.cases.keys.sorted() where !name.hasPrefix("negative/") {
            let reference = try XCTUnwrap(expected.cases[name])
            let original = try XCTUnwrap(reference.referenceDocument, name)
            let document: PageDocument
            do { document = try compile(name) }
            catch { XCTFail(name + ": " + String(describing: error)); continue }
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("RETURN:") }, reference.trace, name)
            XCTAssertEqual(document.pages.count, original.pages.count, name)
            for (page, expectedPage) in zip(document.pages, original.pages) {
                XCTAssertEqual(page.widthSP, expectedPage.widthSP, name)
                XCTAssertEqual(page.heightSP, expectedPage.heightSP, name)
                XCTAssertEqual(page.runs.map {
                    Reference.Run(texFont: $0.texFont, texSlot: $0.texSlot.map(Int.init), sizeSP: $0.sizeSP,
                        xSP: $0.xSP, ySP: $0.ySP, advanceSP: $0.advanceSP)
                }, expectedPage.runs, name)
                XCTAssertEqual(page.rules.map {
                    Reference.Rule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP)
                }, expectedPage.rules, name)
                XCTAssertEqual(page.paintOrder ?? page.runs.indices.map { PaintStep(kind: "run", index: $0) },
                    expectedPage.paintOrder, name)
                XCTAssertTrue(page.anchors.isEmpty, name)
            }
        }
    }

    func testReturnedBoxUsesTheReaderFrameAtAllSupportedScales() throws {
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let document = try compile("05-forced-reentry.tex", reader: reader)
                XCTAssertEqual(document.pages.count, 3)
                XCTAssertEqual(document.pages[1].widthSP, frame.width)
                XCTAssertEqual(document.pages[1].heightSP, frame.height)
                XCTAssertEqual(document.pages[1].runs.first?.xSP, frame.physical(frame.left))
                XCTAssertEqual(document.pages[1].runs.first?.ySP, frame.physical(frame.top + 655_360))
            }
        }
    }
}
