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
            (#"\def\useimage{\pdfximage}\useimage{one.png}"#, .directPDFImage, #"Unsupported control sequence \pdfximage"#)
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
        for input in [#"\errmessage{Unsupported font definition}"#, #"\undefinedmacro"#] {
            XCTAssertThrowsError(try compile(input)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertNil(d.requirement)
            }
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
