import XCTest
@testable import BarenCore

final class BundledPhysicalFontTests: XCTestCase {
    private func evaluate(_ source: String, profile: BarenFontProfile = .bundled) throws -> [String] {
        try EngineJob(project: ProjectInputs(files: ["main.tex": source]),
                      fontProfile: profile).run("main.tex").messages
    }

    func testDefinitionsSelectTheBundledMetricsAndRestoreTheOuterSize() throws {
        let messages = try evaluate(#"""
        \font\proof=barenroman.tfm at 16pt\relax
        \font\heavy=barenbold scaled 1200\relax
        \font\sl=barenslanted\relax
        \def\check{\dimen0=1em\typeout{F:\fontname\font/\number\dimen0}}
        \check{\proof\check{\heavy\check\sl\check}\check}\check
        """#)
        XCTAssertEqual(messages, [
            "F:barenroman/655360", "F:barenroman at 16.0pt/1048576",
            "F:barenbold at 12.0pt/786432", "F:barenslanted/655360",
            "F:barenroman at 16.0pt/1048576", "F:barenroman/655360"
        ])
    }

    func testPhysicalMetricsCannotBeRequestedByAliasOrFromAnotherProfile() {
        for (profile, name) in [(BarenFontProfile.bundled, "regular"), (.bundled, "cmr10"),
                                (.bundled, "barenmissing"), (.computerModern, "barenroman"),
                                (.computerModern, "bold")] {
            XCTAssertThrowsError(try evaluate("\\font\\bad=\(name)\\relax", profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable physical text font"), "\($0)")
            }
        }
    }
}
