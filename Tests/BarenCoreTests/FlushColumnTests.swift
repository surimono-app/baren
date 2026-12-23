import XCTest
@testable import BarenCore

final class FlushColumnTests: XCTestCase {
    private let pt: Int64 = 65_536

    func testLastPageUsesFreshTopskipAndRepacksEachSideIndependently() throws {
        let top = TeXGlue(widthSP: 10 * pt)
        let settings = FlushColumnSettings(topSkip: top, splitMaxDepth: 1_073_741_823, strutDepth: 3 * pt)
        var list: [VerticalBreak.Item] = [.glue(TeXGlue(widthSP: 3 * pt))]
        for n in 0..<4 {
            if n > 0 { list.append(.glue(TeXGlue(widthSP: 3 * pt, stretch: .init(amountSP: pt, order: 0)))) }
            list.append(.box(height: 7 * pt, depth: 2 * pt))
        }
        list.append(.glue(TeXGlue(widthSP: -2 * pt)))
        let split = try FlushColumnSplit.select(list, goal: 110 * pt, settings: settings)
        XCTAssertEqual(split.height, 23 * pt)
        var baselines: [Int64] = []
        var columns: [Bool] = []
        try split.positions(list) { _, right, y in
            baselines.append(y)
            columns.append(right)
        }
        XCTAssertEqual(columns, [false, false, true, true])
        XCTAssertEqual(baselines, [10 * pt, 23 * pt, 10 * pt, 23 * pt])
    }

