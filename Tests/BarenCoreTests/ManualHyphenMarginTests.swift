import XCTest
@testable import BarenCore
@testable import BarenParagraph

final class ManualHyphenMarginTests: XCTestCase {
    // latex (pdfTeX 1.40.29), article 10 pt. Record each row separately
    // and use the unadjusted X after the box as the horizontal origin.
    private func check(_ body: String, width: Int = 62, penalty: Int = 50, _ height: Int64,
                       _ lines: [(String, Int, [Int64])], depth: Int64 = 0, setup: String = "",
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\begin{document}
        \font\F=cmr10\relax \F
        \pdffontexpand\F 20 20 1 autoexpand\relax
        \baselineskip=12pt \parskip=0pt \parindent=0pt
        \lpcode\F65=100 \rpcode\F65=120 \lpcode\F66=120 \rpcode\F66=100
        \rpcode\F45=300 \rpcode\F46=200
        \hsize=\#(width)pt \spaceskip=3pt plus 2pt minus 1pt \parfillskip=0pt plus 1fil \rightskip=0pt
        \hyphenpenalty=\#(penalty) \pretolerance=100 \tolerance=500 \emergencystretch=3pt
        \pdfadjustspacing=2 \pdfprotrudechars=2
        \#(setup)
        \setbox0=\vbox{\noindent \#(body)\par}
        \message{BOX(\number\wd0,\number\ht0,\number\dp0)}\box0
        \pdfadjustspacing=0 \pdfprotrudechars=0 \noindent X\par\end{document}
        """#
        let cls = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["probe.cls": cls, "main.tex": source],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.messages, ["BOX(\(width * 65_536),\(height),\(depth))"], file: file, line: line)
            XCTAssertEqual(doc.pages.count, 1, file: file, line: line)
            let runs = try XCTUnwrap(doc.pages.first).runs
            let x = try XCTUnwrap(runs.last)
            XCTAssertEqual(x.text, "X")
            let rows = Dictionary(grouping: runs.dropLast(), by: \.ySP)
            XCTAssertEqual(rows.count, lines.count, file: file, line: line)
            for (y, expected) in zip(rows.keys.sorted(), lines) {
                let row = try XCTUnwrap(rows[y])
                XCTAssertEqual(row.map(\.text).joined(), expected.0, file: file, line: line)
                XCTAssertEqual(row.map { $0.xSP - x.xSP }, expected.2, file: file, line: line)
                XCTAssertTrue(row.allSatisfy { Int($0.horizontalPermille ?? 1000) == expected.1 }, file: file, line: line)
            }
        }
    }

    func testOnlyTakenHyphensSupplyInkAndCapacity() throws {
        try check(#"AA AA A\-AA AA AA."#, 1_234_260, [
            ("AAAAAAA", 1020, [-65536, 435815, 1286143, 1787494, 2637822, 3139173, 3640524]),
            ("AAAA.", 1000, [-65536, 425985, 1114114, 1605635, 2097156])
        ])
        try check(#"AA AB\-AB BB\-BA AA BB."#, 1_234_260, [
            ("AAABABBB-", 980, [-65536, 416155, 1080248, 1561939, 2016870, 2498561, 3135894, 3590825, 4045756]),
            ("BAAABB.", 1000, [-78643, 385572, 1073701, 1565222, 2253351, 2717566, 3181781])
        ])
    }

    func testSeveralPointsInTheSameWord() throws {
        try check(#"A\-B\-C\-D\-E A\-B\-C\-D\-E."#, width: 25, 2_807_124, [
            ("ABC-", 1020, [-65536, 435815, 909314, 1392096]),
            ("DEA-", 989, [0, 495116, 1132844, 1618958]),
            ("BCD-", 1020, [-78643, 394856, 877638, 1388273]),
            ("E.", 1000, [0, 446010])
        ])
    }

    func testForcedAndForbiddenHyphenPenalties() throws {
        let body = #"AB AB\-A AA\-A BB."#
        try check(body, penalty: -10000, 2_020_692, [
            ("ABAB-", 1020, [-65536, 435815, 3062168, 3563519, 4037018]),
            ("AAA-", 1020, [-65536, 3034316, 3535667, 4037018]),
            ("ABB.", 1000, [-65536, 622593, 1086808, 1551023])
        ])
        try check(body, penalty: 10000, 1_234_260, [
            ("ABABAAAA", 984, [-65536, 418121, 1070855, 1554512, 2011300, 2690904, 3174561, 3658218]),
            ("BB.", 1000, [-78643, 385572, 849787])
        ])
    }

    func testManualIndicesFollowHyphenationExceptionSplits() throws {
        let body = #"AA A\-B available hyphenation a\-b."#
        let setup = #"\pretolerance=-1 \tolerance=10000 \hyphenation{av-ail-able hy-phen-ation}"#
        try check(body, width: 64, 2_020_692, [
            ("AAA-", 1020, [-65536, 435815, 3666739, 4168090]),
            ("Bavailablehy-", 1020, [-78643, 665240, 981270, 1297665, 1631900, 1817586, 2003272,
                                     2337507, 2708879, 2894565, 3462119, 3815286, 4168090]),
            ("phenationab.", 1000, [0, 364090, 728180, 1019451, 1383541, 1711222, 1966085,
                                    2148130, 2475811, 3036509, 3364190, 3728280])
        ], depth: 127_431, setup: setup)
        try check(body, width: 34, 4_379_988, [
            ("AAA-", 1020, [-65536, 435815, 1700659, 2202010]),
            ("Bavail-", 1020, [-78643, 863978, 1180008, 1496403, 1830638, 2016324, 2202010]),
            ("ablehy-", 1020, [0, 334235, 705607, 891293, 1496039, 1849206, 2202010]),
            ("phen-", 1020, [0, 371372, 742744, 1039840, 1411212]),
            ("ationa-", 1020, [0, 334235, 594195, 779881, 1114116, 1867775, 2202010]),
            ("b.", 1000, [0, 364090])
        ], setup: setup)
    }

    func testPackOnlyExpansionAndScoredProtrusionWorkSeparately() throws {
        let text = #"BA B\-A A\-B AA A\-B A AA."#
        try check(text, width: 34, 2_807_124, [
            ("BABA", 1020, [0, 473499, 1253374, 1726873]),
            ("AB", 1020, [0, 501351]),
            ("AAAB", 1020, [0, 501351, 1253374, 1754725]),
            ("AAA.", 1000, [0, 688129, 1179650, 1671171])
        ], setup: #"\pretolerance=10000 \pdfadjustspacing=1 \pdfprotrudechars=0"#)
        try check(text, width: 34, 2_807_124, [
            ("BA", 1000, [-78643, 385572]),
            ("BAAB", 1000, [-78643, 385572, 1338024, 1829545]),
            ("AAAB", 1000, [-65536, 425985, 1338024, 1829545]),
            ("AAA.", 1000, [-65536, 622593, 1114114, 1605635])
        ], setup: #"\pretolerance=10000 \pdfadjustspacing=0 \pdfprotrudechars=2"#)
    }

    func testTakenHyphenIsExpandedOrProtrudesOnItsOwn() throws {
        let text = #"AB AB\-A AA\-A BB."#
        try check(text, penalty: -10000, 2_020_692, [
            ("ABAB-", 1020, [0, 501351, 2865560, 3366911, 3840410]),
            ("AAA-", 1020, [0, 2837708, 3339059, 3840410]),
            ("ABB.", 1000, [0, 688129, 1152344, 1616559])
        ], setup: #"\pdfadjustspacing=2 \pdfprotrudechars=0"#)
        try check(text, penalty: -10000, 2_020_692, [
            ("ABAB-", 1000, [-65536, 425985, 3085651, 3577172, 4041387]),
            ("AAA-", 1000, [-65536, 3058345, 3549866, 4041387]),
            ("ABB.", 1000, [-65536, 622593, 1086808, 1551023])
        ], setup: #"\pdfadjustspacing=0 \pdfprotrudechars=1"#)
    }

    func testPreBreakScoreDoesNotEnterUnbrokenPrefix() throws {
        let part = LineSegment(widthSP: 120, hyphenWidthSP: 15)
        let word = LineSegment(widthSP: 150)
        let cut = LineSpellingScore(margins: .init(leftSP: 0, rightSP: 5),
                                    capacity: .init(stretchSP: 30, shrinkSP: 0))
        let full = LineSpellingScore(margins: nil, capacity: .init(stretchSP: 10, shrinkSP: 0))
        let scores = try HyphenatedLineScores([word, part, word], stretchSteps: 10, shrinkSteps: 0,
                                              manual: [1: cut]) { _ in full }
        XCTAssertEqual(scores.residual(100, from: 0, to: 2, includeRight: true), 65)
        XCTAssertEqual(scores.residual(100, from: 1, to: 2, includeRight: true), 75)
        XCTAssertEqual(scores.residual(100, from: 0, to: 3, includeRight: true), 70)
        XCTAssertEqual(scores.residual(100, from: 1, to: 3, includeRight: true), 80)
        for index in [-1, 0, 2, 3] {
            XCTAssertThrowsError(try HyphenatedLineScores([word, part, word], stretchSteps: 10, shrinkSteps: 0,
                                                         manual: [index: cut]) { _ in full })
        }
    }
}
