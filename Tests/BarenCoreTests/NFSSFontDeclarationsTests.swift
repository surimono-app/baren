import XCTest
@testable import BarenCore

final class NFSSFontDeclarationsTests: XCTestCase {
    private func run(_ declarations: String, body: String = "X") throws -> EngineJob {
        let input = #"""
        \documentclass{probe}
        \pagestyle{empty}
        \#(declarations)
        \begin{document}\#(body)\end{document}
        """#
        let job = EngineJob(project: .memory([
            "main.tex": .text(input),
            "probe.cls": .text(#"\def\normalsize{\fontsize{10}{12}\selectfont}\normalsize"#)
        ]), fontProfile: .computerModern)
        _ = try job.run("main.tex")
        return job
    }

    func testRedeclarationReplacesTheSizeRuleAndItsAdjustmentTogether() throws {
        let first = #"""
        \DeclareFontFamily{OT1}{cmss}{}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{\relax}
        """#
        let descriptor = "OT1/cmss/m/n"
        let adjusted = try run(first)
        XCTAssertEqual(adjusted.fontDeclarations.specification(for: descriptor), "<->cmss10")
        XCTAssertTrue(adjusted.fontDeclarations.hasAdjustment(descriptor))
        XCTAssertEqual(adjusted.fontDeclarations.familySetup["OT1+cmss"]?.count, 0)

        let select = #"\noindent\usefont{OT1}{cmss}{m}{n}\typeout{USED:\fontname\font}X"#
        XCTAssertThrowsError(try run(first, body: select)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                           "Unsupported NFSS font shape adjustment: " + descriptor)
        }

        let plain = try run(first + #"\DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss12}{ }"#, body: select)
        XCTAssertEqual(plain.textShapeSpecification(descriptor), "<->cmss12")
        XCTAssertFalse(plain.fontDeclarations.hasAdjustment(descriptor))
        XCTAssertTrue(plain.messages.contains("USED:cmss12 at 10.0pt"), "\(plain.messages)")

        let fresh = try run("")
        XCTAssertNil(fresh.fontDeclarations.specification(for: descriptor))
        XCTAssertFalse(fresh.fontDeclarations.hasAdjustment(descriptor))
    }

    func testUnknownFamilyStillDefinesTeXCommandsWithoutCreatingAPhysicalFace() throws {
        let job = try run(#"""
        \DeclareFontFamily{OT1}{custom}{\relax}
        \DeclareFontShape{OT1}{custom}{m}{n}{<->cmss10}{\relax}
        """#)
        XCTAssertTrue(job.isDefined(.control("OT1+custom")))
        XCTAssertTrue(job.isDefined(.control("OT1/custom/m/n")))
        XCTAssertNil(job.fontDeclarations.familySetup["OT1+custom"])
        XCTAssertNil(job.textShapeSpecification("OT1/custom/m/n"))
        XCTAssertFalse(job.fontDeclarations.hasAdjustment("OT1/custom/m/n"))
    }

    func testKernelDeclarationsRemainDistinctFromThePreloadedFallback() throws {
        let job = try run("")
        XCTAssertTrue(job.fontDeclarations.hasShapes)
        XCTAssertEqual(job.fontDeclarations.specification(for: "OT1/cmtt/bx/n"), "<->ssub*cmtt/m/n")
        XCTAssertEqual(job.textShapeSpecification("OT1/cmss/m/it"), "<->ssub*cmss/m/sl")
        XCTAssertNil(job.fontDeclarations.specification(for: "OT1/cmss/m/it"))
        XCTAssertFalse(job.fontDeclarations.hasAdjustment("OT1/cmss/m/it"))
    }
}
