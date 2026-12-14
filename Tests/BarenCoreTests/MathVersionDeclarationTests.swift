import XCTest
@testable import BarenCore

final class MathVersionDeclarationTests: XCTestCase {
    private func compile(_ declarations: String, _ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\makeatletter"# + declarations +
            #"\begin{document}\noindent"# + body + #"\end{document}"#], fontProfile: .computerModern)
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

    func testUnsupportedProgramsAndLateOrMissingVersionsStop() {
        XCTAssertThrowsError(try compile("", #"\DeclareMathVersion{extra}$a$"#))
        XCTAssertThrowsError(try compile(#"\DeclareMathVersion{extra}\def\mv@extra{X}"#, #"\mathversion{extra}$a$"#))
        XCTAssertThrowsError(try compile(#"\SetSymbolFont{letters}{unknown}{OML}{cmm}{b}{it}"#, "$x$"))
    }
}
