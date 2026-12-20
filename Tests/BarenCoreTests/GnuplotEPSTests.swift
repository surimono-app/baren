import XCTest
@testable import BarenCore

final class GnuplotEPSTests: XCTestCase {
    private let source = SourcePoint(file: "plot.eps", line: 1, column: 1)

    func testHeaderCannotAuthorizeUnverifiedDefinitions() {
        let prefix = """
        %!PS-Adobe-2.0 EPSF-2.0
        %%Title: example
        %%Creator: gnuplot 4.6 patchlevel 2
        %%CreationDate: today
        %%DocumentFonts: (atend)
        %%BoundingBox: 50 50 410 302
        %%EndComments

        """
        for input in [prefix, prefix + "\u{0}", prefix + "\u{80}", prefix + "  /Title (title) pop (extra)\n",
                      prefix + "/Dashlength 1 add def\n", prefix + String(repeating: "%\n", count: 462),
                      String(repeating: " ", count: GnuplotEPS.byteLimit + 1)] {
            XCTAssertThrowsError(try GnuplotEPS(input, at: source))
        }
    }

    // Use unmodified, locally supplied terminal output. No terminal prolog
    // or input artwork is required in the source distribution.
    func testReferenceTerminalOutput() throws {
        guard let directory = ProcessInfo.processInfo.environment["BAREN_TEST_GNUPLOT_EPS"] else {
            throw XCTSkip("Set BAREN_TEST_GNUPLOT_EPS to a folder of supported Gnuplot EPS files")
        }
        let folder = URL(fileURLWithPath: directory)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "eps" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let plot = try GnuplotEPS(text, at: source)
            XCTAssertEqual(plot.boundingBox.count, 4)
            XCTAssertFalse(plot.data.isEmpty)
            XCTAssertFalse(plot.data.contains(0))
            let changed = text.replacingOccurrences(of: "/Color true def", with: "/Color false def")
            XCTAssertThrowsError(try GnuplotEPS(changed, at: source))
            XCTAssertThrowsError(try GnuplotEPS(text + "showpage\n", at: source))
        }
    }
}
