import Foundation
import XCTest
@testable import BarenCore

final class EngineTests: XCTestCase {
    private func inProject<T>(_ files: [String:String], _ check: (URL) throws -> T) throws -> T {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (path,contents) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to:url)
        }
        return try check(root)
    }

    private func evaluate(_ source: String) throws -> EngineResult {
        try inProject(["main.tex":source]) { try TeXEngine.evaluate(entry:"main.tex",root:$0) }
    }
    private func text(_ result: EngineResult) -> String {
        result.events.compactMap { if case .text(let s,_) = $0 { return s }; return nil }.joined()
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }

    func testEdefScopeAndGlobalAssignment() throws {
        let r = try evaluate(#"\def\x{A}\edef\f{\x}\def\g{\x}{\def\x{B}\immediate\write16{INNER:\f/\g}}\def\x{C}\typeout{OUT:\f/\g}{\gdef\x{D}}\typeout{GLOBAL:\x}\bye"#)
        XCTAssertEqual(r.messages,["INNER:A/B","OUT:A/C","GLOBAL:D"])
    }
    func testDelimitedArgumentsAndFrozenMeaning() throws {
        let r = try evaluate(#"\def\swap#1,#2;{#2/#1}\let\old\swap\def\swap{new}\old{A,B},C;\bye"#)
        XCTAssertEqual(text(r),"C/A,B")
    }
    func testCsnameExpandafterAndNoexpand() throws {
        let r = try evaluate(#"\expandafter\def\csname mymacro\endcsname{M}\def\x{A}\edef\late{\noexpand\x}\def\x{B}\mymacro\late\bye"#)
        XCTAssertEqual(text(r),"MB")
    }
    func testNestedConditionals() throws {
        let r = try evaluate(#"\def\x{5}\ifnum\x>2 \ifdefined\missing BAD\else OK\fi\else BAD\fi\ifx\UndefinedLeftProbe\UndefinedRightProbe!\fi\bye"#)
        XCTAssertEqual(text(r),"OK!")
    }
    func testActiveCharacterTokenizedOnlyWhenRead() throws {
        let r = try evaluate(#"\def\literal{!}{\catcode`\!=13 \def!{YES}!}\literal!\bye"#)
        XCTAssertEqual(text(r),"YES!!")
    }
    func testCommentAndBlankLines() throws {
        let r = try evaluate("A% comment\nB\n\nC\\bye")
        XCTAssertEqual(text(r),"AB C")
        XCTAssertEqual(r.events.filter { if case .paragraph = $0 { return true }; return false }.count,1)
    }
    func testNewcommandDefaultAndParameters() throws {
        let r = try evaluate(#"\newcommand{\foo}[2][first]{#1/#2}\foo{A};\foo[next]{B}\bye"#)
        XCTAssertEqual(text(r),"first/A;next/B")
    }
    func testLengthsRoundInSpAndRestore() throws {
        let r = try evaluate(#"\setlength{\textwidth}{300pt}{\setlength{\textwidth}{240pt}}\textwidth=1in\relax\typeout{W=\the\textwidth}\bye"#)
        let dims: [Int64] = r.events.compactMap { if case .dimension("textwidth",let v) = $0 { return v }; return nil }
        XCTAssertEqual(dims,[19_660_800,15_728_640,19_660_800,4_736_286])
        XCTAssertEqual(r.messages,["W=72.26999pt"])
        XCTAssertEqual(texDimension("2.54cm"),4_736_274)
        XCTAssertEqual(texDimension("-.5pt"),-32768)
        XCTAssertNil(texDimension("99999999999in"))
    }
    func testLocalClassPackageAndDocument() throws {
        let result = try inProject([
            "main.tex": #"\documentclass{field}\begin{document}\section{Top}\input{body}\href{https://example.org}{Link}\newpage\label{end}\end{document}"#,
            "field.cls": #"\ProvidesClass{field}[test]\LoadClass{baren}\RequirePackage{style}\setlength{\textwidth}{240pt}"#,
            "style.sty": #"\ProvidesPackage{style}\def\@word{Hello}\def\greeting#1{\@word, #1!}\barenheader{FIELD}"#,
            "body.tex": #"\greeting{World}"#
        ]) { try TeXEngine.evaluate(entry:"main.tex",root:$0) }
        XCTAssertEqual(result.inputs,["main.tex","field.cls","style.sty","body.tex"])
        XCTAssertEqual(text(result),"Hello, World!")
        XCTAssertTrue(result.events.contains { if case .heading("Top",_) = $0 { return true }; return false })
        XCTAssertTrue(result.events.contains { if case .header("FIELD") = $0 { return true }; return false })
        XCTAssertTrue(result.events.contains { if case .link("https://example.org","Link",_) = $0 { return true }; return false })
        XCTAssertTrue(result.events.contains { if case .inlineAnchor("end",_) = $0 { return true }; return false })
    }
    func testUnknownCommandReportsFileAndLine() throws {
        XCTAssertThrowsError(try evaluate("ok\n\\notImplemented")) { e in
            let error = e as? EngineDiagnostic
            XCTAssertEqual(error?.point.file,"main.tex")
            XCTAssertEqual(error?.point.line,2)
            XCTAssertEqual(error?.point.column,1)
        }
    }
    func testLimitsAndInvalidStructure() {
        for bad in [#"\def\x{\x}\x"#, #"{unclosed"#, #"\iftrue unfinished"#, #"\edef\x{\unknown}"#, #"\def\f#2{#2}"#, #"\documentclass{article}"#, #"\documentclass[nosuch]{baren}"#, #"\write18{shell}"#, #"\input{../secrets}"#] {
            XCTAssertThrowsError(try evaluate(bad),bad)
        }
    }
    func testProjectFileIsolation() throws {
        try inProject(["main.tex":#"\input{alias.tex}"#]) { root in
            let outside = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            try Data("secret".utf8).write(to:outside)
            defer { try? FileManager.default.removeItem(at:outside) }
            try FileManager.default.createSymbolicLink(at:root.appendingPathComponent("alias.tex"),withDestinationURL:outside)
            XCTAssertThrowsError(try TeXEngine.evaluate(entry:"main.tex",root:root))
        }
    }
    func testImmediateMessagesAgainstInstalledPdfTeX() throws {
        let search = ProcessInfo.processInfo.environment["PATH", default: ""].split(separator: ":")
        let executable = search.map { URL(fileURLWithPath:String($0)).appendingPathComponent("pdftex") }
            .first { FileManager.default.isExecutableFile(atPath:$0.path) }
        guard let executable else { throw XCTSkip("Reference pdfTeX is unavailable") }
        let shared = #"""
        \def\x{A}\edef\f{\x}\def\g{\x}{\def\x{B}\immediate\write16{BAREN:INNER=\f/\g}}
        \def\x{C}\immediate\write16{BAREN:OUT=\f/\g}
        \def\swap#1,#2;{#2/#1}\immediate\write16{BAREN:SWAP=\swap{A,B},C;}
        \def\literal{!}{\catcode`\!=13 \def!{YES}\immediate\write16{BAREN:ACTIVE=!}}
        \immediate\write16{BAREN:LITERAL=\literal!}
        \end
        """#
        let result = try evaluate(shared)
        let initex = #"\catcode123=1 \catcode125=2 \catcode35=6 "# + "\n" + shared
        try inProject(["oracle.tex":initex]) { root in
            let proc = Process(), out = Pipe()
            proc.executableURL = executable
            proc.arguments = ["-ini","-etex","-no-shell-escape","-interaction=nonstopmode","-halt-on-error","oracle.tex"]
            proc.currentDirectoryURL = root
            proc.standardOutput = out
            proc.standardError = out
            try proc.run()
            let stdout = String(decoding:out.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
            proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus,0,stdout)
            let oracle = stdout.split(separator:"\n").map(String.init).filter { $0.hasPrefix("BAREN:") }
            XCTAssertEqual(oracle.count,5)
            XCTAssertEqual(result.messages,oracle)
        }
    }
    func testSameNameJobsUseIndependentState() async throws {
        try await withThrowingTaskGroup(of: [String].self) { group in
            for word in ["alpha","beta"] {
                group.addTask {
                    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
                    defer { try? FileManager.default.removeItem(at:root) }
                    let input = "\\def\\word{" + word + "}\\typeout{\\word}\\bye"
                    try Data(input.utf8).write(to:root.appendingPathComponent("main.tex"))
                    return try TeXEngine.evaluate(entry:"main.tex",root:root).messages
                }
            }
            var results: [String] = []
            for try await messages in group { results += messages }
            XCTAssertEqual(results.sorted(),["alpha","beta"])
        }
    }
    func testDisplayMathPreservesExpandedFormulaAndSource() throws {
        let result = try evaluate(#"\def\term{x_i}\[\term^2=\frac{a+b}{c}\]\bye"#)
        let formulas: [String] = result.events.compactMap {
            if case .displayMath(let source,let p) = $0 {
                XCTAssertEqual(p.file,"main.tex")
                XCTAssertEqual(p.line,1)
                return source
            }
            return nil
        }
        XCTAssertEqual(formulas,[#"x_i^2=\frac {a+b}{c}"#])
        for source in [#"\[x"#, #"\[\unknownmath\]"#, "$x"] {
            XCTAssertThrowsError(try evaluate(source))
        }
    }
    func testNoexpandExecutesUnexpandableCommandsAndFrozenAliases() throws {
        let r = try evaluate(#"\let\announce\message\noexpand\announce{OK}\def\x{BAD}\noexpand\x A\bye"#)
        XCTAssertEqual(r.messages,["OK"])
        XCTAssertEqual(text(r),"A")
    }
    func testNumericConditionalLeavesImmediateFiOrElseForItsOwnBranch() throws {
        let r = try evaluate(#"\ifnum1=1\fi\ifnum1=1\else BAD\fi\message{END}\bye"#)
        XCTAssertEqual(r.messages,["END"])
        XCTAssertEqual(text(r),"")
    }
}
