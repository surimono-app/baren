import XCTest
@testable import BarenCore

final class NewTXDeclarationTests: XCTestCase {
    private func compile(_ declarations: String, _ body: String, profile: BarenFontProfile = .computerModern) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + declarations +
            #"\begin{document}\noindent"# + body + #"\end{document}"#], fontProfile: profile)
    }

    func testScaledTextFontsAndRestoration() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{ntxtlf}{\fontdimen2\font=.35em }
        \DeclareFontShape{OT1}{ntxtlf}{m}{n}{<->s*[.875]ntx-Regular-tlf-ot1}{}
        \DeclareFontFamily{OT1}{qhv}{}
        \DeclareFontShape{OT1}{qhv}{b}{n}{<->rm-qhvb}{}
        """#, #"""
        {\usefont{OT1}{ntxtlf}{m}{n}A V{\usefont{OT1}{qhv}{b}{n}B}C}D
        """#)
        let runs = doc.pages.flatMap(\.runs)
        let rm = "ntx-Regular-tlf-ot1"
        XCTAssertEqual(runs.map(\.texFont), [rm, rm, "rm-qhvb", rm, "cmr10"])
        XCTAssertEqual(runs.map(\.sizeSP), [573440, 573440, 655360, 573440, 655360])
        XCTAssertEqual(runs[1].xSP - runs[0].xSP - runs[0].advanceSP, 200707)
    }

    func testMathFamiliesUseTheDeclaredMetricsInAllSizes() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{minntx}{}
        \DeclareFontShape{OT1}{minntx}{m}{n}{<->ntx-Regular-tlf-ot1}{}
        \DeclareFontFamily{OML}{ntxmi}{}
        \DeclareFontShape{OML}{ntxmi}{m}{it}{<-6.3>ntxmi15<6.3-8.6>ntxmi17<8.6->ntxmi1}{}
        \DeclareSymbolFont{operators}{OT1}{minntx}{m}{n}
        \DeclareSymbolFont{letters}{OML}{ntxmi}{m}{it}
        """#, #"$1x^{y_z}$"#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["ntx-Regular-tlf-ot1", "ntxmi1", "ntxmi17", "ntxmi15"])
        XCTAssertEqual(runs.map(\.texSlot), [49, 120, 121, 122])
        XCTAssertEqual(runs.map(\.sizeSP), [655360, 655360, 458752, 327680])
    }

    func testTS1AcquiresItsOwnSizeAndSeriesAndRestoresTheSurroundingFace() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{ntxtlf}{}
        \DeclareFontShape{OT1}{ntxtlf}{m}{n}{<->s*[.9]ntx-Regular-tlf-ot1}{}
        \DeclareFontShape{OT1}{ntxtlf}{b}{n}{<->ntx-Bold-tlf-ot1}{}
        \DeclareFontFamily{TS1}{ntxtlf}{}
        \DeclareFontShape{TS1}{ntxtlf}{m}{n}{<->s*[.8]ts1-qtmr}{}
        \DeclareFontShape{TS1}{ntxtlf}{b}{n}{<->ts1-qtmb}{}
        """#, #"""
        {\usefont{OT1}{ntxtlf}{m}{n}A\textdagger B\textsection C}%
        {\usefont{OT1}{ntxtlf}{b}{n}\textdagger}Z
        """#)
        let runs = doc.pages.flatMap(\.runs)
        let rm = "ntx-Regular-tlf-ot1"
        XCTAssertEqual(runs.map(\.texFont), [rm, "ts1-qtmr", rm, "ts1-qtmr", rm, "ts1-qtmb", "cmr10"])
        XCTAssertEqual(runs.map(\.texSlot), [65, 132, 66, 167, 67, 132, 90])
        XCTAssertEqual(runs.map(\.sizeSP), [589820, 524290, 589820, 524290, 589820, 655360, 655360])
        XCTAssertNoThrow(try doc.classicDVI())
        XCTAssertThrowsError(try compile("", #"\font\demo=ntx-Regular-tlf-ot1\demo\textdagger"#))
    }

    func testNoImplicitFamilyOrEncodingAliases() {
        for (family, font) in [("ntxtlf", "cmr10"), ("ntxtlf", "rm-qhvr"), ("qhv", "ntx-Regular-tlf-ot1"),
                                ("cmr", "ntx-Regular-tlf-ot1"), ("ntxmi", "ntxmi1"), ("ntxtlf", "ts1-qtmr")] {
            XCTAssertThrowsError(try compile(
                #"\DeclareFontFamily{OT1}{"# + family + #"}{}\DeclareFontShape{OT1}{"# + family + #"}{m}{n}{<->"# + font + "}{}",
                #"\usefont{OT1}{"# + family + "}{m}{n}X"), family + "/" + font)
        }
    }
}
