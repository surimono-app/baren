import XCTest
@testable import BarenCore

final class IncludePartTests: XCTestCase {
    private let head = #"\documentclass{baren}\newcounter{itemno}"#
    private let body = #"\begin{document}First: \ref{a}, last: \ref{b}.\include{parts/a.tex}\include{parts/b}\end{document}"#
    private let parts = [
        "parts/a.tex": #"\refstepcounter{itemno}\label{a}Alpha."#,
        "parts/b.tex": #"\refstepcounter{itemno}\label{b}Beta."#
    ]

    private func build(_ main: String, files: [String:String], limit: Int = 5) throws -> CompilationOutput {
        var project = files
        project["main.tex"] = main
        return try Baren.compileProject(entry: "main.tex", files: project, maxPasses: limit)
    }

    func testIncludeRoutesLabelsAndRestoresSkippedCounters() throws {
        let full = try build(head + body, files: parts)
        XCTAssertEqual(full.auxiliary.status, .stable)
        XCTAssertEqual(full.auxiliary.unresolved, [])
        XCTAssertEqual(full.document.pages.count, 3)
        XCTAssertEqual(full.auxiliary.files["main.aux"], "\\@input{parts/a.aux}\n\\@input{parts/b.aux}\n")
        let child = try XCTUnwrap(full.auxiliary.files["parts/a.aux"])
        XCTAssertTrue(child.contains(#"\newlabel{a}{{1}{2}"#))
        XCTAssertTrue(child.contains(#"\setcounter{itemno}{1}"#))
        var prior = full.auxiliary.files
        prior["parts/b.tex"] = parts["parts/b.tex"]
        let partial = try build(head + #"\def\partname{parts/b}\includeonly{\partname.tex}"# + body, files: prior)
        XCTAssertEqual(partial.auxiliary.unresolved, [])
        XCTAssertEqual(partial.document.pages.count, 2)
        XCTAssertFalse(partial.document.inputs.contains("parts/a.tex"))
        XCTAssertNil(partial.auxiliary.files["parts/a.aux"])
        XCTAssertEqual(partial.auxiliary.files["parts/b.aux"], full.auxiliary.files["parts/b.aux"])
        let fresh = try build(head + #"\includeonly{parts/b}"# + body, files: parts)
        XCTAssertEqual(fresh.auxiliary.unresolved, ["a"])
        XCTAssertTrue(try XCTUnwrap(fresh.auxiliary.files["parts/b.aux"]).contains(#"\newlabel{b}{{1}{2}"#))
    }

    func testExcludedChapterKeepsItsLabelsDuringARerunOfAnotherChapter() throws {
        let full = try build(head + body, files: parts)
        var prior = full.auxiliary.files
        prior["parts/b.tex"] = #"\setcounter{itemno}{4}"# + parts["parts/b.tex"]!
        let partial = try build(head + #"\includeonly{parts/b}"# + body, files: prior)
        XCTAssertEqual(partial.auxiliary.status, .stable)
        XCTAssertEqual(partial.auxiliary.passes, 2)
        XCTAssertEqual(partial.auxiliary.unresolved, [])
        XCTAssertNil(partial.auxiliary.files["parts/a.aux"])
        XCTAssertFalse(partial.document.inputs.contains("parts/a.tex"))
        XCTAssertEqual(partial.document.pages.count, 2)
        XCTAssertEqual(partial.document.pages.first?.runs.map(\.text).joined(), "First:1,last:5.")
        // The skipped chapter's checkpoint restores the logical page counter.
        XCTAssertTrue(try XCTUnwrap(partial.auxiliary.files["parts/b.aux"]).contains(#"\newlabel{b}{{5}{3}"#))
    }

    func testChangedChildAloneDrivesReruns() throws {
        let full = try build(head + body, files: parts)
        var inputs = parts.merging(full.auxiliary.files) { _, new in new }
        inputs["parts/a.tex"] = #"\setcounter{itemno}{4}"# + parts["parts/a.tex"]!
        let one = try build(head + body, files: inputs, limit: 1)
        XCTAssertEqual(one.auxiliary.status, .passLimit)
        XCTAssertEqual(one.auxiliary.unstableFiles, ["parts/a.aux", "parts/b.aux"])
        let done = try build(head + body, files: inputs)
        XCTAssertEqual(done.auxiliary.status, .stable)
        XCTAssertEqual(done.auxiliary.passes, 2)
        XCTAssertTrue(try XCTUnwrap(done.auxiliary.files["parts/b.aux"]).contains(#"\newlabel{b}{{6}{3}"#))
    }

    func testNoFilesAndNestedIncludes() throws {
        let readOnly = try build(head + #"\nofiles"# + body, files: parts)
        XCTAssertEqual(readOnly.document.pages.count, 3)
        XCTAssertEqual(readOnly.auxiliary.files, [:])
        XCTAssertThrowsError(try build(head + body, files: ["parts/a.tex":#"\include{nested}"#])) {
            XCTAssertTrue(String(describing:$0).contains("cannot be nested"), String(describing:$0))
        }
        XCTAssertThrowsError(try build(head + #"\begin{document}\includeonly{}X\end{document}"#, files: [:]))
    }
}
