import Foundation
import XCTest
@testable import BarenCore

final class FileConditionalBranchTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/file-conditionals")

    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
        let support = try String(contentsOf: fixtures.appendingPathComponent("exists.cfg"), encoding: .utf8)
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "exists.cfg": support])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-FILE:") }, expected.cases[name + ".tex"]?.trace)
    }

    func testFoundBranchDefinesParameterMacros() throws { try compare("found-parameters") }
    func testAbsentBranchDefinesParameterMacros() throws { try compare("absent-parameters") }
    func testSuccessBranchRunsBeforeReadingInput() throws { try compare("input-parameters") }
    func testNestedConditionalsRemoveOneParameterLevelEach() throws { try compare("nested-parameters") }
    func testLocalDefinitionsRestore() throws { try compare("local-restoration") }
    func testExplicitGlobalDefinitionsSurvive() throws { try compare("global-definition") }
    func testOnlyTheSelectedBranchIsValidated() throws { try compare("unselected-invalid") }
    func testSelectedBranchCanBeSavedAndCalled() throws { try compare("captured-branch") }
    func testLiteralParameterTokensArePreserved() throws { try compare("literal-parameter") }
    func testInitialFloatConditionalIsKnownWhenSkipping() throws { try compare("false-float-branch") }
    func testFloatConditionalHasOrdinaryLocalScope() throws { try compare("float-flag-scope") }

    func testConditionalLookupUsesLazyVirtualPathPrecedenceWithoutExecutingTheFile() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        {\ExplSyntaxOn
        \seq_put_right:Nn\l_file_search_path_seq{expl}
        \seq_put_right:Nn\l_file_search_path_seq{\unexpectedSequenceTail}
        \def\input@path{{fallback/}{\unexpectedInputTail}}
        \IfFileExists{direct.cfg}{\typeout{PATH=direct:\@filef@und}}{}
        \IfFileExists{choice.cfg}{\typeout{PATH=expl:\@filef@und}}{}
        \seq_clear:N\l_file_search_path_seq
        \IfFileExists{choice.cfg}{\typeout{PATH=latex:\@filef@und}}{}
        \ExplSyntaxOff}
        {\def\input@path{{not-there/}{fallback/}}%
        \IfFileExists{missing.cfg}{\typeout{PATH=unexpected}}{\typeout{PATH=missing}}}
        \makeatother\begin{document}X\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": source, "direct.cfg": #"\errmessage{A probe read direct.cfg}"#,
            "expl/choice.cfg": #"\errmessage{A probe read the expl path}"#,
            "fallback/choice.cfg": #"\errmessage{A probe read the fallback path}"#
        ])
        let trace = result.messages.filter { $0.hasPrefix("PATH=") }.map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        XCTAssertEqual(trace, [#"PATH=direct:"direct.cfg""#, #"PATH=expl:"expl/choice.cfg""#,
                               #"PATH=latex:"fallback/choice.cfg""#, "PATH=missing"])
    }

    func testConditionalInputReadsTheSelectedPathExactlyOnceInItsFileHookContext() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\tracepath#1{\typeout{PATH=#1:\CurrentFile|\CurrentFilePath|\CurrentFileUsed|\CurrentFilePathUsed}}
        {\def\input@path{{missing-first/}{chosen/}{\unexpectedInputTail}}%
         \AddToHook{file/entry.cfg/before}{\tracepath{before}}%
         \AddToHook{file/entry.cfg/after}{\tracepath{after}}%
         \InputIfFileExists{entry.cfg}{\tracepath{yes}}{\typeout{PATH=missing}}%
         \tracepath{return}}
        \makeatother\begin{document}X\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": source, "chosen/entry.cfg": #"\tracepath{body}"#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("PATH=") }, [
            "PATH=yes:entry.cfg|chosen|entry.cfg|chosen", "PATH=before:entry.cfg|chosen|entry.cfg|chosen",
            "PATH=body:entry.cfg|chosen|entry.cfg|chosen", "PATH=after:entry.cfg|chosen|entry.cfg|chosen",
            "PATH=return:|||"
        ])
    }

    func testConditionalSearchIgnoresIneligibleOptionalPrefixesButNotDirectRequests() throws {
        let fileManager = FileManager.default
        let owner = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = owner.appendingPathComponent("project")
        let local = root.appendingPathComponent("local")
        let outside = owner.appendingPathComponent("outside")
        defer { try? fileManager.removeItem(at: owner) }
        try fileManager.createDirectory(at: local, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        for name in ["selected.cfg", "outside-only.cfg"] {
            try Data(#"\errmessage{Outside file was executed}"#.utf8)
                .write(to: outside.appendingPathComponent(name))
        }
        try Data(#"\typeout{PATH=read-local}"#.utf8).write(to: local.appendingPathComponent("selected.cfg"))

        let header = #"""
        \documentclass{baren}\makeatletter
        \def\input@path{{../outside/}{/absolute/}{local/}}
        """#
        let footer = #"\makeatother\begin{document}X\end{document}"#
        let main = root.appendingPathComponent("main.tex")
        let exercise = #"""
        \InputIfFileExists{selected.cfg}{\typeout{PATH=found:\@filef@und}}{\typeout{PATH=unexpected}}
        \IfFileExists{outside-only.cfg}{\typeout{PATH=unexpected}}{\typeout{PATH=absent}}
        """#
        try Data([header, exercise, footer].joined(separator: "\n").utf8).write(to: main)
        let project = try ProjectInputs.sources(root: root, texmf: nil)
        let reads = InputDependencies()
        let measured = try Baren.compileProject(entry: "main.tex", project: .recording(project, reads), maxPasses: 1)
        let trace = measured.output.document.messages.filter { $0.hasPrefix("PATH=") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(trace, [#"PATH=found:"local/selected.cfg""#, "PATH=read-local", "PATH=absent"])
        XCTAssertTrue(reads.cacheable)
        XCTAssertTrue(reads.files.keys.contains("local/selected.cfg"))
        XCTAssertTrue(reads.files.keys.contains("local/outside-only.cfg"))
        XCTAssertFalse(reads.files.keys.contains { $0.contains("..") || $0.hasPrefix("/") })
        for name in ["../outside/selected.cfg", "/absolute/selected.cfg"] {
            try Data([header, #"\IfFileExists{"# + name + "}{}{}", footer].joined(separator: "\n").utf8).write(to: main)
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1)) {
                XCTAssertTrue(String(describing: $0).contains("Invalid project path: " + name))
            }
        }
    }

    func testConditionalSearchSkipsEmptyEntriesButKeepsExpl3SlashSpelling() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        {\ExplSyntaxOn
         \seq_put_right:Nn\l_file_search_path_seq{}
         \seq_put_right:Nn\l_file_search_path_seq{chosen}
         \IfFileExists{entry.cfg}{\typeout{PATH=expl:\@filef@und}}{\typeout{PATH=unexpected}}
         \seq_clear:N\l_file_search_path_seq
         \def\pathmacro{chosen/}
         \def\input@path{{}{\pathmacro}}
         \IfFileExists{entry.cfg}{\typeout{PATH=latex:\@filef@und}}{\typeout{PATH=unexpected}}
         \ExplSyntaxOff}
        \makeatother\begin{document}X\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "chosen/entry.cfg": ""])
        let trace = result.messages.filter { $0.hasPrefix("PATH=") }.map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        XCTAssertEqual(trace, [#"PATH=expl:"chosen/entry.cfg""#, #"PATH=latex:"chosen//entry.cfg""#])
    }

    func testExplicitConditionalsUseExpandedUnquotedNamesForProbeHookAndRead() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\input@path{{one/}}
        \def\name{"report one.cfg"}
        \AddToHook{file/entry.tex/before}{\typeout{SEL:hook}}
        \IfFileExists{\name}{\typeout{SEL:probe:\@filef@und;}}{\errmessage{miss}}
        \afterassignment\relax
        \InputIfFileExists{ "report one.cfg" }{\typeout{SEL:load:\@filef@und;}}{\errmessage{miss}}
        \InputIfFileExists{en"tr"y}{}{\errmessage{miss}}
        \InputIfFileExists{""entry""}{}{\errmessage{miss}}
        \InputIfFileExists{tail }{}{\errmessage{miss}}
        \IfFileExists{"absent"}{\errmessage{literal quotes}}{\typeout{SEL:miss}}
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": source, "one/report one.cfg": #"\typeout{SEL:report}"#,
                "entry.tex": #"\typeout{SEL:entry}"#, #""absent""#: "",
                "tail.tex": #"\errmessage{trimmed too far}"#, "tail .tex": #"\typeout{SEL:tail}"#
            ], engineProfile: profile)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("SEL:") }, [
                #"SEL:probe:"one/report one.cfg" ;"#, #"SEL:load:"one/report one.cfg" ;"#, "SEL:report",
                "SEL:hook", "SEL:entry", "SEL:hook", "SEL:entry", "SEL:tail", "SEL:miss"
            ])
        }
    }

    func testConditionalQuotesCannotBypassPathChecksOrEscapeProjectScope() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let source = #"""
            \documentclass{baren}\makeatletter
            \def\input@path{{one/}}
            \InputIfFileExists{"./entry"}{}{\typeout{SEL:miss}}
            \makeatother\begin{document}X\end{document}
            """#
            let result = try Baren.compileProject(entry: "main.tex", files: [
                "main.tex": source, "entry.tex": #"\errmessage{distribution leak}"#,
                "one/entry.tex": #"\errmessage{path leak}"#
            ], byteFiles: [:], distributionFiles: ["entry.tex"], maxPasses: 1, engineProfile: profile)
            XCTAssertTrue(result.document.messages.contains("SEL:miss"))
            for name in [#""../entry""#, #""/entry""#, "\"\"", #"."."/entry"#] {
                let input = #"\IfFileExists{\#(name)}{}{}X"#
                XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
                    "main.tex": input, "entry.tex": "", ".tex": ""
                ], engineProfile: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains("Invalid project path:"))
                }
            }
            for name in [#""entry"#, #"entry""#, #""entry"""#] {
                let input = #"\InputIfFileExists{\#(name)}{}{}X"#
                XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
                    "main.tex": input, name: "", "entry.tex": ""
                ], engineProfile: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains("Unbalanced quotes in conditional filename"))
                }
            }
        }
    }

    func testConditionalQuoteRemovalCannotShortenAnOverBudgetRequest() throws {
        let exact = String(repeating: "x", count: 1_022)
        let longer = exact + "y"
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": #"\IfFileExists{"\#(exact)"}{\typeout{SEL:found}}{\errmessage{miss}}X"#, exact: ""
            ], engineProfile: profile)
            XCTAssertTrue(result.messages.contains("SEL:found"))
            let request = "\"" + longer + "\""
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": #"\IfFileExists{\#(request)}{}{}X"#, longer: ""
            ], engineProfile: profile)) { error in
                XCTAssertEqual((error as? BarenError)?.description, "Invalid project path: " + request)
            }
        }
    }

    func testLegacyConditionalsKeepLiteralQuoteSpelling() throws {
        for profile in [BarenEngineProfile.standard, .pTeX, .upTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": #"\InputIfFileExists{"entry"}{}{\errmessage{miss}}X"#,
                #""entry""#: #"\typeout{SEL:literal}"#, "entry.tex": #"\typeout{SEL:unquoted}"#
            ], engineProfile: profile)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("SEL:") }, ["SEL:literal"])
        }
    }

    func testExplicitConditionalPathsUnquoteOnlyAfterExpansionAndSlashSelection() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (prefix, reported) in [
                (#""one"/"#, "one/"), (#""one/""#, "one//"), (#"o"n"e/"#, "one/"),
                (#""\prefix""#, "one//"), (#""one two"/"#, "one two/"), (#""one two/""#, "one two//")
            ] {
                let source = #"""
                \documentclass{baren}\makeatletter
                \def\prefix{one/}\def\input@path{{\#(prefix)}{\unexpectedPath}}
                \IfFileExists{entry.cfg}{\typeout{PQ:probe:\@filef@und;}}{\errmessage{miss}}
                \InputIfFileExists{entry.cfg}{}{\errmessage{miss}}
                \makeatother\begin{document}X\end{document}
                """#
                let directory = String(reported.dropLast(reported.hasSuffix("//") ? 2 : 1))
                let actual = directory + "/entry.cfg.tex"
                let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                    "main.tex": source,
                    actual: #"\typeout{PQ:read:\CurrentFilePath|\CurrentFile}"#,
                    #""one"/entry.cfg"#: #"\errmessage{literal path}"#
                ], engineProfile: profile)
                XCTAssertEqual(result.inputs, ["main.tex", actual])
                XCTAssertEqual(result.messages.filter { $0.hasPrefix("PQ:") }, [
                    "PQ:probe:\"\(reported)entry.cfg\" ;", "PQ:read:\(reported.dropLast())|entry.cfg"
                ])
            }
        }
    }

    func testConditionalPrefixQuotesOnlyDiagnoseAMatchingSearchEntry() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let source = #"""
            \documentclass{baren}\makeatletter
            \ExplSyntaxOn
            \seq_put_right:Nn\l_file_search_path_seq{"missing/}
            \seq_put_right:Nn\l_file_search_path_seq{"one"/}
            \ExplSyntaxOff
            \def\input@path{{two/}}
            \InputIfFileExists{entry}{}{\errmessage{miss}}
            \makeatother\begin{document}X\end{document}
            """#
            var files = ["main.tex": source, "one/entry.tex": "", "two/entry.tex": ""]
            let hit = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(hit.inputs, ["main.tex", "one/entry.tex"])
            files["missing/entry.tex"] = ""
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Unbalanced quotes in conditional filename"))
            }
        }
    }

    func testConditionalPathPrefixesRetainBudgetScopeAndLegacyLiterals() throws {
        let name = String(repeating: "x", count: 1_015) + ".cfg"
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\input@path{{"../"}{"/"}{"./"}{"one"/}{two/}}
        \InputIfFileExists{\#(name)}{}{\errmessage{miss}}
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": source, "one/" + name: "", "two/" + name: ""
            ], engineProfile: profile)
            XCTAssertEqual(result.inputs, ["main.tex", "two/" + name])

            let scoped = #"""
            \documentclass{baren}\makeatletter
            \def\input@path{{"./hidden"/}{fallback/}}
            \InputIfFileExists{entry.cfg}{}{\errmessage{miss}}
            \makeatother\begin{document}X\end{document}
            """#
            let build = try Baren.compileProject(entry: "main.tex", files: [
                "main.tex": scoped, "hidden/entry.cfg.tex": #"\errmessage{distribution leak}"#,
                "fallback/entry.cfg": ""
            ], byteFiles: [:], distributionFiles: ["hidden/entry.cfg.tex"], maxPasses: 1, engineProfile: profile)
            XCTAssertEqual(build.document.inputs, ["main.tex", "fallback/entry.cfg"])
        }
        for profile in [BarenEngineProfile.standard, .pTeX, .upTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": #"\makeatletter\def\input@path{{"one"/}}\InputIfFileExists{entry.cfg}{}{\errmessage{miss}}X"#,
                #""one"/entry.cfg"#: "", "one/entry.cfg": #"\errmessage{wrong path}"#
            ], engineProfile: profile)
            XCTAssertEqual(result.inputs, ["main.tex", #""one"/entry.cfg"#])
        }
    }

    func testConditionalLeadingSpacePrefixOnlyRechecksTheSelectedSpelling() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\input@path{{" one"/}{two/}}
        \InputIfFileExists{entry.cfg}{}{\typeout{PQ:missing}}
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            var files = ["main.tex": source, " one/entry.cfg.tex": "", "two/entry.cfg": ""]
            let miss = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(miss.inputs, ["main.tex"])
            XCTAssertTrue(miss.messages.contains("PQ:missing"))
            files["two/one/entry.cfg.tex"] = ""
            let hit = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(hit.inputs, ["main.tex", "two/one/entry.cfg.tex"])
        }
    }

    func testConditionalTrailingSpaceRechecksOnlyTheSpellingChosenByLaTeX() throws {
        // Real latex and pdflatex first try the space before the implicit
        // .tex, then normalize the selected pathname for the final check.
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let cases: [(String, [String], String?)] = [
                ("one", ["entry.tex"], "entry.tex"),
                ("one", ["entry.tex", "one/entry .tex"], "one/entry .tex"),
                ("one", ["one/entry.tex", "one/entry .tex"], "one/entry .tex"),
                ("one.dir", ["one.dir/entry.tex", "one.dir/entry .tex"], "one.dir/entry.tex"),
                ("one.dir", ["one.dir/entry .tex", "two/entry.tex"], nil),
                ("one.dir", ["one.dir/entry .tex", "two/one.dir/entry.tex"], "two/one.dir/entry.tex"),
                ("one", ["one/entry ", "two/entry.tex"], nil),
                ("one", ["one/entry ", "two/one/entry.tex"], "two/one/entry.tex")
            ]
            for (prefix, choices, expected) in cases {
                let source = #"""
                \documentclass{baren}\makeatletter
                \def\input@path{{"\#(prefix)"/}{two/}}
                \IfFileExists{"entry "}{\typeout{SP:probe:\@filef@und;}}{\typeout{SP:missing}}
                \InputIfFileExists{entry }{\typeout{SP:load:\@filef@und;}}{\typeout{SP:no}}
                \makeatother\begin{document}X\end{document}
                """#
                var files = ["main.tex": source]
                for path in choices { files[path] = #"\typeout{SP:body:\CurrentFile}"# }
                let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
                let trace = result.messages.filter { $0.hasPrefix("SP:") }
                if let expected {
                    XCTAssertEqual(result.inputs, ["main.tex", expected], "\(choices)")
                    XCTAssertEqual(trace, [
                        "SP:probe:\"\(expected)\" ;", "SP:load:\"\(expected)\" ;",
                        "SP:body:" + String(try XCTUnwrap(expected.split(separator: "/").last))
                    ], "\(choices)")
                } else {
                    XCTAssertEqual(result.inputs, ["main.tex"], "\(choices)")
                    XCTAssertEqual(trace, ["SP:missing", "SP:no"], "\(choices)")
                }
            }
        }
    }

    func testConditionalFinalRecheckDistinguishesReportedAndReadPaths() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\input@path{{"one"/}}
        \let\saveList\@addtofilelist
        \def\@addtofilelist#1{\typeout{SP:list:#1;}\saveList{#1}}
        \InputIfFileExists{"entry "}{\typeout{SP:quoted:\@filef@und;}}{\errmessage{miss}}
        \InputIfFileExists{entry }{\typeout{SP:bare:\@filef@und;}}{\errmessage{miss}}
        \let\@addtofilelist\saveList
        \def\input@path{{" one"/}{" two"/}{last/}}
        \InputIfFileExists{raw}{}{\errmessage{miss}}
        \IfFileExists{more.cfg}{\typeout{SP:final:\@filef@und;}}{\errmessage{miss}}
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            var files = [
                "main.tex": source, "one/entry.tex": #"\typeout{SP:read:\CurrentFilePath|\CurrentFile}"#,
                " one/raw": "", " two/one/raw": "",
                "last/two/one/raw": #"\typeout{SP:chain:\CurrentFilePath|\CurrentFile}"#,
                " one/more.cfg": "", " two/one/more.cfg": ""
            ]
            let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("SP:") }, [
                #"SP:quoted:""one"/entry.tex" ;"#, #"SP:list:"one"/entry.tex;"#, "SP:read:one|entry.tex",
                #"SP:bare:"one/entry.tex" ;"#, "SP:list:one/entry.tex;", "SP:read:one|entry.tex",
                "SP:chain:last/two/one|raw", #"SP:final:"" two"/one/more.cfg" ;"#
            ])
            // TeX cannot load that nested quoted spelling as a single
            // filename. Do not silently run the file with the space.
            files["main.tex"] = #"""
            \makeatletter\def\input@path{{" one"/}{" two"/}}
            \InputIfFileExists{more.cfg}{}{\errmessage{miss}}X
            """#
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Nested quoted conditional input"))
            }
        }
    }

    func testNestedBranchKeepsOuterQuotedSelectionForListingAndRead() throws {
        // latex and pdflatex list and read the inner file before the outer one.
        let source = #"""
        \documentclass{baren}\makeatletter
        \let\saveList\@addtofilelist
        \def\@addtofilelist#1{\typeout{SEL:list:#1;}\saveList{#1}}
        \def\input@path{{"one"/}}
        \InputIfFileExists{"entry "}{%
          \def\input@path{{"two"/}}%
          \InputIfFileExists{"entry "}{\typeout{SEL:inner:\@filef@und;}}{\errmessage{inner miss}}%
        }{\errmessage{outer miss}}
        \let\@addtofilelist\saveList
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let leaf = #"\typeout{SEL:read:\CurrentFilePath|\CurrentFile}"#
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": source, "one/entry.tex": leaf, "two/entry.tex": leaf
            ], engineProfile: profile)
            XCTAssertEqual(result.inputs, ["main.tex", "two/entry.tex", "one/entry.tex"])
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("SEL:") }, [
                #"SEL:inner:""two"/entry.tex" ;"#,
                #"SEL:list:"two"/entry.tex;"#, "SEL:read:two|entry.tex",
                #"SEL:list:"one"/entry.tex;"#, "SEL:read:one|entry.tex"
            ])
        }
    }

    func testConditionalSpaceRechecksDoNotTrimInvalidOrLegacyRequestsIntoHits() throws {
        for profile in [BarenEngineProfile.standard, .pTeX, .upTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": #"\InputIfFileExists{entry }{\errmessage{wrong file}}{}X"#,
                "entry.tex": ""
            ], engineProfile: profile)
            XCTAssertEqual(result.inputs, ["main.tex"])
        }
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let overBudget = String(repeating: "x", count: 1_024) + " "
            for name in [overBudget, "../entry "] {
                XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
                    "main.tex": #"\IfFileExists{\#(name)}{}{}X"#
                ], engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("Invalid project path"))
                }
            }
        }
    }

    func testExplicitDottedConditionalsKeepLogicalNameButReadPhysicalSource() throws {
        // TeX Live latex and pdflatex both report entry.cfg, even when the
        // physical source selected by the engine is entry.cfg.tex.
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (request, paths, reported, physical) in [
                ("entry.cfg", ["entry.cfg", "entry.cfg.tex"], "entry.cfg", "entry.cfg.tex"),
                ("./entry.cfg", ["entry.cfg.tex"], "./entry.cfg", "entry.cfg.tex"),
                (#""entry.cfg""#, ["one/entry.cfg.tex"], "one/entry.cfg", "one/entry.cfg.tex"),
                ("entry.cfg", ["entry.cfg", "one/entry.cfg.tex"], "entry.cfg", "entry.cfg"),
                ("entry.cfg", ["one/entry.cfg", "two/entry.cfg.tex"], "one/entry.cfg", "one/entry.cfg")
            ] {
                let source = #"""
                \documentclass{baren}\makeatletter
                \def\input@path{{one/}{two/}}
                \AddToHook{file/entry.cfg/before}{\typeout{SEL:hook:\CurrentFile}}
                \AddToHook{file/entry.cfg.tex/before}{\errmessage{physical hook}}
                \IfFileExists{\#(request)}{\typeout{SEL:probe:\@filef@und;}}{\errmessage{miss}}
                \InputIfFileExists{\#(request)}{\typeout{SEL:load:\@filef@und;}}{\errmessage{miss}}
                \makeatother\begin{document}X\end{document}
                """#
                var files = ["main.tex": source]
                for path in paths { files[path] = #"\typeout{SEL:body:\#(path):\CurrentFile}"# }
                let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
                XCTAssertEqual(result.inputs, ["main.tex", physical])
                XCTAssertEqual(result.messages.filter { $0.hasPrefix("SEL:") }, [
                    "SEL:probe:\"\(reported)\" ;", "SEL:load:\"\(reported)\" ;", "SEL:hook:entry.cfg",
                    "SEL:body:\(physical):entry.cfg"
                ])
            }
        }
    }

    func testExplicitConditionalPhysicalReadRunsAfterBranchAndFileHook() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for name in ["entry.cfg", "entry"] {
                for inHook in [false, true] {
                    let source = #"""
                    \documentclass{baren}\makeatletter\newwrite\out
                    \def\update{\immediate\openout\out=\#(name).tex\relax
                      \immediate\write\out{\string\typeout{SEL:created}}\immediate\closeout\out}
                    \AddToHook{file/\#(name)/before}{\typeout{SEL:hook:\CurrentFile}\#(inHook ? #"\update"# : "")}
                    \InputIfFileExists{\#(name)}{\#(inHook ? "" : #"\update"#)}{\errmessage{miss}}
                    \makeatother\begin{document}X\end{document}
                    """#
                    let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                        "main.tex": source, name: #"\typeout{SEL:stale}"#
                    ], engineProfile: profile)
                    XCTAssertEqual(result.inputs, ["main.tex", name + ".tex"])
                    XCTAssertEqual(result.messages.filter { $0.hasPrefix("SEL:") }, ["SEL:hook:" + name, "SEL:created"])
                }
            }
        }
    }

    func testExplicitDottedRecursionAndInvalidNamesUsePhysicalPathChecks() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let command = #"\InputIfFileExists{entry.cfg}{}{\errmessage{miss}}"#
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": command, "entry.cfg.tex": command
            ], engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Recursive input: entry.cfg.tex"))
            }
            for invalid in [".", "..", "dir/.."] {
                XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
                    "main.tex": #"\IfFileExists{\#(invalid)}{}{}"#, invalid + ".tex": ""
                ], engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("Invalid project path: " + invalid))
                }
            }
        }
    }

    func testDottedConditionalSuffixRespectsKnownNamesScopeAndByteBudget() throws {
        let exact = String(repeating: "x", count: 1_020) + ".cfg"
        let short = String(repeating: "x", count: 1_016) + ".cfg"
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\input@path{{one/}}
        \IfFileExists{entry.sty}{\errmessage{extra suffix}}{\typeout{SEL:sty-miss}}
        \IfFileExists{./entry.cfg}{\errmessage{out of scope}}{\typeout{SEL:local-miss}}
        \IfFileExists{\#(exact)}{\typeout{SEL:raw}}{\errmessage{miss}}
        \IfFileExists{\#(short)}{\typeout{SEL:tex}}{\errmessage{miss}}
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try Baren.compileProject(entry: "main.tex", files: [
                "main.tex": source, "entry.sty.tex": "", "entry.cfg.tex": "", "one/entry.cfg.tex": "",
                exact: "", short + ".tex": ""
            ], byteFiles: [:], distributionFiles: ["entry.cfg.tex"], maxPasses: 1, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("SEL:") }, [
                "SEL:sty-miss", "SEL:local-miss", "SEL:raw", "SEL:tex"
            ])
        }
        for profile in [BarenEngineProfile.standard, .pTeX, .upTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": #"\InputIfFileExists{entry.cfg}{}{\errmessage{miss}}X"#,
                "entry.cfg": #"\typeout{SEL:legacy}"#, "entry.cfg.tex": #"\errmessage{wrong input}"#
            ], engineProfile: profile)
            XCTAssertTrue(result.messages.contains("SEL:legacy"))
        }
    }

    func testExplicitDriversPreferTexWithinEachConditionalSearchLocation() throws {
        // latex and pdflatex choose the .tex sibling first, but exhaust one
        // location before considering the next. Both lookup and hooks report
        // the selected spelling. A leading ./ remains project-only.
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (request, paths, chosen) in [
                ("entry", ["entry", "entry.tex"], "entry.tex"),
                ("./entry", ["entry", "entry.tex"], "./entry.tex"),
                ("sub.dir/entry", ["sub.dir/entry", "sub.dir/entry.tex"], "sub.dir/entry.tex"),
                ("entry", ["one/entry", "one/entry.tex", "two/entry.tex"], "one/entry.tex"),
                ("entry", ["entry", "one/entry.tex"], "entry"),
                ("entry", ["one/entry", "two/entry.tex"], "one/entry"),
                ("entry.tex", ["entry.tex", "entry.tex.tex"], "entry.tex")
            ] {
                let source = #"""
                \documentclass{baren}\makeatletter
                \def\input@path{{one/}{two/}}
                \AddToHook{file/entry.tex/before}{\typeout{SEL:hook-tex}}
                \AddToHook{file/entry/before}{\typeout{SEL:hook-raw}}
                \IfFileExists{\#(request)}{\typeout{SEL:probe:\@filef@und;}}{\errmessage{miss}}
                \afterassignment\relax
                \InputIfFileExists{\#(request)}{\typeout{SEL:load:\@filef@und;}}{\errmessage{miss}}
                \makeatother\begin{document}X\end{document}
                """#
                var files = ["main.tex": source]
                for path in paths { files[path] = #"\typeout{SEL:body:\#(path)}"# }
                let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
                let physical = chosen.hasPrefix("./") ? String(chosen.dropFirst(2)) : chosen
                XCTAssertEqual(result.messages.filter { $0.hasPrefix("SEL:") }, [
                    "SEL:probe:\"\(chosen)\" ;", "SEL:load:\"\(chosen)\" ;",
                    chosen.hasSuffix(".tex") ? "SEL:hook-tex" : "SEL:hook-raw", "SEL:body:" + physical
                ], "\(profile) \(paths)")
            }
        }
    }

    func testConditionalTexPreferenceIncludesDistributionUnlessProjectOnly() throws {
        // Both latex and pdflatex with TEXINPUTS=.:<dist>: selected the
        // distribution's entry.tex before a bare project entry. A leading
        // ./ restricts both probes to the project instead.
        let source = #"""
        \documentclass{baren}\makeatletter
        \AddToHook{file/entry.tex/before}{\typeout{SEL:tex-hook}}
        \IfFileExists{entry}{\typeout{SEL:probe:\@filef@und;}}{\errmessage{miss}}
        \InputIfFileExists{entry}{\typeout{SEL:load:\@filef@und;}}{\errmessage{miss}}
        \InputIfFileExists{./entry}{}{\typeout{SEL:local-miss}}
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for distributed in [["entry.tex"], ["entry", "entry.tex"]] {
                let result = try Baren.compileProject(entry: "main.tex", files: [
                    "main.tex": source, "entry": #"\typeout{SEL:bare}"#, "entry.tex": #"\typeout{SEL:tex}"#
                ], byteFiles: [:], distributionFiles: distributed, maxPasses: 1, engineProfile: profile)
                XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("SEL:") }, [
                    #"SEL:probe:"entry.tex" ;"#, #"SEL:load:"entry.tex" ;"#,
                    "SEL:tex-hook", "SEL:tex", distributed.contains("entry") ? "SEL:local-miss" : "SEL:bare"
                ])
            }
        }
    }

    func testExplicitConditionalSuffixFitsAtExactPathLimit() throws {
        let name = String(repeating: "a", count: 1_020)
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": #"\InputIfFileExists{\#(name)}{}{\errmessage{miss}}X"#,
                name: #"\typeout{SEL:bare}"#, name + ".tex": #"\typeout{SEL:tex}"#
            ], engineProfile: profile)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("SEL:") }, ["SEL:tex"])
        }
    }

    func testStandardAndJapaneseConditionalLookupPreserveBarePreference() throws {
        for profile in [BarenEngineProfile.standard, .pTeX, .upTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": #"\InputIfFileExists{entry}{}{\errmessage{miss}}X"#,
                "entry": #"\typeout{SEL:bare}"#, "entry.tex": #"\typeout{SEL:tex}"#
            ], engineProfile: profile)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("SEL:") }, ["SEL:bare"])
        }
    }

    func testExplicitConditionalSuffixDoesNotBypassScopeOrPathBudget() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let exact = String(repeating: "a", count: 1_024)
            let source = #"""
            \documentclass{baren}\makeatletter
            \def\input@path{{one/}}
            \IfFileExists{./entry}{\errmessage{crossed scope}}{\typeout{SEL:local-miss}}
            \IfFileExists{\#(exact)}{\typeout{SEL:limit-hit}}{\errmessage{miss}}
            \makeatother\begin{document}X\end{document}
            """#
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": source, "one/entry.tex": "", exact: ""
            ], engineProfile: profile)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("SEL:") }, ["SEL:local-miss", "SEL:limit-hit"])
            for invalid in ["../entry", "/entry", "", exact] {
                let input = #"\documentclass{baren}\IfFileExists{\#(invalid)}{}{}"#
                XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
                    "main.tex": input, ".tex": ""
                ], engineProfile: profile)) {
                    let rejected = invalid == exact ? exact + ".tex" : invalid
                    XCTAssertEqual(($0 as? BarenError)?.description, "Invalid project path: " + rejected)
                }
            }
        }
    }

    func testConditionalOptionalSuffixCandidatesUseTheActualByteBudget() throws {
        for prefix in [String(repeating: "a", count: 1_018), String(repeating: "é", count: 509)] {
            let unsuffixed = prefix + "/key"
            XCTAssertEqual(unsuffixed.utf8.count, 1_022)
            let source = #"\documentclass{baren}\makeatletter\def\input@path{{"# + prefix +
                #"/}{later/}}\IfFileExists{key}{\typeout{PATH=short}}{\typeout{PATH=unexpected}}"# +
                #"\def\input@path{{"# + prefix +
                #"/}}\IfFileExists{key}{\typeout{PATH=unexpected}}{\typeout{PATH=absent}}"# +
                #"\makeatother\begin{document}X\end{document}"#
            let project = try ProjectInputs(files: ["main.tex": source, "later/key.tex": ""])
            let reads = InputDependencies()
            let result = try Baren.compileProject(entry: "main.tex", project: .recording(project, reads), maxPasses: 1)
            XCTAssertEqual(result.output.document.messages.filter { $0.hasPrefix("PATH=") }, ["PATH=short", "PATH=absent"])
            XCTAssertTrue(reads.cacheable)
            XCTAssertTrue(reads.files.keys.contains(unsuffixed))
            XCTAssertTrue(reads.files.keys.contains("later/key.tex"))
            XCTAssertFalse(reads.files.keys.contains(unsuffixed + ".tex"))
        }
    }

    func testConditionalOptionalExactHitAtTheLimitIsNotDropped() throws {
        let prefix = String(repeating: "a", count: 1_020)
        let exact = prefix + "/key"
        XCTAssertEqual(exact.utf8.count, 1_024)
        let source = #"\documentclass{baren}\makeatletter\def\input@path{{"# + prefix +
            #"/}{later/}}\IfFileExists{key}{\typeout{PATH=found:\@filef@und}}{\typeout{PATH=missing}}"# +
            #"\makeatother\begin{document}X\end{document}"#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, exact: "", "later/key.tex": ""])
        let trace = result.messages.filter { $0.hasPrefix("PATH=") }.map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        XCTAssertEqual(trace, ["PATH=found:\"" + exact + "\""])
    }

    func testConditionalDirectLengthFailureIsNotTreatedAsAnOptionalMiss() {
        let prefix = String(repeating: "é", count: 509)
        for (request, invalid) in [(prefix + "/key", prefix + "/key.tex"), (prefix + "/name.cfg", prefix + "/name.cfg")] {
            XCTAssertGreaterThan(invalid.utf8.count, 1_024)
            let source = #"\documentclass{baren}\IfFileExists{"# + request +
                #"}{}{}\begin{document}X\end{document}"#
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) {
                XCTAssertTrue(String(describing: $0).contains("Invalid project path: " + invalid))
            }
        }
    }

    func testExplicitProjectOnlyConditionalLookupIsNotRewrittenBySearchPaths() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        {\def\input@path{{elsewhere/}}%
         \IfFileExists{./missing.cfg}{\typeout{PATH=unexpected}}{\typeout{PATH=missing}}%
         \IfFileExists{./direct.cfg}{\typeout{PATH=direct}}{\typeout{PATH=unexpected}}}
        \makeatother\begin{document}X\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": source, "direct.cfg": "", "elsewhere/missing.cfg": ""
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("PATH=") }, ["PATH=missing", "PATH=direct"])
    }

    func testIllegalSelectedParametersStillFail() throws {
        for (command, file, yes, no) in [
            ("IfFileExists", "exists.cfg", #"\def\cb#1{#1}"#, ""),
            ("IfFileExists", "missing.cfg", "", #"\def\cb#1{#1}"#),
            ("InputIfFileExists", "exists.cfg", #"\def\cb#1{#1}"#, "")
        ] {
            let source = #"\documentclass{baren}\"# + command + "{" + file + "}{" + yes + "}{" + no + "}"
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "exists.cfg": ""])) {
                XCTAssertTrue(String(describing: $0).contains("Undefined parameter in macro definition"), String(describing: $0))
            }
        }
    }

    func testInertPendingAssignmentMatchesOrdinaryLookupAndInput() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \let\noop\relax
        \def\input@path{{fallback/}}
        \IfFileExists{exists.cfg}{\typeout{AA:base-hit}}{\typeout{AA:bad}}
        \afterassignment\relax
        \IfFileExists{exists.cfg}{\typeout{AA:pending-hit}}{\typeout{AA:bad}}
        \afterassignment\noop
        \IfFileExists{absent.cfg}{\typeout{AA:bad}}{\typeout{AA:pending-miss}}
        \afterassignment\relax
        \InputIfFileExists{absent.cfg}{\typeout{AA:bad}}{\typeout{AA:input-miss}}
        \afterassignment\noop
        \InputIfFileExists{load.cfg}{\typeout{AA:input-yes}}{\typeout{AA:bad}}
        \typeout{AA:return}
        \makeatother\begin{document}X\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": source, "exists.cfg": #"\errmessage{Only probing}"#,
            "fallback/load.cfg": #"\typeout{AA:input-body}"#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") }, [
            "AA:base-hit", "AA:pending-hit", "AA:pending-miss", "AA:input-miss",
            "AA:input-yes", "AA:input-body", "AA:return"
        ])
    }

    func testInertPendingAliasDoesNotLeakAcrossBranchesOrCallerGroups() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \escapechar=63
        \let\aaNoop\relax
        \def\aaExit{\message{AA:caller-exit:\number\currentgrouplevel}}
        \begingroup
          \aftergroup\aaExit
          \afterassignment\aaNoop
          \IfFileExists{exists.cfg}
            {\def\aaNoop{\typeout{AA:STALE}}\message{AA:in:\number\currentgrouplevel}}
            {\typeout{AA:bad}}
        \endgroup
        \typeout{AA:escape:\number\escapechar}
        \let\aaNoop\relax
        \begingroup\afterassignment\aaNoop\endgroup
        \IfFileExists{absent.cfg}
          {\typeout{AA:bad}}
          {\def\aaNoop{\typeout{AA:STALE}}\typeout{AA:postgroup-miss}}
        \count19=39
        \typeout{AA:assignment:\number\count19}
        \makeatother\begin{document}X\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "exists.cfg": ""])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") }, [
            "AA:in:1", "AA:caller-exit:0", "AA:escape:63", "AA:postgroup-miss", "AA:assignment:39"
        ])
    }

    func testAnActiveTokenWithLivePrimitiveRelaxMeaningRemainsInert() throws {
        let source = #"""
        \documentclass{baren}\catcode33=13
        \let!\relax
        \afterassignment!
        \IfFileExists{exists.cfg}{\def!{\typeout{AA:STALE}}\typeout{AA:active-alias-hit}}{\typeout{AA:bad}}
        \begin{document}X\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "exists.cfg": ""])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") }, ["AA:active-alias-hit"])
    }

    func testInertPendingHookIsConsumedBeforeRejectedPathLookup() throws {
        let source = #"\documentclass{baren}\afterassignment\relax\IfFileExists{../outside.cfg}{}{}"#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]))
        XCTAssertThrowsError(try job.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).contains("Invalid project path: ../outside.cfg"))
        }
        XCTAssertNil(job.afterAssignmentToken)
    }

    func testCopiedNoexpandMeaningIsNotAGenuinePendingRelaxHook() throws {
        let source = #"""
        \documentclass{baren}
        \def\aaCallable{\typeout{AA:bad}}
        \expandafter\let\expandafter\aaPseudo\noexpand\aaCallable
        \afterassignment\aaPseudo
        \IfFileExists{../outside.cfg}{\typeout{AA:bad}}{\typeout{AA:bad}}
        """#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]))
        XCTAssertThrowsError(try job.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).contains("Pending afterassignment during conditional file lookup"))
        }
        let pending = try XCTUnwrap(job.afterAssignmentToken)
        guard case .noexpandRelax? = job.getMeaning(pending) else {
            return XCTFail("The copied suppression meaning must remain the distinct saved hook")
        }
        XCTAssertFalse(job.messages.contains("AA:bad"))
    }

    func testPendingTrivialFileHooksHonorTheCapturedMeaning() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\zero{}\let\alias\zero\def\zero{\errmessage{stale}}
        \afterassignment\alias\IfFileExists{live.cfg}{\typeout{AA:probe}}{}
        \afterassignment\@empty\InputIfFileExists{live.cfg}{\typeout{AA:read}}{}
        \protected\long\def\zero{}
        \afterassignment\zero\InputIfFileExists{missing.cfg}{}{\typeout{AA:miss}}
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": source, "live.cfg": #"\typeout{AA:body}"#
            ], engineProfile: profile)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") }, ["AA:probe", "AA:read", "AA:body", "AA:miss"])
        }
    }

    func testPendingFileAssignmentSelectsBeforeRestoringCallerScope() throws {
        // The kernel inserts the pending token inside its own group,
        // after collecting the filename but before expanding its text.
        let cases: [(String, String, String)] = [
            (#"\def\leaf{selected}"#, "selected", "start"),
            (#"\let\leaf\alternate"#, "selected", "start"),
            (#"\gdef\leaf{selected}"#, "selected", "selected"),
            (#"\edef\leaf{selected}"#, "selected", "start"),
            (#"\xdef\leaf{selected}"#, "selected", "selected"),
            (#"\let\leaf=\alternate"#, "selected", "start"),
            (#"\let\leaf= \alternate"#, "selected", "start"),
            (#"\edef\leaf{absent}"#, "absent", "start"),
            (#"\xdef\leaf{absent}"#, "absent", "absent"),
            (#"\def\leaf{absent}"#, "absent", "start"),
            (#"\gdef\leaf{absent}"#, "absent", "absent")
        ]
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (command, target, final) in cases {
                let source = #"""
                \documentclass{baren}\makeatletter
                \escapechar=63
                \def\leaf{start}\def\alternate{selected}
                \def\input@path{{lookup/}}
                \def\report#1{\typeout{AA:#1:\number\escapechar:\number\currentgrouplevel:\leaf}}
                \def\prepare{\#(command)}
                \begingroup
                \afterassignment\prepare\IfFileExists{\leaf.cfg}{\report{hit}}{\report{miss}}
                \afterassignment\prepare\InputIfFileExists{\leaf.cfg}{\report{yes}}{\report{no}}
                \endgroup
                \report{return}
                \makeatother\begin{document}X\end{document}
                """#
                let result = try TeXEngine.evaluate(entry: "main.tex", files: [
                    "main.tex": source, "lookup/start.cfg": #"\errmessage{wrong file}"#,
                    "lookup/selected.cfg": #"\report{selected}"#
                ], engineProfile: profile)
                let labels = target == "absent" ? ["miss", "no"] : ["hit", "yes", "selected"]
                XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") },
                               labels.map { "AA:\($0):63:2:\(final)" } + ["AA:return:63:1:\(final)"], command)
                XCTAssertEqual(result.inputs, target == "absent" ? ["main.tex"] : ["main.tex", "lookup/selected.cfg"])
            }
        }
    }

    func testPendingLocalFilenameBindingAppliesToTheFirstPathProbe() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\leaf{start}\def\prepare{\def\leaf{selected}}
        \def\input@path{{\leaf/}}
        \afterassignment\prepare\InputIfFileExists{\leaf.cfg}{\typeout{AA:yes:\leaf}}{\errmessage{missing}}
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for first in [true, false] {
                var files = ["main.tex": source, "start/selected.cfg": #"\typeout{AA:retry:\leaf}"#]
                if first { files["selected/selected.cfg"] = #"\typeout{AA:first:\leaf}"# }
                let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
                XCTAssertEqual(result.inputs, ["main.tex", first ? "selected/selected.cfg" : "start/selected.cfg"])
                XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") },
                               ["AA:yes:start", first ? "AA:first:start" : "AA:retry:start"])
            }
        }
    }

    // An indirect prefix gains a slash before expansion; the original
    // reports both separators, but the physical key remains normalized.
    func testPendingFilenameRetriesOnlyTheFinalLookupUnderRestoredPrefixes() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\leaf{start}\def\prepare{\def\leaf{selected}}
        \def\prefix{"\leaf"/}\def\input@path{{\prefix}}
        \afterassignment\prepare\IfFileExists{\leaf}{\typeout{AA:probe:\@filef@und;}}{\errmessage{missing}}
        \afterassignment\prepare\InputIfFileExists{\leaf}{\typeout{AA:load:\@filef@und;}}{\errmessage{missing}}
        \makeatother\begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let files = ["main.tex": source, "start/selected.tex": #"\typeout{AA:inside:\leaf}"#]
            let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(result.inputs, ["main.tex", "start/selected.tex"])
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") }, [
                #"AA:probe:""start"//selected.tex" ;"#, #"AA:load:""start"//selected.tex" ;"#, "AA:inside:start"
            ])
        }
    }

    func testPendingFilenameTrimsBeforeLeavingGroupButProbesFinalNameAfterward() throws {
        // latex and pdflatex: the intermediate extensionless search still
        // sees the local prefix. Only the final probe sees "start".
        let cases: [(String, String, String, String, String?)] = [
            (#"\def\leaf{select}"#, #"\def\input@path{{\leaf/}}"#, #"\leaf ed "#,
             "select/selected.tex", #""select/selected.tex" ;"#),
            (#"\def\leaf{selected }"#, #"\def\input@path{{"\leaf"/}}"#, #"\leaf"#,
             "start/selected.tex", #"""start"/selected.tex" ;"#),
            (#"\def\leaf{selected}"#, #"\def\pathpart{"\leaf"/}\def\input@path{{\pathpart}}"#, #"\leaf"#,
             "selected/selected.tex", #""selected//selected.tex" ;"#),
            (#"\let\leaf\alternate"#,
             #"\ExplSyntaxOn\seq_put_right:Nn\l_file_search_path_seq{\leaf}\ExplSyntaxOff"#, #"\leaf"#,
             "selected/selected.tex", #""selected/selected.tex" ;"#),
            (#"\let\leaf\alternate"#, #"\def\input@path{{\leaf/}}"#, #"\leaf"#,
             "start/selected.tex", #""start/selected.tex" ;"#),
            (#"\let\leaf\alternate"#, #"\def\input@path{{\leaf/}}"#, #"\leaf"#, "other/selected.tex", nil)
        ]
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (assignment, prefix, argument, path, report) in cases {
                let source = #"""
                \documentclass{baren}\makeatletter
                \def\leaf{start}\def\alternate{selected}\def\prepare{\#(assignment)}
                \#(prefix)
                \afterassignment\prepare\InputIfFileExists{\#(argument)}{\typeout{AA:yes:\@filef@und;}}{\typeout{AA:no}}
                \makeatother\begin{document}X\end{document}
                """#
                var files = ["main.tex": source, path: #"\typeout{AA:inside:\leaf}"#]
                // A space introduced by expanding a macro is not a literal
                // trailing space in the original filename token list.
                if assignment.contains("selected ") { files["selected /selected.tex"] = #"\typeout{AA:wrong}"# }
                if path.hasPrefix("select/") { files["start/selected.tex"] = #"\typeout{AA:wrong}"# }
                let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
                XCTAssertEqual(result.inputs, report == nil ? ["main.tex"] : ["main.tex", path], assignment)
                XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") },
                               report.map { ["AA:yes:" + $0, "AA:inside:start"] } ?? ["AA:no"], assignment)
            }
        }
    }

    func testConditionalLookupUsesTheKernelFilenameGroupBeforeFinalProbe() throws {
        // latex and pdflatex: expansion sees one extra group, with
        // escapechar=-1. The caller's bindings apply to the final probe.
        let cases: [(String, [String], String?)] = [
            (#"\string\folder"#, ["folder.tex", "?folder.tex"], "folder.tex"),
            (#"\string\folder"#, ["?folder.tex"], nil),
            (#"file\number\currentgrouplevel"#, ["file1.tex", "file2.tex", "file3.tex"], "file2.tex"),
            (#"item\the\escapechar"#, ["item63.tex", "item-1.tex"], "item-1.tex"),
            ("selected", ["folder/selected.tex", "?folder/selected.tex"], "folder/selected.tex"),
            ("selected", ["?folder/selected.tex"], "?folder/selected.tex"),
            ("selected", ["folder/selected.tex"], "folder/selected.tex"),
            ("selected", ["other/selected.tex"], nil)
        ]
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for hook in ["", #"\afterassignment\relax"#, #"\afterassignment\saved"#] {
                for (argument, names, expected) in cases {
                    let source = #"""
                    \documentclass{baren}\makeatletter
                    \escapechar=63\let\saved\relax
                    \def\input@path{{\string\folder/}}
                    \begingroup
                    \#(hook)\InputIfFileExists{\#(argument)}{\typeout{AA:report:\@filef@und;}}{\typeout{AA:no}}
                    \endgroup\typeout{AA:return:\number\currentgrouplevel:\the\escapechar}
                    \makeatother\begin{document}X\end{document}
                    """#
                    var files = ["main.tex": source]
                    for name in names {
                        files[name] = #"\typeout{AA:read:\number\currentgrouplevel:\the\escapechar}"#
                    }
                    let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
                    let markers = expected.map { [#"AA:report:"\#($0)" ;"#, "AA:read:2:63"] } ?? ["AA:no"]
                    XCTAssertEqual(result.inputs, ["main.tex"] + (expected.map { [$0] } ?? []), argument)
                    XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") }, markers + ["AA:return:1:63"], argument)
                }
            }
        }
    }

    func testConditionalLookupDoesNotTrimSpacesContributedByLiteralMacros() throws {
        // On the final probe only, both original engines retain the
        // prefix's quotes. The corresponding read stops at the exposed
        // space instead of loading the physically matching virtual file.
        let preamble = #"""
        \documentclass{baren}\makeatletter
        \def\leaf{selected }\def\prepare{}
        \def\input@path{{"\leaf"/}}
        """#
        for (profile, hook) in [BarenEngineProfile.dvi, .pdfTeX].flatMap({ driver in
            ["", #"\afterassignment\relax"#, #"\afterassignment\prepare"#].map { (driver, $0) }
        }) {
            let source = preamble + hook + #"\IfFileExists{\leaf}{\typeout{AA:probe:\@filef@und;}}{\errmessage{miss}}"#
                + #"\makeatother\begin{document}X\end{document}"#
            var files = ["main.tex": source, "selected /selected.tex": #"\typeout{AA:wrong}"#]
            let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("AA:") }, [#"AA:probe:""selected "/selected.tex" ;"#])
            files["main.tex"] = preamble + hook + #"\InputIfFileExists{\leaf}{}{}"#
            let job = EngineJob(project: try ProjectInputs(files: files), engineProfile: profile)
            XCTAssertThrowsError(try job.run("main.tex")) {
                XCTAssertTrue(String(describing: $0).contains("Nested quoted conditional input with spaces is unsupported"))
            }
            XCTAssertFalse(job.messages.contains("AA:wrong"))
        }
    }

    func testPendingFilenameRejectsMixedNamesAndNonliteralBindings() throws {
        let cases: [(String, String)] = [
            (#"\def\other{a}\def\prepare{\def\leaf{new}}"#, #"\other\leaf.cfg"#),
            (#"\def\other{a}\def\prepare{\def\other{new}}"#, #"\leaf.cfg"#),
            (#"\protected\def\other{a}\def\prepare{\let\leaf\other}"#, #"\leaf.cfg"#),
            (#"\def\other{\leaf}\def\prepare{\let\leaf\other}"#, #"\leaf.cfg"#),
            (#"\protected\def\leaf{start}\def\prepare{\def\leaf{new}}"#, #"\leaf.cfg"#),
            (#"\def\le@f{start}\def\prepare{\def\le@f{new}}"#, #"\le@f.cfg"#)
        ]
        for (setup, argument) in cases {
            let source = #"\documentclass{baren}\makeatletter\def\leaf{start}"# + setup +
                #"\afterassignment\prepare\IfFileExists{\#(argument)}{\typeout{AA:bad}}{\typeout{AA:bad}}"#
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]), engineProfile: .pdfTeX)
            XCTAssertThrowsError(try job.run("main.tex")) {
                XCTAssertTrue(String(describing: $0).contains("Pending afterassignment during conditional file lookup"), setup)
            }
            XCTAssertNotNil(job.afterAssignmentToken)
            XCTAssertFalse(job.messages.contains("AA:bad"))
        }
    }

    func testPendingFileAssignmentCannotEscapeTheProjectOrLeakLocalStateOnError() throws {
        let source = #"""
        \documentclass{baren}
        \escapechar=63
        \def\leaf{start}\def\prepare{\def\leaf{../outside}}
        \afterassignment\prepare\IfFileExists{\leaf.cfg}{\typeout{AA:bad}}{\typeout{AA:bad}}
        """#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]), engineProfile: .pdfTeX)
        XCTAssertThrowsError(try job.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).contains("Invalid project path: ../outside.cfg"))
        }
        XCTAssertNil(job.afterAssignmentToken)
        XCTAssertEqual(job.state.escapeCharacter, 63)
        XCTAssertEqual(try job.filenameText([job.controlToken("leaf")]), "start")
        XCTAssertFalse(job.messages.contains("AA:bad"))
    }

    func testPendingFileAssignmentFailsClosedOutsideTheBoundedGrammar() throws {
        for setup in [
            #"\def\prepare#1{}"#, #"\def\prepare!{}"#,
            #"\def\prepare{\afterassignment\relax}"#,
            #"\def\prepare{\def\leaf{\alternate}}"#,
            #"\def\prepare{\def\leaf{selected}\typeout{AA:bad}}"#,
            #"\def\prepare{\def\unrelated{selected}}"#,
            #"\def\prepare{\def\input@path{{other/}}}"#,
            #"\def\prepare{\global\def\leaf{selected}}"#,
            #"\def\alternate{selected}\def\prepare{\edef\leaf{\alternate}}"#,
            #"\def\prepare{\xdef\leaf{\string\selected}}"#,
            #"\def\prepare{\xdef\leaf{selected}\typeout{AA:bad}}"#,
            #"\def\prepare{\def\leaf##1{selected}}"#,
            #"\def\prepare{\def\leaf{{selected}}}"#,
            #"\def\other{selected}\def\prepare{\let\leaf==\other}"#,
            #"\def\other{selected}\def\prepare{\let\leaf= \other\typeout{AA:bad}}"#,
            #"\def\other#1{selected}\def\prepare{\let\leaf=\other}"#,
            #"\def\prepare{\let\leaf= \undefinedSource}"#,
            #"\def\other{selected}\catcode61=11 \def\prepare{\let\leaf=\other}"#,
            #"\def\leaf#1{selected}\def\prepare{}"#,
            #"\def\prepare{\let\leaf\undefinedSource}"#,
            #"\def\prepare{\def\leaf{selected}}\def\def{\typeout{AA:bad}}"#,
            #"\def\prepare{}\globaldefs=1 "#
        ] {
            let source = #"\documentclass{baren}\makeatletter\def\leaf{start}"# + setup +
                #"\afterassignment\prepare\IfFileExists{\leaf.cfg}{\typeout{AA:bad}}{\typeout{AA:bad}}"#
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]), engineProfile: .pdfTeX)
            XCTAssertThrowsError(try job.run("main.tex")) {
                XCTAssertTrue(String(describing: $0).contains("Pending afterassignment during conditional file lookup"), setup)
            }
            XCTAssertNotNil(job.afterAssignmentToken)
            XCTAssertFalse(job.messages.contains("AA:bad"))
        }
    }

    func testExecutablePendingHookIsRejectedBeforeLookup() throws {
        for setup in [
            #"\def\observe{\typeout{AA:bad}}\afterassignment\observe"#,
            #"\def\relax{\typeout{AA:bad}}\afterassignment\relax"#,
            #"\globaldefs=1 \afterassignment\relax"#,
            #"\globaldefs=-1 \afterassignment\relax"#,
            #"\catcode33=13 \def!{\typeout{AA:bad}}\afterassignment!"#,
            #"\afterassignment\aaNeverDefined"#
        ] {
            let source = #"\documentclass{baren}"# + setup + #"\IfFileExists{../outside.cfg}{}{}"#
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]))
            XCTAssertThrowsError(try job.run("main.tex")) {
                XCTAssertTrue(String(describing: $0).contains("Pending afterassignment during conditional file lookup"))
            }
            XCTAssertNotNil(job.afterAssignmentToken)
            XCTAssertFalse(job.messages.contains("AA:bad"))
        }
    }
}
