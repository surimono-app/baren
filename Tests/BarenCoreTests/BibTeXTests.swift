import XCTest
@testable import BarenCore

final class BibTeXTests: XCTestCase {
    private let aux = #"\citation{two,one}"# + "\n" + #"\bibdata{db}"# + "\n" + #"\bibstyle{custom}"#
    private let database = #"""
    @string{s="Second"}
    @book{one,title={First}}
    @book{two,title=s # { title}}
    """#
    private let style = #"""
    ENTRY {title} {} {}
    FUNCTION {sorter} {title 'sort.key$ :=}
    FUNCTION {emit} {cite$ ":" * title * write$ newline$}
    READ
    ITERATE {sorter}
    SORT
    ITERATE {emit}
    """#

    // The PageDocument hash includes the source of generated punctuation.
    // Adding format helpers must leave existing kernel mappings intact.
    func testCitationPunctuationKeepsItsSourceMap() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}
        \makeatletter\@tempswafalse\@biblabel{7}\@cite{8}{}\makeatother
        \end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "[7][8]")
        let points = runs.compactMap(\.source).filter { $0.file == "<Baren kernel>" }
        XCTAssertEqual(points.map(\.line), [5969, 5969, 5970, 5970])
        XCTAssertEqual(points.map(\.column), [18, 21, 16, 40])
    }

    func testStyleProgramSelectsFieldsAndSortOrder() throws {
        let files = ["db.bib":database, "custom.bst":style]
        let result = try BarenBibTeX.generate(auxiliary: aux, files: files)
        XCTAssertEqual(result.bibliography, "one:First\ntwo:Second title\n")
        XCTAssertEqual(result.warnings, [])
        let reversed = try BarenBibTeX.generate(auxiliary: aux, files: ["db.bib":database, "custom.bst":style.replacingOccurrences(of: "ITERATE {emit}", with: "REVERSE {emit}")])
        XCTAssertEqual(reversed.bibliography, "two:Second title\none:First\n")
    }

    func testMalformedDataAndStyleReportTheInput() throws {
        func rejects(_ bib: String, _ bst: String, _ reason: String) {
            XCTAssertThrowsError(try BarenBibTeX.generate(auxiliary: aux, files: ["db.bib":bib, "custom.bst":bst])) {
                XCTAssertTrue(String(describing:$0).contains(reason), String(describing:$0))
            }
        }
        rejects("@book{one, title={unfinished", style, "db.bib:1:")
        rejects(database, style + "\nFUNCTION {fail} {pop$}\nEXECUTE {fail}", "stack underflow")
        rejects(database, style + "\nFUNCTION {again} {again}\nEXECUTE {again}", "execution limit")
        rejects(database, style + "\nEXECUTE {unsupported}", "Unsupported BST function")
    }

    func testInputGraphIncludesNestedAuxAndMultipleDatabases() throws {
        let top = #"\citation{two}"# + "\n" + #"\@input{child.aux}"# + "\n" + #"\bibdata{db,extra}"# + "\n" + #"\bibstyle{custom}"#
        let files = ["db.bib":database, "extra.bib":"@book{three,title={Third}}", "custom.bst":style,
                     "child.aux":#"\citation{three,absent}"#]
        let result = try BarenBibTeX.generate(auxiliary: top, files: files)
        XCTAssertEqual(result.bibliography, "two:Second title\nthree:Third\n")
        XCTAssertEqual(result.warnings.count, 1)
        var loop = files
        loop["child.aux"] = #"\@input{child.aux}"#
        XCTAssertThrowsError(try BarenBibTeX.generate(auxiliary: top, files: loop))
    }

    private let manuscript = #"""
    \documentclass{baren}\bibliographystyle{custom}
    \begin{document}First \cite{one}.\bibliography{db}\end{document}
    """#
    private let labelStyle = #"""
    ENTRY {title} {} {}
    FUNCTION {emit} {"\bibcite{" cite$ * "}{" * title * "}" * write$ newline$ title write$ newline$}
    READ ITERATE {emit}
    """#

    private func hosted(_ source: String, generate: Bool = true, limit: Int = 16,
                        profile: BarenEngineProfile = .standard, input: @escaping HostInputs.Lookup) throws -> CompilationOutput {
        let inputs = try HostInputs(entry: "main.tex", source: .text(source),
                                    dependencyLimit: limit, probeLimit: 64, lookup: input)
        inputs.generatesMissingBibliography = generate
        return try Baren.compileProject(entry: "main.tex", project: .host(inputs), maxPasses: 5, engineProfile: profile).output
    }

    func testHostKnowsWhenBibTeXWasNeededEvenAfterAFailedPass() throws {
        let unsupported = #"""
        ENTRY {title} {} {}
        FUNCTION {emit} {"\unsupportedFromBibliography" write$ newline$}
        READ ITERATE {emit}
        """#
        func start(_ text: String, files: [String:String]) throws -> HostInputs {
            let inputs = try HostInputs(entry: "main.tex", source: .bytes(Data(text.utf8)), decodedEntry: text,
                                        dependencyLimit: 8, probeLimit: 64) { name, _ in
                files[name].map { (Data($0.utf8), false) }
            }
            inputs.generatesMissingBibliography = true
            return inputs
        }
        func compile(_ inputs: HostInputs) throws -> CompilationOutput {
            let project = ProjectInputs.recording(.host(inputs), InputDependencies())
            return try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5).output
        }
        let input = try start(manuscript, files: ["db.bib":database, "custom.bst":unsupported])
        XCTAssertFalse(input.usedBibliographyTool)
        XCTAssertThrowsError(try compile(input)) { XCTAssertTrue(String(describing: $0).contains("unsupportedFromBibliography"), "\($0)") }
        XCTAssertTrue(input.usedBibliographyTool)
        input.discardFailedProfile()
        XCTAssertTrue(input.usedBibliographyTool)
        let retry = try HostInputs(entry: "main.tex", source: .bytes(Data(manuscript.utf8)), decodedEntry: manuscript,
                                   dependencyLimit: 8, probeLimit: 64, resuming: input.budgetForRetry()) { _, _ in nil }
        XCTAssertTrue(retry.usedBibliographyTool)
        XCTAssertFalse(retry.generatesMissingBibliography)

        let missing = try start(manuscript, files: [:])
        XCTAssertThrowsError(try compile(missing)) { XCTAssertTrue(String(describing: $0).contains("custom.bst"), "\($0)") }
        XCTAssertTrue(missing.usedBibliographyTool)
        let ready = try start(manuscript, files: ["main.bbl":#"\bibcite{one}{1}Provided"#])
        XCTAssertEqual(try compile(ready).auxiliary.status, .stable)
        XCTAssertFalse(ready.usedBibliographyTool)
        let withoutDatabase = try start(#"\documentclass{baren}\begin{document}\InputIfFileExists{main.bbl}{}{}Body\end{document}"#, files: [:])
        _ = try compile(withoutDatabase)
        XCTAssertFalse(withoutDatabase.usedBibliographyTool)
        let generated = try start(manuscript, files: ["db.bib":database, "custom.bst":labelStyle])
        XCTAssertEqual(try compile(generated).auxiliary.status, .stable)
        XCTAssertTrue(generated.usedBibliographyTool)
    }

    func testHostGeneratesOnlyTheMissingJobBibliography() throws {
        var files = ["db.bib":database, "custom.bst":labelStyle]
        var reads: [String] = []
        func lookup(_ name: String, _ local: Bool) -> (data: Data, distribution: Bool)? {
            reads.append(name)
            return files[name].map { (Data($0.utf8), false) }
        }
        let original = try hosted(manuscript, generate: false, input: lookup)
        XCTAssertNil(original.auxiliary.files["main.bbl"])
        XCTAssertFalse(reads.contains("custom.bst"))
        let generated = try hosted(manuscript, input: lookup)
        let explicit = try Baren.compileProject(entry: "main.tex",
            files: files.merging(["main.tex":manuscript]) { _, new in new },
            readerLayout: nil, generateBibliography: true)
        XCTAssertEqual(generated.auxiliary.status, .stable)
        XCTAssertEqual(generated.auxiliary.files["main.bbl"], explicit.auxiliary.files["main.bbl"])
        XCTAssertEqual(generated.auxiliary.toolSteps?.first?.action, .generated)
        XCTAssertEqual(generated.auxiliary.toolSteps?.last?.action, .reused)
        XCTAssertEqual(reads.filter { $0 == "custom.bst" }.count, 1)
        XCTAssertEqual(reads.filter { $0 == "db.bib" }.count, 1)

        // A supplied file can be hand edited and need not have a style or database.
        reads.removeAll()
        files = ["main.bbl":#"\bibcite{one}{Local}Local"#]
        let supplied = try hosted(manuscript, input: lookup)
        XCTAssertEqual(supplied.auxiliary.status, .stable)
        XCTAssertTrue(supplied.auxiliary.toolSteps?.isEmpty ?? true)
        XCTAssertFalse(reads.contains("custom.bst"))
        XCTAssertFalse(reads.contains("db.bib"))
    }

    func testHostPreservesTheScopeOfAnExplicitBibliographyRequest() throws {
        let source = manuscript.replacingOccurrences(of: #"\bibliography{db}"#, with:
            #"\makeatletter\immediate\write\@auxout{\string\bibdata{db}}\makeatother\InputIfFileExists{./main.bbl}{}{}"#)
        let files = ["custom.bst":labelStyle, "db.bib":database]
        for profile: BarenEngineProfile in [.standard, .pdfTeX] {
            let result = try hosted(source, profile: profile) { name, local in
                if name == "main.bbl" { XCTAssertTrue(local, name) }
                return files[name].map { (Data($0.utf8), false) }
            }
            XCTAssertEqual(result.auxiliary.status, .stable)
            XCTAssertEqual(result.auxiliary.toolSteps?.last?.action, .reused)
            XCTAssertTrue(result.auxiliary.files["main.bbl"]?.contains("First") == true)
        }
    }

    func testHostPrefersBibliographyFoundOnLaTeXInputPath() throws {
        for earlier in ["", #"\InputIfFileExists{./main.bbl}{}{}"#] {
            let source = manuscript.replacingOccurrences(of: #"\bibliography{db}"#, with:
                #"\makeatletter\def\input@path{{sub/}}\makeatother"# + earlier + #"\bibliography{db}"#)
            let result = try hosted(source, profile: .pdfTeX) { name, _ in
                XCTAssertFalse(name.hasSuffix(".bst") || name.hasSuffix(".bib"), name)
                return name == "sub/main.bbl" ? (Data(#"\bibcite{one}{Local}Local"#.utf8), false) : nil
            }
            XCTAssertTrue(result.auxiliary.toolSteps?.isEmpty ?? true)
            XCTAssertNil(result.auxiliary.files["main.bbl"])
            let text = result.document.pages.flatMap(\.runs).map(\.text).joined()
            XCTAssertTrue(text.contains("Local"), text)
        }
    }

    func testASeparateExistenceCheckCanLoadAnExistingBibliography() throws {
        let source = #"""
        \documentclass{baren}\bibliographystyle{custom}
        \begin{document}\makeatletter
        \immediate\write\@auxout{\string\bibdata{db}}
        \def\input@path{{sub/}}
        \InputIfFileExists{./main.bbl}{}{}
        \IfFileExists{main.bbl}{\input{sub/main.bbl}}{}
        \makeatother\end{document}
        """#
        let result = try hosted(source, profile: .pdfTeX) { name, _ in
            XCTAssertFalse(name.hasSuffix(".bst") || name.hasSuffix(".bib"), name)
            return name == "sub/main.bbl" ? (Data("Supplied".utf8), false) : nil
        }
        XCTAssertNil(result.auxiliary.files["main.bbl"])
        let text = result.document.pages.flatMap(\.runs).map(\.text).joined()
        XCTAssertTrue(text.contains("Supplied"), text)
    }

    func testAnUnusedProbeDoesNotHideALaterBibliographyRequest() throws {
        let source = manuscript.replacingOccurrences(of: #"\bibliography{db}"#, with:
            #"\makeatletter{\def\input@path{{sub/}}\IfFileExists{main.bbl}{}{}}\makeatother\bibliography{db}"#)
        let files = ["sub/main.bbl":"Unused", "custom.bst":labelStyle, "db.bib":database]
        let result = try hosted(source) { name, _ in files[name].map { (Data($0.utf8), false) } }
        XCTAssertEqual(result.auxiliary.status, .stable)
        XCTAssertEqual(result.auxiliary.toolSteps?.last?.action, .reused)
        XCTAssertTrue(result.auxiliary.files["main.bbl"]?.contains("First") == true)
    }

    func testHostLeavesLaterTeXOutputAlone() throws {
        let source = #"""
        \documentclass{baren}\bibliographystyle{custom}
        \begin{document}\nocite{one}\bibliography{db}
        \immediate\openout2=main.bbl \immediate\write2{FromTeX}\immediate\closeout2 X
        \end{document}
        """#
        let result = try hosted(source) { name, _ in
            XCTAssertFalse(name.hasSuffix(".bst") || name.hasSuffix(".bib"), name)
            return nil
        }
        XCTAssertEqual(result.auxiliary.files["main.bbl"], "FromTeX\n")
        XCTAssertTrue(result.auxiliary.toolSteps?.isEmpty ?? true)
    }

    func testExplicitBibTeXUsesTheDistributionOnlyForBareNames() throws {
        func run(_ source: String) throws -> CompilationOutput {
            let project = ProjectInputs.portable(
                files: ["main.tex":.text(source), "custom.bst":.text(labelStyle), "db.bib":.text(database)],
                origins: [:], distributionFiles: ["custom.bst", "db.bib"])
            return try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5, generateBibliography: true).output
        }
        XCTAssertEqual(try run(manuscript).auxiliary.status, .stable)
        for (name, file) in [("custom","custom.bst"), ("db","db.bib")] {
            let source = manuscript.replacingOccurrences(of: "{\(name)}", with: "{./\(name)}")
            XCTAssertThrowsError(try run(source)) { XCTAssertTrue(String(describing: $0).contains(file), "\($0)") }
        }
    }

    func testHostRetainsBibliographyPolicyDuringTextDecoding() throws {
        let inputs = try HostInputs(entry: "main.tex", source: .bytes(Data([0xED])), decodedEntry: "í",
                                    dependencyLimit: 2, probeLimit: 2) { _, _ in nil }
        inputs.generatesMissingBibliography = true
        ProjectInputs.host(inputs).recordBibliographyTool()
        _ = try inputs.read("main.tex", projectOnly: false)
        var error = EngineDiagnostic(point: .init(file: "main.tex", line: 1, column: 1), reason: "raw")
        error.requirement = .unassignedInputByte
        let decoded = try XCTUnwrap(inputs.decodingEntry(after: error))
        XCTAssertTrue(decoded.generatesMissingBibliography)
        XCTAssertTrue(decoded.usedBibliographyTool)
    }

    func testHostRechecksAPreambleReadWhenTheGeneratedFileAppears() throws {
        let source = #"""
        \documentclass{baren}
        \InputIfFileExists{main.bbl}{}{\def\answer{Waiting}}
        \bibliographystyle{custom}
        \begin{document}\answer\nocite{one}
        \makeatletter\immediate\write\@auxout{\string\bibdata{db}}\makeatother
        \end{document}
        """#
        let files = ["db.bib": database, "custom.bst": #"""
        ENTRY {title} {} {}
        FUNCTION {emit} {"\def\answer{" title * "}" * write$ newline$}
        READ ITERATE {emit}
        """#]
        let result = try hosted(source) { name, _ in files[name].map { (Data($0.utf8), false) } }
        XCTAssertEqual(result.auxiliary.status, .stable)
        XCTAssertEqual(result.auxiliary.toolSteps?.last?.action, .reused)
        let text = result.document.pages.flatMap(\.runs).map(\.text).joined()
        XCTAssertTrue(text.contains("First"), text)
        XCTAssertFalse(text.contains("Waiting"), text)
    }

    func testHostIgnoresBibliographyMessagesAndExistenceChecks() throws {
        for check in [#"\IfFileExists{main.bbl}{}{\typeout{No file main.bbl.}}"#,
                      #"\InputIfFileExists{other.bbl}{}{\typeout{No file main.bbl.}}"#] {
            let replacement = #"\makeatletter\immediate\write\@auxout{\string\bibdata{db}}\makeatother"# + check
            let source = manuscript.replacingOccurrences(of: #"\bibliography{db}"#, with: replacement)
            let result = try hosted(source) { name, _ in
                XCTAssertFalse(name.hasSuffix(".bst") || name.hasSuffix(".bib"))
                return nil
            }
            XCTAssertTrue(result.auxiliary.files["main.aux"]?.contains(#"\bibdata{db}"#) == true)
            XCTAssertNil(result.auxiliary.files["main.bbl"])
        }
        let noFiles = manuscript.replacingOccurrences(of: #"\begin{document}"#, with: #"\nofiles\begin{document}"#)
        XCTAssertNil(try hosted(noFiles) { _, _ in nil }.auxiliary.files["main.bbl"])
    }

    func testHostMissingBibliographyHonorsDenialsAndBudgets() throws {
        let files = ["db.bib":database, "custom.bst":labelStyle]
        for missing in ["custom.bst", "db.bib"] {
            XCTAssertThrowsError(try hosted(manuscript) { name, _ in
                guard name != missing else { return nil }
                return files[name].map { (Data($0.utf8), false) }
            }) { XCTAssertTrue(String(describing: $0).contains(missing), "\($0)") }
        }
        for denied in ["main.bbl", "custom.bst", "db.bib"] {
            XCTAssertThrowsError(try hosted(manuscript) { name, _ in
                if name == denied { throw BarenError("Denied " + denied) }
                return files[name].map { (Data($0.utf8), false) }
            }) { XCTAssertTrue(String(describing: $0).contains("Denied " + denied), "\($0)") }
        }
        XCTAssertThrowsError(try hosted(manuscript, limit: 1) { name, _ in
            files[name].map { (Data($0.utf8), false) }
        }) { XCTAssertTrue(String(describing: $0).contains("limit"), "\($0)") }
    }

    // Both spellings reach the message as the same path. An earlier existence
    // check for the other spelling must not change the reported request.
    func testMissingBibliographyFilesReportTheirOwnLookupScope() throws {
        for (name, file) in [("custom", "custom.bst"), ("db", "db.bib")] {
            for (required, probed) in [(name, "./" + file), ("./" + name, file)] {
                let source = manuscript.replacingOccurrences(of: "{\(name)}", with: "{\(required)}")
                    .replacingOccurrences(of: #"\begin{document}"#, with: #"\IfFileExists{\#(probed)}{}{}\begin{document}"#)
                let files = ["custom.bst":labelStyle, "db.bib":database].filter { $0.key != file }
                var probes: Set<String> = []
                XCTAssertThrowsError(try hosted(source) { name, local in
                    probes.insert(local ? "./" + name : name)
                    return files[name].map { (Data($0.utf8), false) }
                }) {
                    let missing = ($0 as? BarenError)?.missingInput
                    XCTAssertEqual(missing?.path, file, String(describing:$0))
                    XCTAssertEqual(missing?.projectOnly, required.hasPrefix("./"), required)
                }
                XCTAssertTrue(probes.isSuperset(of: [file, "./" + file]), "\(probes)")
            }
        }
        XCTAssertThrowsError(try hosted(manuscript) { name, _ in
            if name == "custom.bst" { throw BarenError("Denied") }
            return nil
        }) { XCTAssertNil(($0 as? BarenError)?.missingInput) }
    }

    func testHostBibliographyKeepsProjectOnlyRequestsOnEveryPass() throws {
        let source = manuscript.replacingOccurrences(of: "{custom}", with: "{./custom}")
            .replacingOccurrences(of: "{db}", with: "{./db}")
        let files = ["custom.bst":labelStyle, "db.bib":database]
        var localReads: [String] = []
        let result = try hosted(source) { name, local in
            guard let contents = files[name] else { return nil }
            XCTAssertTrue(local, name)
            localReads.append(name)
            return (Data(contents.utf8), false)
        }
        XCTAssertEqual(localReads, ["custom.bst","db.bib"])
        XCTAssertEqual(result.auxiliary.status, .stable)
        XCTAssertEqual(result.auxiliary.toolSteps?.last?.action, .reused)
        for step in try XCTUnwrap(result.auxiliary.toolSteps) {
            XCTAssertEqual(step.inputs, ["main.aux", "custom.bst", "db.bib"])
        }
        var cache = BibliographyPassCache()
        let child = #"\@input{./part.aux}"#
        let inputs = ["./part.aux":aux, "db.bib":database, "custom.bst":style]
        for expectedReuse in [false, true] {
            var queried: [String] = []
            let report = try cache.evaluate(child) { name in queried.append(name); return inputs[name] }
            XCTAssertTrue(queried.contains("./part.aux"))
            XCTAssertEqual(report?.1, expectedReuse)
        }
    }

    func testCacheUsesRealStyleAndDatabaseInputs() throws {
        var files = ["main.tex":manuscript, "db.bib":database, "custom.bst":labelStyle]
        var cache = BarenCompilationCache()
        func build() throws -> CompilationOutput {
            try cache.compileProject(entry:"main.tex", files:files, generateBibliography:true)
        }
        let first = try build()
        XCTAssertEqual(first.auxiliary.status, .stable)
        XCTAssertEqual(first.auxiliary.toolSteps?.first?.inputs, ["main.aux","custom.bst","db.bib"])
        XCTAssertEqual(first.auxiliary.toolSteps?.last?.action, .reused)
        _ = try build()
        XCTAssertTrue(cache.reusedLastCompilation)
        files["db.bib"] = database.replacingOccurrences(of:"First", with:"Updated")
        let second = try build()
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertTrue(second.auxiliary.files["main.bbl"]!.contains("Updated"))
        files["custom.bst"] = labelStyle.replacingOccurrences(of:"title write$", with:#""Style changed" write$"#)
        XCTAssertTrue(try build().auxiliary.files["main.bbl"]!.contains("Style changed"))
        XCTAssertFalse(cache.reusedLastCompilation)
    }

    func testSimultaneousIndexAndBibliographyAndNoFiles() throws {
        let both = manuscript.replacingOccurrences(of:#"\begin{document}"#, with:#"\makeindex\begin{document}\index{sample}"#)
        let files = ["main.tex":both,"db.bib":database,"custom.bst":labelStyle]
        let result = try Baren.compileProject(entry:"main.tex", files:files, readerLayout:nil, generateBibliography:true, generateIndex:true)
        XCTAssertEqual(result.auxiliary.status, .stable)
        XCTAssertNotNil(result.auxiliary.files["main.ind"])
        XCTAssertNotNil(result.auxiliary.files["main.bbl"])
        XCTAssertEqual(Set(result.auxiliary.toolSteps!.map(\.output)), ["main.ind","main.bbl"])
        let noFiles = manuscript.replacingOccurrences(of:#"\begin{document}"#, with:#"\nofiles\begin{document}"#)
        let skipped = try Baren.compileProject(entry:"main.tex", files:["main.tex":noFiles], readerLayout:nil, generateBibliography:true)
        XCTAssertNil(skipped.auxiliary.files["main.bbl"])
    }

    func testBibliographyFeedbackReportsCycleAndUnstableFiles() throws {
        let tex = #"""
        \documentclass{baren}\bibliographystyle{custom}
        \begin{document}X\IfFileExists{main.bbl}{\input{main.bbl}}{}%
        \ifdefined\oddpass\nocite{two}\else\nocite{one}\fi
        \bibliography{db}\end{document}
        """#
        let bst = #"""
        ENTRY {title} {} {}
        FUNCTION {toggle} { cite$ "one" = {"\gdef\oddpass{}" write$} {"\relax" write$} if$ newline$ }
        READ ITERATE {toggle}
        """#
        let files = ["main.tex":tex,"custom.bst":bst,"db.bib":database]
        let result = try Baren.compileProject(entry:"main.tex", files:files, readerLayout:nil, generateBibliography:true)
        XCTAssertEqual(result.auxiliary.status, .cycle)
        XCTAssertEqual(result.auxiliary.cycleLength, 2)
        let automatic = try hosted(tex) { name, _ in files[name].map { (Data($0.utf8), false) } }
        XCTAssertEqual(automatic.auxiliary.status, .cycle)
        XCTAssertEqual(automatic.auxiliary.cycleLength, result.auxiliary.cycleLength)
        XCTAssertEqual(automatic.auxiliary.unstableFiles, result.auxiliary.unstableFiles)
        XCTAssertEqual(result.auxiliary.unstableFiles, ["main.aux","main.bbl"])
        let limited = try Baren.compileProject(entry:"main.tex", files:files, maxPasses:1, readerLayout:nil, generateBibliography:true)
        XCTAssertEqual(limited.auxiliary.status, .passLimit)
        XCTAssertNil(limited.auxiliary.cycleLength)
        XCTAssertEqual(limited.auxiliary.unstableFiles, ["main.aux","main.bbl"])
    }
}

extension BibTeXTests {
    func testCasePreservedFromCitationAndBoundedEntryStrings() throws {
        let aux = #"\citation{label}"# + "\n" + #"\bibdata{db}"# + "\n" + #"\bibstyle{compact}"#
        let bst = #"""
        ENTRY {title} {} {saved}
        FUNCTION {book} {title 'saved := cite$ write$ " " write$ saved text.length$ int.to.str$ write$ newline$}
        READ ITERATE {call.type$}
        """#
        let bib = "@book{LABEL,title={" + String(repeating:"a",count:510) + "}}"
        let result = try BarenBibTeX.generate(auxiliary:aux,files:["compact.bst":bst,"db.bib":bib])
        XCTAssertEqual(result.bibliography,"label 500\n")
        XCTAssertEqual(result.warnings.count,1)
    }

    func testNameInitialsProtectedTextAndOutputOnWrite() throws {
        let bst = #"""
        ENTRY {author} {} {}
        FUNCTION {book} {author #1 "{f.~}{vv~}{ll}" format.name$ write$ newline$
          "   " write$ newline$ "" write$ newline$ "log" top$}
        READ ITERATE {call.type$}
        """#
        let aux = #"\citation{a}"# + "\n" + #"\bibdata{data}"# + "\n" + #"\bibstyle{names}"#
        let result = try BarenBibTeX.generate(auxiliary:aux,files:["names.bst":bst,"data.bib":#"@book{a,author={{\'E}mile Jean-Paul de la Mare}}"#])
        XCTAssertEqual(result.bibliography,#"{\'E}.~J.-P. de~la Mare"# + "\n\n")
        XCTAssertEqual(result.messages,["log"])
    }
}

extension BibTeXTests {
    func testConcatenatedWhitespaceAndCitationKeyGrammar() throws {
        let aux = #"\citation{o'hara,foo(bar),a)}"# + "\n" + #"\bibdata{db}"# + "\n" + #"\bibstyle{custom}"#
        let bib = #"""
        @string{x={ x } # { y }}
        @book{o'hara,title={L} # x # {R}}
        @book(foo(bar),title={ leading } # { and trailing })
        @book(a),title=x)
        """#
        let bst = #"""
        ENTRY {title} {} {}
        FUNCTION {emit} { cite$ write$ "[" write$ title write$ "]" write$ newline$ }
        READ ITERATE {emit}
        """#
        let result = try BarenBibTeX.generate(auxiliary:aux,files:["custom.bst":bst,"db.bib":bib])
        XCTAssertEqual(result.bibliography, "o'hara[L x y R]\nfoo(bar)[leading and trailing]\na)[x y]\n")
    }

    func testEmptyBibliographyWarning() throws {
        let doc = try Baren.compile(entry:"main.tex", files:["main.tex":#"\documentclass{baren}\makeatletter\begin{document}X\@latex@warning{Empty list}\end{document}"#])
        XCTAssertTrue(doc.messages.contains("\nLaTeX Warning: Empty list on input line 1.\n"))
    }
}

extension BibTeXTests {
    func testParentReferenceUsesCitationSpellingAndRecordsStartOnFreshLines() throws {
        let aux = #"\citation{child,parent,*}"# + "\n" + #"\bibdata{db}"# + "\n" + #"\bibstyle{custom}"#
        let bib = #"""
        @inproceedings{child,title={Paper},crossref={Parent}}
        @proceedings{Parent,title={Book}} @book{ignored,title={Ignore this record}}
        """#
        let bst = #"""
        ENTRY {title} {} {}
        FUNCTION {emit} { cite$ write$ crossref missing$ 'skip$ { "=" write$ crossref write$ } if$ newline$ }
        READ ITERATE {emit}
        """#
        let result = try BarenBibTeX.generate(auxiliary:aux,files:["custom.bst":bst,"db.bib":bib])
        XCTAssertEqual(result.bibliography, "child=parent\nparent\n")
    }
}
