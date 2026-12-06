import XCTest
import BarenCore

final class LaTeXEngineTests: XCTestCase {
    func testMissingOrAvailableDeclarationsResolveTheirProfiles() throws {
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: nil), .standard)
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: nil, engineProfile: .upTeX), .upTeX)
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: .pdfLaTeX), .standard)
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: .pLaTeX), .pTeX)
        XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: .pLaTeX, engineProfile: .upTeX))
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: .upLaTeX, engineProfile: .upTeX), .upTeX)
    }

    func testUnavailableDeclarationsAreRejectedEvenWithAnExplicitProfile() {
        for engine in [LaTeXEngine.xeLaTeX, .luaLaTeX] {
            XCTAssertNil(engine.engineProfile)
            for explicit in [nil, BarenEngineProfile.standard, .upTeX] {
                XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: engine, engineProfile: explicit)) {
                    XCTAssertEqual(String(describing: $0), "No Baren engine profile is available for " + engine.rawValue)
                }
            }
        }
        XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: .upLaTeX, engineProfile: .standard))
        XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: .pdfLaTeX, engineProfile: .upTeX))
    }

    func testPortableProjectPreservesTheDeclarationAcrossJSONAndOldProjectsDecode() throws {
        let legacy = Data(#"{"entry":"main.tex","files":{},"origins":{},"engineProfile":"uptex"}"#.utf8)
        var project = try JSONDecoder().decode(PortableProject.self, from: legacy)
        XCTAssertNil(project.latexEngine)
        project.latexEngine = .upLaTeX
        let again = try JSONDecoder().decode(PortableProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(again.latexEngine, .upLaTeX)
        XCTAssertEqual(again.engineProfile, .upTeX)
    }
}
