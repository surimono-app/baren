import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphHyphenatorTests: XCTestCase {
    private let size = 10 * scaledPointsPerPoint
    private let point = SourcePoint(file: "word.tex", line: 1, column: 3)

    private func fragment(_ text: String, font: BarenFontFace = .regular) -> Fragment {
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
