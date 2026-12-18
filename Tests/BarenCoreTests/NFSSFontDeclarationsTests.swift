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

    private let baseFaces = #"""
    \DeclareFontFamily{OT1}{cmss}{}
    \DeclareFontFamily{OT1}{custom}{}
    """#
    private let normal = #"\DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}"#
    private let select = #"\noindent\fontsize{11}{13}\usefont{OT1}{cmss}{m}{n}\typeout{USED:\fontname\font}A"#

    func testFreshSelectorRequiresTheCurrentSharedAdjustmentEvenForAnUntrackedFamily() {
        let plain = baseFaces + normal + "{}"
        for update in [
            #"\DeclareFontShape{OT1}{cmss}{bx}{n}{<->cmss10}{\message{effect}}"#,
            #"\DeclareFontShape{OT1}{custom}{m}{n}{<->cmss10}{\message{effect}}"#,
            #"\expandafter\def\csname <->cmss10\endcsname{\message{effect}}"#,
            #"\expandafter\def\csname <->cmss10\endcsname#1{}"#,
            #"\expandafter\let\csname <->cmss10\endcsname\undefined"#
        ] {
            XCTAssertThrowsError(try run(plain + update, body: select), update) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                               "Unsupported NFSS font shape adjustment: OT1/cmss/m/n", update)
            }
        }
    }

    func testClearingASharedAdjustmentAndRestoringALocalDefinitionAreObserved() throws {
        let adjusted = baseFaces + normal + #"{\message{effect}}"#
        let empty = #"\expandafter\def\csname <->cmss10\endcsname{}"#
        for update in [
            #"\DeclareFontShape{OT1}{cmss}{bx}{n}{<->cmss10}{}"#,
            #"\DeclareFontShape{OT1}{custom}{m}{n}{<->cmss10}{}"#,
            empty
        ] {
            let job = try run(adjusted + update, body: select)
            XCTAssertTrue(job.messages.contains("USED:cmss10 at 11.0pt"), update)
        }
        XCTAssertThrowsError(try run(adjusted + "{" + empty + "}", body: select)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                           "Unsupported NFSS font shape adjustment: OT1/cmss/m/n")
        }
        // The macro reverts at the closing brace but the loaded size survives.
        let local = try run(adjusted, body: "{" + empty + select + "}" + select)
        XCTAssertEqual(local.messages.filter { $0 == "USED:cmss10 at 11.0pt" }.count, 2)
        XCTAssertTrue(local.hasFontShapeAdjustment("OT1/cmss/m/n"))
    }

    func testAlreadySelectedSizeDoesNotExecuteTheNewAdjustmentButAFreshSizeDoes() throws {
        let update = #"\DeclareFontShape{OT1}{custom}{m}{n}{<->cmss10}{\message{effect}}"#
        let plain = baseFaces + normal + "{}"
        let warm = try run(plain, body: select + update + select)
        XCTAssertEqual(warm.messages.filter { $0 == "USED:cmss10 at 11.0pt" }.count, 2)
        XCTAssertThrowsError(try run(plain, body: select + update + #"\fontsize{12}{14}\selectfont B"#)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                           "Unsupported NFSS font shape adjustment: OT1/cmss/m/n")
        }
    }

    func testRedeclarationReplacesTheSizeRuleAndItsAdjustmentTogether() throws {
        let first = #"""
        \DeclareFontFamily{OT1}{cmss}{}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{\relax}
        """#
        let descriptor = "OT1/cmss/m/n"
        let adjusted = try run(first)
        XCTAssertEqual(adjusted.fontDeclarations.specification(for: descriptor), "<->cmss10")
        XCTAssertTrue(adjusted.hasFontShapeAdjustment(descriptor))
        XCTAssertEqual(adjusted.fontDeclarations.familySetup["OT1+cmss"]?.count, 0)

        let select = #"\noindent\usefont{OT1}{cmss}{m}{n}\typeout{USED:\fontname\font}X"#
        XCTAssertThrowsError(try run(first, body: select)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                           "Unsupported NFSS font shape adjustment: " + descriptor)
        }

        let plain = try run(first + #"\DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss12}{ }"#, body: select)
        XCTAssertEqual(plain.textShapeSpecification(descriptor), "<->cmss12")
        XCTAssertFalse(plain.hasFontShapeAdjustment(descriptor))
        XCTAssertTrue(plain.messages.contains("USED:cmss12 at 10.0pt"), "\(plain.messages)")

        let fresh = try run("")
        XCTAssertNil(fresh.fontDeclarations.specification(for: descriptor))
        XCTAssertFalse(fresh.hasFontShapeAdjustment(descriptor))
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
        XCTAssertFalse(job.hasFontShapeAdjustment("OT1/custom/m/n"))
    }

    func testKernelDeclarationsRemainDistinctFromThePreloadedFallback() throws {
        let job = try run("")
        XCTAssertTrue(job.fontDeclarations.hasShapes)
        XCTAssertEqual(job.fontDeclarations.specification(for: "OT1/cmtt/bx/n"), "<->ssub*cmtt/m/n")
        XCTAssertEqual(job.textShapeSpecification("OT1/cmss/m/it"), "<->ssub*cmss/m/sl")
        XCTAssertNil(job.fontDeclarations.specification(for: "OT1/cmss/m/it"))
        XCTAssertFalse(job.hasFontShapeAdjustment("OT1/cmss/m/it"))
    }
}
