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

    func testT1ScalingCompanionsAndReturnToOT1() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{ntxtlf}{}
        \DeclareFontShape{OT1}{ntxtlf}{m}{n}{<->ntx-Regular-tlf-ot1}{}
        \DeclareFontFamily{T1}{ntxtlf}{}
        \DeclareFontShape{T1}{ntxtlf}{m}{n}{<->s*[.875]ntx-Regular-tlf-t1}{}
        \DeclareFontShape{T1}{ntxtlf}{b}{it}{<->ntx-BoldItalic-tlf-t1}{}
        \DeclareFontFamily{TS1}{ntxtlf}{}
        \DeclareFontShape{TS1}{ntxtlf}{m}{n}{<->s*[.8]ts1-qtmr}{}
        \DeclareFontShape{TS1}{ntxtlf}{b}{it}{<->ts1-qtmbi}{}
        """#, #"""
        {\usefont{T1}{ntxtlf}{m}{n}fi\textdagger{\usefont{T1}{ntxtlf}{b}{it}B\textsection\textdagger}%
        {\usefont{OT1}{ntxtlf}{m}{n}fi\textdagger}\textdagger\char196}fi
        """#)
        let runs = doc.pages.flatMap(\.runs)
        let rm = "ntx-Regular-tlf-t1"
        // T1 has its own section sign. The dagger still selects TS1.
        let bi = "ntx-BoldItalic-tlf-t1"
        XCTAssertEqual(runs.map(\.texFont), [rm, "ts1-qtmr", bi, bi, "ts1-qtmbi", "ntx-Regular-tlf-ot1",
                                            "ts1-qtmr", "ts1-qtmr", rm, "cmr10"])
        XCTAssertEqual(runs.map(\.texSlot), [28, 132, 66, 159, 132, 12, 132, 132, 196, 12])
        XCTAssertEqual(runs.map(\.text), ["fi", "†", "B", "§", "†", "fi", "†", "†", "Ä", "fi"])
        XCTAssertEqual(runs.map(\.sizeSP), [573440, 524290, 655360, 655360, 655360, 655360,
                                           524290, 524290, 573440, 655360])
        XCTAssertNoThrow(try doc.classicDVI())
        XCTAssertThrowsError(try compile("", #"\font\demo=ntx-Regular-tlf-t1\demo\textdagger"#))
    }

    func testT1OperatorsKeepLogicalText() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{T1}{ntxtlf}{}
        \DeclareFontShape{T1}{ntxtlf}{m}{n}{<->ntx-Regular-tlf-t1}{}
        \DeclareSymbolFont{operators}{T1}{ntxtlf}{m}{n}
        """#, #"$1^{2_3}$"#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), Array(repeating: "ntx-Regular-tlf-t1", count: 3))
        XCTAssertEqual(runs.map(\.texSlot), [49, 50, 51])
        XCTAssertEqual(runs.map(\.text), ["1", "2", "3"])
    }

    func testT1RefusesMismatchedFamiliesAndEncodings() {
        for (family, name) in [("ntxtlf", "ntx-Regular-tlf-ot1"), ("minntx", "ntx-Regular-tlf-t1"),
                               ("ntxtlf", "ts1-qtmr"), ("cmr", "ntx-Regular-tlf-t1")] {
            XCTAssertThrowsError(try compile(
                #"\DeclareFontFamily{T1}{"# + family + #"}{}\DeclareFontShape{T1}{"# + family + #"}{m}{n}{<->"# + name + "}{}",
                #"\usefont{T1}{"# + family + "}{m}{n}A"), family + "/" + name)
        }
    }

    func testNoImplicitFamilyOrEncodingAliases() {
        for (family, font) in [("ntxtlf", "ntx-Regular-tlf-t1"), ("ntxtlf", "cmr10"), ("ntxtlf", "rm-qhvr"), ("qhv", "ntx-Regular-tlf-ot1"),
                                ("cmr", "ntx-Regular-tlf-ot1"), ("ntxmi", "ntxmi1"), ("ntxtlf", "ts1-qtmr")] {
            XCTAssertThrowsError(try compile(
                #"\DeclareFontFamily{OT1}{"# + family + #"}{}\DeclareFontShape{OT1}{"# + family + #"}{m}{n}{<->"# + font + "}{}",
                #"\usefont{OT1}{"# + family + "}{m}{n}X"), family + "/" + font)
        }
    }
}
