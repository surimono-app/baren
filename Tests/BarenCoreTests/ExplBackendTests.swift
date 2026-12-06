import Foundation
import XCTest
@testable import BarenCore

final class ExplBackendTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/expl-backend")

    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
    }

    func testDefaultSelectionRepeatedRequestAndProtection() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source("default")])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, [
            "BAREN-BEFORE=no", "BAREN-LOAD=l3backend-dvips", "BAREN-STATE=pdftex/dvi/dvips",
            "BAREN-PROTECTED=macro:->\\sys_load_backend:n {dvips}", "BAREN-AFTER=dvips"
        ])
    }

    func testExplicitDVIDrivers() throws {
        for backend in ["dvipdfmx", "dvisvgm"] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source("explicit-" + backend)])
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") },
                           ["BAREN-LOAD=l3backend-" + backend, "BAREN-STATE=" + backend])
        }
    }

    func testFinalisationHooksRunOnceAndSelectionSurvivesGroup() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source("group-and-finalise")])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, [
            "BAREN-FINALISE=once", "BAREN-LOAD=l3backend-dvips", "BAREN-GLOBAL=dvi/dvips",
            "BAREN-FINALISER=macro:->"
        ])
    }

    func testClassOptionOrderAndConsumption() throws {
        let input = try source("class-options").replacingOccurrences(of: ",draft", with: "")
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": input])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-LOAD=l3backend-dvipdfmx", "BAREN-STATE=dvipdfmx", "BAREN-UNUSED="])
    }

    func testStoredClassOptionGroupsSpacesOrderAndDuplicates() throws {
        // Expectations are frozen from the pinned original l3kernel, including
        // the intentional leading/trailing spaces of a stored clist variable.
        for (name, backend, unused) in [
            ("class-options-braced", "dvipdfmx", ""),
            ("class-options-preserved-spaces", "dvips", " dvipdfmx "),
            ("class-options-braced-order", "dvisvgm", ""),
            ("class-options-duplicates", "dvipdfmx", "")
        ] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source(name)])
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, [
                "BAREN-LOAD=l3backend-" + backend,
                "BAREN-STATE=" + backend,
                "BAREN-UNUSED=" + unused
            ], name)
        }
    }

    func testAcceptedDriverTokensExpandWhenTheConstantIsCreated() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source("active-character")])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-LOAD=l3backend-dxips", "BAREN-STATE=dxips"])
    }

    func testDuplicateAndIncompatibleSelectionFail() throws {
        for name in ["reselect-empty", "reselect-other", "no-expansion", "unknown-backend", "wrong-pdf-backend"] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source(name)])) { error in
                XCTAssertTrue(String(describing: error).contains(name.hasPrefix("reselect")
                    ? "Backend configuration already set" : "Backend request inconsistent"), "\(name): \(error)")
            }
        }
    }

    func testEngineIdentityIsJobSpecific() throws {
        for profile in [BarenEngineProfile.standard, .dvi, .pTeX, .upTeX] {
            let engine = profile.isJapanese ? profile.rawValue : "pdftex"
            let input = #"\ExplSyntaxOn\typeout{BAREN-ENGINE=\c_sys_engine_str}\typeout{BAREN-COND=\sys_if_engine_"#
                + engine + #":TF{yes}{no}}\ExplSyntaxOff"#
            let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": input], engineProfile: profile)
            XCTAssertEqual(result.messages, ["BAREN-ENGINE=" + engine, "BAREN-COND=yes"])
        }
    }

    func testRealConfigurationFileIsExecutedAndSyntaxRestored() throws {
        let input = #"""
        \documentclass{baren}
        \ExplSyntaxOn\sys_load_backend:n{}
        \typeout{BAREN-AFTER-CAT=\the\catcode`\_}
        \typeout{BAREN-FILE=\csname ver@l3backend-dvips.def\endcsname}
        \ExplSyntaxOff\begin{document}X\end{document}
        """#
        let backend = #"""
        \ProvidesExplFile{l3backend-dvips.def}{2025-01-01}{}{Test backend}
        \typeout{BAREN-FILE-RAN=\c_sys_backend_str}
        \ExplSyntaxOff
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": input, "l3backend-dvips.def": backend])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, [
            "BAREN-FILE-RAN=dvips", "BAREN-AFTER-CAT=11", "BAREN-FILE=2025-01-01 Test backend"
        ])
    }

    func testMissingBackendAndUnsupportedBackendOperationStayErrors() throws {
        let input = #"\documentclass{baren}\ExplSyntaxOn\sys_load_backend:n{}"#
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": input])) { error in
            XCTAssertTrue(String(describing: error).contains("l3backend-dvips.def"))
        }
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": input, "l3backend-dvips.def": #"\notAnImplementedBackendOperation"#
        ])) { error in
            XCTAssertTrue(String(describing: error).contains("notAnImplementedBackendOperation"))
        }
    }
}
