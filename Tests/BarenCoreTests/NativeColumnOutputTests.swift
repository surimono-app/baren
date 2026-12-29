import Foundation
import XCTest
@testable import BarenCore

final class NativeColumnOutputTests: XCTestCase {
    private struct Reference: Decodable {
        struct Run: Decodable, Equatable {
            let texFont: String?
            let texSlot: Int?
            let sizeSP: Int64
            let xSP: Int64
            let ySP: Int64
            let advanceSP: Int64
        }
        struct Rule: Decodable, Equatable {
            let xSP: Int64
            let ySP: Int64
            let widthSP: Int64
            let heightSP: Int64
        }
        struct Page: Decodable {
            let widthSP: Int64
            let heightSP: Int64
            let runs: [Run]
            let rules: [Rule]
            let paintOrder: [PaintStep]
        }
        struct Document: Decodable { let pages: [Page] }
        struct Case: Decodable {
            let firstColumnTrace: [String]
            let trace: [String]
            let referenceDocument: Document
        }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/native-column-handoff")
    }
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{plain}
    """#
    private func compile(_ source: String) throws -> PageDocument {
        try compileProbe(source).document
    }
    private func compileProbe(_ source: String, engine: BarenEngineProfile = .standard) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#),
            "probe.cls": initial], fontProfile: .computerModern, engineProfile: engine)
    }
    func testFullWidthHeadingKeepsItsBoxesOutOfTheOuterCustomOutputPage() throws {
        let routine = #"\output={\global\advance\trips1\shipout\box255}"#
        let heading = #"\hbox{First}\vskip3pt\noindent Second.\par"#
        let cases = [
            (before: "", heading: heading, after: "", calls: 0),
            (before: routine, heading: heading, after: #"\output=\stockoutput"#, calls: 1),
            (before: "", heading: "{" + routine + heading + "}", after: "", calls: 0)
        ]
        for item in cases {
            let doc = try compile(#"""
            \documentclass{article}\pagestyle{empty}
            \newtoks\stockoutput\stockoutput=\output\newcount\trips
            \begin{document}
            \#(item.before)
            \twocolumn[\#(item.heading)]
            \#(item.after)
            \noindent Left column.\newpage\noindent Right column.\par
            \typeout{TRIPS=\the\trips}
            \end{document}
            """#)
            XCTAssertEqual(doc.messages, ["TRIPS=" + String(item.calls)])
            XCTAssertEqual(doc.pages.count, item.calls + 1)
            XCTAssertTrue(doc.pages.dropLast().allSatisfy { $0.runs.isEmpty && $0.rules.isEmpty })
            let runs = try XCTUnwrap(doc.pages.last).runs
            XCTAssertEqual(runs.count, 35)
            XCTAssertEqual(runs.map(\.text).joined(), "FirstSecond.Leftcolumn.Rightcolumn.")
            // These baselines come from original latex DVI, in physical page
            // coordinates after its one-inch origin is applied.
            let baselines: [(String, Int64, Int64)] = [
                ("F", 8_799_519, 8_657_523), ("S", 8_799_519, 9_640_563),
                ("L", 8_799_519, 10_295_923), ("R", 20_432_159, 10_295_923)
            ]
            for (letter, x, y) in baselines {
                let run = try XCTUnwrap(runs.first { $0.text == letter })
                XCTAssertEqual(run.xSP, x, letter)
                XCTAssertEqual(run.ySP, y, letter)
            }
        }
    }

    func testUnboxedZeroHeightRuleStillReturnsFromNativeOutput() throws {
        let doc = try compile(#"""
        \documentclass{article}
        \pagestyle{empty}\makeatletter
        \newtoks\SavedOutput\SavedOutput=\output
        \output{\unvbox255}
        \begin{document}
        \noindent A\par\hrule height0pt
        \newpage\output\SavedOutput
        \end{document}
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "A")
        XCTAssertTrue(doc.pages.flatMap(\.rules).isEmpty)
    }

    func testRunningRulesShareTheFinalWidthWithUnboxedFootnotes() throws {
        for (separator, expected) in [(#"\hrule"#, [55, 55, 55, 55]),
                                      (#"\hrule width76pt height0pt"#, [76, 76, 76])] {
            let doc = try compile(#"""
            \documentclass{article}\pagestyle{empty}
            \begin{document}
            \def\footnoterule{\#(separator)}
            \hrule\hbox to24pt{A\hfil}\insert\footins{\hrule\hbox to55pt{B\hfil}}\hrule
            \end{document}
            """#)
            XCTAssertEqual(doc.pages.flatMap(\.rules).map(\.widthSP), expected.map { Int64($0) * 65536 })
        }
    }

    func testRepackingAnInsertionKeepsItsPendingWriteExactlyOnce() throws {
        let doc = try compile(#"""
        \documentclass{article}\pagestyle{empty}
        \begin{document}
        \def\footnoterule{}
        \hrule\hbox to78pt{A\hfil}
        \insert\footins{\hrule\write16{NOTE}\hbox to55pt{B\hfil}}\hrule
        \end{document}
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.rules).map(\.widthSP), Array(repeating: 78 * 65536, count: 3))
        XCTAssertEqual(doc.messages.filter { $0 == "NOTE" }, ["NOTE"])
    }

    func testNestedFloatKeepsItsWidthWhenTheColumnIsWider() throws {
        for (float, body) in [(32, 71), (60, 35)] {
            let doc = try compile(#"""
            \documentclass{article}\pagestyle{empty}
            \makeatletter
            \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
            \newenvironment{figure}{\@float{figure}}{\end@float}
            \begin{document}
            \begin{figure}[t]\hrule\hbox to\#(float)pt{A\hfil}\hrule\end{figure}
            \hrule\hbox to\#(body)pt{B\hfil}\hrule
            \end{document}
            """#)
            let column = max(float, body)
            XCTAssertEqual(doc.pages.flatMap(\.rules).map(\.widthSP),
                           [float, float, column, column].map { Int64($0) * 65536 })
        }
    }

    func testEmptyPagePrefixMovesOnceBeforeAnInTextFloat() throws {
        let doc = try inTextColumn(#"""
        \write16{OWN:FIRST}\clearpage
        \write16{OWN:SECOND}\clearpage
        \write16{OWN:BODY}\noindent A\par
        \begin{figure}[ht]\noindent B\write16{OWN:FLOAT}\end{figure}
        \write16{OWN:LAST}\noindent C
        """#, before: #"\edef\KeepOutput{\the\output}\output={\KeepOutput}"#)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OWN:") },
                       ["OWN:FIRST", "OWN:SECOND", "OWN:BODY", "OWN:FLOAT", "OWN:LAST"])
    }

    func testExplicitPageStarredSpaceMaintainsThePreviousBoxDepth() throws {
        let doc = try compile(#"""
        \documentclass{article}\pagestyle{empty}
        \begin{document}
        \edef\KeepOutput{\the\output}
        \output={\shipout\box255}\hbox{Ag}\vspace*{8pt}\hbox{B}\penalty-10000
        \output=\expandafter{\KeepOutput}
        \end{document}
        """#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "AgB")
        XCTAssertEqual(try XCTUnwrap(runs.last).ySP - XCTUnwrap(runs.first).ySP, 20 * 65536)
    }

    func testLeadingStarredSpacePrecedesAnInTextFloatInWrappedOutput() throws {
        let before = #"\edef\KeepOutput{\the\output}\output={\KeepOutput}"#
        let body = #"\begin{figure}[ht]\noindent B\end{figure}\noindent C"#
        var positions: [[Int64]] = []
        for amount in [0, 13] {
            let document = try inTextColumn(#"\vspace*{\#(amount)pt}"# + body, before: before)
            let runs = try XCTUnwrap(document.pages.first).runs
            XCTAssertEqual(document.pages.count, 1)
            XCTAssertEqual(runs.map(\.text).joined(), "BC")
            positions.append(runs.map(\.ySP))
        }
        XCTAssertEqual(positions[1], positions[0].map { $0 + 13 * 65536 })
    }

    private func inTextColumn(_ body: String, action: String = "", before: String = "") throws -> PageDocument {
        try inTextProject(body, action: action, before: before).document
    }
    private func inTextProject(_ body: String, action: String = "", before: String = "",
                               engine: BarenEngineProfile = .standard) throws -> CompilationOutput {
        let source = #"""
        \documentclass{article}\makeatletter
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \intextsep=12pt plus 2pt minus 2pt
        \newbox\held\let\kernelmake\@makecol
        \def\@makecol{%
          \typeout{MID:\meaning\@midlist}%
          \typeout{FLAGS:\the\count\bx@A/\the\count\bx@B}%
          \#(action)\kernelmake
          \typeout{AFTER:\meaning\@midlist}}
        \pagestyle{empty}\#(before)
        \begin{document}
        \#(body)
        \par\clearpage
        \end{document}
        """#
        return try compileProbe(source, engine: engine)
    }

    func testInTextRegistersAndPenaltiesAreVisibleBeforeAndAfterMakeColumn() throws {
        let doc = try inTextColumn(#"""
        \def\probe{\typeout{Q:[\meaning\@midlist] [\the\outputpenalty] [\the\deadcycles]}}
        \noindent A\par \begin{figure}[ht]\noindent B\end{figure}\probe
        \noindent C\par \begin{figure}[ht]\noindent D\end{figure}\probe
        \noindent E\par \newpage
        \typeout{V:[\ifx\@midlist\@empty Y\else N\fi] [\ifvoid\bx@A V\else F\fi]}F
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Q:") || $0.hasPrefix("V:") }, [
            #"Q:[macro:->\@elt \bx@A ] [-10003] [3]"#,
            #"Q:[macro:->\@elt \bx@A \@elt \bx@B ] [-10003] [5]"#,
            "V:[Y] [V]",
        ])
    }

    func testAnEditedInTextListCannotBeSilentlyReplacedAtShipout() throws {
        XCTAssertThrowsError(try inTextColumn(#"""
        \noindent A\par\begin{figure}[h]\noindent B\end{figure}
        \global\let\@midlist\@empty\noindent C
        """#)) { XCTAssertTrue(String(describing: $0).contains("Changed in-text float list"), "\($0)") }
    }

    func testDestinationsKeepTheirHorizontalAndVerticalOriginsWhenRepacked() throws {
        let body = #"\noindent Ag\par\label{top}\noindent Bg\label{inline} \par\label{bottom}\noindent End"#
        for (action, shift) in [("", Int64(0)), (#"\setbox255\vbox{\kern3pt\unvbox255}\wd255=300pt"#, 196_608)] {
            let doc = try inTextColumn(body, action: action)
            let page = try XCTUnwrap(doc.pages.first)
            let first = try XCTUnwrap(page.runs.first)
            XCTAssertEqual(page.anchors.map(\.id), ["top", "inline", "bottom"])
            XCTAssertEqual(page.anchors.map { $0.xSP - first.xSP }, [0, 791_896, 0])
            XCTAssertEqual(page.anchors.map { $0.ySP - first.ySP }, [127_431, 786_432, 913_863])
            XCTAssertEqual(first.ySP, 8_865_055 + shift)
        }
    }

    func testFloatDestinationsMoveWithTheRealBoxAndItsWrite() throws {
        let body = #"""
        \noindent Ag\par
        \begin{figure}[h]\noindent Float\par\label{inside}\write16{FLOAT:one}\end{figure}
        \noindent Text
        """#
        let moved = try inTextColumn(body, action: #"\setbox255\vbox{\kern3pt\unvbox255}"#)
        let page = try XCTUnwrap(moved.pages.first)
        let first = try XCTUnwrap(page.runs.first { $0.text == "F" })
        XCTAssertEqual(page.anchors.map(\.id), ["inside"])
        XCTAssertEqual(page.anchors.map(\.xSP), [first.xSP])
        XCTAssertEqual(page.anchors.map(\.ySP), [first.ySP])
        XCTAssertTrue(moved.messages.contains("FLOAT:one"))
        let dropped = try inTextColumn(body, action: #"\setbox\held\box255\setbox255\vbox{\hbox{Only}}"#)
        XCTAssertTrue(dropped.pages.flatMap(\.anchors).isEmpty)
        XCTAssertFalse(dropped.messages.contains("FLOAT:one"))
    }

    func testPhysicalDestinationOnFollowingPageOwnsLinkAndLabel() throws {
        let output = try inTextProject(#"\noindent\hyperlink{dest}{See} X\clearpage\noindent Ag\par\label{dest}\noindent Bg"#)
        let pages = output.document.pages
        XCTAssertEqual(pages.map { $0.anchors.map(\.id) }, [[], ["dest"]])
        let first = try XCTUnwrap(pages.first)
        XCTAssertEqual(first.runs.filter { $0.link == "#dest" }.map(\.text).joined(), "See")
        XCTAssertTrue(first.runs.contains { $0.text == "X" && $0.link == nil })
        XCTAssertTrue(output.auxiliary.files["main.aux"]?.contains(#"\newlabel{dest}{{}{2}"#) == true)
    }

    func testOnlyTheReturnedColumnIsEncodedInDVINavigation() throws {
        let body = #"\noindent\hyperlink{dest}{See} X\clearpage\noindent Ag\par\label{dest}\noindent Bg"#
        let document = try inTextColumn(body, action: #"\setbox255\vbox{\kern3pt\unvbox255}\wd255=300pt"#)
        let encoded = String(decoding: try document.classicDVI(), as: UTF8.self)
        XCTAssertEqual(encoded.components(separatedBy: "/DEST pdfmark").count - 1, 1)
        XCTAssertEqual(encoded.components(separatedBy: "/ANN pdfmark").count - 1, 1)
        XCTAssertEqual(encoded.components(separatedBy: "/Dest <64657374>").count - 1, 2)
        // Retain the exact physical A4 media and lower-left View operands,
        // including the 3pt repacking kern, before applying the driver matrix.
        let last = try XCTUnwrap(document.pages.last)
        XCTAssertEqual(last.heightSP, 52_099_153)
        XCTAssertEqual(last.mediaHeightSP, 55_380_990)
        XCTAssertEqual(last.anchors.map(\.ySP), [9_189_094])
        let target = "ps: gsave currentpoint translate Resolution 72 div VResolution 72 div scale DVImag dup scale "
            + "[ /Dest <64657374> /View [/XYZ 133.76837 72 sub 841.88976 702.19915 "
            + "sub 72 sub transform matrix defaultmatrix itransform null] /DEST pdfmark grestore"
        XCTAssertEqual(encoded.components(separatedBy: target).count - 1, 1)
    }

    func testDiscardDoesNotReserveAnInvisibleDestinationOrWriteItsLabel() throws {
        let body = #"\noindent Ag\par\label{dest}\noindent Bg"#
        let replace = #"\setbox\held\box255\setbox255\vbox{\hbox{Only}}"#
        let output = try inTextProject(body, action: replace)
        XCTAssertTrue(output.document.pages.flatMap(\.anchors).isEmpty)
        XCTAssertNil(output.auxiliary.files["main.aux"])
        let linked = #"\noindent\hyperlink{dest}{See}\clearpage"# + body
        let missing = try inTextColumn(linked, action: #"\ifnum\c@page=2 "# + replace + #"\fi"#)
        XCTAssertTrue(missing.pages.flatMap(\.anchors).isEmpty)
        XCTAssertEqual(missing.pages.flatMap(\.runs).filter { $0.unresolvedLink == true }.map(\.text).joined(), "See")
        XCTAssertTrue(missing.messages.contains { $0.contains("1 missing destination(s). First target: dest") })
    }

    func testAnUnshippedLabelCanBeDefinedLaterButAReusedOneIsAlreadyDefined() throws {
        let first = #"\noindent Ag\par\label{dest}\clearpage\noindent Bg"#
        let save = #"\global\setbox\held\box255\setbox255\vbox{\hbox{Only}}"#
        let replacement = try inTextColumn(first + #"\par\label{dest}\noindent\hyperlink{dest}{See}"#,
            action: #"\ifnum\c@page=1 "# + save + #"\fi"#)
        XCTAssertEqual(replacement.pages.map { $0.anchors.map(\.id) }, [[], ["dest"]])
        XCTAssertFalse(replacement.messages.contains { $0.contains("multiply defined") })
        let restored = try inTextColumn(first + #"\clearpage\label{dest}\noindent Cg"#,
            action: #"\ifnum\c@page=1 "# + save + #"\else\ifnum\c@page=2 \setbox255\vbox{\box\held\box255}\fi\fi"#)
        XCTAssertEqual(restored.pages.map { $0.anchors.map(\.id) }, [[], ["dest"], []])
        XCTAssertTrue(restored.messages.contains { $0.contains("multiply defined") })
    }

    func testReadAheadDuplicateUsesItsWriteWhenTheFirstColumnWasDiscarded() throws {
        let body = #"\vsize=24pt\noindent Ag\par\label{dest}\noindent Bg\par\noindent Cg\label{dest} Dg"#
        let action = #"\ifnum\c@page=1 \setbox\held\box255\setbox255\vbox{\hbox{Only}}\fi"#
        let output = try inTextProject(body, action: action)
        let pages = output.document.pages
        XCTAssertEqual(pages.map { $0.anchors.map(\.id) }, [[], ["dest"]])
        let last = try XCTUnwrap(pages.last)
        let before = try XCTUnwrap(last.runs.first { $0.text == "g" })
        XCTAssertEqual(last.anchors.first?.xSP, before.xSP + before.advanceSP)
        XCTAssertEqual(last.anchors.first?.ySP, before.ySP)
        XCTAssertFalse(output.document.messages.contains { $0.contains("multiply defined") })
        XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{dest}{{}{2}{}{}{}}\n")
        let kept = try inTextColumn(body)
        XCTAssertEqual(kept.pages.map { $0.anchors.map(\.id) }, [["dest"], []])
        XCTAssertEqual(kept.messages.filter { $0.contains("multiply defined") }.count, 1)
        XCTAssertThrowsError(try inTextColumn(body, action: action, before: #"\nofiles"#)) {
            XCTAssertTrue(String(describing: $0).contains("without an auxiliary write"), String(describing: $0))
        }
    }

    func testFirstSurvivingWriteOwnsTheDestinationAfterReadAhead() throws {
        let body = #"\vsize=24pt\noindent Ag\par\label{dest}\noindent Bg\par\noindent Cg\label{dest} Dg\par\noindent Eg\label{dest} Fg"#
        let replace = #"\ifnum\c@page=1 \setbox\held\box255\setbox255\vbox{\hbox{Only}}"#
        for tail in ["", #"\label{dest}"#] {
            for action in [replace + #"\fi"#, replace + #"\else\setbox255\vbox{\kern3pt\unvbox255}\fi"#] {
                let output = try inTextProject(body + tail, action: action)
                let page = try XCTUnwrap(output.document.pages.last)
                XCTAssertEqual(page.anchors.map(\.id), ["dest"])
                let before = try XCTUnwrap(page.runs.first { $0.text == "g" })
                XCTAssertEqual(page.anchors.first?.xSP, before.xSP + before.advanceSP)
                XCTAssertEqual(page.anchors.first?.ySP, before.ySP)
                let count = tail.isEmpty ? 2 : 3
                XCTAssertEqual(output.document.messages.filter { $0.contains("multiply defined") }.count, count - 1)
                XCTAssertEqual(output.auxiliary.files["main.aux"], String(repeating: "\\newlabel{dest}{{}{2}{}{}{}}\n", count: count))
            }
        }
    }

    func testRepeatedVerticalLabelFollowsTheBottomOfItsSurvivingLine() throws {
        let body = #"\vsize=24pt\noindent Ag\par\label{dest}\noindent Bg\par\noindent Cg\par\label{dest}\noindent Dg"#
        let replace = #"\ifnum\c@page=1 \setbox\held\box255\setbox255\vbox{\hbox{Only}}\fi"#
        let output = try inTextProject(body, action: replace)
        let last = try XCTUnwrap(output.document.pages.last)
        let first = try XCTUnwrap(last.runs.first)
        XCTAssertEqual(last.anchors.map(\.id), ["dest"])
        XCTAssertEqual(last.anchors.first?.xSP, first.xSP)
        XCTAssertEqual(last.anchors.first?.ySP, first.ySP + 127_431)
        XCTAssertFalse(output.document.messages.contains { $0.contains("multiply defined") })
    }

    func testARepeatedLabelCannotStealALaterSavedDestination() throws {
        let body = #"\noindent Ag\par\label{dest}\clearpage\noindent Bg\par\label{dest}"#
        let save = #"\ifnum\c@page=1 \global\setbox\held\box255\setbox255\vbox{\hbox{Only}}\else"#
        let inOrder = try inTextColumn(body, action: save + #"\setbox255\vbox{\box\held\box255}\fi"#)
        XCTAssertEqual(inOrder.pages.map { $0.anchors.map(\.id) }, [[], ["dest"]])
        XCTAssertEqual(inOrder.messages.filter { $0.contains("multiply defined") }.count, 1)
        XCTAssertThrowsError(try inTextColumn(body, action: save + #"\setbox255\vbox{\box255\box\held}\fi"#)) {
            XCTAssertTrue(String(describing: $0).contains("Reordering a repeated label"), String(describing: $0))
        }
    }

    func testSavedDestinationCannotBeSplicedOntoAnUnrepresentedOuterList() throws {
        let body = #"\noindent Ag\par\label{dest}\clearpage\unvbox\held\noindent Bg"#
        let action = #"\ifnum\c@page=1 \global\setbox\held\box255\setbox255\vbox{\hbox{Only}}\fi"#
        XCTAssertThrowsError(try inTextColumn(body, action: action)) {
            XCTAssertTrue(String(describing: $0).contains("Unboxing a packed destination"), String(describing: $0))
        }
    }

    func testRepeatedPhysicalDestinationsFailInColumnHelpersAndCustomOutput() throws {
        for body in [#"\noindent Ag\par\label{dest}\noindent Bg"#, #"\noindent Ag\label{dest} Bg"#] {
            XCTAssertThrowsError(try inTextColumn(body, action: #"\setbox\held\copy255\setbox255\vbox{\box\held\box255}"#)) {
                XCTAssertTrue(String(describing: $0).contains("duplicate destination"), String(describing: $0))
            }
            XCTAssertThrowsError(try inTextColumn(body, before: #"\output{\shipout\copy255\shipout\box255}"#)) {
                XCTAssertTrue(String(describing: $0).contains("duplicate destination in custom native output"), String(describing: $0))
            }
        }
    }

    func testSplitDropsOnlyTheDestinationsAndWritesInTheRemovedPart() throws {
        let body = #"\noindent Ag\par\label{dest}\noindent Bg\par\label{tail}\noindent Cg"#
        let output = try inTextProject(body, action: #"\setbox\held\vsplit255 to12pt"#)
        let page = try XCTUnwrap(output.document.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "BgCg")
        XCTAssertEqual(page.anchors.map(\.id), ["tail"])
        let aux = try XCTUnwrap(output.auxiliary.files["main.aux"])
        XCTAssertFalse(aux.contains(#"\newlabel{dest}"#))
        XCTAssertTrue(aux.contains(#"\newlabel{tail}"#))
    }

    func testDestinationInASavedColumnAndItsLabelShipOnlyOnReuse() throws {
        let body = #"\noindent Ag\par\label{dest}\noindent Bg\clearpage\noindent Final"#
        let action = #"""
        \ifnum\c@page=1 \global\setbox\held\box255\setbox255\vbox{\hbox{Only}}%
        \else\setbox255\vbox{\box\held\box255}\fi
        """#
        let output = try inTextProject(body, action: action)
        XCTAssertEqual(output.document.pages.map { $0.anchors.map(\.id) }, [[], ["dest"]])
        XCTAssertEqual(output.document.pages.map { $0.runs.map(\.text).joined() }, ["Only", "AgBgFinal"])
        let aux = try XCTUnwrap(output.auxiliary.files["main.aux"])
        XCTAssertTrue(aux.contains(#"\newlabel{dest}{{}{2}"#))
        XCTAssertFalse(aux.contains(#"\newlabel{dest}{{}{1}"#))
    }

    func testNaturalCutAndLeadingDestinationDoNotDuplicateReservations() throws {
        let following = try inTextColumn(#"\vsize=24pt\noindent Ag\par\label{a}\noindent Bg\par\label{b}\noindent Cg\par\label{c}\noindent Dg"#)
        XCTAssertEqual(following.pages.map { $0.anchors.map(\.id) }, [["a", "b"], ["c"]])
        let leading = try inTextColumn(#"\vsize=5pt\label{only}\noindent A"#)
        XCTAssertEqual(leading.pages.map { $0.anchors.map(\.id) }, [["only"], []])
        XCTAssertEqual(leading.pages.map { $0.runs.map(\.text).joined() }, ["", "A"])
    }

    private let here = #"""
    \noindent Ag\par
    \begin{figure}[h]
    \noindent Float\write16{FLOAT:one}
    \end{figure}
    \noindent Bg
    """#

    func testInTextBoxRetainsOriginalChildrenAndRegisters() throws {
        let doc = try inTextColumn(here)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "AgFloatBg")
        // The pinned article output places all three baselines independently.
        let rows = Set(doc.pages.flatMap(\.runs).map(\.ySP)).sorted()
        XCTAssertEqual(rows.map { $0 - rows[0] }, [0, 1_368_974, 2_814_407])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("MID:") }, [#"MID:macro:->\@elt \bx@A "#])
        XCTAssertTrue(doc.messages.contains("FLAGS:49/0"))
        XCTAssertTrue(doc.messages.contains("AFTER:macro:->"))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FLOAT:") }, ["FLOAT:one"])
    }

    func testInTextBoxFollowsCopyDiscardAndRepacking() throws {
        for (action, text, calls) in [
            (#"\setbox\held\copy255\setbox255\vbox{\box\held\box255}"#, "AgFloatBgAgFloatBg", 2),
            (#"\setbox\held\box255\setbox255\vbox{\hbox{Only}}"#, "Only", 0),
            (#"\setbox255\vbox{\unvbox255\kern3pt}\wd255=300pt"#, "AgFloatBg", 1)
        ] {
            let doc = try inTextColumn(here, action: action)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), text)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FLOAT:") }, Array(repeating: "FLOAT:one", count: calls))
        }
    }

    func testInlineFloatMigratesAfterBothWritesOnItsContainingLine() throws {
        let doc = try inTextColumn(#"""
        \noindent Ag\write16{MARK:L1} \begin{figure}[h]\noindent Float\write16{FLOAT:one}\end{figure}\write16{MARK:L2} text A text B text C text D text E text F text G text H text I text J text K text L text M text N text O text P text Q text R text S text T\par\noindent Bg
        """#)
        let trace = doc.messages.filter { $0.hasPrefix("MARK:") || $0.hasPrefix("FLOAT:") }
        XCTAssertEqual(trace, ["MARK:L1", "MARK:L2", "FLOAT:one"])
        let page = try XCTUnwrap(doc.pages.first)
        let start = try XCTUnwrap(page.runs.first)
        let text = try XCTUnwrap(page.runs.first { $0.text == "t" })
        XCTAssertEqual(text.xSP - start.xSP, 1_254_864)
        let rows = Set(page.runs.map(\.ySP)).sorted()
        XCTAssertEqual(rows.map { $0 - start.ySP }, [0, 1_368_974, 2_814_407, 3_600_839])
    }

    func testInTextBoxesRetainOrderAcrossPageBreaksAndReleaseTheirRegisters() throws {
        let second = here.replacingOccurrences(of: "one", with: "two")
        let combined = try inTextColumn(here + #"\par "# + second)
        XCTAssertTrue(combined.messages.contains(#"MID:macro:->\@elt \bx@A \@elt \bx@B "#))
        XCTAssertTrue(combined.messages.contains("FLAGS:49/49"))
        XCTAssertEqual(combined.messages.filter { $0.hasPrefix("FLOAT:") }, ["FLOAT:one", "FLOAT:two"])
        let split = try inTextColumn(here + #"\clearpage "# + second)
        XCTAssertEqual(split.pages.count, 2)
        XCTAssertEqual(split.messages.filter { $0.hasPrefix("MID:") },
                       [#"MID:macro:->\@elt \bx@A "#, #"MID:macro:->\@elt \bx@B "#])
        XCTAssertEqual(split.messages.filter { $0.hasPrefix("FLOAT:") }, ["FLOAT:one", "FLOAT:two"])
    }

    private func footnoteColumn(_ action: String = "", before: String = "", body: String? = nil) throws -> PageDocument {
        let tex = try String(contentsOf: fixtures.deletingLastPathComponent()
            .appendingPathComponent("native-column-footnotes/selection.tex"), encoding: .utf8)
        let prefix = try XCTUnwrap(tex.range(of: #"\begin{document}"#)).upperBound
        let suffix = try XCTUnwrap(tex.range(of: #"\par\clearpage"#, options: .backwards)).lowerBound
        let contents = body ?? String(tex[prefix..<suffix])
        let program = String(tex[..<prefix]).replacingOccurrences(
            of: #"  \savedmakecol"#, with: "  " + action + #"\savedmakecol"#)
        return try compile(program + "\n" + before + "\n" + contents + "\n" + tex[suffix...])
    }

    func testSelectedInlineAndVerticalInsertionsReachFootins() throws {
        let doc = try footnoteColumn()
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NOTES=") || $0.hasPrefix("DONE=") },
            ["NOTES=491521/729996/127431", "DONE=void", "NOTES=491521/447828/0", "DONE=void"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SHIP=") }, ["SHIP=X/1", "SHIP=g/1", "SHIP=Y/2"])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABXgCY")
        XCTAssertEqual(runs.filter { ["X", "g", "Y"].contains($0.text) }.map(\.ySP),
                       [43_968_695, 44_250_863, 44_250_833])
        XCTAssertEqual(doc.pages.flatMap(\.rules).map(\.ySP), [43_324_259, 43_606_397])
    }

    func testTheRegisterOwnsCopiesAndDroppedWrites() throws {
        let copy = try footnoteColumn(#"\setbox\footins=\vbox{\unvcopy\footins\kern2pt\unvbox\footins}"#)
        XCTAssertEqual(copy.messages.filter { $0.hasPrefix("SHIP=") },
                       ["SHIP=X/1", "SHIP=g/1", "SHIP=X/1", "SHIP=g/1", "SHIP=Y/2", "SHIP=Y/2"])
        XCTAssertEqual(copy.pages.flatMap(\.runs).map(\.text).joined(), "ABXgXgCYY")
        XCTAssertEqual(copy.pages.flatMap(\.rules).map(\.ySP), [42_335_866, 43_027_559])

        let drop = try footnoteColumn(#"\setbox\notebox=\box\footins"#)
        XCTAssertEqual(drop.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
        XCTAssertTrue(drop.pages.flatMap(\.rules).isEmpty)
        XCTAssertFalse(drop.messages.contains { $0.hasPrefix("SHIP=") })
    }

    func testTheLastFootnoteBoxCanBeRepacked() throws {
        let doc = try footnoteColumn(
            #"\setbox\footins=\vbox{\unvbox\footins\setbox\notebox=\lastbox\typeout{LAST=\the\wd\notebox}\kern1pt\box\notebox}"#,
            body: #"\noindent A\par\chapterNote{X}\chapterNote{g}"#)
        XCTAssertTrue(doc.messages.contains("LAST=5.00002pt"))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SHIP=") }, ["SHIP=X/1", "SHIP=g/1"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.ySP), [8_865_055, 43_903_166, 44_250_870])
    }

    func testBreakCarriesOnlyTheLaterNotesAndTheirOperations() throws {
        let doc = try footnoteColumn(before: #"\global\vsize=47pt \global\@colht=47pt \global\@colroom=47pt"#,
            body: #"\noindent A\chapterNote{X}\par\noindent B\par\noindent C\chapterNote{Y}\par\noindent D\par\noindent E\par\noindent F"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SHIP=") }, ["SHIP=X/1", "SHIP=Y/2"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ABX", "CDEFY"])
        XCTAssertEqual(doc.pages.flatMap(\.rules).map(\.ySP), [10_110_239, 43_606_649])
    }

    func testCustomOutputChangesInsertionHandlingForTheNextColumnOnly() throws {
        func changing(_ initial: Int, to next: Int, global: Bool = true) throws -> PageDocument {
            let prefix = global ? #"\global"# : ""
            let setup = #"""
            \newtoks\originaloutput\originaloutput=\output
            \holdinginserts=\#(initial)\relax
            \output{\#(prefix)\holdinginserts=\#(next)\relax\global\output\originaloutput\shipout\box255}
            """#
            return try footnoteColumn(before: setup, body: #"\noindent A\newpage\noindent B\chapterNote{X}"#)
        }
        // The change escapes the output group and affects the resumed
        // page builder, including a return to the saved standard routine.
        let placed = try changing(1, to: 0)
        XCTAssertEqual(placed.pages.map { $0.runs.map(\.text).joined() }, ["A", "BX"])
        XCTAssertEqual(placed.messages.filter { $0.hasPrefix("SHIP=") }, ["SHIP=X/1"])
        XCTAssertThrowsError(try changing(0, to: 1)) { error in
            XCTAssertTrue(String(describing: error).contains("separate ownership handoff"), "\(error)")
        }
        // A local change must be undone before the next column, whether
        // that means placing the note or retaining the ownership check.
        let restored = try changing(0, to: 1, global: false)
        XCTAssertEqual(restored.pages.map { $0.runs.map(\.text).joined() }, ["A", "BX"])
        XCTAssertEqual(restored.pages.flatMap(\.runs).map(\.ySP), placed.pages.flatMap(\.runs).map(\.ySP))
        XCTAssertEqual(restored.messages.filter { $0.hasPrefix("SHIP=") }, ["SHIP=X/1"])
        XCTAssertThrowsError(try changing(1, to: 0, global: false)) { error in
            XCTAssertTrue(String(describing: error).contains("separate ownership handoff"), "\(error)")
        }
    }

    func testMissingOrRetainedInsertionRegistersAreNotSilentlyDiscarded() throws {
        for (setup, action, diagnostic) in [
            (#"\setbox\footins=\vbox{\hbox{Existing}}"#, "", "original insertion boxes"),
            (#"\holdinginserts=1"#, "", "separate ownership handoff"),
            ("", #"\setbox\footins=\box\voidb@x"#, "retained the footnote insertion"),
            ("", #"\let\savedmakecol\relax\setbox\@outputbox=\box255"#, "retained the footnote insertion")
        ] {
            XCTAssertThrowsError(try footnoteColumn(action, before: setup), setup + action) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), "\(error)")
            }
        }
    }

    func testWaitingFloatPagePrecedesTheCarriedLinesAfterLiveOutput() throws {
        // In LaTeX the overflowing Cg line starts a new page after the
        // deferred figure. The first makecol can still inspect that box.
        let result = try inTextProject(#"""
        \noindent Ag\par
        \begin{figure}[p]\noindent F\rule{1pt}{300pt}\label{later}\write16{FLOAT:\thepage}\end{figure}
        \noindent Bg\rule{1pt}{534pt}\par\noindent Cg\par\noindent Dg\par\noindent Eg
        """#, action: #"""
        \def\@elt##1{\typeout{WAIT:\number\c@page/\the\count##1/\ifvbox##1V\else X\fi}}\@deferlist
        """#)
        let doc = result.document
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AgBg", "F", "CgDgEg"])
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [[], ["later"], []])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WAIT:") }, ["WAIT:1/56/V"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FLOAT:") }, ["FLOAT:2"])
        XCTAssertTrue(try XCTUnwrap(result.auxiliary.files["main.aux"]).contains(#"\newlabel{later}{{}{2}"#))
    }

    func testWaitingPageFloatAndItsRegisterSurviveTwoBodyColumns() throws {
        let body = #"""
        \noindent Ag\par
        \begin{figure}[p]\noindent Float\label{later}\write16{PAGE:\thepage}\end{figure}
        \noindent Bg\newpage\noindent Cg
        """#
        let action = #"""
        \def\@elt##1{\typeout{WAIT:\number\c@page/\the\count##1/\ifvbox##1V\else X\fi}}%
        \@deferlist
        """#
        let result = try inTextProject(body, action: action)
        let doc = result.document
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AgBg", "Cg", "Float"])
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [[], [], ["later"]])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WAIT:") }, ["WAIT:1/56/V", "WAIT:2/56/V"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PAGE:") }, ["PAGE:3"])
        XCTAssertTrue(try XCTUnwrap(result.auxiliary.files["main.aux"]).contains(#"\newlabel{later}{{}{3}"#))
    }

    func testFloatPageBetweenBodyPagesRunsItsOwnHeaderAndFooter() throws {
        let fields = #"""
        \def\@oddhead{\typeout{HEAD:\thepage}H\thepage\hfil}
        \def\@oddfoot{\hfil Z\thepage}
        """#
        let named = #"\def\ps@probe{\#(fields)}\pagestyle{probe}"#
        for (style, first) in [(named, true), (#"\pagestyle{plain}"# + fields, true),
                               (named + #"\thispagestyle{empty}"#, false)] {
            let doc = try inTextColumn(#"""
            \noindent Ag\par
            \begin{figure}[p]\noindent F\rule{1pt}{300pt}\write16{FLOAT:\thepage}\end{figure}
            \noindent Bg\rule{1pt}{534pt}\par\noindent Cg\par\noindent Dg\par\noindent Eg
            """#, before: style)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() },
                           [first ? "H1AgBgZ1" : "AgBg", "H2FZ2", "H3CgDgEgZ3"], style)
            let trace = doc.messages.filter { $0.hasPrefix("HEAD:") || $0.hasPrefix("FLOAT:") }
            XCTAssertEqual(trace, (first ? ["HEAD:1"] : []) + ["HEAD:2", "FLOAT:2", "HEAD:3"], style)
        }
    }

    func testFloatPageRunsWrapperBeforeEvenHeaderAndRestoresAssignments() throws {
        for action in ["@outputpage", "@opcol"] {
            let doc = try inTextColumn(#"""
            \noindent Ag\par
            \begin{figure}[p]\noindent F\rule{1pt}{300pt}\write16{FL:figure/\thepage}\end{figure}
            \noindent Bg\rule{1pt}{534pt}\par\noindent Cg\par\noindent Dg\par\noindent Eg
            \par\clearpage\typeout{FL:end/\number\track}
            """#, before: #"""
            \@twosidetrue\newcount\track\track=9
            \def\ps@fields{\def\@oddhead{O\thepage\hfil}\def\@evenhead{STALE\hfil}%
              \let\@oddfoot\@empty\let\@evenfoot\@empty}
            \let\stock\\#(action)\def\\#(action){\typeout{FL:pre/\thepage}%
              \ifnum\c@page=2 \typeout{FL:box/\ifvbox\@outputbox V\else X\fi/%
                \the\wd\@outputbox/\the\ht\@outputbox/\the\dp\@outputbox}\fi
              \def\@evenhead{\advance\track1\relax\typeout{FL:head/\thepage/\number\track}E\thepage\hfil}%
              \stock\typeout{FL:post/\thepage/\ifvoid\@outputbox E\else F\fi}}
            \pagestyle{fields}
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["O1AgBg", "E2F", "O3CgDgEg"], action)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FL:") },
                           ["FL:pre/1", "FL:post/2/E", "FL:pre/2", "FL:box/V/345.0pt/550.0pt/0.0pt",
                            "FL:head/2/10", "FL:figure/2", "FL:post/3/E", "FL:pre/3", "FL:post/4/E", "FL:end/9"], action)
        }
    }

    func testOutputBoxIsVisibleToTheHeaderAndConsumedBeforeTheFooter() throws {
        let style = #"""
        \def\ps@fields{%
          \def\@oddhead{\ifvoid\@outputbox V\else B\fi\hfil
            \typeout{BOX:\thepage/\the\wd\@outputbox/\the\ht\@outputbox/\the\dp\@outputbox}}%
          \def\@oddfoot{\hfil\ifvoid\@outputbox V\else B\fi\thepage}}
        \pagestyle{fields}
        """#
        for flush in [false, true] {
            let finish = flush ? #"\clearpage"# : #"\rule{1pt}{534pt}"#
            let doc = try inTextColumn(#"""
            \noindent Ag\par
            \begin{figure}[p]\noindent F\rule{1pt}{300pt}\end{figure}
            \begin{figure}[p]\noindent W\rule{1pt}{300pt}\end{figure}
            \noindent Bg\#(finish)\par\noindent Cg\par\noindent Dg\par\noindent Eg
            """#, before: style)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() },
                           ["BAgBgV1", "BFV2", "BWV3", "BCgDgEgV4"], "clearpage \(flush)")
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BOX:") },
                           (1...4).map { "BOX:\($0)/345.0pt/550.0pt/0.0pt" })
        }
    }

    func testFloatPageWrapperCannotReplaceTheSelectedMaterial() throws {
        for change in [#"\ht\@outputbox=0pt"#, #"\setbox\@outputbox=\box\voidb@x"#] {
            XCTAssertThrowsError(try inTextColumn(#"""
            \noindent Ag\par
            \begin{figure}[p]\noindent F\rule{1pt}{300pt}\end{figure}
            \noindent Bg\rule{1pt}{534pt}\par\noindent Cg\par\noindent Dg\par\noindent Eg
            """#, before: #"""
            \def\ps@fields{\def\@oddhead{H\thepage\hfil}\let\@oddfoot\@empty}
            \pagestyle{fields}
            \let\stock\@outputpage\def\@outputpage{\ifnum\c@page=2 \#(change)\fi\stock}
            """#)) { error in
                XCTAssertTrue(String(describing: error).contains("pending output box"), "\(change) \(error)")
            }
        }
    }

    func testCopyOfWaitingRegisterGetsItsOwnPhysicalWrite() throws {
        let body = #"\noindent A\par\begin{figure}[p]\noindent F\write16{PAGE:\thepage}\end{figure}\noindent B"#
        let doc = try inTextColumn(body, action: #"\setbox255\vbox{\copy\bx@A\unvbox255}"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["FAB", "F"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PAGE:") }, ["PAGE:1", "PAGE:2"])
    }

    func testChangingAWaitingListOrRegisterCannotLoseAFloat() throws {
        for action in [#"\let\@deferlist\@empty"#, #"\global\let\@deferlist\@empty"#,
                       #"\setbox\held\box\bx@A"#, #"\wd\bx@A=12pt"#,
                       #"\global\setbox\bx@A=\copy\bx@A"#, #"\global\count\bx@A=1"#,
                       #"\global\let\bx@A\bx@B"#, #"\@cons\@freelist\bx@A"#] {
            let body = here.replacingOccurrences(of: "[h]", with: "[p]")
            XCTAssertThrowsError(try inTextColumn(body, action: action), action) { error in
                XCTAssertTrue(String(describing: error).contains("waiting float"), "\(action): \(error)")
            }
        }
    }

    func testSpecialFloatOutputsAdvancePrimitiveMarksBeforeTheBodyShips() throws {
        let observe = #"\typeout{TRACE=\topmark/\firstmark/\botmark/\topmarks2/\firstmarks2/\botmarks2}"#
        for option in ["h", "t", "b", "p"] {
            let doc = try inTextColumn(#"""
            \mark{A}\noindent A\par\mark{B}\marks2{Z}%
            \begin{figure}[\#(option)]\noindent F\mark{In}\end{figure}%
            \#(observe)\mark{C}\marks2{M}\noindent E
            """#, action: observe)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TRACE=") },
                           ["TRACE=B/B/B/Z/Z/Z", "TRACE=B/A/C/Z/Z/M"], option)
        }
    }

    func testFirstFloatAfterOnlyMarksSkipsTheFirstSpecialPenalty() throws {
        let observe = #"\typeout{TRACE=\topmark/\firstmark/\botmark/\topmarks2/\firstmarks2/\botmarks2}"#
        let doc = try inTextColumn(#"""
        \mark{A}\mark{B}\marks2{Z}%
        \begin{figure}[p]\noindent F\end{figure}%
        \#(observe)\mark{C}\noindent E
        """#, action: observe)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TRACE=") },
                       ["TRACE=/A/B//Z/Z", "TRACE=B/A/C/Z/Z/Z"])
    }

    func testFootnoteInsertionAloneDoesNotActivateTheFirstFloatPenalty() throws {
        let observe = #"\typeout{TRACE=\topmark/\firstmark/\botmark}"#
        let doc = try inTextColumn(#"""
        \mark{A}\insert\footins{\hbox{Hello}}\mark{B}%
        \begin{figure}[t]\noindent F\end{figure}%
        \#(observe)\noindent X
        """#, action: observe, before: #"""
        \def\footnoterule{\kern-3pt\hrule width36pt height1pt\kern2pt}
        \skip\footins=10pt \dimen\footins=100pt
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TRACE=") }, ["TRACE=/A/B", "TRACE=B/A/B"])
    }

    func testShipoutStillSeesFirstMarkFromTheBoxlessFloatCycle() throws {
        let doc = try inTextColumn(#"""
        \mark{A}\mark{B}\marks2{Z}%
        \begin{figure}[p]\centering F\end{figure}%
        \mark{C}\noindent E
        """#, before: #"""
        \AddToHook{shipout/before}{\typeout{TRACE=\topmark/\firstmark/\botmark/\topmarks2/\firstmarks2/\botmarks2}}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TRACE=") }, ["TRACE=B/A/C/Z/Z/Z", "TRACE=C/C/C/Z/Z/Z"])
    }

    func testDepthChargedByKernAndRechargedNotePreservePhysicalFloatPages() throws {
        // The stock article and a delegating makecol produce the same DVI.
        // A kern charges the preceding depth. A smaller footins quota on the
        // next frame must not make a complete earlier note disappear.
        let depth = #"""
        \insert\footins{\hbox{\vrule width0pt height30pt X}}\newpage
        \hbox{\vrule width0pt height510pt depth5pt B}\kern0pt
        \begin{figure}[h]F\end{figure}
        """#
        let quota = #"""
        \vbox to500pt{\hbox{B}\vfil}\penalty0\insert\footins{\hbox{Y}}%
        \dimen\footins=5pt\nobreak\vskip60pt\penalty0\newpage
        \vbox to545pt{\hbox{C}\vfil}\begin{figure}[p]F\end{figure}
        """#
        for wrapper in ["", #"\let\savedmake\@makecol\def\@makecol{\savedmake}"#] {
            for (body, pages) in [(depth, ["X", "BF"]), (quota, ["B", "Y", "C", "F"])] {
                let document = try compile(#"""
                \documentclass{article}\makeatletter
                \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
                \newenvironment{figure}{\@float{figure}}{\end@float}
                \intextsep=12pt plus2pt minus2pt\def\footnoterule{}
                \pagestyle{empty}\flushbottom\#(wrapper)
                \begin{document}
                \#(body)
                \clearpage
                \end{document}
                """#)
                XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, pages)
            }
        }
    }

    func testClassedMarksAfterAMigratedFloatStayWithTheBody() throws {
        let doc = try inTextColumn(#"""
        \noindent A\mark{a}\marks2{Q}\begin{figure}[t]F\end{figure}%
        \mark{b}\marks2{R}B\par
        \typeout{TRACE=\topmark/\firstmark/\botmark/\topmarks2/\firstmarks2/\botmarks2}
        """#, action: #"\typeout{TRACE=\topmark/\firstmark/\botmark/\topmarks2/\firstmarks2/\botmarks2}"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TRACE=") }, ["TRACE=a/a/a/Q/Q/Q", "TRACE=a/a/b/Q/Q/R"])
    }

    func testMigratedFloatsOnlySeeEarlierMarksInTheirLine() throws {
        let observe = #"\typeout{TRACE=\topmark/\firstmark/\botmark}"#
        let doc = try inTextColumn(#"""
        \mark{A}\noindent A\mark{B}%
        \begin{figure}[t]\noindent F\end{figure}\mark{C}E%
        \begin{figure}[t]\noindent G\end{figure}\mark{D}T\par\#(observe)
        """#, action: observe)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TRACE=") }, ["TRACE=C/C/C", "TRACE=C/A/D"])
    }

    func testTopAndBottomRegistersAreVisibleAndTheirWritesFollowPaint() throws {
        let body = #"""
        \noindent A\write16{FL=A/\thepage}\par
        \begin{figure}[t]\noindent X\write16{FL=X/\thepage}\end{figure}
        \noindent B\write16{FL=B/\thepage}\par
        \begin{figure}[b]\noindent Y\write16{FL=Y/\thepage}\end{figure}
        \noindent C\write16{FL=C/\thepage}
        """#
        let action = #"""
        \def\@elt##1{\typeout{BOX=\number##1/\number\count##1/\number\ht##1}}%
        \@toplist\@botlist\let\@elt\relax
        """#
        let doc = try inTextColumn(body, action: action, before: #"""
        \def\topfigrule{\hrule width15pt height1pt\write16{FL=T}}
        \def\botfigrule{\hrule width12pt height2pt\write16{FL=B}}
        """#)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "XABCY")
        XCTAssertEqual(doc.pages.flatMap(\.rules).map(\.widthSP), [15 * 65536, 12 * 65536])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BOX=") }, ["BOX=252/50/447828", "BOX=251/52/447828"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FL=") },
                       ["FL=X/1", "FL=T", "FL=A/1", "FL=B/1", "FL=C/1", "FL=B", "FL=Y/1"])
    }

    func testMarginCopyAndDropFollowPhysicalWritesAndDestinations() throws {
        for (option, text) in [("t", "FFAB"), ("b", "FABF")] {
            let body = #"""
            \noindent A\par
            \begin{figure}[\#(option)]\noindent F\label{dest}\write16{FL=F}\end{figure}
            \noindent B
            """#
            let action = #"\setbox255\vbox{\copy\bx@A\unvbox255}"#
            let copy = try inTextColumn(body.replacingOccurrences(of: #"\label{dest}"#, with: ""), action: action)
            XCTAssertEqual(copy.pages.flatMap(\.runs).map(\.text).joined(), text)
            XCTAssertEqual(copy.messages.filter { $0 == "FL=F" }.count, 2)
            let page = try XCTUnwrap(inTextColumn(body).pages.first)
            XCTAssertEqual(page.anchors.map(\.id), ["dest"])
            let glyph = try XCTUnwrap(page.runs.first { $0.text == "F" })
            XCTAssertEqual(page.anchors.first?.xSP, glyph.xSP + glyph.advanceSP)
            XCTAssertEqual(page.anchors.first?.ySP, glyph.ySP)
            XCTAssertThrowsError(try inTextColumn(body, action: action)) { error in
                XCTAssertTrue(String(describing: error).contains("duplicate destination"), String(describing: error))
            }
            let drop = try inTextColumn(body, before: #"""
            \let\stock\@makecol
            \def\@makecol{\stock\setbox\@outputbox\vbox{\hbox{D}}}
            """#)
            XCTAssertEqual(drop.pages.flatMap(\.runs).map(\.text).joined(), "D")
            XCTAssertFalse(drop.messages.contains("FL=F"))
            XCTAssertTrue(drop.pages.flatMap(\.anchors).isEmpty)
        }
    }

    func testMixedTopAndWaitingRegistersHaveIndependentLifetimes() throws {
        let doc = try inTextColumn(#"""
        \noindent A\par
        \begin{figure}[t]\noindent T\label{top}\write16{FL=T/\thepage}\end{figure}
        \begin{figure}[p]\noindent P\label{later}\write16{FL=P/\thepage}\end{figure}
        \noindent B
        """#, action: #"\typeout{BOX=\number\count\bx@A/\number\count\bx@B/\ifvoid\bx@B V\else B\fi}"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["TAB", "P"])
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [["top"], ["later"]])
        XCTAssertTrue(doc.messages.contains("BOX=50/56/B"))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FL=") }, ["FL=T/1", "FL=P/2"])
    }

    func testChangedMarginQueuesCannotLeakBackIntoThePageBuilder() throws {
        for action in [#"\global\let\@toplist\@empty"#,
                       #"\global\def\@freelist{}"#,
                       #"\global\def\@deferlist{\@elt\bx@A}"#,
                       #"\global\let\bx@A\bx@B"#] {
            XCTAssertThrowsError(try inTextColumn(here.replacingOccurrences(of: "[h]", with: "[t]"),
                                                   action: action), action) { error in
                XCTAssertTrue(String(describing: error).contains("margin float"), "\(action): \(error)")
            }
        }
    }

    func testMarginRegistersRejoinFreeListAfterInlineOnes() throws {
        let doc = try inTextColumn(#"""
        \noindent A\par
        \begin{figure}[t]\noindent T\end{figure}
        \begin{figure}[h]\noindent H\end{figure}
        \begin{figure}[b]\noindent B\end{figure}
        \noindent Z\clearpage
        \def\@elt#1{\ifnum#1>249 \ifnum#1<253 \typeout{FREE=\number#1}\fi\fi}%
        \@freelist\let\@elt\relax
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["TAHZB"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FREE=") }, ["FREE=251", "FREE=252", "FREE=250"])
    }

    func testActiveListHelperRunsWithoutAChangedMakeColumn() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter\pagestyle{empty}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \let\stock\@comflelt
        \def\@comflelt#1{\typeout{ELT=\number#1}\stock#1}
        \begin{document}
        \begin{figure}[b]\noindent F\end{figure}
        \noindent A\clearpage
        \end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AF"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("ELT=") }, ["ELT=252"])
    }

    func testUnusedRuleLeavesStockDuplicateLabelsIntact() throws {
        let source = #"""
        \documentclass{article}\makeatletter\pagestyle{empty}
        \def\topfigrule{\errmessage{No top float here}}
        \begin{document}\noindent A\label{x}\par\noindent B\label{x}\clearpage\end{document}
        """#
        let checked = try compileProbe(source)
        let stock = try compileProbe(source.replacingOccurrences(
            of: #"\def\topfigrule{\errmessage{No top float here}}"#, with: ""))
        XCTAssertEqual(checked.document.messages, stock.document.messages)
        XCTAssertEqual(checked.document.pages.flatMap(\.anchors).map(\.id), ["x"])
        XCTAssertTrue(checked.document.messages.contains("Label 'x' multiply defined"))
        XCTAssertEqual(checked.auxiliary.files, stock.auxiliary.files)
    }

    func testTwoColumnOutputCannotSilentlySkipChangedTopRule() throws {
        let source = #"""
        \documentclass{article}\makeatletter\pagestyle{empty}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \def\topfigrule{\hrule width10pt height1pt}
        \begin{document}\twocolumn
        \begin{figure}[t]\noindent F\end{figure}
        \noindent A\clearpage
        \end{document}
        """#
        XCTAssertThrowsError(try compile(source)) { error in
            XCTAssertTrue(String(describing: error).contains("redefined topfigrule"), String(describing: error))
        }
    }

    private var wrappedWaitingColumn: String {
        #"""
        \textheight=96pt
        \let\originalStart\@startcolumn
        \def\@startcolumn{%
          \typeout{WF:before=[\meaning\@deferlist]}%
          \originalStart
          \typeout{WF:top=[\meaning\@toplist]}%
          \typeout{WF:room=\the\@colroom}}
        \edef\savedOutput{\the\output}\output{\savedOutput}
        """#
    }
    private var hereThenWaiting: String {
        #"""
        \noindent A\par
        \begin{figure}[ht]\noindent B\rule{2pt}{8pt}\write16{WF:B=\thepage}\end{figure}
        \begin{figure}[ht]\noindent C\rule{2pt}{48pt}\write16{WF:C=\thepage}\label{C}\end{figure}
        \typeout{WF:dead=\the\deadcycles,p=\the\outputpenalty}
        """#
    }

    func testWaitingColumnExposesTheLiveBoxAndDelaysItsWriteUntilClearpage() throws {
        let output = try inTextProject(hereThenWaiting, before: wrappedWaitingColumn)
        let pages = output.document.pages
        XCTAssertEqual(pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"])
        XCTAssertEqual(pages.map { $0.anchors.map(\.id) }, [[], ["C"]])
        XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("WF:") }, [
            "WF:dead=5,p=-10003", "WF:B=1", #"WF:before=[macro:->\@elt \bx@B ]"#,
            #"WF:top=[macro:->\@elt \bx@B ]"#, "WF:room=28.0pt", "WF:C=2"
        ])
        XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{C}{{}{2}{}{}{}}\n")
    }

    func testWaitingQueueChangesAndAnUnpairedNewpageRemainExplicit() throws {
        for action in [#"\global\setbox\bx@B\vbox{X}"#, #"\global\ht\bx@B=1pt"#,
                       #"\global\let\@deferlist\@empty"#, #"\xdef\@deferlist{\@deferlist\@deferlist}"#,
                       #"\global\advance\count\bx@B by 1\relax"#] {
            XCTAssertThrowsError(try inTextColumn(hereThenWaiting, action: action, before: wrappedWaitingColumn)) {
                XCTAssertTrue(String(describing: $0).contains("waiting float"), String(describing: $0))
            }
        }
        for change in [#"\def\@startcolumn{}"#, #"\def\@scolelt#1{}"#,
                       #"\let\start\@startcolumn\def\@startcolumn{\start\global\let\@toplist\@empty}"#,
                       #"\let\start\@startcolumn\def\@startcolumn{\start\global\advance\@colroom 1pt}"#] {
            XCTAssertThrowsError(try inTextColumn(hereThenWaiting, before: wrappedWaitingColumn + change))
        }
        XCTAssertThrowsError(try inTextColumn(hereThenWaiting + #"\newpage Z"#, before: wrappedWaitingColumn))
    }

    func testStandardOutputAlsoExecutesAChangedNextColumnProgram() throws {
        let plain = wrappedWaitingColumn.replacingOccurrences(
            of: #"\edef\savedOutput{\the\output}\output{\savedOutput}"#, with: "")
        XCTAssertNotEqual(plain, wrappedWaitingColumn)
        let result = try inTextProject(hereThenWaiting, before: plain)
        let saved = try inTextProject(hereThenWaiting, before: wrappedWaitingColumn)
        XCTAssertEqual(result.document.messages, saved.document.messages)
        XCTAssertEqual(result.auxiliary.files, saved.auxiliary.files)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(result.document.pages), try encoder.encode(saved.document.pages))
        let probes = result.document.messages.filter { $0.hasPrefix("WF:before") }
        XCTAssertEqual(probes, [#"WF:before=[macro:->\@elt \bx@B ]"#])
        // A global restore in the first group must not lose the
        // register transfer or its pending write in the second one.
        let once = plain.replacingOccurrences(of: #"\originalStart"# + "\n",
            with: #"\originalStart\global\let\@startcolumn\originalStart"# + "\n")
        XCTAssertNotEqual(once, plain)
        let reset = try inTextProject(hereThenWaiting, before: once)
        XCTAssertEqual(reset.document.messages, result.document.messages)
        XCTAssertEqual(reset.auxiliary.files, result.auxiliary.files)
        XCTAssertEqual(try encoder.encode(reset.document.pages), try encoder.encode(result.document.pages))
        let text = try inTextColumn(#"\noindent X\newpage\noindent Y"#, before: plain)
        XCTAssertEqual(text.messages.filter { $0.hasPrefix("WF:before") },
                       ["WF:before=[macro:->]", "WF:before=[macro:->]"])
    }

    func testNextColumnUsesTheDefinitionAtEachPageBreak() throws {
        let before = #"\let\start\@startcolumn\def\notify{\typeout{CALL:\thepage}\start}"#
        let later = try inTextColumn(#"X\newpage\gdef\@startcolumn{\notify}Y"#, before: before)
        let earlier = try inTextColumn(#"X\newpage\global\let\@startcolumn\start Y"#,
                                      before: before + #"\let\@startcolumn\notify"#)
        XCTAssertEqual(later.messages.filter { $0.hasPrefix("CALL:") }, ["CALL:3"])
        XCTAssertEqual(earlier.messages.filter { $0.hasPrefix("CALL:") }, ["CALL:2"])
        let live = before + #"\let\@startcolumn\notify"#
        XCTAssertThrowsError(try inTextColumn(#"\let\if@twocolumn\iftrue A\clearpage"#, before: live)) {
            XCTAssertTrue(String(describing: $0).contains("single native class column"), "\($0)")
        }
        XCTAssertThrowsError(try inTextColumn(#"\noindent A\cleardoublepage B"#, before: live + #"\@twosidetrue"#)) {
            XCTAssertTrue(String(describing: $0).contains("blank verso with a changed @startcolumn"), "\($0)")
        }
        XCTAssertThrowsError(try inTextColumn(#"\noindent A\par\insert\footins{\hbox{F}}"#, before: live)) {
            XCTAssertTrue(String(describing: $0).contains("ownership handoff"), "\($0)")
        }
    }

    func testLateNextColumnAndSpecialOutputChangesAreNotDropped() throws {
        let changed = #"\def\@startcolumn{\typeout{LATE}}"#
        for assignment in [changed, #"\global"# + changed] {
            XCTAssertThrowsError(try inTextColumn("A", action: assignment)) {
                XCTAssertTrue(String(describing: $0).contains("Changing @startcolumn inside"), "\($0)")
            }
        }
        for wrapper in ["@opcol", "@outputpage"] {
            let before = #"\let\Saved\\#(wrapper)\def\\#(wrapper){\Saved\#(changed)}"#
            XCTAssertThrowsError(try inTextColumn("A", before: before)) {
                XCTAssertTrue(String(describing: $0).contains("Changing @startcolumn inside"), "\($0)")
            }
        }
        let observe = #"""
        \let\start\@startcolumn\def\@startcolumn{\start}
        \let\specialout\@specialoutput\def\@specialoutput{\typeout{WATCH}\specialout}
        """#
        XCTAssertThrowsError(try inTextColumn(here, before: observe)) {
            XCTAssertTrue(String(describing: $0).contains("Changed @specialoutput"), "\($0)")
        }
    }

    func testWaitingFloatsCannotBypassAPendingInsertion() throws {
        let pending = hereThenWaiting.replacingOccurrences(of: #"\noindent A\par"#,
            with: #"\noindent A\par\insert\footins{\hbox{F}}"#)
        XCTAssertThrowsError(try inTextColumn(pending, before: wrappedWaitingColumn)) {
            XCTAssertTrue(String(describing: $0).contains("pending insertions"), String(describing: $0))
        }
    }

    func testWrappedHerePlacementUsesLiveMakeColumnAndReleasesItsRegister() throws {
        let original = try inTextColumn(here)
        let saved = #"\edef\keep{\the\output}"#
        for wrapper in [
            saved + #"\output{\keep}"#,
            #"\newtoks\keep\keep=\output\output{\the\keep}"#,
            saved + #"""
            \def\above{2}\def\below{-4}
            \def\dispatch{\ifnum\outputpenalty=\above\keep\typeout{WRONG}%
              \else\ifnum\outputpenalty=\below\unvbox255\else\keep\fi\fi}
            \output={\dispatch}
            """#,
            saved + #"\output{\ifnum\outputpenalty=-10000 \typeout{PAGE}\fi\keep}"#,
        ] {
            let doc = try inTextColumn(here, before: wrapper)
            XCTAssertEqual(doc.pages.count, 1)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "AgFloatBg")
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.xSP), original.pages.flatMap(\.runs).map(\.xSP))
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.ySP), original.pages.flatMap(\.runs).map(\.ySP))
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("MID:") }, [#"MID:macro:->\@elt \bx@A "#])
            XCTAssertTrue(doc.messages.contains("AFTER:macro:->"))
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FLOAT:") }, ["FLOAT:one"])
            XCTAssertFalse(doc.messages.contains("WRONG"))
            XCTAssertEqual(doc.messages.filter { $0 == "PAGE" }.count, wrapper.contains("PAGE") ? 1 : 0)
        }
    }

    func testObservableSpecialOutputFailsAtTheActualPlacement() throws {
        let saved = #"\edef\keep{\the\output}"#
        for (value, body) in [("-10004", here), ("-10003", here),
                             ("-10002", #"\noindent Ag \begin{figure}[h]Float\end{figure} Bg"#)] {
            let wrapper = saved + #"\output{\ifnum\outputpenalty=\#(value) \typeout{SPECIAL}\fi\keep}"#
            XCTAssertThrowsError(try inTextColumn(body, before: wrapper)) {
                XCTAssertTrue(String(describing: $0).contains("special float penalties"), "\($0)")
            }
        }
        // A new page discards the first penalty. No hold callback runs.
        let withoutHold = #"\output{\ifnum\outputpenalty=-10004 \typeout{HOLD}\fi\keep}"#
        let top = try inTextColumn(#"\begin{figure}[h]\noindent A\end{figure}\noindent B"#,
                                   before: saved + withoutHold)
        XCTAssertFalse(top.messages.contains("HOLD"))
        XCTAssertEqual(top.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testCustomOutputCannotDropOrDuplicateAnInTextRegister() throws {
        let wrapper = #"\edef\keep{\the\output}\output{\keep}"#
        for action in [#"\global\let\@midlist\@empty"#, #"\xdef\@midlist{\@midlist\@midlist}"#] {
            XCTAssertThrowsError(try inTextColumn(here, action: action, before: wrapper)) {
                XCTAssertTrue(String(describing: $0).contains("release the in-text floats"), "\($0)")
            }
        }
    }

    func testChangedSpecialHandlersAndNonemptyReinsertionCallbacksRemainExplicit() throws {
        let wrapper = #"\edef\keep{\the\output}\output{\keep}"#
        for change in [#"\def\@specialoutput{\typeout{SPECIAL}}"#, #"\def\@addtocurcol{\typeout{ADD}}"#,
                       #"\def\@reinserts{\typeout{INSERT}}"#, #"\def\@reinserts{\ifvoid\footins\typeout{VOID}\fi}"#] {
            XCTAssertThrowsError(try inTextColumn(here, before: change + wrapper))
        }
        let inert = #"""
        \newinsert\aside
        \def\other{\ifvoid\aside\else\insert\aside{\unvbox\aside}\fi}
        \def\@reinserts{\ifvoid\footins\else\insert\footins{\unvbox\footins}\fi
          \other\ifvbox\@kludgeins\insert\@kludgeins{\unvbox\@kludgeins}\fi}
        """#
        XCTAssertEqual(try inTextColumn(here, before: inert + wrapper).messages.filter { $0 == "FLOAT:one" },
                       ["FLOAT:one"])
    }

    func testASecondWrappedColumnStartsWithFreshPlacementRegisters() throws {
        let doc = try inTextColumn(#"""
        \def\trace{\typeout{Q:[\meaning\@midlist][\the\outputpenalty][\the\deadcycles]}}
        \noindent A\par\begin{figure}[ht]\noindent B\end{figure}\trace
        \newpage\trace\begin{figure}[ht]\noindent B\end{figure}\trace\noindent C
        """#, before: #"\edef\keep{\the\output}\output{\keep}"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "BC"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Q:") }, [
            #"Q:[macro:->\@elt \bx@A ][-10003][3]"#,
            "Q:[macro:->][-10000][0]",
            #"Q:[macro:->\@elt \bx@B ][-10003][1]"#,
        ])
    }

    func testOnlyTheContainingLineAdmitsAnInlineFloat() throws {
        let doc = try inTextColumn(#"""
        \def\trace{\typeout{Q:[\meaning\@midlist][\the\outputpenalty][\the\deadcycles]}}
        \noindent A \trace\begin{figure}[ht]\noindent B\end{figure}\trace C\par\trace
        """#, before: #"\edef\keep{\the\output}\output{\keep}"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Q:") }, [
            "Q:[macro:->][-10001][1]", "Q:[macro:->][-10001][1]",
            #"Q:[macro:->\@elt \bx@A ][-10002][3]"#,
        ])
    }

    func testChangedPlacementHelpersAndUnknownInsertionsStop() throws {
        let wrapper = #"\edef\keep{\the\output}\output{\keep}"#
        for name in ["addpenalty", "@next", "unskip", "lastbox"] {
            let changed = #"\def\\#(name){\typeout{SPECIAL}}"#
            XCTAssertThrowsError(try inTextColumn(here, before: changed + wrapper)) {
                XCTAssertTrue(String(describing: $0).contains("Changed " + name), "\($0)")
            }
        }
        let insert = #"\newinsert\aside\def\@reinserts{\ifvoid\aside\else\typeout{ASIDE}\fi}"#
        XCTAssertThrowsError(try inTextColumn(#"\noindent A\insert\aside{X}\par"# + here,
                                             before: insert + wrapper)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported insertion class"), "\($0)")
        }
        // A top figure of the same type cannot precede the figure
        // already placed here. It waits for the clear-page selection.
        let top = #"\par\begin{figure}[t]\noindent F\end{figure}X"#
        let delayed = try inTextColumn(here + top, before: wrapper)
        XCTAssertEqual(delayed.pages.map { $0.runs.map(\.text).joined() }, ["AgFloatBgX", "F"])
        let bottom = #"\par\begin{figure}[b]\noindent F\end{figure}X"#
        XCTAssertThrowsError(try inTextColumn(here + bottom, before: wrapper)) {
            XCTAssertTrue(String(describing: $0).contains("separate ownership handoff"), "\($0)")
        }
    }

    func testInTextTransferDoesNotHideReplacementOutput() throws {
        XCTAssertThrowsError(try inTextColumn(here, before: #"\output{\shipout\box255}"#)) {
            XCTAssertTrue(String(describing: $0).contains("custom output routine"), "\($0)")
        }
    }

    @discardableResult
    private func compare(_ name: String, preamble: String = "") throws -> PageDocument {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let row = try XCTUnwrap(expected.cases[name])
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        let document = try compile(source.replacingOccurrences(of: #"\begin{document}"#,
                                                               with: preamble + #"\begin{document}"#))
        let trace = document.messages.filter { $0.hasPrefix("COL:") }
        XCTAssertEqual(trace, row.trace, name)
        XCTAssertEqual(document.pages.count, row.referenceDocument.pages.count, name)
        for (page, original) in zip(document.pages, row.referenceDocument.pages) {
            XCTAssertEqual(page.widthSP, original.widthSP, name)
            XCTAssertEqual(page.heightSP, original.heightSP, name)
            XCTAssertEqual(page.runs.map {
                Reference.Run(texFont: $0.texFont, texSlot: $0.texSlot.map(Int.init), sizeSP: $0.sizeSP,
                    xSP: $0.xSP, ySP: $0.ySP, advanceSP: $0.advanceSP)
            }, original.runs, name)
            XCTAssertEqual(page.rules.map {
                Reference.Rule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP)
            }, original.rules, name)
            XCTAssertEqual(page.paintOrder ?? page.runs.indices.map { PaintStep(kind: "run", index: $0) },
                original.paintOrder, name)
        }
        return document
    }

    func testOneLineReachesThePhysicalPage() throws { try compare("01-one-line.tex") }
    func testNaturalCutsPreserveEveryFollowingPage() throws { try compare("02-natural-deep-tail.tex") }
    func testEntryCallbackChangesTheCurrentHelper() throws { try compare("03-entry-current-meaning.tex") }
    func testCopiesShipTheirOwnWrites() throws {
        let document = try compare("04-copy-output-writes.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:shipped=") }.count, 2)
    }
    func testDiscardedBodyDoesNotShipItsOldWrites() throws {
        let document = try compare("05-discard-output-write.tex")
        XCTAssertFalse(document.messages.contains { $0.hasPrefix("COL:shipped=") })
    }
    func testLastboxAndSplitKeepOriginalNodes() throws { try compare("06-lastbox-and-split.tex") }
    func testRepackingPreservesNaturalGlue() throws { try compare("07-natural-glue-repacking.tex") }
    func testLeadingWhatsitsKeepTheZeroGlyphPage() throws { try compare("08-leading-whatsit-cut.tex") }
    func testBaseFolioPosition() throws { try compare("09-frame-base.tex") }
    func testNaturalReturnedHeightMovesTheFolio() throws { try compare("10-frame-returned-kern.tex") }
    func testTopFloatReachesTheFrozenNativeColumn() throws {
        // The minimal probe class has no figure environment of its own.
        try compare("11-float-boundary.tex", preamble: #"""
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#)
    }
    func testFixedReturnedHeightKeepsTheFolio() throws { try compare("13-frame-fixed-height.tex") }
    func testChainedAssignmentsSeeBoxOwnership() throws { try compare("14-chained-assignment.tex") }
    func testOuterHBoxKeepsItsOwnWidth() throws { try compare("15-outer-hbox.tex") }
    func testOutputGroupLifetimeIncludesPhysicalWrites() throws { try compare("16-output-group-aftertokens.tex") }
    func testReturnedDepthMovesTheFolio() throws { try compare("17-frame-returned-depth.tex") }

    func testOuterBoxesDoNotAcquireParagraphStretch() throws {
        let source = try String(contentsOf: fixtures.deletingLastPathComponent()
                                .appendingPathComponent("outer-box-paragraph-stretch/main.tex"),
                                encoding: .utf8)
        let document = try compile(source)
        XCTAssertEqual(document.pages.count, 1)
        let page = try XCTUnwrap(document.pages.first)
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(page.runs.compactMap(\.texSlot), [65, 66, 67, 68, 69])
        let first = try XCTUnwrap(page.runs.first)
        // Observed in the pinned pdfTeX DVI, not calculated from this layout:
        // B/C are outer hboxes; only D/E and the explicit vskip add stretch.
        XCTAssertEqual(page.runs.map { $0.ySP - first.ySP },
                       [0, 786_432, 1_572_864, 3_320_491, 4_587_520])
        XCTAssertTrue(page.rules.isEmpty)
    }

    func testLocalMaximumDepthIsVisibleToShipoutAndRestoredForFollowingColumns() throws {
        let document = try compare("19-local-maxdepth-restoration.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:shipmaxdepth=") },
            Array(repeating: "COL:shipmaxdepth=0", count: 3))
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:bodymaxdepth=") },
            ["COL:bodymaxdepth=327680"])
    }
    func testGlobalMaximumDepthPersistsIntoFollowingColumns() throws {
        let document = try compare("20-global-maxdepth-persistence.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:shipmaxdepth=") },
            Array(repeating: "COL:shipmaxdepth=0", count: 3))
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:bodymaxdepth=") },
            ["COL:bodymaxdepth=0"])
    }

    func testReturnedIgnoreDepthRemainsExplicitBeforePhysicalOutput() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("18-ignore-depth-boundary.tex"), encoding: .utf8)
        for depth in ["-1000pt", "-1001pt"] {
            let program = source.replacingOccurrences(of: "-1000pt", with: depth)
            XCTAssertThrowsError(try compile(program)) {
                XCTAssertTrue(String(describing: $0).contains(
                    "Returned native column depth at or below -1000pt is unsupported"), String(describing: $0))
            }
        }
    }

    func testGloballySavedHelperBoxCanBeUsedOnTheFollowingPage() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \newbox\SavedHelperBox\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\global\setbox\SavedHelperBox\hbox{Z}}
        \begin{document}A\newpage\copy\SavedHelperBox\end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertEqual(try XCTUnwrap(document.pages.dropFirst().first).runs.compactMap(\.texSlot), [90])
    }
    func testHelperLocalDefinitionsRemainVisibleToShipoutHooks() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \def\ColumnScope{outside}\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\def\ColumnScope{inside}}
        \AddToHook{shipout/before}{\typeout{SCOPE:hook=\ColumnScope}}
        \begin{document}A\newpage\typeout{SCOPE:body=\ColumnScope}B\end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("SCOPE:") },
            ["SCOPE:hook=inside", "SCOPE:body=outside", "SCOPE:hook=inside"])
    }
    func testColorOnlyCarriedPrefixSurvivesBodyReplacement() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\textheight=20pt\makeatletter
        \let\OriginalColumn\@makecol\def\@makecol{\OriginalColumn}
        \begin{document}
        \noindent A\par\vskip0pt plus1fil\penalty-300
        \special{color rgb .25 .5 .75}\special{color push gray .5}
        \vskip100pt\penalty0
        \noindent B\special{color pop}C\special{color rgb 0 0 0}D
        \end{document}
        """#
        let original = try compile(source.replacingOccurrences(of: #"\def\@makecol{\OriginalColumn}"#, with: ""))
        let actual = try compile(source)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func explicitPaintOrder(_ pages: [BarenPage]) -> [BarenPage] {
            pages.map { original in
                var page = original
                page.trackPaintOrder()
                return page
            }
        }
        XCTAssertEqual(try encoder.encode(explicitPaintOrder(actual.pages)),
                       try encoder.encode(explicitPaintOrder(original.pages)))
    }
    func testMarkOnlyParagraphRetainsItsEmptyLineAndFollowingBaseline() throws {
        let document = try compile(#"\documentclass{article}\pagestyle{empty}\begin{document}\noindent\mark{A}\par X\end{document}"#)
        XCTAssertEqual(document.pages.count, 1)
        let run = try XCTUnwrap(document.pages.first?.runs.first)
        XCTAssertEqual(document.pages.first?.runs.count, 1)
        XCTAssertEqual(run.texSlot, 88)
        XCTAssertEqual(run.xSP, 9782559)
        XCTAssertEqual(run.ySP, 9651487)
    }
    func testPersistentParagraphChangesRemainExplicit() throws {
        let source = #"""
        \documentclass{article}\makeatletter\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\global\parindent=42pt}
        \begin{document}A\newpage B\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Persistent layout changes in a native column helper"), String(describing: $0))
        }
        for assignment in [#"\global\clubpenalty=701"#, #"\global\nullfont"#] {
            let changed = source.replacingOccurrences(of: #"\global\parindent=42pt"#, with: assignment)
            XCTAssertThrowsError(try compile(changed)) {
                XCTAssertTrue(String(describing: $0).contains("Persistent layout changes in a native column helper"), String(describing: $0))
            }
        }
    }
    func testHelperPageStateAssignmentRemainsVisibleToPhysicalShipout() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\pagegoal=60pt\pageshrink=4pt}
        \AddToHook{shipout/before}{\typeout{PAGE:ship=\number\pagegoal/\number\pageshrink}}
        \begin{document}A\newpage B\end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PAGE:") },
            ["PAGE:ship=3932160/262144", "PAGE:ship=3932160/262144"])
    }
    func testHyphenationTableChangesRemainExplicit() throws {
        let source = #"""
        \documentclass{article}\makeatletter\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\hyphenation{un-broken}}
        \begin{document}A\newpage B\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Hyphenation table changes in a native column helper"), String(describing: $0))
        }
    }

    // Same skips as the reference article class, but retain the small
    // self-contained test class for the live output routine.
    private let displaySetup = #"""
    \newbox\displayrow
    \abovedisplayskip=10pt plus 2pt minus 5pt
    \abovedisplayshortskip=0pt plus 3pt
    \belowdisplayshortskip=6pt plus 3pt minus 3pt
    \belowdisplayskip=\abovedisplayskip
    """#

    private let inspectDisplayRow = #"""
    \setbox\held\vbox{\unvcopy255\unskip\unskip\setbox\displayrow\lastbox
      \unskip\unskip\unpenalty\setbox\displayrow\lastbox
      \typeout{ROW=\number\wd\displayrow/\number\ht\displayrow/\number\dp\displayrow}}
    """#

    func testLastboxExposesTheNaturalDisplayAndTheShiftedNumberedRow() throws {
        let fraction = try inTextColumn(#"\noindent A.\[x=\frac{1}{2}\]Z."#,
                                        action: inspectDisplayRow, before: displaySetup)
        XCTAssertTrue(fraction.messages.contains("ROW=1733329/865699/449545"))
        let rule = try XCTUnwrap(fraction.pages.first?.rules.first)
        XCTAssertEqual(rule.xSP, 20_564_820)
        XCTAssertEqual(rule.ySP, 9_619_343)

        let numbered = try inTextColumn(#"\noindent A\par\begin{equation}x=Y\end{equation}Z."#,
                                        action: inspectDisplayRow, before: displaySetup)
        XCTAssertTrue(numbered.messages.contains("ROW=12192195/491520/163840"))
        let x = try XCTUnwrap(numbered.pages.first?.runs.first { $0.text == "x" })
        XCTAssertEqual(x.xSP, 19_217_244)
        XCTAssertEqual(x.ySP, 10_437_919)
    }

    func testShrunkDisplayMovesItsRuleAndExposesThePackedWidthToLastbox() throws {
        // Reference LaTeX DVI and \lastbox. The first two rows shrink to
        // fit a tag. In the last row the ink exceeds the declared 19pt.
        for (width, tag, dimensions, x, overfull) in [
            (46, #"\eqno(3)"#, "2686975/578893/163840", 10_119_111, false),
            (44, #"\leqno(3)"#, "2555903/578893/163840", 10_825_445, false),
            (19, "", "1245184/578893/0", 9_618_712, true)
        ] {
            let body = #"\noindent T$$\displaywidth=\#(width)pt\relax A\mskip18mu minus9mu \overline{B}\#(tag)$$Z."#
            let doc = try inTextColumn(body, action: inspectDisplayRow, before: displaySetup)
            XCTAssertTrue(doc.messages.contains("ROW=" + dimensions), "\(width)pt")
            XCTAssertEqual(doc.messages.contains { $0.contains("Overfull display math") }, overfull)
            let page = try XCTUnwrap(doc.pages.first)
            let letter = try XCTUnwrap(page.runs.first { $0.text == "B" })
            let rule = try XCTUnwrap(page.rules.first)
            XCTAssertEqual(letter.xSP, Int64(x))
            XCTAssertEqual(rule.xSP, letter.xSP)
            XCTAssertEqual(rule.widthSP, 529_977)
        }
    }

    func testSplitDisplayKeepsItsRuleAndOriginalInterlineGlue() throws {
        let doc = try inTextColumn(#"\noindent A.\[x=\frac{1}{2}\]Z."#,
            action: #"\setbox\held=\vsplit255 to16pt\setbox255=\vbox{\box\held\kern2pt\unvbox255}"#,
            before: displaySetup)
        let row = try XCTUnwrap(doc.pages.first?.runs.first { $0.text == "x" })
        XCTAssertEqual(row.ySP, 10_975_938)
        let rule = try XCTUnwrap(doc.pages.first?.rules.first)
        XCTAssertEqual(rule.xSP, 20_564_820)
        XCTAssertEqual(rule.ySP, 10_798_991)
    }

    func testDisplayPenaltiesCutBeforeAndAfterTheActualRow() throws {
        let doc = try inTextColumn(#"\noindent A.\[x=\frac{1}{2}\]Z."#,
            action: #"\typeout{COL=\number\wd255/\number\ht255/\number\dp255}"#,
            before: displaySetup + #"\predisplaypenalty=-10000 \postdisplaypenalty=-10000"#)
        XCTAssertEqual(doc.pages.map { $0.rules.count }, [0, 1, 0])
        XCTAssertEqual(doc.pages.flatMap(\.rules).first?.ySP, 8_898_447)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("COL=") },
            ["COL=22609920/36044800/0", "COL=12171625/36044800/327680", "COL=22609920/36044800/0"])
    }

    func testCopiedAndDiscardedDisplaysOwnTheirDeferredWrites() throws {
        let body = #"\noindent A\[x\hbox{y\write16{ROW=F/\thepage}}\]Z."#
        let copy = try inTextColumn(body, action: #"\setbox255=\vbox{\unvcopy255\unvbox255}"#, before: displaySetup)
        XCTAssertEqual(copy.messages.filter { $0.hasPrefix("ROW=") }, ["ROW=F/1", "ROW=F/1"])
        let drop = try inTextColumn(body, action: #"\setbox\held=\box255\setbox255=\vbox{\hbox{B}}"#,
                                    before: displaySetup)
        XCTAssertFalse(drop.messages.contains { $0.hasPrefix("ROW=") })
        XCTAssertEqual(drop.pages.flatMap(\.runs).map(\.text).joined(), "B")
        XCTAssertThrowsError(try inTextColumn(#"\noindent A\begin{equation}\label{e:x}x=Y\end{equation}B"#,
            action: #"\setbox255=\vbox{\unvcopy255\unvbox255}"#, before: displaySetup)) { error in
            XCTAssertTrue(String(describing: error).contains("duplicate destination"), String(describing: error))
        }
    }

    private let shapedDisplay = #"""
    \parshape=6 2pt 240pt 4pt 228pt 8pt 210pt 10pt 200pt 12pt 190pt 14pt 170pt
    \everydisplay{\typeout{DIMS=\number\displaywidth/\number\displayindent}}
    """#

    func testDisplayAndResumedLinesUseTheirOwnShapeEntries() throws {
        let body = #"\noindent Ag\[x=y\]Z.\[x=2\]B."#
        let doc = try inTextColumn(body, action: #"\setbox255=\vbox{\unvbox255}"#,
                                   before: displaySetup + "\n" + shapedDisplay)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("DIMS=") },
                       ["DIMS=13762560/524288", "DIMS=11141120/917504"])
        let tracked = doc.pages.flatMap(\.runs).filter { ["x", "Z", "B"].contains($0.text) }
        XCTAssertEqual(tracked.map(\.xSP), [15_408_494, 9_585_951, 14_499_562, 9_717_023])
        XCTAssertEqual(tracked.map(\.ySP), [9_651_487, 10_831_135, 11_617_567, 12_797_215])
    }

    func testHangAfterAndEveryDisplayUseTheActualMeasure() throws {
        for (settings, x, z) in [
            (#"\hangindent=22pt \hangafter=2 "#, Int64(20_028_782), Int64(10_241_311)),
            (#"\hangindent=-22pt \hangafter=-3 "#, 18_586_990, 8_799_519),
            (#"\everydisplay{\displaywidth=115pt \displayindent=21pt}"#, 13_147_502, 8_799_519)
        ] {
            let doc = try inTextColumn(#"\noindent Ag\[x=y\]Z."#, before: displaySetup + settings)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.first { $0.text == "x" }?.xSP, x, settings)
            XCTAssertEqual(runs.first { $0.text == "Z" }?.xSP, z, settings)
        }
    }

    func testShapedAlignmentPreservesTheShiftAcrossAForcedPageBreak() throws {
        let doc = try inTextColumn(#"\noindent Ag$$\halign to\displaywidth{#\hfil\cr x\cr\noalign{\penalty-10000}y\cr}$$Z."#,
            action: #"\setbox255=\vbox{\unvbox255}"#, before: displaySetup + "\n" + shapedDisplay)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Agx", "yZ."])
        let tracked = doc.pages.flatMap(\.runs).filter { ["x", "y", "Z"].contains($0.text) }
        XCTAssertEqual(tracked.map(\.xSP), [9_323_807, 9_323_807, 9_585_951])
        XCTAssertEqual(tracked.map(\.ySP), [10_306_847, 8_865_055, 10_306_847])
    }

    func testMarkOnlyLineAndVerticalDisplaySurviveUnboxing() throws {
        let doc = try inTextColumn(#"\noindent\mark{{a}{b}}\[\frac{1}{2}\]Z."#,
            action: #"\setbox255=\vbox{\unvbox255}"#, before: displaySetup + "\n" + shapedDisplay)
        XCTAssertEqual(doc.pages.first?.rules.first?.xSP, 16_041_247)
        XCTAssertEqual(doc.pages.first?.rules.first?.ySP, 9_619_343)
        for (body, expected) in [(#"\noindent Ag\par\[x\]Z."#, Int64(10_434_278)),
                                  (#"\noindent Ag\par$$x$$Z."#, Int64(10_437_919))] {
            let copy = try inTextColumn(body, action: #"\setbox255=\vbox{\unvbox255}"#, before: displaySetup)
            XCTAssertEqual(copy.pages.first?.runs.first { $0.text == "x" }?.ySP, expected, body)
        }
    }

    func testClassDisplaySkipsReachTheNativeColumn() throws {
        let body = #"\noindent A\[x\]Z."#
        // pdfTeX DVI with the external probe class, which sets no display skips.
        let doc = try inTextColumn(body)
        XCTAssertEqual(doc.pages.count, 1)
        let runs = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(runs.map(\.text).joined(), "AxZ.")
        XCTAssertEqual(runs.map(\.xSP), [8_799_519, 19_917_201, 8_799_519, 9_200_017])
        XCTAssertEqual(runs.map(\.ySP), [8_865_055, 9_651_487, 10_896_671, 10_896_671])

        // Profiles without these defaults still reject an unspaced handoff.
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertThrowsError(try inTextProject(body, engine: engine)) { error in
                XCTAssertTrue(String(describing: error).contains("Unspaced display"), String(describing: error))
            }
        }
    }

    func testFloatOnAnOverflowingLineWaitsForTheEarlierPageBreak() throws {
        let setup = #"\global\vsize=44pt \global\@colht=44pt \global\@colroom=44pt"#
        let action = #"\typeout{CUT:\thepage/\number\outputpenalty/\number\pagegoal/\number\pagetotal}"#
        for option in ["p", "h", "!h", "htbp"] {
            let body = #"""
            \noindent A\par\noindent B\par\noindent C\par
            \noindent Dg\begin{figure}[\#(option)]\noindent F\write16{PAGE:F/\thepage}\end{figure}\write16{PAGE:D/\thepage}
            """#
            let doc = try inTextColumn(setup + "\n" + body, action: action)
            let waits = option == "p"
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() },
                           waits ? ["ABC", "Dg", "F"] : ["ABC", "DgF"], option)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PAGE:") },
                           ["PAGE:D/2", waits ? "PAGE:F/3" : "PAGE:F/2"], option)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("CUT:") },
                           ["CUT:1/10000/2883584/3014656",
                            waits ? "CUT:2/-10000/36044800/655360" : "CUT:2/-10000/36044800/2676052"], option)
        }
    }

    func testDeferredHereFlagsRemainPromotedInAndOutOfTheOutputGroup() throws {
        for (room, option, expected) in [
            (#"\global\@colroom=46pt"#, "h", 51),
            (#"\global\dimen135=46pt"#, "!h", 35),
            (#"\let\Room\@colroom\global\Room=46pt{\Room=100pt}"#, "h", 51),
            (#"\global\vsize=46pt"#, "h", 49)
        ] {
            let body = #"""
            \#(room)
            \noindent A\par\noindent B\par\noindent C\par
            \noindent D\begin{figure}[\#(option)]\noindent F\write16{F=\thepage}\end{figure}
            \par\typeout{COUNT=\number\count\bx@A}\clearpage\typeout{COUNT=\number\count\bx@A}
            """#
            let doc = try inTextColumn(body, action: #"\typeout{COUNT=\number\count\bx@A}"#)
            let here = expected == 49
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, here ? ["ABCDF"] : ["ABCD", "F"], room)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("COUNT=") },
                           Array(repeating: "COUNT=\(expected)", count: 3), room)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F=") }, [here ? "F=1" : "F=2"], room)
        }
    }

    func testWaitingRegisterCopyCannotDuplicateADestination() throws {
        let body = #"\noindent A\par\begin{figure}[p]\noindent F\label{dest}\end{figure}\noindent B"#
        XCTAssertThrowsError(try inTextColumn(body, action: #"\setbox255\vbox{\copy\bx@A\unvbox255}"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate destination"), String(describing: $0))
        }
    }

    func testExplicitColumnHeightPacksTheStockBoxAndMovesItsFolioExactlyOnce() throws {
        for live in [false, true] {
            let action = live ? #"\let\saved\@makecol\def\@makecol{\saved}"# : ""
            let doc = try compile(#"""
            \documentclass{article}
            \makeatletter\flushbottom\#(action)
            \begin{document}
            \global\@colht=70pt\noindent Ag\par\vskip 0pt plus 1fil\noindent B\par\penalty-10000 C
            \end{document}
            """#)
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertEqual(doc.pages.first?.runs.first { $0.text == "B" }?.ySP, 12_797_215)
            XCTAssertEqual(doc.pages.map { $0.runs.last?.ySP }, [14_763_295, 46_220_575])
        }
    }

    func testCrowdedColumnTransfersAnActualEmptyBoxBeforeTheNextFloat() throws {
        let doc = try inTextColumn(#"""
        \global\advance\@colroom-538pt
        \begin{figure}[h]\noindent F\write16{FL=F/\thepage}\end{figure}
        \typeout{PH=F/\number\count\bx@A/\number\@colroom}\noindent B
        """#, action: #"""
        \typeout{PH=col/\thepage/\number\pagegoal/\number\pagetotal/\number\wd255}%
        \ifnum\c@page=1
          \setbox\held\vbox{\unvcopy255\setbox0\lastbox
            \edef\heldnode{PH=held/\ifvbox0 V\else H\fi/\number\ht0/\number\lastskip}%
            \typeout{\heldnode}\typeout{PH=write/\number\lastskip}}%
        \fi
        """#, before: #"\pagestyle{plain}"#)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PH=") }, [
            "PH=col/1/36044800/655360/0", "PH=held/V/0/655360", "PH=write/0", "PH=F/51/34286252",
            "PH=col/2/34286252/655360/22609920"
        ])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FL=") }, ["FL=F/2"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["1", "FB2"])
    }

    func testOnlyHerePlacementClearsTheHeadingFlagBeforeTheNextFloat() throws {
        for (first, expected) in [("h", "N"), ("t", "Y"), ("b", "Y"), ("p", "Y")] {
            let doc = try inTextColumn(#"""
            \noindent X\par\@nobreaktrue
            \begin{figure}[\#(first)]\noindent F\end{figure}
            \typeout{FLAG=\if@nobreak Y\else N\fi}
            \begin{figure}[h]\noindent G\end{figure}
            \typeout{FLAG=\if@nobreak Y\else N\fi}\noindent Next
            """#)
            let second = first == "t" ? "N" : expected
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FLAG=") }, ["FLAG=" + expected, "FLAG=" + second], first)
        }
    }

    func testHerePlacementReadsTheRestoredFlagAndRejectsChangedResetCode() throws {
        let doc = try inTextColumn(#"""
        \begin{figure}[h]\noindent F\@nobreaktrue\end{figure}
        \typeout{FLAG=\if@nobreak Y\else N\fi}\noindent B
        """#)
        XCTAssertEqual(doc.messages.first { $0.hasPrefix("FLAG=") }, "FLAG=N")
        XCTAssertThrowsError(try inTextColumn(#"""
        \@nobreaktrue\def\@nobreakfalse{\message{RESET}}
        \begin{figure}[h]\noindent F\end{figure}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("redefined @nobreakfalse"), String(describing: error))
        }
    }

    func testCrowdedDeferredFloatContributesItsPenaltyBeforeTheEmptyBox() throws {
        let observe = #"""
        \typeout{SIZE=\number\vsize/\number\@colroom}%
        \setbox\held\vbox{\unvcopy255\setbox0\lastbox
          \edef\saved{PEN=\number\lastnodetype/\number\lastpenalty/\number\lastskip}\typeout{\saved}%
          \unskip\edef\saved{PEN=\number\lastnodetype/\number\lastpenalty/\number\lastskip}\typeout{\saved}%
          \unpenalty\edef\saved{PEN=\number\lastnodetype/\number\lastpenalty/\number\lastskip}\typeout{\saved}}
        """#
        for (suffix, tail) in [
            ("", ["PEN=13/0/0", "PEN=13/0/0", "PEN=1/0/0"]),
            (#"\vskip4pt\relax"#, ["PEN=11/0/262144", "PEN=13/0/0", "PEN=11/0/-262144"]),
            (#"\@nobreaktrue"#, ["PEN=13/10000/0", "PEN=13/10000/0", "PEN=1/0/0"])
        ] {
            let doc = try inTextColumn(#"""
            \global\@colroom=12pt\relax\noindent Ag\par\#(suffix)
            \begin{figure}[h]\noindent F\end{figure}
            \typeout{ROOM=\number\@colroom}\noindent B
            """#, action: observe)
            XCTAssertEqual(doc.messages.first { $0.hasPrefix("SIZE=") }, "SIZE=1073741823/786432", suffix)
            XCTAssertEqual(Array(doc.messages.filter { $0.hasPrefix("PEN=") }.prefix(3)), tail, suffix)
            XCTAssertEqual(doc.messages.first { $0.hasPrefix("ROOM=") }, "ROOM=34286252", suffix)
        }
    }

    func testCrowdedFirstBoxKeepsTheShrinkOfItsAdjustedTopSkip() throws {
        // The helper clears twice. TeX returns the final empty box when
        // the adjusted topskip can shrink to zero, giving a third page.
        for (skip, observed, pages) in [
            ("2sp plus 3sp minus 2sp", "2/2", ["", "FB", ""]),
            ("-2sp plus 4sp", "0/0", ["", "FB", ""]),
            ("10pt plus 3pt minus 2pt", "655360/131072", ["", "FB"])
        ] {
            let doc = try inTextColumn(#"""
            \topskip=\#(skip)\relax\global\@colroom=12pt\relax
            \begin{figure}[h]\noindent F\end{figure}
            \noindent B
            """#, action: #"\typeout{EMPTY=\number\pagetotal/\number\pageshrink}"#)
            XCTAssertEqual(doc.messages.first { $0.hasPrefix("EMPTY=") }, "EMPTY=" + observed, skip)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, skip)
        }
    }

    func testEmptyColumnAfterHereFloatInsertsTheBaselineGlueOnce() throws {
        let doc = try inTextColumn(#"""
        \global\@colroom=14pt\relax\intextsep=0pt\relax
        \begin{figure}[!h]\noindent F\end{figure}
        \noindent B
        """#, action: #"""
        \setbox\held\vbox{\unvcopy255\setbox0\lastbox
          \edef\saved{TAIL=\number\pagetotal/\number\lastskip}\typeout{\saved}}
        """#)
        XCTAssertEqual(doc.messages.first { $0.hasPrefix("TAIL=") }, "TAIL=1441792/786432")
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["F", "B"])
    }

    func testCrowdedColumnAfterTextRetainsDepthAndPendingGlue() throws {
        for (prefix, total) in [(#"\noindent Ag\par"#, 782791),
                                (#"\noindent Ag\par\vskip4pt\relax"#, 1044935)] {
            let doc = try inTextColumn(#"""
            \global\@colroom=12pt\relax\#(prefix)
            \begin{figure}[h]\noindent F\write16{FL=F/\thepage}\end{figure}
            \noindent B
            """#, action: #"\typeout{PH=\number\pagegoal/\number\pagetotal}"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ag", "FB"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PH=") },
                           ["PH=1073741823/\(total)", "PH=34286252/655360"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FL=") }, ["FL=F/2"])
        }
    }

    func testOneAndAHalfBaselinesIsAStrictFloatEjectionThreshold() throws {
        for (room, pages) in [("18pt", ["B", "F"]), ("1179647sp", ["", "FB"])] {
            let doc = try inTextColumn(#"""
            \global\@colroom=\#(room)\relax
            \begin{figure}[h]\noindent F\end{figure}
            \noindent B
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, room)
        }
    }

    func testCrowdedColumnKeepsAdmittedTopBoxAndDoesNotPaintTwice() throws {
        let doc = try inTextColumn(#"""
        \global\@colroom=38pt\relax
        \begin{figure}[!t]\noindent F\write16{FL=F/\thepage}\end{figure}
        \typeout{PH=\thepage/\number\@colroom}\noindent B
        """#, action: #"\typeout{SIZE=\number\vsize/\number\@colroom}"#)
        XCTAssertEqual(doc.messages.first { $0.hasPrefix("SIZE=") }, "SIZE=36044800/731820")
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["F", "B"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FL=") || $0.hasPrefix("PH=") },
                       ["FL=F/1", "PH=2/36044800"])
    }

    func testVerticalHerePlacementUsesAdvancedRoomBeforeTheNextWrite() throws {
        let doc = try inTextColumn(#"""
        \global\advance\@colroom-504pt
        \begin{figure}[h]\noindent F\write16{FL=F/\thepage}\end{figure}
        \typeout{PH=F/\number\count\bx@A/\number\@colroom}\noindent B
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PH=") || $0.hasPrefix("FL=") },
                       ["PH=F/51/3014656", "FL=F/2"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["B", "F"])
    }

    func testNewpageKeepsZeroSkipButOmitsItForAZeroDepthLine() throws {
        // Remove the final vfil and inspect the actual node just before it.
        let doc = try inTextColumn(#"""
        \maxdepth=0pt\noindent Ag\par\newpage
        \maxdepth=0pt\noindent A\par\newpage
        \maxdepth=1pt\noindent Ag\par\newpage
        \noindent Z
        """#, action: #"""
        \setbox\held\vbox{\unvcopy255\unskip
          \edef\tail{\number\lastnodetype/\number\lastskip}\typeout{LAST:\tail}}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("LAST:") },
                       ["LAST:11/0", "LAST:1/0", "LAST:11/-65536", "LAST:1/0"])
    }

    func testAddPenaltyKeepsCancellationNodesBeforeTheSelectedBreak() throws {
        let inspect = #"""
        \typeout{CUT:\thepage/\number\pagetotal/\number\dp255}%
        \setbox\held\vbox{\unvcopy255\relax
          \edef\probe{\the\lastskip/\number\lastpenalty/\number\lastnodetype}%
          \typeout{TAIL:\probe}}
        """#
        for (word, space, setup, tail, total) in [
            ("Ag", "6pt plus 2pt", "", "-7.94444pt plus -2.0pt", 655360),
            ("Ag", "-3pt minus 1pt", "", "1.05556pt minus -1.0pt", 655360),
            ("A", "6pt plus 2pt", "", "-6.0pt plus -2.0pt", 655360),
            ("Ag", "0pt plus 2pt", "", "0.0pt plus 2.0pt", 782791),
            ("Ag", "9pt", #"\maxdepth=1pt"#, "-10.0pt", 717255)
        ] {
            let doc = try inTextColumn(#"\noindent \#(word)\par\vskip \#(space)\relax\addpenalty{-10000}\noindent B"#,
                                       action: inspect, before: setup)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [word, "B"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("CUT:") }, ["CUT:1/\(total)/0", "CUT:2/655360/0"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TAIL:") },
                           ["TAIL:\(tail)/0/11", "TAIL:0.0pt plus 1.0fil/0/11"])
        }
    }

    func testAddPenaltyRestoresGlueAndCanSelectAnEarlierCut() throws {
        let action = #"\typeout{CUT:\thepage/\number\outputpenalty/\number\pagetotal/\number\dp255}"#
        let body = #"\global\vsize=29pt\noindent g\par\vskip8pt\relax\addpenalty{-101}\noindent C\par\noindent D\par\noindent E\par\noindent B"#
        let doc = try inTextColumn(body, action: action)
        XCTAssertEqual(doc.messages.first { $0.hasPrefix("CUT:") }, "CUT:1/-101/1966080/0")
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["g", "CDEB"])
    }

    func testAddPenaltyWhileScanningLiteralGlueSeesThePrecedingSkip() throws {
        // A missing minus part makes scan_glue expand the next command
        // before the new skip has reached the page builder.
        let action = #"""
        \typeout{CUT:\number\pagetotal/\number\dp255}%
        \setbox\held\vbox{\unvcopy255\relax\edef\tail{\the\lastskip}\typeout{TAIL:\tail}}
        """#
        for (separator, total, tail) in [("", 1_176_007, "6.0pt plus 2.0pt"),
                                          (#"\relax"#, 655_360, "-7.94444pt plus -2.0pt")] {
            let body = #"\noindent Ag\par\vskip6pt plus 2pt\#(separator)\addpenalty{-10000}\noindent B"#
            let doc = try inTextColumn(body, action: action)
            XCTAssertEqual(doc.messages.first { $0.hasPrefix("CUT:") }, "CUT:\(total)/0")
            XCTAssertEqual(doc.messages.first { $0.hasPrefix("TAIL:") }, "TAIL:" + tail)
        }
    }

    func testOnlyMaterialBelowTextConsumesItsFinalDepth() throws {
        let folder = fixtures.deletingLastPathComponent().appendingPathComponent("column-trailing-depth")
        let defineFigures = #"""
        \documentclass{article}\makeatletter
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \floatsep=12pt plus2pt minus2pt \textfloatsep=20pt plus2pt minus4pt
        \def\footnotesize{\@setfontsize\footnotesize{8}{9.5}}
        \footnotesep=6.65pt\skip\footins=9pt plus4pt minus2pt
        \def\footnoterule{\kern-3pt\hrule width.4\columnwidth\kern2.6pt}
        \long\def\@makefntext#1{\parindent1em\noindent\hbox to1.8em{\hss\@makefnmark}#1}
        \makeatother
        """#
        let tests: [(String, String, [Int64])] = [
            ("top", "UAg", [8_657_523, 10_623_603, 14_763_295]),
            ("two-top", "UVAg", [8_657_523, 9_891_783, 11_857_863, 14_763_295]),
            ("clamp", "UAg", [8_657_523, 10_623_603, 14_701_400]),
            ("top-skip", "UAg", [8_657_523, 10_623_603, 14_439_256]),
            ("top-new", "UVAg", [8_657_523, 9_891_783, 11_857_863, 13_703_795]),
            ("bottom", "AgU", [8_865_055, 12_877_316, 14_763_295]),
            ("bottom-new", "AgU", [8_865_055, 11_264_402, 14_763_295]),
            ("note-top", "UAg11Note.", [8_657_523, 10_623_603, 13_607_605, 13_369_780, 14_578_265,
                                         14_763_295, 14_763_295, 14_763_295, 14_763_295, 14_763_295]),
            ("mixed", "UAgV", [8_657_523, 10_623_603, 12_877_316, 14_763_295])
        ]
        for (key, text, expected) in tests {
            let source = try String(contentsOf: folder.appendingPathComponent(key + ".tex"), encoding: .utf8)
            let article = #"\documentclass{article}"#
            XCTAssertTrue(source.contains(article), key)
            let doc = try compile(source.replacingOccurrences(of: article, with: defineFigures))
            XCTAssertEqual(doc.pages.count, 2, key)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.runs.map(\.text).joined(), text, key)
            XCTAssertEqual(page.runs.map(\.ySP), expected, key)
        }
    }

    func testMathDestinationsFollowARepackedColumnAndItsSelectedChoice() throws {
        let body = #"""
        \noindent $x+\mathchoice{\hbox{D\label{unused}}}{\hbox{B\label{mid}C}}{\hbox{S}}{\hbox{T}}+y$
        \par\noindent A\label{unused}\hyperlink{mid}{See}
        """#
        let base = try inTextProject(body)
        let moved = try inTextProject(body, action: #"\setbox255\vbox{\kern3pt\unvbox255}"#)
        for result in [base, moved] {
            let page = try XCTUnwrap(result.document.pages.first)
            XCTAssertEqual(page.anchors.map(\.id), ["mid", "unused"])
            let letter = try XCTUnwrap(page.runs.first { $0.text == "C" })
            XCTAssertEqual(page.anchors.first?.xSP, letter.xSP)
            XCTAssertEqual(page.anchors.first?.ySP, letter.ySP)
            XCTAssertEqual(page.runs.first { $0.text == "S" }?.link, "#mid")
            XCTAssertTrue(page.rules.isEmpty)
            XCTAssertEqual(result.auxiliary.files["main.aux"],
                           "\\newlabel{mid}{{}{1}{}{}{}}\n\\newlabel{unused}{{}{1}{}{}{}}\n")
            XCTAssertFalse(result.document.messages.contains { $0.contains("multiply defined") })
        }
        let before = try XCTUnwrap(base.document.pages.first?.anchors.first)
        let after = try XCTUnwrap(moved.document.pages.first?.anchors.first)
        XCTAssertEqual(after.ySP - before.ySP, 196608)
    }

    func testUnusedBoxDoesNotStealTheOnlyMathLabelWrite() throws {
        for stored in [#"\hbox{A\label{spot}}"#, #"\hbox{$a+\hbox{B\label{spot}}$}"#] {
            let output = try inTextProject(#"\setbox0="# + stored + #"\noindent $x+\hbox{X\label{spot}Y}$"#)
            let page = try XCTUnwrap(output.document.pages.first)
            XCTAssertEqual(page.anchors.map(\.id), ["spot"])
            XCTAssertEqual(page.anchors.first?.xSP, page.runs.first { $0.text == "Y" }?.xSP)
            XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{spot}{{}{1}{}{}{}}\n")
            XCTAssertFalse(output.document.messages.contains { $0.contains("multiply defined") })
        }
    }

    func testMathWriteRecoversAReadAheadLabelAfterColumnDiscard() throws {
        let body = #"\vsize=24pt\noindent Ag\par\label{dest}\noindent Bg\par\noindent $x+\hbox{C\label{dest}D}$"#
        let action = #"\ifnum\c@page=1 \setbox\held\box255\setbox255\vbox{\hbox{Only}}\fi"#
        let output = try inTextProject(body, action: action)
        let pages = output.document.pages
        XCTAssertEqual(pages.map { $0.anchors.map(\.id) }, [[], ["dest"]])
        let page = try XCTUnwrap(pages.last)
        let tag = try XCTUnwrap(page.runs.first { $0.text == "D" })
        XCTAssertEqual(page.anchors.first?.xSP, tag.xSP)
        XCTAssertEqual(page.anchors.first?.ySP, tag.ySP)
        XCTAssertFalse(output.document.messages.contains { $0.contains("multiply defined") })
        XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{dest}{{}{2}{}{}{}}\n")
        let kept = try inTextColumn(body)
        XCTAssertEqual(kept.pages.map { $0.anchors.map(\.id) }, [["dest"], []])
        XCTAssertEqual(kept.messages.filter { $0.contains("multiply defined") }.count, 1)
    }

    func testMathBoxCopyAndDiscardKeepDestinationsAndWritesTogether() throws {
        let saved = #"\setbox0=\hbox{A $x+\hbox{B\label{spot}C}$ D}"#
        let drop = try inTextProject(saved + #"\noindent Z"#)
        XCTAssertTrue(drop.document.pages.flatMap(\.anchors).isEmpty)
        XCTAssertNil(drop.auxiliary.files["main.aux"])
        let copy = try inTextProject(saved + #"\noindent Z\clearpage\noindent Y\copy0"#)
        XCTAssertEqual(copy.document.pages.map { $0.anchors.map(\.id) }, [[], ["spot"]])
        XCTAssertEqual(copy.auxiliary.files["main.aux"], "\\newlabel{spot}{{}{2}{}{}{}}\n")
        XCTAssertThrowsError(try inTextColumn(saved + #"\noindent\copy0\box0"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), String(describing: $0))
        }
    }

    func testNoFilesKeepsTheMathDestinationAndUnrepresentableLinksStillStop() throws {
        let output = try inTextProject(#"\noindent $a+\hbox{B\label{spot}C}$"#, before: #"\nofiles"#)
        XCTAssertEqual(output.document.pages.flatMap(\.anchors).map(\.id), ["spot"])
        XCTAssertNil(output.auxiliary.files["main.aux"])
        XCTAssertThrowsError(try inTextColumn(#"\noindent A\label{x}$\hbox{\hyperlink{x}{See}}$"#)) {
            XCTAssertTrue(String(describing: $0).contains("math box"), String(describing: $0))
        }
        XCTAssertThrowsError(try inTextColumn(#"\noindent A\leaders\hbox{$\hbox{B\label{loop}}$}\hskip32pt C"#)) {
            XCTAssertTrue(String(describing: $0).contains("leaders"), String(describing: $0))
        }
    }

    func testRepeatedLabelsInsideOneTextBoxStillUseTheFirstPosition() throws {
        let output = try inTextProject(#"\setbox0=\hbox{A\label{inbox}B\label{inbox}C}\noindent X\box0"#)
        let page = try XCTUnwrap(output.document.pages.first)
        XCTAssertEqual(page.anchors.map(\.id), ["inbox"])
        XCTAssertEqual(page.anchors.first?.xSP, page.runs.first { $0.text == "B" }?.xSP)
        XCTAssertEqual(output.auxiliary.files["main.aux"], String(repeating: "\\newlabel{inbox}{{}{1}{}{}{}}\n", count: 2))
        XCTAssertEqual(output.document.messages.filter { $0.contains("multiply defined") }.count, 1)
    }

    func testVerticalLabelsTravelWithTheirRuleAndAreWrittenOnThePageOfUse() throws {
        let body = #"""
        \setbox0=\vbox{\hbox{\vrule height4pt depth2pt width6pt}\kern1pt\label{lift}}
        \noindent A\clearpage\noindent B\box0 C
        """#
        let output = try inTextProject(body)
        let page = try XCTUnwrap(output.document.pages.last)
        XCTAssertEqual(output.document.pages.map { $0.anchors.map(\.id) }, [[], ["lift"]])
        let rule = try XCTUnwrap(page.rules.first)
        let placed = try XCTUnwrap(page.anchors.first)
        XCTAssertEqual(placed.xSP, rule.xSP)
        XCTAssertEqual(placed.ySP, rule.ySP + rule.heightSP + 65536)
        XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{lift}{{}{2}{}{}{}}\n")
    }

    func testVerticalLabelOwnershipStartsWhenTheBoxAppears() throws {
        let discarded = #"\setbox0=\vbox{\hbox{A}\label{spot}}\noindent X\label{spot}Y"#
        let output = try inTextProject(discarded)
        let page = try XCTUnwrap(output.document.pages.first)
        XCTAssertEqual(page.anchors.map(\.id), ["spot"])
        XCTAssertEqual(page.anchors.first?.xSP, page.runs.first { $0.text == "Y" }?.xSP)
        XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{spot}{{}{1}{}{}{}}\n")
        XCTAssertFalse(output.document.messages.contains { $0.contains("multiply defined") })

        let repeated = try inTextProject(#"\noindent X\vbox{\hbox{A}\label{tag}\kern1pt\label{tag}\hbox{B}}"#)
        XCTAssertEqual(repeated.document.pages.flatMap(\.anchors).map(\.id), ["tag"])
        XCTAssertEqual(repeated.auxiliary.files["main.aux"], String(repeating: "\\newlabel{tag}{{}{1}{}{}{}}\n", count: 2))
        XCTAssertEqual(repeated.document.messages.filter { $0.contains("multiply defined") }.count, 1)
        XCTAssertThrowsError(try inTextColumn(#"\setbox0=\vbox{\hbox{A}\label{x}}\noindent \copy0\box0"#))
    }

    func testLocalCommandsCanStartARuleParagraphInsideAPackedBox() throws {
        let body = #"""
        \newcommand\localword{C}
        \noindent X\vbox{\hsize=70pt\parindent=0pt
          \renewcommand*\localword{B}\newcommand\barwidth{8pt}
          \providecommand\barwidth{9pt}\DeclareRobustCommand\finalword{A}
          \rule[2pt]{\barwidth}{5pt}\finalword\localword\par}Y\localword
        """#
        let page = try XCTUnwrap(inTextColumn(body).pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "XABYC")
        let rule = try XCTUnwrap(page.rules.first)
        XCTAssertEqual(rule.widthSP, 8 * 65536)
        XCTAssertEqual(rule.heightSP, 5 * 65536)
        XCTAssertThrowsError(try inTextColumn(#"\noindent \vbox{\renewcommand\missing{X}\hbox{A}}"#))
    }

    func testStoredMathAndTextShareDestinationOwnership() throws {
        let box = #"\hbox{$x+\hbox{A\label{k}B}$}"#
        XCTAssertThrowsError(try inTextColumn(#"\setbox0="# + box + #"\noindent C\label{k}D \box0"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), String(describing: $0))
        }
        let body = #"\noindent $\hbox{A\label{k}B}$"#
        let written = try inTextProject(body + #" C\label{k}"#)
        let page = try XCTUnwrap(written.document.pages.first)
        XCTAssertEqual(page.anchors.map(\.id), ["k"])
        XCTAssertEqual(page.anchors.first?.xSP, page.runs.first { $0.text == "B" }?.xSP)
        XCTAssertEqual(written.auxiliary.files["main.aux"], String(repeating: "\\newlabel{k}{{}{1}{}{}{}}\n", count: 2))
        XCTAssertEqual(written.document.messages.filter { $0.contains("multiply defined") }.count, 1)

        let silent = try inTextProject(body + #"\clearpage\noindent C\label{k}"#, before: #"\nofiles"#)
        XCTAssertEqual(silent.document.pages.map { $0.anchors.map(\.id) }, [["k"], []])
        XCTAssertNil(silent.auxiliary.files["main.aux"])
    }

    func testRecoveredMathDestinationFollowsSetGlueInsideAStoredBox() throws {
        let action = #"\ifnum\c@page=1 \setbox\held\box255\setbox255\vbox{\hbox{Only}}\fi"#
        let body = #"""
        \vsize=24pt\noindent Ag\par\label{dest}\noindent Bg\par
        \noindent \hbox to 100pt{$x+\hbox{C\label{dest}D}+z$}
        """#
        let output = try inTextProject(body, action: action)
        XCTAssertEqual(output.document.pages.map { $0.anchors.map(\.id) }, [[], ["dest"]])
        let page = try XCTUnwrap(output.document.pages.last)
        let letter = try XCTUnwrap(page.runs.first { $0.text == "D" })
        XCTAssertEqual(page.anchors.first?.xSP, letter.xSP)
        XCTAssertEqual(page.anchors.first?.ySP, letter.ySP)
        XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{dest}{{}{2}{}{}{}}\n")
        XCTAssertFalse(output.document.messages.contains { $0.contains("multiply defined") })
    }

    func testRecoveredLabelInAnotherDiscardedBoxIsAvailableToRealOutput() throws {
        let action = #"\ifnum\c@page=1 \setbox\held\box255\setbox255\vbox{\hbox{Only}}\fi"#
        for box in [#"\hbox{U\label{dest}V}"#, #"\vbox{\hbox{U}\label{dest}}"#,
                    #"\hbox{$x+\hbox{C\label{dest}D}$}"#] {
            let body = #"""
            \noindent A\label{dest}B\par\clearpage
            \let\@makecol\kernelmake
            \setbox0=\#(box)
            \noindent X\label{dest}Y
            """#
            let output = try inTextProject(body, action: action)
            XCTAssertEqual(output.document.pages.map { $0.anchors.map(\.id) }, [[], ["dest"]], box)
            let page = try XCTUnwrap(output.document.pages.last)
            XCTAssertEqual(page.anchors.first?.xSP, page.runs.first { $0.text == "Y" }?.xSP, box)
            XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{dest}{{}{2}{}{}{}}\n", box)
            XCTAssertFalse(output.document.messages.contains { $0.contains("multiply defined") }, box)
        }
    }

    func testUnresolvedDuplicateTargetsInNestedBoxesStopExplicitly() throws {
        for material in [#"\vbox{\vbox{\hbox{A}\label{k}}\label{k}\hbox{B}}"#,
                         #"$\hbox{\hbox{A\label{k}}B\label{k}}$"#] {
            XCTAssertThrowsError(try inTextColumn(#"\noindent X"# + material)) {
                XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), String(describing: $0))
            }
        }
    }
}

// These observations describe emission, not later page building. A stored
// event index is not a replay key: a discarded scope can reuse that index.
#if DEBUG
extension NativeColumnOutputTests {
    private typealias BreakOrigin = EngineJob.PageBreakOrigin
    private typealias BreakEmission = EngineJob.PageBreakEmission

    private func observeBreaks(_ source: String, enabled: Bool = true) throws
        -> (result: EngineResult, document: PageDocument, trace: [BreakEmission]?) {
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                            fontProfile: .computerModern)
        if enabled { job.pageBreakEmissions = [] }
        let result = try job.run("main.tex")
        return (result, try XCTUnwrap(job.renderedDocument), job.pageBreakEmissions)
    }

    private func breakIndices(_ events: [EngineEvent]) -> [Int] {
        events.indices.filter {
            if case .pageBreak = events[$0] { return true }
            return false
        }
    }

    func testBreakEmissionCountsAlreadyFlushedTextAndDoesNotTagUntypedEvents() throws {
        let job = EngineJob(project: .memory([:]))
        job.pageBreakEmissions = []
        let point = SourcePoint(file: "main.tex", line: 1, column: 1)
        job.events = [.paragraph]
        job.pending = "Pending"
        job.pendingPoint = point

        job.emitPageBreak(.standalone)
        job.emit(.pageBreak) // Untyped emissions do not borrow an origin.

        XCTAssertEqual(job.events.count, 4)
        XCTAssertEqual(breakIndices(job.events), [2, 3])
        XCTAssertEqual(job.pageBreakEmissions, [.init(eventIndex: 2, origin: .standalone)])
        guard let pending = job.events.dropFirst().first, case let .text(text, source) = pending else {
            return XCTFail("Pending text must come before the observed page break")
        }
        XCTAssertEqual(text, "Pending")
        XCTAssertEqual(source, point)
        XCTAssertTrue(job.pending.isEmpty)
        XCTAssertNil(job.pendingPoint)
    }

    func testStockBreakCommandsKeepTheirOriginAndPrecedingText() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \noindent A\newpage\noindent B\clearpage\noindent C\cleardoublepage\noindent D
        \end{document}
        """#
        let run = try observeBreaks(source)
        let trace = try XCTUnwrap(run.trace)
        let stockClear = BreakOrigin.clearLead(isDouble: false, usesCustomSelection: false)
        XCTAssertEqual(trace.map(\.origin),
                       [.standalone, stockClear, .clearLead(isDouble: true, usesCustomSelection: false), stockClear])
        XCTAssertEqual(trace.map(\.eventIndex), breakIndices(run.result.events))
        let textBeforeEachBreak = trace.map { observed in
            run.result.events.prefix(observed.eventIndex).reversed().compactMap { event -> String? in
                if case .text(let value, _) = event, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return value.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return nil
            }.first
        }
        XCTAssertEqual(textBeforeEachBreak, ["A", "B", "C", "D"])
        XCTAssertEqual(run.document.pages.map { $0.runs.map(\.text).joined() }, ["A", "B", "C", "D"])
    }

    func testHeadingShortensOnlyTheFirstPageColumnRuleAndPrecedesBothColumns() throws {
        let document = try compile(#"""
        \documentclass{probe}\pagestyle{empty}\columnsep=10pt\columnseprule=1pt\relax
        \begin{document}
        \twocolumn[\hbox{H}\vskip3pt\noindent J\par]
        \noindent L\par\newpage\noindent R\par\newpage
        \noindent T\par\newpage\noindent U\par\end{document}
        """#)
        // LaTeX article at 10pt, dvitype coordinates in sp including the one-inch origin.
        XCTAssertEqual(document.pages.count, 2)
        let first = try XCTUnwrap(document.pages.first)
        let last = try XCTUnwrap(document.pages.last)
        XCTAssertEqual(first.runs.map(\.text), ["H", "J", "L", "R"])
        XCTAssertEqual(first.rules.map(\.xSP), [20_071_711])
        XCTAssertEqual(first.rules.map(\.ySP), [9_640_563])
        XCTAssertEqual(first.rules.map(\.widthSP), [65_536])
        XCTAssertEqual(first.rules.map(\.heightSP), [34_613_932])
        XCTAssertEqual(first.paintOrder, [PaintStep(kind: "run", index: 0), PaintStep(kind: "run", index: 1),
                                          PaintStep(kind: "run", index: 2), PaintStep(kind: "rule", index: 0),
                                          PaintStep(kind: "run", index: 3)])
        XCTAssertEqual(last.rules.map(\.ySP), [8_209_695])
        XCTAssertEqual(last.rules.map(\.heightSP), [36_044_800])
    }

    func testColumnBreakObservationDoesNotIncludePreambleOrChangeHeadingLayout() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \twocolumn[\hbox{First}\vskip3pt\noindent Second.\par]
        \noindent Left column.\newpage\noindent Right column.\par
        \end{document}
        """#
        let run = try observeBreaks(source)
        let ordinary = try observeBreaks(source, enabled: false)
        XCTAssertNil(ordinary.trace)
        XCTAssertEqual(try Baren.json(run.document), try Baren.json(ordinary.document))
        let trace = try XCTUnwrap(run.trace)
        let events = run.result.events
        let documentStart = try XCTUnwrap(events.firstIndex { if case .classDocument = $0 { return true }; return false })
        let firstWidth = try XCTUnwrap(events.firstIndex { if case .columnWidth(nil) = $0 { return true }; return false })
        let columnBreak = try XCTUnwrap(trace.first { $0.origin == .columnSwitch(toTwo: true) })
        let headingStart = try XCTUnwrap(events.firstIndex { if case .beginColumnHeading = $0 { return true }; return false })
        let headingEnd = try XCTUnwrap(events.firstIndex { if case .endColumnHeading = $0 { return true }; return false })
        let standalone = try XCTUnwrap(trace.first { $0.origin == .standalone })
        XCTAssertEqual(trace.filter { $0.origin == .columnSwitch(toTwo: true) }.count, 1)
        XCTAssertLessThan(firstWidth, documentStart)
        XCTAssertTrue(trace.allSatisfy { $0.eventIndex > documentStart })
        XCTAssertEqual(trace.map(\.eventIndex), breakIndices(events))
        XCTAssertLessThan(columnBreak.eventIndex, headingStart)
        XCTAssertLessThan(headingStart, headingEnd)
        XCTAssertLessThan(headingEnd, standalone.eventIndex)

        XCTAssertEqual(run.document.pages.count, 1)
        let page = try XCTUnwrap(run.document.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "FirstSecond.Leftcolumn.Rightcolumn.")
        let baselines: [(String, Int64, Int64)] = [
            ("F", 8_799_519, 8_657_523), ("S", 8_799_519, 9_640_563),
            ("L", 8_799_519, 10_295_923), ("R", 20_432_159, 10_295_923)
        ]
        for (letter, x, y) in baselines {
            let run = try XCTUnwrap(page.runs.first { $0.text == letter })
            XCTAssertEqual(run.xSP, x, letter)
            XCTAssertEqual(run.ySP, y, letter)
        }
    }

    func testCustomClearObservationDoesNotBorrowPrecedingStandaloneBreak() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\begin{document}X\newpage
        \output{\typeout{FINAL=\the\outputpenalty/\the\deadcycles}\setbox0\box255}
        \end{document}
        """#
        let run = try observeBreaks(source)
        let trace = try XCTUnwrap(run.trace)
        XCTAssertEqual(trace.map(\.origin), [.standalone, .clearLead(isDouble: false, usesCustomSelection: true)])
        XCTAssertEqual(trace.map(\.eventIndex), breakIndices(run.result.events))
        XCTAssertEqual(run.document.pages.count, 1)
        XCTAssertEqual(run.document.pages.flatMap(\.runs).map(\.text).joined(), "X")
        XCTAssertEqual(run.document.messages.filter { $0.hasPrefix("FINAL=") }, ["FINAL=-10001/1"])
    }
}
#endif
