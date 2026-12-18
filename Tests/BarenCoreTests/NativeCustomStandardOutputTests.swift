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

    func testNamedStyleUsesItsLateDefinitionOnlyForTheFirstPhysicalPage() throws {
        func run(_ column: String, definition: String) throws -> PageDocument {
            let src = #"""
            \documentclass{probe}\makeatletter
            \def\ps@notice{\def\@oddhead{H\hfil}\def\@oddfoot{\hfil F\thepage\hfil}}
            \newtoks\SavedOutput\SavedOutput=\output
            \output{\#(column)\setbox0=\copy\@outputbox\@outputpage\setbox\@outputbox=\box0\@outputpage}
            \begin{document}\thispagestyle{notice}\#(definition)
            \noindent A\write16{PFX:w=\thepage}\par\newpage\noindent B
            \newpage\output\SavedOutput\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern).document
        }
        let late = #"\def\ps@notice{\def\@oddhead{L\hfil}\def\@oddfoot{\hfil Z\thepage\hfil}}"#
        for column in [#"\setbox\@outputbox=\box255"#, #"\@makecol"#] {
            let doc = try run(column, definition: late)
            // article.cls, two copies of each column. The first two
            // physical pages share an output group but not a page style.
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["LAZ1", "A2", "B3", "B4"])
            XCTAssertEqual(doc.pages.first?.runs.map(\.xSP), [8_799_519, 8_799_519, 19_740_390, 20_140_888])
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [6_571_295, 8_865_055, 46_220_575, 46_220_575])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:w=1", "PFX:w=2"])
            XCTAssertThrowsError(try run(column, definition: #"\def\ps@notice{\aftergroup\relax}"#)) {
                XCTAssertTrue(String(describing: $0).contains("After-group tokens"), "\($0)")
            }
        }
    }

    func testLateRegularFieldsOnEmptyStyleRespectPhysicalPageBoundaries() throws {
        func run(_ first: String, _ later: String, column: String = #"\@makecol"#, duplex: Bool = false) throws -> PageDocument {
            let setup = duplex ? #"\@twosidetrue"# : ""
            let even = duplex ? #"\def\@evenhead{E\thepage\hfil}\def\@evenfoot{\hfil V\thepage\hfil}"# : ""
            let src = #"""
            \documentclass{probe}\makeatletter\#(setup)\pagestyle{empty}
            \def\ps@notice{\def\@oddhead{L\hfil}\def\@oddfoot{\hfil Z\thepage\hfil}}
            \newtoks\SavedOutput\SavedOutput=\output
            \output{\#(column)\setbox0=\copy\@outputbox\@outputpage\setbox\@outputbox=\box0\@outputpage}
            \begin{document}
            \#(even)\def\@oddhead{H\thepage\hfil}\def\@oddfoot{\hfil R\thepage\hfil}\#(first)
            \noindent A\write16{PFX:w=\thepage}\par\newpage
            \#(later)\noindent B\newpage\output\SavedOutput\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "probe.cls": initial],
                maxPasses: duplex ? 3 : 1, fontProfile: .computerModern).document
        }
        // Two physical actions per output group, compared with article.cls.
        let newFields = #"\def\@oddhead{Q\hfil}\def\@oddfoot{\hfil S\thepage\hfil}"#
        let updated = try run(#"\thispagestyle{notice}"#, newFields)
        XCTAssertEqual(updated.pages.map { $0.runs.map(\.text).joined() }, ["LAZ1", "H2AR2", "QBS3", "QBS4"])
        XCTAssertEqual(updated.pages[1].runs.map(\.xSP), [8_799_519, 9_291_040, 8_799_519, 19_699_430, 20_181_848])
        XCTAssertEqual(updated.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:w=1", "PFX:w=2"])
        let booklet = try run(#"\thispagestyle{notice}"#, newFields, duplex: true)
        XCTAssertEqual(booklet.pages.map { $0.runs.map(\.text).joined() }, ["LAZ1", "E2AV2", "QBS3", "E4BV4"])
        XCTAssertEqual(booklet.pages[3].runs.map(\.xSP), [8_799_519, 9_245_529, 8_799_519, 19_694_878, 20_186_399])
        let blank = try run(#"\thispagestyle{empty}"#, #"\thispagestyle{empty}"#, column: #"\setbox\@outputbox=\box255"#)
        XCTAssertEqual(blank.pages.map { $0.runs.map(\.text).joined() }, ["A", "H2AR2", "B", "H4BR4"])
        let reset = try run(#"\thispagestyle{plain}"#, #"\pagestyle{empty}"#)
        XCTAssertEqual(reset.pages.map { $0.runs.map(\.text).joined() }, ["A1", "H2AR2", "B", "B"])
        XCTAssertThrowsError(try run("", #"\def\@oddfoot{\missingfooter}"#)) {
            XCTAssertTrue(String(describing: $0).contains("missingfooter"), "\($0)")
        }
    }

    func testRawShipoutLeavesAStylePendingForTheNextStandardPage() throws {
        for (action, before, expected) in [
            (#"\shipout\box255"#, #"\output\SavedOutput"#, ["LAZ1", "B2", "C3"]),
            (#"\global\output\SavedOutput\shipout\box255"#, "", ["A", "LBZ1", "C2"]),
            (#"\global\output\SavedOutput\shipout\copy255\shipout\box255"#, "", ["A", "A", "LBZ1", "C2"])
        ] {
            let src = #"""
            \documentclass{probe}\makeatletter
            \def\ps@notice{\def\@oddhead{L\hfil}\def\@oddfoot{\hfil Z\thepage\hfil}}
            \newtoks\SavedOutput\SavedOutput=\output
            \output{\#(action)}
            \begin{document}\thispagestyle{notice}\#(before)
            \noindent A\newpage\noindent B\newpage\noindent C
            \newpage\output\SavedOutput\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern).document
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, expected)
        }
    }

    func testTwelvePointPreprintSizeUsesTheDeclaredBaselineAndRejectsExtraWork() throws {
        let normal = #"""
        \def\normalsize{%
          \@setfontsize\normalsize\@xiipt{14pt}%
          \abovedisplayskip 12\p@ \@plus3\p@ \@minus7\p@
          \belowdisplayskip \abovedisplayskip
          \abovedisplayshortskip \z@ plus3\p@
          \belowdisplayshortskip 6.5\p@ \@plus3.5\p@ \@minus3\p@
          \let\@listi\@listI}
        """#
        func run(_ definition: String, robust: Bool) throws -> PageDocument {
            let base = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize"#
            XCTAssertTrue(initial.hasPrefix(base))
            let cls = initial.replacingOccurrences(of: base,
                with: definition + #"\normalsize"# + (robust ? #"\MakeRobust\normalsize"# : ""))
            let src = #"""
            \documentclass{probe}\makeatletter
            \def\ps@badge{\def\@oddhead{H\hfil}\def\@oddfoot{\hfil\thepage\hfil}}
            \newtoks\SavedOutput\SavedOutput=\output\output{\@makecol\@outputpage}
            \begin{document}\thispagestyle{badge}
            \noindent A\par\noindent B\newpage\noindent C\newpage\output\SavedOutput\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "probe.cls": cls],
                maxPasses: 1, fontProfile: .computerModern).document
        }
        for robust in [false, true] {
            let doc = try run(normal, robust: robust)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["HAB1", "C2"])
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [6_571_295, 8_865_055, 9_782_559, 46_220_575])
            XCTAssertEqual(Set(doc.pages.flatMap(\.runs).map(\.sizeSP)), [12 * 65_536])
            XCTAssertThrowsError(try run(#"\def\@xiipt{11}"# + normal, robust: robust)) {
                XCTAssertTrue(String(describing: $0).contains("redefined @xiipt"), "\($0)")
            }
            let changed = normal.dropLast() + #"\typeout{Changed}}"#
            XCTAssertThrowsError(try run(String(changed), robust: robust)) {
                XCTAssertTrue(String(describing: $0).contains("redefined normalsize"), "\($0)")
            }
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
