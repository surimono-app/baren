import XCTest
@testable import BarenCore

final class KernelLimitOperatorTests: XCTestCase {
    private func dimensions(_ style: String, _ operators: [String]) throws -> [String] {
        let formulas = operators.map { #"\measure{\#(style) \\#($0)_{i=0}^{n}x}"# }.joined(separator: "\n")
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \def\measure#1{\setbox0=\hbox{$#1$}\typeout{D=\number\wd0/\number\ht0/\number\dp0}\noindent\box0\par}
        \#(formulas)
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: .dvi)
        return doc.messages.filter { $0.hasPrefix("D=") }.map { String($0.dropFirst(2)) }
    }

    func testKernelLimitsFollowMathStyleAndExplicitOverrides() throws {
        // Measured with LaTeX article 10pt, each operator followed by _{i=0}^{n}x.
        let ops = ["lim", "limsup", "liminf", #"lim\nolimits"#, #"liminf\limits"#]
        XCTAssertEqual(try dimensions(#"\textstyle"#, ops), [
            "2275748/490611/162016", "3371655/490611/162016", "3182330/490611/162016",
            "2275748/490611/162016", "2300587/849236/478320"
        ])
        XCTAssertEqual(try dimensions(#"\displaystyle"#, ops), [
            "1394005/849236/478320", "2489912/849236/605751", "2300587/849236/478320",
            "2275748/490611/162016", "2300587/849236/478320"
        ])
        XCTAssertEqual(try dimensions(#"\scriptstyle"#, Array(ops.prefix(3))), [
            "1881368/338858/131071", "2757400/338858/131071", "2607805/338858/131071"
        ])
    }

    func testRobustExpansionAndReplacementByAPackage() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}\makeatletter
        \typeout{LOG/\lim/}
        \protected@edef\trace{\lim_{i=0}^n}
        \typeout{TRACE/\meaning\trace/}
        $\displaystyle\trace x$
        \protected\def\lim{\mathop{\operator@font lim}}
        \protected@edef\trace{\lim_{i=0}^n}
        \typeout{TRACE/\meaning\trace/}
        $\displaystyle\trace x$
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertTrue(doc.messages.contains(#"LOG/\lim /"#))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TRACE/") }, [
            #"TRACE/macro:->\protect \lim  _{i=0}^n/"#, #"TRACE/macro:->\lim _{i=0}^n/"#
        ])
    }

    func testOtherDisplayOperatorsKeepTheirOwnDimensions() throws {
        XCTAssertEqual(try dimensions(#"\displaystyle"#, ["min", "max", "sup", "inf", "det", "Pr", "gcd"]), [
            "1576050/831813/478320", "1703482/676293/478320", "1470463/676293/605751",
            "1332755/849236/478320", "1394004/849236/478320", "1332755/841953/478320",
            "1466822/849236/605751"
        ])
    }
}
