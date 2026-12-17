import XCTest
@testable import BarenCore

final class LegacyClassFloatTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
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
        ], fontProfile: .computerModern)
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
        // Reference: latex and pdflatex article using one-letter blocks.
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
                """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, "\(command)/\(whereTo)")
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                ["PFX:begin:2/1/3", "PFX:set:\(set)", "PFX:placed:\(placed)", "PFX:next:\(next)"],
                "\(command)/\(whereTo)")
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

    func testColumnSwitchReinitializesQuotasEvenOnEmptyPage() throws {
        for change in [#"\onecolumn"#, #"\twocolumn"#] {
            let doc = try compile(#"""
            \setcounter{topnumber}{4}\setcounter{bottomnumber}{3}\setcounter{totalnumber}{6}
            \suppressfloats\#(change)
            \typeout{PFX:\the\@topnum/\the\@botnum/\the\@colnum}
            \noindent A\par\begin{figure}[t]\noindent F\end{figure}\noindent B
            """#)
            XCTAssertTrue(doc.messages.contains("PFX:4/3/6"), "\(change) \(doc.messages)")
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["FAB"], change)
        }
    }

    func testNaturalColumnBreakUsesUpdatedDefaultsWithoutChangingCurrentQuotas() throws {
        for (set, expected) in [
            (#"\setcounter{topnumber}{0}"#, "0/1/3"),
            (#"{\c@topnumber=0 }"#, "2/1/3"),
            (#"\setcounter{bottomnumber}{3}\addtocounter{totalnumber}{2}"#, "2/3/5")
        ] {
            let doc = try compile(#"""
            \def\rep#1{\typeout{PFX:#1:\the\@topnum/\the\@botnum/\the\@colnum}}
            \#(set)\rep{current}\noindent A\par\vspace{260pt}\noindent B\par
            \noindent C\par\noindent D\par\noindent E\par\noindent F\par\rep{next}\noindent G
            """#)
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertTrue(doc.messages.contains("PFX:current:2/1/3"), "\(set) \(doc.messages)")
            XCTAssertTrue(doc.messages.contains("PFX:next:" + expected), "\(set) \(doc.messages)")
        }
    }

    func testNextColumnDefaultsDoNotRepricePendingTwoColumnReservations() throws {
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
                """#)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", expected])
                XCTAssertTrue(doc.messages.contains("PFX:set:" + current), "\(counter) \(doc.messages)")
                XCTAssertTrue(doc.messages.contains("PFX:next:" + next), "\(counter) \(doc.messages)")
            }
        }
    }

    func testFullWidthHeadingResetsCurrentQuotasButKeepsDefaultChanges() throws {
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
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, expected, change)
            XCTAssertTrue(doc.messages.contains("PFX:" + quotas), "\(change) \(doc.messages)")
        }
    }

    func testFullWidthHeadingReadsPriorQuotasBeforeInitializingBody() throws {
        let doc = try compile(#"""
        \suppressfloats\twocolumn[Title\typeout{PFX:inside:\the\@colnum}]
        \typeout{PFX:after:\the\@colnum}\noindent A
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:inside:0", "PFX:after:3"])
    }

    func testSuppressionRequiresCanonicalCounters() throws {
        XCTAssertThrowsError(try compile(#"\countdef\@topnum=241 \suppressfloats[t]\noindent A"#)) {
            XCTAssertTrue(String(describing: $0).contains("stock LaTeX column counters"), "\($0)")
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
