import Foundation
import XCTest
@testable import BarenCore

final class KernelNewCommandTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/kernel-new-command")
    }
    private func compile(_ name: String, profile: BarenEngineProfile) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                 fontProfile: .computerModern, engineProfile: profile)
    }
    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let row = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(row.exit, 0)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let document = try compile(name, profile: profile)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("COMMAND:") }, row.trace, name)
            XCTAssertEqual(document.pages.count, 1, name)
        }
    }
    func testZeroAndPositionalArguments() throws { try compare("zero-and-positional.tex") }
    func testOptionalDefaultEmptyAndGroupedArguments() throws { try compare("optional-default.tex") }
    func testPackageSuppliedGlobalPrefixAndOrdinaryLocalScope() throws { try compare("global-and-local.tex") }
    func testOptionalDefinitionsUseTheCurrentHelper() throws { try compare("current-optional-helper.tex") }
    func testSavedDispatcherUsesTheCurrentTestopt() throws { try compare("saved-dispatcher.tex") }
    func testCallerCanRequestLongArguments() throws { try compare("long-arguments.tex") }
    func testGlobaldefsOverridesTheCallerPrefix() throws { try compare("globaldefs.tex") }
    func testEjectEndsTheParagraphAndForcesANewPage() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
            \documentclass{baren}\pagestyle{empty}\begin{document}
            A\eject B\end{document}
            """#], fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        }
    }
    func testSavedEjectBodyUsesCurrentParagraphAndBreakHelpers() throws {
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\begin{document}
        {\let\saved\eject
         \def\eject{\typeout{EJECT:wrong}}
         \def\par{\typeout{EJECT:par}}
         \def\break{\typeout{EJECT:break}}
         \saved}
        X\end{document}
        """#], fontProfile: .computerModern)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("EJECT:") }, ["EJECT:par", "EJECT:break"])
    }
    func testInvalidDefinitionsAndShortParagraphsRemainErrors() throws {
        for (name, reason) in [
            ("negative/duplicate.tex", "LaTeX error: Command \\probe already defined."),
            ("negative/illegal-name.tex", "LaTeX error: Command \\endprobe already defined."),
            ("negative/short-paragraph.tex", "Paragraph ended before a non-long macro argument was complete")
        ] {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try compile(name, profile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(reason), "\(name): \($0)")
                }
            }
        }
    }
}
