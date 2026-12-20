import Foundation
import XCTest
@testable import BarenCore

final class TypesettingRequirementTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source])
    }

    func testOnlyAnExecutedPrimitiveIdentifiesAProfileRequirement() throws {
        for (input, expected, reason) in [
            (#"\jfont\textface=upjisr-h at 10pt"#, TypesettingRequirement.japaneseFontDefinition, "Unsupported font definition"),
            (#"\tfont\textface=upjisr-v at 10pt"#, .japaneseFontDefinition, "Unsupported font definition"),
            (#"\def\useimage{\pdfximage}\useimage{one.png}"#, .directPDFImage, #"Unsupported control sequence \pdfximage"#),
            (#"\pdfstartlink goto name{a}"#, .directPDFNavigation, "PDF links require direct PDF output"),
            (#"\pdfdest name{a}xyz"#, .directPDFNavigation, #"Unsupported control sequence \pdfdest"#),
            (#"\pdfoutline goto name{a}{A}"#, .directPDFNavigation, #"Unsupported control sequence \pdfoutline"#)
        ] {
            XCTAssertThrowsError(try compile(input)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.requirement, expected)
                XCTAssertEqual(d.reason, reason)
                do {
                    let data = try JSONEncoder().encode(d)
                    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    XCTAssertEqual(Set(fields.keys), ["point", "reason", "inputStack"])
                } catch { XCTFail(String(describing: error)) }
            }
        }
        _ = try compile(#"\def\pdfximage{A}\def\jfont{B}\pdfximage\jfont"#)
        _ = try compile(#"\def\pdfdest{A}\pdfdest\iffalse\pdfstartlink\fi"#)
        for input in [#"\errmessage{Unsupported font definition}"#, #"\undefinedmacro"#] {
            XCTAssertThrowsError(try compile(input)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertNil(d.requirement)
            }
        }
    }

    func testOnlyAMissingRequiredImageHasAnInputRequirement() throws {
        func run(_ body: String) throws {
            let source = #"\documentclass{baren}\begin{document}"# + "\n" + body + "\n" + #"\end{document}"#
            _ = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                         engineProfile: .pdfTeX)
        }
        try run(#"X\pdffilesize{absent.png}Y"#)
        for (body, missing) in [
            (#"\pdfximage{absent.png}"#, true),
            (#"\def\part{plot}\immediate\pdfximage{\part.png}"#, true),
            (#"\pdfximage{}"#, false),
            (#"\pdfximage{^^ff.png}"#, false),
            (#"\pdfximage{../outside.png}"#, false),
            (#"\pdfximage width 12pt {absent.png}"#, false),
            (#"\errmessage{Missing PDF image input}"#, false)
        ] {
            XCTAssertThrowsError(try run(body), body) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.requirement, missing ? .missingImageInput : nil, body)
                if missing {
                    XCTAssertEqual(d.reason, "Missing PDF image input")
                    XCTAssertEqual(d.point.line, 2)
                    XCTAssertEqual(d.point.file, "main.tex")
                }
            }
        }
    }

    func testAQueuedCommandKeepsItsRequirementWithoutAFileFrame() throws {
        let job = EngineJob(project: try ProjectInputs(files: [:]))
        let origin = SourcePoint(file: "queued.tex", line: 17, column: 3)
        try job.push([TeXToken(symbol: .control("pdfstartlink"), point: origin)])
        XCTAssertThrowsError(try job.run("queued.tex", resumingPreamble: true)) { error in
            guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
            XCTAssertEqual(d.point, origin)
            XCTAssertTrue(d.inputStack.isEmpty)
            XCTAssertEqual(d.requirement, .directPDFNavigation)
        }
    }

    func testMissingPhysicalDVIEncodingIsSeparateFromTheDiagnosticText() throws {
        let pages = try compile("Hello")
        XCTAssertThrowsError(try pages.classicDVI()) { error in
            guard let d = error as? BarenError else { return XCTFail(String(describing: error)) }
            XCTAssertEqual(d.requirement, .encodedDVIGlyph)
            XCTAssertNil(BarenError(d.description).requirement)
        }
    }
}
