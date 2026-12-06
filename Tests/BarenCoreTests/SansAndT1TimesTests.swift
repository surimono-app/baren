import XCTest
@testable import BarenCore

final class SansAndT1TimesTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "", engine: BarenEngineProfile = .standard) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}"# + preamble +
            #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                 fontProfile: .computerModern, engineProfile: engine)
    }

    private let times = #"""
    \DeclareFontFamily{T1}{ptm}{}
    \DeclareFontShape{T1}{ptm}{m}{n}{<->ptmr8t}{}
    \DeclareFontShape{T1}{ptm}{m}{it}{<->ptmri8t}{}
    """#

    func testSansSlantSelectsOriginalOpticalSizesAndRestoresRoman() throws {
        let doc = try compile(#"""
        A{\usefont{OT1}{cmss}{m}{sl}B
          {\fontsize{5}{7}\selectfont C}
          {\fontsize{9}{11}\selectfont D}
          {\fontsize{12}{14}\selectfont E}
          {\fontsize{24.88}{28}\selectfont F}
          {\itshape G}}H
        """#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["cmr10", "cmssi10", "cmssi8", "cmssi9",
            "cmssi12", "cmssi17", "cmssi10", "cmr10"])
        XCTAssertEqual(runs.map(\.sizeSP), [655360, 655360, 327680, 589824, 786432, 1630536, 655360, 655360])
    }

    func testSansCondensedRetainsOriginalMetricsAndAllowsShapeRedeclaration() throws {
        let doc = try compile(#"""
        {\usefont{OT1}{cmss}{sbc}{n}\setbox0=\hbox{AV fi ffi fj Sans serif condensed}\typeout{\number\wd0/\number\ht0/\number\dp0}\box0}
        {\usefont{OT1}{cmss}{m}{sl}X}
        """#, preamble: #"\DeclareFontShape{OT1}{cmss}{m}{sl}{<->cmssi9}{}"#)
        // The complete sans fixture compares the same box against original TeX.
        XCTAssertEqual(doc.messages, ["8132800/455111/109226"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).last?.texFont, "cmssi9")
    }

    func testT1LigaturesAndAsciiPunctuationKeepTheirCorkMeaning() throws {
        let doc = try compile(#"""
        \usefont{T1}{ptm}{m}{n}ff fi fl ffi ffl ``'' -- --- << >> ,, !` ?`
        \char34\char60\char62\char92\char94\char95\char123\char124\char125\char126
        """#, preamble: times)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texSlot), [27,28,29,30,31,16,17,21,22,19,20,18,189,190,
                                           34,60,62,92,94,95,123,124,125,126])
        XCTAssertEqual(runs.map(\.text), ["ff","fi","fl","ffi","ffl","“","”","–","—","«","»","„","¡","¿",
                                        "\"","<",">","\\","^","_","{","|","}","~"])
        XCTAssertTrue(runs.allSatisfy { $0.texFont == "ptmr8t" })
    }

    func testT1SelectionAndGroupRestorationKeepContinuousSize() throws {
        let doc = try compile(#"""
        \usefont{T1}{ptm}{m}{n}\fontsize{13.7}{16}\selectfont A{\itshape B}C
        """#, preamble: times)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["ptmr8t", "ptmri8t", "ptmr8t"])
        XCTAssertEqual(runs.map(\.sizeSP), Array(repeating: 897843, count: 3))
    }

    func testT1CommandsUseCorkSlotsWhileRawOT1AccentIsRejected() throws {
        let doc = try compile(#"\usefont{T1}{ptm}{m}{n}\char233\ae\'{e}\_"#, preamble: times)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texSlot), [233,230,233,95])
        let glyph = OT1TextAccent(mark: 26, base: nil, combining: "", baseText: "æ")
        XCTAssertThrowsError(try glyph.glyph(face: .psnfss(.ptmr8t), at: 655360))
    }

    func testT1CharacterConstantsCannotTurnFontSlotsIntoWhitespace() throws {
        for code in [9, 10, 13, 27, 127, 233] {
            let body = #"\usefont{T1}{ptm}{m}{n}\chardef\slot="# + String(code)
                + #"\relax\let\alias\slot\setbox0=\hbox{\alias}"#
            let doc = try compile(body + #"\box0"#, preamble: times)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texSlot), [UInt8(code)])
        }
    }

    func testT1DVIUsesOriginalVirtualFontHeaderAndAdvance() throws {
        let doc = try compile(#"\usefont{T1}{ptm}{m}{n}AV ffi"#, preamble: times, engine: .dvi)
        let bytes = try doc.classicDVI()
        // Original ptmr8t.tfm has checksum 1069644937 and design size 10pt.
        let header = Data([243,0,63,193,124,137,0,10,0,0,0,10,0,0,0,6] + Array("ptmr8t".utf8))
        XCTAssertNotNil(bytes.range(of: header))
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.first?.advanceSP, 473168)
        XCTAssertEqual(runs.map(\.texSlot), [65,86,30])
        XCTAssertLessThan(runs[1].xSP, runs[0].xSP + runs[0].advanceSP)
    }
}
