import XCTest
@testable import BarenCore

final class VerticalLabelTests: XCTestCase {
    // Reference positions from a zero-ink special immediately before
    // each label in 10pt article. Compare with the unmarked DVI as well.
    private func compile(_ body: String, settings: String = "", two: Bool = false,
                         profile: BarenEngineProfile = .dvi, height: Int = 118) throws -> PageDocument {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=\#(two ? 469 : 345)pt\textheight=\#(height)pt
        \oddsidemargin=\#(two ? 0 : 62)pt\evensidemargin=\oddsidemargin
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \#(two ? #"\twocolumn\flushbottom"# : #"\onecolumn\raggedbottom"#)
        \pagestyle{empty}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        let input = #"""
        \documentclass{probe}
        \def\L#1{\noindent#1\strut\par}
        \#(settings)
        \begin{document}
        \#(body)
        \L{Z}\end{document}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": cls],
                                 fontProfile: .computerModern, engineProfile: profile)
    }

    func testVerticalLabelsIncludeDepthAndSpacingWhileInlineLabelsStayOnTheBaseline() throws {
        for two in [false, true] {
            let result = try compile(#"\L{Ag}\label{a}\label{b}\vskip8pt\label{c}\L{B}"#, two: two)
            XCTAssertEqual(result.pages.flatMap(\.anchors).map(\.ySP), [9_100_987, 9_100_987, 9_625_275])
            let plain = try compile(#"\L{Ag}\vskip2pt\label{a}\L{B}"#, settings: #"\nofiles"#, two: two)
            XCTAssertEqual(plain.pages.first?.anchors.first?.ySP, 9_232_059)
            let inline = try compile(#"\noindent Ag\label{a}B\par\label{b}\L{C}"#, two: two)
            XCTAssertEqual(inline.pages.flatMap(\.anchors).map(\.ySP), [8_865_055, 8_992_486])
        }
    }

    func testEachVerticalLabelUsesItsOwnStretchPrefix() throws {
        let body = #"\L{Ag}\vskip 1pt plus 1fil\label{a}\vskip 2pt plus 2fil\label{b}\L{B}\penalty-10000\L{C}"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let single = try compile(body, profile: profile)
            let pair = try compile(body, two: true, profile: profile)
            XCTAssertEqual(single.pages.flatMap(\.anchors).map(\.ySP), [11_198_067, 15_392_226])
            XCTAssertEqual(pair.pages.flatMap(\.anchors).map(\.ySP), [11_198_139, 15_392_443])
        }
    }

    func testTopFloatAndMinipageKeepTheirOwnGlueSeparateFromTheColumn() throws {
        let inside = #"\noindent Ag\strut\par\vskip3pt plus 2fill\label{f}"#
        let tail = #"\L{A}\vskip0pt plus1fil\L{B}\penalty-10000\L{C}"#
        for body in [#"\begin{figure}[t]"# + inside + #"\end{figure}"#,
                     #"\noindent\begin{minipage}{50pt}"# + inside + #"\end{minipage}\par"#] {
            let doc = try compile(body + tail, two: true, height: 183)
            XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.ySP), [9_192_735])
        }
    }

    func testLeadingLabelsPrecedeTopSkipInTheSelectedColumn() throws {
        let first = try compile(#"\label{a}\L{A}"#)
        XCTAssertEqual(first.pages.first?.anchors.first?.ySP, 8_209_695)
        let top = try compile(#"\vspace*{6pt}\label{a}\L{A}"#)
        XCTAssertEqual(top.pages.first?.anchors.first?.ySP, 9_258_271)
        let next = try compile(#"\L{Ag}\newpage\label{a}\L{B}"#, two: true)
        XCTAssertEqual(next.pages.count, 1)
        XCTAssertEqual(next.pages.first?.anchors.first?.xSP, 20_432_159)
        XCTAssertEqual(next.pages.first?.anchors.first?.ySP, 8_209_695)
        XCTAssertEqual(next.pages.first?.rules.count, 0)
    }
}
