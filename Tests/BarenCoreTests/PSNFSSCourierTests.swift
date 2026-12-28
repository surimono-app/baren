import Foundation
import XCTest
@testable import BarenCore

final class PSNFSSCourierTests: XCTestCase {
    private func compile(_ body: String, extra: String = "") throws -> PageDocument {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/psnfss-courier")
        let source = #"\documentclass{baren}\pagestyle{empty}"# + extra +
            #"\begin{document}"# + body + #"\end{document}"#
        var files = ["main.tex": source]
        for name in ["ot1pcr.fd", "t1pcr.fd"] {
            files[name] = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
        }
        return try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testAllOriginalDesignsAndFamilyHyphenSetting() throws {
        let document = try compile(##"""
        \def\probe#1#2#3{\usefont{#1}{pcr}{#2}{#3}%
          \setbox0=\hbox{AV To ffi -- --- 12!? \& \# \'e \`a \c c}%
          \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0/\number\hyphenchar\font}%
          \noindent\box0\par}
        \def\six#1{\probe{#1}{m}{n}\probe{#1}{m}{sl}\probe{#1}{m}{sc}%
          \probe{#1}{b}{n}\probe{#1}{b}{sl}\probe{#1}{b}{sc}}
        \six{OT1}\six{T1}
        """##)
        // Measured with latex and pdflatex at 10 pt. These small-cap designs
        // have their own height and depth even though the test widths agree.
        XCTAssertEqual(document.messages, [
            "pcrr7t;12582912/439415/98951/-1", "pcrro7t;12582912/439415/98951/-1",
            "pcrrc7t;12582912/454492/100920/-1", "pcrb7t;12582912/442691/133036/-1",
            "pcrbo7t;12582912/442691/133036/-1", "pcrbc7t;12582912/444003/133036/-1",
            "pcrr8t;11796479/442040/100920/-1", "pcrro8t;11796479/442040/100920/-1",
            "pcrrc8t;11796479/414840/74708/-1", "pcrb8t;11796479/436792/132708/-1",
            "pcrbo8t;11796479/436792/132708/-1", "pcrbc8t;11796479/420408/107472/-1"
        ])
        XCTAssertEqual(Set(document.pages.flatMap(\.runs).compactMap(\.texFont)),
                       Set(PSNFSSCourierFace.allCases.map(\.rawValue)))
    }

    func testFamilySubstitutionsAndVisibleSpaceKeepRealNamesAndSlots() throws {
        let document = try compile(##"""
        \fontsize{13.7}{17}\usefont{OT1}{pcr}{m}{it}\noindent A\char32
        {\usefont{T1}{pcr}{bx}{it}B\char32}C
        """##)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["pcrro7t", "pcrro7t", "pcrbo8t", "pcrbo8t", "pcrro7t"])
        XCTAssertEqual(runs.map(\.texSlot), [65, 32, 66, 32, 67])
        XCTAssertEqual(runs.map(\.text).joined(), "A␣B␣C")
        XCTAssertTrue(runs.allSatisfy { $0.sizeSP == 897843 })
        XCTAssertTrue(document.messages.isEmpty)
    }

    func testOriginalVirtualWarningsAndUnavailableEncodings() throws {
        let missing = try compile(#"\usefont{OT1}{pcr}{m}{n}\noindent\j"#)
        XCTAssertTrue(missing.messages.contains { $0.contains("Missing glyph dotlessj in pcrr7t") })
        for slot in [24, 26, 141, 173] {
            XCTAssertThrowsError(try compile(#"\usefont{T1}{pcr}{m}{n}\char"# + String(slot))) {
                XCTAssertTrue(String(describing: $0).contains("Original PSNFSS virtual font has no glyph"))
            }
        }
        XCTAssertThrowsError(try compile(#"\usefont{TS1}{pcr}{m}{n}A"#)) {
            XCTAssertTrue(String(describing: $0).contains("requires a supported stock text encoding"))
        }
        for name in ["pcrr8r", "pcrri7t", "pcrunknown7t"] {
            XCTAssertNil(TextFace(rawValue: name))
        }
    }

    func testDVIHeadersHaveTheOriginalChecksumsAndDesignSizes() throws {
        let document = try compile(#"\usefont{OT1}{pcr}{m}{n}\noindent A\usefont{T1}{pcr}{m}{n}B"#)
        let dvi = try document.classicDVI()
        // Bytes after the fnt_def1 identifier in the corresponding latex DVI.
        let ot1 = Data([243, 0, 0x30, 0x88, 0xdb, 0x18, 0, 10, 0, 0, 0, 10, 0, 0, 0, 6] + Array("pcrr7t".utf8))
        let t1 = Data([243, 1, 0x11, 0x89, 0x1b, 0x9a, 0, 10, 0, 0, 0, 10, 0, 0, 0, 6] + Array("pcrr8t".utf8))
        XCTAssertNotNil(dvi.range(of: ot1))
        XCTAssertNotNil(dvi.range(of: t1))
    }

    func testLocalTypewriterMathUsesTheRequestedCourierEncoding() throws {
        for (encoding, face) in [("OT1", "pcrr7t"), ("T1", "pcrr8t")] {
            let doc = try compile(#"""
            {\usefont{\#(encoding)}{pcr}{m}{n}%
            \def\done{\typeout{DONE}}\noindent$\fam0\afterassignment\done\textfont0\font
            \typeout{FACES:\fontname\textfont0/\fontname\scriptfont0}A_1\mathchar64B$}%
            \typeout{RESTORED:\fontname\textfont0}$12$
            """#)
            XCTAssertTrue(doc.messages.contains("DONE"))
            XCTAssertTrue(doc.messages.contains("FACES:" + face + "/cmr7"), doc.messages.description)
            XCTAssertTrue(doc.messages.contains("RESTORED:cmr10"))
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "A1@B12")
            XCTAssertEqual(runs.compactMap(\.texFont), [face, "cmr7", face, face, "cmr10", "cmr10"])
            XCTAssertEqual(runs.compactMap(\.texSlot), [65, 49, 64, 66, 49, 50])
            XCTAssertNoThrow(try doc.classicDVI())
            XCTAssertNoThrow(try Baren.html(doc))
        }
    }

    func testLocalCourierDoesNotHideWarningsOrAcceptOtherShapes() throws {
        for (encoding, slot) in [("OT1", 0), ("OT1", 17), ("T1", 24), ("T1", 26), ("T1", 141), ("T1", 173)] {
            let input = #"{\usefont{\#(encoding)}{pcr}{m}{n}$\fam0\textfont0\font\mathchar\#(slot)$}"#
            XCTAssertThrowsError(try compile(input)) { error in
                XCTAssertTrue(String(describing: error).contains("Unavailable PSNFSS Courier"), String(describing: error))
            }
        }
        let space = try compile(#"{\usefont{OT1}{pcr}{m}{n}$\fam0\textfont0\font\mathchar32$}"#)
        XCTAssertEqual(space.pages.first?.runs.first?.text, "␣")
        XCTAssertEqual(space.pages.first?.runs.first?.texSlot, 32)
        for (series, shape) in [("b", "n"), ("m", "sl")] {
            let input = #"{\usefont{OT1}{pcr}{\#(series)}{\#(shape)}$\fam0\textfont0\font X$}"#
            XCTAssertThrowsError(try compile(input)) { error in
                XCTAssertTrue(String(describing: error).contains("requires a stock upright typewriter font"))
            }
        }
    }

    func testPhysicalNameCannotClaimTheOtherEncoding() {
        let declarations = #"""
        \DeclareFontFamily{OT1}{pcr}{}
        \DeclareFontShape{OT1}{pcr}{m}{n}{<->pcrr8t}{}
        """#
        XCTAssertThrowsError(try compile(#"\usefont{OT1}{pcr}{m}{n}A"#, extra: declarations)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS Courier font: OT1/pcrr8t"))
        }
    }

    func testSavedBoxesSerializationAndStandaloneHTML() throws {
        for physical in PSNFSSCourierFace.allCases {
            let face = TextFace.psnfssCourier(physical)
            let data = try JSONEncoder().encode(face)
            XCTAssertEqual(try JSONDecoder().decode(TextFace.self, from: data), face)
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: data), physical.rawValue)
        }
        let document = try compile(##"""
        \font\mono=pcrr7t at 11pt\setbox0=\hbox{\mono A}%
        \usefont{T1}{pcr}{b}{sl}\noindent B\copy0C
        """##)
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.texFont), ["pcrbo8t", "pcrr7t", "pcrbo8t"])
        let html = try Baren.html(document)
        XCTAssertTrue(html.contains("BarenCursorpcrr7t"))
        XCTAssertTrue(html.contains("BarenCursorpcrbo8t"))
        XCTAssertFalse(html.contains("BarenCursorpcrr8t"))
        XCTAssertTrue(html.contains("TeX Gyre Cursor 2.609"))
        XCTAssertTrue(html.contains("GUST Font License"))
    }

    func testLocalMathAccentsUseTheSelectedCourierEncoding() throws {
        for (encoding, face, text) in [("OT1", "pcrr7t", "x\u{0307}y\u{0304}"), ("T1", "pcrr8t", "xy")] {
            let doc = try compile(#"""
            {\usefont{\#(encoding)}{pcr}{m}{n}%
            $\textfont0=\font \mathaccent"005F x\mathaccent"0016 y\hat{z}$}
            """#)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), text + "z\u{0302}", face)
            XCTAssertEqual(runs.filter { $0.texFont == face }.compactMap(\.texSlot), [95, 22, 94], face)
        }
    }

    func testLocalOT1CourierKeepsTheOtherAccentMarks() throws {
        let doc = try compile(#"""
        {\usefont{OT1}{pcr}{m}{n}%
        $\textfont0=\font \grave{a}\acute{b}\check{c}\breve{d}\mathring{e}\ddot{f}\tilde{g}$}
        """#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "a\u{0300}b\u{0301}c\u{030C}d\u{0306}e\u{030A}f\u{0308}g\u{0303}")
        XCTAssertEqual(runs.filter { $0.texFont == "pcrr7t" }.compactMap(\.texSlot), [18, 19, 20, 21, 23, 127, 126])
    }
}
