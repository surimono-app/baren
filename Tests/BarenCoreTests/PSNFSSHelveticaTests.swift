import Foundation
import XCTest
@testable import BarenCore

final class PSNFSSHelveticaTests: XCTestCase {
    private func compile(_ body: String, extra: String = "") throws -> PageDocument {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/psnfss-helvetica")
        let source = #"\documentclass{baren}\pagestyle{empty}"# + extra +
            #"\begin{document}"# + body + #"\end{document}"#
        var files = ["main.tex": source]
        for name in ["ot1phv.fd", "t1phv.fd"] {
            files[name] = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
        }
        return try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testAllOriginalDesignsAndFamilyHyphenSetting() throws {
        let document = try compile(##"""
        \def\probe#1#2#3{\usefont{#1}{phv}{#2}{#3}%
          \setbox0=\hbox{AV To ffi -- --- 12!? \& \# \'e \`a \c c}%
          \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0/\number\hyphenchar\font}%
          \noindent\box0\par}
        \def\six#1{\probe{#1}{m}{n}\probe{#1}{m}{sl}\probe{#1}{m}{sc}%
          \probe{#1}{b}{n}\probe{#1}{b}{sl}\probe{#1}{b}{sc}}
        \six{OT1}\six{T1}
        """##)
        // The reference is the original LaTeX log at 10 pt, in sp.
        XCTAssertEqual(document.messages, [
            "phvr7t;8042444/493152/145816/45", "phvro7t;8042444/493152/145816/45",
            "phvrc7t;8960604/514457/147456/45", "phvb7t;8387836/500695/149415/45",
            "phvbo7t;8387836/500695/149415/45", "phvbc7t;9127076/517408/149415/45",
            "phvr8t;8042444/482016/145816/45", "phvro8t;8042444/482016/145816/45",
            "phvrc8t;8960604/490536/121563/45", "phvb8t;8387836/494464/145811/45",
            "phvbo8t;8387836/494464/145811/45", "phvbc8t;9127076/494464/123531/45"
        ])
        XCTAssertEqual(Set(document.pages.flatMap(\.runs).compactMap(\.texFont)),
                       Set(PSNFSSHelveticaFace.allCases.map(\.rawValue)))
    }

    func testFamilySubstitutionsAndVisibleSpaceKeepRealNamesAndSlots() throws {
        let document = try compile(##"""
        \fontsize{13.7}{17}\usefont{OT1}{phv}{m}{it}\noindent A
        {\usefont{T1}{phv}{bx}{it}B\char32}C
        """##)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["phvro7t", "phvbo8t", "phvbo8t", "phvro7t"])
        XCTAssertEqual(runs.map(\.texSlot), [65, 66, 32, 67])
        XCTAssertEqual(runs.map(\.text).joined(), "AB␣C")
        XCTAssertTrue(runs.allSatisfy { $0.sizeSP == 897843 })
        XCTAssertTrue(document.messages.isEmpty)
    }

    func testOriginalVirtualWarningsAndUnavailableEncodings() throws {
        let missing = try compile(#"\usefont{OT1}{phv}{m}{n}\noindent\j"#)
        XCTAssertTrue(missing.messages.contains { $0.contains("Missing glyph dotlessj in phvr7t") })
        let slash = try compile(#"\usefont{OT1}{phv}{m}{n}\noindent A\char32"#)
        XCTAssertTrue(slash.messages.contains { $0.contains("Missing glyph lslashslash in phvr7t") })
        for slot in [24, 26, 141, 173] {
            XCTAssertThrowsError(try compile(#"\usefont{T1}{phv}{m}{n}\char"# + String(slot))) {
                XCTAssertTrue(String(describing: $0).contains("Original PSNFSS virtual font has no glyph"))
            }
        }
        XCTAssertThrowsError(try compile(#"\usefont{TS1}{phv}{m}{n}A"#)) {
            XCTAssertTrue(String(describing: $0).contains("requires a supported stock text encoding"))
        }
        for name in ["phvr8r", "phvri7t", "phvunknown7t"] {
            XCTAssertNil(BarenFontFace(rawValue: name))
        }
    }

    func testDVIHeadersHaveTheOriginalChecksumsAndDesignSizes() throws {
        let document = try compile(#"\usefont{OT1}{phv}{m}{n}\noindent A\usefont{T1}{phv}{m}{n}B"#)
        let dvi = try document.classicDVI()
        // Bytes after the fnt_def1 identifier in the corresponding latex DVI.
        let ot1 = Data([243, 0, 0x14, 0xbb, 0x6c, 0xf3, 0, 10, 0, 0, 0, 10, 0, 0, 0, 6] + Array("phvr7t".utf8))
        let t1 = Data([243, 1, 0xe1, 0xda, 0x81, 0x8e, 0, 10, 0, 0, 0, 10, 0, 0, 0, 6] + Array("phvr8t".utf8))
        XCTAssertNotNil(dvi.range(of: ot1))
        XCTAssertNotNil(dvi.range(of: t1))
    }

    func testDoesNotSubstituteRegularTS1MetricsForHelvetica() {
        let bullet = #"\usefont{OT1}{phv}{m}{n}\noindent\textbullet"#
        let setup = #"\DeclareFontFamily{TS1}{phv}{}\DeclareFontShape{TS1}{phv}{m}{n}{<->phvr8c}{}"#
        XCTAssertThrowsError(try compile(bullet, extra: setup)) {
            XCTAssertTrue(String(describing: $0).contains("TS1"), String(describing: $0))
        }
    }

    func testPhysicalNameCannotClaimTheOtherEncoding() {
        let declarations = #"""
        \DeclareFontFamily{OT1}{phv}{}
        \DeclareFontShape{OT1}{phv}{m}{n}{<->phvr8t}{}
        """#
        XCTAssertThrowsError(try compile(#"\usefont{OT1}{phv}{m}{n}A"#, extra: declarations)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS Helvetica font: OT1/phvr8t"))
        }
    }

    func testSavedBoxesSerializationAndStandaloneHTML() throws {
        for physical in PSNFSSHelveticaFace.allCases {
            let face = BarenFontFace.psnfssHelvetica(physical)
            let data = try JSONEncoder().encode(face)
            XCTAssertEqual(try JSONDecoder().decode(BarenFontFace.self, from: data), face)
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: data), physical.rawValue)
        }
        let document = try compile(##"""
        \font\sansface=phvr7t at 11pt\setbox0=\hbox{\sansface A}%
        \usefont{T1}{phv}{b}{sl}\noindent B\copy0C
        """##)
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.texFont), ["phvbo8t", "phvr7t", "phvbo8t"])
        let html = try Baren.html(document)
        XCTAssertTrue(html.contains("BarenHerosphvr7t"))
        XCTAssertTrue(html.contains("BarenHerosphvbo8t"))
        XCTAssertFalse(html.contains("BarenHerosphvr8t"))
        XCTAssertTrue(html.contains("TeX Gyre Heros 2.609"))
        XCTAssertTrue(html.contains("GUST Font License"))
    }
}
