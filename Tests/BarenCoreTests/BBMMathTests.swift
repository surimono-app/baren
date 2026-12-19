import Foundation
import XCTest
@testable import BarenCore

final class BBMMathTests: XCTestCase {
    private func compile(_ body: String, series: String = "m", shape: String = "n") throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# +
            #"\DeclareMathAlphabet{\markset}{U}{bbm}{\#(series)}{\#(shape)}"# +
            #"\begin{document}"# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testUprightAlphabetUsesDistinctOpticalDesignsAndLogicalSlots() throws {
        let doc = try compile(#"$\markset{1}_{\markset{R}_{\markset{a}}}$"#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["bbm10", "bbm7", "bbm5"])
        XCTAssertEqual(runs.map(\.texSlot), [49, 82, 97])
        XCTAssertEqual(runs.map(\.text), ["1", "R", "a"])
        let dvi = try doc.classicDVI()
        let html = try Baren.html(doc)
        for size in [5, 7, 10] {
            XCTAssertNotNil(dvi.range(of: Data("bbm\(size)".utf8)))
            XCTAssertTrue(html.contains("BarenBBM\(size)"))
        }
        XCTAssertTrue(html.contains("Gilles F. Robert"))
        XCTAssertFalse(try Baren.html(compile("A")).contains("BarenBBM"))
    }

    func testSmallerOpticalDesignsAreSelectedForScripts() throws {
        for (size, names) in [(9, ["bbm9", "bbm6", "bbm5"]), (12, ["bbm12", "bbm8", "bbm6"])] {
            let doc = try compile(#"\fontsize{\#(size)}{14}\selectfont$\markset{A}_{\markset{B}_{\markset{C}}}$"#)
            XCTAssertEqual(doc.pages.flatMap(\.runs).compactMap(\.texFont), names)
        }
    }

    func testInstalledPackageUsesMediumAndRejectsItsUnverifiedAlternatives() throws {
        let base = try ReferenceTeX.current.distribution().appendingPathComponent("tex/latex/bbm")
        var files: [String: String] = [:]
        for name in ["bbm.sty", "ubbm.fd"] {
            let url = base.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw XCTSkip("The reference tree lacks \(name)")
            }
            files[name] = try String(contentsOf: url, encoding: .utf8)
        }
        func document(_ body: String) throws -> PageDocument {
            files["main.tex"] = #"\documentclass{baren}\usepackage{bbm}\pagestyle{empty}\begin{document}"# +
                body + #"\end{document}"#
            return try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        }
        XCTAssertEqual(try document(#"$\mathbbm{R}$"#).pages.first?.runs.first?.texFont, "bbm10")
        XCTAssertThrowsError(try document(#"{\boldmath $\mathbbm{R}$}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("U/bbm/bx/n"))
        }
        XCTAssertThrowsError(try document(#"$\mathbbmss{R}$"#))
        XCTAssertThrowsError(try document(#"$\mathbbmtt{R}$"#))
    }

    func testDesignSubstitutionKeepsRequestedSize() throws {
        for (size, name, sp) in [("10.95", "bbm10", 717619), ("14.4", "bbm12", 943718),
                                 ("17.28", "bbm17", 1132462), ("20.74", "bbm17", 1359217),
                                 ("24.88", "bbm17", 1630536)] {
            let doc = try compile(#"\fontsize{\#(size)}{30}\selectfont$\markset{B}$"#)
            let run = try XCTUnwrap(doc.pages.first?.runs.first)
            XCTAssertEqual(run.texFont, name)
            XCTAssertEqual(run.sizeSP, Int64(sp))
        }
    }

    func testMetricCoverageMatchesTheBBMCharacterSet() throws {
        let slots = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz12()[]".utf8)
        for size in [5, 6, 7, 8, 9, 10, 12, 17] {
            let name = "bbm\(size)"
            let metrics = try XCTUnwrap(MathFont.catalog.get()[name])
            let present = (UInt8.min...UInt8.max).filter { metrics.width(of: $0, at: 655360) != nil }
            XCTAssertEqual(Set(present), slots)
        }
    }

    func testMissingDigitsUnverifiedShapesAndSizesFailClosed() {
        for digit in "03456789" {
            XCTAssertThrowsError(try compile(#"$\markset{\#(digit)}$"#)) { error in
                XCTAssertTrue(String(describing: error).contains("Missing glyph in bbm10"))
            }
        }
        XCTAssertThrowsError(try compile(#"$\markset{A}$"#, series: "bx"))
        XCTAssertThrowsError(try compile(#"$\markset{A}$"#, shape: "sl"))
        XCTAssertThrowsError(try compile(#"\fontsize{13}{15}\selectfont$\markset{A}$"#))
    }
}
