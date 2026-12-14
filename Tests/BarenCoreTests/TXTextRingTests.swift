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

    func testDVIEmitsTheMeasuredFontDefinitionAndCircleSlot() throws {
        let doc = try compile(#"\noindent\font\test=txsy at 16pt\test\char13"#)
        let dvi = try doc.classicDVI()
        let definition: [UInt8] = [
            243, 0, 0x02, 0x0B, 0x20, 0xAB, 0, 16, 0, 0, 0, 10, 0, 0, 0, 4
        ]
        let entry = try XCTUnwrap(dvi.range(of: Data(definition + Array("txsy".utf8) + [235, 0])))
        let bytes = Array(dvi[entry.upperBound...].prefix(11))
        XCTAssertEqual(bytes.count, 11)
        guard bytes.count == 11 else { return }
        XCTAssertEqual([bytes[0], bytes[5], bytes[10]], [146, 160, 13])
    }

    func testUnavailableMetricsAndMathSymbolSetsStop() throws {
        XCTAssertThrowsError(try compile(#"\font\test=txsy\typeout{\number\fontcharwd\test0}A"#))
        XCTAssertThrowsError(try compile(#"\font\test=txsy\test\accent0\char13"#))
        XCTAssertThrowsError(try compile(#"$\circ$"#, shape: declarations +
            #"\DeclareSymbolFont{symbols}{OMS}{txsy}{m}{n}"#))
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

    func testCircularAccentUsesTheLabelBaselineAndTheRingDepth() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{\textcircled{#1}}%
          \typeout{TC-BOX=\number\wd0,\number\ht0,\number\dp0}%
          \noindent{\usefont{OT1}{cmr}{m}{n}A\box0B}\par}
        \usefont{OMS}{txsy}{m}{n}
        \probe{\usefont{OT1}{cmr}{m}{n}ABCDEFG}
        \probe{\usefont{OT1}{cmr}{m}{n}g}
        \probe{}
        """#)
        XCTAssertEqual(doc.messages, ["TC-BOX=3299562,468061,101580", "TC-BOX=564920,302401,101580",
                                      "TC-BOX=564920,20233,101580"])
        let runs = doc.pages.flatMap(\.runs)
        let circles = runs.filter { $0.texFont == "txsy" }
        XCTAssertEqual(circles.count, 3)
        let label = try XCTUnwrap(runs.first { $0.text == "g" })
        let ring = try XCTUnwrap(circles.dropFirst().first)
        XCTAssertEqual(label.xSP - ring.xSP, 118620)
        XCTAssertEqual(ring.ySP - label.ySP, 20233)
        XCTAssertEqual(circles.first?.xSP, runs.dropFirst().first?.xSP)
    }

    func testCircledTextUsesTheActiveAlignmentAndPreservesRegisters() throws {
        let doc = try compile(#"""
        \setbox0=\hbox{Q}\setbox2=\hbox{R}
        \usefont{OMS}{txsy}{m}{n}
        \textcircled{\copy0\copy2}\box0\box2
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "QR◯QR")
        let changed = try compile(#"""
        \usefont{OMS}{txsy}{m}{n}
        {\def\ooalign#1{\usefont{OT1}{cmr}{m}{n}R}\textcircled{}}
        {\let\raise\lower\textcircled{\usefont{OT1}{cmr}{m}{n}g}}
        """#)
        let runs = changed.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "Rg◯")
        guard runs.count == 3 else { return }
        XCTAssertEqual(runs[1].ySP - runs[2].ySP, 20233)
        XCTAssertThrowsError(try compile(#"\textcircled{A}"#))
        XCTAssertThrowsError(try compile(#"\usefont{OMS}{txsy}{m}{n}\textcircled{\global\everyhbox{X}}"#))
    }

    func testCircledTextUsesLiveAlignmentGlueAndRunsChangesInRowOrder() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \#(declarations)
        \begin{document}
        \def\probe#1{\setbox0=\hbox{\textcircled{#1}}%
          \typeout{TC=\number\wd0,\number\ht0,\number\dp0}%
          \noindent{\usefont{OT1}{cmr}{m}{n}A\box0B}\par}
        \usefont{OMS}{txsy}{m}{n}
        \probe{\typeout{IN=\number\baselineskip,\number\lineskip,\number\lineskiplimit,\number\tabskip}%
          \usefont{OT1}{cmr}{m}{n}\vbox{\hbox{a}\hbox{b}}}
        \probe{\usefont{OT1}{cmr}{m}{n}i}
        \probe{\kern1sp}
        \probe{\usefont{OT1}{cmr}{m}{n}g\aftergroup\hfill}
        \probe{\usefont{OT1}{cmr}{m}{n}g\global\baselineskip=12pt}
        \let\oldhfil\hfil
        \probe{\usefont{OT1}{cmr}{m}{n}\global\let\hfil\relax g}
        \global\let\hfil\oldhfil
        \probe{\global\everycr{\noalign{\kern1pt}}}
        \global\everycr{}
        \end{document}
        """#
        for engine in [BarenEngineProfile.standard, .dvi, .pTeX, .upTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern, engineProfile: engine)
            XCTAssertEqual(doc.messages, ["IN=0,72253,-1073741823,0",
                "TC=564920,302401,101580", "TC=564920,457921,101580", "TC=564920,20233,101580",
                "TC=564920,302401,101580", "TC=564920,302401,888012", "TC=564920,302401,101580",
                "TC=564920,20233,232652"], engine.rawValue)
            let runs = doc.pages.flatMap(\.runs)
            let rings = runs.filter { $0.texFont == "txsy" }
            let labels = runs.filter { $0.text == "g" }
            XCTAssertEqual(rings.count, 7)
            XCTAssertEqual(labels.count, 3)
            guard rings.count == 7, labels.count == 3 else { continue }
            XCTAssertEqual(runs.first { $0.text == "a" }?.ySP, runs.first { $0.text == "b" }?.ySP)
            XCTAssertEqual(try XCTUnwrap(runs.first { $0.text == "i" }).xSP - rings[1].xSP, 191438)
            XCTAssertEqual(zip(labels, rings.dropFirst(3)).map { $0.xSP - $1.xSP }, [0, 118620, 237239])
            XCTAssertEqual(rings[4].ySP - labels[1].ySP, 786432 + 20233)
            XCTAssertEqual(rings[6].ySP - (try XCTUnwrap(runs.last)).ySP, 65536)
        }
    }

    func testMathTextWarningRetainsTheActualCircleAndRaisedLabel() throws {
        let doc = try compile(#"""
        \usefont{OMS}{txsy}{m}{n}
        $\textcircled{}$ $\textcircled{\usefont{OT1}{cmr}{m}{n}g}$
        """#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "◯g◯")
        let label = try XCTUnwrap(runs.first { $0.text == "g" })
        let ring = try XCTUnwrap(runs.last)
        XCTAssertEqual(label.xSP - ring.xSP, 118620)
        XCTAssertEqual(ring.ySP - label.ySP, 20233)
        XCTAssertEqual(doc.messages.filter { $0.contains("invalid in math mode") }.count, 2)
        let horizontal = Int32(ring.xSP - label.xSP - label.advanceSP)
        let right = withUnsafeBytes(of: horizontal.bigEndian) { Array($0) }
        let dvi = try doc.classicDVI()
        XCTAssertNotNil(dvi.range(of: Data([146] + right + [160, 0, 0, 79, 9, 13])))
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
