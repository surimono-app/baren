import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphHyphenatorTests: XCTestCase {
    private let size = 10 * scaledPointsPerPoint
    private let point = SourcePoint(file: "word.tex", line: 1, column: 3)

    private func fragment(_ text: String, font: TextFace = .regular) -> Fragment {
        Fragment(font: font, text: text, source: point, link: nil, size: size, width: 0)
    }

    private func word(_ text: String, language: Int = 0) -> ParagraphWord {
        var word = ParagraphWord()
        word.hasLeadingInterwordGlue = true
        word.language.id = language
        word.fragments = [fragment(text)]
        return word
    }

    private func spellings(_ words: [ParagraphWord]) -> [String] {
        words.map { $0.fragments.map(\.text).joined() }
    }

    func testLeadingPunctuationIsNotPartOfTheWordOrItsMinima() throws {
        let faces = try LayoutTextMetrics(regular: EngineJob.fixedFontMetrics.get())
        var hyphenator = ParagraphHyphenator()
        hyphenator.merge(["boson": [1, 2, 3], "remarkable": [2, 6]], language: 0)
        var quoted = word("``Boson")
        quoted.language.leftMinimum = 2
        quoted.language.rightMinimum = 3
        var parameters = ParagraphParameters()
        let split = try hyphenator.splitting([quoted, word("23:(remarkable),"), word("X:remarkable")],
                                              pass: .exceptionsOnly, parameters: parameters, textFaces: faces)
        XCTAssertEqual(spellings(split), ["``Bo", "son", "23:(re", "mark", "able),", "X:remarkable"])
        parameters.uppercaseHyphenation = 0
        let intact = try hyphenator.splitting([quoted], pass: .exceptionsOnly, parameters: parameters, textFaces: faces)
        XCTAssertEqual(spellings(intact), ["``Boson"])
    }

    func testReconstructionDoesNotJoinSeparateOpeningQuotes() throws {
        let regular = try StockTextFace.select(.regular, at: size)
        let faces = LayoutTextMetrics(regular: regular.metrics, profile: .computerModern)
        var hyphenator = ParagraphHyphenator()
        hyphenator.merge(["efficient": [2, 4]], language: 0)
        var marked = word("`")
        marked.fragments += [fragment("`ef"), fragment("ficient")]
        let split = try hyphenator.splitting([marked], pass: .exceptionsOnly,
                                              parameters: ParagraphParameters(), textFaces: faces)
        XCTAssertEqual(spellings(split), ["``ef", "fi", "cient"])
        XCTAssertEqual(split.first?.fragments.map(\.text), ["`", "`ef"])
    }

    func testLeadingLinkBoundariesStayWithTheFirstHyphenatedPiece() throws {
        let faces = try LayoutTextMetrics(regular: EngineJob.fixedFontMetrics.get())
        var hyphenator = ParagraphHyphenator()
        hyphenator.merge(["remarkable": [2, 6]], language: 0)
        let boundary = PDFLinkBoundary(start: nil, source: point)
        let marker = Fragment(mark: .pdfLink(boundary), text: "", source: point, link: nil, size: size, width: 0)
        var linked = word("remarkable")
        linked.fragments.insert(contentsOf: [marker, marker], at: 0)
        var initial = linked
        initial.hasLeadingInterwordGlue = false
        var interrupted = word("re")
        interrupted.fragments += [marker, fragment("markable")]
        let split = try hyphenator.splitting([linked, initial, interrupted], pass: .exceptionsOnly,
                                              parameters: ParagraphParameters(), textFaces: faces)
        XCTAssertEqual(spellings(split), ["re", "mark", "able", "remarkable", "remarkable"])
        XCTAssertEqual(split.map { $0.fragments.compactMap(\.mark).count }, [2, 0, 0, 2, 1])
        XCTAssertEqual(split.first?.fragments.prefix(2).compactMap(\.mark).count, 2)
    }

    func testTrailingLinkBoundariesStayOutsideALigatureAndItsDiscretionary() throws {
        let faces = try LayoutTextMetrics(regular: EngineJob.fixedFontMetrics.get())
        var hyphenator = ParagraphHyphenator()
        hyphenator.merge(["efficient": [2, 4]], language: 0)
        let boundary = PDFLinkBoundary(start: nil, source: point)
        let marker = Fragment(mark: .pdfLink(boundary), text: "", source: point, link: nil, size: size, width: 0)
        var linked = word("eff")
        linked.fragments += [fragment("icient"), marker, marker]
        var only = word("")
        only.fragments = [marker]
        let split = try hyphenator.splitting([linked, only], pass: .exceptionsOnly,
                                              parameters: ParagraphParameters(), textFaces: faces)
        XCTAssertEqual(spellings(split), ["ef", "fi", "cient", ""])
        XCTAssertEqual(split.map { $0.fragments.compactMap(\.mark).count }, [0, 0, 2, 1])
        XCTAssertEqual(split.dropLast().last?.fragments.suffix(2).compactMap(\.mark).count, 2)
    }

    func testExceptionsOverridePatternsEvenWhenTheReplacementListIsEmpty() throws {
        let faces = try LayoutTextMetrics(regular: EngineJob.fixedFontMetrics.get())
        let name = "internationalization"
        let input = [word(name)]
        var hyphenator = ParagraphHyphenator()
        func split(_ pass: ParagraphHyphenator.Pass) throws -> [String] {
            try spellings(hyphenator.splitting(input, pass: pass, parameters: ParagraphParameters(), textFaces: faces))
        }
        XCTAssertEqual(try split(.exceptionsOnly), [name])
        XCTAssertEqual(try split(.withPatterns), ["in", "ter", "na", "tion", "al", "iza", "tion"])
        hyphenator.merge([name: [5]], language: 0)
        XCTAssertEqual(try split(.withPatterns), ["inter", "nationalization"])
        hyphenator.merge([name: []], language: 0)
        XCTAssertEqual(try split(.withPatterns), [name])
        XCTAssertEqual(try split(.exceptionsOnly), [name])
    }

    func testPerWordLanguageAndMinimaSurviveLaterParameterChanges() throws {
        var hyphenator = ParagraphHyphenator()
        hyphenator.merge(["abcdefghij": [2, 4, 7, 8]], language: 23)
        hyphenator.merge(["abcdefghij": [3]], language: 0)
        let special = word("abcdefghij", language: 23)
        var limited = special
        limited.language.leftMinimum = 3
        limited.language.rightMinimum = 4
        var current = ParagraphParameters()
        current.language = 1
        current.leftHyphenMinimum = 8
        current.rightHyphenMinimum = 8
        current.uppercaseHyphenation = 0
        let words = [special, limited, word("abcdefghij"), word("abcdefghij", language: 24), word("Abcdefghij")]
        let faces = try LayoutTextMetrics(regular: EngineJob.fixedFontMetrics.get())
        let split = try hyphenator.splitting(words, pass: .withPatterns, parameters: current, textFaces: faces)
        XCTAssertEqual(spellings(split), ["ab", "cd", "efg", "hij", "abcd", "efghij", "abc", "defghij", "abcdefghij", "Abcdefghij"])
    }

    // This checks snapshot isolation, not the TeX scope of declarations.
    func testChangingTheFontPolicyDoesNotMutateAnEarlierSnapshot() throws {
        var outer = ParagraphHyphenator()
        outer.merge(["example": [2]], language: 0)
        var child = outer
        child.setHyphenation(false, for: .bold)
        child.merge(["example": [4]], language: 0)
        let faces = try LayoutTextMetrics(regular: EngineJob.fixedFontMetrics.get())
        let regular = word("example")
        var bold = regular
        bold.fragments[0].font = .bold
        var initial = regular
        initial.hasLeadingInterwordGlue = false
        var explicit = regular
        explicit.hyphenAtBreak = fragment("-")
        let words = [regular, bold, initial, explicit]
        func split(_ policy: ParagraphHyphenator) throws -> [String] {
            try spellings(policy.splitting(words, pass: .exceptionsOnly, parameters: ParagraphParameters(), textFaces: faces))
        }
        XCTAssertEqual(try split(outer), ["ex", "ample", "ex", "ample", "example", "example"])
        XCTAssertEqual(try split(child), ["exam", "ple", "example", "example", "example"])
        child.setHyphenation(true, for: .bold)
        XCTAssertEqual(try split(child), ["exam", "ple", "exam", "ple", "example", "example"])
    }

    func testPackedParagraphInheritsTheOuterExceptionTable() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\parindent=0pt
        \textwidth=27pt\relax\rightskip=0pt plus1fil\pretolerance=-1
        \begin{document}\hyphenation{abc-def-ghi-jkl}
        \setbox0=\vbox{\noindent X abcdefghijkl Y\par}
        \noindent\box0\par\end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                         fontProfile: .computerModern, engineProfile: .dvi)
        let runs = document.pages.flatMap(\.runs)
        let lines = Dictionary(grouping: runs, by: \.ySP).sorted { $0.key < $1.key }
        XCTAssertEqual(lines.map { $0.value.map(\.text).joined() }, ["X", "abc-", "def-", "ghijkl", "Y"])
    }

    private func lines(after body: String, language: Int = 0, sentence: String = "X abcdefghijkl Y") throws -> [String] {
        let probe = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \textwidth=345pt\textheight=550pt\onecolumn\raggedbottom\pagestyle{empty}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{htbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\parindent=0pt
        \begin{document}\#(body)
        \language=\#(language)\relax\hsize=27pt\relax\rightskip=0pt plus1fil\pretolerance=-1
        \noindent \#(sentence)\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": probe],
                                    fontProfile: .computerModern, engineProfile: .dvi)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(doc.pages.count, 1)
        let lines = Dictionary(grouping: page.runs, by: \.ySP).sorted { $0.key < $1.key }
        return lines.map { $0.value.map(\.text).joined() }
    }

    func testDeclarationInADiscardedBoxReachesTheEnclosingParagraph() throws {
        // Discarding a box does not undo the change to the exception table.
        for box in [
            #"\setbox0=\vbox{\noindent Z\hyphenation{abc-def-ghi-jkl}\par}"#,
            #"\setbox0=\vbox{\noindent Z\setbox1=\vbox{\noindent Z\hyphenation{abc-def-ghi-jkl}\par}\par}"#
        ] {
            XCTAssertEqual(try lines(after: box), ["X", "abc-", "def-", "ghijkl", "Y"], box)
        }
        let clear = #"\hyphenation{abc-def-ghi-jkl}\setbox0=\vbox{\noindent Z\hyphenation{abcdefghijkl}\par}"#
        XCTAssertEqual(try lines(after: clear), ["X", "abcdefghijkl", "Y"])
    }

    func testFigureAndFullWidthHeadingReturnOnlyTheDeclaredLanguageChanges() throws {
        let declaration = #"\noindent Z\language=23\relax\hyphenation{abc-def-ghi-jkl}\par"#
        for box in [#"\begin{figure}[t]"# + declaration + #"\end{figure}"#, #"\twocolumn["# + declaration + "]"] {
            let body = #"\hyphenation{abcdefghijkl}"# + box
            XCTAssertEqual(try lines(after: body, language: 23), ["Z", "X", "abc-", "def-", "ghijkl", "Y"], box)
            XCTAssertEqual(try lines(after: body), ["Z", "X", "abcdefghijkl", "Y"], box)
        }
    }

    func testInnerDeclarationAffectsWordsAlreadySeenInTheOuterParagraph() throws {
        let box = #"\setbox0=\vbox{\noindent Z\hyphenation{abc-def-ghi-jkl}\par}"#
        XCTAssertEqual(try lines(after: "", sentence: "X abcdefghijkl" + box + " Y"),
                       ["X", "abc-", "def-", "ghijkl", "Y"])
    }

    func testPackedParagraphReturnsTheEmittedFontPolicyInBothDirections() throws {
        // Exercise the layout events directly. Arbitrary changes to a shared
        // physical font via \hyphenchar are outside the supported input profile.
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\parindent=0pt
        \textwidth=27pt\relax\rightskip=0pt plus1fil\pretolerance=-1
        \begin{document}\hyphenation{abc-def-ghi-jkl}
        \noindent X abcdefghijkl Y\par\end{document}
        """#
        let files = try ProjectInputs(files: ["main.tex": source, "probe.cls": ""])
        let engine = try EngineJob(project: files, fontProfile: .computerModern).run("main.tex")
        for allowed in [true, false] {
            var layout = try ParagraphLayout.start(profile: .computerModern)
            try layout.consume(.fontHyphenation(.regular, allowed: !allowed))
            try layout.consume(.beginPackedParagraph(point))
            try layout.consume(.fontHyphenation(.regular, allowed: allowed))
            try layout.consume(.storePackedParagraph(firstID: 1, end: .delimiter))
            let doc = try layout.build(engine)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(),
                           allowed ? "Xabc-def-ghijklY" : "XabcdefghijklY")
        }
    }

    func testReconstructionKeepsTheFontSuffixAndForcedBreakOnTheLastPiece() throws {
        let regular = try StockTextFace.select(.regular, at: size)
        let faces = LayoutTextMetrics(regular: regular.metrics, profile: .computerModern)
        var hyphenator = ParagraphHyphenator()
        hyphenator.merge(["efficient": [2, 4]], language: 0)
        var input = word("ef")
        input.fragments += [fragment("ficient"), fragment("T", font: .bold)]
        input.breakPenalty = -10_000
        input.endsWithExplicitPenalty = true
        input.lineBreakStarred = true
        input.lineBreakExtra = TeXGlue(widthSP: 42)
        let split = try hyphenator.splitting([input], pass: .withPatterns, parameters: ParagraphParameters(), textFaces: faces)
        XCTAssertEqual(spellings(split), ["ef", "fi", "cientT"])
        XCTAssertEqual(split.map(\.isAutomaticHyphen), [true, true, false])
        XCTAssertEqual(split.map(\.breakPenalty), [0, 0, -10_000])
        XCTAssertEqual(split.map(\.endsWithExplicitPenalty), [false, false, true])
        XCTAssertEqual(split.map(\.lineBreakStarred), [false, false, true])
        XCTAssertEqual(split.map { $0.lineBreakExtra?.widthSP }, [nil, nil, 42])
        XCTAssertEqual(split.last?.fragments.map(\.font), [.regular, .bold])
    }
}
