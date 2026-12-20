import XCTest
@testable import BarenCore

final class GnuplotEPSTests: XCTestCase {
    private let source = SourcePoint(file: "plot.eps", line: 1, column: 1)

    private func draw(_ text: String, version: GnuplotEPS.Version = .v46) throws -> [PDFDrawing] {
        let profile = GnuplotEPS.Profile(version: version, lineWidth: 5, dashLength: 2)
        var drawing = GnuplotDrawing(profile: profile, data: Array(text.utf8), at: source)
        return try drawing.decode()
    }

    func testTerminalVersionsHaveDifferentStrokesAndDashes() throws {
        let plot = """
        0.5 UL LTb 40 20 M -3 4 V % a tick
        2 UL LT1 0.25 0 1 C 0 0 N 10 10 L 2 6 R 0 8 V Z stroke
        """
        let old = try draw(plot)
        XCTAssertEqual(old, [
            .geometry(.miter(3.8)), .geometry(.width(5)), .geometry(.dash([], 0)),
            .color(RGBComponents(packed: 0), stroke: true),
            .geometry(.move([40, 20])), .geometry(.line([37, 24])), .paint(.stroke, thenStroke: false),
            .geometry(.width(10)), .geometry(.dash([80, 40], 0)),
            .color(try RGBComponents(red: 0.25, green: 0, blue: 1), stroke: true),
            .geometry(.move([0, 0])), .geometry(.line([10, 10])), .geometry(.move([12, 16])),
            .geometry(.line([12, 24])), .geometry(.closePath), .paint(.stroke, thenStroke: false)
        ])
        let newer = try draw(plot, version: .v52)
        XCTAssertEqual(newer[1], .geometry(.width(2.5)))
        XCTAssertEqual(newer[8], .geometry(.dash([80, 120], 0)))
    }

    func testPlotSymbolsTemporaryDashesAndAxisStyle() throws {
        let result = try draw("0.5 UL LTa gsave [] 0 setdash 10 10 M 2 4 V stroke grestore 2 3 M 4 1 V stroke 2 UP 100 50 Star")
        XCTAssertTrue(result.contains(.geometry(.dash([10, 20], 0))))
        XCTAssertTrue(result.contains(.geometry(.width(1.25))))
        XCTAssertTrue(result.contains(.geometry(.move([100, -13]))))
        XCTAssertTrue(result.contains(.geometry(.line([163, 113]))))
        XCTAssertEqual(result.filter { $0 == .paint(.stroke, thenStroke: false) }.count, 3)
    }

    func testPlotDoesNotExecuteOrDropUnsupportedData() throws {
        let base = "LTb 10 10 M 10 -3 V stroke "
        for extra in ["LT9", "0 UL", "0 0 V", "0 0 M 1 2 V", "gsave", "grestore", "1 2 3 4 M",
                      "showpage", "1 2 M (a) Rshow", "(a) Cshow", "9 -1 0 C", "1e3 20 M", "1 [",
                      "LT1 0 0 M 65536 0 V 1 0 V stroke", "LT1 0 0 M 99999999999999999 0 L stroke",
                      "gsave [] 0 setdash", "1 2 M " + String(repeating: "1 0 V ", count: 4096) + "stroke"] {
            XCTAssertThrowsError(try draw(base + extra))
        }
    }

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
        for (line, failure) in [("  /Title (x) pop (y)", "Invalid Gnuplot EPS metadata literal"),
                                ("/Dashlength 2 add def", "Invalid Gnuplot EPS parameter")] {
            XCTAssertThrowsError(try GnuplotEPS(prefix + line + "\n", at: source)) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, failure)
            }
        }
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
            XCTAssertTrue(text.contains("/Color true def"))
            let changed = text.replacingOccurrences(of: "/Color true def", with: "/Color false def")
            XCTAssertThrowsError(try GnuplotEPS(changed, at: source))
            XCTAssertThrowsError(try GnuplotEPS(text + "showpage\n", at: source))
        }
    }
}
