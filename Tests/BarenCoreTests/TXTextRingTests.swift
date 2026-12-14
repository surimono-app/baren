import Foundation
import XCTest
@testable import BarenCore

final class TXTextRingTests: XCTestCase {
    private let declarations = #"""
    \DeclareFontFamily{OMS}{txsy}{\skewchar\font48 }
    \DeclareFontShape{OMS}{txsy}{m}{n}{<->txsy}{}
    """#

    private func compile(_ body: String, shape: String? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + (shape ?? declarations) +
            #"\begin{document}"# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testPhysicalRingAndNFSSHaveTheSameDimensionsAndDVIIdentity() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{#1}%
          \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0}%
          \box0}
        \chardef\ringchar=13
        A{\font\test=txsy at 16pt\test\probe{\char13}}B%
        {\fontsize{16}{18}\usefont{OMS}{txsy}{m}{n}\probe{\ringchar}}C
        """#)
        XCTAssertEqual(doc.messages, Array(repeating: "txsy at 16.0pt;903873/696778/162529", count: 2))
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["cmr10", "txsy", "cmr10", "txsy", "cmr10"])
        XCTAssertEqual(runs.filter { $0.texSlot == 13 }.map(\.text), ["◯", "◯"])
        let dvi = try doc.classicDVI()
        XCTAssertNotNil(dvi.range(of: Data("txsy".utf8)))
        XCTAssertEqual(BarenFontFace(rawValue: "txsy"), .computerModern("txsy"))
        let html = try Baren.html(doc)
        XCTAssertTrue(html.contains("BarenRing"))
        XCTAssertTrue(html.contains("A414 413"))
        XCTAssertFalse(try Baren.html(compile("A")).contains("BarenRing"))
    }

    func testPhysicalCoverageAndFontParametersAreIndependentOfRendererCoverage() throws {
        let doc = try compile(#"""
        \font\test=txsy at 16pt\test
        \typeout{A=\iffontchar\test0 Y\else N\fi,\iffontchar\font127 Y\else N\fi,\iffontchar\test128 Y\else N\fi}
        \typeout{B=\number\fontdimen1\test,\number\fontdimen5\font,\number\fontdimen6\font}
        \char13
        """#)
        XCTAssertEqual(doc.messages, ["A=Y,Y,N", "B=18153,462422,1048576"])
    }

    func testMissingSlotsAndOtherEncodingsDoNotBecomeCircles() throws {
        for token in [#"\char0"#, #"\char65"#, "A", #"\ae"#, #"\_"#, #"\textbar"#] {
            XCTAssertThrowsError(try compile(#"\usefont{OMS}{txsy}{m}{n}"# + token), token)
        }
        for selector in [#"\usefont{OT1}{txsy}{m}{n}"#, #"\usefont{OMS}{txsy}{bx}{n}"#] {
            XCTAssertThrowsError(try compile(selector + #"\char13"#))
        }
        XCTAssertThrowsError(try compile(#"\usefont{OMS}{txsy}{m}{n}\char13"#,
                                        shape: declarations.replacingOccurrences(of: "<->txsy", with: "<->cmr10")))
    }
}
