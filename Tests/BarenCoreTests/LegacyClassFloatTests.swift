import XCTest
@testable import BarenCore

final class LegacyClassFloatTests: XCTestCase {
    private let quotaEngines: [BarenEngineProfile] = [.standard, .dvi, .pdfTeX, .pTeX, .upTeX]

    private func compile(_ body: String, engine: BarenEngineProfile = .standard) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{floatprobe}\pagestyle{empty}\makeatletter\begin{document}"# +
                body + #"\end{document}"#,
            "floatprobe.cls": #"""
            \ProvidesClass{floatprobe}
            \textwidth=200pt\textheight=300pt\onecolumn
            \def\normalsize{\fontsize{10pt}{12pt}\selectfont}
            \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{htbp}\def\ext@figure{lof}
            \newenvironment{figure}{\@float{figure}}{\end@float}
            \newenvironment{figure*}{\@dblfloat{figure}}{\end@dblfloat}
            """#
        ], fontProfile: .computerModern, engineProfile: engine)
    }

    func testClassMayPromoteADeferredHereFloatInsideAnOutputBox() throws {
        // The type occupies the high bits. Only h and !h gain t; neither
        // the local scratch count nor its warning prefix escapes the box.
        for (placement, during, flags, prefix) in [
            (1, 17, 35, "!"), (17, 17, 51, ""), (3, 3, 35, nil),
            (19, 19, 51, nil), (18, 18, 50, nil), (24, 24, 56, nil)
        ] as [(Int, Int, Int, String?)] {
            let doc = try compile(#"""
            \chardef\@currbox=47 \count47=\#(32 + placement)\relax
            \@fpstype=27 \def\reserved@a{Z}%
            \def\@latex@warning@no@line#1{\typeout{PFX:warning:\reserved@a:\the\count47}}%
            \setbox4\vbox{\@setfloattypecounts\@resethfps
              \typeout{PFX:during:\the\@fpstype:\the\count47}}%
            \typeout{PFX:after:\the\@fpstype:\the\count47:\reserved@a}\noindent A
            """#)
            var expected = prefix.map { ["PFX:warning:\($0):\(flags)"] } ?? []
            expected += ["PFX:during:\(during):\(flags)", "PFX:after:27:\(flags):Z"]
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, expected, "\(placement)")
        }
    }

    func testDeferredHereWarningWithAMSTextChoiceGuard() throws {
        let setup = #"""
        \newif\iffirstchoice@ \let\m@gobble\@empty
        \expandafter\let\csname m@gobble4\endcsname\@gobblefour
        \toks@{\csname m@gobble\iffirstchoice@\else 4\fi\endcsname\protect}
        \edef\GenericWarning{\the\toks@\expandafter\noexpand\csname GenericWarning \endcsname}
        """#
        let body = #"""
        \noindent A\par\global\@colroom=1pt\global\@topnum=0\relax
        \begin{figure}[!h]\noindent F\end{figure}
        \noindent B
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let regular = try compile(body, engine: engine).messages.filter { $0.contains("float specifier") }
            XCTAssertEqual(regular, ["LaTeX Warning: `!h' float specifier changed to `!ht'"])
            for enabled in [true, false] {
                let choice = enabled ? #"\firstchoice@true"# : #"\firstchoice@false"#
                let doc = try compile(setup + choice + body, engine: engine)
                XCTAssertEqual(doc.messages.filter { $0.contains("float specifier") }, enabled ? regular : [])
                XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined().filter { $0 == "F" }, "F")
            }
        }
        let local = try compile(setup + #"""
        \firstchoice@true
        \noindent A\par\global\@colroom=1pt\global\@topnum=0\relax
        {\firstchoice@false\begin{figure}[!h]\noindent F\end{figure}}
        \iffirstchoice@\typeout{PFX:restored}\fi\noindent B
        """#)
        XCTAssertFalse(local.messages.contains { $0.contains("float specifier") })
        XCTAssertTrue(local.messages.contains("PFX:restored"))
        let worker = #"\expandafter\def\csname GenericWarning \endcsname#1#2{}"#
        XCTAssertThrowsError(try compile(worker + body)) {
            XCTAssertTrue(String(describing: $0).contains("Changed GenericWarning"), "\($0)")
        }
        for change in [#"\def\m@gobble{bad}"#, worker] {
            XCTAssertThrowsError(try compile(setup + #"\firstchoice@true"# + change + body)) {
                XCTAssertTrue(String(describing: $0).contains("Changed GenericWarning"), "\($0)")
            }
        }
    }

    func testNativeDeferralDoesNotSkipAChangedPlacementHelper() throws {
        for (placement, name) in [("h", "@resethfps"), ("t", "@resethfps"),
                                  ("h", "@latex@warning@no@line"), ("!h", "@latex@warning"),
                                  ("h", "GenericWarning")] {
            XCTAssertThrowsError(try compile(#"""
            \expandafter\def\csname \#(name)\endcsname{\typeout{PFX:changed}}%
            \noindent A\par\global\@colroom=1pt\global\@topnum=0\relax
            \begin{figure}[\#(placement)]\noindent F\end{figure}
            \noindent B
            """#)) {
                XCTAssertTrue(String(describing: $0).contains("Changed \(name)"), "\($0)")
            }
        }
    }

    func testDeferredTopFloatDoesNotConsultTheHereWarning() throws {
        let doc = try compile(#"""
        \def\@latex@warning@no@line#1{\typeout{PFX:changed}}%
        \noindent A\par\global\@colroom=1pt\global\@topnum=0\relax
        \begin{figure}[t]\noindent F\end{figure}
        \noindent B
        """#)
        XCTAssertFalse(doc.messages.contains("PFX:changed"))
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined().filter { $0 == "F" }, "F")
    }

    func testInTextFloatConsumesTheHeldKernOnceBeforeReturningToVerticalMode() throws {
        // latex and pdflatex, 10pt article. The first \par contributes only
        // the first kern and the previous box's depth. The float consumes
        // the remainder; the following penalty must not contribute it again.
        let doc = try compile(#"""
        \intextsep=12pt plus2pt minus2pt\parskip=0pt plus1pt
        \def\spot#1{\typeout{PFX:#1-\number\pagetotal/\number\pageshrink}}
        \noindent\vrule width6pt height10pt depth3pt\par
        \kern5pt\kern-3pt\relax\par\spot{a}
        \begin{figure}[h]\noindent F\end{figure}\par\spot{b}
        \penalty10000\spot{c}\noindent X\par
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:a-1179648/0", "PFX:b-3003732/262144", "PFX:c-3003732/262144"
        ])
    }

    func testClassOwnedCurrentQueueShipsTheBodyOnlyOnDemand() throws {
        // article (latex and pdflatex): the class owns the current list
        // before the inline adjustment runs. No stock placement occurs.
        let doc = try compile(#"""
        \newtoks\SavedOutput\SavedOutput=\output
        \def\end@float{\@endfloatbox\@largefloatcheck\@cons\@currlist\@currbox
          \typeout{PFX:queued:\number\ht\@currbox}%
          \vadjust{\mark{N}\penalty-10019 }\@Esphack}
        \output{\typeout{PFX:o:\number\outputpenalty:\topmark/\firstmark/\botmark}%
          \shipout\box255\ifnum\outputpenalty=-10019\relax
          \@next\@currbox\@currlist
            {\typeout{PFX:shipped:\number\ht\@currbox/\number\count\@currbox}%
             \shipout\box\@currbox\@cons\@freelist\@currbox}{\typeout{PFX:missing}}\fi}
        \noindent A\begin{figure}[ht]\noindent F\write16{PFX:write}\end{figure}B\par
        \noindent C\par\newpage\output\SavedOutput
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "F", "C"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:queued:447828", "PFX:o:-10019:/N/N", "PFX:shipped:447828/51", "PFX:write",
            "PFX:o:-10000:N/N/N"
        ])
    }

    private func classQueue(_ operation: String, body: String = #"\noindent A\entry{F}B\par"#) throws -> PageDocument {
        try compile(#"""
        \newtoks\SavedOutput\SavedOutput=\output
        \def\entry#1{\begin{figure}[ht]\noindent #1\write16{PFX:#1}\end{figure}}
        \def\end@float{\@endfloatbox\@largefloatcheck\@cons\@currlist\@currbox
          \vadjust{\setbox0\vbox to1986sp{\vfil}\nointerlineskip\copy0\penalty-10019 }\@Esphack}
        \output{\shipout\box255\ifnum\outputpenalty=-10019\relax
          \@next\@currbox\@currlist{\#(operation)}{\errmessage{unexpected empty list}}\fi}
        \#(body)\noindent K\par\newpage\output\SavedOutput
        """#)
    }

    func testClassOwnedQueueKeepsRegisterAndWriteOrder() throws {
        let document = try classQueue(#"\shipout\box\@currbox\@cons\@freelist\@currbox"#,
                                      body: #"\noindent A \entry{F}\entry{G} B\par"#)
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["AB", "F", "", "G", "K"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:F", "PFX:G"])
        let copy = try classQueue(#"\shipout\copy\@currbox\shipout\box\@currbox\@cons\@freelist\@currbox"#)
        XCTAssertEqual(copy.pages.map { $0.runs.map(\.text).joined() }, ["AB", "F", "F", "K"])
        XCTAssertEqual(copy.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:F", "PFX:F"])
    }

    func testReleasedClassQueueDoesNotFreezeLaterAllocation() throws {
        // The article kernel can extend or rotate the free list after
        // this output routine has shipped and released the last entry.
        let ship = #"\shipout\box\@currbox\@cons\@freelist\@currbox"#
        for extra in [#"\extrafloats{1}"#, #"\@next\@currbox\@freelist{\@cons\@freelist\@currbox}{}"#] {
            let doc = try classQueue(ship, body: #"\noindent A\entry{F}B\par"# + extra)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "F", "K"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:F"])
        }
        let pair = try classQueue(ship, body: #"\noindent A\entry{F}\entry{G}B\par\extrafloats{2}"#)
        XCTAssertEqual(pair.pages.map { $0.runs.map(\.text).joined() }, ["AB", "F", "", "G", "K"])
        XCTAssertEqual(pair.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:F", "PFX:G"])
    }

    func testClassQueueWithOutstandingReleaseStaysLiveAfterOutput() throws {
        let hold = #"\shipout\box\@currbox\xdef\held{\@currbox}"#
        let valid = try classQueue(hold, body: #"\noindent A\entry{F}B\par\@cons\@freelist\held"#)
        XCTAssertEqual(valid.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:F"])
        XCTAssertThrowsError(try classQueue(hold, body: #"\noindent A\entry{F}B\par\extrafloats{1}"#)) {
            XCTAssertTrue(String(describing: $0).contains("class float"), "\($0)")
        }
    }

    func testClassOwnedQueueRequiresTheActualBoxAndItsRelease() throws {
        for operation in [
            #"\setbox0\box\@currbox\@cons\@freelist\@currbox"#,
            #"\setbox\@currbox\hbox{wrong}\shipout\box\@currbox\@cons\@freelist\@currbox"#,
            #"\shipout\box\@currbox"#,
            #"\shipout\box\@currbox\gdef\@freelist{}\@cons\@freelist\@currbox"#,
            #"\shipout\box\@currbox\@cons\@freelist\@currbox\@cons\@freelist\@currbox"#,
        ] {
            XCTAssertThrowsError(try classQueue(operation), operation) {
                XCTAssertTrue(String(describing: $0).contains("class float"), "\($0)")
            }
        }
    }

    private func returnInText(_ entries: String, insert: String = #"\unvbox\@currbox"#,
                              extra: String = "", before: String = "",
                              release: String = #"\xdef\@freelist{\@freelist\@midlist}\global\let\@midlist\@empty\global\@textfloatsheight\z@"#) throws -> PageDocument {
        try compile(#"""
        \newtoks\SavedOutput\SavedOutput=\output
        \def\entry#1{\begin{figure}[ht]\noindent #1\write16{PFX:#1}\end{figure}}
        \def\end@float{\@endfloatbox\@largefloatcheck\@cons\@currlist\@currbox
          \vadjust{\setbox0\vbox to1986sp{\vfil}\nointerlineskip\copy0\penalty-10019 }\@Esphack}
        \output{\typeout{PFX:o:\number\outputpenalty:\number\@textfloatsheight}%
          \shipout\box255\ifnum\outputpenalty=-10019\relax
          \@next\@currbox\@currlist{%
            \global\advance\@colnum\m@ne
            \global\advance\@textfloatsheight\ht\@currbox
            \global\advance\@textfloatsheight2\intextsep
            \@cons\@midlist\@currbox
            \vskip\intextsep\#(insert)\penalty\interlinepenalty\vskip\intextsep\#(extra)%
          }{\errmessage{unexpected empty list}}%
          \else\ifnum\outputpenalty=-10000\relax\#(release)\fi\fi}
        \#(before)\noindent A\#(entries)B\par\noindent K\par\newpage\output\SavedOutput
        """#)
    }

    func testClassReturnsInTextFloatsAndTheirWritesToTheNextPage() throws {
        // article with a custom output routine, both latex and pdflatex.
        let doc = try returnInText(#"\entry{F}\entry{G}"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "F", "GK"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:o:-10019:0", "PFX:o:-10019:2020692", "PFX:F", "PFX:o:-10000:4041384", "PFX:G"
        ])
        let small = try returnInText(#"\entry{F}"#, before: #"\intextsep=3pt plus2pt minus1pt"#)
        XCTAssertEqual(small.pages.map { $0.runs.map(\.text).joined() }, ["AB", "FK"])
        XCTAssertEqual(small.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:o:-10019:0", "PFX:o:-10000:841044", "PFX:F"
        ])
    }

    func testClassReturnsCanSpanParagraphsWithoutReusingReservedRegisters() throws {
        let doc = try returnInText(#"\entry{F}B\par\noindent C\entry{G}"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "FCB", "GK"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:o:-10019:0", "PFX:o:-10019:2020692", "PFX:F", "PFX:o:-10000:4041384", "PFX:G"
        ])
        XCTAssertThrowsError(try returnInText(#"\entry{F}B\par\global\let\@midlist\@empty\noindent C"#))
        XCTAssertThrowsError(try returnInText(#"\entry{F}B\par\global\@textfloatsheight\z@\noindent C"#))
    }

    func testClassReturnsRequireTheRealMaterialAccountingAndRelease() throws {
        let entry = #"\entry{F}"#
        for insert in [
            #"\unvcopy\@currbox\setbox0\box\@currbox"#,
            #"\setbox0\vbox{\unvbox\@currbox}\unvbox0"#,
            #"\unvbox\@currbox\setbox0\lastbox"#,
            #"\unvbox\@currbox\kern1pt"#,
        ] {
            XCTAssertThrowsError(try returnInText(entry, insert: insert), insert)
        }
        for change in [
            #"\global\advance\@textfloatsheight1sp"#,
            #"\global\advance\@colnum\@ne"#,
            #"\global\let\@midlist\@empty"#,
            #"\@cons\@freelist\@currbox"#,
            #"\global\advance\textwidth1sp"#,
        ] {
            XCTAssertThrowsError(try returnInText(entry, extra: change), change)
        }
        XCTAssertThrowsError(try returnInText(entry, release: ""))
        XCTAssertThrowsError(try returnInText(entry, release: #"\global\let\@midlist\@empty\global\@textfloatsheight\z@"#))
    }

    func testFloatCopyContainsOneRigidInnerVBox() throws {
        // The article kernel packs the body before closing color@vbox.
        // Even \vtop sees the whole height. Outer stretching must not
        // redistribute \vfill between the two lines inside that child.
        for (kind, height) in [(#"\vtop"#, 1361691), (#"\vbox spread10pt"#, 2017051)] {
            let doc = try compile(#"""
            \let\saved@pack\@endfloatbox
            \def\@endfloatbox{\saved@pack
              \global\setbox12\#(kind){\unvcopy\@currbox\edef\ll{\number\lastnodetype}\typeout{PFX:tail:\ll}}%
              \typeout{PFX:size:\number\ht12/\number\dp12}}
            \noindent A\par\begin{figure}[t]\noindent A\par\vfill\noindent g\end{figure}%
            \noindent B\newpage\noindent C\par\box12
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:tail:2", "PFX:size:\(height)/0"])
            let gaps = doc.pages.map { page in
                let rows = page.runs.filter { $0.text == "A" || $0.text == "g" }
                return rows.count >= 2 ? rows[1].ySP - rows[0].ySP : -1
            }
            XCTAssertEqual(gaps, [786432, 786432])
        }
    }

    func testClassCanCheckAnotherBoxInsideAnUnrepresentedFloat() throws {
        for kind in ["figure", "figure*"] {
            let doc = try compile(#"""
            \let\check@stock\@largefloatcheck
            \def\@largefloatcheck{\begingroup\def\@currbox{14}\setbox14\vbox{\hrule height301pt}%
              \check@stock\typeout{PFX:size:\number\ht14}\endgroup}
            \twocolumn\noindent A\par\begin{\#(kind)}[t]\noindent F\end{\#(kind)}%
            \noindent B\newpage\noindent C
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:size:19660800"])
        }
    }

    func testClassChecksHeightOnceBetweenPackingAndAdmission() throws {
        // latex and pdflatex, article: the stock size check is late bound.
        // The parent callback sees the penalty before the page builder runs.
        for columns in ["", #"\twocolumn"#] {
            for kind in ["figure", "figure*"] {
                for (mode, penalty) in [("", "-10002"), (#"\par"#, "-10003")] {
                    let doc = try compile(#"""
                    \let\check@stock\@largefloatcheck
                    \def\@largefloatcheck{\typeout{PFX:before:\number\@floatpenalty}%
                      \check@stock\typeout{PFX:after}}
                    \#(columns)\noindent A\#(mode)\begin{\#(kind)}[t]\noindent F\end{\#(kind)}%
                    \noindent B\newpage\noindent C
                    """#)
                    XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                        ["PFX:before:" + penalty, "PFX:after"], "\(columns)/\(kind)/\(mode)")
                }
            }
        }
    }

    func testLargeFloatCheckOnAnOrdinaryBoxClampsOnlyExcess() throws {
        for (height, expected) in [(13, 13), (14, 14), (15, 14)] {
            let doc = try compile(#"""
            \def\@currbox{14}\textheight=14pt
            \setbox14\vbox{\hrule height\#(height)pt}%
            \@largefloatcheck\typeout{PFX:size:\number\ht14}\noindent A
            """#)
            XCTAssertTrue(doc.messages.contains("PFX:size:\(expected * 65536)"))
            XCTAssertEqual(doc.messages.contains { $0.contains("Float too large for page by 1.0pt") },
                           height > 14)
        }
    }

    func testLiveFloatHeightCheckCannotDisappear() throws {
        XCTAssertThrowsError(try compile(#"""
        \def\@largefloatcheck{\unsupportedHeightCallback}%
        \begin{figure}[h]F\end{figure}X
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("unsupportedHeightCallback"), "\($0)")
        }
    }

    func testFloatClosureObservesNaturalBoxBeforeAdmission() throws {
        // article, latex and pdflatex: closing a vbox leaves the outer
        // placement counters untouched until end@float admits that box.
        for (body, width, height, pages) in [
            ("", "0", "0", ["AB", "C"]),
            (#"\hrule width11pt height2pt depth1pt"#, "720896", "196608", ["AB", "C"]),
            (#"\noindent F"#, "13107200", "447828", ["FAB", "C"]),
            (#"\noindent F\par\noindent G"#, "13107200", "1234260", ["FGAB", "C"])
        ] {
            let doc = try compile(#"""
            \let\saved@pack\@endfloatbox
            \def\@endfloatbox{\typeout{PFX:in:\number\@floatpenalty/\number\count\@currbox}%
              \saved@pack
              \ifvoid\@currbox\wrongVoid\fi\ifhbox\@currbox\wrongHbox\fi
              \ifvbox\@currbox\else\wrongVBox\fi
              \typeout{PFX:pack:\number\wd\@currbox/\number\ht\@currbox/\number\dp\@currbox}%
              \typeout{PFX:packed:\number\@topnum/\number\@colnum}}
            \noindent A\par\begin{figure}[t]\#(body)\end{figure}%
            \typeout{PFX:placed:\number\@topnum/\number\@colnum}%
            \noindent B\newpage\noindent C
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
                "PFX:in:-10003/50", "PFX:pack:\(width)/\(height)/0", "PFX:packed:2/3", "PFX:placed:1/2"
            ], body)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages)
        }
    }

    func testSavedBoxCloseCanDelegateToStockSubmissionOnce() throws {
        let doc = try compile(#"""
        \noindent A\par{\@xfloat{figure}[t]\noindent F\@endfloatbox
          \typeout{PFX:closed:\number\ht\@currbox}\let\@endfloatbox\relax\end@float}%
        \noindent B\newpage\noindent C
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:closed:447828"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["FAB", "C"])
    }

    func testBoxClosureInsideParagraphAndAcrossColumns() throws {
        for (before, kind, penalty, pages) in [
            (#"\noindent A"#, "figure", "-10002", ["ABF", "C"]),
            (#"\noindent A\par"#, "figure*", "-10003", ["AFB", "C"]),
            (#"\twocolumn\noindent A\par"#, "figure", "-10003", ["AFBC"]),
            (#"\twocolumn\noindent A\par"#, "figure*", "-10003", ["ABC", "F"])
        ] {
            let doc = try compile(#"""
            \let\saved@pack\@endfloatbox
            \def\@endfloatbox{\typeout{PFX:in}\saved@pack\typeout{PFX:out:\number\@floatpenalty}}
            \#(before)\begin{\#(kind)}[h]\noindent F\end{\#(kind)}\noindent B\newpage\noindent C
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:in", "PFX:out:" + penalty])
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages)
        }
    }

    func testCloseRunsOuterTokensBeforePackingAndDefersWritesUntilShipout() throws {
        let doc = try compile(#"""
        \def\check@box{\typeout{PFX:closed:\ifvbox\@currbox V\else N\fi/\number\ht\@currbox}}
        \let\saved@pack\@endfloatbox
        \def\@endfloatbox{\saved@pack\check@box}
        \noindent A\par\begin{figure}[t]\aftergroup\check@box\noindent F\write16{PFX:shipped}\end{figure}%
        \typeout{PFX:placed}\noindent B\newpage\noindent C
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:closed:N/0", "PFX:closed:V/447828", "PFX:placed", "PFX:shipped"
        ])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["FAB", "C"])
    }

    func testNaturalVboxCopiesThePendingFloatWithoutChangingIt() throws {
        // article, latex and pdflatex. Run a width-spanning rule over the
        // copied vertical list. Its height is added to the original box.
        for (body, width, height, pages) in [
            ("", 0, 0, ["AB", "C"]),
            (#"\hrule width11pt height3pt depth2pt"#, 720896, 327680, ["AB", "C"]),
            (#"\noindent g"#, 13107200, 409599, ["gAB", "C"]),
            (#"\hbox{F}"#, 427806, 447828, ["FAB", "C"]),
            (#"\noindent F\par\noindent G"#, 13107200, 1234260, ["FGAB", "C"])
        ] {
            let doc = try compile(#"""
            \let\saved@pack\@endfloatbox
            \def\@endfloatbox{\saved@pack\setbox\@tempboxa\vbox{\unvcopy\@currbox\hrule}%
              \typeout{PFX:origin:\number\wd\@currbox/\number\ht\@currbox/\number\dp\@currbox}%
              \typeout{PFX:measured:\number\wd\@tempboxa/\number\ht\@tempboxa/\number\dp\@tempboxa}}
            \noindent A\par\begin{figure}[t]\#(body)\end{figure}%
            \noindent B\newpage\noindent C
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
                "PFX:origin:\(width)/\(height)/0", "PFX:measured:\(width)/\(height + 26214)/0"
            ], body)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages)
        }
    }

    func testDeferredFloatClassesUseTheDirectionalQuotientFromLaTeX() throws {
        // In the reference LaTeX DVI, F is held for a float page.
        // Whether T can pass it depends on the order of the type codes.
        for (first, second, blocked) in [(10, 2, true), (2, 10, false), (10, 8, true), (8, 10, false),
                                          (4, 3, true), (6, 3, false), (10, 10, true), (1, 2, false),
                                          (67_108_863, 33_554_432, true)] {
            let doc = try compile(#"""
            \def\ftype@figure{\#(first)}
            \noindent A\par
            \begin{figure}[p]\noindent F\write16{PFX:F/\thepage}\par\end{figure}
            \def\ftype@figure{\#(second)}
            \noindent B\par
            \begin{figure}[t]\noindent T\write16{PFX:T/\thepage}\par\end{figure}
            \noindent C\par
            \newpage\noindent D\par
            \clearpage\noindent E\par
            """#)
            let pair = "\(first)/\(second)"
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() },
                           blocked ? ["ABC", "D", "FT", "E"] : ["TABC", "D", "F", "E"], pair)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           blocked ? ["PFX:F/3", "PFX:T/3"] : ["PFX:T/1", "PFX:F/3"], pair)
        }
    }

    func testFloatTypesMustLeaveRoomForTheFivePlacementBits() {
        for type in [-1, 0, 67_108_864] {
            XCTAssertThrowsError(try compile(#"\def\ftype@figure{\#(type)}\begin{figure}[htbp]F\end{figure}"#)) {
                XCTAssertTrue(String(describing: $0).contains("Float type and placement bits"), "\($0)")
            }
        }
    }

    func testEachStoredBoxInALiveFloatKeepsWriteOrder() throws {
        let doc = try compile(#"""
        \let\base\@makecol\def\@makecol{\base}
        \noindent A\par
        \begin{figure}[t]
        \setbox12=\vbox{\hbox{G}\write16{PFX:D}\write16{PFX:B}\write16{PFX:E}\write16{PFX:A}\write16{PFX:C}}
        \copy12\box12
        \end{figure}
        \noindent B\par\clearpage
        \noindent C\par
        """#)
        let sequence = ["PFX:D", "PFX:B", "PFX:E", "PFX:A", "PFX:C"]
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, sequence + sequence)
    }

    func testCopiedLeaderInkInAFloatDoesNotScheduleItsWrites() throws {
        let doc = try compile(#"""
        \let\base\@makecol\def\@makecol{\base}
        \noindent A\par
        \begin{figure}[t]
        \setbox12=\vbox{\hbox{G}\write16{PFX:A}\cleaders\hbox{$X\write16{PFX:skip}$}\vskip25pt\write16{PFX:B}}
        \copy12\box12
        \end{figure}
        \noindent B\par\clearpage
        \noindent C\par
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:A", "PFX:B", "PFX:A", "PFX:B"])
        XCTAssertGreaterThan(doc.pages.flatMap(\.runs).filter { $0.text == "X" }.count, 2)
    }

    func testCopiedFloatOperationsRunOncePerActualShipout() throws {
        for (use, copies) in [("", 0), (#"\box12"#, 1), (#"\unvcopy12\unvbox12"#, 2)] {
            let doc = try compile(#"""
            \let\saved@pack\@endfloatbox
            \def\@endfloatbox{\saved@pack\global\setbox12\vbox{\unvcopy\@currbox\hrule}%
              \typeout{PFX:global:\number\wd12/\number\ht12}}
            \noindent A\par\begin{figure}[t]\noindent g\write16{PFX:shipped}\end{figure}%
            \noindent B\newpage\noindent C\par\#(use)
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:global:13107200/435813"] + Array(repeating: "PFX:shipped", count: copies + 1))
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() },
                           ["gAB", "C" + String(repeating: "g", count: copies)])
        }
    }

    func testMeasuringTwoCopiesLeavesOnlyTheOriginalWritePending() throws {
        let doc = try compile(#"""
        \let\saved@pack\@endfloatbox
        \def\@endfloatbox{\saved@pack\setbox\@tempboxa\vbox{\unvcopy\@currbox\unvcopy\@currbox\hrule}%
          \typeout{PFX:twice:\number\wd\@tempboxa/\number\ht\@tempboxa}}
        \noindent A\par\begin{figure}[t]\noindent g\write16{PFX:shipped}\end{figure}%
        \noindent B\newpage\noindent C
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:twice:13107200/845412", "PFX:shipped"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["gAB", "C"])
    }

    func testLateMaterialCannotMasqueradeAsAZeroDepthFloat() throws {
        // The stock zero skip precedes the outer tokens. In real LaTeX
        // a final g here gives the box a nonzero depth (127431sp).
        for late in [#"\noindent g"#, #"\hbox{g}"#, #"\hrule width11pt height1pt depth2pt"#] {
            XCTAssertThrowsError(try compile(#"""
            \def\late@ink{\#(late)}
            \let\saved@pack\@endfloatbox
            \def\@endfloatbox{\saved@pack\typeout{PFX:depth:\number\dp\@currbox}}
            \noindent A\par\begin{figure}[t]\aftergroup\late@ink\noindent F\end{figure}
            \noindent B\newpage\noindent C
            """#), late) { error in
                XCTAssertTrue(String(describing: error).contains("late float material"), "\(error)")
            }
        }
    }

    func testTrailingGlueAndKernsClearTheDepthOfLateFloatMaterial() throws {
        // The visible descender stays in the height even when the final
        // glue or kern is zero. A mark or penalty after it adds no depth.
        for suffix in [#"\vskip0pt"#, #"\kern0pt\mark{T}"#, #"\kern3pt\vskip-3pt"#] {
            for action in [#"\let\outer@nobreak\post"#, #"\aftergroup\post"#] {
                let doc = try compile(#"""
                \def\post{\hbox{g}\#(suffix)}%
                \let\saved@pack\@endfloatbox
                \def\@endfloatbox{\saved@pack\typeout{PFX:box:\number\ht\@currbox/\number\dp\@currbox}}%
                \noindent A\par\begin{figure}[t]\noindent F\#(action)\end{figure}%
                \noindent B\newpage\noindent C
                """#)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:box:1361691/0"])
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["FgAB", "C"])
            }
        }
    }

    func testLateDepthReturnsAfterFurtherBoxButMeasurementsDoNotResetIt() throws {
        for late in [#"\hbox{g}\vskip0pt\hbox{g}"#, #"\hbox{g}\penalty500"#,
                     #"\hbox{g}\setbox0\vbox{\vskip0pt}"#, #"\hbox{g}\mark{M}"#] {
            XCTAssertThrowsError(try compile(#"""
            \noindent A\par\begin{figure}[t]\noindent F\def\outer@nobreak{\#(late)}\end{figure}%
            \noindent B\newpage\noindent C
            """#)) { error in
                XCTAssertTrue(String(describing: error).contains("late float material"), "\(error)")
            }
        }
    }

    func testFinalActionMustNotHideNonzeroDepth() throws {
        for late in [#"\noindent g"#, #"\hbox{g}"#, #"\hrule width11pt height1pt depth2pt"#] {
            XCTAssertThrowsError(try compile(#"""
            \let\saved@pack\@endfloatbox
            \def\@endfloatbox{\saved@pack\typeout{PFX:depth:\number\dp\@currbox}}
            \noindent A\par\begin{figure}[t]\noindent F\def\outer@nobreak{\#(late)}\end{figure}
            \noindent B\newpage\noindent C
            """#), late) { error in
                XCTAssertTrue(String(describing: error).contains("late float material"), "\(error)")
            }
        }
        let doc = try compile(#"""
        \let\saved@pack\@endfloatbox
        \def\@endfloatbox{\saved@pack\typeout{PFX:depth:\number\dp\@currbox}}
        \noindent A\par\begin{figure}[t]\noindent F\def\outer@nobreak{\hbox{B}}\end{figure}
        \noindent B\newpage\noindent C
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:depth:0"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["FBAB", "C"])
    }

    func testUnsupportedBoxClosureCannotLoseOrDuplicateContent() throws {
        for tail in [
            #"\copy\@currbox"#, #"\unvbox\@currbox"#, #"\unvcopy\@currbox"#, #"\ht\@currbox=1pt"#,
            #"\global\setbox\@currbox\vbox{G}"#, #"\@floatpenalty=0"#, #"\count\@currbox=32"#,
            #"\saved@pack"#, #"\let\@currbox\relax"#
        ] {
            XCTAssertThrowsError(try compile(#"""
            \let\saved@pack\@endfloatbox
            \def\@endfloatbox{\saved@pack\#(tail)}%
            \begin{figure}[t]F\end{figure}
            """#), tail)
        }
    }

    func testColumnCallbacksCannotBorrowAnUnrelatedCurrentBox() throws {
        for kind in ["figure", "figure*"] {
            let prefix = #"\twocolumn\def\@currbox{12}\setbox12\hbox{X}"#
            let body = #"\begin{\#(kind)}[t]\noindent F\end{\#(kind)}"#
            for tail in [
                #"\typeout{PFX:ht:\number\ht\@currbox}"#,
                #"\ifvbox\@currbox\typeout{PFX:v}\else\typeout{PFX:other}\fi"#,
                #"\global\setbox\@currbox\vbox{\hbox{G}}"#, #"\box\@currbox"#,
                #"\def\@currbox{12}\setbox\@currbox\hbox{R}"#
            ] {
                XCTAssertThrowsError(try compile(prefix + #"""
                \let\saved@pack\@endfloatbox
                \def\@endfloatbox{\saved@pack\#(tail)}
                """# + body), "\(kind)/\(tail)") { error in
                    let reason = tail.hasPrefix(#"\def"#) ? "Rebinding an unrepresented" : "no inspectable box register"
                    XCTAssertTrue(String(describing: error).contains(reason), "\(error)")
                }
            }
            let doc = try compile(prefix + body + #"\ifhbox\@currbox\else\changedBox\fi\noindent A"#)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).sorted(), ["A", "F"])
        }
    }

    func testAfterGroupSeesPackedBodyDepthBeforeLateInterlineGlue() throws {
        // latex/pdflatex, article: g's depth is inside the nested vbox.
        for (tail, height) in [("", "1196031"), (#"\vskip 5pt"#, "1523711"), (#"\penalty 713"#, "1196031")] {
            let doc = try compile(#"""
            \let\saved@pack\@endfloatbox
            \def\@endfloatbox{\saved@pack\setbox12\vbox{\unvcopy\@currbox}%
              \typeout{PFX:size:\number\ht\@currbox/\number\ht12}}
            \def\late@box{\edef\sav{\number\prevdepth}\typeout{PFX:prev:\sav}\hbox{B}}
            \noindent A\par\begin{figure}[t]\aftergroup\late@box\noindent g\par\#(tail)\end{figure}\noindent C
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:prev:0", "PFX:size:\(height)/\(height)"])
        }
    }

    func testClassCanSaveAndWrapStockFloatOpener() throws {
        // Reference: article in latex and pdflatex. A spanning figure starts
        // at column width inside @xfloat and widens only after it returns.
        for (columns, kind, spec, observed, width, pages) in [
            ("", "figure", "", "bt", "wide", ["FAB", "C"]),
            ("", "figure", " [b]", "b", "wide", ["ABF", "C"]),
            ("", "figure", "[]", "", "wide", ["FAB", "C"]),
            ("", "figure*", "[!]", "!", "wide", ["FAB", "C"]),
            (#"\twocolumn"#, "figure", "[h]", "h", "col", ["AFBC"]),
            (#"\twocolumn"#, "figure*", "", "tp", "wide", ["ABC", "F"]),
            (#"\twocolumn"#, "figure*", " [t]", "t", "wide", ["ABC", "F"])
        ] {
            let doc = try compile(#"""
            \let\saved@xfloat\@xfloat
            \def\@xfloat#1[#2]{\typeout{PFX:pre:#1/#2}\saved@xfloat{#1}[#2]%
              \typeout{PFX:in:\@captype:\ifdim\hsize=\columnwidth col\else wide\fi}}
            \def\fps@figure{bt}\#(columns)\noindent A\par
            \begin{\#(kind)}\#(spec)\typeout{PFX:body:\ifdim\hsize=\textwidth wide\else col\fi}%
            \noindent F\end{\#(kind)}\noindent B\newpage\noindent C
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:pre:figure/\(observed)", "PFX:in:figure:col", "PFX:body:\(width)"], kind + spec)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, kind + spec)
        }
    }

    func testSavedFloatDispatchUsesLiveOverrideBeforeCheckingOptions() throws {
        for raw in ["t", "Q"] {
            let doc = try compile(#"""
            \let\saved@float\@float\let\saved@xfloat\@xfloat
            \def\@float#1{\wrongDispatch}
            \def\@xfloat#1[#2]{\typeout{PFX:#1/#2}\saved@xfloat{#1}[b]}
            \noindent A\par{\saved@float{figure}[\#(raw)]\noindent F\end@float}%
            \noindent B\newpage\noindent C
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:figure/\(raw)"])
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ABF", "C"])
        }
    }

    func testSavedStockOpenerDoesNotReenterOverrideOrRescanBody() throws {
        let doc = try compile(#"""
        \let\saved@xfloat\@xfloat\def\@xfloat#1[#2]{\wrongDispatch}%
        \noindent A\par{\saved@xfloat{figure}[t]\noindent [F]\end@float}%
        \noindent B\newpage\noindent C
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["[F]AB", "C"])
    }

    func testSpanningDispatchSurvivesCopiedAndWrappedClassOpeners() throws {
        // Stock article: even a hand-written @xdblfloat sets the initial
        // width in the reset, widens the body and defers F to the next page.
        for definition in [
            #"\def\@xdblfloat#1[#2]{\@xfloat{#1}[#2]\hsize\textwidth\linewidth\textwidth}"#,
            #"\def\@dbflt#1[#2]{\@xfloat{#1}[#2]\hsize\textwidth\linewidth\textwidth}"#,
            #"\let\saved@dbl\@xdblfloat\def\@xdblfloat#1[#2]{\saved@dbl{#1}[#2]}"#
        ] {
            let doc = try compile(#"""
            \#(definition)
            \let\saved@reset\@floatboxreset
            \def\@floatboxreset{\saved@reset
              \ifdim\hsize=\columnwidth\else\wrongResetWidth\fi
              \ifdim\linewidth=\columnwidth\else\wrongResetLine\fi}
            \twocolumn\noindent A\par\begin{figure*}[t]%
            \ifdim\hsize=\textwidth\else\wrongBodyWidth\fi
            \ifdim\linewidth=\textwidth\else\wrongBodyLine\fi
            \noindent F\end{figure*}\noindent B\newpage\noindent C
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ABC", "F"], definition)
        }
    }

    func testOpenerCannotLoseInvalidOptionsOrAssumeCustomBoxSubmission() throws {
        for (body, stop) in [
            (#"\@xfloat{figure}[Q]F\end@float"#, "Invalid float placement"),
            (#"\@xfloat{figure}[h]F\@endfloatbox"#, #"\@endfloatbox"#),
            (#"\twocolumn\def\@xfloat#1[#2]{}\begin{figure*}F\end{figure*}"#, "Spanning float"),
            (#"\twocolumn\@float{figure}[t]F\end@dblfloat"#, "Spanning float"),
            (#"\twocolumn\@dblfloat{figure}[t]F\end@float"#, "Spanning float")
        ] {
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains(stop), "\($0)")
            }
        }
    }

    func testCurrentColumnFloatSuppressionMatchesPlacementAndLiveCounters() throws {
        for engine in quotaEngines {
            try checkSuppressionAndLiveCounters(engine)
        }
    }

    private func checkSuppressionAndLiveCounters(_ engine: BarenEngineProfile) throws {
        // One-letter blocks in the stock single-column output routine.
        // Check source-time quota reads before and after starting a new page,
        // not just the final placement of the figure.
        for (command, whereTo, pages, set, placed, next) in [
            ("", "t", ["FAB", "C"], "2/1/3", "1/1/2", "2/1/3"),
            (#"\suppressfloats[t]"#, "t", ["AB", "FC"], "0/1/3", "0/1/3", "1/1/2"),
            (#"\suppressfloats[b]"#, "b", ["AB", "CF"], "2/0/3", "2/0/3", "2/0/2"),
            (#"\suppressfloats"#, "h", ["AB", "FC"], "2/1/0", "2/1/0", "1/1/2"),
            (#"\suppressfloats"#, "!t", ["FAB", "C"], "2/1/0", "1/1/0", "2/1/3"),
            (#"\suppressfloats[t]"#, "!t", ["FAB", "C"], "0/1/3", "0/1/2", "2/1/3"),
            (#"\suppressfloats[t]"#, "b", ["ABF", "C"], "0/1/3", "0/0/2", "2/1/3"),
            (#"{\suppressfloats[t]}"#, "t", ["AB", "FC"], "0/1/3", "0/1/3", "1/1/2"),
            (#"\suppressfloats[t]\suppressfloats[b]"#, "h", ["AFB", "C"], "0/0/3", "0/0/2", "2/1/3")
        ] {
            let doc = try compile(#"""
                \def\rep#1{\typeout{PFX:#1:\number\@topnum/\number\@botnum/\number\@colnum}}
                \rep{begin}\noindent A\par\#(command)\rep{set}
                \begin{figure}[\#(whereTo)]\noindent F\end{figure}\rep{placed}
                \noindent B\newpage\rep{next}\noindent C
                """#, engine: engine)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, "\(engine.rawValue)/\(command)/\(whereTo)")
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                ["PFX:begin:2/1/3", "PFX:set:\(set)", "PFX:placed:\(placed)", "PFX:next:\(next)"],
                "\(engine.rawValue)/\(command)/\(whereTo)")
        }
    }

    func testColumnStartAdmitsDeferredBoxBeforeNewSuppression() throws {
        let doc = try compile(#"""
        \noindent A\par\suppressfloats[t]
        \begin{figure}[t]\noindent F\end{figure}
        \newpage\suppressfloats[t]
        \begin{figure}[t]\noindent G\end{figure}
        \typeout{PFX:\the\@topnum/\the\@colnum}
        \noindent B\newpage\noindent C
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "FB", "GC"])
        XCTAssertTrue(doc.messages.contains("PFX:0/2"), "\(doc.messages)")
    }

    func testSuppressionPreservesIndependentCountersAndScope() throws {
        for (before, target, after, pages, counts) in [
            (#"\suppressfloats[t]"#, "tb", "", ["ABF", "C"], "0/0/2"),
            (#"\suppressfloats[t]{\@topnum=1 "#, "t", "}", ["FAB", "C"], "0/1/2"),
            (#"{\globaldefs=-1\suppressfloats[t]}"#, "t", "", ["FAB", "C"], "1/1/2"),
            (#"\global\@botnum=-1 "#, "t", "", ["FAB", "C"], "1/-1/2"),
            (#"\suppressfloats[t]\suppressfloats"#, "!t", "", ["FAB", "C"], "0/1/0"),
            (#"\suppressfloats[t]\setcounter{topnumber}{4}"#, "t", "", ["AB", "FC"], "0/1/3")
        ] {
            let doc = try compile(#"""
            \noindent A\par\#(before)\begin{figure}[\#(target)]\noindent F\end{figure}\#(after)
            \typeout{PFX:\the\@topnum/\the\@botnum/\the\@colnum}
            \noindent B\newpage\typeout{NEXT:\the\@topnum}\noindent C
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, before)
            XCTAssertTrue(doc.messages.contains("PFX:" + counts), "\(before) \(doc.messages)")
            if before.contains("setcounter") { XCTAssertTrue(doc.messages.contains("NEXT:3")) }
        }
    }

    func testSuppressionBeforeFirstBoxOnNextTwoColumnPage() throws {
        for (command, target, text) in [
            (#"\suppressfloats[t]"#, "t", "CDFE"),
            (#"\suppressfloats[b]"#, "b", "CDEF"),
            (#"\suppressfloats"#, "h", "CDFE"),
            (#"\global\@topnum=0 "#, "t", "CDFE"),
            ("", "t", "FCDE")
        ] {
            let doc = try compile(#"""
            \twocolumn\noindent A\newpage\noindent B\newpage
            \#(command)\noindent C\par
            \begin{figure}[\#(target)]\noindent F\end{figure}
            \noindent D\newpage\noindent E
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", text], command)
        }
    }

    func testForcedPlacementLiftsZeroButNotNegativeQuotas() throws {
        for (command, target, text, quotas) in [
            (#"\global\@topnum=-1 "#, "!t", ["AB", "FC"], "-1/1/3"),
            (#"\global\@colnum=-1 "#, "!t", ["AB", "FC"], "2/1/-1"),
            (#"\global\@botnum=-1 "#, "!b", ["AB", "CF"], "2/-1/3"),
            (#"\global\@topnum=-1 "#, "!tb", ["ABF", "C"], "-1/0/2"),
            (#"\suppressfloats[t]\begin{figure}[!t]\noindent F\end{figure}"#, "!t", ["FFAB", "C"], "0/1/1")
        ] {
            let doc = try compile(#"""
            \noindent A\par\#(command)\begin{figure}[\#(target)]\noindent F\end{figure}
            \typeout{PFX:\the\@topnum/\the\@botnum/\the\@colnum}
            \noindent B\newpage\noindent C
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, text, command)
            XCTAssertTrue(doc.messages.contains("PFX:" + quotas), "\(command) \(doc.messages)")
        }
    }

    func testColumnCountIsLocalWhileRemainingFloatSlotsResetGlobally() throws {
        for engine in quotaEngines {
            let doc = try compile(#"""
            \def\rep{\typeout{PFX:\the\col@number/\the\@topnum/\the\@botnum/\the\@colnum/\the\c@dbltopnumber}}
            \c@dbltopnumber=9 \rep
            {\c@topnumber=1 \c@bottomnumber=4 \c@totalnumber=5 \twocolumn\rep}\rep
            \noindent A\newpage\rep\noindent B
            \col@number=2 {\onecolumn\rep}\rep\noindent C
            """#, engine: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
                "PFX:1/2/1/3/9", "PFX:2/1/4/5/9", "PFX:1/1/4/5/9",
                "PFX:1/2/1/3/9", "PFX:1/2/1/3/9", "PFX:2/2/1/3/9"
            ], engine.rawValue)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"], engine.rawValue)
        }
    }

    func testColumnSwitchReinitializesQuotasEvenOnEmptyPage() throws {
        for engine in quotaEngines { try checkColumnSwitchQuotas(engine) }
    }

    private func checkColumnSwitchQuotas(_ engine: BarenEngineProfile) throws {
        for change in [#"\onecolumn"#, #"\twocolumn"#] {
            let doc = try compile(#"""
            \setcounter{topnumber}{4}\setcounter{bottomnumber}{3}\setcounter{totalnumber}{6}
            \suppressfloats\#(change)
            \typeout{PFX:\the\@topnum/\the\@botnum/\the\@colnum}
            \noindent A\par\begin{figure}[t]\noindent F\end{figure}\noindent B
            """#, engine: engine)
            XCTAssertTrue(doc.messages.contains("PFX:4/3/6"), "\(engine.rawValue) \(change) \(doc.messages)")
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["FAB"], "\(engine.rawValue) \(change)")
        }
    }

    func testNaturalColumnBreakUsesUpdatedDefaultsWithoutChangingCurrentQuotas() throws {
        for engine in quotaEngines { try checkDefaultQuotasAfterNaturalBreak(engine) }
    }

    private func checkDefaultQuotasAfterNaturalBreak(_ engine: BarenEngineProfile) throws {
        for (set, expected) in [
            (#"\setcounter{topnumber}{0}"#, "0/1/3"),
            (#"{\c@topnumber=0 }"#, "2/1/3"),
            (#"\setcounter{bottomnumber}{3}\addtocounter{totalnumber}{2}"#, "2/3/5")
        ] {
            let doc = try compile(#"""
            \def\rep#1{\typeout{PFX:#1:\the\@topnum/\the\@botnum/\the\@colnum}}
            \#(set)\rep{current}\noindent A\par\vspace{260pt}\noindent B\par
            \noindent C\par\noindent D\par\noindent E\par\noindent F\par\rep{next}\noindent G
            """#, engine: engine)
            XCTAssertEqual(doc.pages.count, 2, engine.rawValue)
            XCTAssertTrue(doc.messages.contains("PFX:current:2/1/3"), "\(engine.rawValue) \(set) \(doc.messages)")
            XCTAssertTrue(doc.messages.contains("PFX:next:" + expected), "\(engine.rawValue) \(set) \(doc.messages)")
        }
    }

    func testNextColumnDefaultsDoNotRepricePendingTwoColumnReservations() throws {
        for engine in quotaEngines { try checkPendingColumnDefaults(engine) }
    }

    private func checkPendingColumnDefaults(_ engine: BarenEngineProfile) throws {
        for (wait, expected, current) in [
            ("", "FCDE", "2/1/3"),
            (#"\par\suppressfloats[t]\begin{figure}[t]\noindent K\end{figure}"#, "KFCDE", "1/1/2")
        ] {
            for (counter, next) in [("topnumber", "0/1/3"), ("totalnumber", "2/1/0")] {
                let doc = try compile(#"""
                \def\rep#1{\typeout{PFX:#1:\the\@topnum/\the\@botnum/\the\@colnum}}
                \twocolumn\noindent A\newpage\noindent B\#(wait)\newpage
                \setcounter{\#(counter)}{0}\rep{set}\noindent C\par
                \begin{figure}[t]\noindent F\end{figure}\noindent D\newpage\rep{next}\noindent E
                """#, engine: engine)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", expected], engine.rawValue)
                XCTAssertTrue(doc.messages.contains("PFX:set:" + current), "\(engine.rawValue) \(counter) \(doc.messages)")
                XCTAssertTrue(doc.messages.contains("PFX:next:" + next), "\(engine.rawValue) \(counter) \(doc.messages)")
            }
        }
    }

    func testFullWidthHeadingResetsCurrentQuotasButKeepsDefaultChanges() throws {
        for engine in quotaEngines { try checkFullWidthHeadingQuotas(engine) }
    }

    private func checkFullWidthHeadingQuotas(_ engine: BarenEngineProfile) throws {
        for (change, expected, quotas) in [
            ("", ["TitleFABC"], "2/1/3"),
            (#"\suppressfloats"#, ["TitleFABC"], "2/1/3"),
            (#"\global\@topnum=0 "#, ["TitleFABC"], "2/1/3"),
            (#"\setcounter{topnumber}{0}"#, ["TitleABC", "F"], "0/1/3")
        ] {
            let doc = try compile(#"""
            \twocolumn[Title\#(change)]
            \typeout{PFX:\the\@topnum/\the\@botnum/\the\@colnum}
            \noindent A\par\begin{figure}[t]\noindent F\end{figure}
            \noindent B\newpage\noindent C
            """#, engine: engine)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, expected, "\(engine.rawValue) \(change)")
            XCTAssertTrue(doc.messages.contains("PFX:" + quotas), "\(engine.rawValue) \(change) \(doc.messages)")
        }
    }

    func testFullWidthHeadingReadsPriorQuotasBeforeInitializingBody() throws {
        for engine in quotaEngines {
            let doc = try compile(#"""
            \suppressfloats\twocolumn[Title\typeout{PFX:inside:\the\@colnum}]
            \typeout{PFX:after:\the\@colnum}\noindent A
            """#, engine: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:inside:0", "PFX:after:3"], engine.rawValue)
        }
    }

    func testSuppressionRequiresCanonicalCounters() throws {
        for engine in quotaEngines {
            XCTAssertThrowsError(try compile(#"\countdef\@topnum=241 \suppressfloats[t]\noindent A"#, engine: engine)) {
                XCTAssertTrue(String(describing: $0).contains("stock LaTeX column counters"), "\(engine.rawValue) \($0)")
            }
        }
    }

    func testNoBreakIsRestoredOnceWhenClassResetSeesAnActiveFlag() throws {
        let doc = try compile(#"""
        \@nobreaktrue
        {\@setnobreak\if@nobreak X\else A\fi
         \@setnobreak\outer@nobreak\if@nobreak B\else Y\fi}%
        \if@nobreak C\else Z\fi\@nobreakfalse
        \outer@nobreak\if@nobreak X\else D\fi
        """#)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "ABCD")
    }

    func testResetInsideFloatDoesNotDiscardTheSavedActionOrLeakIt() throws {
        let doc = try compile(#"""
        \def\@floatboxreset{\reset@font\def\outer@nobreak{\wrongAction}\@setnobreak\@setminipage}%
        \begin{figure}[h]A\def\outer@nobreak{\hbox{B}}\end{figure}%
        \outer@nobreak C
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testFloatResetKeepsTheOuterFlagButClearsTheInside() throws {
        for kind in ["figure", "figure*"] {
            let columns = kind == "figure*" ? #"\twocolumn"# : ""
            let doc = try compile(columns + #"""
            \def\@floatboxreset{\normalfont\@setnobreak\@setminipage}%
            \@nobreaktrue
            \begin{\#(kind)}[t]\if@nobreak\unexpectedFlag\fi A\end{\#(kind)}%
            \if@nobreak\else\lostFlag\fi
            \ifx\outer@nobreak\@empty\else\leakedAction\fi
            \@nobreakfalse B
            """#)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).sorted(), ["A", "B"])
        }
    }

    func testEndingActionCanStartAnInnerParagraph() throws {
        let doc = try compile(#"""
        \begin{figure}[h]A\def\outer@nobreak{\baselineskip=11pt\noindent B}\end{figure}C
        """#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABC")
        XCTAssertEqual(try XCTUnwrap(runs.first { $0.text == "B" }).ySP - XCTUnwrap(runs.first).ySP, 11 * 65536)
    }

    func testUnknownResetActionCannotBeLostAtTheEndOfTheBox() throws {
        XCTAssertThrowsError(try compile(#"""
        \begin{figure}[h]A\def\outer@nobreak{\notSupported}\end{figure}X
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("notSupported"), "\(error)")
        }
    }
}
