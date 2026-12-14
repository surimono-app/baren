import XCTest
@testable import BarenCore

final class LegacyClassSizeTests: XCTestCase {
    private func compile(_ body: String, profile: BarenEngineProfile = .dvi) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}\makeatletter\begin{document}"# +
                body + #"\end{document}"#
        ], fontProfile: .computerModern, engineProfile: profile)
    }

    func testClassSizeSwitchUsesNFSSAndRestoresTheSurroundingFont() throws {
        for profile: BarenEngineProfile in [.standard, .dvi, .pdfTeX] {
            let doc = try compile(#"""
            \def\small{\@setsize\small{10pt}\ixpt\@ixpt}%
            \def\large{\@setsize\large{14pt}\xiipt\@xiipt}%
            A{\small B{\large C}D}E
            """#, profile: profile)
            let glyphs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(glyphs.map(\.text).joined(), "ABCDE")
            XCTAssertEqual(glyphs.map(\.sizeSP), [10, 9, 12, 9, 10].map { Int64($0 * 65_536) })
        }
    }

    func testThirdArgumentStaysUnexpandedAndTheSelectorIsLookedUpAtUse() throws {
        let doc = try compile(#"""
        \def\sizeprobe{\@setsize\sizeprobe{13.5pt}{\undefinedA\undefinedB}{9}}%
        \def\@setfontsize#1#2#3{\ifx#1\sizeprobe A\fi\ifnum#2=9 B\fi\ifdim#3=13.5pt C\fi}%
        \sizeprobe
        """#)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "ABC")
    }

    func testPackedColumnRetainsTheSizeAndBaseline() throws {
        let doc = try compile(#"""
        \def\small{\@setsize\small{12.5pt}\ixpt\@ixpt}%
        \vbox{\small\hbox{A}\hbox{B}}
        """#)
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.text).joined(), "AB")
        XCTAssertEqual(runs.map(\.sizeSP), [589824, 589824])
        XCTAssertEqual(try XCTUnwrap(runs.last).ySP - XCTUnwrap(runs.first).ySP, 819200)
    }

    func testUnsupportedSelectorAndMalformedSizeFail() throws {
        XCTAssertThrowsError(try compile(#"\def\@setfontsize#1#2#3{\badSelector}\@setsize\a{12pt}\xpt{10}A"#))
        XCTAssertThrowsError(try compile(#"\@setsize\a{12pt}\xpt{\badSize}A"#))
    }
}
