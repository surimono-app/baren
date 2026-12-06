import XCTest
@testable import BarenCore

final class IndexPassTests: XCTestCase {
    // No class is required to exercise the virtual file scheduler.
    private let input = #"""
    \def\thepage{1}\makeindex
    \begin{document}
    \IfFileExists{main.ind}{\typeout{INDEX PRESENT}}{\typeout{INDEX ABSENT}}%
    X\index{Ash}
    \end{document}
    """#

    func testGeneratorIsOptionalAndCanReplaceExistingIndex() throws {
        var files = ["main.tex": input]
        var cache = BarenCompilationCache()
        func build(_ enabled: Bool) throws -> CompilationOutput {
            try cache.compileProject(entry: "main.tex", files: files, generateIndex: enabled)
        }
        let raw = try build(false)
        XCTAssertNotNil(raw.auxiliary.files["main.idx"])
        XCTAssertNil(raw.auxiliary.files["main.ind"])
        let generated = try build(true)
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertEqual(generated.auxiliary.status, .stable)
        XCTAssertTrue(generated.document.messages.contains("INDEX PRESENT"))
        XCTAssertEqual(generated.auxiliary.files["main.ind"], try BackOfBookIndex.generate(#"\indexentry{Ash}{1}"#))
        _ = try build(true)
        XCTAssertTrue(cache.reusedLastCompilation)
        files["main.ind"] = "outdated"
        XCTAssertEqual(try build(true).auxiliary.files["main.ind"], generated.auxiliary.files["main.ind"])
        XCTAssertFalse(cache.reusedLastCompilation)
    }

    func testPassLimitAndEmptyIndex() throws {
        let empty = input.replacingOccurrences(of: #"\index{Ash}"#, with: "")
        let limited = try Baren.compileProject(entry: "main.tex", files: ["main.tex": empty], maxPasses: 1, readerLayout: nil, generateIndex: true)
        XCTAssertEqual(limited.auxiliary.status, .passLimit)
        XCTAssertEqual(limited.auxiliary.files["main.ind"], "")
        let final = try Baren.compileProject(entry: "main.tex", files: ["main.tex": empty], readerLayout: nil, generateIndex: true)
        XCTAssertEqual(final.auxiliary.status, .stable)
        XCTAssertTrue(final.document.messages.contains("INDEX PRESENT"))
    }

    func testIndexFeedbackCycleIsDiagnosed() throws {
        let source = #"""
        \def\thepage{1}\makeindex
        \def\theindex{}\def\endtheindex{}\def\item{}%
        \def\markash{\global\let\ashseen\relax}
        \begin{document}
        \InputIfFileExists{main.ind}{}{}%
        X\ifdefined\ashseen\index{Oak}\else\index{Ash@\markash}\fi
        \end{document}
        """#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], readerLayout: nil, generateIndex: true)
        XCTAssertEqual(output.auxiliary.status, .cycle)
        XCTAssertEqual(output.auxiliary.passes, 3)
        XCTAssertTrue(output.document.messages.contains("Cross-reference cycle detected"))
    }

    func testConditionalIndexIsRetainedByThePassThatReadsIt() throws {
        let source = #"""
        \documentclass{baren}\def\thepage{1}
        \IfFileExists{main.ind}{}{\makeindex}
        \begin{document}\IfFileExists{main.ind}{Present}{Absent}\index{alpha}\end{document}
        """#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], readerLayout: nil, generateIndex: true)
        XCTAssertEqual(output.auxiliary.passes, 2)
        XCTAssertEqual(output.auxiliary.status, .stable)
        XCTAssertEqual(output.auxiliary.files["main.ind"], try BackOfBookIndex.generate(#"\indexentry{alpha}{1}"#))
        XCTAssertTrue(output.document.pages.flatMap(\.runs).map(\.text).joined().contains("Present"))
    }

}
