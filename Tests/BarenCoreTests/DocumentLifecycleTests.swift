import Foundation
import XCTest
@testable import BarenCore

final class DocumentLifecycleTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/document-lifecycle")
    }

    private func compare(_ name: String) throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        let source = try ArticleFixture.compactSource(at: fixtures.appendingPathComponent(name + ".tex"))
        let package = try String(contentsOf: fixtures.appendingPathComponent("lifecycle-probe.sty"), encoding: .utf8)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "lifecycle-probe.sty": package],
                                         fontProfile: .computerModern)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-") },
                       cases[name + ".tex"]?["trace"] as? [String], name)
    }

    func testDocumentSavesTheClubPenaltyForParagraphsAfterAHeading() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // latex snapshots the preamble after /before but before the
        // regular hook. The second paragraph restores that snapshot.
        let cases = [
            (217, "", 217, 217),
            (10000, "", 10000, 10000),
            (10000, #"\AddToHook{begindocument/before}{\clubpenalty=655\relax}"#, 655, 655),
            (10000, #"\AtBeginDocument{\clubpenalty=444\relax}"#, 10000, 444)
        ]
        for (initial, hook, saved, active) in cases {
            let source = #"""
            \documentclass{article}\makeatletter\pagestyle{empty}
            \clubpenalty=\#(initial) \textheight=62pt
            \def\report#1{\typeout{PFX:#1:\the\@clubpenalty/\the\clubpenalty}}
            \report{PRE}\#(hook)
            \AddToHook{begindocument/end}{\report{END}}
            \begin{document}\report{BEGIN}
            \section{Summary}
            One.\report{1}\par
            Two.\report{2}\par
            Three.\report{3} Third\\fourth\\fifth\\sixth\\seventh\\eighth.\par
            \report{AFTER}
            \end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            let doc = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: .dvi).document
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
                "PFX:PRE:150/\(initial)", "PFX:END:\(saved)/\(active)", "PFX:BEGIN:\(saved)/\(active)",
                "PFX:1:\(saved)/10000", "PFX:2:\(saved)/\(saved)", "PFX:3:\(saved)/\(saved)",
                "PFX:AFTER:\(saved)/\(saved)"
            ])
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(doc.pages.count, saved == 10000 ? 3 : 2)
            XCTAssertEqual(page.runs.map(\.text).joined(), saved == 10000
                           ? "1SummaryOne.Two." : "1SummaryOne.Two.Three.Third")
        }
    }

    func testDocumentClubRegisterExistsForBuiltInAndExternalClasses() throws {
        for name in ["baren", "probe"] {
            let source = #"""
            \documentclass{\#(name)}\makeatletter
            \clubpenalty=431\relax\begin{document}
            \typeout{PFX:\the\@clubpenalty}X
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: [
                "main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
            ], fontProfile: .computerModern)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:431"])
        }
    }

    func testEntryWrappersAndHooksUseOriginalOrder() throws { try compare("wrapper-order") }
    func testEntryAppendCanEmitMaterialBeforeTheBody() throws { try compare("wrapper-material") }
    func testEntryAliasAndLocalRedefinitionRetainTheirMeanings() throws { try compare("saved-entry") }
    func testSavedEntryMayRunDirectlyWithoutEnvironmentHooks() throws { try compare("direct-entry") }
    func testEndWrapperPreservesShipoutAndAuxHookScopes() throws { try compare("end-wrapper-order") }
    func testSavedEndTerminatesBeforeAppendedTokens() throws { try compare("direct-end") }
    func testPackageMayWrapBothEntryAndEnd() throws { try compare("package-wrapper") }
    func testEnvironmentHooksMayDefineAndWrapTheEntry() throws { try compare("hook-replacement") }
    func testOriginalEntryConsumesFollowingSpaces() throws { try compare("entry-ignorespaces") }
    func testAppendedMaterialRetainsItsFollowingSpace() throws { try compare("appended-tail-spaces") }
    func testReplacementEntryCanReadACallerArgument() throws { try compare("entry-argument") }

    func testPreviousTotalUsesThePriorAuxiliaryPassAndNotTheFolio() throws {
        let source = #"""
        \documentclass{baren}\makeatletter\pagestyle{empty}
        \def\see#1{\typeout{PFX:#1/\PreviousTotalPages/\@abspage@last}}
        \AtBeginDocument{\see{begin}}\AtEndDocument{\see{end}}
        \AddToHook{enddocument/afterlastpage}{\see{last}}
        \AddToHook{enddocument/afteraux}{\see{aux}}
        \begin{document}\setcounter{page}{8}A\clearpage B\clearpage\end{document}
        """#
        func run(_ passes: Int) throws -> CompilationOutput {
            try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], maxPasses: passes,
                                     fontProfile: .computerModern)
        }
        let first = try run(1)
        XCTAssertEqual(first.document.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:begin/0/1073741823", "PFX:end/0/1073741823", "PFX:last/0/3", "PFX:aux/0/2"
        ])
        XCTAssertEqual(first.auxiliary.files["main.aux"], "\\gdef \\@abspage@last{2}\n")
        let stable = try run(4)
        XCTAssertEqual(stable.auxiliary.status, .stable)
        XCTAssertEqual(stable.auxiliary.passes, 2)
        XCTAssertEqual(stable.document.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:begin/2/2", "PFX:end/2/2", "PFX:last/2/2", "PFX:aux/2/2"
        ])
    }

    func testUnobservedTotalsAndEmptyJobsDoNotWriteTheKernelRecord() throws {
        let ordinary = #"\documentclass{baren}\begin{document}A\end{document}"#
        for old in [nil, "\\gdef \\@abspage@last{7}\n"] {
            var files = ["main.tex": ordinary]
            files["main.aux"] = old
            let result = try Baren.compileProject(entry: "main.tex", files: files, maxPasses: 4)
            XCTAssertEqual(result.auxiliary.passes, 1)
            XCTAssertNil(result.auxiliary.files["main.aux"])
        }
        let empty = #"""
        \documentclass{baren}\makeatletter
        \AddToHook{enddocument/afteraux}{\typeout{PFX:zero/\PreviousTotalPages/\@abspage@last/\thetotalpages}}
        \begin{document}\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": empty], maxPasses: 4)
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:zero/0/1/0"])
        XCTAssertNil(result.auxiliary.files["main.aux"])
    }

    func testPreviousTotalObservedOnlyAfterAuxAndNoFiles() throws {
        for files in [true, false] {
            let input = #"""
            \documentclass{baren}\makeatletter\#(files ? "" : #"\nofiles"#)
            \AddToHook{enddocument/afteraux}{\typeout{PFX:\PreviousTotalPages}}
            \begin{document}A\end{document}
            """#
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": input],
                                                  maxPasses: 4, fontProfile: .computerModern)
            XCTAssertEqual(result.auxiliary.passes, files ? 2 : 1)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("PFX:") }, [files ? "PFX:1" : "PFX:0"])
            XCTAssertEqual(result.auxiliary.files["main.aux"] != nil, files)
        }
    }

    func testEndHookCanScanAndReplayTheCheckAndAuxiliaryGroup() throws {
        // A class can delimit its arguments by these literal controls in
        // the same input as the hook. A deferred callback hides the tokens.
        let patch = #"""
        \long\def\patch#1\@checkend#2\clearpage#3\endgroup{%
          \typeout{PFX:SCAN:#2}#1\@checkend{#2}%
          \typeout{PFX:BEFORE}\clearpage\typeout{PFX:FLUSHED}%
          #3\endgroup\typeout{PFX:RESTORED:\Shade}}
        """#
        let hooks = #"""
        \AddToHook{enddocument/afterlastpage}{\typeout{PFX:LAST:\Shade}}
        \AddToHook{enddocument/afteraux}{\def\Shade{A}\typeout{PFX:AUX:\Shade}}
        \AddToHook{enddocument/info}{\typeout{PFX:INFO:\Shade}}
        \AddToHook{enddocument/end}{\typeout{PFX:END:\Shade}}
        """#
        let check = #"\let\savedcheck\@checkend\def\@checkend#1{\typeout{PFX:CHECK:#1}\savedcheck{#1}}"#
        func messages(_ setup: String) throws -> [String] {
            let source = #"\documentclass{baren}\makeatletter\pagestyle{empty}\def\Shade{O}"# + setup
                + #"\begin{document}\noindent A\write16{PFX:WRITE:\Shade}\end{document}"#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A"])
            return doc.messages.filter { $0.hasPrefix("PFX:") }
        }
        let main = patch + #"\AtEndDocument{\patch}"#
        let before = ["PFX:SCAN:document", "PFX:CHECK:document", "PFX:BEFORE", "PFX:WRITE:O", "PFX:FLUSHED"]
        let after = ["PFX:LAST:O", "PFX:AUX:A", "PFX:INFO:A", "PFX:RESTORED:O", "PFX:END:O"]
        XCTAssertEqual(try messages(check), ["PFX:CHECK:document", "PFX:WRITE:O"])
        XCTAssertEqual(try messages(check + main), before + ["PFX:RESTORED:O"])
        XCTAssertEqual(try messages(check + main + hooks), before + after)
        XCTAssertEqual(try messages(check + patch + #"\AddToHookNext{enddocument}{\patch}"# + hooks), before + after)
        let late = #"\AtEndDocument{\AddToHook{enddocument/afterlastpage}{\typeout{PFX:LATE}}}"#
        XCTAssertEqual(try messages(check + late + main), before + ["PFX:LATE", "PFX:RESTORED:O"])

        // The saved auxiliary group may run while a class constructs an
        // output box. The hook after the group still sees the outer scope.
        let packed = #"""
        \long\def\packed#1\@checkend#2\clearpage#3\endgroup{%
          #1\@checkend{#2}\clearpage\typeout{PFX:FLUSHED}%
          \setbox4\vbox{\def\Shade{V}#3\endgroup\typeout{PFX:RESTORED:\Shade}}%
          \typeout{PFX:OUTER:\Shade}}
        \AtEndDocument{\packed}
        """#
        let packedBefore = ["PFX:CHECK:document", "PFX:WRITE:O", "PFX:FLUSHED"]
        XCTAssertEqual(try messages(check + packed), packedBefore +
                       ["PFX:RESTORED:V", "PFX:OUTER:O"])
        XCTAssertEqual(try messages(check + late + packed + hooks), packedBefore +
                       ["PFX:LAST:V", "PFX:LATE", "PFX:AUX:A", "PFX:INFO:A", "PFX:RESTORED:V",
                        "PFX:OUTER:O", "PFX:END:O"])

        // A class that replaces the auxiliary group does not run the
        // hooks inside that group. The hook following it still runs once.
        let replace = #"""
        \long\def\replace#1\@checkend#2\clearpage#3\endgroup{%
          #1\@checkend{#2}\clearpage\typeout{PFX:REPLACED}}
        \AtEndDocument{\replace}
        """#
        XCTAssertEqual(try messages(replace + hooks), ["PFX:WRITE:O", "PFX:REPLACED", "PFX:END:O"])
        XCTAssertThrowsError(try messages(#"\long\def\broken#1\missingboundary{}\AtEndDocument{\broken}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Incomplete delimited"), "\(error)")
        }
        XCTAssertThrowsError(try messages(#"\AtEndDocument{\def\@currenvir{other}}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Mismatched end environment"), "\(error)")
        }
    }

    func testInvalidLifecycleReplacementsStillDiagnose() throws {
        let expected = [
            "entry-replaced-empty": "Text before begin of document",
            "entry-undefined": "Undefined document entry macro",
            "entry-twice": "Command can be used only in the preamble",
            "end-nested-environment": "Unclosed environment: probeenv",
            "end-replaced-empty": "Document end macro returned without terminating document"
        ]
        for (name, diagnostic) in expected {
            let source = try ArticleFixture.compactSource(at: fixtures.appendingPathComponent("negative/" + name + ".tex"))
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }
}
