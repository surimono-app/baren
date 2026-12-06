import Foundation
import XCTest
@testable import BarenCore

final class RetokenizationAndGroupTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
    }

    func testPseudoFilesRetainEmbeddedControlsAndCountOnlyTheirSeparators() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("input-streams/pseudo.tex"), encoding: .utf8)
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        let expected = ["a=1", "eof=2", "empty=1", "empty=2", "eof=3", "eof=1",
                        "codes=88/13/10", "one=1", "two=2", "eof=3", "cr1=1", "cr2=2", "eof=3",
                        "codes=65/10/13", "unsplit=1", "eof=2"]
        XCTAssertEqual(result.messages, expected.map { "BAREN![\($0)]!END" })
    }

    func testReadlineDefinitionIsExecutedWithEachPhysicalFileEnding() throws {
        let source = #"""
        \openin2=data.dat \readline2 to\record \closein2
        \expandafter\scantokens\expandafter{\record}
        \immediate\write16{COLOR=\colour}
        """#
        for ending in ["\n", "\r\n", "\r", ""] {
            let record = #"\def\colour{blue}"# + ending
            let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "data.dat": record])
            XCTAssertEqual(result.messages, ["COLOR=blue"])
        }
    }

    private func compare(_ name: String, profile: BarenEngineProfile) throws {
        let folder = fixtures.appendingPathComponent("quantity-conditionals")
        let source = try String(contentsOf: folder.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let expected = try String(contentsOf: folder.appendingPathComponent(name + ".expected"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let actual = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source],
                                            engineProfile: profile).messages.filter { $0.hasPrefix("BAREN:") }
        XCTAssertEqual(actual, expected, name)
    }

    func testStandardConsumesAByteAndUpTeXUsesTheJapaneseCategory() throws {
        try compare("standard-byte-constants", profile: .standard)
        try compare("uptex-byte-constants", profile: .upTeX)
    }

    func testGroupTypeModeDepthAndRestorationAcrossLists() throws {
        for profile in [BarenEngineProfile.standard, .upTeX] {
            try compare("group-stack", profile: profile)
            try compare("group-lists", profile: profile)
        }
    }
}
