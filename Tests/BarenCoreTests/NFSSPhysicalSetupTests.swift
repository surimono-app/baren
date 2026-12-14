import XCTest
@testable import BarenCore

final class NFSSPhysicalSetupTests: XCTestCase {
    private func compile(_ source: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + source], fontProfile: .computerModern)
    }

    func testSilentScaleChangesThePhysicalSizeAndKeepsTheNFSSRequest() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{cmss}{}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->s*[.875]cmss10}{}
        \DeclareFontShape{OT1}{cmss}{m}{sl}{<->s*[1]cmssi10}{}
        \DeclareFontShape{OT1}{cmss}{m}{it}{<->ssub*cmss/m/sl}{}
        \makeatletter
        \def\select#1#2{%
          \fontsize{#1}{14}\usefont{OT1}{cmss}{m}{#2}%
          \typeout{F-\f@size/\fontname\font/\number\fontdimen6\font}AB}
        \makeatother
        \begin{document}\noindent
        \select{11}{n} \select{13.5}{n} \select{10}{it} \select{11}{n}
        \end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F-") }, [
            "F-11/cmss10 at 9.625pt/630785", "F-13.5/cmss10 at 11.8125pt/774146",
            "F-10/cmssi10/655361", "F-11/cmss10 at 9.625pt/630785"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.sizeSP), [
            630784, 630784, 774144, 774144, 655360, 655360, 630784, 630784
        ])
    }

    func testDifferentShapesCanUseTheSameTFMWithDifferentScales() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{cmss}{}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->s*[.75]cmss10}{}
        \DeclareFontShape{OT1}{cmss}{m}{sl}{<->*[1.125]cmss10}{}
        \def\pick#1{\usefont{OT1}{cmss}{m}{#1}\typeout{F-\fontname\font}AB}
        \begin{document}
        \noindent\pick{n}\pick{sl}\pick{n}
        \end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F-") },
                       ["F-cmss10 at 7.5pt", "F-cmss10 at 11.25pt", "F-cmss10 at 7.5pt"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.sizeSP),
                       [491520, 491520, 737280, 737280, 491520, 491520])
    }

    func testMalformedScalesCannotSelectTheUnscaledFace() {
        for spec in ["s*[0]cmss10", "s*[.]cmss10", "s*[.1.1]cmss10", "s*[1", "*[1]",
                     "s*[9999999999999999]cmss10", "s*[204.8]cmss10", "s*[-1]cmss10"] {
            XCTAssertThrowsError(try compile(#"""
            \DeclareFontFamily{OT1}{cmss}{}
            \DeclareFontShape{OT1}{cmss}{m}{n}{<->\#(spec)}{}
            \begin{document}\usefont{OT1}{cmss}{m}{n}X\end{document}
            """#), spec)
        }
    }
}
