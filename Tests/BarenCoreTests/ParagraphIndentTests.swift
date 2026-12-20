import Foundation
import XCTest
@testable import BarenCore

final class ParagraphIndentTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private let sp: Int64 = 65_536

    private func fixture() throws -> [GlyphRun] {
        let dir = root.appendingPathComponent("Tests/Fixtures/paragraph-indent")
        var files: [String: String] = [:]
        for file in ["main.tex", "body.tex"] {
            files[file] = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
        }
        let doc = try Baren.compile(entry: "main.tex", files: files)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertTrue(doc.messages.isEmpty)
        return try XCTUnwrap(doc.pages.first).runs
    }

    func testRawNoindentKeepsEveryparAndTheSavedPrimitive() throws {
        // latex with article, parindent=17pt. H is supplied by everypar.
        let cases: [(String, String, [Int64])] = [
            (#"\RawNoindent A\par B\par"#, "HAHB", [0, 491_521, 1_114_112, 1_605_633]),
            (#"\setbox8=\vbox{\RawNoindent A\par B\par}\box8"#, "HAHB", [0, 491_521, 1_114_112, 1_605_633]),
            (#"\setbox8=\vbox{\RawNoindent A\par\RawNoindent B\par}\box8"#, "HAHB", [0, 491_521, 0, 491_521]),
            (#"\let\N\RawNoindent\def\noindent{X}\N A\par"#, "HA", [0, 491_521]),
            (#"\setbox8=\vbox{\everypar{}\begingroup\RawNoindent A\relax\endgroup}\box8"#, "A", [0])
        ]
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (body, expected, offsets) in cases {
                let source = #"""
                \documentclass{baren}\pagestyle{empty}\begin{document}
                \ifx\RawNoindent\noindent\bad\fi
                \parindent=17pt \parskip=0pt \hsize=85pt
                \everypar{H}\#(body)\everypar{}
                \end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text).joined(), expected, body)
                let start = try XCTUnwrap(runs.first).xSP
                XCTAssertEqual(runs.map { $0.xSP - start }, offsets, body)
            }
        }
    }

    func testParagraphBeginPrecedesTheSavedIndentAndLiveEverypar() throws {
        // Original latex and pdflatex, article with 17pt indent. A
        // measurement using RawNoindent cannot consume a next-use hook.
        let cases: [(String, String)] = [
            (#"\AddToHookNext{para/begin}{\ifhmode J\else N\fi}A\par B\par"#, "JHAHB"),
            (#"\AddToHook{para/begin}{K}\AddToHookNext{para/begin}{J}\noindent A\par B\par"#, "KJHAKHB"),
            (#"\AddToHookNext{para/begin}{\everypar{X}J}\indent A\par B\par"#, "JXAXB"),
            (#"\AddToHookNext{para/begin}{J}\RawNoindent R\par A\par"#, "HRJHA"),
            (#"\AddToHookNext{para/begin}{J}\setbox0=\vbox{\everypar{}\RawNoindent R\par}A\par"#, "JHA"),
            (#"\AddToHookNext{para/begin}{J}\ClearHookNext{para/begin}A\par"#, "HA"),
            (#"\AddToHook{para/begin}{K}\AddToHookNext{para/begin}{J}\RemoveFromHook{para/begin}[*]A\par"#, "HA"),
            (#"\AddToHookNext{para/begin}{\AddToHookNext{para/begin}{G}F}A\par B\par"#, "FHAGHB")
        ]
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (body, expected) in cases {
                let source = #"""
                \documentclass{baren}\pagestyle{empty}\begin{document}
                \parindent=17pt \everypar{H}\#(body)\everypar{}
                \end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                            fontProfile: .computerModern, engineProfile: profile)
                XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), expected, body)
            }
        }
    }

    func testParagraphBeginKeepsTheOldIndentBoxInsideAVerticalBox() throws {
        // The change to 8pt applies to B. The containing group restores
        // the original 17pt for C. K and H each have their own advance.
        let source = #"""
        \documentclass{baren}\pagestyle{empty}\begin{document}
        \parindent=17pt \everypar{H}
        \AddToHookNext{para/begin}{\parindent=8pt K}
        \setbox0=\vbox{A\par B\par}\box0\par C\par
        \everypar{}\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "KHAHBHC")
        let first = try XCTUnwrap(runs.first)
        XCTAssertEqual(runs.filter { $0.text == "H" }.map { $0.xSP - first.xSP },
                       [first.advanceSP + 17 * sp, 8 * sp, 17 * sp])
    }

    func testParagraphBeginEndsTextRunAndConsumesNextUseBeforeAnAccent() throws {
        // A void indent box still separates P from A and f from i.
        // The last paragraph would stop if the hook were still active.
        let source = #"""
        \documentclass{baren}\pagestyle{empty}\begin{document}
        \AddToHookNext{para/begin}{P}\noindent A\par
        \AddToHookNext{para/begin}{f}\noindent i\par
        \c{c}\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.prefix(4).map(\.text), ["P", "A", "f", "i"])
        let first = try XCTUnwrap(runs.first)
        XCTAssertEqual(try XCTUnwrap(runs.first { $0.text == "A" }).xSP, first.xSP + first.advanceSP)
    }

    func testParagraphBeginChangesFutureOuterIndentation() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}\begin{document}
        \parindent=17pt \AddToHookNext{para/begin}{\parindent=8pt K}
        A\par B\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        let runs = doc.pages.flatMap(\.runs)
        let first = try XCTUnwrap(runs.first)
        XCTAssertEqual(runs.map { $0.xSP - first.xSP }, [0, first.advanceSP + 17 * sp, 8 * sp])
    }

    func testParagraphBeginDoesNotSilentlySkipUnsupportedEntryOperations() {
        for (code, expected) in [
            (#"\AddToHookNext{para/begin}{P}\c{c}"#, "active para/begin hook"),
            (#"\AddToHook{para/begin}{\OmitIndent}A"#, "OmitIndent")
        ] {
            let source = #"\documentclass{baren}\begin{document}"# + code + #"\par\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                                   fontProfile: .computerModern)) { error in
                XCTAssertTrue(String(describing: error).contains(expected), "\(error)")
            }
        }
    }

    func testParagraphBeginRejectsVerticalReturn() {
        let source = #"""
        \documentclass{baren}\begin{document}
        \AddToHookNext{para/begin}{\par}A\end{document}
        """#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) { error in
            XCTAssertTrue(String(describing: error).contains("horizontal mode"), "\(error)")
        }
    }

    func testRawNoindentHasTheFormatWriteExpansion() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \ExplSyntaxOn\ifx\para_raw_noindent:\RawNoindent\else\bad\fi\ExplSyntaxOff
        \typeout{PFX:[\RawNoindent]}X\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertTrue(doc.messages.contains(#"PFX:[\msg_error:nn {latex2e}{raw-para}\tex_noindent:D ]"#), "\(doc.messages)")
        let edef = #"\documentclass{baren}\begin{document}\let\N\RawNoindent\edef\X{\N}X\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": edef], fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("RawNoindent in an expanded token list"), "\($0)")
        }
    }

    func testParagraphErrorInMathKeepsItsMessage() throws {
        let source = #"\documentclass{baren}\begin{document}$A\errmessage{bad entry}B$\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("bad entry"), "\($0)")
        }
    }

    func testRawNoindentRequiresVerticalMode() throws {
        for body in [#"A\RawNoindent B"#, #"\hbox{\RawNoindent A}"#, #"\vbox{\noindent A\RawNoindent B}"#, #"$A\RawNoindent B$"#] {
            let source = #"\documentclass{baren}\begin{document}\#(body)\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                                   fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains("RawNoindent requires vertical mode"), "\($0)")
            }
        }
    }

    func testEveryparSeesTheTwoKernelTokensBeforeLeavevmodeText() throws {
        // The hook can consume \unhbox and its register without eating the
        // first two tokens of the paragraph. A saved alias works the same way.
        let source = #"""
        \documentclass{baren}\makeatletter\pagestyle{empty}
        \let\go\leavevmode\def\canonical{\unhbox\voidb@x}
        \def\grab#1#2{\typeout{PFX:\string#1-\string#2}}
        \begin{document}
        \ifx\leavevmode\canonical\typeout{PFX:match}\fi
        \immediate\write16{PFX:write:\leavevmode Z}
        {\everypar{\grab}\leavevmode ABC\par
         \setbox4\vbox{\go DEF\par}\box4}
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:match", #"PFX:write:\unhbox \voidb@x Z"#,
                        #"PFX:\unhbox-\voidb@x"#, #"PFX:\unhbox-\voidb@x"#])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABCDEF")
    }

    func testLeavevmodeReadsItsBoxAtExecutionTime() throws {
        let source = #"""
        \documentclass{baren}\makeatletter\pagestyle{empty}
        \begin{document}
        {\chardef\voidb@x=34 \everypar{\setbox34=\hbox{Q}}\leavevmode A\par
         \ifvoid34\typeout{PFX:empty}\fi}
        {\def\unhbox#1{K}\leavevmode B\par}
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:empty"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "QAKB")
    }

    func testLeavevmodeInMathRequiresAVoidBox() throws {
        let start = #"\documentclass{baren}\makeatletter\pagestyle{empty}\begin{document}"#
        func compile(_ body: String) throws -> PageDocument {
            try Baren.compile(entry: "main.tex", files: ["main.tex": start + body + #"\end{document}"#],
                              fontProfile: .computerModern)
        }
        let doc = try compile(#"$a\mbox{b}\leavevmode c\unhcopy32 d$"#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "abcd")
        let display = try compile(#"\[a\leavevmode b\]"#)
        XCTAssertEqual(display.pages.flatMap(\.runs).map(\.text).joined(), "ab")
        let choice = try compile(#"$\mathchoice{\leavevmode a}{\leavevmode b}{c}{d}$"#)
        XCTAssertEqual(choice.pages.flatMap(\.runs).map(\.text).joined(), "b")

        // An empty hbox or vbox still has a nonvoid representation.
        for box in [#"\hbox{}"#, #"\hbox{X}"#, #"\vbox{}"#] {
            for command in [#"\unhbox32 "#, #"\unhcopy32 "#] {
                XCTAssertThrowsError(try compile(#"\setbox32"# + box + "$a" + command + "b$")) {
                    XCTAssertTrue(String(describing: $0).contains("nonvoid box in math mode"), "\($0)")
                }
            }
        }
    }

    func testAutomaticExplicitInlineAndScopedIndentation() throws {
        let runs = try fixture()
        XCTAssertEqual(runs.prefix(4).map(\.xSP), [30,25,34,30].map { $0*sp })
        let e = runs[4], fg = runs[5]
        XCTAssertEqual(fg.xSP - e.xSP - e.advanceSP, 5 * sp)
        // The assignment after H changes future indent boxes. H and I stay in the same word.
        XCTAssertEqual(runs[6].text, "HI")
        XCTAssertEqual(runs[6].xSP, 30 * sp)
        XCTAssertEqual(runs.last?.xSP, 22 * sp)
        XCTAssertTrue(runs.allSatisfy { !$0.text.isEmpty })
    }

    func testTheIndentBoxAffectsBreaksOnlyOnTheFirstLine() throws {
        let js = try fixture().filter { $0.text == "J" }
        XCTAssertEqual(js.count, 8)
        // At 32 pt, four words fit on one line with no indent. A 5 pt indent leaves room for three.
        XCTAssertEqual(js.map { $0.ySP - js[0].ySP }, [0,0,0,13,26,26,26,26].map { $0*sp })
        XCTAssertEqual([js[0].xSP,js[3].xSP,js[4].xSP], [30,25,25].map { $0*sp })
    }

    func testAllIndentSpecimenGlyphsMatchPdfTeX() throws {
        _ = try ReferenceTeX.current.pdfTeX()
        let oracle = Process()
        oracle.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        oracle.environment = ReferenceTeX.current.environment
        oracle.arguments = ["python3", root.appendingPathComponent("Tools/paragraph_indent_reference.py").path]
        let output = Pipe()
        oracle.standardOutput = output
        try oracle.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        oracle.waitUntilExit()
        XCTAssertEqual(oracle.terminationStatus, 0)
        let sampled = try JSONDecoder().decode([[Int64]].self, from: data)
        let tfm = root.appendingPathComponent("Sources/BarenCore/Resources/barenroman.tfm")
        let metrics = try TeXFontMetrics(data: Data(contentsOf: tfm))
        let runs = try fixture()
        let y0 = try XCTUnwrap(runs.first).ySP
        var origins: [[Int64]] = []
        for run in runs {
            var x = run.xSP - 25 * sp
            for code in run.text.utf8 {
                origins.append([x, run.ySP - y0])
                x += try XCTUnwrap(metrics.width(of: code, at: run.sizeSP))
            }
        }
        XCTAssertEqual(origins, sampled)
    }

    func testNewParagraphAndInlineIndentAfterADisplay() throws {
        let source = #"""
        \documentclass{baren}
        \parindent=7pt\abovedisplayshortskip=3pt
        \begin{document}A\[M\]B\par \indent C\[N\]\indent D\par E\end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text), ["A","B","C","D","E"])
        XCTAssertEqual(body.map(\.xSP), [32,25,32,32,32].map { $0*sp })
    }
}
