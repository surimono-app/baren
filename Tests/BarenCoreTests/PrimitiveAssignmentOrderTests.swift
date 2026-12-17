import XCTest
@testable import BarenCore

final class PrimitiveAssignmentOrderTests: XCTestCase {
    private func trace(_ body: String, profile: BarenEngineProfile = .dvi) throws -> [String] {
        let source = #"""
        \documentclass{probe}\makeatletter
        \count170=1\relax\def\Observe{\typeout{PFX:HOOK:\the\count170}}
        \begin{document}\#(body)\noindent X\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                    fontProfile: .computerModern, engineProfile: profile)
        return doc.messages.filter { $0.hasPrefix("PFX:") }
    }

    func testAfterAssignmentObservesTheFirstAssignmentOnly() throws {
        for (command, profile) in [
            (#"\chardef\letter=65 "#, BarenEngineProfile.dvi),
            (#"\setbox2=\hbox{}"#, .pdfTeX),
            (#"\prevdepth=2pt "#, .dvi),
            (#"\global\prevdepth=2pt "#, .pdfTeX),
            (#"\global\prevdepth=2pt "#, .upTeX),
            (#"\kchardef\letter="C6FC "#, .pTeX),
            (#"\global\kchardef\letter="C6FC "#, .pTeX)
        ] {
            let body = #"\afterassignment\Observe"# + command + #"\count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
            XCTAssertEqual(try trace(body, profile: profile), ["PFX:HOOK:1", "PFX:NEXT:2"], command)
        }
    }

    func testPendingTokenAndPrefixDoNotEscapeAnInternalVerticalAssignment() throws {
        for command in [#"\global\pd=3pt "#, #"\global\kdef\marker="C6FC "#] {
            let setup = #"\let\pd\prevdepth\let\kdef\kchardef"#
            let body = #"{\afterassignment\Observe"# + command + #"\count170=9 }\typeout{PFX:END:\the\count170}"#
            for context in [body, #"\setbox2=\vbox{"# + body + "}",
                            #"\setbox2=\vbox{\halign{#\cr A\cr\noalign{"# + body + #"}B\cr}}"#] {
                XCTAssertEqual(try trace(setup + context, profile: .pTeX), ["PFX:HOOK:1", "PFX:END:1"], context)
            }
        }
    }

    func testAssignmentRecognitionDoesNotEnableOtherProfilesOrModes() {
        for profile in [BarenEngineProfile.dvi, .pdfTeX, .upTeX] {
            XCTAssertThrowsError(try trace(#"\global\kchardef\letter=65 "#, profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Invalid assignment after global prefix"))
            }
        }
        for body in [#"\noindent A\global\prevdepth=1pt \par"#, #"\noindent $x\prevdepth=1pt$ \par"#] {
            XCTAssertThrowsError(try trace(body)) {
                XCTAssertTrue(String(describing: $0).contains("Previous depth is defined only in vertical mode"))
            }
        }
    }

    func testResolvedCommandsUseTheCorrectCompletionPoint() throws {
        let ordinary = [
            #"\global\long\protected\def\BoxName#1{#1}"#,
            #"\global\let\BoxName\relax"#,
            #"\global\wd2=4pt "#,
            #"\global\parindent=3pt "#,
            #"\global\lineskip=2pt "#,
            #"\global\thinmuskip=1mu "#,
            #"\global\widowpenalty=30 "#,
            #"\global\font\TitleFont=cmr10 "#,
            #"\global\everyhbox={}"#,
            #"\setlength{\parindent}{3pt}"#,
            #"\addtolength{\parindent}{1pt}"#,
            #"\makeatother"#
        ]
        for command in ordinary {
            let body = #"\afterassignment\Observe"# + command + #"\count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
            XCTAssertEqual(try trace(body), ["PFX:HOOK:1", "PFX:NEXT:2"], command)
        }
    }

    func testSpecializedScannersKeepTheirAssignmentBoundaries() throws {
        let assign = #"\afterassignment\Observe\global\tabskip=0pt \count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
        for body in [#"\noindent $x"# + assign + #"y$\par"#,
                     #"\setbox2=\vbox{"# + assign + "}",
                     #"\setbox2=\vbox{\halign{#\cr A\cr\noalign{"# + assign + #"}B\cr}}"#] {
            XCTAssertEqual(try trace(body), ["PFX:HOOK:1", "PFX:NEXT:2"], body)
        }
        XCTAssertThrowsError(try trace(#"\long\global\count170=4 "#)) {
            XCTAssertTrue(String(describing: $0).contains("Expected a macro definition"))
        }
        XCTAssertThrowsError(try trace(#"\global\typeout{PFX:BAD}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Invalid assignment after global prefix"))
        }
    }

    func testLoweredAndPhysicalAssignmentsExposeTheNewValueToTheirHook() throws {
        let length = #"""
        \def\watch{\typeout{PFX:SP:\number\parindent}}
        \afterassignment\watch\setlength{\parindent}{3pt}
        \afterassignment\watch\addtolength{\parindent}{1pt}
        \setbox2=\hbox{X}\def\checkwd{\typeout{PFX:WD:\number\wd2}}
        \afterassignment\checkwd\wd2=5pt \count170=2\relax
        """#
        XCTAssertEqual(try trace(length), ["PFX:SP:196608", "PFX:SP:262144", "PFX:WD:327680"])

        for command in [#"\font\TitleFont=cmr10 "#, #"\jfont\TitleFont=min10 "#] {
            let body = #"\def\watch{\ifdefined\TitleFont\typeout{PFX:NEW:\the\count170}\fi}"#
                + #"\afterassignment\watch"# + command + #"\count170=2\relax"#
            XCTAssertEqual(try trace(body, profile: .pTeX), ["PFX:NEW:1"], command)
        }
    }

    func testMathAssignmentsKeepGlueParametersWithDimensionEntries() throws {
        for name in ["baselineskip", "lineskip", "parskip", "topskip"] {
            let body = #"\noindent $x\afterassignment\Observe\"# + name
                + #"=2pt \count170=2\relax\typeout{PFX:NEXT:\the\count170}y$\par"#
            XCTAssertEqual(try trace(body), ["PFX:HOOK:1", "PFX:NEXT:2"], name)
        }
    }

    func testRestrictedScannersDoNotGainUnrelatedCommands() throws {
        XCTAssertThrowsError(try trace(#"\noindent $x\rightskip=2pt y$\par"#))
        let define = #"\newcommand{\BoxName}{A}"#
        XCTAssertEqual(try trace(#"\setbox2=\vbox{"# + define + #"\typeout{PFX:\BoxName}}"#), ["PFX:A"])
        XCTAssertThrowsError(try trace(#"\setbox2=\vbox{\halign{#\cr A\cr\noalign{"# + define + #"}B\cr}}"#))
        XCTAssertThrowsError(try trace(#"\global\pdfpageresources{}"#))
        XCTAssertThrowsError(try trace(#"\global\lpcode\font65=1 "#, profile: .pTeX))
    }

    func testHookCanInstallTheNextHook() throws {
        let body = #"""
        \def\first{\typeout{PFX:ONE:\the\count170}\afterassignment\Observe}
        \afterassignment\first\prevdepth=2pt \count170=6\relax
        \count170=2\relax\typeout{PFX:NEXT:\the\count170}
        """#
        XCTAssertEqual(try trace(body), ["PFX:ONE:1", "PFX:HOOK:6", "PFX:NEXT:2"])
    }

    func testBoxAssignmentTokenPrecedesTheBoxBody() throws {
        for command in [#"\hbox"#, #"\vbox"#, #"\vtop"#] {
            let body = #"\def\Take#1{\typeout{PFX:FIRST:#1}}\afterassignment\Take\setbox2="# + command
                + #"{A}\count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
            XCTAssertEqual(try trace(body), ["PFX:FIRST:A", "PFX:NEXT:2"], command)
        }
    }

    func testBoxAssignmentPrecedesEveryBoxAndLeavesNewTokensPending() throws {
        for command in [#"\hbox"#, #"\vbox"#, #"\vtop"#] {
            let everyBox = command == #"\hbox"# ? #"\everyhbox"# : #"\everyvbox"#
            let first = #"\def\Take#1{\typeout{PFX:FIRST:#1}}{"# + everyBox
                + #"{B}\afterassignment\Take\setbox2="# + command + "{A}}"
            XCTAssertEqual(try trace(first), ["PFX:FIRST:B"], command)

            let nested = #"\afterassignment\Observe\setbox2="# + command
                + #"{\count170=3\relax\afterassignment\Observe}\count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
            XCTAssertEqual(try trace(nested), ["PFX:HOOK:1", "PFX:HOOK:2", "PFX:NEXT:2"], command)
        }
    }
}
