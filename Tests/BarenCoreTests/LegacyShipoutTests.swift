import XCTest
@testable import BarenCore

final class LegacyShipoutTests: XCTestCase {
    private let probe = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\pagestyle{empty}
    """#

    private func compile(_ hook: String = "", _ change: (String) -> String = { $0 }) throws -> PageDocument {
        let source = #"""
        \documentclass{probe}\makeatletter
        \def\capturepage{\afterassignment\isready\global\setbox\@cclv= }
        \def\isready{\ifvoid\@cclv\relax\aftergroup\deliver\else\deliver\fi}
        \def\deliver{\preflight\once\gdef\once{}\sendpage\box\@cclv}
        \def\once{\typeout{first}}
        \def\preflight{%
          \ifvbox\@cclv\typeout{held=\thepage}\fi
          \ifvoid\@cclv\typeout{wrong}\fi
          \ifhbox\@cclv\typeout{wrong}\fi
          \#(hook)}
        \AtBeginDocument{\let\sendpage\shipout\let\shipout\capturepage}
        \AddToHook{shipout/before}{\typeout{before=\thepage}}
        \AddToHook{shipout/after}{\typeout{after=\thepage}}
        \begin{document}
        \noindent A\par\clearpage
        \gdef\once{\typeout{second}}
        \noindent B\par\clearpage
        \noindent C\par\end{document}
        """#
        return try Baren.compile(entry: "main.tex", files: ["probe.cls": probe, "main.tex": change(source)],
                                 fontProfile: .computerModern, engineProfile: .dvi)
    }

    private let prefix = #"\global\setbox\@cclv\vbox{\vbox to0pt{\hbox{X}\vss}\nointerlineskip\box\@cclv}"#

    func testZeroHeightTextPrefixPrecedesTheUnchangedBodyOnEachPage() throws {
        let plain = try compile()
        let layered = try compile(prefix)
        XCTAssertEqual(layered.messages, plain.messages)
        XCTAssertEqual(layered.pages.count, plain.pages.count)
        for (page, original) in zip(layered.pages, plain.pages) {
            XCTAssertEqual(page.runs.map(\.text), ["X"] + original.runs.map(\.text))
            XCTAssertEqual(page.runs.first?.xSP, PageCoordinateOrigin.physicalOneInchSP)
            XCTAssertEqual(page.runs.first?.ySP, PageCoordinateOrigin.physicalOneInchSP + 447_828)
            XCTAssertEqual(page.runs.dropFirst().map(\.xSP), original.runs.map(\.xSP))
            XCTAssertEqual(page.runs.dropFirst().map(\.ySP), original.runs.map(\.ySP))
        }
        _ = try layered.classicDVI()
    }

    func testOffsetPrefixMovesWithThePhysicalOrigin() throws {
        let output = try compile(prefix) {
            $0.replacingOccurrences(of: #"\begin{document}"#, with: #"\hoffset=3pt\voffset=-6pt\begin{document}"#)
        }
        // Coordinates in sp from the LaTeX DVI, including the one-inch origin.
        for page in output.pages {
            XCTAssertEqual(page.runs.first?.xSP, 4_932_895)
            XCTAssertEqual(page.runs.first?.ySP, 4_790_899)
        }
    }

    func testKernelWrapsThePrefixAndBodyInTheirOriginalOrder() throws {
        let hooks = #"\AddToHook{shipout/background}{\put(12,-15){W}}\AddToHook{shipout/foreground}{\put(15,-25){F}}"#
        let result = try compile(prefix) {
            $0.replacingOccurrences(of: #"\begin{document}"#, with: hooks + #"\begin{document}"#)
        }
        XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["WXAF", "WXBF", "WXCF"])
        for page in result.pages {
            XCTAssertEqual(page.paintOrder?.filter { $0.kind == "run" }.map(\.index), [0, 1, 2, 3])
        }
        _ = try result.classicDVI()
    }

    func testMultiplePaintedLegacyWrappersAreUnsupported() {
        XCTAssertThrowsError(try compile(prefix + prefix)) {
            XCTAssertTrue(String(describing: $0).contains("Repeated shipout layer"), String(describing: $0))
        }
    }

    func testCenteredParagraphIsPackedInsideThePrefix() throws {
        let content = #"\let\protect\relax\parbox{72pt}{\centering X\ Y\\Z\par}"#
        let page = try compile(prefix.replacingOccurrences(of: "{X}", with: "{" + content + "}"))
        XCTAssertEqual(page.pages.map { $0.runs.map(\.text).joined() }, ["XYZA", "XYZB", "XYZC"])
        for output in page.pages {
            let runs = output.runs
            XCTAssertEqual(runs.prefix(3).map(\.xSP), [6_494_836, 7_204_810, 6_895_334])
            XCTAssertGreaterThan(try XCTUnwrap(runs.first { $0.text == "Z" }).ySP, try XCTUnwrap(runs.first).ySP)
        }
        _ = try page.classicDVI()
    }

    func testWrapperAndNextUseHooksRunBeforeKernelShipout() throws {
        let result = try compile()
        XCTAssertEqual(result.messages, ["held=1", "first", "before=1", "after=1",
                                         "held=2", "second", "before=2", "after=2",
                                         "held=3", "before=3", "after=3"])
        XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["A", "B", "C"])
    }

    func testEmptyPictureExecutesLocalProgramWithoutMovingThePage() throws {
        let result = try compile(#"""
        \bgroup\unitlength1pt\relax
          \global\setbox\@cclv\vbox{%
            \vbox{\let\protect\relax\pictur@(0,0)(72,-72)\typeout{frame}\endpicture}%
            \nointerlineskip\box\@cclv}%
        \egroup
        """#)
        XCTAssertEqual(result.messages.filter { $0 == "frame" }.count, 3)
        XCTAssertEqual(try result.classicDVI(), try compile().classicDVI())
    }

    func testAftergroupRunsAfterTheKernelHooksAndBeforeThePageStep() throws {
        let result = try compile(#"\aftergroup\observefolio"#) {
            $0.replacingOccurrences(of: #"\begin{document}"#,
                with: #"\def\observefolio{\typeout{group=\thepage}}\begin{document}"#)
        }
        XCTAssertEqual(result.messages, ["held=1", "first", "before=1", "after=1", "group=1",
                                         "held=2", "second", "before=2", "after=2", "group=2",
                                         "held=3", "before=3", "after=3", "group=3"])
    }

    func testRefusesToLoseOrDuplicateMaterial() throws {
        for (action, reason) in [(#"\copy\@cclv"#, "exactly once"), (#"\box0"#, "exactly once"),
                                 (#"\box\@cclv\sendpage\box\@cclv"#, "after the legacy shipout"),
                                 ("", "while reading shipout box")] {
            XCTAssertThrowsError(try compile("") { $0.replacingOccurrences(of: #"\box\@cclv"#, with: action) }) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\($0)")
            }
        }
        for (action, reason) in [
            (#"\setbox0=\copy\@cclv"#, "Direct access"),
            (#"\typeout{\the\ht\@cclv}"#, "Direct access"),
            (#"\global\setbox\@cclv\vbox{}"#, "dropped the original page"),
            (#"\global\setbox\@cclv\vbox{\kern1pt\box\@cclv}"#, "original page dimensions"),
            (#"\global\setbox\@cclv\vbox{\vbox{}\box\@cclv}"#, "without interline glue"),
            (#"\global\setbox\@cclv\vbox{\box\@cclv\kern1pt}"#, "without interline glue"),
            (#"\global\setbox\@cclv\vbox{\vbox to0pt{\hbox{\vrule width1pt height1pt}\vss}\nointerlineskip\box\@cclv}"#, "Painted")
        ] {
            XCTAssertThrowsError(try compile(action), action) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(action) \($0)")
            }
        }
        XCTAssertThrowsError(try compile("") {
            $0.replacingOccurrences(of: #"\aftergroup\deliver"#, with: #"\aftergroup\relax"#)
        }) {
            XCTAssertTrue(String(describing: $0).contains("explicit shipout definition"), "\($0)")
        }
    }
}
