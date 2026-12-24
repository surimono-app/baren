import Foundation
import XCTest
@testable import BarenCore

final class PDFLinkTests: XCTestCase {
    private let start = #"\pdfstartlink attr{/Border[0 0 0]/H/I/C[1 0 0]}goto name{Hfootnote.1}\relax "#
    private let end = #"\pdfendlink "#
    private let target = #"\pdfdest name{Hfootnote.1}xyz\relax "#
    private func compile(_ body: String, reader: ReaderPageLayout? = nil,
                         profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let setup = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        let source = "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": setup],
                                        fontProfile: .computerModern, engineProfile: profile, readerLayout: reader).document
    }

    func testFinalAuxiliaryOutlinesFollowTheBodyWithoutAnOpenContentsList() throws {
        let source = #"""
        \documentclass{probe}
        \makeatletter
        \newcommand\AuxEmit[2]{\pdfoutline goto name{#1}count0{#2}}
        \begin{document}
        \pdfoutline goto name{a}{Earlier}
        \noindent\pdfdest name{a}xyz\relax A
        \immediate\write\@auxout{\string\AuxEmit{a}{<FEFF03A9>}}
        \AddToHook{enddocument/afteraux}{\pdfoutline goto name{a}{After}}
        \end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
            maxPasses: 1, fontProfile: .computerModern, engineProfile: .pdfTeX)
        let items = try XCTUnwrap(result.document.pdfOutlines)
        XCTAssertEqual(items.map(\.title), ["Earlier", "Ω", "After"])
        XCTAssertEqual(items.map(\.target), ["a", "a", "a"])
    }

    func testBookmarkUsesTheFinalAuxiliaryEntryTreeExactlyOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = #"""
        \documentclass{article}
        \usepackage{hyperref}
        \usepackage{bookmark}
        \begin{document}
        \section{Example} ABC
        \subsection{Two} DEF
        \newpage\section{Second} GHI
        \end{document}
        """#
        try source.write(to: root.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
        let result = try Baren.compileProject(entry: "main.tex", root: root,
            texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: .pdfTeX)
        XCTAssertEqual(result.auxiliary.status, .stable)
        let items = try XCTUnwrap(result.document.pdfOutlines)
        XCTAssertEqual(items.map(\.title), ["Example", "Two", "Second"])
        XCTAssertEqual(items.map(\.target), ["section.1", "subsection.1.1", "section.2"])
        XCTAssertEqual(items.map(\.count), [-1, 0, 0])
    }

    func testFinalPDFReplayComparesLabelsInsteadOfInstallingThem() throws {
        let job = EngineJob(project: .memory(["main.tex": .text("")]),
                            fontProfile: .computerModern, engineProfile: .pdfTeX)
        job.io.entry = "main.tex"
        try job.installKernelConditionals()
        job.refs.openedDocumentAuxiliary = true
        job.io.files["main.aux"] = #"""
        \def\b@entry{One}
        \@newl@bel{b}{entry}{One}
        \if@tempswa\bad\fi
        \@setckpt{chapter}{\bad}
        \@newl@bel{b}{entry}{Two}
        \if@tempswa\pdfoutline goto name{a}{\b@entry}\fi
        """#
        try job.finishContents(finalAuxiliary: true)
        XCTAssertEqual(job.pdfResources.outlines.map(\.title), ["One"])
    }

    func testFailedFinalAuxiliaryInputDoesNotPublishPartialPDFOutlines() throws {
        let job = EngineJob(project: .memory(["main.tex": .text("")]),
                            fontProfile: .computerModern, engineProfile: .pdfTeX)
        try job.installKernelConditionals()
        job.refs.openedDocumentAuxiliary = true
        job.io.entry = "main.tex"
        job.io.files["main.aux"] = #"\pdfoutline goto name{a}{First}\pdfoutline goto page 1{Invalid}"#
        XCTAssertThrowsError(try job.finishContents(finalAuxiliary: true))
        XCTAssertTrue(job.pdfResources.outlines.isEmpty)
        XCTAssertTrue(job.pdfResources.namedDestinations.isEmpty)
        XCTAssertNil(job.pdfResources.header)
        job.io.files["main.aux"] = #"\pdfoutline goto name{b}{Second}"#
        try job.finishContents()
        XCTAssertTrue(job.pdfResources.outlines.isEmpty)
        let start = job.execution.count
        try job.finishContents(finalAuxiliary: true)
        XCTAssertEqual(job.pdfResources.outlines.map(\.target), ["b"])
        XCTAssertGreaterThan(job.execution.count, start)

        try job.spend(job.inputBudget.stepLimit - job.execution.count - 1)
        XCTAssertThrowsError(try job.finishContents(finalAuxiliary: true)) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"), "\($0)")
        }
        XCTAssertEqual(job.pdfResources.outlines.map(\.target), ["b"])
    }

    func testOutlineTracksImmediateChildrenAcrossDiscardedBoxesAndForwardPages() throws {
        let entries = #"""
        \let\bookmark\pdfoutline\def\dest{Hfootnote.1}
        \setbox0=\hbox{\bookmark goto name{\dest}count-2{A (B) C}}
        \def\dest{later}
        \bookmark goto name{\dest}count1{<FEFF03A9>}
        \bookmark goto name{\dest}{(Leaf)}
        \bookmark goto name{\dest}count0{end}
        \noindent \pdfdest name{Hfootnote.1}xyz\relax X\newpage\noindent Y\pdfdest name{later}xyz\relax
        """#
        for scale in [nil, 80, 137, 200] as [Int?] {
            let reader = scale.map { ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                marginsMM: .init(top: 8.125, right: 10.5, bottom: 7.25, left: 12.75), textScalePercent: $0) }
            let result = try compile(entries, reader: reader)
            let items = try XCTUnwrap(result.pdfOutlines)
            XCTAssertEqual(items.map(\.target), ["Hfootnote.1", "later", "later", "later"])
            XCTAssertEqual(items.map(\.title), ["A (B) C", "Ω", "Leaf", "end"])
            XCTAssertEqual(items.map(\.titleUTF16BE), [nil, true, nil, nil])
            XCTAssertEqual(items.map(\.count), [-2, 1, 0, 0])
            XCTAssertEqual(result.pages.count, 2)
            XCTAssertEqual(result.pdfXYZDestinations, true)
            XCTAssertEqual(try JSONDecoder().decode(PageDocument.self, from: Baren.json(result)).pdfOutlines, items)
        }
    }

    func testASCIITitleRetainsItsOriginalEncodingThroughCountCorrection() throws {
        let doc = try compile(target + #"""
        \pdfoutline goto name{Hfootnote.1}count-3{<FEFF0041>}
        \pdfoutline goto name{Hfootnote.1}{A}
        \pdfoutline goto name{Hfootnote.1}{\string\376\string\377\string\000A}
        Text
        """#)
        let entries = try XCTUnwrap(doc.pdfOutlines)
        XCTAssertEqual(entries.map(\.title), ["A", "A", "A"])
        XCTAssertEqual(entries.map(\.count), [-2, 0, 0])
        XCTAssertEqual(entries.map(\.titleUTF16BE), [true, nil, true])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Baren.json(doc)) as? [String: Any])
        let rows = try XCTUnwrap(object["pdfOutlines"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["titleUTF16BE"] as? Bool, true)
        XCTAssertNil(rows[1]["titleUTF16BE"])
        let legacy = try JSONDecoder().decode(PDFOutline.self,
            from: Data(#"{"target":"Hfootnote.1","title":"A","count":0}"#.utf8))
        XCTAssertEqual(legacy, entries[1])
    }

    func testFinalOutlineCountsFollowTheChildrenActuallyWritten() throws {
        let entry = #"\pdfoutline goto name{Hfootnote.1}count "#
        func entries(_ counts: [Int]) -> String {
            counts.enumerated().map { entry + String($0.element) + "{Mark \($0.offset)}" }.joined()
        }
        // Two bookmarks can name the same destination and both announce
        // its four children. The second then consumes all the leaves.
        for (declared, expected) in [
            ([-4, -4, 0, 0, 0, 0], [-1, -4, 0, 0, 0, 0]),
            ([3, 2, 0], [1, 1, 0]),
            ([1, -3, 0, 0], [1, -2, 0, 0]),
            ([-2, 0, 2, 0], [-2, 0, 1, 0]),
            ([2, 0, 1, 0, 0], [2, 0, 1, 0, 0]),
        ] {
            let doc = try compile(entries(declared) + #"\noindent "# + target + "X")
            let items = try XCTUnwrap(doc.pdfOutlines)
            XCTAssertEqual(items.map(\.count), expected)
            XCTAssertEqual(items.map(\.title), declared.indices.map { "Mark \($0)" })
            XCTAssertEqual(items.map(\.target), Array(repeating: "Hfootnote.1", count: declared.count))
        }
        XCTAssertThrowsError(try compile(entries([3, 1]) + #"\noindent "# + target + "X")) {
            XCTAssertTrue(String(describing: $0).contains("Incomplete PDF outline tree"), "\($0)")
        }
        // A missing destination doesn't hide a tree which is itself broken.
        XCTAssertThrowsError(try compile(entries([3]) + "X")) {
            XCTAssertTrue(String(describing: $0).contains("Incomplete PDF outline tree"), "\($0)")
        }
    }

    func testOutlineObjectReservationsAgreeWithCompressedAndPlainPDFs() throws {
        let entry = #"\pdfoutline goto name{Hfootnote.1}{T}"#
        let check = #"\setbox0=\hbox{"# + start + "X" + end + #"}\typeout{ID=\the\pdflastlink}\noindent "# + target + "Y"
        // pdfTeX writes the action and title immediately, sharing one
        // destination across all entries. Streams hold 100 objects each.
        for (n, compressed, number) in [(1, true, 6), (1, false, 5), (50, true, 153), (51, true, 157)] {
            let setup = compressed ? "" : #"\pdfobjcompresslevel=0 "#
            let result = try compile(setup + String(repeating: entry, count: n) + check)
            XCTAssertTrue(result.messages.contains("ID=\(number)"))
        }
    }

    func testOutlineReservesEachNamedDestinationOnce() throws {
        let doc = try compile(#"""
        \pdfobjcompresslevel=0
        \pdfoutline goto name{a}count-1{Parent}
        \pdfoutline goto name{b}{Child}
        \setbox0=\hbox{\pdfstartlink goto name{a}\relax B\pdfendlink}
        \typeout{ID=\the\pdflastlink}
        \noindent X\pdfdest name{a}xyz\relax Y\pdfdest name{b}xyz\relax
        """#)
        XCTAssertTrue(doc.messages.contains("ID=9"))
    }

    func testInvalidOutlinesFailInsteadOfDroppingTheActionOrItsTitle() throws {
        let valid = #"\pdfoutline goto name{Hfootnote.1}"#
        let text = #"\noindent "# + target + "Z"
        for code in [#"\pdfoutline attr{/C[1 0 0]}goto name{Hfootnote.1}{T}"#,
                     #"\pdfoutline goto page1{/Fit}{T}"#,
                     #"\pdfoutline user{a}{T}"#, valid + "count-1{T}", valid + "count65536{T}",
                     valid + "{<FEFFD800>}", valid + "{a) /Flag (b}", valid + "{(A)(B)}", valid + "{}",
                     String(repeating: valid + "count1{T}", count: 65) + valid + "{K}"] {
            XCTAssertThrowsError(try compile(code + text), code)
        }
        XCTAssertThrowsError(try compile(valid + "{T}X", profile: .dvi))
        XCTAssertNil(try compile("X").pdfOutlines)
    }

    // pdfTeX 1.40.29 ships both pages, reports each name as "referenced but
    // does not exist" and leaves the original GoTo action on every item.
    func testMissingDestinationDisablesOnlyItsLinksAndKeepsThePage() throws {
        func link(_ name: String, _ text: String) -> String {
            #"\pdfstartlink attr{/Border[0 0 1]/C[1 0 0]}goto name{\#(name)}\relax \#(text)\pdfendlink "#
        }
        let body = #"\noindent "# + link("lost", "One") + link("Hfootnote.1", "Two") + link("lost", "Three")
            + link("gone", "Four") + #"\par\newpage\noindent "# + target + "X"
        let complete = body + #"\pdfdest name{lost}xyz\relax\pdfdest name{gone}xyz\relax "#
        for scale in [nil, 137] as [Int?] {
            let reader = scale.map { ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                marginsMM: .init(top: 8.125, right: 10.5, bottom: 7.25, left: 12.75), textScalePercent: $0) }
            let doc = try compile(body, reader: reader), resolved = try compile(complete, reader: reader)
            let links = try XCTUnwrap(doc.pages.first?.pdfLinks)
            XCTAssertEqual(links.map(\.target), ["lost", "Hfootnote.1", "lost", "gone"])
            XCTAssertEqual(links.map(\.unresolved), [true, nil, true, true])
            XCTAssertEqual(doc.messages.filter { $0.contains("missing destination") },
                ["pdfTeX warning: 3 link(s) reference 2 missing destination(s). First target: lost"])
            // The mark is the only difference on the page from a complete manuscript.
            var page = try XCTUnwrap(doc.pages.first)
            for index in links.indices { page.pdfLinks?[index].unresolved = nil }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            XCTAssertEqual(try encoder.encode(page), try encoder.encode(XCTUnwrap(resolved.pages.first)))
            XCTAssertFalse(resolved.messages.contains { $0.contains("missing destination") })
            XCTAssertNil(try Baren.json(resolved).range(of: Data("unresolved".utf8)))
            let saved = try JSONDecoder().decode(PageDocument.self, from: Baren.json(doc))
            XCTAssertEqual(saved.pages.first?.pdfLinks, links)
        }
    }

    func testMissingBookmarkDestinationKeepsTheTreeAndItsTitle() throws {
        let doc = try compile(#"""
        \pdfoutline goto name{gone}count-3{<FEFF0041>}
        \pdfoutline goto name{Hfootnote.1}{B}
        \pdfoutline goto name{gone}{C}
        \noindent
        """# + target + "X")
        let items = try XCTUnwrap(doc.pdfOutlines)
        XCTAssertEqual(items.map(\.title), ["A", "B", "C"])
        XCTAssertEqual(items.map(\.target), ["gone", "Hfootnote.1", "gone"])
        XCTAssertEqual(items.map(\.count), [-2, 0, 0])
        XCTAssertEqual(items.map(\.titleUTF16BE), [true, nil, nil])
        XCTAssertEqual(items.map(\.unresolved), [true, nil, true])
        XCTAssertEqual(doc.messages.filter { $0.contains("missing destination") },
            ["pdfTeX warning: 2 bookmark(s) reference 1 missing destination(s). First target: gone"])
        XCTAssertEqual(try JSONDecoder().decode(PageDocument.self, from: Baren.json(doc)).pdfOutlines, items)
        let whole = try compile(#"\pdfoutline goto name{Hfootnote.1}{B}\noindent "# + target + "X")
        XCTAssertNil(try Baren.json(whole).range(of: Data("unresolved".utf8)))
        XCTAssertFalse(whole.messages.contains { $0.contains("missing destination") })
    }

    func testLinksAndBookmarksRequireTheActualDestinationBytes() throws {
        // U+212A is canonically equivalent to K, but a different PDF name.
        let doc = try compile(#"""
        \pdfoutline goto name{K}{T}\noindent\pdfstartlink goto name{K}\relax A\pdfendlink
        \pdfdest name{K}xyz\relax B
        """#)
        XCTAssertEqual(doc.pages.first?.pdfLinks?.map(\.unresolved), [nil])
        var other = doc
        let anchor = try XCTUnwrap(doc.pages.first?.anchors.first)
        other.pages[0].anchors = [PageAnchor(id: "\u{212A}", xSP: anchor.xSP, ySP: anchor.ySP)]
        try Baren.finishNavigation(&other)
        XCTAssertEqual(other.pages.first?.pdfLinks?.map(\.unresolved), [true])
        XCTAssertEqual(other.pdfOutlines?.map(\.unresolved), [true])
        XCTAssertEqual(other.messages.filter { $0.contains("missing destination") }.count, 2)
        other.pages[0].anchors.append(anchor)
        XCTAssertThrowsError(try Baren.finishNavigation(&other)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
        }
    }

    func testOnlyTheReturnedPassReportsAMissingDestination() throws {
        // The destination first exists on the second pass. Nothing from the
        // earlier pass remains in the messages or on the links.
        let source = #"""
        \documentclass{probe}
        \makeatletter
        \def\saved{0}
        \begin{document}
        \noindent \pdfstartlink goto name{late}\relax A\pdfendlink
        \ifnum\saved=0\relax\else\pdfdest name{late}xyz\relax\fi B
        \immediate\write\@auxout{\string\gdef\string\saved{1}}
        \end{document}
        """#
        func compile(_ limit: Int) throws -> CompilationOutput {
            try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                maxPasses: limit, fontProfile: .computerModern, engineProfile: .pdfTeX)
        }
        let first = try compile(1), final = try compile(5)
        XCTAssertEqual(first.auxiliary.status, .passLimit)
        XCTAssertEqual(first.document.pages.first?.pdfLinks?.map(\.unresolved), [true])
        XCTAssertTrue(first.document.messages.contains { $0.contains("1 missing destination(s)") })
        XCTAssertEqual(final.auxiliary.status, .stable)
        XCTAssertEqual(final.document.pages.first?.pdfLinks?.map(\.unresolved), [nil])
        XCTAssertFalse(final.document.messages.contains { $0.contains("missing destination") })
    }

    func testMissingDestinationDoesNotExcuseADuplicateOrAnInvalidName() throws {
        let missing = #"\noindent\pdfstartlink goto name{lost}\relax A\pdfendlink "#
        XCTAssertThrowsError(try compile(missing + target + "X" + target + "Y")) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
        }
        XCTAssertThrowsError(try compile(#"\noindent\pdfstartlink goto name{a b}\relax A\pdfendlink"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported PDF link destination name"), "\($0)")
        }
    }

    func testForwardDestinationUsesTheLineBoxAndTheExactGoToAction() throws {
        let document = try compile(#"\pdflinkmargin1pt\noindent ABC"# + start + "1" + end +
                                   #"Y\par\noindent "# + target + "X")
        let page = try XCTUnwrap(document.pages.first)
        let link = try XCTUnwrap(page.pdfLinks?.first)
        XCTAssertEqual(page.anchors.map(\.id), ["Hfootnote.1"])
        XCTAssertEqual(link.target, "Hfootnote.1")
        XCTAssertEqual(link.appearance.borderWidthBP, 0)
        XCTAssertEqual(link.appearance.highlight, "I")
        XCTAssertEqual(link.appearance.color, [1, 0, 0])
        XCTAssertTrue(page.rules.isEmpty)
        XCTAssertTrue(page.runs.allSatisfy { $0.link == nil })
        XCTAssertEqual(page.runs.map(\.text).joined(), "ABC1YX")
        // Original pdflatex annotation /Rect at three decimal places.
        let sheet = page.mediaHeightSP ?? page.heightSP
        let values = [PageCoordinateOrigin.texPosition(link.leftSP), sheet - PageCoordinateOrigin.texPosition(link.bottomSP),
                      PageCoordinateOrigin.texPosition(link.rightSP), sheet - PageCoordinateOrigin.texPosition(link.topSP)]
        XCTAssertEqual(values.map { ($0 * 100_000 + 3_289_088) / 6_578_176 }, [154496, 706129, 161470, 714929])
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(document))
        XCTAssertEqual(decoded.pages.first?.pdfLinks, [link])
        XCTAssertThrowsError(try document.classicDVI())
    }

    private func checkHyphenatedLink(_ text: String, width: Int, spelling: String, rectangles: [[Int64]],
                                      file: StaticString = #filePath, line: UInt = #line) throws {
        let setup = #"""
        \hyphenation{re-mark-able ef-fi-cient flow-er}
        \hsize=\#(width)pt\lefthyphenmin=2\righthyphenmin=3
        \pretolerance=-1\tolerance=10000\rightskip=0pt plus 45pt
        """#
        let doc = try compile(setup + target + #"\noindent "# + text + #"\par"#)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), spelling, file: file, line: line)
        let links = try XCTUnwrap(page.pdfLinks)
        XCTAssertEqual(links.map(\.target), Array(repeating: "Hfootnote.1", count: rectangles.count),
                       file: file, line: line)
        // pdfLaTeX /Rect with 10 pt Computer Modern, in thousandths of a bp.
        let sheet = page.mediaHeightSP ?? page.heightSP
        XCTAssertEqual(links.map { link in
            [PageCoordinateOrigin.texPosition(link.leftSP), sheet - PageCoordinateOrigin.texPosition(link.bottomSP),
             PageCoordinateOrigin.texPosition(link.rightSP), sheet - PageCoordinateOrigin.texPosition(link.topSP)]
                .map { ($0 * 100_000 + 3_289_088) / 6_578_176 }
        }, rectangles, file: file, line: line)
    }

    func testALinkStartingAfterGlueAllowsTheFirstWordToHyphenate() throws {
        try checkHyphenatedLink("X " + start + "remarkable essay" + end + "Y", width: 41,
                                spelling: "Xre-markableessayY", rectangles: [
            [145218, 707125, 174615, 713933], [133768, 695170, 174615, 702088], [133768, 681278, 156018, 690023]
        ])
    }

    func testALinkCoveringJustTheHyphenatedWordEndsBeforeFollowingGlue() throws {
        try checkHyphenatedLink("X " + start + "remarkable" + end + "{} essay Y", width: 52,
                                spelling: "Xremark-ableessayY", rectangles: [
            [144808, 707125, 185574, 714044], [133768, 693233, 151480, 702088]
        ])
    }

    func testALinkEndsAfterTheLigatureOrDifferentFontSuffix() throws {
        try checkHyphenatedLink("A " + start + "efficient" + end + "{} flower next sample.", width: 27,
                                spelling: "Aeffi-cientflowernextsam-ple.", rectangles: [
            [144563, 707125, 160667, 714044], [133768, 695170, 154524, 701824]
        ])
        try checkHyphenatedLink("X " + start + #"remarkable{\bfseries.}"# + end + "{} essay Y", width: 41,
                                spelling: "Xremark-able.essayY", rectangles: [
            [133768, 695170, 174615, 702088], [133768, 683215, 154662, 690133]
        ])
    }

    func testLinkBoundariesPreserveExpansionAndLineEdgeProtrusion() throws {
        let setup = #"""
        \pdflinkmargin=1pt \def\L{\pdfstartlink attr{/Border[0 0 0]}goto name{Hfootnote.1}\relax}\def\R{\pdfendlink}
        \hsize=33pt \parindent=0pt \spaceskip=3pt plus 50pt minus 10pt
        \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
        \parfillskip=0pt \pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2\relax
        """#
        // pdfLaTeX /Rect in thousandths of a bp. A packed box can
        // protrude, but the glyphs inside it must not be expanded again.
        for (text, rectangles) in [
            (#"A\break\L B.\R"#, [[132772, 694174, 144785, 702974]]),
            (#"\L A B.\R\break C"#, [[131527, 706129, 169634, 714929]]),
            (#"\L A\R B."#, [[131527, 706129, 141141, 714929]]),
            (#"A \L B.\R"#, [[157621, 706129, 169634, 714929]]),
            (#"\L A B.\break A B.\R"#, [[131527, 706129, 167641, 714929],
                                         [132772, 694174, 169634, 702974]]),
            (#"A \hbox{\L B.\R}"#, [[157817, 706129, 169634, 714929]]),
            (#"\hbox{\L A\R} B."#, [[131527, 706129, 140991, 714929]])
        ] as [(String, [[Int64]])] {
            let doc = try compile(setup + #"\noindent "# + text
                + #"\par\pdfprotrudechars=0 \pdfadjustspacing=0 \noindent"# + target + #"Z\par"#)
            let page = try XCTUnwrap(doc.pages.first)
            let links = try XCTUnwrap(page.pdfLinks)
            let sheet = page.mediaHeightSP ?? page.heightSP
            XCTAssertEqual(page.anchors.map(\.id), ["Hfootnote.1"])
            XCTAssertEqual(page.runs.first?.xSP, 8717599, text)
            XCTAssertEqual(links.map(\.target), Array(repeating: "Hfootnote.1", count: rectangles.count))
            XCTAssertEqual(links.map { link in
                [PageCoordinateOrigin.texPosition(link.leftSP), sheet - PageCoordinateOrigin.texPosition(link.bottomSP),
                 PageCoordinateOrigin.texPosition(link.rightSP), sheet - PageCoordinateOrigin.texPosition(link.topSP)]
                    .map { ($0 * 100_000 + 3_289_088) / 6_578_176 }
            }, rectangles, text)
        }
        XCTAssertThrowsError(try compile(setup + #"\noindent \L A B.\break C\par"# + target + "Z")) {
            XCTAssertTrue(String(describing: $0).contains("Unclosed PDF link"), String(describing: $0))
        }
    }

    func testRunningLinkUsesEachLineMeasureAndNotTheLastGlyphOrLeftSkip() throws {
        let text = #"\noindent X"# + start + #"AB\hfil\break CD"# + end + #"E\par\noindent "# + target + "X"
        for (setup, expected) in [
            (#"\hsize=89pt\pdflinkmargin1pt "#, [[9225504, 14697759, 8351691, 8930591],
                                                    [8733983, 9838994, 9138123, 9717023]]),
            (#"\hsize=103pt\leftskip=6pt\rightskip=7pt\pdflinkmargin0pt "#,
             [[9684256, 15549727, 8417227, 8865055], [8799519, 10166674, 9203659, 9651487]]),
            (#"\hsize=96pt\parshape 2 5pt 92pt 12pt 61pt\pdflinkmargin.75pt "#,
             [[9569568, 15205663, 8368075, 8914207], [9536799, 10609042, 9154507, 9700639]])
        ] as [(String, [[Int64]])] {
            let doc = try compile(setup + text)
            let page = try XCTUnwrap(doc.pages.first)
            let links = try XCTUnwrap(page.pdfLinks)
            XCTAssertEqual(links.map { [$0.leftSP, $0.rightSP, $0.topSP, $0.bottomSP] }, expected, setup)
            XCTAssertEqual(links.map(\.target), ["Hfootnote.1", "Hfootnote.1"])
            XCTAssertEqual(links.first?.appearance, links.last?.appearance)
            XCTAssertEqual(page.runs.map(\.text).joined(), "XABCDEX")
            XCTAssertTrue(page.rules.isEmpty)
        }
    }

    func testRunningLinkRebindsHeightAndSurvivesCopiedParagraphBoxes() throws {
        let content = #"\noindent X"# + start + #"A\hfil\break\vrule width1pt height23pt depth5pt C\hfil\break D"# + end + "E"
        let text = #"\pdflinkmargin1pt\setbox0=\vbox{\hsize=89pt "# + content +
                   #"\par}\noindent\copy0\box0\par\noindent "# + target + "X"
        for scale in [nil, 80, 113, 200] as [Int?] {
            let reader = scale.map { ReaderPageLayout(paperWidthMM: 210, paperHeightMM: 297,
                marginsMM: .init(top: 10.125, right: 8.5, bottom: 11.25, left: 15.75), textScalePercent: $0) }
            let doc = try compile(text, reader: reader)
            let links = try XCTUnwrap(doc.pages.first?.pdfLinks)
            XCTAssertEqual(links.count, 6)
            let pt = 65536.0 * Double(scale ?? 100) / 100
            for link in links.enumerated().filter({ $0.offset % 3 == 1 }).map(\.element) {
                XCTAssertEqual(Double(link.bottomSP - link.topSP), 30 * pt, accuracy: 1)
                XCTAssertEqual(Double(link.rightSP - link.leftSP), 91 * pt, accuracy: 1)
            }
        }
    }

    private func crossing(_ hook: String = "") throws -> PageDocument {
        let setup = #"""
        \makeatletter\def\ps@crossing{\def\@oddhead{\vrule width1pt height9pt depth2pt\hfil}
        \def\@oddfoot{\vrule width2pt height7pt depth3pt\hfil}
        \let\@evenhead\@oddhead\let\@evenfoot\@oddfoot}\pagestyle{crossing}
        \vsize=26pt\@colht=26pt\@colroom=26pt\textheight=26pt\hsize=90pt
        \clubpenalty=0\widowpenalty=0\pdflinkmargin=1pt
        """#
        return try compile(setup + hook + #"\noindent "# + target + "X" + start
            + #"A\hfil\break B\hfil\break C\hfil\break D"# + end + #"Y\par"#)
    }

    func testPageBreakContinuesTheParagraphLinkThroughBothLiveFields() throws {
        let doc = try crossing()
        XCTAssertEqual(doc.pages.count, 2)
        let first = try XCTUnwrap(doc.pages.first)
        let last = try XCTUnwrap(doc.pages.last)
        XCTAssertEqual(first.pdfLinks?.count, 3)
        XCTAssertEqual(last.pdfLinks?.count, 3)
        let foot = try XCTUnwrap(first.pdfLinks?.last)
        let head = try XCTUnwrap(last.pdfLinks?.first)
        let unit: Int64 = 65_536
        for (link, rule, height) in [(foot, first.rules.last, 10), (head, last.rules.first, 11)] {
            let box = try XCTUnwrap(rule)
            XCTAssertEqual(link.target, "Hfootnote.1")
            XCTAssertEqual(link.leftSP, box.xSP - unit)
            XCTAssertEqual(link.topSP, box.ySP - unit)
            XCTAssertEqual(link.bottomSP - link.topSP, Int64(height + 2) * unit)
            XCTAssertEqual(link.rightSP - link.leftSP, 347 * unit)
        }
    }

    func testCrossPageLinkUsesTheActualBaselineOfAnOverfullHeader() throws {
        let document = try crossing(#"\headheight=3pt"#)
        let page = try XCTUnwrap(document.pages.last)
        let rule = try XCTUnwrap(page.rules.first)
        let link = try XCTUnwrap(page.pdfLinks?.first)
        XCTAssertEqual(link.topSP, rule.ySP - 65_536)
    }

    func testChangedBoxNestingCannotReuseStandardContinuationGeometry() throws {
        XCTAssertThrowsError(try crossing(#"\def\color@hbox{}"#)) {
            XCTAssertTrue(String(describing: $0).contains("PDF link continuation"), String(describing: $0))
        }
    }

    func testNonpaintingPictureLayerContributesItsOwnContinuationRectangle() throws {
        let doc = try crossing(#"\AddToHook{shipout/background}{\relax}"#)
        let last = try XCTUnwrap(doc.pages.last)
        let links = try XCTUnwrap(last.pdfLinks)
        XCTAssertEqual(links.count, 4)
        let point = try XCTUnwrap(links.first)
        let origin = PageCoordinateOrigin.physicalOneInchSP - PageCoordinateOrigin.texOneInchSP
        XCTAssertEqual(point.target, "Hfootnote.1")
        XCTAssertEqual(point.leftSP, origin - 65_536)
        XCTAssertEqual(point.topSP, origin - 65_536)
        XCTAssertEqual(point.rightSP, origin + 65_536)
        XCTAssertEqual(point.bottomSP, origin + 65_536)
    }

    func testZeroMarginPictureContinuationIsRetainedButCannotBeClicked() throws {
        let doc = try crossing(#"\pdflinkmargin=0pt\AddToHook{shipout/background}{\relax}"#)
        let point = try XCTUnwrap(doc.pages.last?.pdfLinks?.first)
        XCTAssertEqual(point.zeroAreaContinuation, true)
        XCTAssertEqual(point.leftSP, point.rightSP)
        XCTAssertEqual(point.topSP, point.bottomSP)
    }

    func testHyperrefWrapperMovesContinuationToTheShiftedChildOfAPicture() throws {
        let dist = try ReferenceTeX.current.distribution()
        let driver = dist.appendingPathComponent("tex/latex/hyperref/hpdftex.def")
        guard FileManager.default.fileExists(atPath: driver.path) else {
            throw XCTSkip("The hyperref PDF driver is unavailable")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        func links(_ layer: String) throws -> [PDFLinkAnnotation] {
            let source = #"""
            \documentclass{article}\usepackage{hyperref}
            \AddToHook{shipout/background}{\#(layer)}
            \begin{document}
            \makeatletter\def\ps@crossing{\def\@oddhead{H\hfil}\def\@oddfoot{F\hfil}}\pagestyle{crossing}
            \vsize=26pt\@colht=26pt\@colroom=26pt\textheight=26pt\hsize=90pt
            \clubpenalty=0\widowpenalty=0\pdflinkmargin=2pt\hoffset=3pt\voffset=6pt
            \noindent\hypertarget{spot}{}X\hyperlink{spot}{A\hfil\break B\hfil\break C\hfil\break D}Y\par
            \end{document}
            """#
            try source.write(to: dir.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
            let doc = try Baren.compileProject(entry: "main.tex", root: dir, maxPasses: 1, texmf: dist,
                                              fontProfile: .computerModern, engineProfile: .pdfTeX).document
            return try XCTUnwrap(doc.pages.last?.pdfLinks)
        }
        XCTAssertEqual(try links(#"\relax"#).count, 3)
        let shifted = try links(#"\put(\hoffset-1in,\voffset-1in){}"#)
        XCTAssertEqual(shifted.count, 4)
        let first = try XCTUnwrap(shifted.first)
        XCTAssertEqual(first.target, "spot")
        let inch = PageCoordinateOrigin.physicalOneInchSP
        XCTAssertEqual(first.leftSP, inch - PageCoordinateOrigin.texOneInchSP + 65_536)
        XCTAssertEqual(first.topSP, inch - 2 * 65_536)
    }

    func testUnmeasuredShipoutLayersCannotDisappearBetweenLinkedLines() throws {
        for layer in ["background", "foreground"] {
            let hook = "\\AddToHook{shipout/\(layer)}{\\hbox{T}}"
            XCTAssertThrowsError(try crossing(hook)) {
                XCTAssertTrue(String(describing: $0).contains("\(layer) in a PDF link continuation"), String(describing: $0))
            }
        }
    }

    func testRunningLinksCannotSilentlySkipInterveningPageMaterial() throws {
        let small = #"\vsize=26pt\@colht=26pt\@colroom=26pt\textheight=26pt\hsize=90pt "#
        let content = #"\noindent AA"# + start + #"bb\hfil\break cc\hfil\break dd\hfil\break ee"# +
                      end + #"X\par\noindent "# + target + "X"
        XCTAssertThrowsError(try compile(#"\makeatletter"# + small + content)) {
            XCTAssertTrue(String(describing: $0).contains("PDF link across physical pages"), String(describing: $0))
        }
        XCTAssertThrowsError(try compile(#"\noindent "# + start + #"X\hfil\break Y"# + target)) {
            XCTAssertTrue(String(describing: $0).contains("Unclosed PDF link"))
        }
        for material in [#"\hbox{Z}"#, #"\hbox{\kern0pt}"#] {
            let adjusted = #"\setbox0=\vbox{\noindent A"# + start + #"B\vadjust{"# + material +
                           #"}\hfil\break C"# + end + #"X\par}\noindent\box0 "# + target + "Y"
            XCTAssertThrowsError(try compile(adjusted)) {
                XCTAssertTrue(String(describing: $0).contains("packed vertical adjustment"))
            }
        }
    }

    func testSavedBoxCopiesUseTheirEditedDimensionsAndTheShipoutMargin() throws {
        let document = try compile(#"\pdflinkmargin4pt\setbox0=\hbox{Y"# + start + "K" + end +
            #"Z}\ht0=11pt\dp0=7pt\noindent A\copy0 B\box0 C\pdflinkmargin1pt\par\noindent "# + target + "X")
        let page = try XCTUnwrap(document.pages.first)
        let links = try XCTUnwrap(page.pdfLinks)
        let glyphs = page.runs.filter { $0.text == "K" }
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(glyphs.count, 2)
        for (link, glyph) in zip(links, glyphs) {
            XCTAssertEqual(link.leftSP, glyph.xSP - 65536)
            XCTAssertEqual(link.rightSP, glyph.xSP + glyph.advanceSP + 65536)
            XCTAssertEqual(link.topSP, glyph.ySP - 12 * 65536)
            XCTAssertEqual(link.bottomSP, glyph.ySP + 8 * 65536)
        }
        let dropped = try compile(#"\setbox0=\hbox{"# + start + "X" + end + #"}\noindent Y"#)
        XCTAssertNil(dropped.pages.first?.pdfLinks)
    }

    func testGroupedMarginAndRaisedBoxRemainSeparateFromTheSurroundingLine() throws {
        let document = try compile(#"\pdflinkmargin1pt\noindent A\vrule width0pt height20pt depth5pt"# +
            #"{\pdflinkmargin7pt\raise3pt\hbox{"# + start + "D" + end + #"}}B\par\noindent "# + target + "X")
        let page = try XCTUnwrap(document.pages.first)
        let link = try XCTUnwrap(page.pdfLinks?.first)
        let glyph = try XCTUnwrap(page.runs.first { $0.text == "D" })
        XCTAssertEqual(link.leftSP, glyph.xSP - 65536)
        XCTAssertEqual(link.bottomSP, glyph.ySP + 65536)
        XCTAssertEqual(link.bottomSP - link.topSP, 578900)
    }

    func testOuterBoxHeightEditsDoNotResizeNestedAnnotations() throws {
        let doc = try compile(#"\pdflinkmargin1pt\setbox0=\hbox{A\hbox{"# + start + "K" + end +
                              #"}}\ht0=21pt\dp0=5pt\noindent\box0\par\noindent "# + target + "X")
        let page = try XCTUnwrap(doc.pages.first)
        let link = try XCTUnwrap(page.pdfLinks?.first)
        let glyph = try XCTUnwrap(page.runs.first { $0.text == "K" })
        XCTAssertEqual(link.bottomSP - link.topSP, 578900)
        XCTAssertEqual(link.bottomSP, glyph.ySP + 65536)
    }

    func testDistinctBoxesOnTheSameBaselineNeverMergeTheirHitAreas() {
        for input in [
            start + #"\hbox{X"# + end + "}",
            #"\hbox{"# + start + #"X}\hbox{X"# + end + "}",
            #"\setbox0=\hbox{"# + start + #"X}\box0 X"# + end
        ] {
            XCTAssertThrowsError(try compile(#"\noindent "# + input + target)) {
                XCTAssertTrue(String(describing: $0).contains("PDF link crosses"))
            }
        }
    }

    func testExpandedActionAndProfileVisibility() throws {
        let document = try compile(#"""
        \ifpdfprimitive\pdfstartlink\else\missing\fi
        \ifpdfprimitive\pdfendlink\else\missing\fi
        \def\style{/Border [0 0 1] /H /N /C[0 .5 1] /F 4}
        \def\action{goto name}\def\key{section*.3}
        \expandafter\let\expandafter\start\csname tex_pdfstartlink:D\endcsname
        \noindent A\start attr{\style}\action{\key} B\pdfendlink C\par
        \noindent\pdfdest name{\key}xyz\relax X
        """#)
        let link = try XCTUnwrap(document.pages.first?.pdfLinks?.first)
        XCTAssertEqual(link.target, "section*.3")
        XCTAssertEqual(link.appearance, .init(borderWidthBP: 1, highlight: "N", color: [0, 0.5, 1], flags: 4))
        XCTAssertNoThrow(try compile(#"\ifdefined\pdfstartlink\bad\fi\ifdefined\pdfendlink\bad\fi X"#, profile: .dvi))
    }

    func testLiteralURIActionsRemainDistinctFromLocalDestinations() throws {
        let input = #"""
        \def\open#1{\pdfstartlink attr{/H/I/Border[0 0 0]}user{/Subtype/Link/F 4/A<</Type/Action/S/URI/URI(#1)>>}\relax}
        \def\address{https://example.org/a(b)?item=2}
        \noindent\open{\address}Site\pdfendlink\par
        \noindent\open{editor@example.org}Mail\pdfendlink\par
        \noindent\open{mailto:editor@example.org}Address\pdfendlink\par
        \noindent\pdfstartlink goto name{here}\relax Local\pdfendlink\pdfdest name{here}xyz\relax
        """#
        for scale in [80, 113, 200] {
            let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                          marginsMM: .init(top: 12.125, right: 13.375, bottom: 19.5, left: 14.875),
                                          textScalePercent: scale)
            let doc = try compile(input, reader: reader)
            let links = doc.pages.flatMap { $0.pdfLinks ?? [] }
            XCTAssertEqual(links.map(\.target), ["", "", "", "here"])
            XCTAssertEqual(links.map(\.uri), ["https://example.org/a(b)?item=2", "editor@example.org",
                                             "mailto:editor@example.org", nil])
            for item in links.prefix(3) {
                XCTAssertEqual(item.appearance.flags, 4)
                XCTAssertEqual(item.appearance.borderWidthBP, 0)
                XCTAssertGreaterThan(item.rightSP, item.leftSP)
            }
            XCTAssertEqual(try JSONDecoder().decode([PDFLinkAnnotation].self, from: JSONEncoder().encode(links)), links)
        }
    }

    func testUserActionRequiresOneCompleteHyperrefDictionary() throws {
        let ok = "/Subtype/Link/A<</Type/Action/S/URI/URI(https://example.org/q)>>"
        let valid = try XCTUnwrap(PDFLinkAnnotation.uriAction(ok))
        XCTAssertFalse(valid.printFlag)
        XCTAssertEqual(valid.address, "https://example.org/q")
        let escaped = #"/Subtype /Link /A << /Type/Action /S /URI /URI(https://example.org/\050x\051) >>"#
        XCTAssertEqual(try PDFLinkAnnotation.uriAction(escaped)?.address, "https://example.org/(x)")
        for text in [ok + "/F 4", ok + ok, ok + "X", String(ok.dropLast()),
                     ok.replacingOccurrences(of: "/Type/Action", with: ""),
                     ok.replacingOccurrences(of: "/S/URI", with: "/S/Launch"),
                     ok.replacingOccurrences(of: ">>", with: "/IsMap true>>"),
                     ok.replacingOccurrences(of: ">>", with: "/Next<<>>>>")] {
            XCTAssertThrowsError(try compile(#"\noindent\pdfstartlink user{"# + text + #"}X\pdfendlink"#), text)
        }
        for address in ["", "file:///example", "relative", "user@a..b", "a@127.0.0.1", "https://example.org/%00",
                        "https://a:b@example.org", "https://example.org/a b", "https://example.org/" + String(repeating: "x", count: 1024)] {
            XCTAssertFalse(PDFLinkAnnotation.validURI(address), address)
        }
        let duplicate = "/Subtype/Link/F 4/A<</Type/Action/S/URI/URI(https://example.org/q)>>"
        XCTAssertThrowsError(try compile(#"\noindent\pdfstartlink attr{/F 4}user{"# + duplicate + #"}X\pdfendlink"#))
    }

    func testReaderScalesEachEdgeAtFractionalMargins() throws {
        for percent in [80, 113, 200] {
            let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                          marginsMM: .init(top: 12.125, right: 13.375, bottom: 19.5, left: 14.875),
                                          textScalePercent: percent)
            let doc = try compile(#"\pdflinkmargin1pt\noindent "# + target + start +
                                  #"\vrule width8pt height10pt depth2pt"# + end + "A", reader: reader)
            let page = try XCTUnwrap(doc.pages.first)
            let rule = try XCTUnwrap(page.rules.first)
            let link = try XCTUnwrap(page.pdfLinks?.first)
            let pt = Double(65536 * percent) / 100
            XCTAssertEqual(Double(rule.xSP - link.leftSP), pt, accuracy: 1)
            XCTAssertEqual(Double(rule.ySP - link.topSP), pt, accuracy: 1)
            XCTAssertEqual(Double(link.rightSP - link.leftSP), 10 * pt, accuracy: 1)
            XCTAssertEqual(Double(link.bottomSP - link.topSP), 14 * pt, accuracy: 1)
        }
    }

    func testUnpairedMissingAndUnsupportedOperationsCannotDisappear() {
        for invalid in [
            start + "X", end + "Y",
            start + "A" + start + "B" + end + end + target,
            start + #"A\par\noindent B"# + end + target,
            #"\pdfstartlink user{/Subtype/Link}X\pdfendlink"#,
            #"\pdfstartlink goto name{pages}\relax X\pdfendlink"#,
            #"\pdfstartlink goto name{Hfootnote.1} newwindow X\pdfendlink"# + target,
            #"\pdfstartlink width2pt goto name{Hfootnote.1}\relax X\pdfendlink"# + target
        ] { XCTAssertThrowsError(try compile(#"\noindent "# + invalid), invalid) }
        XCTAssertThrowsError(try compile(start + "X" + end + target))
        for style in ["/Border[0 0 0 0]", "/C[0 0 2]", "/H/I/H/N", "/F 0", "/AA<<>>", "/A<<>>", "/C[0 0 1e0]"] {
            XCTAssertThrowsError(try compile(#"\noindent\pdfstartlink attr{"# + style +
                #"}goto name{Hfootnote.1}\relax X"# + end + target), style)
        }
    }
}
