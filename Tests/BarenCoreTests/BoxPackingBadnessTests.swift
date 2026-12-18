import Foundation
import XCTest
@testable import BarenCore

final class BoxPackingBadnessTests: XCTestCase {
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
            let referenceDocument: Document
        }
        let cases: [String: Case]
    }
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{empty}
    """#
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/box-packing-badness")
    }
    private func compile(_ name: String, reader: ReaderPageLayout? = nil, firstPageHeader: Bool = false,
                         initializingBackend: Bool = false) throws -> PageDocument {
        var source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        var files = ["probe.cls": initial + (firstPageHeader ? #"\AddToHook{shipout/firstpage}{\special{header=l3backend-dvips.pro}}"# : "")]
        if initializingBackend {
            source = source.replacingOccurrences(of: #"\begin{document}"#,
                with: #"\ExplSyntaxOn\sys_ensure_backend:\ExplSyntaxOff\begin{document}"#)
            files["l3backend-dvips.def"] = try String(contentsOf: fixtures.deletingLastPathComponent()
                .appendingPathComponent("expl-color-initialization/l3backend-dvips.def"), encoding: .utf8)
        }
        files["main.tex"] = source
        return try Baren.compileProject(entry: "main.tex", files: files,
            maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
    }

    func testPrimitiveIsReadOnlyAndAliasUsesTheCurrentObservation() throws {
        let source = #"\setbox0=\hbox to20pt{\kern10pt\hskip0pt plus20pt}\let\savedbadness\badness\count0=\savedbadness\ifnum\badness=12\message{BAD-NUMBER:\number\badness;\the\count0}\fi"#
        let complete = #"\documentclass{baren}\begin{document}"# + source + #"\end{document}"#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": complete])
        XCTAssertTrue(result.messages.contains("BAD-NUMBER:12;12"))
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}\badness=3\end{document}"#]))
    }

    func testObservationDoesNotLeakBetweenJobs() throws {
        let first = EngineJob(project: try ProjectInputs(files: [:]))
        first.lastBoxPacking = .known(12)
        let second = EngineJob(project: try ProjectInputs(files: [:]))
        XCTAssertEqual(try first.observedBoxPackingBadness(), 12)
        XCTAssertEqual(try second.observedBoxPackingBadness(), 0)
        let child = EngineJob(project: try ProjectInputs(files: [:]))
        child.inheritTeXState(from: first)
        XCTAssertEqual(try child.observedBoxPackingBadness(), 12)
        child.lastBoxPacking = .known(10000)
        XCTAssertEqual(try first.observedBoxPackingBadness(), 12)
    }

    func testSpreadRoundsAcrossGlueWithoutChangingTheRaisedNestedBox() throws {
        // Run offsets and first rule from the LaTeX article DVI, in sp.
        let cases: [(String, String, [Int64], Int64)] = [
            ("", "0/2084412/524288/0", [0, 491_521, 1_507_330, 2_102_617, 2_575_933], 1_114_114),
            ("spread1sp", "0/2084413/524288/0", [0, 491_521, 1_507_331, 2_102_618, 2_575_934], 1_114_114),
            ("spread-2sp", "0/2084410/524288/0", [0, 491_521, 1_507_329, 2_102_615, 2_575_931], 1_114_113),
            ("spread-4pt", "30/1822268/524288/0", [0, 491_521, 1_332_567, 1_840_473, 2_313_789], 1_026_733)
        ]
        for (width, trace, offsets, ruleX) in cases {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \begin{document}
            \setbox1=\hbox{\vrule width2pt height5pt depth1pt\kern2pt}
            \def\gap{\hskip2pt plus3pt minus2pt\relax}
            \setbox0=\hbox \#(width){A\gap\raise3pt\copy1\gap B\gap C}
            \edef\trace{\number\badness/\number\wd0/\number\ht0/\number\dp0}\typeout{BOX:\trace}
            \noindent X\copy0 Y\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BOX:") }, ["BOX:" + trace], width)
            let page = try XCTUnwrap(doc.pages.first)
            let origin = try XCTUnwrap(page.runs.first?.xSP)
            XCTAssertEqual(page.runs.map(\.text).joined(), "XABCY", width)
            XCTAssertEqual(page.runs.map { $0.xSP - origin }, offsets, width)
            XCTAssertEqual(page.rules.map { $0.xSP - origin }, [ruleX], width)
        }
    }

    func testUnknownPackingFailsUntilARealBoxReplacesIt() throws {
        let job = EngineJob(project: try ProjectInputs(files: [:]))
        job.lastBoxPacking = .unavailable("unmodeled math packing")
        XCTAssertThrowsError(try job.observedBoxPackingBadness()) { error in
            XCTAssertTrue(String(describing: error).contains("Box packing badness after unmodeled math packing is unsupported"))
        }
        let source = #"\documentclass{baren}\begin{document}\noindent $x$\setbox0=\hbox to20pt{\kern10pt\hskip0pt plus20pt}\typeout{NEW-PACK:\the\badness}\par\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertTrue(doc.messages.contains("NEW-PACK:12"))
    }

    func testFirstPageSpecialRepackagesTheActualVerticalList() throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let reference = try XCTUnwrap(expected.cases["custom-output.tex"])
        let document = try compile("custom-output.tex", firstPageHeader: true)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-PACK-BAD:") }, reference.trace)
        XCTAssertEqual(document.pages.count, reference.referenceDocument.pages.count)
    }

    func testInitializedBackendRepackagesTheActualFirstPage() throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let reference = try XCTUnwrap(expected.cases["custom-output.tex"])
        let document = try compile("custom-output.tex", initializingBackend: true)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-PACK-BAD:") }, reference.trace)
        XCTAssertEqual(document.dviHeaderFiles, ["l3backend-dvips.pro"])
    }

    func testUninitializedBackendCannotExposeStaleFirstPagePacking() throws {
        XCTAssertThrowsError(try compile("custom-output.tex")) { error in
            XCTAssertTrue(String(describing: error).contains("Box packing badness after uninitialized backend first-page packing is unsupported"))
        }
        let source = try String(contentsOf: fixtures.appendingPathComponent("custom-output.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            .replacingOccurrences(of: #"\typeout{BAREN-PACK-BAD:after-paragraph="#,
                with: #"\setbox0=\hbox to20pt{\kern10pt\hskip0pt plus20pt}\typeout{BAREN-PACK-BAD:after-paragraph="#)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial], fontProfile: .computerModern)
        XCTAssertTrue(document.messages.contains("BAREN-PACK-BAD:after-paragraph=12"))
        XCTAssertTrue(document.messages.contains("BAREN-PACK-BAD:after-newpage=12"))
    }

    func testCompletedFirstPageHookDoesNotInvalidateLaterPhysicalPages() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("custom-output.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            .replacingOccurrences(of: #"\begin{document}"#,
                with: #"\begin{document}\UseOneTimeHook{shipout/firstpage}"#)
            .replacingOccurrences(of: #"\typeout{BAREN-PACK-BAD:after-paragraph="#,
                with: #"\setbox0=\hbox to20pt{\kern10pt\hskip0pt plus20pt}\typeout{BAREN-PACK-BAD:after-paragraph="#)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial], fontProfile: .computerModern)
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertTrue(document.messages.contains("BAREN-PACK-BAD:after-paragraph=12"))
        XCTAssertTrue(document.messages.contains("BAREN-PACK-BAD:after-newpage=12"))
    }

    func testNullResetsTheObservationWithoutRepackingTheParagraph() throws {
        let source = #"\documentclass{baren}\begin{document}\noindent A\setbox0=\hbox to20pt{\kern10pt}\null\typeout{NULL-BAD:\the\badness}B\par\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertTrue(doc.messages.contains("NULL-BAD:0"))
    }

    func testFontSizeStrutPackingFollowsPendingBoxEndings() throws {
        let source = #"\documentclass{baren}\begin{document}\noindent\hbox to20pt{\kern10pt}\fontsize{11pt}{13pt}\selectfont\typeout{SIZE-BAD:\the\badness}A\par\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertTrue(doc.messages.contains("SIZE-BAD:0"))
    }

    func testMathMayReadTheBoxJustPackedInThisList() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \noindent A$u
        \setbox0=\hbox to20pt{\kern10pt\hskip0pt plus20pt}
        \ifnum\badness=12 \typeout{PACK-A:\the\badness}\fi
        \setbox2=\copy0\typeout{PACK-COPY:\the\badness}
        \setbox0=\hbox to20pt{$\setbox1=\hbox to2pt{\kern5pt}\typeout{PACK-INNER:\the\badness}x$\hfil}
        \typeout{PACK-B:\the\badness}
        \setbox0=\vbox to20pt{\kern10pt\vskip0pt plus20pt}
        \typeout{PACK-V:\the\badness}v$B\par
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PACK-") },
                       ["PACK-A:12", "PACK-COPY:12", "PACK-INNER:1000000", "PACK-B:0", "PACK-V:12"])
    }

    func testMathDoesNotClaimAnEarlierPackingAsItsOwn() throws {
        for body in [#"$x\typeout{BAD:\the\badness}$"#,
                     #"$x\setbox1=\copy0\typeout{BAD:\the\badness}$"#,
                     #"$\setbox1=\hbox{X}\setbox2=\hbox{$x\typeout{BAD:\the\badness}$}$"#] {
            let source = #"\documentclass{baren}\begin{document}\noindent A\setbox0=\hbox to20pt{\kern10pt}"#
                + body + #"B\par\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains("Box packing badness inside math is unsupported"), "\($0)")
            }
        }
    }

    func testMathBoxAtomsReplaceTheCurrentObservation() throws {
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\begin{document}
        \noindent A$\setbox0=\hbox to20pt{\kern10pt\hskip0pt plus20pt}
        \copy0\typeout{P:\the\badness}
        \raise2pt\hbox to2pt{\kern5pt}\typeout{P:\the\badness}
        \rule{1pt}{1pt}\typeout{P:\the\badness}
        \vcenter{\hbox{X}}\typeout{P:\the\badness}z$B\par
        \end{document}
        """#], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("P:") }, ["P:12", "P:1000000", "P:0", "P:0"])
    }

    func testArrayPacksCannotExposeThePreviousCellsBadness() throws {
        let pack = #"\setbox0=\hbox to20pt{\kern10pt\hskip0pt plus20pt}"#
        let watch = #"\typeout{P:\the\badness}"#
        for body in [#"\begin{array}{cc}"# + pack + "x&" + watch + #"y\end{array}"#,
                     #"\begin{array}{c}"# + pack + #"x\\"# + watch + #"y\end{array}"#,
                     pack + #"\begin{array}{c}x\end{array}"# + watch + "z"] {
            let source = #"\documentclass{baren}\begin{document}\noindent A$"# + body + #"$B\par\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains("Box packing badness inside math is unsupported"), "\($0)")
            }
        }
    }

    func testVerticalPackingFollowsPendingHorizontalBoxEndings() throws {
        let source = #"\documentclass{baren}\begin{document}\noindent\hbox to20pt{\kern10pt}\setbox0=\vbox{}\typeout{VPACK-BAD:\the\badness}A\par\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertTrue(doc.messages.contains("VPACK-BAD:0"))
    }

    func testLaTeXRuleRecordsItsRealNaturalBox() throws {
        let source = #"\documentclass{baren}\begin{document}\noindent\hbox to20pt{\kern10pt}\rule{1pt}{2pt}\typeout{RULE-BAD:\the\badness}A\par\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertTrue(doc.messages.contains("RULE-BAD:0"))
    }

    func testFloatAndColumnHeadingNaturalBoxesReplaceInnerPacking() throws {
        let figure = #"\newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}\newenvironment{figure}{\@float{figure}}{\end@float}"#
        let floatSource = #"\documentclass{probe}\begin{document}\noindent A\begin{figure}[h]\setbox0=\hbox to20pt{\kern10pt}\typeout{FLOAT-INNER:\the\badness}\end{figure}\typeout{FLOAT-AFTER:\the\badness}B\par\end{document}"#
        let float = try Baren.compile(entry: "main.tex", files: ["main.tex": floatSource, "probe.cls": initial + figure], fontProfile: .computerModern)
        XCTAssertTrue(float.messages.contains("FLOAT-INNER:10000"))
        XCTAssertTrue(float.messages.contains("FLOAT-AFTER:0"))
        let headingSource = #"\documentclass{probe}\begin{document}\twocolumn[{\setbox0=\hbox to20pt{\kern10pt}\typeout{HEADING-INNER:\the\badness}}]\typeout{HEADING-AFTER:\the\badness}\noindent A\par\end{document}"#
        let heading = try Baren.compile(entry: "main.tex", files: ["main.tex": headingSource, "probe.cls": initial], fontProfile: .computerModern)
        XCTAssertTrue(heading.messages.contains("HEADING-INNER:10000"))
        XCTAssertTrue(heading.messages.contains("HEADING-AFTER:0"))
    }

    func testStandardPageObservationIsAnExplicitBoundary() throws {
        let source = #"\documentclass{probe}\begin{document}\noindent A\newpage\typeout{BAD:\the\badness}\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial], fontProfile: .computerModern)) { error in
            XCTAssertTrue(String(describing: error).contains("Box packing badness after standard physical page packing is unsupported"))
        }
    }

    func testStandardFirstPageDeferredWriteDoesNotReadAStaleResetPack() throws {
        let source = #"\documentclass{probe}\AddToHook{shipout/firstpage}{\special{header=l3backend-dvips.pro}}\begin{document}\noindent A\write16{SHIP-BAD:\the\badness}\par\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial], fontProfile: .computerModern)) { error in
            XCTAssertTrue(String(describing: error).contains("Box packing badness after standard physical page packing is unsupported"))
        }
    }

    func testMathDoesNotReturnThePrecedingBoxesBadness() throws {
        let source = #"\documentclass{baren}\begin{document}\setbox0=\hbox to20pt{\kern10pt}\noindent $x$\typeout{BAD:\the\badness}\par\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) { error in
            XCTAssertTrue(String(describing: error).contains("Box packing badness after math or alignment packing is unsupported"))
        }
    }

    func testFullFixtureTraceAndDVIPositionsMatchThePinnedOriginal() throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        XCTAssertFalse(expected.cases.isEmpty)
        for name in ["horizontal.tex", "vertical.tex", "signed-orders.tex", "top-depth.tex", "scope-copy.tex", "split-order.tex", "paragraph.tex", "adjustment-and-nesting.tex"] {
            let reference = try XCTUnwrap(expected.cases[name])
            let document = try compile(name)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-PACK-BAD:") }, reference.trace, name)
            XCTAssertEqual(document.pages.count, reference.referenceDocument.pages.count, name)
            for (page, original) in zip(document.pages, reference.referenceDocument.pages) {
                XCTAssertEqual(page.widthSP, original.widthSP, name)
                XCTAssertEqual(page.heightSP, original.heightSP, name)
                XCTAssertEqual(page.runs.map {
                    Reference.Run(texFont: $0.texFont, texSlot: $0.texSlot.map(Int.init), sizeSP: $0.sizeSP,
                                  xSP: $0.xSP, ySP: $0.ySP, advanceSP: $0.advanceSP)
                }, original.runs, name)
                XCTAssertEqual(page.rules.map {
                    Reference.Rule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP)
                }, original.rules, name)
                XCTAssertEqual(page.paintOrder ?? page.runs.indices.map { PaintStep(kind: "run", index: $0) },
                               original.paintOrder, name)
                XCTAssertTrue(page.anchors.isEmpty, name)
            }
        }
    }
}
