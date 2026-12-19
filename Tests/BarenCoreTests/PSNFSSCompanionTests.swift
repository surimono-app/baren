import Foundation
import XCTest
@testable import BarenCore

final class PSNFSSCompanionTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "", omit: String = "",
                         engine: BarenEngineProfile = .dvi) throws -> PageDocument {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
        var files = ["main.tex": #"\documentclass{baren}\pagestyle{empty}"# + preamble +
                     #"\begin{document}"# + body + #"\end{document}"#]
        for family in ["ptm", "pcr"] {
            for encoding in ["ot1", "t1", "ts1"] {
                let name = encoding + family + ".fd"
                let folder = family == "pcr" && encoding != "ts1" ? "psnfss-courier" : "psnfss-symbols"
                if name != omit {
                    files[name] = try String(contentsOf: root.appendingPathComponent(folder).appendingPathComponent(name),
                                             encoding: .utf8)
                }
            }
        }
        return try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: engine)
    }

    func testCompanionStopsTheMarginSearchInsidePackedLabels() throws {
        // latex and pdflatex, relative to the unadjusted X. A zero
        // protrusion code blocks the search, even inside a nested hbox.
        let cases: [(String, String, [Int64])] = [
            (#"\hbox{{\textbullet} A} A."#, "ptmr8c", [0, 425984, 2233836, 2716467]),
            (#"A \hbox{A\textbullet}"#, "ptmr8c", [-81920, 2049968, 2523136]),
            (#"\hbox{\hbox{\textbullet}} A."#, "ptmr8c", [0, 2233836, 2716467]),
            (#"A \hbox{\usefont{T1}{ptm}{m}{it}\textdagger}"#, "ptmri8c", [-81920, 2424832]),
            (#"A \hbox{\usefont{T1}{pcr}{b}{it}\textdagger}"#, "pcrbo8c", [-81920, 2359296])
        ]
        for (body, name, positions) in cases {
            for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(#"""
                \usefont{T1}{ptm}{m}{n}%
                \lpcode\font65=125 \rpcode\font46=200 \rpcode\font65=185
                \pdffontexpand\font 20 20 1 autoexpand\relax
                \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1 \hsize=42pt
                \spaceskip=3pt plus14pt minus 1pt \parfillskip=0pt \parindent=0pt
                \noindent \#(body)\par
                \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
                """#, engine: engine)
                let runs = doc.pages.flatMap(\.runs)
                let origin = try XCTUnwrap(runs.last?.xSP)
                XCTAssertEqual(runs.dropLast().map { $0.xSP - origin }, positions, body)
                let companion = try XCTUnwrap(runs.first { $0.texFont == name })
                XCTAssertNil(companion.horizontalPermille)
            }
        }
    }

    func testUnpackedSymbolCannotBorrowItsBodyFontForExpansion() throws {
        XCTAssertThrowsError(try compile(#"""
        \usefont{T1}{ptm}{m}{n}\lpcode\font65=125
        \pdffontexpand\font 20 20 1 autoexpand\relax
        \pdfprotrudechars=2 \pdfadjustspacing=2
        \noindent\textbullet A.\par
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Font expansion requires ordinary text"), "\(error)")
        }
    }

    func testCompanionMetricsAndReturnToBodyFace() throws {
        let document = try compile(#"""
        \def\probe#1#2#3#4#5{\fontsize{#1}{18}\usefont{#2}{#3}{#4}{#5}%
          \setbox0=\hbox{A\textbullet B\textdagger X\textparagraph Y\textcopyright Z}%
          \typeout{\number\wd0/\number\ht0/\number\dp0/\number\hyphenchar\font}%
          \noindent\box0\par}
        \probe{10}{OT1}{ptm}{m}{n}\probe{13.7}{T1}{pcr}{b}{it}
        \probe{10}{T1}{ptm}{m}{sc}\probe{10}{T1}{ptm}{b}{sc}\probe{10}{OT1}{pcr}{m}{it}
        """#)
        // From the original PSNFSS FD files, latex and pdflatex.
        XCTAssertEqual(document.messages, [
            "3609047/439088/104195/45", "4848354/522989/53418/-1",
            "3772887/441051/104195/45", "3858079/460055/121896/45", "3538944/385020/51111/-1"
        ])
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.texSlot == 136 }.map(\.texFont),
                       ["ptmr8c", "pcrbo8c", "ptmr8c", "ptmb8c", "pcrro8c"])
        XCTAssertEqual(runs.filter { $0.texSlot == 132 }.map(\.sizeSP),
                       [655360, 897843, 655360, 655360, 655360])
        XCTAssertEqual(runs.filter { $0.texSlot == 90 }.map(\.texFont),
                       ["ptmr7t", "pcrbo8t", "ptmrc8t", "ptmbc8t", "pcrro7t"])
        let dvi = try document.classicDVI()
        let header = Data([243, 1, 88, 108, 239, 39, 0, 10, 0, 0, 0, 10, 0, 0, 0, 6] + Array("ptmr8c".utf8))
        XCTAssertNotNil(dvi.range(of: header))
        let html = try Baren.html(document)
        XCTAssertTrue(html.contains("BarenTermesptmr8c"))
        XCTAssertTrue(html.contains("BarenCursorpcrbo8c"))
        XCTAssertFalse(html.contains("BarenTermesptmri8c"))
    }

    func testOT1CompanionsAndT1BodySymbols() throws {
        let document = try compile(#"""
        \usefont{OT1}{ptm}{m}{n}\noindent
        \textdollar\textquotesingle\textasteriskcentered\textfractionsolidus\textminus
        \textdagger\textdaggerdbl\textbardbl\textperthousand\textbullet\textcelsius
        \textflorin\texttrademark\textcent\textsterling\textcurrency\textyen\textbrokenbar
        \textsection\textcopyright\textordfeminine\textlnot\textregistered\textdegree
        \textpm\texttwosuperior\textthreesuperior\textmu\textparagraph\textperiodcentered
        \textonesuperior\textordmasculine\textonequarter\textonehalf\textthreequarters
        \texteuro\texttimes\textdiv\par
        \usefont{T1}{ptm}{m}{n}\noindent\textdollar\textsterling\textsection\textperthousand
        """#)
        let runs = document.pages.flatMap(\.runs)
        let slots: [UInt8] = [
            36, 39, 42, 47, 61, 132, 133, 134, 135, 136, 137, 140, 151, 162, 163, 164, 165,
            166, 167, 169, 170, 172, 174, 176, 177, 178, 179, 181, 182, 183, 185, 186, 188, 189, 190, 191, 214, 246
        ]
        XCTAssertEqual(PSNFSSCompanion.supportedSlots, Set(slots))
        XCTAssertEqual(runs.prefix(slots.count).filter { $0.texFont == "ptmr8c" }.compactMap(\.texSlot).map(Int.init), slots.map(Int.init))
        XCTAssertEqual(runs.last?.texFont, "ptmr8c")
        XCTAssertEqual(runs.last?.texSlot, 135)
        XCTAssertEqual(runs.filter { $0.texFont == "ptmr8t" }.compactMap(\.texSlot), [36, 191, 159])
    }

    func testItalicCorrectionUsesTheCompanionSlot() throws {
        let document = try compile(#"""
        \usefont{OT1}{ptm}{m}{it}
        \def\probe#1{\setbox0=\hbox{#1}\typeout{\number\wd0}}
        \probe{\textquotesingle}\probe{\textquotesingle\/}
        \probe{\textfractionsolidus}\probe{\textfractionsolidus\/}
        \probe{\textdagger}\probe{\textdagger\/}\noindent X
        """#)
        XCTAssertEqual(document.messages, ["140240", "157928", "109440", "220848", "327680", "327680"])
    }

    func testAnotherEncodingKeepsTS1AndRespectsTheDeclaredDefault() throws {
        let setup = #"\DeclareFontEncoding{PU}{}{}\DeclareTextCommand{\textbullet}{PU}{P}"#
        let input = #"\usefont{T1}{ptm}{m}{n}\noindent A{\textbullet}B"#
        let normal = try compile(input, preamble: setup)
        XCTAssertEqual(normal.pages.flatMap(\.runs).map(\.texFont), ["ptmr8t", "ptmr8c", "ptmr8t"])
        let override = try compile(input, preamble: setup + #"\DeclareTextCommandDefault{\textbullet}{Q}"#)
        XCTAssertEqual(override.pages.flatMap(\.runs).map(\.text).joined(), "AQB")
    }

    func testRefuseUnsupportedSubsetsMappingsAndFallbacks() {
        let input = #"\usefont{OT1}{ptm}{m}{n}\noindent "#
        XCTAssertThrowsError(try compile(#"\usefont{TS1}{ptm}{m}{n}A"#))
        XCTAssertThrowsError(try compile(#"\font\specialface=ptmr8c \specialface A"#))
        XCTAssertNil(BarenFontFace(rawValue: "ptmr8c"))
        let bullet = input + #"\textbullet"#
        XCTAssertThrowsError(try compile(bullet, preamble: #"\DeclareEncodingSubset{TS1}{ptm}{9}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS TS1 request"))
        }
        let setup = #"\DeclareFontFamily{TS1}{ptm}{}\DeclareFontShape{TS1}{ptm}{m}{n}{<->pcrr8c}{}"#
        XCTAssertThrowsError(try compile(bullet, preamble: setup)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS TS1 companion"))
        }
        XCTAssertThrowsError(try compile(input + #"\textlbrackdbl"#)) {
            XCTAssertTrue(String(describing: $0).contains("slot 91"))
        }
        XCTAssertThrowsError(try compile(bullet, omit: "ts1ptm.fd")) {
            XCTAssertTrue(String(describing: $0).contains("ts1ptm.fd"))
        }
    }
}
