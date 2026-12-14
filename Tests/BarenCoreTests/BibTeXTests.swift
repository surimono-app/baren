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
