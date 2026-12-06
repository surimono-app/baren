import XCTest
@testable import BarenCore

final class PreloadedPackageTests: XCTestCase {
    private func run(_ source: String, files: [String: String] = [:]) throws -> EngineResult {
        var files = files
        files["main.tex"] = source
        return try TeXEngine.evaluate(entry: "main.tex", files: files)
    }

    func testRegisteredImplementationNeedsNoSeparatePackageFile() throws {
        let result = try run(#"""
        \documentclass{baren}\makeatletter
        \expandafter\def\csname ver@embedded.sty\endcsname{2025/01/02 v1}
        \expandafter\def\csname opt@embedded.sty\endcsname{alpha,beta}
        \usepackage[alpha]{embedded}[2020/01/01]
        \@ifpackageloaded{embedded}{\typeout{loaded}}{\typeout{missing}}
        \@ifpackagewith{embedded}{beta}{\typeout{beta}}{\typeout{no-beta}}
        \begin{document}X\end{document}
        """#)
        XCTAssertEqual(result.messages, ["loaded", "beta"])
        XCTAssertFalse(result.inputs.contains("embedded.sty"))
    }

    func testEmptyRegistrationSkipsAndRelaxReleasesTheUnopenedPackage() throws {
        let result = try run(#"""
        \documentclass{baren}\makeatletter
        \expandafter\def\csname ver@embedded.sty\endcsname{}
        \usepackage{embedded}
        \expandafter\let\csname ver@embedded.sty\endcsname\relax
        \usepackage{embedded}\usepackage{embedded}
        \begin{document}X\end{document}
        """#, files: ["embedded.sty": #"\ProvidesPackage{embedded}[2025/01/02 v1]\typeout{opened}"#])
        XCTAssertEqual(result.messages, ["opened"])
        XCTAssertEqual(result.inputs.filter { $0 == "embedded.sty" }.count, 1)
    }

    func testRegisteredPackageStillRejectsAnOptionClash() throws {
        XCTAssertThrowsError(try run(#"""
        \documentclass{baren}\makeatletter
        \expandafter\def\csname ver@embedded.sty\endcsname{2025/01/02 v1}
        \usepackage[absent]{embedded}\begin{document}X\end{document}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Option clash for embedded.sty"))
        }
    }

    func testVersionCopiedByAClassIsUsedForMinimumDateCheck() throws {
        let result = try run(#"""
        \documentclass{host}\usepackage{embedded}[2024/01/01]
        \begin{document}X\end{document}
        """#, files: ["host.cls": #"""
        \ProvidesClass{host}[2025/01/02 v1]
        \global\expandafter\let\csname ver@embedded.sty\expandafter\endcsname\csname ver@host.cls\endcsname
        \LoadClass{baren}
        """#])
        XCTAssertFalse(result.messages.contains { $0.contains("exceeds declared version") })
        XCTAssertFalse(result.inputs.contains("embedded.sty"))
    }
}
