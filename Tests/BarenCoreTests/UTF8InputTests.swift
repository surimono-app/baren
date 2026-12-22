import Foundation
import XCTest
@testable import BarenCore

final class UTF8InputTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/utf8-input")
    }

    private func compile(_ source: String, bytes: [String: Data] = [:]) throws -> PageDocument {
        // A supplied class selects LaTeX input rules. Its body uses the built-in
        // page profile so these core tests do not need a host TeX installation.
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{utf8probe}"#),
            "utf8probe.cls": #"\ProvidesClass{utf8probe}\LoadClass{baren}\def\small{\@setfontsize\small\@ixpt{11}}"#
        ], byteFiles: bytes, fontProfile: .computerModern).document
    }

    private func check(_ name: String) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let expected = try JSONDecoder().decode([String].self,
            from: Data(contentsOf: fixtures.appendingPathComponent(name + ".expected.json")))
        let result = try compile(source)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN:") }, expected, name)
        return result
    }

    func testAccentsMatchOriginalLaTeXDimensionsInRomanBoldItalicSmallAndSlanted() throws {
        _ = try check("accents")
    }

    func testEncodingDispatchProtectedDefinitionsAndDeclaredUnicodeMatchLaTeX() throws {
        let document = try check("dispatch")
        XCTAssertTrue(document.pages.flatMap(\.runs).contains { $0.texFont == "cmbxti10" })
        _ = try check("redefinition")
    }

    func testProtectedWritesPreserveUTF8WithoutNormalizingCombiningSequences() throws {
        _ = try check("writes")
    }

    func testRawInputAndExplicitCategoriesRemainAvailable() throws {
        _ = try check("raw")
        let document = try compile(#"""
        \catcode195=13\catcode169=13\def^^c3{A}\def^^a9{B}
        \documentclass{article}\begin{document}é\end{document}
        """#)
        XCTAssertEqual(document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined(), "AB")
    }

    func testControlCharacterCategoriesAndRawInputMatchTheOriginalFormat() throws {
        _ = try check("controls")
        _ = try check("control-overrides")
        _ = try check("controls-raw-before-class")
    }

    func testControlCharacterInputRetainsActiveAndInvalidDiagnostics() throws {
        XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}^^_\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unicode character"), String(describing: $0))
        }
        XCTAssertThrowsError(try compile(#"\UseRawInputEncoding\documentclass{article}\begin{document}^^_\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Invalid input character"), String(describing: $0))
        }
        let bare = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":
            #"\typeout{BAREN:\the\catcode0/\the\catcode31}"#])
        XCTAssertTrue(bare.messages.contains("BAREN:9/12"))
    }

    func testRingAndDotCompositesPreserveCharacterKernsAndLigaturesAtBoundaries() throws {
        _ = try check("composites")
    }

    func testUnicodeErrorOriginSurvivesOnlyTheFormatExpansion() throws {
        let literal = #"Unicode character X not set up for use with LaTeX"#
        let report = #"\@latex@error{"# + literal + "}{}"
        for body in [
            report,
            #"\let\saved\@latex@error\saved{"# + literal + "}{}",
            #"\def\UTFviii@undefined@err#1{"# + report + #"}湖"#,
            #"\def\issue{"# + report + #"}\issue"#,
            #"\def\issue#1#2#3{#1{"# + literal + #"}{}}\expandafter\issue\UTFviii@undefined@err X"#
        ] {
            let source = #"\documentclass{article}\begin{document}\makeatletter"# + body + #"\end{document}"#
            XCTAssertThrowsError(try compile(source)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.reason, "LaTeX error: " + literal)
                XCTAssertEqual(d.operation, .errorMessage)
                XCTAssertNil(d.requirement)
            }
        }
        for body in ["湖", "🙂", #"\def\unknown{湖}\unknown"#,
                     #"\edef\x{湖}\x"#, #"\hskip1pt湖"#, #"\begin{tabular}{c}湖\end{tabular}"#,
                     #"\UTFviii@undefined@err{:X}"#, #"\catcode1=13 ^^A"#,
                     #"\let\saved\UTFviii@undefined@err\let\UTFviii@undefined@err\saved 湖"#] {
            let source = #"\documentclass{article}\begin{document}\makeatletter "# + body + #"\end{document}"#
            XCTAssertThrowsError(try compile(source)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertTrue(d.reason.hasPrefix("LaTeX error: Unicode character "), d.reason)
                XCTAssertTrue(d.reason.hasSuffix(" not set up for use with LaTeX"), d.reason)
                XCTAssertNil(d.operation, body)
            }
        }
    }

    func testReloadedUTF8HandlerAndReplacedMessage() throws {
        // A change of input encoding can reinstall the format definition
        // from utf8.def with different source points.
        let definitions = EngineJob.utf8InputDefinitions
        let start = try XCTUnwrap(definitions.range(of: #"\def\UTFviii@undefined@err"#))
        let end = try XCTUnwrap(definitions.range(of: #"\def\UTFviii@checkseq"#))
        let source = #"\documentclass{article}\begin{document}\makeatletter"# +
            "\n" + definitions[start.lowerBound..<end.lowerBound] + "\n" + #"湖\end{document}"#
        XCTAssertThrowsError(try compile(source)) { error in
            guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
            XCTAssertTrue(d.reason.contains("U+6E56"), d.reason)
            XCTAssertNil(d.operation)
        }
        let replaced = #"""
            \documentclass{article}\begin{document}\makeatletter
            \def\issue#1#2#3{\take#1#2\stop}
            \def\take#1#2#3\stop{#1{#2nicode character X not set up for use with LaTeX}{}}
            \expandafter\issue\UTFviii@undefined@err X\end{document}
            """#
        XCTAssertThrowsError(try compile(replaced)) { error in
            guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
            XCTAssertEqual(d.reason, "LaTeX error: Unicode character X not set up for use with LaTeX")
            XCTAssertEqual(d.operation, .errorMessage)
        }
    }

    func testUndeclaredUnicodeAndInvalidDeclarationsAreDiagnosed() throws {
        for source in [
            #"\documentclass{article}\begin{document}🙂\end{document}"#,
            #"\documentclass{article}\begin{document}é\end{document}"#,
            #"\documentclass{article}\DeclareUnicodeCharacter{110000}{X}\begin{document}X\end{document}"#
        ] {
            XCTAssertThrowsError(try compile(source)) {
                XCTAssertTrue(String(describing: $0).contains("Unicode"), String(describing: $0))
            }
        }
    }

    func testUnicodeMacroDefinedBeforeExternalClassRetainsTheDiagnosedBoundary() throws {
        // LaTeX enables UTF-8 in its format; Baren currently selects it when
        // loading an external class. Preserve the explicit limitation until
        // format selection can coexist with the bare-engine Unicode contract.
        let source = #"\def\Accent{é}\documentclass{article}\begin{document}\Accent\end{document}"#
        XCTAssertThrowsError(try compile(source)) {
            let diagnostic = $0 as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.point, SourcePoint(file: "main.tex", line: 1, column: 13))
            XCTAssertTrue(diagnostic?.reason.contains("Glyph U+E9") == true)
        }
    }

    func testMalformedPhysicalOctetReportsTheOriginalSourceLocation() throws {
        let document = #"\documentclass{article}\begin{document}\input{bad}\end{document}"#
        XCTAssertThrowsError(try compile(document, bytes: ["bad.tex": Data([65, 10, 0xED])])) {
            let diagnostic = $0 as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.point, SourcePoint(file: "bad.tex", line: 2, column: 1))
            XCTAssertTrue(diagnostic?.reason.contains("0xED") == true)
        }
    }
}