    private func compile(_ body: String, package: String = "flushend", setup: String = "",
                         engine: BarenEngineProfile = .dvi, replay: Bool = false) throws -> PageDocument {
        let dist = try ReferenceTeX.current.distribution()
        let style = dist.appendingPathComponent("tex/latex/sttools/flushend.sty")
        guard let data = try? Data(contentsOf: style),
              DisplayCatalogDigest.sha256(data) == "b3529f122af87bc0e438c6e428bddc3bf8319a60c199d909f17e5ee35a7cbc42" else {
            throw XCTSkip("Requires the flushend 4.0 reference distribution")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = #"""
        \documentclass[twocolumn]{article}
        \usepackage{\#(package)}
        \pagestyle{empty}\textheight=110pt
        \makeatletter
        \begin{document}
        \#(setup)
        \#(body)
        \end{document}
        """#
        try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
        let doc = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: replay ? 2 : 1,
            texmf: dist, fontProfile: .computerModern, engineProfile: engine).document
        if replay {
            let packet = try Baren.portableProject(entry: "main.tex", root: root, texmf: dist,
                maxPasses: 2, fontProfile: .computerModern, engineProfile: engine)
            let result = try EngineJob(project: ProjectInputs(files: packet.files), fontProfile: .computerModern,
                                       engineProfile: engine, outputProduct: .events).run("main.tex")
            XCTAssertEqual(result.pageOutput.flushes.keys.sorted(), [0])
            var second = try ParagraphLayout.start(profile: .computerModern)
            let pages = try second.build(result).pages
            XCTAssertEqual(pages.map { $0.runs.map(\.xSP) }, doc.pages.map { $0.runs.map(\.xSP) })
            XCTAssertEqual(pages.map { $0.runs.map(\.ySP) }, doc.pages.map { $0.runs.map(\.ySP) })
            XCTAssertEqual(pages.map { $0.rules.map(\.heightSP) }, doc.pages.map { $0.rules.map(\.heightSP) })
            XCTAssertEqual(pages.map { $0.rules.map(\.fillRGB) }, doc.pages.map { $0.rules.map(\.fillRGB) })
        }
        return doc
    }

    private func rows(_ n: Int) -> String {
        (1...n).map { "\\noindent Row \($0) xyz\\par" }.joined(separator: "\n")
    }

    func testHeldLeftColumnRestoresDiscardedGlueAcrossTheOldBreak() throws {
        for package in ["flushend", "flushend,cuted", "cuted,flushend"] {
            let document = try compile(rows(12), package: package)
            XCTAssertEqual(document.pages.count, 1)
            let starts = document.pages.flatMap(\.runs).filter { $0.text == "R" }
            XCTAssertEqual(starts.map(\.xSP), Array(repeating: 4_736_287, count: 6) + Array(repeating: 20_432_159, count: 6))
            XCTAssertEqual(starts.map(\.ySP), [8_865_055, 9_664_594, 10_464_133, 11_263_673, 12_063_212, 12_862_751,
                                              8_865_055, 9_667_871, 10_470_687, 11_257_119, 12_059_935, 12_862_751])
        }
    }

    func testReplayingAPairRetainsTheOriginalColumnRuleHeight() throws {
        let colored = #"""
        \columnseprule=.4pt
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \def\default@color{rgb 1 0 0}
        """#
        for n in [4, 12] {
            let blue = rows(n).replacingOccurrences(of: "Row 1 ", with: #"\special{color push rgb 0 0 1}Row 1 "#)
                .replacingOccurrences(of: "Row \(n) xyz", with: "Row \(n) xyz" + #"\special{color pop}"#)
            let tinted = try compile(blue, setup: colored, replay: true)
            XCTAssertEqual(tinted.pages.flatMap(\.rules).map(\.fillRGB), [255])
            let doc = try compile(rows(n), setup: #"\columnseprule=.4pt"#, replay: true)
            let rule = try XCTUnwrap(doc.pages.first?.rules.first)
            XCTAssertEqual([rule.xSP, rule.ySP, rule.widthSP, rule.heightSP],
                           [20_091_372, 8_209_695, 26_214, 7_208_960])
        }
    }

    func testEmptyPartnerAndRaggedSwitchUseTheLiveDispatch() throws {
        let paired = try compile(rows(4))
        XCTAssertEqual(paired.pages.flatMap(\.runs).filter { $0.text == "R" }.map(\.xSP),
                       [4_736_287, 4_736_287, 20_432_159, 20_432_159])
        let plain = try compile(rows(4), setup: #"\raggedend"#)
        XCTAssertEqual(plain.pages.flatMap(\.runs).filter { $0.text == "R" }.map(\.xSP),
                       Array(repeating: 4_736_287, count: 4))
    }

    func testBothHalvesKeepDestinationsAndDeferredWritesOnce() throws {
        let doc = try compile(#"""
        \noindent A\pdfdest name{a}xyz\write16{PFX:A=\thepage}\par
        \noindent B\par
        \noindent C\pdfdest name{c}xyz\write16{PFX:C=\thepage}\par
        \noindent D\par
        """#, engine: .pdfTeX)
        let anchors = doc.pages.flatMap(\.anchors)
        XCTAssertEqual(anchors.map(\.id), ["a", "c"])
        XCTAssertEqual(anchors.map(\.ySP), [8_865_055, 8_865_055])
        XCTAssertGreaterThan(try XCTUnwrap(anchors.last).xSP, 20_432_159)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:A=1", "PFX:C=1"])
    }

    func testDiscardsContinuePastWritesEvenBeforeTheNextRowIsBuilt() throws {
        var body = (1...12).map { "\\noindent Row \($0) xyz\\par" }
        body.insert(#"\penalty-300\write16{PFX:mid}\vskip4pt\write16{PFX:late}\vskip5pt"#, at: 9)
        let doc = try compile(body.joined(separator: "\n"), setup: #"\columnseprule=.4pt"#, replay: true)
        let starts = doc.pages.flatMap(\.runs).filter { $0.text == "R" }
        XCTAssertEqual(starts.suffix(6).map(\.ySP),
                       [13_616_415, 8_865_055, 9_990_090, 11_366_346, 12_491_380, 13_616_415])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:mid", "PFX:late"])
    }

    func testFullRightColumnKeepsTheOriginalBreakAndRuleOnReplay() throws {
        let doc = try compile(rows(2) + #"\newpage"# + rows(9),
                              setup: #"\columnseprule=.4pt \parskip=.5pt plus1pt minus1pt"#, replay: true)
        let first = try XCTUnwrap(doc.pages.first)
        let starts = first.runs.filter { $0.text == "R" }
        XCTAssertEqual(starts.map(\.xSP), Array(repeating: 4_736_287, count: 2) + Array(repeating: 20_432_159, count: 9))
        XCTAssertEqual(starts.map(\.ySP), [8_865_055, 9_684_255, 8_865_055, 9_684_255, 10_503_455, 11_322_655,
                                          12_141_855, 12_961_055, 13_780_255, 14_599_455, 15_418_655])
        XCTAssertEqual(first.rules.map(\.heightSP), [110 * pt])
    }

    func testFootnoteInTheSecondColumnCannotDisappear() throws {
        XCTAssertThrowsError(try compile(rows(2) + #"\newpage\noindent X\footnote{note}\par"# + rows(2))) {
            XCTAssertTrue(String(describing: $0).lowercased().contains("final column"), "\($0)")
        }
    }

    func testChangedHelperHooksAndUnsupportedMaterialStop() throws {
        for setup in [#"\def\combine@columns@for@balance{\typeout{lost}}"#,
                      #"\atColsEnd{\hbox{lost}}"#, #"\atColsBreak{\write16{lost}}"#,
                      #"\showcolsendrule"#, #"\def\fmt@box@adds#1{#1#1}"#] {
            XCTAssertThrowsError(try compile(rows(12), setup: setup)) {
                XCTAssertTrue(String(describing: $0).contains("final column"), "\($0)")
            }
        }
        XCTAssertThrowsError(try compile(#"\noindent X\footnote{note}\par"# + rows(3))) {
            XCTAssertTrue(String(describing: $0).lowercased().contains("final column"), "\($0)")
        }
    }
}
