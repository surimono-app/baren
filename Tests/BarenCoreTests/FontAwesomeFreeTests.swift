import Foundation
import XCTest
@testable import BarenCore

final class FontAwesomeFreeTests: XCTestCase {
    private let declarations = #"""
    \DeclareFontFamily{U}{fontawesomefree0}{}
    \DeclareFontShape{U}{fontawesomefree0}{regular}{n}{<-> fa5free0regular}{}
    \DeclareFontShape{U}{fontawesomefree0}{solid}{n}{<-> fa5free0solid}{}
    \DeclareFontShape{U}{fontawesomefree0}{m}{n}{<->ssub * fontawesomefree0/regular/n}{}
    """#

    private func compile(_ body: String, shapes: String? = nil,
                         profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let main = #"\documentclass{baren}\pagestyle{empty}"# + (shapes ?? declarations) +
            #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": main],
                                 fontProfile: .computerModern, engineProfile: profile)
    }

    func testPhysicalSlotsAndNFSSUseTheTwoMeasuredCircles() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(#"""
            \def\probe#1{\setbox0=\hbox{#1}%
              \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0}\box0}
            \chardef\dotchar=187
            A{\font\test=fa5free0regular at 16pt\test\probe{\char187}}%
            {\fontsize{16}{18}\usefont{U}{fontawesomefree0}{regular}{n}\probe{\dotchar}}%
            {\fontsize{16}{18}\usefont{U}{fontawesomefree0}{solid}{n}\probe{\char187}}B
            """#, profile: profile)
            let regular = "fa5free0regular at 16.0pt;1048576/900727/114295"
            XCTAssertEqual(doc.messages, [regular, regular, "fa5free0solid at 16.0pt;1048576/901775/114295"])
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), ["cmr10", "fa5free0regular", "fa5free0regular", "fa5free0solid", "cmr10"])
            XCTAssertEqual(runs.filter { $0.texSlot == 187 }.map(\.text), ["○", "○", "●"])
            let copy = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(doc))
            let dvi = try copy.classicDVI()
            for name in ["fa5free0regular", "fa5free0solid"] {
                XCTAssertNotNil(dvi.range(of: Data(name.utf8)))
            }
            let html = try Baren.html(copy)
            XCTAssertTrue(html.contains("BarenFACircleRegular"))
            XCTAssertTrue(html.contains("BarenFACircleSolid"))
            XCTAssertTrue(html.contains("A391 391"))
        }
    }

    func testPhysicalAvailabilityAndDimensionsRemainIndependentOfDrawingSupport() throws {
        let doc = try compile(#"""
        \font\r=fa5free0regular at 16pt\font\s=fa5free0solid at 16pt
        \iffontchar\r187 \typeout{circle}\fi
        \iffontchar\r188 \typeout{bad}\else\typeout{absent}\fi
        \iffontchar\s188 \typeout{available}\fi
        \typeout{\number\fontcharwd\r1,\number\fontcharwd\r188,\number\fontcharwd\s187}
        \setbox0=\hbox{\r\char187}\typeout{\number\wd0}\noindent X
        """#)
        XCTAssertEqual(doc.messages, ["circle", "absent", "available", "917504,0,1048576", "1048576"])
        XCTAssertFalse(try Baren.html(doc).contains("BarenFACircle"))
        for (name, count, height) in [("fa5free0regular", 37, 900727), ("fa5free0solid", 256, 901775)] {
            let metrics = try XCTUnwrap(StockTextFace.catalog.get()[name]?.metrics)
            XCTAssertEqual((0...255).filter { metrics.width(of: UInt8($0), at: 1048576) != nil }.count, count)
            XCTAssertEqual(metrics.height(of: 187, at: 1048576), Int64(height))
            XCTAssertEqual(metrics.depth(of: 187, at: 1048576), 114295)
        }
    }

    func testUnknownSlotInDecodedPageStopsAtBothExporters() throws {
        let original = try compile(#"\noindent\font\icon=fa5free0solid\icon\char187"#)
        let json = String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
        let edited = json.replacingOccurrences(of: #""texSlot":187"#, with: #""texSlot":188"#)
        let doc = try JSONDecoder().decode(PageDocument.self, from: Data(edited.utf8))
        XCTAssertEqual(doc.pages.first?.runs.first?.texSlot, 188)
        XCTAssertThrowsError(try Baren.html(doc)) { error in
            XCTAssertTrue(String(describing: error).contains("Unavailable Font Awesome display slot"))
        }
        XCTAssertThrowsError(try doc.classicDVI()) { error in
            XCTAssertTrue(String(describing: error).contains("Unavailable Font Awesome display slot"))
        }
    }

    func testOtherSlotsAndIncorrectEncodingsStop() throws {
        let cases = [
            (#"\char188"#, "Unavailable Font Awesome text slot: 188"),
            (#"\chardef\bad=188\bad"#, "Unavailable Font Awesome text slot: 188"),
            ("A", "Font Awesome symbols require an explicitly supported slot"),
            (#"\'A"#, "OT1 accents cannot use a Font Awesome font"),
            (#"\textbackslash"#, "Unavailable Font Awesome symbol"),
            (#"\textellipsis"#, "Composite text symbols in this font encoding are unsupported")
        ]
        for (input, expected) in cases {
            XCTAssertThrowsError(try compile(#"\font\icon=fa5free0solid\icon"# + " " + input)) { error in
                XCTAssertTrue(String(describing: error).contains(expected), String(describing: error))
            }
        }
        XCTAssertThrowsError(try compile(#"\usefont{U}{fontawesomefree0}{regular}{n}\char187"#,
            shapes: declarations.replacingOccurrences(of: "fa5free0regular", with: "cmr10"))) { error in
            XCTAssertTrue(String(describing: error).contains("Unavailable Font Awesome text mapping"))
        }
        XCTAssertThrowsError(try compile(#"\usefont{OT1}{fontawesomefree0}{regular}{n}\char187"#,
            shapes: declarations.replacingOccurrences(of: "{U}", with: "{OT1}"))) { error in
            XCTAssertTrue(String(describing: error).contains("requires a supported stock text encoding"))
        }
    }
}
