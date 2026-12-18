import XCTest
@testable import BarenCore

// Keep the original XCTest identifiers. Run with swift test --filter BottomFloatDepthTests.
extension BottomFloatDepthTests {
    func testHeldInsertionsCheckTheNewClassAndLimitAtReadmission() throws {
        let rejected = "A redefined, scaled or occupied held footnote register is unsupported"
        for (change, reason) in [
            (#"\count\footins=900"#, rejected),
            (#"\dimen\footins=1pt"#, "Footnote insertion requires splitting or deferral to another column"),
            (#"\setbox\footins=\vbox{\hbox{T}}"#, rejected)
        ] {
            let body = #"\holdinginserts=1\relax\insert\footins{\hbox{Ng}}"# + change
                + #"\clearpage\holdinginserts=0\relax Z"#
            XCTAssertThrowsError(try compile(body), change) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, reason, "\(change) \($0)")
            }
        }
        let doc = try compile(#"\holdinginserts=1\relax\insert\footins{\hbox{Ng}}"#
            + #"\dimen\footins=2in\clearpage\holdinginserts=0\relax Z"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ZNg"])
    }

    func testHeldInsertionsAndMarksReturnAfterFloatOnlyClear() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \holdinginserts=1\relax
            \write16{PFX:pre=\thepage}\mark{A}
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \write16{PFX:post=\thepage}\mark{B}
            \begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
            \begin{figure}[b]\noindent U\write16{PFX:U=\thepage}\par\end{figure}
            \clearpage\typeout{PFX:one=\thepage/\number\pagegoal/\topmark/\firstmark/\botmark}
            \clearpage\typeout{PFX:two=\thepage/\number\pagegoal/\topmark/\firstmark/\botmark}
            \holdinginserts=0\relax\noindent Z\write16{PFX:Z=\thepage}\par
            """#, profile: profile, pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["TU", "ZNg"])
            XCTAssertEqual(doc.pages.map { $0.rules.count }, [0, 1])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:T=1", "PFX:U=1", "PFX:one=2/8337637/B/A/B", "PFX:two=2/8337637/B/A/B",
                            "PFX:pre=2", "PFX:post=2", "PFX:Z=2", "PFX:Ng=2"])
        }
    }

    func testHoldingIsReadAtOutputTimeAndDoesNotCreateAnEmptyPage() throws {
        let source = #"""
        \mark{A}\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}\mark{B}
        \holdinginserts=1\relax\clearpage
        \typeout{PFX:cut=\thepage/\number\pagetotal/\number\pagegoal/\topmark/\firstmark/\botmark}
        """#
        let released = try compile(source + #"\holdinginserts=0\relax\noindent Z\par"#)
        XCTAssertEqual(released.pages.map { $0.runs.map(\.text).joined() }, ["ZNg"])
        XCTAssertEqual(released.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:cut=1/0/8337637//A/B", "PFX:Ng=1"])
        let terminal = try compile(#"\write16{PFX:pre=\thepage}"# + source)
        XCTAssertTrue(terminal.pages.isEmpty)
        XCTAssertEqual(terminal.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:cut=1/0/8337637//A/B"])
    }

    func testReleasingMultipleHeldInsertionsPreservesOrderAndReservesOneSkip() throws {
        let doc = try compile(#"""
        \holdinginserts=2\relax\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
        \write16{PFX:post=\thepage}\insert\footins{\hbox{My\write16{PFX:My=\thepage}}}
        \begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
        \clearpage\typeout{PFX:cut=\thepage/\number\pagegoal}
        \holdinginserts=0\relax\noindent Z\write16{PFX:Z=\thepage}\par
        """#, pageSetup: #"\raggedbottom"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["T", "ZNgMy"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:T=1", "PFX:cut=2/7762378", "PFX:post=2", "PFX:Z=2", "PFX:Ng=2", "PFX:My=2"])
    }

    func testHeldMaterialBelongsToTheColumnThatCompletesTheSheet() throws {
        // \@doclearpage fills a lone left column with a real empty
        // right box. A pair already completed by a float needs no partner.
        for (prior, figure, output, released) in [
            (false, false, ["ZNg"], true), (false, true, ["T", "Z"], false),
            (true, false, ["X", "Z"], false), (true, true, ["XT", "ZNg"], true)
        ] {
            let earlier = prior ? #"\noindent X\par\newpage"# : ""
            let top = figure ? #"\begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}"# : ""
            let document = try compile(#"""
            \twocolumn\#(earlier)\holdinginserts=1\relax
            \write16{PFX:pre=\thepage}\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \#(top)\clearpage\typeout{PFX:cut=\thepage/\number\pagegoal}
            \holdinginserts=0\relax\noindent Z\write16{PFX:Z=\thepage}\par
            """#, pageSetup: #"\raggedbottom"#)
            let page = prior || figure ? "2" : "1"
            var writes = figure ? ["PFX:T=1"] : []
            if released {
                writes += ["PFX:cut=\(page)/8337637", "PFX:pre=\(page)", "PFX:Z=\(page)", "PFX:Ng=\(page)"]
            } else {
                writes += ["PFX:pre=1", "PFX:cut=2/1073741823", "PFX:Z=2"]
            }
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, output)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") }, writes)
        }
    }

    func testFullWidthHeadingSuppliesTheFirstBoxEvenWhileHolding() throws {
        for (place, x, y) in [("t", Int64(8_799_519), Int64(9_105_351)), ("p", 15_025_439, 13_376_115)] {
            let doc = try compile(#"""
            \twocolumn[\hbox{H}]\holdinginserts=1\relax
            \write16{PFX:pre=\thepage}\insert\footins{\hbox{Ng}}
            \begin{figure}[\#(place)]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
            \clearpage\holdinginserts=0\relax\noindent Z\par
            """#, pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["HT", "Z"])
            let figure = try XCTUnwrap(doc.pages.first?.runs.last)
            XCTAssertEqual(figure.xSP, x)
            XCTAssertEqual(figure.ySP, y)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           place == "t" ? ["PFX:T=1", "PFX:pre=1"] : ["PFX:pre=1", "PFX:T=1"])
        }
    }

    func testInnerClearAfterHeldRightColumnAdvancesMarksOnAnOddPage() throws {
        let doc = try compile(#"""
        \noindent R\par\clearpage\twocolumn\noindent X\par\newpage
        \holdinginserts=1\relax\mark{A}\insert\footins{\hbox{Ng}}\mark{B}
        \cleardoublepage\typeout{PFX:cut=\thepage/\topmark/\firstmark/\botmark}
        \holdinginserts=0\relax\noindent Z\par
        """#, pageSetup: #"\makeatletter\@twosidetrue\makeatother\raggedbottom"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["R", "X", "Z"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:cut=3/B/B/B"])
    }

    func testHeldVerticalPrefixSurvivesThroughTheFirstRealDestination() throws {
        let doc = try compile(#"""
        \holdinginserts=1\relax\pdfdest name{prefix}xyz\relax
        \insert\footins{\hbox{Ng}}\pdfdest name{after}xyz\relax
        \begin{figure}[t]\noindent T\par\end{figure}
        \clearpage\holdinginserts=0\relax\noindent Z\par
        """#, profile: .pdfTeX)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["T", "ZNg"])
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [[], ["prefix", "after"]])
    }

    func testEmptyVersoConsumesHeldWritesWhileTheNoteIsStillHeld() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \holdinginserts=1\relax\write16{PFX:pre=\thepage}
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
            \cleardoublepage\holdinginserts=0\relax\noindent Z\write16{PFX:Z=\thepage}\par
            """#, profile: profile, pageSetup: #"\makeatletter\@twosidetrue\makeatother\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["T", "", "Z"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:T=1", "PFX:pre=2", "PFX:Z=3"])
        }
    }

    func testHoldingDoesNotBypassOutputLoopLimit() throws {
        XCTAssertThrowsError(try compile(#"""
        \holdinginserts=1\relax\insert\footins{\hbox{Ng}}
        \deadcycles=0\maxdeadcycles=2\clearpage\clearpage\clearpage Z
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("2 consecutive dead cycles"), String(describing: $0))
        }
    }
}
