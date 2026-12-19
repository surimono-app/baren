import XCTest
@testable import BarenCore

final class AMSTextSymbolTests: XCTestCase {
    private let originalShape = #"""
    \DeclareFontFamily{U}{msa}{}
    \DeclareFontShape{U}{msa}{m}{n}{<-6>msam5<6-8>msam7<8->msam10}{}
    """#

    private func compile(_ body: String, shape: String? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + (shape ?? originalShape) +
            #"\begin{document}"# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testDeclaredAMSaShapeAlsoSuppliesAllThreeMathRegisters() throws {
        let source = originalShape + #"""
        \DeclareSymbolFont{AMSa}{U}{msa}{m}{n}
        \DeclareMathSymbol{\square}{\mathord}{AMSa}{"03}
        \begin{document}
        \noindent\fontsize{9}{15}\selectfont $\square_{\square_{\square}}$
        \typeout{\fontname\textfont\symAMSa/\number\fontdimen6\textfont\symAMSa}
        \typeout{\fontname\scriptfont\symAMSa/\number\fontdimen6\scriptfont\symAMSa}
        \typeout{\fontname\scriptscriptfont\symAMSa/\number\fontdimen6\scriptscriptfont\symAMSa}
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}"# + source
        ], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages, ["msam10 at 9.0pt/589825", "msam7 at 6.0pt/460314", "msam5/482424"])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["msam10", "msam7", "msam5"])
        XCTAssertTrue(runs.allSatisfy { $0.text == "□" && $0.texSlot == 3 })
    }

    func testOriginalAMSaOpticalBoundariesAndNumericalSlotDimensions() throws {
        let doc = try compile(#"""
        \chardef\qedchar=3
        \def\probe#1{\fontsize{#1}{20}\usefont{U}{msa}{m}{n}%
          \setbox0=\hbox{\qedchar\char3}%
          \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0}\box0\par}
        \probe{5}\probe{6}\probe{7.9}\probe{8}\probe{10}\probe{12}\probe{13.7}
        """#)
        XCTAssertEqual(doc.messages, ["msam5;709982/268529/0", "msam7 at 6.0pt;702174/292572/0",
            "msam7 at 7.9pt;924528/385219/0", "msam10 at 8.0pt;815562/353894/0",
            "msam10;1019452/442368/0", "msam10 at 12.0pt;1223342/530841/0",
            "msam10 at 13.7pt;1396648/606044/0"])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.count, 14)
        XCTAssertTrue(runs.allSatisfy { $0.texSlot == 3 && $0.text == "□" })
        XCTAssertEqual(runs.map(\.texFont), ["msam5","msam5","msam7","msam7","msam7","msam7",
            "msam10","msam10","msam10","msam10","msam10","msam10","msam10","msam10"])
    }

    func testPhysicalAMSaInstanceAndGroupRestoration() throws {
        let doc = try compile(#"""
        A{\font\qedfont=msam10 at13.25pt\qedfont\setbox0=\hbox{\char3}%
          \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0}\box0}B
        """#)
        XCTAssertEqual(doc.messages, ["msam10 at 13.25pt;675387/586137/0"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), ["cmr10", "msam10", "cmr10"])
        XCTAssertEqual(BarenFontFace(rawValue: "msam10"), .computerModern("msam10"))
    }

    func testOtherAMSaTextSlotsLettersAndOT1CommandsAreDiagnosed() throws {
        for body in [#"\char0"#, #"\char65"#, "A", #"\ae"#, #"\_"#] {
            XCTAssertThrowsError(try compile(#"\usefont{U}{msa}{m}{n}"# + body))
        }
        XCTAssertThrowsError(try compile(#"\usefont{U}{msb}{m}{n}\char3"#))
        XCTAssertThrowsError(try compile(#"\usefont{U}{msa}{m}{n}\char3"#, shape: #"""
            \DeclareFontFamily{U}{msa}{}
            \DeclareFontShape{U}{msa}{m}{n}{<->cmr10}{}
            """#))
    }
}
