import XCTest
@testable import BarenCore

final class OT1CedillaTests: XCTestCase {
    func testParagraphStartingCedillaDoesNotDropEveryPar() {
        for base in ["c", "C", "g", ""] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                #"\documentclass{baren}\begin{document}\everypar{\typeout{PAR}}\c{"#
                + base + #"}Z\end{document}"#], fontProfile: .computerModern)) { error in
                XCTAssertTrue(String(describing: error).contains("nonempty everypar"))
            }
        }
    }

    func testCedillaAfterExplicitParagraphStartAndInsideHBoxKeepsEveryPar() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
            \documentclass{baren}\begin{document}\everypar{\typeout{PAR}}
            \noindent\c{c}Z\par\setbox1=\hbox{\c{C}}\end{document}
            """#], fontProfile: .computerModern)
        XCTAssertEqual(document.messages, ["PAR"])
    }

    func testPendingAfterAssignmentDoesNotSilentlyChangeTheAccentBox() {
        for base in ["c", "C", "g", ""] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                #"\documentclass{baren}\begin{document}\def\injected{\kern1pt}A\afterassignment\injected\c{"#
                + base + #"}Z\end{document}"#], fontProfile: .computerModern)) { error in
                XCTAssertTrue(String(describing: error).contains("pending afterassignment"))
            }
        }
    }

    func testEveryVBoxIsRejectedOnlyForTheCedillaBranchesThatCreateOne() throws {
        for base in ["C", "g", ""] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                #"\documentclass{baren}\begin{document}\everyvbox{\kern1pt}\c{"#
                + base + #"}\end{document}"#], fontProfile: .computerModern)) { error in
                XCTAssertTrue(String(describing: error).contains("nonempty everyvbox"))
            }
        }
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
            \documentclass{baren}\begin{document}\everyvbox{\kern1pt}
            \setbox1=\hbox{\c{c}}\typeout{BAREN-c/\number\wd1/\number\ht1/\number\dp1}
            \end{document}
            """#], fontProfile: .computerModern)
        XCTAssertEqual(document.messages, ["BAREN-c/291271/282168/111501"])
    }

    private let body = #"""
    \def\probe#1{\setbox0=\hbox{#1}\typeout{BAREN-\number\wd0/\number\ht0/\number\dp0}\noindent\box0\par}
    \probe{Fran\c{c}ois, \c{C}a, \c{s}, \c{S}, \c{a}, \c{e}, \c{g}}
    \probe{\c{c}V \c{C}V \c{} A\c{c} AV}
    {\itshape\probe{Fran\c{c}ois, \c{C}a, \c{s}, \c{S}, \c{a}, \c{e}, \c{g}}}
    {\bfseries\probe{Fran\c{c}ois, \c{C}a, \c{s}, \c{S}, \c{a}, \c{e}, \c{g}}}
    """#

    private func compile(_ preamble: String = "") throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + preamble +
            #"\begin{document}"# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testOriginalComputerModernDimensionsAndPaintOrder() throws {
        let document = try compile()
        XCTAssertEqual(document.messages, [
            "BAREN-7154357/447828/127431", "BAREN-4314456/447828/111501",
            "BAREN-7420079/447828/127431", "BAREN-8203966/455111/127431"
        ])
        let runs = document.pages.flatMap(\.runs)
        XCTAssertTrue(runs.contains { $0.texFont == "cmr5" && $0.texSlot == 96 && $0.sizeSP == 327680 })
        let slots = runs.compactMap(\.texSlot)
        XCTAssertTrue(zip(slots, slots.dropFirst()).contains { pair in pair.0 == 24 && pair.1 == 99 })
        XCTAssertTrue(zip(slots, slots.dropFirst()).contains { pair in pair.0 == 67 && pair.1 == 24 })
    }

    func testOriginalTimesDimensions() throws {
        let document = try compile(#"""
        \DeclareFontFamily{OT1}{ptm}{}
        \DeclareFontShape{OT1}{ptm}{m}{n}{<->ptmr7t}{}
        \DeclareFontShape{OT1}{ptm}{m}{it}{<->ptmri7t}{}
        \DeclareFontShape{OT1}{ptm}{bx}{n}{<->ptmb7t}{}
        \def\rmdefault{ptm}
        """#)
        XCTAssertEqual(document.messages, [
            "BAREN-6480143/446948/141880", "BAREN-3951799/446948/141880",
            "BAREN-6580439/439084/142208", "BAREN-6771791/451540/142863"
        ])
    }

    func testMultiCharacterCedillaFailsExplicitly() {
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}\c{ab}\end{document}"#], fontProfile: .computerModern))
    }

    func testEveryHBoxOnAnyCedillaBranchFailsExplicitly() {
        for base in ["c", "C", "g", ""] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                #"\documentclass{baren}\begin{document}\everyhbox{\kern1pt}\c{"# + base + #"}\end{document}"#],
                fontProfile: .computerModern)) { error in
                XCTAssertTrue(String(describing: error).contains("nonempty everyhbox"))
            }
        }
    }

    func testGlobalDefinitionsAffectsAccentScratchBoxScope() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
            \documentclass{baren}\begin{document}
            \setbox0=\hbox{WIDE}{\globaldefs=1 \c{c}}\typeout{BAREN-positive/\number\wd0}
            \setbox0=\hbox{WIDE}{\globaldefs=-1 \c{c}}\typeout{BAREN-negative/\number\wd0}
            \end{document}
            """#], fontProfile: .computerModern)
        XCTAssertEqual(document.messages, ["BAREN-positive/291271", "BAREN-negative/1856857"])
    }

    func testNonzeroGlobalDefinitionsRejectsCedillaOOAlign() {
        for value in [1, -1] {
            for base in ["C", ""] {
                XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                    #"\documentclass{baren}\begin{document}{\globaldefs="# + String(value) + #" \c{"# + base + #"}}\end{document}"#],
                    fontProfile: .computerModern)) { error in
                    XCTAssertTrue(String(describing: error).contains("ooalign with nonzero globaldefs"))
                }
            }
        }
    }

    func testOOAlignDepthUsesFinalCedillaRow() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
            \documentclass{baren}\begin{document}
            \setbox0=\hbox{\c{j}}\typeout{BAREN-j/\number\wd0/\number\ht0/\number\dp0}
            \setbox0=\hbox{\c{Q}}\typeout{BAREN-Q/\number\wd0/\number\ht0/\number\dp0}
            \end{document}
            """#], fontProfile: .computerModern)
        XCTAssertEqual(document.messages, ["BAREN-j/200250/437688/111501", "BAREN-Q/509726/447828/111501"])
    }

    func testAccentBranchKeepsItalicCorrectionButOOAlignDoesNot() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
            \documentclass{baren}\begin{document}\itshape
            \setbox0=\hbox{\c{c}\/}\typeout{BAREN-c/\number\wd0}
            \setbox0=\hbox{\c{b}\/}\typeout{BAREN-b/\number\wd0}
            \end{document}
            """#], fontProfile: .computerModern)
        XCTAssertEqual(document.messages, ["BAREN-c/338509", "BAREN-b/301463"])
    }

    func testCedillaRestoresOrdinarySpaceFactor() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
            \documentclass{baren}\begin{document}
            \setbox0=\hbox{a\c{Q}\edef\savedfactor{\the\spacefactor}\typeout{BAREN-Q/\savedfactor}.\edef\savedfactor{\the\spacefactor}\typeout{BAREN-period/\savedfactor}}
            \setbox0=\hbox{a\c{!}\edef\savedfactor{\the\spacefactor}\typeout{BAREN-bang/\savedfactor}}
            \sfcode99=2000
            \setbox0=\hbox{a\c{c}\edef\savedfactor{\the\spacefactor}\typeout{BAREN-custom/\savedfactor}}
            \end{document}
            """#], fontProfile: .computerModern)
        XCTAssertEqual(document.messages, ["BAREN-Q/1000", "BAREN-period/3000", "BAREN-bang/1000", "BAREN-custom/1000"])
    }

    func testCedillaScratchBoxFollowsOriginalAssignmentAndUnboxing() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
            \documentclass{baren}\begin{document}
            \setbox0=\hbox{WIDE}\c{c}\typeout{BAREN-c/\number\wd0}
            \setbox0=\hbox{WIDE}\c{C}\typeout{BAREN-C/\number\wd0}
            \setbox0=\hbox{WIDE}\c{g}\typeout{BAREN-g/\number\wd0}
            \setbox0=\hbox{WIDE}\c{}\typeout{BAREN-empty/\number\wd0}
            \end{document}
            """#], fontProfile: .computerModern)
        XCTAssertEqual(document.messages, ["BAREN-c/291271", "BAREN-C/0", "BAREN-g/1856857", "BAREN-empty/0"])
    }
}
