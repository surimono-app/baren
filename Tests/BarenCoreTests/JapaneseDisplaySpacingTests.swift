import XCTest
@testable import BarenCore

final class JapaneseDisplaySpacingTests: XCTestCase {
    func testInterKanjiSpacingDoesNotAdvanceTheDisplayScan() throws {
        try check("日本", width: 90, skip: "8pt", short: true)
        try check("日本", width: 78, skip: "-8pt", short: false)
        try check("日本文", width: 110, skip: "10pt", short: true)
    }

    func testAutomaticFlexibilityIsNotAGlueNode() throws {
        for skip in ["1pt plus 1fil", "1pt plus 1fill", "8pt minus 2pt"] {
            try check("日本", width: 100, skip: skip, short: true)
        }
        try check(#"日\inhibitglue 本"#, width: 100, skip: "1pt plus 1fill", short: true)
    }

    func testHigherOrderKanjiSpacingRoundsEachGapIndependently() throws {
        // Positions relative to the first glyph in pLaTeX and upLaTeX DVI.
        // Sharing the rounding remainder moves the third glyph by 1sp.
        try check("日本語", width: 76, skip: "0pt plus 1fil", short: false,
                  steps: [.pTeX: [1_660_245, 1_660_245], .upTeX: [1_660_245, 1_660_245]])
        for order in ["fill", "filll"] {
            try check("日本文中", width: 90, skip: "2pt plus 1\(order)", short: false,
                      steps: [.pTeX: [1_755_881, 1_755_881, 1_755_881],
                              .upTeX: [1_747_627, 1_747_627, 1_747_627]])
        }
    }

    func testExplicitGlueAndPenaltiesSeparateTheCharacters() throws {
        for text in [#"日\hskip8pt 本"#, #"日\penalty0 本"#, #"日\penalty10000 本"#] {
            try check(text, width: 90, skip: "8pt", short: false)
        }
        for text in [#"日\hskip1pt plus1fill 本"#, #"日\penalty0 本"#] {
            try check(text, width: 100, skip: "1pt plus 1fill", short: false)
        }
    }

    func testOppositeKinsokuPenaltiesStillSeparateTheCharacters() throws {
        let opposite = #"\postbreakpenalty`日=100 \prebreakpenalty`本=-100\relax"#
        for skip in ["8pt", "0pt plus1fill"] {
            try check("日本", width: 90, skip: skip, short: false, setup: opposite)
            try check("日本", width: 90, skip: skip, short: true,
                      setup: #"\postbreakpenalty`日=0 \prebreakpenalty`本=0\relax"#)
        }
        // The first and third spaces share a remainder. The middle one
        // is implicit and does not consume it.
        try check("日本日本", width: 90, skip: "2pt plus1fill", short: false, setup: opposite,
                  steps: [.pTeX: [1_755_881, 1_755_881, 1_755_880],
                          .upTeX: [1_747_627, 1_747_627, 1_747_626]])
    }

    func testWidowPenaltyTurnsImplicitSpacingIntoAGlueNode() throws {
        for penalty in [0, 1000] {
            try check("日本国憲法前文", width: 202, skip: "0pt plus1fill", short: penalty == 0,
                      setup: #"\jcharwidowpenalty=\#(penalty)\relax"#)
        }
    }

    func testPenaltyPresenceIsIndependentOfTheCombinedValue() {
        func boundary(_ explicit: Int64?, _ post: Int, _ pre: Int) -> JapaneseParagraphBoundary {
            JapaneseParagraphBoundary(left: .boundary, right: .boundary,
                                      explicit: explicit, post: post, pre: pre,
                                      leftSealed: false, rightSealed: false, inhibited: false)
        }
        XCTAssertFalse(boundary(nil, 0, 0).hasPenaltyNode)
        XCTAssertTrue(boundary(0, 0, 0).hasPenaltyNode)
        XCTAssertTrue(boundary(nil, -20, 20).hasPenaltyNode)
        XCTAssertEqual(boundary(1, 2_147_483_647, -1).penalty, 2_147_483_647)
        XCTAssertEqual(boundary(nil, 2_147_483_647, 1).penalty, 2_147_483_648)
    }

    func testBoxBoundaryKeepsThePackedWidth() throws {
        try check(#"\hbox{日本}"#, width: 90, skip: "8pt", short: false)
        try check(#"\hbox{日}本"#, width: 100, skip: "1pt plus 1fill", short: false)
    }

    func testExplicitKernsAndAutomaticSpacingUseDifferentNodes() throws {
        try check(#"\kern5pt 日本"#, width: 100, skip: "0pt plus 1fill", short: true)
        try check(#"日本\kern5pt"#, width: 100, skip: "0pt plus 1fill", short: true)
    }

    func testMixedScriptGlueStillParticipatesInTheScan() throws {
        for text in ["A日", "日A", #"\hbox{A}日"#] {
            try check(text, width: 90, skip: "1pt plus 1fill", short: false, mixed: true)
        }
    }

    private func check(_ text: String, width: Int, skip: String, short: Bool, mixed: Bool = false,
                       setup: String = "", steps: [BarenEngineProfile: [Int64]] = [:],
                       file: StaticString = #filePath, line: UInt = #line) throws {
        // pLaTeX and upLaTeX use different JFM heights. Choosing the
        // short skips reduces the total height by 17pt on either engine.
        let fonts: [(BarenEngineProfile, String, Int)] = [
            (.pTeX, "min10", 3_655_328), (.upTeX, "upjisr-h", 3_722_444)
        ]
        let glue = mixed ? #"\xkanjiskip"# : #"\kanjiskip"#
        for (profile, face, normal) in fonts {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \begin{document}
            \font\F=cmr10\F
            \setbox0=\vbox{\hsize=\#(width)pt
            \parindent=0pt \parskip=0pt \baselineskip=12pt \lineskip=1pt \lineskiplimit=0pt
            \pretolerance=-1 \tolerance=10000 \spaceskip=3pt plus3pt minus2pt
            \abovedisplayskip=12pt \belowdisplayskip=12pt
            \abovedisplayshortskip=0pt \belowdisplayshortskip=7pt
            \jfont\J=\#(face) at 10pt\relax \J \#(glue)=\#(skip)\relax
            \#(setup)%
            \noindent \#(text)$$x$$Z\par}
            \message{BOX(\number\wd0,\number\ht0,\number\dp0)}\box0
            \end{document}
            """#
            let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                        fontProfile: .computerModern, engineProfile: profile)
            let height = normal - (short ? 17 * 65_536 : 0)
            XCTAssertEqual(doc.messages, ["BOX(\(width * 65_536),\(height),0)"], text, file: file, line: line)
            if let expected = steps[profile] {
                let x = doc.pages.flatMap(\.runs).compactMap { $0.japaneseFont == face ? $0.xSP : nil }
                XCTAssertEqual(x.count, text.count, text, file: file, line: line)
                XCTAssertEqual(zip(x.dropFirst(), x).map(-), expected, text, file: file, line: line)
            }
        }
    }
}
