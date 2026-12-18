import Foundation
import XCTest
@testable import BarenCore

final class DocumentLifecycleTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/document-lifecycle")
    }

    private func compare(_ name: String) throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        let source = try ArticleFixture.compactSource(at: fixtures.appendingPathComponent(name + ".tex"))
        let package = try String(contentsOf: fixtures.appendingPathComponent("lifecycle-probe.sty"), encoding: .utf8)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "lifecycle-probe.sty": package],
                                         fontProfile: .computerModern)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-") },
                       cases[name + ".tex"]?["trace"] as? [String], name)
    }

    func testEntryWrappersAndHooksUseOriginalOrder() throws { try compare("wrapper-order") }
    func testEntryAppendCanEmitMaterialBeforeTheBody() throws { try compare("wrapper-material") }
    func testEntryAliasAndLocalRedefinitionRetainTheirMeanings() throws { try compare("saved-entry") }
    func testSavedEntryMayRunDirectlyWithoutEnvironmentHooks() throws { try compare("direct-entry") }
    func testEndWrapperPreservesShipoutAndAuxHookScopes() throws { try compare("end-wrapper-order") }
    func testSavedEndTerminatesBeforeAppendedTokens() throws { try compare("direct-end") }
    func testPackageMayWrapBothEntryAndEnd() throws { try compare("package-wrapper") }
    func testEnvironmentHooksMayDefineAndWrapTheEntry() throws { try compare("hook-replacement") }
    func testOriginalEntryConsumesFollowingSpaces() throws { try compare("entry-ignorespaces") }
    func testAppendedMaterialRetainsItsFollowingSpace() throws { try compare("appended-tail-spaces") }
    func testReplacementEntryCanReadACallerArgument() throws { try compare("entry-argument") }

    func testEndHookCanScanAndReplayTheCheckAndAuxiliaryGroup() throws {
        // A class can delimit its arguments by these literal controls in
        // the same input as the hook. A deferred callback hides the tokens.
        let patch = #"""
        \long\def\patch#1\@checkend#2\clearpage#3\endgroup{%
          \typeout{PFX:SCAN:#2}#1\@checkend{#2}%
          \typeout{PFX:BEFORE}\clearpage\typeout{PFX:FLUSHED}%
          #3\endgroup\typeout{PFX:RESTORED:\Shade}}
        """#
        let hooks = #"""
        \AddToHook{enddocument/afterlastpage}{\typeout{PFX:LAST:\Shade}}
        \AddToHook{enddocument/afteraux}{\def\Shade{A}\typeout{PFX:AUX:\Shade}}
        \AddToHook{enddocument/info}{\typeout{PFX:INFO:\Shade}}
        \AddToHook{enddocument/end}{\typeout{PFX:END:\Shade}}
        """#
        let check = #"\let\savedcheck\@checkend\def\@checkend#1{\typeout{PFX:CHECK:#1}\savedcheck{#1}}"#
        func messages(_ setup: String) throws -> [String] {
            let source = #"\documentclass{baren}\makeatletter\pagestyle{empty}\def\Shade{O}"# + setup
                + #"\begin{document}\noindent A\write16{PFX:WRITE:\Shade}\end{document}"#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A"])
            return doc.messages.filter { $0.hasPrefix("PFX:") }
        }
        let main = patch + #"\AtEndDocument{\patch}"#
        let before = ["PFX:SCAN:document", "PFX:CHECK:document", "PFX:BEFORE", "PFX:WRITE:O", "PFX:FLUSHED"]
        let after = ["PFX:LAST:O", "PFX:AUX:A", "PFX:INFO:A", "PFX:RESTORED:O", "PFX:END:O"]
        XCTAssertEqual(try messages(check), ["PFX:CHECK:document", "PFX:WRITE:O"])
        XCTAssertEqual(try messages(check + main), before + ["PFX:RESTORED:O"])
        XCTAssertEqual(try messages(check + main + hooks), before + after)
        XCTAssertEqual(try messages(check + patch + #"\AddToHookNext{enddocument}{\patch}"# + hooks), before + after)
        let late = #"\AtEndDocument{\AddToHook{enddocument/afterlastpage}{\typeout{PFX:LATE}}}"#
        XCTAssertEqual(try messages(check + late + main), before + ["PFX:LATE", "PFX:RESTORED:O"])

        // The saved auxiliary group may run while a class constructs an
        // output box. The hook after the group still sees the outer scope.
        let packed = #"""
        \long\def\packed#1\@checkend#2\clearpage#3\endgroup{%
          #1\@checkend{#2}\clearpage\typeout{PFX:FLUSHED}%
          \setbox4\vbox{\def\Shade{V}#3\endgroup\typeout{PFX:RESTORED:\Shade}}%
          \typeout{PFX:OUTER:\Shade}}
        \AtEndDocument{\packed}
        """#
        let packedBefore = ["PFX:CHECK:document", "PFX:WRITE:O", "PFX:FLUSHED"]
        XCTAssertEqual(try messages(check + packed), packedBefore +
                       ["PFX:RESTORED:V", "PFX:OUTER:O"])
        XCTAssertEqual(try messages(check + late + packed + hooks), packedBefore +
                       ["PFX:LAST:V", "PFX:LATE", "PFX:AUX:A", "PFX:INFO:A", "PFX:RESTORED:V",
                        "PFX:OUTER:O", "PFX:END:O"])

        // A class that replaces the auxiliary group does not run the
        // hooks inside that group. The hook following it still runs once.
        let replace = #"""
        \long\def\replace#1\@checkend#2\clearpage#3\endgroup{%
          #1\@checkend{#2}\clearpage\typeout{PFX:REPLACED}}
        \AtEndDocument{\replace}
        """#
        XCTAssertEqual(try messages(replace + hooks), ["PFX:WRITE:O", "PFX:REPLACED", "PFX:END:O"])
        XCTAssertThrowsError(try messages(#"\long\def\broken#1\missingboundary{}\AtEndDocument{\broken}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Incomplete delimited"), "\(error)")
        }
        XCTAssertThrowsError(try messages(#"\AtEndDocument{\def\@currenvir{other}}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Mismatched end environment"), "\(error)")
        }
    }

    func testInvalidLifecycleReplacementsStillDiagnose() throws {
        let expected = [
            "entry-replaced-empty": "Text before begin of document",
            "entry-undefined": "Undefined document entry macro",
            "entry-twice": "Command can be used only in the preamble",
            "end-nested-environment": "Unclosed environment: probeenv",
            "end-replaced-empty": "Document end macro returned without terminating document"
        ]
        for (name, diagnostic) in expected {
            let source = try ArticleFixture.compactSource(at: fixtures.appendingPathComponent("negative/" + name + ".tex"))
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }
}
