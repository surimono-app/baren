import XCTest
@testable import BarenCore

final class MathEllipsisTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\pagestyle{empty}\begin{document}
        \def\probe#1{\setbox0=\hbox{$#1$}\typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        """# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testLowAndCenteredDotsPreservePunctuationAndMathStyles() throws {
        let document = try compile(#"""
        \probe{a\mathellipsis b}\probe{\displaystyle a\mathellipsis b}
        \probe{x_{a\mathellipsis b}}\probe{x_{y_{a\mathellipsis b}}}
        \probe{a,\ldots,b}\probe{a+\cdots+b}\probe{x_{a+\cdots+b}}
        \probe{a\dots b}\probe{a\ldotp b\cdotp c\colon d}
        """#)
        XCTAssertEqual(document.messages, [
            "1610705/455111/0", "1610705/455111/0", "1389008/282168/98303",
            "1617739/282168/187504", "2084019/455111/127431", "2994237/455111/54613",
            "2193648/282168/152917", "1610705/455111/0", "2126198/455111/0"
        ])
    }

    func testSavedEllipsisMacrosObserveRedefinedPunctuation() throws {
        let document = try compile(#"""
        \let\savedlow\mathellipsis\let\savedcenter\cdots\let\savedldotp\ldotp\let\savedcdotp\cdotp
        \def\ldotp{+}\probe{a\savedlow b}\let\ldotp\savedldotp\probe{a\savedlow b}
        \def\cdotp{=}\probe{a\savedcenter b}\let\cdotp\savedcdotp\probe{a\savedcenter b}
        \mathcode`.="302B\probe{a\mathellipsis b+\cdots+c}
        """#)
        XCTAssertEqual(document.messages, [
            "2666564/455111/54613", "1610705/455111/0", "2375300/455111/0",
            "1610705/455111/0", "4260879/455111/54613"
        ])
    }

    func testVerticalAndDiagonalDotsKeepTextBoxGeometryInsideScripts() throws {
        let document = try compile(#"""
        \probe{\vdots}\probe{\ddots}\probe{A\vdots B\ddots C}
        \probe{A_{x\vdots y}+B_{x\ddots y}}\probe{A_{B_{x\vdots y\ddots z}}}
        """#)
        XCTAssertEqual(document.messages, [
            "182045/986680/0", "764583/986680/0", "2701850/986680/0",
            "3921203/447828/850147", "2590384/447828/990684"
        ])
    }

    func testArrayLookaheadSeesItsClosingTemplateBeforeColumnOrPrimitiveRowBoundary() throws {
        let document = try compile(#"""
        \baselineskip=12pt\arraycolsep=5pt
        \setbox11=\hbox{\vrule height.7\baselineskip depth.3\baselineskip width0pt}
        \def\inspect{\futurelet\next\inspectnext}
        \def\inspectnext{\ifx\next$\typeout{DOLLAR}\else\typeout{OTHER}\fi}
        \probe{\begin{array}{cc}a\inspect&b\\{c\inspect}&d\end{array}}
        \probe{\begin{array}{c}a\inspect\cr b\inspect\\c\end{array}}
        \probe{\begin{array}{cc}a&\begin{array}{cc}x\inspect&y\\z&w\end{array}\\c\inspect&d\end{array}}
        \def\ending{a\inspect}
        \probe{\begin{array}{cc}\ending&b\end{array}}
        \let\tabalias=&
        \probe{\begin{array}{cc}a\inspect\tabalias b\end{array}}
        \def\inspectarg#1{\typeout{\meaning#1}}
        \def\inspectend#1{\inspectarg{#1}#1}
        \probe{\begin{array}{cc}a\inspectend\tabalias b\end{array}}
        \probe{\begin{array}{cc}a\inspectarg{\tabalias}&b\end{array}}
        """#)
        XCTAssertEqual(document.messages, [
            "DOLLAR", "OTHER", "1998242/950272/622592",
            "DOLLAR", "OTHER", "1001776/1343488/1015808",
            "DOLLAR", "DOLLAR", "3829230/1343488/1015808",
            "DOLLAR", "1938394/557056/229376",
            "DOLLAR", "1938394/557056/229376",
            "math shift character $", "1938394/557056/229376",
            "alignment tab character &", "1938394/557056/229376"
        ])
    }

}
