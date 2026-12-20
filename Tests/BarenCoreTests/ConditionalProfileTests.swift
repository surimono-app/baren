import Foundation
import XCTest
@testable import BarenCore

final class ConditionalProfileTests: XCTestCase {
    private let expected = [
        "BAREN:A=F","BAREN:B=T","BAREN:C=F","BAREN:D=T","BAREN:E=T",
        "BAREN:F=outer","BAREN:G=missing/F","BAREN:H=missing/T","BAREN:I=defined/defined",
        "BAREN:J=T","BAREN:K=F","BAREN:L=1/11/Y","BAREN:M=12","BAREN:N=11",
        "BAREN:O=!HELLO/~/33","BAREN:P=Y/33","BAREN:Q=F","BAREN:R=Y","BAREN:S=OK/OK"
    ]

    private var tests: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    func testNewifUndefinedNameAndCategoryTable() throws {
        let source = try String(contentsOf: tests.appendingPathComponent("Fixtures/conditionals/probe.tex"),
                                encoding: .utf8)
        XCTAssertEqual(try TeXEngine.evaluate(entry: "probe.tex", files: ["probe.tex": source]).messages,
                       expected)
    }

    func testDispatchUsesResolvedMeaningsForCommonNamesAndBranchAliases() throws {
        // The input names of these aliases look unrelated to their primitives.
        // Keep the original meanings when the same spelling is redefined.
        let source = #"""
        \let\cmp\ifnum \let\other\else \let\stop\fi
        \let\assign\def \let\asnumber\number
        \begingroup
          \assign\def{D}\assign\relax{R}\assign\hbox{H}
          \assign\ifnum{I}\assign\number{N}
          \edef\result{\def\relax\hbox\ifnum\number/\cmp1=\asnumber1\other X\stop}
          \message{[\result]}
          \cmp0=1 \cmp1=1 X\other Y\stop\other\message{nested}\stop
        \endgroup
        \ifnum1=1 \message{restored}\fi
        """#
        XCTAssertEqual(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source]).messages,
                       [#"[DRHIN/\relax ]"#, "nested", "restored"])
    }

    func testCatcodeReadPreservesFormatGuardDiagnostic() throws {
        let source = #"""
        \ifnum\catcode`\{=1
          \errmessage
          {LaTeX must be made using an initex with no format preloaded}
        \fi
        """#
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "bootstrap.tex", files: ["bootstrap.tex": source])) { error in
            let diagnostic = error as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.point.file, "bootstrap.tex")
            XCTAssertEqual(diagnostic?.point.line, 2)
            XCTAssertEqual(diagnostic?.reason, "LaTeX must be made using an initex with no format preloaded")
        }
    }

    func testConditionalFixtureAgainstInstalledLaTeXKernel() throws {
        _ = try ReferenceTeX.current.pdfTeX()
        let dist = try ReferenceTeX.current.distribution().path
        guard FileManager.default.fileExists(atPath: dist + "/tex/latex/base/latex.ltx") else {
            throw XCTSkip("TeX Live kernel unavailable under \(dist)")
        }
        let script = #"""
        import sys, tempfile
        from pathlib import Path
        from serve_playground import reference_runtime, run_tex
        with reference_runtime(Path(sys.argv[1])) as (engine, env), tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / 'probe.tex').write_bytes(Path(sys.argv[2]).read_bytes())
            data = run_tex([engine, '-no-shell-escape', '-halt-on-error', '-interaction=nonstopmode',
                            '-progname=pdflatex', '-fmt=pdflatex',
                            r'\input{probe.tex}\csname @@end\endcsname'], work, env, 20)
            print('\n'.join(line for line in data.decode().splitlines() if line.startswith('BAREN:')))
        """#
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.environment = ReferenceTeX.current.environment
        process.arguments = ["python3", "-c", script, dist, tests.appendingPathComponent("Fixtures/conditionals/probe.tex").path]
        process.currentDirectoryURL = tests.deletingLastPathComponent().appendingPathComponent("Tools")
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, text)
        XCTAssertEqual(text.split(separator: "\n").map(String.init), expected)
    }
}
