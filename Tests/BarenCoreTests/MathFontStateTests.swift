import XCTest
@testable import BarenCore

final class MathFontStateTests: XCTestCase {
    func testInheritanceCopiesInstalledAndRequestedVersionsButNotUndoPoints() {
        let parent = EngineJob(project: .memory([:]))
        var version = NFSSMathVersion()
        version.put(.alphabet("test"), face: "OT1/cmtt/m/n")
        parent.mathFonts.installed = .init(name: "custom", program: version)
        parent.mathFonts.defaults = version
        parent.mathFonts.versionNames.append("custom")
        parent.mathFonts.alphabets.faces["test"] = ["custom": "OT1/cmtt/m/n"]
        parent.mathFonts.alphabets.families["shared"] = 1
        // Even a stale allocation cannot shadow a fixed symbol family.
        parent.mathFonts.allocations = ["custom": ["test": 5, "shared": 7], "normal": ["test": 6]]
        parent.temporaryAlphabetStarts["custom"] = 5
        parent.mathFonts.lastSizes = .init(text: 655_360, script: 458_752, scriptscript: 327_680)
        parent.mathFonts.lastSettings = (655_360, MathParameters())
        parent.state.mathVersion = "normal"

        let child = EngineJob(project: .memory([:]))
        child.inheritTeXState(from: parent)
        XCTAssertEqual(child.state.mathVersion, "normal")
        XCTAssertEqual(child.mathFonts.installed.name, "custom")
        XCTAssertEqual(child.mathFonts.installed.program?.entries.first?.face, "OT1/cmtt/m/n")
        XCTAssertEqual(child.mathFonts.family(for: "test"), 5)
        XCTAssertEqual(child.mathFonts.allocations["custom"]?["shared"], 7)
        XCTAssertEqual(child.mathFonts.family(for: "shared"), 1)
        XCTAssertEqual(child.mathFonts.versionNames, ["normal", "bold", "custom"])
        XCTAssertEqual(child.mathFonts.lastSettings?.size, 655_360)
        XCTAssertEqual(child.mathFonts.lastSizes, parent.mathFonts.lastSizes)
        XCTAssertTrue(child.temporaryAlphabetStarts.isEmpty)

        child.mathFonts.allocations["custom"]?["test"] = 7
        child.mathFonts.alphabets.faces["test"]?["custom"] = "OT1/cmr/m/n"
        child.mathFonts.defaults?.put(.alphabet("test"), face: "OT1/cmr/m/n")
        XCTAssertEqual(parent.mathFonts.family(for: "test"), 5)
        XCTAssertEqual(parent.mathFonts.alphabets.faces["test"]?["custom"], "OT1/cmtt/m/n")
        XCTAssertEqual(parent.mathFonts.defaults?.entries.first?.face, "OT1/cmtt/m/n")
    }

    func testMissingVersionResetLeavesInstalledProgramPairedWithItsName() throws {
        let job = EngineJob(project: .memory([:]))
        var program = NFSSMathVersion()
        program.put(.symbol("operators", 0), face: "OT1/cmr/m/n")
        job.mathFonts.defaults = program
        job.mathFonts.installed = .init(name: "normal", program: program)
        job.state.mathVersion = "missing"
        XCTAssertThrowsError(try job.activateMathVersion()) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Missing math version reset: missing")
        }
        XCTAssertEqual(job.state.mathVersion, "missing")
        XCTAssertEqual(job.mathFonts.installed.name, "normal")
        XCTAssertEqual(try job.versionFaces(), [0: "OT1/cmr/m/n"])
    }
}
