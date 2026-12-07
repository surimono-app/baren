import Foundation
import XCTest
@testable import BarenCore

final class PSNFSSPalatinoTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/psnfss-palatino")
    }

    private func compile(_ body: String, preamble: String = "") throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}"# + preamble +
            #"\begin{document}\usefont{T1}{ppl}{m}{n}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source,
            "t1ppl.fd": try String(contentsOf: fixtures.appendingPathComponent("t1ppl.fd"), encoding: .utf8)],
            fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testEightOriginalShapesRetainReferenceBoxDimensions() throws {
        let document = try compile(#"""
        \def\shape#1#2{\usefont{T1}{ppl}{#1}{#2}\setbox0=\hbox{AV To ffi fl -- --- \'e \`a \c c}%
          \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0}\noindent\box0\par}
        \shape{m}{n}\shape{m}{it}\shape{m}{sl}\shape{m}{sc}
        \shape{b}{n}\shape{b}{it}\shape{b}{sl}\shape{b}{sc}
        """#)
        // Frozen from original pdfTeX and the unmodified t1ppl.fd/TFM files.
        XCTAssertEqual(document.messages, [
            "pplr8t;5837260/474148/149420", "pplri8t;5508270/473496/180871",
            "pplro8t;5837260/474148/149420", "pplrc8t;6835362/478735/113043",
            "pplb8t;5948020/473496/145483", "pplbi8t;5788766/464643/177600",
            "pplbo8t;5948020/473496/145483", "pplbc8t;6965122/482012/115996"
        ])
        XCTAssertEqual(Set(document.pages.flatMap(\.runs).compactMap(\.texFont)),
                       Set(PSNFSSPalatinoFace.allCases.map(\.rawValue)))
    }

    func testBoldSubstitutionsAndGroupRestorationKeepContinuousSizes() throws {
        let document = try compile(#"""
        \fontsize{13.7}{17}\selectfont A
        {\bfseries B{\itshape C}{\slshape D}{\scshape E}}F
        """#)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["pplr8t", "pplb8t", "pplbi8t", "pplbo8t", "pplbc8t", "pplr8t"])
        XCTAssertEqual(runs.map(\.sizeSP), Array(repeating: 897843, count: 6))
    }

    func testCorkLigaturesPunctuationAndAccentsUseTheirOriginalSlots() throws {
        let document = try compile(#"ff fi fl ffi ffl ``'' -- --- << >> ,, !` ?` \char34\char92\char95\'{e}\ae\ss"#)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texSlot), [27,28,29,30,31,16,17,21,22,19,20,18,189,190,34,92,95,233,230,255])
        XCTAssertEqual(runs.map(\.text), ["ff","fi","fl","ffi","ffl","“","”","–","—","«","»","„","¡","¿",
                                        "\"","\\","_","é","æ","ß"])
        XCTAssertTrue(runs.allSatisfy { $0.texFont == "pplr8t" })
    }

    func testDirectFontAndSavedBoxRetainPhysicalInstance() throws {
        let document = try compile(#"""
        \font\pal=pplri8t at 13.7pt
        \setbox0=\hbox{\pal AV}
        \bfseries X\copy0 Y\box0 Z
        """#)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["pplb8t", "pplri8t", "pplri8t", "pplb8t", "pplri8t", "pplri8t", "pplb8t"])
        XCTAssertEqual(runs.filter { $0.texFont == "pplri8t" }.map(\.sizeSP), Array(repeating: 897843, count: 4))
        XCTAssertNoThrow(try document.classicDVI())
    }

    func testDeclarationsUseCurrentSelectorAndMayConsumeFollowingInput() throws {
        let document = try compile(#"""
        \let\originalselect\selectfont\let\savedbold\bfseries
        {\let\selectfont\relax\savedbold A\originalselect B}
        {\def\selectfont#1{\typeout{consumed=#1}\originalselect}\bfseries Q C}
        D
        """#)
        XCTAssertEqual(document.messages, ["consumed=Q"])
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text), ["A", "B", "C", "D"])
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.texFont), ["pplr8t", "pplb8t", "pplb8t", "pplr8t"])
    }

    func testRingMacrosCallCurrentAccentAndRestoreAfterAGroup() throws {
        let document = try compile(#"\let\saved\AA\AA{\def\r#1{X#1}\aa\saved}\AA"#)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text), ["Å", "X", "a", "X", "A", "Å"])
        XCTAssertEqual(runs.first?.texSlot, 197)
        XCTAssertEqual(runs.last?.texSlot, 197)
    }

    func testMissingOriginalVirtualSlotsCannotUseAdditionalPagellaGlyphs() throws {
        for (slot, name) in [(24, "perthousandzero"), (26, "dotlessj"), (141, "Eng"), (173, "eng")] {
            XCTAssertThrowsError(try compile("\\char" + String(slot))) {
                XCTAssertTrue(String(describing: $0).contains("Original PSNFSS virtual font has no glyph: " + name))
            }
        }
        let smallCaps = try compile(#"\scshape\char26"#)
        XCTAssertEqual(smallCaps.pages.flatMap(\.runs).map(\.texSlot), [26])
    }

    func testUnsupportedEncodingsAndPhysicalNamesDoNotFallBack() throws {
        for encoding in ["OT1", "TS1"] {
            XCTAssertThrowsError(try compile("\\usefont{" + encoding + "}{ppl}{m}{n}A")) {
                XCTAssertTrue(String(describing: $0).contains("Font family ppl requires a supported stock text encoding"))
            }
        }
        XCTAssertNil(BarenFontFace(rawValue: "pplr7t"))
        XCTAssertNil(BarenFontFace(rawValue: "pplr8r"))
        XCTAssertNil(BarenFontFace(rawValue: "pplunknown8t"))
    }

    func testSerializedFacesRemainPhysicalNamesAndHTMLUsesNamedOutlines() throws {
        for physical in PSNFSSPalatinoFace.allCases {
            let face = BarenFontFace.psnfssPalatino(physical)
            let encoded = try JSONEncoder().encode(face)
            XCTAssertEqual(try JSONDecoder().decode(BarenFontFace.self, from: encoded), face)
            XCTAssertEqual(String(decoding: encoded, as: UTF8.self), "\"" + physical.rawValue + "\"")
        }
        let document = try compile(#"A{\itshape B}"#)
        let html = try Baren.html(document)
        XCTAssertTrue(html.contains("BarenPagellapplr8t"))
        XCTAssertTrue(html.contains("BarenPagellapplri8t"))
        XCTAssertFalse(html.contains("BarenPagellapplb8t"))
        XCTAssertTrue(html.contains("TeX Gyre Pagella 2.501"))
        XCTAssertTrue(html.contains("GUST Font License"))
    }
}
