import Foundation
import XCTest
@testable import BarenCore

final class DvipsTextTests: XCTestCase {
    private func input(_ name: String) throws -> Data {
        let root = try ReferenceTeX.current.distribution()
        let relative = try XCTUnwrap(NFSSFontInventory.metricPaths[name + ".tfm"])
        return try Data(contentsOf: root.appendingPathComponent(relative))
    }

    func testNamesDoNotProvideMetricsOrEnableOtherEncodings() throws {
        for name in ["phvb", "ptmb"] {
            let face = try XCTUnwrap(BarenFontFace(rawValue: name))
            XCTAssertFalse(face.hasDeclaredSize)
            XCTAssertThrowsError(try StockTextFace.select(face, at: 655360))
            XCTAssertNil(PSNFSSTimesFace(rawValue: name))
            let source = "\\font\\sample=" + name + #" \sample 009\bye"#
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                byteFiles: [name + ".tfm": Data(PackageResources.ptmb7t_tfm)], fontProfile: .computerModern))
        }
        XCTAssertNil(BarenFontFace(rawValue: "phvb8r"))
        XCTAssertEqual(DisplayCatalogDigest.sha256(Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testDvipsAndPSNFSSHelveticaHaveSeparateDisplayCatalogs() throws {
        let source = #"\font\ruler=phvb \font\title=phvb7t \noindent{\ruler A}{\title A}\par\bye"#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
            byteFiles: ["phvb.tfm": try input("phvb")], fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.texFont), ["phvb", "phvb7t"])
        let html = try Baren.html(output.document)
        XCTAssertTrue(html.contains("BarenDvipsHerosphvb"))
        XCTAssertTrue(html.contains("BarenHerosphvb7t"))
    }

    func testOriginalMetricsDriveGlyphsLigaturesAndDVI() throws {
        let source = #"""
        \font\ruler=phvb at 8pt
        \font\heading=ptmb scaled 1100
        \noindent{\ruler 009}\quad{\heading 0 fi fl -- --- < > \char34}\par\bye
        """#
        let data = try ["phvb.tfm": input("phvb"), "ptmb.tfm": input("ptmb")]
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                byteFiles: data, fontProfile: .computerModern, engineProfile: engine).document
            let glyphs = document.pages.flatMap(\.runs)
            let numbers = glyphs.filter { $0.texFont == "phvb" }
            let title = glyphs.filter { $0.texFont == "ptmb" }
            XCTAssertEqual(numbers.map(\.advanceSP), [291504, 291504, 291504])
            XCTAssertEqual(numbers.map(\.sizeSP), [524288, 524288, 524288])
            XCTAssertEqual(title.first?.advanceSP, 360448)
            XCTAssertEqual(title.first?.sizeSP, 720896)
            XCTAssertEqual(title.compactMap(\.texSlot), [48, 174, 175, 177, 208, 60, 62, 34])
            XCTAssertEqual(title.map(\.text), ["0", "fi", "fl", "–", "—", "<", ">", "\""])
            let copy = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(document))
            let dvi = try document.classicDVI()
            XCTAssertEqual(try copy.classicDVI(), dvi)
            for name in ["phvb", "ptmb"] { XCTAssertNotNil(dvi.range(of: Data(name.utf8))) }
            let html = try Baren.html(copy)
            XCTAssertTrue(html.contains("BarenDvipsHerosphvb"))
            XCTAssertTrue(html.contains("BarenDvipsTermesptmb"))
            XCTAssertFalse(html.contains("BarenTermesptmb7t"))
            XCTAssertTrue(html.contains("GUST Font License"))
        }
    }

    func testDVIReplaysLinkedTextWithOriginalDimensions() throws {
        let source = #"""
        \documentclass{baren}
        \font\ruler=phvb at 8pt
        \font\heading=ptmb scaled 1100
        \pagestyle{empty}
        \begin{document}\noindent
        {\ruler\href{https://example.org/r}{g}}\kern20pt{\heading\href{https://example.org/h}{AV}}
        \end{document}
        """#
        let data = try ["phvb.tfm": input("phvb"), "ptmb.tfm": input("ptmb")]
        let document = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
            byteFiles: data, fontProfile: .computerModern, engineProfile: .dvi).document
        let copy = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(document))
        XCTAssertEqual(copy.pages.flatMap(\.runs).compactMap(\.link).count, 3)
        XCTAssertEqual(try copy.classicDVI(), try document.classicDVI())
        for (file, bytes) in data {
            let name = String(file.dropLast(4))
            let tfm = try TeXFontMetrics(data: bytes)
            for slot in UInt8.min...UInt8.max {
                let expected = DvipsTextFace.character(slot) != nil
                for size: Int64 in [524288, 720896, 11_345_303] {
                    let actual = DvipsTextFace.dimensions(slot, in: name, at: size)
                    XCTAssertEqual(actual != nil, expected)
                    if let actual {
                        XCTAssertEqual(actual.0, tfm.width(of: slot, at: size))
                        XCTAssertEqual(actual.1, tfm.height(of: slot, at: size))
                        XCTAssertEqual(actual.2, tfm.depth(of: slot, at: size))
                    }
                }
            }
        }
    }

    func testUnsupportedSlotsCannotReachPageIR() throws {
        let bytes = try input("ptmb")
        for engine in [BarenEngineProfile.pdfTeX, .dvi] {
            for body in [#"\char225"#, #"\char16"#, #"\chardef\glyph=225 \glyph"#] {
                let input = #"\font\face=ptmb \face "# + body + #"\bye"#
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": input],
                    byteFiles: ["ptmb.tfm": bytes], fontProfile: .computerModern, engineProfile: engine)) {
                    let reason = body.hasPrefix(#"\chardef"#) ? "Glyph U+E1" : "Rendering this eight-bit font slot"
                    XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
                }
            }
        }
    }

    func testLiteralSpaceParticipatesInDvipsLigatures() throws {
        for name in ["phvb", "ptmb"] {
            let bytes = try input(name)
            for body in [#"\char32l\char32L"#, #"\chardef\spglyph=32 \spglyph l\spglyph L"#] {
                let source = "\\font\\face=" + name + #" at 8pt \face "# + body + #"\bye"#
                let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                    byteFiles: [name + ".tfm": bytes], fontProfile: .computerModern, engineProfile: .dvi).document
                let glyphs = doc.pages.flatMap(\.runs).filter { $0.texFont == name }
                XCTAssertEqual(glyphs.compactMap(\.texSlot), [248, 232])
                XCTAssertEqual(glyphs.map(\.text), ["ł", "Ł"])
                XCTAssertNoThrow(try doc.classicDVI())
            }
        }
    }

    func testChangeOutsideTFMChecksumPreventsPrinting() throws {
        var bytes = try input("phvb")
        // The coding scheme is outside the width table and TFM checksum.
        bytes[34] ^= 1
        let source = #"\font\ruler=phvb at 8pt \typeout{W:\number\fontcharwd\ruler48}"#
        func compile(_ body: String) throws -> PageDocument {
            try Baren.compileProject(entry: "main.tex", files: ["main.tex": source + body],
                byteFiles: ["phvb.tfm": bytes], fontProfile: .computerModern).document
        }
        XCTAssertTrue(try compile(#"A\bye"#).messages.contains("W:291504"))
        XCTAssertThrowsError(try compile(#"\ruler 9\bye"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable physical text font: phvb"))
        }
    }
}
