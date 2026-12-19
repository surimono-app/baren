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

    func testEscapePrimitivesReturnBytesAndPreserveTokenKinds() throws {
        let source = #"""
        \let\hx\pdfescapehex \let\dc\pdfunescapehex
        \let\nm\pdfescapename \let\st\pdfescapestring
        \edef\val{\dc{00 20 23 25 28 29 2F 3C 3E 5B 5C 5D 7B 7D 7E 7F 80 FF}}
        \typeout{H=\hx{\val}}
        \typeout{N=\nm{\val}}
        \typeout{S=\st{\val}}
        \typeout{M=\hx{\dc{4-1 4?2F}}/\hx{\dc{a b zD}}/\hx{\dc{}}}
        \def\x{##}\typeout{PARAM=\hx{\x}|\hx{\string#}|\hx{##}}
        \typeout{TAIL=\hx{\dc{4z}}|\hx{\dc{4 }}|\hx{\dc{a !}}|\hx{\dc{gX}}}
        \def\p{A}\protected\def\q{B}
        \typeout{R=\hx{\p\q\noexpand\p}/\hx{\p}}
        \edef\A{\dc{41}}\edef\B{\string A}\def\C{A}
        \typeout{K=\ifx\A\B Y\else N\fi\ifx\A\C Y\else N\fi}
        \edef\A{\dc{20}}\def\B{ }
        \typeout{SP=\ifx\A\B Y\else N\fi}
        {\def\pdfescapehex{X}\typeout{ALIAS=\pdfescapehex/\hx{ab}}}
        \typeout{NUM=\ifnum\hx{A}=41 Y\else N\fi}
        """#
        let expected = [
            "H=0020232528292F3C3E5B5C5D7B7D7E7F80FF",
            ##"N=#20#23#25#28#29#2F#3C#3E#5B\#5D#7B#7D~#7F#80#FF"##,
            #"S=\000\040#%\(\)/<>[\\]{}~\177\200\377"#,
            "M=4142F0/ABD0/", "PARAM=2323|23|23232323", "TAIL=40|40|A0|", "R=415C71205C7020/41", "K=YN", "SP=Y", "ALIAS=X/6162", "NUM=Y"
        ]
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            XCTAssertEqual(try messages(source, profile), expected)
        }
    }

    func testExplNamesKeepTheirOriginalMeaningAfterRedefinition() throws {
        let source = #"""
        \documentclass{baren}\begin{document}\ExplSyntaxOn
        \ifdefined\tex_pdfescapehex:D\bad\fi
        \typeout{P=\ifpdfprimitive\pdfescapehex Y\else N\fi/\ifpdfprimitive\tex_escapehex:D Y\else N\fi}
        \def\pdfescapehex{X}
        \typeout{L=\tex_escapehex:D{\tex_unescapehex:D{41}}/\tex_escapename:D{/}/\tex_escapestring:D{(}}
        \ExplSyntaxOff A\end{document}
        """#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.messages, ["P=Y/N", #"L=41/#2F/\("#])
        }
    }

    func testEscapeProfilesAndLimits() throws {
        for name in ["pdfescapestring", "pdfescapename", "pdfescapehex", "pdfunescapehex"] {
            let probe = #"\ifdefined\\#(name)\bad\fi\typeout{other}"#
            for profile in [BarenEngineProfile.pTeX, .upTeX] {
                XCTAssertEqual(try messages(probe, profile), ["other"])
            }
            XCTAssertThrowsError(try messages(#"\edef\x{\\#(name){\notdefined}}"#))
        }
        let tooLong = String(repeating: "A", count: 125_001)
        XCTAssertThrowsError(try messages(#"\edef\x{\pdfescapehex{\#(tooLong)}}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Expanded token list is too large"), "\(error)")
        }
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
