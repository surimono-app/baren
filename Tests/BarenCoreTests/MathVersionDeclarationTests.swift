import XCTest
@testable import BarenCore

final class MathVersionDeclarationTests: XCTestCase {
    private func compile(_ declarations: String, _ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\makeatletter"# + declarations +
            #"\begin{document}\noindent"# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testRawMathGroupsUseTheFormatAllocator() throws {
        let doc = try compile(#"""
        \ifx\newfam\new@mathgroup\typeout{G:SAME}\fi
        \allocationnumber=99\relax
        {\new@mathgroup\rawone\typeout{G:\number\rawone/\the\count18/\the\allocationnumber}}
        \typeout{G:\number\rawone/\the\count18/\the\allocationnumber}
        """#, #"""
        {}abc\newfam\rawtwo\typeout{G:\number\rawtwo/\the\count18/\the\allocationnumber}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("G:") },
                       ["G:SAME", "G:4/4/4", "G:4/4/99", "G:5/5/5"])
        XCTAssertThrowsError(try compile("", #"\new@mathgroup\bad"#)) {
            XCTAssertTrue(String(describing: $0).contains("only in the preamble"), "\($0)")
        }
        XCTAssertThrowsError(try compile(#"\count18=15 \newfam\excess"#, "{}x")) {
            XCTAssertTrue(String(describing: $0).contains(#"No room for a new \mathgroup"#), "\($0)")
        }
    }

    func testAlreadyAllocatedSymbolFontIsBoundToEachVersionOnce() throws {
        let doc = try compile(#"""
        \DeclareMathVersion{other}
        \new@mathgroup\symextra
        \def\enc{OT1}\def\family{cmss}\def\series{m}\def\shape{n}
        \new@symbolfont\symextra\enc\family\series\shape
        \DeclareSymbolFontAlphabet{\Extra}{extra}
        \SetSymbolFont{extra}{bold}{OT1}{cmr}{bx}{n}
        \typeout{F:\number\symextra/\the\count18/\the\c@mv@normal/\the\c@mv@bold/\the\c@mv@other}
        """#, #"""
        $\Extra{A}$ {\mathversion{bold}$\Extra{B}$} {\mathversion{other}$\Extra{C}$}
        """#)
        XCTAssertTrue(doc.messages.contains("F:4/4/5/5/5"))
        XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont), ["cmss10", "cmbx10", "cmss10"])
    }

    func testPrivateSymbolFontBindingRejectsInvalidAndOverlappingGroups() throws {
        XCTAssertThrowsError(try compile(#"\newfam\symletters\new@symbolfont\symletters{OT1}{cmr}{m}{n}"#, "$x$")) {
            XCTAssertTrue(String(describing: $0).contains("already registered"), "\($0)")
        }
        for declaration in [#"\chardef\symextra=4"#, #"\let\symextra\symletters"#,
                            #"\newfam\first\newfam\symextra"#,
                            #"\newfam\symextra\new@symbolfont\symextra{OT1}{cmr}{m}{n}"#] {
            XCTAssertThrowsError(try compile(declaration + #"\new@symbolfont\symextra{OT1}{cmss}{m}{n}"#, "$x$")) {
                XCTAssertTrue(String(describing: $0).contains("unused, sequential"), "\($0)")
            }
        }
    }

    func testPrimitiveEndCanTerminateAMathTokenScan() throws {
        let doc = try compile(#"""
        \let\saved\@@end\typeout{T:\meaning\saved}
        \ifx\end\@@end\typeout{T:wrong}\fi
        \outer\def\finish{\@@end}
        \def\scan#1{\ifx#1\saved\typeout{T:stop}\else\typeout{T:wrong}\fi}
        """#, #"$x\expandafter\scan\finish y$"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("T:") }, [#"T:\end"#, "T:stop"])
        XCTAssertThrowsError(try compile("", #"$x\@@end y$"#)) {
            XCTAssertTrue(String(describing: $0).contains(#"\@@end"#), "\($0)")
        }
        XCTAssertThrowsError(try compile("", #"{}A\@@end B"#)) {
            XCTAssertTrue(String(describing: $0).contains("Direct execution of the TeX end primitive"), "\($0)")
        }
    }

    func testRawGroupsAreNotDeclaredSymbolFonts() throws {
        for declaration in [#"\new@mathgroup\symextra"#, #"\let\symextra\symletters"#] {
            XCTAssertThrowsError(try compile(declaration + #"\DeclareSymbolFont{extra}{OT1}{cmss}{m}{n}"#, "$x$")) {
                XCTAssertTrue(String(describing: $0).contains("Unknown symbol font: extra"), "\($0)")
            }
        }
        let doc = try compile(#"\newfam\raw"#, #"$\mathbf{\typeout{F:\the\fam/\the\c@mv@normal/\the\count18/\number\raw}x}$"#)
        XCTAssertTrue(doc.messages.contains("F:4/5/4/4"))
    }

    func testSymbolAllocationPublishesItsNumberOnce() throws {
        let doc = try compile(#"""
        \let\symextra\relax\DeclareSymbolFont{extra}{OT1}{cmss}{m}{n}
        \typeout{F:\number\symextra/\the\count18/\the\allocationnumber/\the\c@mv@normal}
        \allocationnumber=99 \DeclareSymbolFont{extra}{OT1}{cmr}{bx}{n}
        \typeout{F:\number\symextra/\the\count18/\the\allocationnumber/\the\c@mv@normal}
        """#, "$x$")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F:") }, ["F:4/4/4/5", "F:4/4/99/5"])
    }

    func testGroupCanBeBoundDuringTheBeginDocumentHook() throws {
        let doc = try compile(#"""
        \AtBeginDocument{\new@mathgroup\symextra
            \new@symbolfont\symextra{OT1}{cmss}{m}{n}
            \typeout{F:\number\symextra/\the\count18/\the\allocationnumber/\the\c@mv@normal}}
        """#, "$x$")
        XCTAssertTrue(doc.messages.contains("F:4/4/4/5"))
    }

    func testVersionCanOverrideOnlyOperatorsAndRestoreItsParent() throws {
        let doc = try compile(#"""
        \DeclareMathVersion{roman}
        \SetSymbolFont{operators}{roman}{OT1}{cmr}{bx}{n}
        """#, #"""
        $1a$ {\mathversion{roman}$2b$} {\mathversion{bold}$3c$} $4d$
        \typeout{M:\the\c@mv@roman/\math@version}
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont),
                       ["cmr10", "cmmi10", "cmbx10", "cmmi10", "cmbx10", "cmmib10", "cmr10", "cmmi10"])
        XCTAssertEqual(doc.messages, ["M:4/normal"])
    }

    func testLetCopiesTheOldProgramAndEditsOnlyAffectTheNamedVersion() throws {
        let doc = try compile(#"""
        \DeclareMathVersion{other}
        \let\mv@other\mv@bold
        \SetSymbolFont{operators}{bold}{OT1}{cmr}{m}{n}
        """#, #"{\mathversion{other}$2b$}{\mathversion{bold}$3c$}"#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont), ["cmbx10", "cmmib10", "cmr10", "cmmib10"])
    }

    func testRedeclarationUsesGroupDefaultsAndReusesItsCounter() throws {
        let doc = try compile(#"""
        \SetSymbolFont{operators}{normal}{OT1}{cmr}{bx}{n}
        \DeclareMathVersion{other}
        \let\savedcounter\c@mv@other
        \SetSymbolFont{letters}{other}{OML}{cmm}{b}{it}
        \DeclareMathVersion{other}
        \ifx\savedcounter\c@mv@other\else\badcounter\fi
        """#, #"{\mathversion{other}$9x$} $8y$"#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont), ["cmr10", "cmmi10", "cmbx10", "cmmi10"])
    }

    func testBeginDocumentCopiesAndAlphabetSizes() throws {
        let doc = try compile(#"""
        \DeclareMathVersion{special}
        \SetMathAlphabet{\mathit}{special}{OT1}{cmr}{bx}{n}
        \AtBeginDocument{\DeclareMathVersion{tabular}\let\mv@tabular\mv@special}
        """#, #"""
        {\mathversion{tabular}$\mathit{B}\mathit{C}$\typeout{M:\the\c@mv@tabular}}
        $\mathit{A}$\typeout{M:\the\c@mv@normal}
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont), ["cmbx10", "cmbx10", "cmti10"])
        XCTAssertEqual(doc.messages, ["M:5", "M:5"])
    }

    func testInstalledFamiliesSurviveLocalProgramChangesUntilTheNextSetup() throws {
        let doc = try compile("", #"""
        $a$ {\let\mv@normal\mv@bold $b$} {\let\mv@normal\relax $c$}
        {\let\mv@normal\mv@bold\mathversion{normal}$d$} $e$
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont),
                       ["cmmi10", "cmmi10", "cmmi10", "cmmib10", "cmmi10"])
        XCTAssertThrowsError(try compile("", #"$a$\let\mv@normal\relax\mathversion{normal}$b$"#))
    }

    func testReservedCountersDoNotCollideWithNewRegisters() throws {
        let doc = try compile(#"\newcount\myCount\myCount=42 \DeclareMathVersion{more}"#,
                              #"$a$\typeout{M:\the\myCount/\the\c@mv@normal/\the\c@mv@bold/\the\c@mv@more}"#)
        XCTAssertEqual(doc.messages, ["M:42/4/4/4"])
    }

    func testAlphabetNumbersAndFontsAreIndependentForEachVersion() throws {
        let doc = try compile(#"""
        \def\trace{\typeout{F:\the\fam/\the\count18/\the\c@mv@normal/\the\c@mv@bold}}
        """#, #"""
        $\mathbf{\trace X}\mathsf{\trace a}$
        {\boldmath $\mathsf{\trace b}\mathbf{\trace Y}$}
        $\mathbf{\trace Z}$
        """#)
        XCTAssertEqual(doc.messages, ["F:4/3/5/4", "F:5/3/6/4", "F:4/3/6/5", "F:5/3/6/6", "F:4/3/6/6"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont),
                       ["cmbx10", "cmss10", "cmssbx10", "cmbx10", "cmbx10"])
    }

    func testVersionCopyHasIndependentAlphabetsAndCounter() throws {
        let doc = try compile(#"""
        \DeclareMathVersion{other}
        \let\mv@other\mv@bold
        \SetMathAlphabet{\mathit}{other}{OT1}{cmss}{m}{n}
        """#, #"""
        $\mathit{A}$ {\mathversion{other}$\mathit{B}$} {\boldmath $\mathit{C}$}
        \typeout{M:\the\c@mv@normal/\the\c@mv@other/\the\c@mv@bold}
        """#)
        XCTAssertEqual(doc.messages, ["M:5/5/5"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont), ["cmti10", "cmss10", "cmbxti10"])
    }

    func testPreambleBoxReleasesAlphabetBeforeSymbolDeclaration() throws {
        let doc = try compile(#"""
        \DeclareMathAlphabet{\myroman}{OT1}{cmr}{m}{n}
        \setbox0=\hbox{$\myroman{\typeout{P:\the\fam}X}$}
        \typeout{Q:\the\c@mv@normal/\the\count18}
        \DeclareSymbolFont{more}{OT1}{cmss}{m}{n}
        """#, #"""
        \box0$\myroman{\typeout{D:\the\fam/\the\count18/\the\c@mv@bold}Y}$
        """#)
        XCTAssertEqual(doc.messages, ["P:4", "Q:4/3", "D:5/4/5"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont), ["cmr10", "cmr10"])
    }

    func testLocalFamiliesAreReusedAfterPackingButNotInsideOneFormula() throws {
        let names = Array("abcdefghijklm").map { "\\test" + String($0) }
        let declarations = names.map { "\\DeclareMathAlphabet{" + $0 + "}{OT1}{cmr}{m}{n}" }.joined()
        let full = names.prefix(12).map { $0 + "{x}" }.joined()
        let doc = try compile(declarations, "$" + full +
            #"$\typeout{M:\the\c@mv@normal}$\testm{\typeout{L:\the\fam}y}$"#)
        XCTAssertEqual(doc.messages, ["M:14", "L:14"])
        XCTAssertThrowsError(try compile(declarations, "$" + full + #"\testm{y}$"#))
    }

    func testNestedShiftReleasesSelectorsButPreservesTheInstalledPhysicalFamily() throws {
        let names = Array("abcdefghij").map { "\\test" + String($0) }
        let definitions = names.map { "\\DeclareMathAlphabet{" + $0 + "}{OT1}{cmr}{m}{n}" }.joined()
        let start = "$" + names.map { $0 + "{x}" }.joined() + "$"
        let setup = definitions + #"""
        \DeclareMathAlphabet{\firstlocal}{OT1}{cmr}{bx}{n}
        \DeclareMathAlphabet{\innerlocal}{OT1}{cmr}{m}{n}
        \DeclareMathAlphabet{\lastlocal}{OT1}{cmss}{m}{n}
        \def\trace{\typeout{M:\the\fam}}
        """#
        for reuse in [false, true] {
            let last = reuse ? #"\lastlocal{\trace Z}"# : "W"
            let doc = try compile(setup, start + #"$\firstlocal{\trace X}\hbox{$\innerlocal{\trace Y}$}"# + last + "$")
            XCTAssertEqual(doc.messages, reuse ? ["M:14", "M:15", "M:14"] : ["M:14", "M:15"])
            // In pdfLaTeX a reused textfont14 changes both outer noads;
            // the inner hbox has already been packed with textfont15.
            XCTAssertEqual(Array(doc.pages.flatMap(\.runs).compactMap(\.texFont).suffix(3)),
                           reuse ? ["cmss10", "cmr10", "cmss10"] : ["cmbx10", "cmr10", "cmmi10"])
        }
    }

    func testMissingLocallyDefinedResetCannotBeUsedOutsideTheGroup() {
        XCTAssertThrowsError(try compile(#"\begingroup\DeclareMathVersion{x}\endgroup"#, #"\mathversion{x}$A$"#))
    }

    func testUnsupportedProgramsAndLateOrMissingVersionsStop() {
        XCTAssertThrowsError(try compile("", #"\DeclareMathVersion{extra}$a$"#))
        XCTAssertThrowsError(try compile(#"\DeclareMathVersion{extra}\def\mv@extra{X}"#, #"\mathversion{extra}$a$"#))
        XCTAssertThrowsError(try compile(#"\SetSymbolFont{letters}{unknown}{OML}{cmm}{b}{it}"#, "$x$"))
    }
}
