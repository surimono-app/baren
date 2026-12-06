import XCTest
@testable import BarenCore

final class KeyOptionProcessingTests: XCTestCase {
    private func compile(_ main: String, _ cls: String, package: String? = nil) throws -> PageDocument {
        var files = ["main.tex": main + #"\begin{document}X\end{document}"#, "sample.cls": cls]
        if let package { files["probe.sty"] = package }
        return try Baren.compile(entry: "main.tex", files: files)
    }

    private func markers(_ doc: PageDocument) -> [String] {
        doc.messages.filter { $0.hasPrefix("CHECK:") }
    }

    func testClassOptionsKeepRawValuesAndProcessDuplicateKeysInInputOrder() throws {
        let doc = try compile(#"\def\v{Old}\documentclass[k=\v,{k={A,B}},unknown,z]{sample}"#, #"""
        \def\v{New}
        \DeclareKeys[m]{k.code={\typeout{CHECK:[#1]/[\CurrentOption]}},z.code={\typeout{CHECK:Z}}}
        \ProcessKeyOptions[m]\typeout{CHECK:LAST=[\CurrentOption]}
        \LoadClass{baren}
        """#)
        XCTAssertEqual(markers(doc), ["CHECK:[New]/[k=New]", "CHECK:[A,B]/[k={A,B}]",
                                      "CHECK:Z", "CHECK:LAST=[z]"])
        XCTAssertTrue(doc.messages.contains("Unused global option(s): [unknown]"))
    }

    func testPackageCombinesRecognizedGlobalKeysWithPassedAndLocalOptions() throws {
        let doc = try compile(#"""
        \PassOptionsToPackage{free=Passed}{probe}
        \documentclass[mine=Class,both=Shared,free=Global]{sample}
        \usepackage[free=Local,missed=Z]{probe}
        """#, #"""
        \DeclareKeys{mine.code={},both.code={},both.pass-to-packages}
        \ProcessKeyOptions\LoadClass{baren}
        """#, package: #"""
        \DeclareKeys{mine.code={\typeout{CHECK:M}},both.code={\typeout{CHECK:B=#1}},free.code={\typeout{CHECK:F=#1}}}
        \DeclareUnknownKeyHandler{\typeout{CHECK:U=[#1]/[#2]}}
        \ProcessKeyOptions
        """#)
        XCTAssertEqual(markers(doc), ["CHECK:B=Shared","CHECK:F=Global","CHECK:F=Passed","CHECK:F=Local","CHECK:U=[missed]/[Z]"])
        XCTAssertFalse(doc.messages.contains(where: { $0.hasPrefix("Unused global option") }))
    }

    func testPackageReloadUsesNewOptionsAndDoesNotReexecuteFile() throws {
        let doc = try compile(#"""
        \documentclass{sample}\usepackage[early=One,x=A]{probe}\usepackage[x=B,early=Two]{probe}\usepackage{probe}
        \makeatletter\@ifpackagewith{probe}{x=B}{\typeout{CHECK:STALE}}{\typeout{CHECK:EMPTY}}\makeatother
        """#, #"\LoadClass{baren}"#, package: #"""
        \typeout{CHECK:LOAD}
        \DeclareKeys[m]{early.code={\typeout{CHECK:EARLY=#1}},early.usage=load,x.code={\typeout{CHECK:X=#1}}}
        \ProcessKeyOptions[m]
        """#)
        XCTAssertEqual(markers(doc), ["CHECK:LOAD","CHECK:EARLY=One","CHECK:X=A","CHECK:X=B","CHECK:EMPTY"])
        XCTAssertTrue(doc.messages.contains(where: { $0.contains("ignoring load-time option early") }))
    }

    func testLoadOnlyKeyLocksAtProcessingBoundaryAndCanBeRedefined() throws {
        let main = #"\documentclass{sample}\usepackage[early=A]{probe}"#
        let declaration = #"\DeclareKeys[m]{early.usage=load,early.code={\typeout{CHECK:#1}}}\ProcessKeyOptions[m]"#
        XCTAssertThrowsError(try compile(main, #"\LoadClass{baren}"#, package: declaration + #"\SetKeys[m]{early=B}"#)) {
            XCTAssertTrue(String(describing: $0).contains("early"))
        }
        let doc = try compile(main, #"\LoadClass{baren}"#, package:
            declaration + #"\DeclareKeys[m]{early.code={\typeout{CHECK:New#1}}}\SetKeys[m]{early=B}"#)
        XCTAssertEqual(markers(doc), ["CHECK:A", "CHECK:NewB"])
    }

    func testLocalLookupUsesHandlersDefinedByEarlierOptionAndHonoursExplicitEmptyValues() throws {
        let doc = try compile(#"\documentclass{sample}\usepackage[setup,later,missing=,bare]{probe}"#, #"\LoadClass{baren}"#, package: #"""
        \DeclareKeys{setup.code={\DeclareKeys{later.code={\typeout{CHECK:LATER=[##1]}},later.default:n=Default}}}
        \DeclareUnknownKeyHandler{\typeout{CHECK:UNKNOWN=[#1]/[#2]}}
        \ProcessKeyOptions
        """#)
        XCTAssertEqual(markers(doc), ["CHECK:LATER=[Default]", "CHECK:UNKNOWN=[missing]/[]", "CHECK:UNKNOWN=[bare]/[]"])
    }

    func testUnknownLocalOptionFailsAndUnusedClassOptionCanReachLaterPackage() throws {
        XCTAssertThrowsError(try compile(#"\documentclass{sample}\usepackage[oops]{probe}"#, #"\LoadClass{baren}"#,
                                         package: #"\ProcessKeyOptions"#)) {
            XCTAssertTrue(String(describing: $0).contains("oops"))
        }
        let doc = try compile(#"\documentclass[used=Z]{sample}\usepackage{probe}"#,
                              #"\ProcessKeyOptions\LoadClass{baren}"#,
                              package: #"\DeclareKeys{used.store=\value}\ProcessKeyOptions\typeout{CHECK:\value}"#)
        XCTAssertEqual(markers(doc), ["CHECK:Z"])
        XCTAssertFalse(doc.messages.contains(where: { $0.hasPrefix("Unused global option") }))
    }

    func testNestedKeyAssignmentsRestoreExplThreeContextIncludingChoiceIndex() throws {
        let doc = try compile(#"\documentclass{sample}"#, #"""
        \LoadClass{baren}\ExplSyntaxOn
        \DeclareKeys[outer]{k.code={
          \SetKeys[inner]{shade=b}
          \typeout{CHECK:OUTER=[\l_keys_key_str]/[\l_keys_path_str]/[\l_keys_value_tl]}
        }}
        \DeclareKeys[inner]{shade.choices:nn={a,b}{\typeout{CHECK:INNER=[\l_keys_choice_tl]/[\the\l_keys_choice_int]}}}
        \SetKeys[outer]{k=Outer}
        \typeout{CHECK:END=[\l_keys_key_str]/[\l_keys_value_tl]/[\the\l_keys_choice_int]}
        \ExplSyntaxOff
        """#)
        XCTAssertEqual(markers(doc), ["CHECK:INNER=[b]/[2]", "CHECK:OUTER=[k]/[outer/k]/[Outer]", "CHECK:END=[]/[]/[0]"])
    }

    func testLegacyBooleanPropertiesUseLocalAssignmentsAndProvideSetters() throws {
        let doc = try compile(#"\documentclass[yes,no]{sample}"#, #"""
        \DeclareKeys{yes.if=good,no.ifnot=bad}\ProcessKeyOptions
        \ifgood\ifbad\else\typeout{CHECK:INITIAL}\fi\fi
        {\goodfalse\badtrue\ifgood\else\ifbad\typeout{CHECK:LOCAL}\fi\fi}
        \ifgood\ifbad\else\typeout{CHECK:RESTORED}\fi\fi\LoadClass{baren}
        """#)
        XCTAssertEqual(markers(doc), ["CHECK:INITIAL", "CHECK:LOCAL", "CHECK:RESTORED"])
    }

    func testProtectedOptionValuesAndTokenTrimmingKeepMeaningUntilUse() throws {
        let doc = try compile(#"\protected\def\opaque{\undefined}\documentclass[k=\opaque,k=\relax]{sample}"#, #"""
        \DeclareKeys{k.code={\typeout{CHECK:RAW=[\detokenize{#1}]}}}\ProcessKeyOptions
        \ExplSyntaxOn\def\word{Old}\edef\trimmed{\tl_trim_spaces:n{~\word~}}\def\word{New}
        \typeout{CHECK:TRIM=[\trimmed]}\ExplSyntaxOff\LoadClass{baren}
        """#)
        XCTAssertEqual(markers(doc), [#"CHECK:RAW=[\opaque ]"#, #"CHECK:RAW=[\relax ]"#, "CHECK:TRIM=[New]"])
    }
}

extension KeyOptionProcessingTests {
    func testClassOnlyClaimsAreScopedAndDocumentPreambleCanConsumeGlobals() throws {
        let doc = try compile(#"""
        \documentclass[k=Class]{sample}\usepackage{probe}
        \DeclareKeys[app]{k.code={\typeout{CHECK:CALLER=#1}}}\ProcessKeyOptions[app]
        """#, #"""
        \DeclareKeys{k.code={\typeout{CHECK:CLASS=#1}}}{\ProcessKeyOptions}\LoadClass{baren}
        """#, package: #"\DeclareKeys{k.code={\typeout{CHECK:PACKAGE=#1}}}\ProcessKeyOptions"#)
        XCTAssertEqual(markers(doc), ["CHECK:CLASS=Class", "CHECK:PACKAGE=Class", "CHECK:CALLER=Class"])
    }
}

extension KeyOptionProcessingTests {
    func testNestedLoadOnlyKeyLocksWithItsDeclaringModule() {
        XCTAssertThrowsError(try compile(#"\documentclass[sub/k=one]{sample}\SetKeys[m]{sub/k=two}"#,
            #"\DeclareKeys[m]{sub/k.code={\typeout{CHECK:#1}},sub/k.usage=load}\ProcessKeyOptions[m]\LoadClass{baren}"#)) {
            XCTAssertTrue(String(describing: $0).contains("load") || String(describing: $0).contains("phase"))
        }
    }
}
