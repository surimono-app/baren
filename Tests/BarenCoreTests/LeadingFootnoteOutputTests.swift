import XCTest
@testable import BarenCore

// Keep the original XCTest identifiers. Run with swift test --filter BottomFloatDepthTests.
extension BottomFloatDepthTests {
    func testNewpageWaitsForTheFirstBoxAfterLeadingInsertions() throws {
        // TeX discards the vfil and penalty while the page has only
        // an insertion. The note and its write stay on the first page.
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            for command in [#"\newpage"#, #"\newpage\newpage"#, #"\vskip8pt\kern1pt\newpage"#] {
                let doc = try compile(#"""
                \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
                \#(command)\typeout{PFX:cut=\thepage/\number\pagetotal/\number\pagegoal}
                \noindent Z\write16{PFX:Z=\thepage}\par\newpage\noindent V\par
                """#, profile: profile)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ZNg", "V"], command)
                XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [16_674_763, 17_646_879, 17_646_879], command)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                    ["PFX:cut=1/0/8337637", "PFX:Z=1", "PFX:Ng=1"], command)
            }
        }
    }

    func testClearpageAfterDiscardedNewpageStillDeliversTheNoteOnce() throws {
        for command in [#"\clearpage"#, #"\newpage\clearpage"#, #"\cleardoublepage"#] {
            let doc = try compile(#"""
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \#(command)\typeout{PFX:cut=\thepage/\number\pagetotal/\number\pagegoal}
            \noindent Z\write16{PFX:Z=\thepage}\par
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "Z"], command)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                ["PFX:Ng=1", "PFX:cut=2/0/1073741823", "PFX:Z=2"], command)
        }
    }

    func testClearpageWrapsBox255BeforePackingALeadingNote() throws {
        // Read back the nested vbox without consuming the actual box 255.
        // The empty clearpage write precedes topskip and an empty vbox.
        let doc = try compile(#"""
        \makeatletter\newbox\saved\newbox\bodybox
        \let\original\@makecol\def\@makecol{%
          \typeout{PFX:make=\thepage/\number\outputpenalty/\number\pagetotal/\number\pagegoal/\number\pageshrink}%
          \typeout{PFX:box=\number\wd255/\number\ht255/\number\dp255}%
          \setbox\saved=\vbox{\unvcopy255\relax
            \edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:tail=\tail}%
            \unskip\edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:under=\tail}%
            \setbox\bodybox=\lastbox\relax
            \typeout{PFX:inner=\number\wd\bodybox/\number\ht\bodybox/\number\dp\bodybox}%
            \ifvbox\bodybox
              \setbox0=\vbox{\unvcopy\bodybox\relax
                \edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:child=\tail}%
                \setbox2=\lastbox\relax\edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:top=\tail}%
                \unskip\edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:prefix=\tail}}%
            \fi}%
          \original}\makeatother
        \insert\footins{\hbox{Ng}}\clearpage\noindent Z\par
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "Z"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) }, [[17_716_056, 17_716_056], [17_646_879]])
        XCTAssertEqual(doc.pages.first?.rules.map(\.ySP), [17_071_620])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:make=1/-10001/655360/8337637/65536", "PFX:box=0/8337637/0",
            "PFX:tail=11/0.0pt plus 1.0fil", "PFX:under=2/0.0pt",
            "PFX:inner=0/8337637/0", "PFX:child=2/0.0pt",
            "PFX:top=11/10.0pt", "PFX:prefix=9/0.0pt",
            "PFX:make=2/-10000/655360/9437184/0", "PFX:box=11796480/9437184/0",
            "PFX:tail=11/0.0pt plus 1.0fil", "PFX:under=1/0.0pt", "PFX:inner=11796480/447828/0"
        ])
    }

    func testClearpageSuppliesARealFirstBoxBelowAFullWidthHeading() throws {
        // ltoutput.dtx inserts an empty hbox before ejecting either column.
        // The same insertion with a standalone newpage still waits for text.
        let note = #"\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}"#
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            for right in [false, true] {
                let prefix = #"\twocolumn[H]"# + (right ? #"\noindent A\par\newpage"# : "")
                let clear = right ? #"\cleardoublepage"# : #"\clearpage"#
                let doc = try compile(prefix + note + clear + #"\noindent Z\par"#, profile: profile)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [right ? "HANg" : "HNg", "Z"])
                let page = try XCTUnwrap(doc.pages.first)
                XCTAssertEqual(page.runs.suffix(2).map(\.ySP), [17_646_879, 17_646_879])
                XCTAssertEqual(page.rules.first?.xSP, right ? 15_025_439 : 8_799_519)
                XCTAssertEqual(page.rules.first?.ySP, 17_002_443)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:Ng=1"])
            }
            let held = try compile(#"\twocolumn[H]"# + note + #"\newpage\noindent Z\par"#, profile: profile)
            let direct = try compile(#"\twocolumn[H]"# + note + #"\noindent Z\par"#, profile: profile)
            XCTAssertEqual(held.pages.map { $0.runs.map(\.ySP) }, direct.pages.map { $0.runs.map(\.ySP) })
            XCTAssertEqual(held.pages.map { $0.rules.map(\.ySP) }, direct.pages.map { $0.rules.map(\.ySP) })
            XCTAssertEqual(held.pages.map { $0.runs.map(\.text).joined() }, ["HZNg"])
            XCTAssertEqual(held.pages.first?.runs.map(\.ySP), [8_657_523, 16_674_763, 17_646_879, 17_646_879])
        }
    }

    func testHeadingBoxDependsOnVerticalModeAndCurrentTopskip() throws {
        let heading = #"\twocolumn[H]"#
        let note = #"\insert\footins{\hbox{Ng}}"#
        let suffix = #"\clearpage\noindent Z\par"#
        for (skip, end, y) in [
            ("0pt", "", Int64(17_716_056)), ("-1pt", "", 17_716_056),
            ("1sp", "", 17_646_879), ("10pt", #"\vskip288pt\relax"#, 17_646_879),
            ("10pt", #"\noindent"#, 17_716_056)
        ] {
            let doc = try compile(heading + #"\topskip=\#(skip)\relax"# + note + end + suffix)
            XCTAssertEqual(doc.pages.first?.runs.last?.ySP, y, skip + end)
        }
        let lines = #"\noindent A\par\newpage\noindent B\par\newpage"#
        let next = try compile(heading + lines + note + suffix)
        XCTAssertEqual(next.pages.map { $0.runs.map(\.text).joined() }, ["HAB", "Ng", "Z"])
        XCTAssertEqual(next.pages.dropFirst().first?.runs.last?.ySP, 17_716_056)
    }

    func testHeadingClearAlsoPrecedesAColumnSwitch() throws {
        for mode in [#"\onecolumn"#, #"\twocolumn"#, #"\twocolumn[U]"#] {
            let doc = try compile(#"\twocolumn[H]\insert\footins{\hbox{Ng}}"# + mode + #"\noindent Z\par"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["HNg", mode.hasSuffix("[U]") ? "UZ" : "Z"])
            XCTAssertEqual(doc.pages.first?.runs.suffix(2).map(\.ySP), [17_646_879, 17_646_879])
        }
    }

    func testCustomOutputCannotSkipAHeldInsertionUnderAHeading() throws {
        XCTAssertThrowsError(try compile(#"""
        \twocolumn[H]\output={\shipout\box255}\holdinginserts=1\relax
        \insert\footins{\hbox{Ng}}\clearpage\noindent Z\par
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("floating material or insertions"), "\(error)")
        }
    }

    func testARealPartnerClosesTheLeftOrRightLeadingInsertion() throws {
        for right in [false, true] {
            let prefix = right ? #"\noindent A\par\newpage"# : ""
            let doc = try compile(#"\twocolumn "# + prefix
                + #"\insert\footins{\hbox{Ng\write16{NOTE=\thepage}}}\clearpage\noindent Z\par"#,
                pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [right ? "ANg" : "Ng", "Z"])
            XCTAssertEqual(doc.pages.first?.rules.first?.xSP, right ? 15_025_439 : 8_799_519)
            XCTAssertEqual(doc.pages.first?.rules.first?.ySP, 17_002_429)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NOTE=") }, ["NOTE=1"])
        }
    }

    func testClearpageChecksTopskipShrinkBeforeItExposesAnEmptyVBox() throws {
        XCTAssertThrowsError(try compile(#"\topskip=10pt minus1fil\insert\footins{\hbox{Ng}}\clearpage"#)) {
            XCTAssertTrue(String(describing: $0).contains("Infinite glue shrinkage"), String(describing: $0))
        }
    }

    func testLeadingNoteDoesNotHideARealBoxOrRule() throws {
        for material in [#"\hbox{}"#, #"\hrule height0pt width0pt"#, #"\vspace*{3pt}"#] {
            let doc = try compile(#"\insert\footins{\hbox{Ng}}"# + material + #"\newpage\noindent Z\par"#,
                                  pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "Z"], material)
        }
        let note = #"\insert\footins{\hbox{Ng}}"#
        let body = #"\noindent Z\par"#
        let initial = try compile(note + body, pageSetup: #"\raggedbottom"#)
        let discarded = try compile(note + #"\vskip8pt\kern1pt\newpage "# + body, pageSetup: #"\raggedbottom"#)
        XCTAssertEqual(initial.pages.first?.runs.first?.ySP, 8_865_055)
        XCTAssertEqual(discarded.pages.map { $0.runs.map(\.ySP) }, initial.pages.map { $0.runs.map(\.ySP) })
    }

    func testDeferredFloatAndWrappedPageOutputPreserveTheLeadingFootnote() throws {
        let doc = try compile(#"""
        \makeatletter\let\original\@opcol\def\@opcol{\typeout{PFX:sheet=\thepage}\original}\makeatother
        \begin{figure}[p]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
        \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}\newpage\clearpage
        \noindent Z\write16{PFX:Z=\thepage}\par
        """#, pageSetup: #"\raggedbottom"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "T", "Z"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:sheet=1", "PFX:Ng=1", "PFX:sheet=2", "PFX:T=2", "PFX:sheet=3", "PFX:Z=3"])
    }

    func testLeadingNoteAtTheEndOrBeforeAColumnSwitchShipsOnlyOnce() throws {
        for builtin in [true, false] {
            let end = try compile(#"\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}\newpage"#, builtin: builtin)
            XCTAssertEqual(end.pages.map { $0.runs.map(\.text).joined() }, ["Ng"])
            XCTAssertEqual(end.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:Ng=1"])
        }
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"\insert\footins{\hbox{Ng}}\newpage\twocolumn\noindent Z\par"#, profile: profile)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "Z"])
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [17_716_056, 17_716_056])
        }
    }

    func testCustomClearCannotSilentlyConsumeAnInsertionAsAnEmptyPage() throws {
        XCTAssertThrowsError(try compile(#"""
        \makeatletter\let\oldstart\@startcolumn\def\@startcolumn{\oldstart}\makeatother
        \insert\footins{\hbox{Ng}}\clearpage\noindent Z
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("floating material or insertions"), String(describing: $0))
        }
    }

    func testClearpageKeepsASingleTopFloatAboveTheLeadingNote() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \begin{figure}[t]\hbox{F\write16{PFX:F=\thepage}}\end{figure}
            \clearpage\noindent Z\par
            """#, profile: profile)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["FNg", "Z"])
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [8_919_667, 17_650_520, 17_650_520])
            XCTAssertEqual(doc.pages.first?.rules.map(\.ySP), [17_006_084])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:F=1", "PFX:Ng=1"])
        }
    }

    func testClearpageRetainsBothMarginFloatsAndWritesAroundALeadingNote() throws {
        // LaTeX 2024-11-01 PL2. There is no text box on page one.
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
            \begin{figure}[b]\noindent U\write16{PFX:U=\thepage}\par\end{figure}
            \typeout{PFX:lead=\thepage/\number\pagetotal/\number\pagegoal}
            \clearpage\noindent Z\write16{PFX:Z=\thepage}\par
            """#, profile: profile)
            let japanese = profile.isJapanese
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [japanese ? "TUNg" : "TNgU", "Z"])
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.runs.map(\.ySP), japanese
                           ? [8_919_667, 16_719_667, 17_646_879, 17_646_879]
                           : [8_919_667, 16_547_332, 16_547_332, 17_712_415])
            XCTAssertEqual(page.rules.map(\.ySP), [japanese ? 17_002_443 : 15_902_896])
            let writes = japanese ? ["PFX:U=1", "PFX:Ng=1"] : ["PFX:Ng=1", "PFX:U=1"]
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:lead=1/0/6131261", "PFX:T=1"] + writes + ["PFX:Z=2"])
        }
    }

    func testReservedColumnGoalSurvivesDiscardedNewpageBeforeTheFirstLine() throws {
        let doc = try compile(#"""
        \begin{figure}[t]\noindent T\par\end{figure}
        \insert\footins{\hbox{Ng}}
        \typeout{PFX:before=\number\pagegoal}
        \newpage\typeout{PFX:after=\number\pagegoal}
        \noindent Z\par
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:before=7234449", "PFX:after=7234449"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["TZNg"])
    }

    func testReinsertedFootnoteReadsItsSkipAtClearAndReservesItOnce() throws {
        let small = #"\skip\footins=2pt plus4pt minus2pt\relax"#
        let big = #"\skip\footins=35pt plus5pt minus4pt\relax"#
        let heading = #"\holdinginserts=1\relax\insert\footins{\hbox{Ng}}"#
        let read = #"\typeout{PFX:cut=\number\pagegoal/\number\pageshrink}"#
        let text = #"\holdinginserts=0\relax\noindent Z\par\vskip90pt\noindent E\par"#
        for (actions, goal, pages, noteY) in [
            (big + #"\clearpage"#, "6568165/262144", ["ZNg", "E"], Int64(11_606_643)),
            (#"\clearpage"# + big, "8337637/65536", ["ZENg"], 18_029_171),
            ("{" + big + #"\clearpage}"#, "6568165/262144", ["ZNg", "E"], 9_837_171),
            (small + #"\clearpage"# + big + #"\clearpage"#, "6568165/262144", ["ZNg", "E"], 11_606_643),
            (big + #"\clearpage"# + small + #"\clearpage"#, "8730853/131072", ["ZENg"], 17_646_717)
        ] {
            let doc = try compile(heading + actions + read + text, pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:cut=" + goal], actions)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, actions)
            XCTAssertEqual(doc.pages.first?.runs.last?.ySP, noteY, actions)
        }
        let pair = try compile(heading + #"\insert\footins{\hbox{My}}"# + big + #"\clearpage"# + read + text,
                               pageSetup: #"\raggedbottom"#)
        XCTAssertEqual(pair.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:cut=5992906/262144"])
        XCTAssertEqual(pair.pages.map { $0.runs.map(\.text).joined() }, ["ZNgMy", "E"])
    }
}
