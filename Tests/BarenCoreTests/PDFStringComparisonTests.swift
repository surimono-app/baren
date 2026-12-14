import XCTest
@testable import BarenCore

final class PDFStringComparisonTests: XCTestCase {
    private func messages(_ source: String, _ profile: BarenEngineProfile = .pdfTeX) throws -> [String] {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile).messages
    }

    func testExpandedOperandsMatchPDFTeXInBothOutputModes() throws {
        let source = #"""
        \makeatletter
        \let\compare\pdfstrcmp
        \def\expr{A}\protected\def\prot{A}
        \def\both#1#2{\typeout{C=\compare{#1}{#2}}}
        \both{abc}{abc}\both{!}{a}\both{ab}{a}\both{aaa}{aab}\both{ }{}\both{a}{a }
        \both{\expr}{A}\both{\prot}{A}\both{\prot}{\noexpand\prot}
        \both{{a}}{{a}}\both{a}{{a}}\both{\string\relax}{\relax}\both{\relax}{\string\relax\space}
        \typeout{H=\pdfstrcmp{##}{\string#\string#}}
        \typeout{U=\pdfstrcmp{\unexpanded{\expr}}{\expr}}
        \typeout{N=\pdfstrcmp{\pdfstrcmp{a}{b}}{-1}}
        \edef\b{\pdfstrcmp\bgroup a}{a}}\typeout{B=\b}
        \typeout{O=\pdfstrcmp\relax{a}{a}}
        """#
        let expected = [0, -1, 1, -1, 1, -1, 0, 1, 0, 0, -1, -1, 0].map { "C=\($0)" }
            + ["H=1", "U=1", "N=0", "B=0", "O=0"]
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            XCTAssertEqual(try messages(source, profile), expected, profile.rawValue)
        }
    }

    func testEscapeCharacterWordSeparatorsAndParameterTokens() throws {
        let source = #"""
        \makeatletter
        \let\pc\pdfstrcmp
        \typeout{p=\ifpdfprimitive\pdfstrcmp Y\else N\fi}
        \typeout{ALPHA=\pc{a}{A}}
        \typeout{H1=\pc{#}{\string#}}
        \typeout{H2=\pc{#}{\string#\string#}}
        \typeout{PCT=\pc{\string\%}{\%}}
        \typeout{CSTR=\pc{\relax}{\string\relax\space}}
        \typeout{NO=\pc{\noexpand\undefined}{\string\undefined\space}}
        \def\say#1{\typeout{VAL=#1}}
        \edef\x{\pc{a}{b}}\say{\x}
        \typeout{IS=\ifnum\pc{a}{ab}<0 Y\else N\fi}
        """#
        XCTAssertEqual(try messages(source), [
            "p=Y", "ALPHA=1", "H1=1", "H2=0", "PCT=0", "CSTR=0", "NO=0", "VAL=-1", "IS=Y"
        ])
    }

    func testOctetsIncludingNULAreUnsignedAndNeverTerminateText() throws {
        let source = #"""
        \catcode0=12 \catcode255=12 \catcode127=12 \catcode128=12
        \typeout{NUL=\pdfstrcmp{a^^@b}{a}}
        \typeout{NUL2=\pdfstrcmp{a^^@b}{a^^@c}}
        \typeout{HIGH=\pdfstrcmp{^^ff}{^^7f}/\pdfstrcmp{^^80}{^^7f}/\pdfstrcmp{^^ff}{^^80}}
        """#
        XCTAssertEqual(try messages(source), ["NUL=1", "NUL2=-1", "HIGH=1/1/1"])
    }

    func testAliasesAndUnimplementedEngineProfiles() throws {
        let trace = #"""
        \let\cmp\pdfstrcmp
        {\def\pdfstrcmp{99}\typeout{X=\pdfstrcmp/\cmp{A}{B}}}
        \typeout{Y=\pdfstrcmp{B}{A}}
        """#
        XCTAssertEqual(try messages(trace), ["X=99/-1", "Y=1"])
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertEqual(try messages(#"\ifdefined\pdfstrcmp\bad\fi\typeout{other}"#, profile), ["other"])
            XCTAssertThrowsError(try messages(#"\edef\x{\pdfstrcmp{a}{b}}"#, profile))
        }
        XCTAssertThrowsError(try messages(#"\edef\x{\pdfstrcmp{a}b}"#))
        XCTAssertThrowsError(try messages(#"\edef\x{\pdfstrcmp{a}{\missing}}"#))
    }
}
