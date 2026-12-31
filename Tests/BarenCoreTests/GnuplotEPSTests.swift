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

    func testGraphicsOnlyLineTypesAndExplicitColors() throws {
        let snippet = "2 UL LT1 0 0 M 4 0 V stroke [] 0 setdash 1 0 0 C 4 0 M 2 0 V LTw 6 0 M 1 0 V stroke"
        let color = try draw(snippet, version: .plot50)
        let mono = try draw(snippet, version: .plot52)
        XCTAssertEqual(color[3], .color(RGBComponents(packed: 0x00ff00), stroke: true))
        XCTAssertEqual(mono[3], .color(RGBComponents(packed: 0), stroke: true))
        let red = RGBComponents(packed: 0xff0000)
        for version in [GnuplotEPS.Version.plot50, .plot52] {
            let white = try draw("2 UL LT1 1 UL LTw 0 0 M 4 0 V stroke", version: version)
            XCTAssertEqual(white[1], .geometry(.width(5)))
            XCTAssertEqual(white[2], .geometry(.dash([80, 120], 0)))
        }
        for output in [color, mono] {
            XCTAssertEqual(output[1], .geometry(.width(10)))
            XCTAssertEqual(output[2], .geometry(.dash([80, 120], 0)))
            XCTAssertEqual(output[8], .geometry(.dash([], 0)))
            XCTAssertEqual(output[9], .color(red, stroke: true))
            XCTAssertEqual(output[15], .color(RGBComponents(packed: 0xffffff), stroke: true))
        }
    }

    func testOutlineSymbolsKeepTheirCentersAndResetCaps() throws {
        let centers = try draw("LT1 2 UP 100 100 Box 200 100 Dia 300 100 TriU 400 100 Circle", version: .plot50)
        XCTAssertEqual(centers.filter { $0 == .geometry(.cap(1)) }.count, 4)
        XCTAssertEqual(centers.filter { $0 == .geometry(.cap(0)) }.count, 4)
        XCTAssertEqual(centers.filter { $0 == .paint(.stroke, thenStroke: false) }.count, 8)
        XCTAssertEqual(centers.filter { $0 == .geometry(.closePath) }.count, 3)
        for i in [100.0, 200, 300, 400] {
            let index = try XCTUnwrap(centers.firstIndex(of: .geometry(.move([i, 100]))))
            XCTAssertEqual(centers[index + 1], .geometry(.line([i, 100])))
        }
        XCTAssertTrue(centers.contains(.geometry(.move([37, 163]))))
        XCTAssertTrue(centers.contains(.geometry(.line([137, 100]))))
        XCTAssertTrue(centers.contains(.geometry(.move([300, 100 + 1.12 * 63]))))
        XCTAssertTrue(centers.contains(.geometry(.line([237, 68.5]))))
        let index = try XCTUnwrap(centers.firstIndex(of: .geometry(.move([463, 100]))))
        guard case .geometry(.curve(let arc)) = centers[index + 4] else { return XCTFail("Incomplete circle") }
        XCTAssertEqual(Array(arc.suffix(2)), [463, 100])
    }

    func testGraphicsOnlyCrossesAndPoints() throws {
        let result = try draw("LT2 0 0 M 0 2 L 11 12 Crs 0 0 Star 10 10 Pls 12 7 Pnt", version: .plot52)
        XCTAssertEqual(result.filter { $0 == .paint(.stroke, thenStroke: false) }.count, 10)
        XCTAssertEqual(result.filter { $0 == .geometry(.dash([], 0)) }.count, 9)
        XCTAssertEqual(result.filter { $0 == .geometry(.cap(1)) }.count, 1)
        XCTAssertTrue(result.contains(.geometry(.move([-20.5, 43.5]))))
        XCTAssertTrue(result.contains(.geometry(.line([42.5, -19.5]))))
        XCTAssertThrowsError(try draw("LT0 0 65503 TriU", version: .plot50))
        XCTAssertThrowsError(try draw("0 0 Pnt", version: .plot52))
        XCTAssertThrowsError(try draw("LT0 0 0 Pnt", version: .v46))
        XCTAssertThrowsError(try draw("LT0 0 0 Star " + String(repeating: "1 2 Star ", count: 2800), version: .plot52))
    }

    func testUpwardTriangleUsesItsActualLowerEdgeAtTheCoordinateLimit() throws {
        for version in [GnuplotEPS.Version.plot50, .plot52] {
            // 4 UP gives a radius of 126. Only half of it is below the center.
            let output = try draw("LT0 4 UP 65410 -65473 TriU", version: version)
            XCTAssertTrue(output.contains(.geometry(.move([65_410, -65_473 + 1.12 * 126]))))
            XCTAssertTrue(output.contains(.geometry(.line([65_284, -65_536]))))
            XCTAssertTrue(output.contains(.geometry(.line([65_536, -65_536]))))
            XCTAssertEqual(output.filter { $0 == .geometry(.width(5)) }.count, 2)
            let center = try XCTUnwrap(output.firstIndex(of: .geometry(.move([65_410, -65_473]))))
            XCTAssertEqual(output[center + 1], .geometry(.line([65_410, -65_473])))
            XCTAssertEqual(output.filter { $0 == .geometry(.cap(1)) }.count, 1)
            XCTAssertEqual(output.last, .geometry(.cap(0)))
            let left = try draw("LT0 4 UP -65410 -65473 TriU", version: version)
            XCTAssertTrue(left.contains(.geometry(.line([-65_536, -65_536]))))
            let upper = try draw("LT0 4 UP 0 65394 TriU", version: version)
            XCTAssertTrue(upper.contains(.geometry(.move([0, 65_394 + 1.12 * 126]))))
            for symbol in ["0 -65474 TriU", "0 65395 TriU", "65411 0 TriU", "-65411 0 TriU",
                           "0 -65473 Box", "0 -65473 Dia", "0 -65473 Circle", "0 -65473 Star"] {
                let plot = "LT0 4 UP " + symbol
                XCTAssertThrowsError(try draw(plot, version: version), symbol) { error in
                    XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                                   "Gnuplot point symbol out of range at Gnuplot byte \(plot.utf8.count)")
                }
            }
        }
        for version in [GnuplotEPS.Version.v46, .v52] {
            let plot = "LT0 4 UP 65410 -65473 TriU"
            XCTAssertThrowsError(try draw(plot, version: version)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                               "Unexpected Gnuplot point symbol at Gnuplot byte \(plot.utf8.count)")
            }
        }
    }

    func testLowerEdgeTrianglesCountBothStrokesAgainstTheDrawingLimit() throws {
        // One miter command, then nine commands for each outline and eight for its center.
        let plot = "LT0 4 UP " + String(repeating: "65410 -65473 TriU ", count: 3855)
        for version in [GnuplotEPS.Version.plot50, .plot52] {
            let output = try draw(plot, version: version)
            XCTAssertEqual(output.count, 65_536)
            XCTAssertEqual(output.filter { $0 == .geometry(.cap(1)) }.count, 3855)
            XCTAssertEqual(output.last, .geometry(.cap(0)))
            let excess = plot + "0 0 Pnt"
            XCTAssertThrowsError(try draw(excess, version: version)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                               "Gnuplot drawing limit exceeded at Gnuplot byte \(excess.utf8.count)")
            }
        }
    }

    func testGraphicsOnlyGrammarDoesNotAuthorizeLabelsOrPatterns() {
        for suffix in ["[ 1 ] 0 setdash", "[] 1 setdash", "[] 0 setdash showpage",
                       "gsave [] 0 setdash grestore", "0 0 M [ [(Arial) 50 0 true true 1 (0)] ] 0 MCshow",
                       "1 2 3 4 5 6 7 PatternFill", "1 2 TriUF", "3 4 CircleF"] {
            XCTAssertThrowsError(try draw("LT0 0 0 Pnt " + suffix, version: .plot52))
        }
    }

    func testEnhancedLabelsKeepTheirOwnPositionAndAdvance() throws {
        let before = "LTb 100 200 M currentpoint gsave translate -270 rotate 0 0 moveto "
        let parts = #"[ [(Arial) 200 0 true true 1 (r)] [(Arial) 200 60 false true 2 (^)] [(Helvetica) 120 -50 true true 0 (0)] ] -60 MRshow"#
        let result = try draw(before + parts + " grestore")
        XCTAssertEqual(result[2], .geometry(.transform([0, 1, -1, 0, 100, 200])))
        XCTAssertEqual(result.filter { $0 == .paint(.fill, thenStroke: false) }.count, 3)
        func firstMove(_ code: UInt8, x: Double, y: Double, scale: Double) throws -> PDFDrawing {
            let glyph = try PDFVectorGlyph.find(code, in: .helvetica)
            let p = try XCTUnwrap(glyph.segments.first).points
            return .geometry(.move([x + p[0] * scale, y + p[1] * scale]))
        }
        let w = 333.0 * 0.2, digit = 556.0 * 0.12, hat = 469.0 * 0.2
        var i = 4
        for move in [try firstMove(114, x: -(w + digit), y: -60, scale: 0.2),
                     try firstMove(94, x: -(w + digit) + w / 2 - hat / 2, y: 0, scale: 0.2),
                     try firstMove(48, x: -(w + digit) + w, y: -110, scale: 0.12)] {
            XCTAssertEqual(result[i], move)
            i = try XCTUnwrap(result[i...].firstIndex(of: .paint(.fill, thenStroke: false))) + 1
        }
        XCTAssertEqual(result[i], .restore)
        let escaped = try draw(#"LTb 0 0 M [ [(Helvetica) 123 0 true true 0 (\(0\))] ] 0 MCshow"#)
        XCTAssertEqual(escaped.filter { $0 == .paint(.fill, thenStroke: false) }.count, 3)
    }

    func testUnsupportedLabelsFailRatherThanChangingTheirWidths() {
        let before = "LTb 10 10 M [ "
        for label in ["[(Times) 10 0 true true 0 (a)]", "[(Arial) 10 0 true false 0 (a)]",
                      "[(Arial) 200 0 true true 1 (r)]", "[(Arial) 12 5 false true 2 (^)]",
                      #"[(Helvetica) 10 0 true true 0 (\101)]"#, "[(Arial) 0 0 true true 0 (a)]",
                      "[(Arial) 10 0 true true 0 (" + String(repeating: "a", count: 257) + ")]"] {
            XCTAssertThrowsError(try draw(before + label + " ] 0 MLshow"))
        }
    }

    func testPatternBackgroundAndHatchingAreBoundedByTheSameRegion() throws {
        let rectangle = "LT0 0 0 80 80 40 45 2 PatternFill"
        let polygon = "LT0 gsave 0 0 N 80 0 V 0 80 V -80 0 V Pattern2 fill grestore"
        for result in [try draw(rectangle), try draw(polygon)] {
            let fill = try XCTUnwrap(result.firstIndex(of: .paint(.fill, thenStroke: false)))
            let clip = try XCTUnwrap(result.firstIndex(of: .clip(evenOdd: false)))
            XCTAssertEqual(Array(result[3..<fill]), Array(result[(fill + 1)..<clip]))
            XCTAssertEqual(result[2], .color(RGBComponents(packed: 0xffffff), stroke: false))
            XCTAssertEqual(result.suffix(2), [.paint(.stroke, thenStroke: false), .restore])
        }
        let result = try draw(polygon)
        XCTAssertTrue(result.contains(.geometry(.move([-10, -10]))))
        XCTAssertTrue(result.contains(.geometry(.line([90, 90]))))
        XCTAssertTrue(result.contains(.geometry(.width(10))))
        for bad in ["LT0 0 0 30000 80 1 45 2 PatternFill", "LT0 0 0 80 80 0 45 2 PatternFill",
                    "LT0 gsave 0 0 N 2 0 V 0 2 V stroke", "LT0 0 0 N 2 0 V 0 2 V Pattern2 fill grestore"] {
            XCTAssertThrowsError(try draw(bad))
        }
    }

    func testPlotInputCannotRenewTeXCreditOrExemptOrdinaryEPS() {
        var ledger = TeXInputBudget()
        let cap = GnuplotEPS.byteLimit
        XCTAssertFalse(ledger.charge(65_537, for: .eps))
        XCTAssertFalse(ledger.charge(cap + 1, for: .gnuplot))
        XCTAssertTrue(ledger.charge(ProjectInputs.jobLimit, for: .data))
        for _ in 0..<(ProjectInputs.jobLimit / cap) { XCTAssertTrue(ledger.charge(cap, for: .gnuplot)) }
        XCTAssertFalse(ledger.charge(1, for: .gnuplot))
        XCTAssertEqual(ledger.bytesRead, ProjectInputs.jobLimit)
        XCTAssertFalse(ledger.charge(1, for: .data))
        XCTAssertEqual(ledger.bytesRead, ProjectInputs.jobLimit + 1)
        XCTAssertEqual(ledger.stepLimit, TeXInputBudget.baseStepLimit)
        XCTAssertTrue(ledger.loadedTeXSources.isEmpty)
    }

    func testRepeatedPlacementAndClipWorkHaveIndependentCeilings() {
        var budget = GnuplotEPS.PlacementBudget()
        XCTAssertTrue(budget.place(ProjectInputs.jobLimit - 1))
        XCTAssertFalse(budget.place(2))
        XCTAssertTrue(budget.place(1))
        XCTAssertFalse(budget.place(1))
        XCTAssertTrue(budget.charge(1_499_999))
        XCTAssertFalse(budget.charge(2))
        XCTAssertTrue(budget.charge(1))
        XCTAssertFalse(budget.charge(1))
    }

    func testPatternOriginPrecedesTheBoundingBoxTranslation() throws {
        let profile = GnuplotEPS.Profile(version: .v46, lineWidth: 10, dashLength: 1)
        let polygon = "LT0 gsave 0 0 N 80 0 V 0 80 V -80 0 V Pattern2 fill grestore"
        func commands(_ x: Double) throws -> [PDFDrawing] {
            var program = GnuplotDrawing(profile: profile, data: Array(polygon.utf8), corner: (x, 50), at: source)
            return try program.decode()
        }
        // The opposite diagonal can start at the same point. Compare
        // whole segments to track the positive-slope family only.
        func rising(_ x: Double, _ start: Double) throws -> Bool {
            let stream = try commands(x)
            return zip(stream, stream.dropFirst()).contains {
                $0 == .geometry(.move([-10, start])) && $1 == .geometry(.line([90, start + 100]))
            }
        }
        XCTAssertTrue(try rising(50, -10))
        XCTAssertFalse(try rising(51, -10))
        XCTAssertTrue(try rising(51, 10))
    }

    func testRecognizedStylesAndRotations() throws {
        let upper = try draw("2 UL LTB LC2 setrgbcolor 1 2 M 1 2 V stroke", version: .v52)
        XCTAssertTrue(upper.contains(.geometry(.width(20))))
        XCTAssertTrue(upper.contains(.color(RGBComponents(packed: 0x0000ff), stroke: true)))
        for angle in [30, 40] {
            let input = "LTa LCa setrgbcolor 12 34 M currentpoint gsave translate \(angle) rotate 0 0 moveto "
            let result = try draw(input + "[ [(Helvetica) 90 0 true true 0 (M)] ] 0 MLshow grestore")
            guard case .geometry(.transform(let m)) = result[2] else { return XCTFail("No label rotation") }
            XCTAssertEqual(m[0], cos(Double(angle) * .pi / 180), accuracy: 1e-12)
            XCTAssertEqual(m[1], sin(Double(angle) * .pi / 180), accuracy: 1e-12)
        }
        XCTAssertThrowsError(try draw("LT0 65536 0 Star"))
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
        var exercised = Set<GnuplotEPS.Version>()
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let text = try String(contentsOf: file, encoding: .utf8)
            let plot = try GnuplotEPS(text, at: source)
            XCTAssertEqual(plot.boundingBox.count, 4)
            XCTAssertFalse(plot.data.isEmpty)
            var program = GnuplotDrawing(profile: plot.profile, data: plot.data, at: source)
            let commands = try program.decode()
            XCTAssertTrue(commands.contains(.paint(.stroke, thenStroke: false)))
            XCTAssertEqual(commands.contains(.paint(.fill, thenStroke: false)), !plot.profile.version.graphicsOnly)
            XCTAssertFalse(plot.data.contains(0))
            if exercised.insert(plot.profile.version).inserted {
                let art = try EPSArtwork(text, at: source)
                XCTAssertThrowsError(try ConvertedEPS(art, at: source))
                let box = plot.boundingBox.map { String(Int($0)) }
                let token = #"\special{PSfile="plot.eps" llx=\#(box[0]) lly=\#(box[1]) urx=\#(box[2]) ury=\#(box[3]) rwi=1200 clip }"#
                func include(_ eps: String) throws -> PageDocument {
                    try Baren.compile(entry: "main.tex", files: [
                        "main.tex": #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# +
                            token + #"\end{document}"#, "plot.eps": eps
                    ], fontProfile: .computerModern, engineProfile: .dvi)
                }
                let doc = try include(text)
                let paths = try XCTUnwrap(doc.pages.first?.paths)
                XCTAssertFalse(paths.isEmpty)
                XCTAssertTrue(paths.allSatisfy { !$0.clips.isEmpty })
                let bytes = try doc.classicDVI()
                if commands.contains(.geometry(.cap(1))) {
                    XCTAssertTrue(paths.contains { $0.lineCap == 1 })
                    XCTAssertNotNil(Data(bytes).range(of: Data(" 1 setlinecap".utf8)))
                }
                XCTAssertNil(Data(bytes).range(of: Data("plot.eps".utf8)))
                XCTAssertNil(Data(bytes).range(of: Data("gnudict".utf8)))
                let changed = text.replacingOccurrences(of: "\ngrestore\nend\nshowpage", with: "\nshowpage\ngrestore\nend\nshowpage")
                XCTAssertThrowsError(try include(changed))
            }
            let flag = plot.profile.version != .plot52
            let color = "/Color " + String(flag) + " def"
            XCTAssertTrue(text.contains(color))
            let changed = text.replacingOccurrences(of: color, with: "/Color " + String(!flag) + " def")
            XCTAssertThrowsError(try GnuplotEPS(changed, at: source))
            XCTAssertThrowsError(try GnuplotEPS(text + "showpage\n", at: source))
        }
    }
}
