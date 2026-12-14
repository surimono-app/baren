import XCTest
@testable import BarenCore

final class MathAccentDeclarationTests: XCTestCase {
    private func compile(_ source: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + source], fontProfile: .computerModern)
    }

    func testPackageSetterReceivesClassAndHexSlotAndCanRedeclareAWrappedAccent() throws {
        let doc = try compile(#"""
        \makeatletter
        \def\set@mathaccent#1#2#3#4{%
          \xdef#2{\noexpand\mathaccentV{\string#3}\hexnumber@#1#4}%
          \MakeRobust#2}
        \DeclareMathAccent{\probe}{\mathalpha}{operators}{"5E}
        \expandafter\let\expandafter\saved\csname probe \endcsname
        \let\probe\undefined
        \DeclareMathAccent{\probe}{\mathord}{letters}{9}
        \expandafter\let\expandafter\second\csname probe \endcsname
        \makeatother
        \begin{document}
        \typeout{M-one:\meaning\saved}
        \typeout{M-two:\meaning\second}
        A
        \end{document}
        """#)
        XCTAssertEqual(doc.messages, [
            #"M-one:macro:->\mathaccentV {\mathalpha}05E"#,
            #"M-two:macro:->\mathaccentV {\mathord}109"#
        ])
    }

    func testPackageSetterFailuresAreNotSilentlyReplacedByTheDefault() {
        XCTAssertThrowsError(try compile(#"""
        \makeatletter
        \def\set@mathaccent#1#2#3#4{\undefinedaccentsetter}
        \DeclareMathAccent{\probe}{\mathalpha}{operators}{"5E}
        \makeatother
        \begin{document}X\end{document}
        """#))
    }

    func testRobustNameAndSavedImplementationFollowTheFormat() throws {
        let doc = try compile(#"""
        \DeclareMathAccent{\myaccent}{\mathalpha}{operators}{"5E}
        \typeout{M-first=\meaning\myaccent}
        \expandafter\let\expandafter\original\csname myaccent \endcsname
        \typeout{M-hidden=\meaning\original}
        \DeclareMathAccent{\myaccent}{\mathord}{operators}{"7F}
        \expandafter\let\expandafter\changed\csname myaccent \endcsname
        \typeout{M-changed=\meaning\changed}
        \DeclareMathAccent{\myslash}{\mathord}{letters}{"7E}
        \expandafter\let\expandafter\other\csname myslash \endcsname
        \typeout{M-other=\meaning\other}
        \begin{document}
        \noindent $\original{x}\quad\myaccent{y}\quad
          a_{\myaccent z}\quad\myslash{b}$
        \end{document}
        """#)
        let trace = doc.messages.filter { $0.hasPrefix("M-") }.map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        XCTAssertEqual(trace, [
            #"M-first=macro:->\protect \myaccent"#,
            #"M-hidden=macro:->\mathaccent "705E\relax"#,
            #"M-changed=macro:->\mathaccent "007F\relax"#,
            #"M-other=macro:->\mathaccent "017E\relax"#
        ])
        let glyphs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(glyphs.map(\.texSlot), [94, 120, 127, 121, 97, 127, 122, 126, 98])
        XCTAssertEqual(glyphs.map(\.texFont),
                       ["cmr10", "cmmi10", "cmr10", "cmmi10", "cmmi10", "cmr7", "cmmi7", "cmmi10", "cmmi10"])
    }

    func testExistingAccentChangesGloballyAndInsideScripts() throws {
        let doc = try compile(#"""
        {\DeclareMathAccent{\hat}{\mathord}{operators}{"7F}}
        \begin{document}$\hat x_{a_{\hat b}}$\end{document}
        """#)
        let marks = doc.pages.flatMap(\.runs).filter { $0.texSlot == 127 }
        XCTAssertEqual(marks.map(\.texFont), ["cmr10", "cmr5"])
    }

    func testInvalidSelectorsAndCollisionsStopBeforeRendering() {
        for declaration in [
            #"\DeclareMathAccent{X}{\mathord}{operators}{0}"#,
            #"\DeclareMathAccent{\word}{8}{operators}{0}"#,
            #"\DeclareMathAccent{\word}{\mathord}{missing}{0}"#,
            #"\DeclareMathAccent{\word}{\mathord}{operators}{256}"#,
            #"\DeclareMathAccent{\word}{\mathord}{operators}{12X}"#,
            #"\def\word{A}\DeclareMathAccent{\word}{\mathord}{operators}{12}"#,
            #"\expandafter\def\csname word \endcsname{A}\DeclareMathAccent{\word}{\mathord}{operators}{12}"#
        ] {
            XCTAssertThrowsError(try compile(declaration + #"\begin{document}X\end{document}"#), declaration)
        }
        XCTAssertThrowsError(try compile(#"""
        \begin{document}\DeclareMathAccent{\word}{\mathord}{operators}{12}X\end{document}
        """#))
    }
}
