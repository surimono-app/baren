import XCTest
@testable import BarenCore

final class LatinModernTests: XCTestCase {
    private let roman = #"""
        \DeclareFontFamily{OT1}{lmr}{}
        \DeclareFontShape{OT1}{lmr}{m}{n}{<-11>rm-lmr10<11->rm-lmr12}{}
        \DeclareFontShape{OT1}{lmr}{b}{n}{<->rm-lmbx10}{}
        \DeclareFontShape{OT1}{lmr}{bx}{n}{<->ssub*lmr/b/n}{}
        \endinput
        """#

    private func compile(_ body: String, roman: String? = nil) throws -> PageDocument {
        let source = #"\documentclass{baren}\renewcommand{\rmdefault}{lmr}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex":source, "ot1lmr.fd": roman ?? self.roman], fontProfile: .computerModern)
    }

    func testFallbackRatiosApplyOncePerUnlistedRequest() throws {
        let src = #"""
        \documentclass{baren}\makeatletter
        \def\sample#1{\fontsize{#1}{15pt}\selectfont
            $x_{i_j}\typeout{M:\tf@size/\sf@size/\ssf@size}$}
        \begin{document}
        \typeout{M:\defaultscriptratio/\defaultscriptscriptratio}
        \sample{11}\def\defaultscriptratio{.8}\def\defaultscriptscriptratio{.6}
        \sample{10}\sample{11}\sample{11.5}
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": src], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("M:") }, [
            "M:.7/.5", "M:11/7.69997/5.5", "M:10/7/5", "M:11/7.69997/5.5", "M:11.5/9.20003/6.90007"
        ])
    }

    func testExplicitMathSizesTakePrecedenceOverFallbackRatios() throws {
        let src = #"""
        \documentclass{baren}\makeatletter\DeclareMathSizes{11}{11}{8}{6}
        \def\defaultscriptratio{.8}\def\defaultscriptscriptratio{.6}
        \begin{document}\fontsize{11}{15pt}\selectfont
        $x_{i_j}\typeout{M:\tf@size/\sf@size/\ssf@size}$\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": src], fontProfile: .computerModern)
        XCTAssertTrue(doc.messages.contains("M:11/8/6"))
    }

    func testReadsPhysicalFontNamesAndUsesHalfOpenRanges() throws {
        let doc = try compile(#"A{\bfseries B}{\fontsize{10.99}{13}\selectfont C}{\fontsize{11}{13}\selectfont D}E"#)
        let runs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(runs.map(\.texFont), ["rm-lmr10", "rm-lmbx10", "rm-lmr10", "rm-lmr12", "rm-lmr10"])
        XCTAssertEqual(runs.map(\.sizeSP), [655360, 655360, texDimension("10.99pt")!, 720896, 655360])
        let changed = try compile("A", roman: roman.replacingOccurrences(of: "rm-lmr10", with: "rm-lmss10"))
        XCTAssertEqual(changed.pages.first?.runs.first?.texFont, "rm-lmss10")
    }

    func testRealMetricsAndCopyTextUseTheSelectedEncoding() throws {
        let source = #"\DeclareFontFamily{OT1}{lmr}{}\DeclareFontShape{OT1}{lmr}{m}{n}{<->rm-lmtt10}{}\endinput"#
        let doc = try compile(#"\char60\char62\char92\char34"#, roman: source)
        let runs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(runs.map(\.text), ["<",">","\\","\""])
        XCTAssertEqual(runs.map(\.texSlot), [60,62,92,34])
        XCTAssertTrue(runs.allSatisfy { $0.advanceSP == 344063 })
    }

    func testSavedPagesOpenOnlyWithABundledFace() throws {
        func declared(_ font: String) -> String {
            #"\DeclareFontFamily{OT1}{lmr}{}\DeclareFontShape{OT1}{lmr}{m}{n}{<->\#(font)}{}\endinput"#
        }
        // Not every bundled name starts with rm-lm.
        for font in ["lmmi10", "rm-lmr10"] {
            let page = try compile("A", roman: declared(font))
            let saved = try JSONDecoder().decode(PageDocument.self, from: Baren.json(page))
            XCTAssertEqual(saved.pages[0].runs[0].fontFace, BarenFontFace(rawValue: font))
            XCTAssertEqual(try Baren.html(saved), try Baren.html(page))
        }
        for font in try LatinModernMetrics.names() {
            let face = try JSONDecoder().decode(TextFace.self, from: JSONEncoder().encode(font))
            XCTAssertEqual(face, .latinModern(font))
        }
        // The slot and TFM name could still be drawn. The unknown face must stop it.
        let page = try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\begin{document}A\end{document}"#
        ], fontProfile: .computerModern)
        _ = try page.classicDVI()
        let edited = String(decoding: try Baren.json(page), as: UTF8.self)
            .replacingOccurrences(of: #""role":"body""#, with: #""fontFace":"rm-lmunknown","role":"body""#)
        let later = try JSONDecoder().decode(PageDocument.self, from: Data(edited.utf8))
        XCTAssertEqual(later.pages[0].runs[0].fontFace?.rawValue, "rm-lmunknown")
        for draw in [{ _ = try Baren.html(later) }, { _ = try later.classicDVI() }] as [() throws -> Void] {
            XCTAssertThrowsError(try draw()) {
                XCTAssertEqual(String(describing: $0), "This version of Baren cannot draw the text face: rm-lmunknown")
            }
        }
    }

    func testMathAlphabetUsesTheOriginalLigatureSlotAndPreservesCopyText() throws {
        let src = #"\documentclass{baren}\SetMathAlphabet{\mathbf}{normal}{OT1}{lmr}{bx}{n}\begin{document}$\mathbf{office}$\end{document}"#
        let page = try XCTUnwrap(Baren.compile(entry: "main.tex", files: ["main.tex": src, "ot1lmr.fd": roman],
                                               fontProfile: .computerModern).pages.first)
        let glyphs = page.runs.filter { $0.texFont == "rm-lmbx10" }
        XCTAssertEqual(glyphs.map(\.texSlot), [111,14,99,101])
        XCTAssertEqual(glyphs.map(\.text), ["o","ffi","c","e"])
    }

    func testMathSizeDeclarationsAreGlobalAndUseTheRequestedTextSizeAsKey() throws {
        let src = #"\documentclass{baren}{\DeclareMathSizes{11}{12}{9}{6}}\begin{document}{\fontsize{11}{14}\selectfont $x_{x_x}$}\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": src], fontProfile: .computerModern)
        let xs = doc.pages.flatMap(\.runs).filter { $0.text == "x" }
        XCTAssertEqual(xs.map(\.texFont), ["cmmi12", "cmmi9", "cmmi6"])
        XCTAssertEqual(xs.map(\.sizeSP), [786432, 589824, 393216])
    }

    func testSelectingATypewriterInsideAStoredBoxKeepsThePackableGlyphs() throws {
        let src = #"\documentclass{baren}\renewcommand\ttdefault{lmtt}\begin{document}\setbox0=\hbox{\ttfamily A}\noindent\copy0{\ttfamily B}\end{document}"#
        let fd = #"\DeclareFontFamily{OT1}{lmtt}{\hyphenchar\font\m@ne}\DeclareFontShape{OT1}{lmtt}{m}{n}{<->rm-lmtt10}{}\endinput"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": src, "ot1lmtt.fd": fd], fontProfile: .computerModern)
        let glyphs = doc.pages.flatMap(\.runs).filter { $0.texFont == "rm-lmtt10" }
        XCTAssertEqual(glyphs.map(\.text), ["A", "B"])
        let first = try XCTUnwrap(glyphs.first)
        let second = try XCTUnwrap(glyphs.dropFirst().first)
        XCTAssertEqual(second.xSP-first.xSP, first.advanceSP)
    }

    func testMissingFontAndCyclicOrReversedSpecificationsHaveDiagnostics() {
        for (replacement,message) in [("<->rm-lm-missing","Unsupported Latin Modern font"),
                                      ("<->ssub*lmr/m/n","cyclic NFSS font substitution"),
                                      ("<12-9>rm-lmr10","Invalid NFSS size range")] {
            let fd = roman.replacingOccurrences(of: "<-11>rm-lmr10<11->rm-lmr12", with: replacement)
            XCTAssertThrowsError(try compile("A", roman: fd)) {
                XCTAssertTrue(String(describing: $0).contains(message), "Unexpected error: \($0)")
            }
        }
    }
}
