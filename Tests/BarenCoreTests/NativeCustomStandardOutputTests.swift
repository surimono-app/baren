import Foundation
import XCTest
@testable import BarenCore

final class NativeCustomStandardOutputTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/native-custom-standard-output")
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \def\ps@headings{\def\@oddhead{{\slshape\rightmark}\hfil\thepage}\let\@evenhead\@oddhead\let\@oddfoot\@empty\let\@evenfoot\@empty}
    \onecolumn\raggedbottom\pagestyle{plain}
    """#

    private func compile(_ name: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let input = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let source = input.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
            maxPasses: 2, fontProfile: .computerModern, readerLayout: reader).document
    }

    private func expected(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [String: [String: Any]])
        return try XCTUnwrap(cases[name + ".tex"], name)
    }

    func testActualOutputBoxUsesTheStandardPhysicalFrame() throws {
        let doc = try compile("main")
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages[0].runs.first?.xSP, PageCoordinateOrigin.physicalOneInchSP + 62 * 65_536)
        XCTAssertEqual(doc.pages[0].runs.filter { $0.role == "footer" }.map(\.text).joined(), "1")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, ["OUTER:standard-write=1"])
    }

    func testReplacementAndVoidOutputDoNotShipTheDiscardedBodyWrite() throws {
        for name in ["replaced-output", "void-output", "horizontal-output"] {
            let doc = try compile(name)
            XCTAssertEqual(doc.pages.count, 1)
            XCTAssertFalse(doc.messages.contains("OUTER:discarded"))
            XCTAssertFalse(doc.pages[0].runs.map(\.text).joined().contains("Discarded"))
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected(name)["trace"] as! [String])
        }
    }

    func testCopiesAndMixedPagesOwnTheirWritesAndCounters() throws {
        for name in ["two-standard-pages", "mixed-raw-standard", "two-cycles"] {
            let doc = try compile(name)
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected(name)["trace"] as! [String])
        }
    }

    func testWrapperHooksAndLocalCallerRunInTheirActualScopes() throws {
        for name in ["wrapper-hooks", "local-caller"] {
            let doc = try compile(name)
            XCTAssertEqual(doc.pages.count, 1)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected(name)["trace"] as! [String])
        }
    }

    func testOneShotPageStylesAreConsumedByTheFirstStandardPage() throws {
        for name in ["once-empty-two-pages", "once-empty-two-cycles", "once-plain-two-pages"] {
            let doc = try compile(name)
            XCTAssertEqual(doc.pages.count, 2)
            let footers = doc.pages.map { $0.runs.filter { $0.role == "footer" }.map(\.text).joined() }
            XCTAssertEqual(footers, name == "once-plain-two-pages" ? ["1", ""] : ["", "2"], name)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected(name)["trace"] as! [String])
        }
    }

    func testMarkSnapshotSurvivesTheDetachedFrameAndCallerReturn() throws {
        let doc = try compile("two-marks")
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OUTER:") }, try expected("two-marks")["trace"] as! [String])
        XCTAssertTrue(doc.pages[0].runs.filter { $0.role == "header" }.map(\.text).joined().contains("RightA"))
        let repeated = try compile("two-mark-pages")
        XCTAssertEqual(repeated.pages.count, 2)
        XCTAssertEqual(repeated.messages.filter { $0.hasPrefix("OUTER:") }, try expected("two-mark-pages")["trace"] as! [String])
        for (page, mark) in zip(repeated.pages, ["RightA", "RightB"]) {
            XCTAssertTrue(page.runs.filter { $0.role == "header" }.map(\.text).joined().contains(mark))
        }
    }

    func testReaderFramePreservesPaperAndFourFractionalMargins() throws {
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let doc = try compile("main", reader: reader)
                let page = try XCTUnwrap(doc.pages.first)
                XCTAssertEqual(page.widthSP, frame.width)
                XCTAssertEqual(page.heightSP, frame.height)
                XCTAssertEqual(page.runs.first?.xSP, frame.physical(frame.left))
                XCTAssertEqual(page.runs.first?.ySP, frame.physical(frame.top + 10 * 65_536))
            }
        }
    }

    func testStandardOutputReturnsItsFollowingBoxToTheNativePageBuilder() throws {
        let document = try compile("negative/returned-material")
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertTrue(document.pages[1].runs.map(\.text).joined().contains("Returned"))
    }

    func testUnsupportedMaterialAndFrameMutationsRemainExplicit() throws {
        let cases = [
            ("recursive-output", "A standard output page must ship its packed page exactly once"),
            ("changed-head", "Changed physical frame commands"),
            ("local-margin", "Changed physical frame or page style"),
            ("nested-box", "A standard physical page requires an ordinary custom output scope"),
            ("invalid-depth", "Returned native column depth at or below -1000pt"),
            ("box-callback", "Box callbacks"),
            ("measured-once-style", "One-shot page style changes inside custom output"),
            ("legacy-mark-footer", "Legacy running marks inside custom standard output"),
            ("preexisting-drawing-command", "Nonstandard drawing commands in custom standard output"),
            ("preexisting-frame-register", "Nonstandard physical frame registers in custom standard output"),
            ("preexisting-zero-skip", "Nonstandard drawing commands in custom standard output")
        ]
        for (name, diagnostic) in cases {
            XCTAssertThrowsError(try compile("negative/" + name), name) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        }
    }
}
