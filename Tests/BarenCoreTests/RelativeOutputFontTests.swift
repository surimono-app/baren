// The test class extends the LPPL kernel size update. See Notices/LaTeX-command-format.md.
import XCTest
@testable import BarenCore

final class RelativeOutputFontTests: XCTestCase {
    func testEveryBoxIndirectionReadsTheLiveRegisterAndBothHooks() {
        let job = EngineJob(project: .memory([:]))
        let register = EngineJob.everyVBoxRegister
        let empty = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil)
        let wrapper = ["before", "the", "storage", "after"].map { job.controlToken($0) }
        job.state.tokenLists[register] = wrapper
        job.state.definitions[.control("storage")] = .tokenRegister(45)
        job.state.definitions[.control("before")] = .macro(empty)
        job.state.definitions[.control("after")] = .macro(empty)
        XCTAssertTrue(job.hasEmptyBoxHook(register))
        job.state.tokenLists[45] = [job.controlToken("write")]
        XCTAssertFalse(job.hasEmptyBoxHook(register))
        job.state.tokenLists[45] = []
        for side in ["before", "after"] {
            let parameter = TeXMacro(prefix: [], delimiters: [[]], body: [], optionalFirst: nil)
            job.state.definitions[.control(side)] = .macro(parameter)
            XCTAssertFalse(job.hasEmptyBoxHook(register))
            job.state.definitions[.control(side)] = .macro(empty)
        }
        job.state.definitions[.control("the")] = .macro(empty)
        XCTAssertFalse(job.hasEmptyBoxHook(register))
    }

    private func compile(changing code: String = "", pageStyle: String = #"\pagestyle{empty}"#) throws -> PageDocument {
        let style = #"""
        \newdimen\bodyunit \bodyunit=10pt
        \def\leading{16zw/10}
        \def\spaceA{0pt plus .2zw minus 0pt}
        \def\spaceB{.25zw plus .25zw minus .125zw}
        \def\indentAmount{1zw}
        \ExplSyntaxOn
        \def\adjust{\tl_if_empty:VF\indentAmount
          {\dim_compare:nT{\parindent>0pt}{\setlength{\parindent}{\indentAmount}}}%
          \kanjiskip=\spaceA\ifdim\xkanjiskip>0pt\xkanjiskip=\spaceB\fi}
        \ExplSyntaxOff\makeatletter
        \def\set@fontsize#1#2#3{\baren@fontrequest{#1}{#2}{#3}%
          \def\size@update{%
            \baselineskip\f@baselineskip\relax
            \baselineskip\f@linespread\baselineskip
            \normalbaselineskip\baselineskip
            \setbox\strutbox\hbox{\vrule\@height.7\baselineskip
              \@depth.3\baselineskip\@width\z@}%
            \let\size@update\relax}%
          \expandafter\def\expandafter\size@update\expandafter{\size@update\adjust}}
        \def\@setfontsize#1#2#3{\ifx\protect\@typeset@protect\let\@currsize#1\fi
          \fontsize{#2}{#3}\selectfont}
        \def\normalsize{\@setfontsize\normalsize{\bodyunit}{\dimexpr\leading\relax}%
          \abovedisplayskip1.1\bodyunit\@plus.3\bodyunit\@minus.4\bodyunit
          \abovedisplayshortskip\z@\@plus.3\bodyunit
          \belowdisplayskip.9\bodyunit\@plus.3\bodyunit\@minus.4\bodyunit
          \belowdisplayshortskip\belowdisplayskip\let\@listi\@listI}
        \normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\#(pageStyle)
        """#
        let source = #"""
        \documentclass{probe}\makeatletter
        \begin{document}
        \kanjiskip=2pt\relax
        A\par\#(code)\newpage
        \typeout{RESULT=\the\kanjiskip}B\end{document}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": style],
                                 fontProfile: .computerModern, engineProfile: .upTeX)
    }

    func testTheLiveTailExecutesAfterTheStrutAndRestoresBothGlues() throws {
        let job = EngineJob(project: .memory([:]), fontProfile: .computerModern, engineProfile: .upTeX)
        try job.installKernelConditionals()
        let context = StandardOutputPageContext(StandardOutputTransition(penalty: nil, ships: true, writes: []),
                                                outputGroupDepth: 1, needsFirstMarkAlias: false)
        func tokens(_ source: String) throws -> [TeXToken] {
            try EngineJob.standardOutputFontSymbols(source).map { TeXToken(symbol: $0, point: job.point) }
        }
        job.state.autoMixedSpacing = true
        job.state.autoJapaneseSpacing = true
        job.storeGlue(.parameter("kanjiskip"), .init(widthSP: 2 * 65536), global: false)
        job.storeGlue(.parameter("xkanjiskip"), .init(widthSP: 4 * 65536), global: false)
        job.initializeJapaneseSpacing()
        let initial = job.japaneseSpacingParameters
        job.beginGroup(.semiSimple, semi: true)
        let update = #"""
        \baselineskip\f@baselineskip\relax
        \baselineskip\f@linespread\baselineskip
        \normalbaselineskip\baselineskip
        \setbox\strutbox\hbox{\vrule\@height.7\baselineskip\@depth.3\baselineskip\@width\z@}%
        \let\size@update\relax\adjust
        """#
        job.setTokenMacro("f@baselineskip", try tokens("16pt"))
        job.setTokenMacro("f@linespread", [])
        job.setTokenMacro("size@update", try tokens(update))
        job.setTokenMacro("adjust", try tokens(#"\kanjiskip=\spaceA\ifdim\xkanjiskip>0pt\xkanjiskip=\spaceB\fi"#))
        job.setTokenMacro("spaceA", try tokens("1pt"))
        job.setTokenMacro("spaceB", try tokens("3pt"))
        job.standardOutputPageContext = context
        context.executingSizeUpdate = .control("adjust")
        try job.scanArgument([]) {
            try job.updateSelectedFontSize()
            XCTAssertTrue(job.standardOutputRelax("size@update"))
            XCTAssertEqual(job.glue(.parameter("baselineskip")).widthSP, 16 * 65536)
            XCTAssertEqual(job.japaneseSpacingParameters, initial)
            while let token = try job.nextExpanded(ordinaryExecution: true) { try job.execute(token) }
        }
        XCTAssertEqual(job.japaneseSpacingParameters.betweenJapanese?.widthSP, 65536)
        XCTAssertEqual(job.japaneseSpacingParameters.betweenScripts?.widthSP, 3 * 65536)
        try job.endGroup(semi: true)
        XCTAssertEqual(job.japaneseSpacingParameters, initial)
        let changes = job.events.compactMap { event -> JapaneseSpacingParameters? in
            if case .japaneseSpacingParameters(let value) = event { return value }
            return nil
        }
        XCTAssertEqual(changes.map { $0.betweenScripts?.widthSP }, [4 * 65536, 3 * 65536, 4 * 65536])
    }

    func testRelativeSpacingUpdateIsLocalToThePageReset() throws {
        let document = try compile()
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertTrue(document.messages.contains("RESULT=2.0pt"))
    }

    func testRunningHeadSeesNormalSpacingBeforeTheBodyIsRestored() throws {
        let style = #"""
        \def\spaceA{1pt}
        \def\ps@headline{\def\@oddhead{\typeout{H=\the\kanjiskip}あいう\hfil}%
          \def\@evenhead{\@oddhead}\let\@oddfoot\@empty\let\@evenfoot\@empty}
        \pagestyle{headline}
        """#
        let output = try compile(pageStyle: style)
        XCTAssertEqual(output.pages.count, 2)
        XCTAssertEqual(output.messages.filter { $0.hasPrefix("H=") }, ["H=1.0pt", "H=1.0pt"])
        XCTAssertTrue(output.messages.contains("RESULT=2.0pt"))
        for page in output.pages {
            let head = page.runs.filter { "あいう".contains($0.text) }
            XCTAssertEqual(head.map(\.text), ["あ", "い", "う"])
            for (a, b) in zip(head, head.dropFirst()) {
                XCTAssertEqual(b.xSP - a.xSP - a.advanceSP, 65536)
            }
        }
    }

    func testCallbackChangesCannotBeHiddenByTheOutputReset() {
        for change in [
            #"\def\adjust{\global\count123=1}"#,
            #"\def\indentAmount{1zw\global\count122=1}"#,
            #"\ExplSyntaxOn\def\dim_compare:nT#1#2{}\ExplSyntaxOff"#,
            #"\def\spaceA{0pt\immediate\write16{not a length}}"#,
            #"\def\spaceB{.25zw\global\count124=1}"#,
            #"\def\leading{16zw/10\relax\global\count125=1}"#,
            #"\def\leading{16zw/0}"#
        ] {
            XCTAssertThrowsError(try compile(changing: change), change) { error in
                XCTAssertTrue(String(describing: error).contains("during standard page output"),
                              "\(change): \(error)")
            }
        }
    }
}
