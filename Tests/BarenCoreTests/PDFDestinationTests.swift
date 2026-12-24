import XCTest
@testable import BarenCore

final class PDFDestinationTests: XCTestCase {
    private func compile(_ body: String, profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let setup = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \topskip=10pt
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{empty}
        """#
        let text = "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": text, "probe.cls": setup],
                                        fontProfile: .computerModern, engineProfile: profile).document
    }

    private func clearWithDestinations(_ brk: String, before: String = "", after: String = #"\noindent X"#) throws -> PageDocument {
        try compile(#"""
        \pdfpagewidth=\paperwidth \pdfpageheight=\paperheight
        \makeatletter\newcount\calls
        \let\Primary\@makefcolumn
        \def\@makefcolumn#1{\Primary#1\global\advance\calls1\typeout{AT:call=\number\calls}}
        \#(before)%
        \write16{AT:before=\number\calls}%
        \pdfsavepos\pdfdest name{first}xyz\relax
        \write16{AT:pos=\the\pdflastxpos,\the\pdflastypos}%
        \pdfdest name{second}xyz\relax
        \#(brk)%
        \typeout{AT:after=\number\calls}
        \let\@makefcolumn\Primary
        \#(after)
        """#)
    }

    func testAlreadyShippedDestinationWarnsWhileReadingEveryMathChoice() throws {
        let duplicate = #"\hbox{\pdfdest name{demo}xyz\relax X}"#
        let alternatives = String(repeating: "{" + duplicate + "}", count: 4)
        let start = #"X\pdfdest name{demo}xyz\relax\newpage "#
        for formula in [#"$a\mathchoice"# + alternatives + "$", #"\[a\mathchoice"# + alternatives + #"\]"#] {
            let doc = try compile(start + formula + #"\pdfdest name{next}xyz\relax"#)
            XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [["demo"], ["next"]])
            XCTAssertEqual(doc.pages.first?.anchors.first?.xSP, 10_274_080)
            XCTAssertEqual(doc.pages.first?.anchors.first?.ySP, 8_865_055)
            XCTAssertEqual(doc.pages.last?.runs.filter { $0.text == "X" }.count, 1)
            XCTAssertEqual(doc.messages.filter { $0.contains("name{demo}") && $0.contains("duplicate ignored") }.count, 4)
        }
        let unselected = try compile(start + #"$a\mathchoice{"# + duplicate + "}{Y}{Z}{T}$")
        XCTAssertEqual(unselected.pages.map { $0.anchors.map(\.id) }, [["demo"], []])
        XCTAssertEqual(unselected.messages.filter { $0.contains("duplicate ignored") }.count, 1)
        XCTAssertFalse(unselected.pages[1].runs.contains { $0.text == "X" })
    }

    func testMathChoiceStillRejectsPendingAndLogicalDestinationsAndInvalidSyntax() throws {
        let item = #"\hbox{\pdfdest name{demo}xyz\relax X}"#
        let formula = #"$a\mathchoice"# + String(repeating: "{" + item + "}", count: 4) + "$"
        for start in [#"X\pdfdest name{demo}xyz\relax "#, #"\hypertarget{demo}{X}\newpage "#] {
            XCTAssertThrowsError(try compile(start + formula)) {
                XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
            }
        }
        // The Kelvin sign is canonically equivalent to K in Swift. A
        // non-ASCII physical name must still fail at the scanner.
        XCTAssertFalse(PDFLinkAnnotation.validName("\u{212a}"))
        let kelvin = formula.replacingOccurrences(of: "demo", with: "\u{212a}")
        XCTAssertThrowsError(try compile(#"X\pdfdest name{K}xyz\relax\newpage "# + kelvin)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported PDF named destination"), "\($0)")
        }
        let invalid = formula.replacingOccurrences(of: "xyz", with: "xyz zoom 2")
        XCTAssertThrowsError(try compile(#"X\pdfdest name{demo}xyz\relax\newpage "# + invalid)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported PDF named destination"), "\($0)")
        }
    }

    func testLeadingDestinationsReturnWithTheirSavePositionAndWritesFromEmptyClear() throws {
        // pdfLaTeX at the same 8.5 by 11 inch page size. The full-width
        // heading moves the returned whatsits to the first column below it.
        for (brk, y, calls) in [(#"\clearpage"#, 43_889_459, 1), (#"\onecolumn"#, 43_889_459, 1),
                               (#"\twocolumn"#, 43_889_459, 1), (#"\clearpage\clearpage"#, 43_889_459, 2),
                               (#"\twocolumn[{\noindent H}]"#, 43_441_631, 1)] {
            let doc = try clearWithDestinations(brk)
            XCTAssertEqual(doc.pages.count, 1, brk)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.anchors.map(\.id), ["first", "second"], brk)
            for anchor in page.anchors {
                XCTAssertEqual(PageCoordinateOrigin.texPosition(anchor.xSP), 8_799_518, brk)
                XCTAssertEqual(page.heightSP - PageCoordinateOrigin.texPosition(anchor.ySP), Int64(y), brk)
            }
            let events = (1...calls).map { "AT:call=\($0)" }
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("AT:") },
                           events + ["AT:after=\(calls)", "AT:before=\(calls)", "AT:pos=8799518,\(y)"], brk)
        }
    }

    func testLeadingDestinationsBelongToTheNextPhysicalPageOnly() throws {
        let doc = try clearWithDestinations(#"\clearpage"#, before: #"\noindent A\par\newpage"#,
                                            after: #"\noindent X\newpage\noindent\hyperlink{first}{Y}"#)
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [[], ["first", "second"], []])
        XCTAssertThrowsError(try clearWithDestinations(#"\clearpage"#, after: #"\noindent X\pdfdest name{first}xyz\relax"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), String(describing: $0))
        }
    }

    func testSavedAndDiscardedEmptyOutputBoxesOwnTheirDestinations() throws {
        let destination = #"\pdfdest name{first}xyz\relax "#
        let capture = destination + #"\newtoks\saved\saved=\output\output{\global\setbox9\box255}\clearpage\output=\saved "#
        let used = try compile(capture + #"\noindent X\box9"#)
        XCTAssertEqual(used.pages.flatMap(\.anchors).map(\.id), ["first"])
        let discarded = try compile(capture + #"\noindent X"#)
        XCTAssertTrue(discarded.pages.flatMap(\.anchors).isEmpty)
        let reclaimed = try compile(capture + destination + #"\noindent X"#)
        XCTAssertEqual(reclaimed.pages.flatMap(\.anchors).map(\.id), ["first"])
        XCTAssertThrowsError(try compile(capture + #"\box9\noindent X"# + destination)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), String(describing: $0))
        }
        let trailing = try compile(#"\noindent X\newpage"# + destination + #"\clearpage"#)
        XCTAssertEqual(trailing.pages.count, 1)
        XCTAssertTrue(trailing.pages.flatMap(\.anchors).isEmpty)
    }

    func testExpandedNameAndPositionOnTheShippedPage() throws {
        let doc = try compile(#"""
        \pdfdest name{document.1}xyz\relax
        \noindent A\pdfdest name{Mid}xyz\relax B\par
        \vskip 25pt\pdfdest name{Vert}xyz\relax
        \noindent C\newpage
        \ExplSyntaxOn
        \ifpdfprimitive\pdfdest\else\bad\fi
        \let\saved\tex_pdfdest:D
        \ExplSyntaxOff
        \def\name{P:two-2}\saved name{\name}XYZ\relax
        \noindent D
        """#)
        guard doc.pages.count == 2 else { return XCTFail("Wrong page count") }
        let first = doc.pages[0], second = doc.pages[1]
        XCTAssertEqual(first.anchors.map(\.id), ["document.1", "Mid", "Vert"])
        XCTAssertEqual(second.anchors.map(\.id), ["P:two-2"])
        let start = try XCTUnwrap(first.anchors.first)
        let mid = try XCTUnwrap(first.anchors.first { $0.id == "Mid" })
        let after = try XCTUnwrap(first.anchors.last)
        let run = try XCTUnwrap(first.runs.first)
        XCTAssertEqual(start.xSP, run.xSP)
        XCTAssertEqual(second.anchors.first?.ySP, start.ySP)
        XCTAssertLessThan(start.ySP, mid.ySP)
        XCTAssertEqual(mid.ySP, run.ySP)
        XCTAssertEqual(mid.xSP, run.xSP + run.advanceSP)
        XCTAssertEqual(after.ySP, mid.ySP + 25 * 65536)
    }

    /// Only the text of the broken link carries the mark, and it keeps its name.
    private func checkMissing(_ document: @autoclosure () throws -> PageDocument, _ name: String, text: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        do {
            let document = try document()
            let runs = document.pages.flatMap(\.runs)
            let marked = runs.filter { $0.unresolvedLink == true }
            XCTAssertEqual(marked.map(\.text).joined(), text, file: file, line: line)
            XCTAssertTrue(marked.allSatisfy { $0.link?.utf8.elementsEqual(("#" + name).utf8) == true },
                          file: file, line: line)
            XCTAssertTrue(runs.allSatisfy { $0.unresolvedLink != false }, file: file, line: line)
            XCTAssertEqual(document.messages.filter { $0.contains("missing destination") },
                ["Link warning: text link(s) reference 1 missing destination(s). First target: " + (name.isEmpty ? "(empty)" : name)],
                file: file, line: line)
        } catch { XCTFail("\(error)", file: file, line: line) }
    }

    func testMissingTextLinkHasNoAnnotationInTheDVI() throws {
        let source = #"\noindent\hyperlink{lost}{P}\hyperlink{Dest}{Q}\pdfdest name{Dest}xyz\relax"#
        let doc = try compile(source)
        checkMissing(doc, "lost", text: "P")
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "PQ")
        let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertFalse(bytes.contains("6c6f7374"))
        XCTAssertEqual(bytes.components(separatedBy: "/Dest <44657374>").count - 1, 2)
        XCTAssertEqual(bytes.components(separatedBy: "/ANN pdfmark").count - 1, 1)
        // A wrong mark would silently drop a link or write a dead one.
        var copy = doc
        for index in copy.pages[0].runs.indices { copy.pages[0].runs[index].unresolvedLink = nil }
        XCTAssertThrowsError(try copy.classicDVI()) {
            XCTAssertTrue(String(describing: $0).contains("text links do not match"), "\($0)")
        }
        copy = doc
        for index in copy.pages[0].runs.indices { copy.pages[0].runs[index].unresolvedLink = true }
        XCTAssertThrowsError(try copy.classicDVI()) {
            XCTAssertTrue(String(describing: $0).contains("text links do not match"), "\($0)")
        }
    }

    func testHyperrefStarredNamesRemainLiteralInAnchorsAndLinks() throws {
        let doc = try compile(#"""
        \def\starname{section*.1}\def\view{XYZ}
        \pdfdest name{\starname}\view\relax
        \noindent First\pdfdest name{section.1}xyz\relax\par
        \newpage\noindent\hyperlink{section*.1}{Back}
        """#)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(page.anchors.map(\.id), ["section*.1", "section.1"])
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.pages.last?.runs.compactMap(\.link).first, "#section*.1")
        let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertEqual(bytes.components(separatedBy: "/Dest <73656374696f6e2a2e31>").count - 1, 2)
        XCTAssertTrue(bytes.contains("/Dest <73656374696f6e2e31>"))
    }

    func testStarDoesNotMatchAnotherNameOrBypassDestinationChecks() throws {
        let dest = #"\pdfdest name{section*.1}xyz\relax "#
        checkMissing(try compile(dest + #"\noindent\hyperlink{section.1}{Back}"#), "section.1", text: "Back")
        XCTAssertThrowsError(try compile(dest + "X" + dest + "Y")) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"))
        }
    }

    func testStarredDestinationAlphabetAndLengthLimit() throws {
        let limit = "a" + String(repeating: "*", count: 255)
        let doc = try compile("X\\pdfdest name{" + limit + "}xyz\\relax Y")
        XCTAssertEqual(doc.pages.first?.anchors.first?.id, limit)
        for suffix in [" ", "/", "(", ")", "!", String(repeating: "*", count: 255)] {
            XCTAssertThrowsError(try compile("X\\pdfdest name{a*" + suffix + "}xyz\\relax Y")) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported PDF named destination"))
            }
        }
    }

    func testDestinationAloneDoesNotForceAnotherPage() throws {
        let first = try compile(#"\pdfdest name{First}xyz\relax\newpage\noindent X"#)
        XCTAssertEqual(first.pages.count, 1)
        XCTAssertEqual(first.pages.first?.anchors.map(\.id), ["First"])
        let last = try compile(#"\noindent X\newpage\pdfdest name{Last}xyz\relax"#)
        XCTAssertEqual(last.pages.count, 1)
        XCTAssertTrue(last.pages.flatMap(\.anchors).isEmpty)
        // A zero-sized box does start a page. A destination does not.
        let withBox = try compile(#"\null\pdfdest name{Box}xyz\relax"#)
        XCTAssertEqual(withBox.pages.first?.anchors.map(\.id), ["Box"])
    }

    func testUnusedBoxesAndVerticalList() throws {
        let doc = try compile(#"""
        \setbox1=\hbox{A\pdfdest name{Lost}xyz\relax}
        \setbox2=\hbox{B\pdfdest name{Used}xyz\relax C}
        \noindent X\box2 Y\par
        \vbox{\pdfdest name{Vert}xyz\relax}
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.id), ["Used", "Vert"])
        XCTAssertThrowsError(try compile(#"\setbox1=\hbox{A\pdfdest name{Dup}xyz\relax B}\noindent\copy1\box1"#))
    }

    func testHorizontalUnpackingRegistersTheActualDestination() throws {
        for unpack in [#"\unhbox0"#, #"\unhcopy0"#] {
            let doc = try compile(#"""
            \setbox0=\hbox{X\pdfdest name{Dest}xyz\relax Y}
            \noindent A\#(unpack) B\par\newpage
            \noindent\hyperlink{Dest}{P}\par
            """#)
            XCTAssertEqual(doc.pages.count, 2)
            let first = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(first.anchors.map(\.id), ["Dest"])
            let y = try XCTUnwrap(first.runs.first { $0.text == "Y" })
            XCTAssertEqual(first.anchors.first?.xSP, y.xSP)
            XCTAssertEqual(first.anchors.first?.ySP, y.ySP)
            XCTAssertEqual(doc.pages.last?.runs.first?.link, "#Dest")
            let dvi = String(decoding: try doc.classicDVI(), as: UTF8.self)
            XCTAssertEqual(dvi.components(separatedBy: "/Dest <44657374>").count - 1, 2)
        }
    }

    func testUnpackedLinksRequireTheActualDestinationBytes() throws {
        // Swift String considers these pairs canonically equal, but DVI names
        // and internal link targets are written as UTF-8 byte strings.
        let pairs = [("\u{e9}", "e\u{301}", "c3a9", "65cc81"), ("K", "\u{212a}", "4b", "e284aa")]
        func compileLink(_ id: String, _ target: String) throws -> PageDocument {
            let source = #"""
            \setbox0=\hbox{A\hypertarget{\#(id)}{}B}\noindent X\unhbox0 Q\par
            \noindent\hyperlink{\#(target)}{P}\par
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                            fontProfile: .computerModern).document
        }
        for (a, b, hexA, hexB) in pairs {
            let duplicate = #"""
            \setbox0=\hbox{A\hypertarget{\#(a)}{}B}\noindent X\unhbox0 Q\par\newpage
            \setbox0=\hbox{A\hypertarget{\#(b)}{}B}\noindent X\unhbox0 Q\par
            """#
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": duplicate],
                                                         fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains("duplicate anchor on shipped page 2"), "\($0)")
            }
            for (id, other, hex) in [(a, b, hexA), (b, a, hexB)] {
                let doc = try compileLink(id, id)
                let dvi = String(decoding: try doc.classicDVI(), as: UTF8.self)
                XCTAssertEqual(dvi.components(separatedBy: "/Dest <\(hex)>").count - 1, 2)
                XCTAssertTrue(doc.pages.flatMap(\.runs).allSatisfy { $0.unresolvedLink == nil })
                checkMissing(try compileLink(id, other), other, text: "P")
            }
        }
    }

    func testAdjacentLinksToEquivalentNamesStaySeparateThroughLayout() throws {
        // U+212A and K are equal as Strings. Neither word building, hyphen
        // merging nor reconstitution may give the second text the first link.
        let kelvin = "\u{212A}"
        // An unbroken word joins again at a cut between two links. The bundled
        // font does so only for one source position, as in a macro.
        for (first, second, width) in [("P", "Q", 300), ("f", "i", 300), ("re", "markable", 300),
                                       ("re", "markable", 30), ("remark", "remark", 300)] {
            for exactFirst in [true, false] {
                let (a, b) = exactFirst ? (kelvin, "K") : ("K", kelvin)
                let source = #"""
                \hyphenation{re-mark-able remark-remark}\def\twice#1{\hyperlink{#1}{remark}}
                \hsize=\#(width)pt\pretolerance=-1\tolerance=10000\rightskip=0pt plus 40pt
                \noindent A \#(first == second ? #"\twice{\#(a)}\twice{\#(b)}"#
                    : #"\hyperlink{\#(a)}{\#(first)}\hyperlink{\#(b)}{\#(second)}"#)\par
                \noindent\hypertarget{\#(kelvin)}{T}\par
                """#
                let label = "\(first)|\(second) at \(width), \(exactFirst ? "resolved first" : "missing first")"
                for profile in [BarenFontProfile.computerModern, .bundled] {
                    let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                       fontProfile: profile).document
                    let runs = doc.pages.flatMap(\.runs)
                    func text(_ name: String, _ mark: Bool?) -> String {
                        runs.filter { $0.link?.utf8.elementsEqual(("#" + name).utf8) == true && $0.unresolvedLink == mark }
                            .map(\.text).joined().replacingOccurrences(of: "-", with: "")
                    }
                    XCTAssertEqual(text(a, exactFirst ? nil : true), first, label)
                    XCTAssertEqual(text(b, exactFirst ? true : nil), second, label)
                    XCTAssertEqual(doc.messages.filter { $0.contains("missing destination") }.count, 1, label)
                }
            }
        }
    }

    func testEmptyTextLinkDisablesOnlyItself() throws {
        let body = #"\hyperlink{a}{Good}\hypertarget{a}{A}"#
        for (link, text) in [(#"\href{#}{Top}"#, "Top"), (#"\hyperlink{}{Empty}"#, "Empty")] {
            for (font, engine) in [(.bundled, .standard), (.computerModern, .standard), (.computerModern, .pdfTeX),
                                   (.computerModern, .dvi)] as [(BarenFontProfile, BarenEngineProfile)] {
                let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": #"\noindent "# + link + " " + body],
                                                   fontProfile: font, engineProfile: engine).document
                checkMissing(doc, "", text: text)
                let good = doc.pages.flatMap(\.runs).filter { $0.link == "#a" }
                XCTAssertEqual(good.map(\.text).joined(), "Good")
                XCTAssertTrue(good.allSatisfy { $0.unresolvedLink == nil })
                XCTAssertTrue(try Baren.html(doc).contains(##""link":"#","##))
                guard font == .computerModern, engine != .pdfTeX else { continue }
                let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
                XCTAssertEqual(bytes.components(separatedBy: "/ANN pdfmark").count - 1, 1)
                XCTAssertFalse(bytes.contains("/Dest <>"))
            }
        }
    }

    func testMissingEquivalentNamesAreCountedSeparately() throws {
        let source = "\\noindent\\hyperlink{K}{P} \\hyperlink{\u{212A}}{Q}"
        let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source]).document
        XCTAssertEqual(doc.messages.filter { $0.contains("missing destination") },
                       ["Link warning: text link(s) reference 2 missing destination(s). First target: K"])
    }

    func testDetachedDestinationAndRepeatedLabelsUsePhysicalAnchors() throws {
        let detached = #"\noindent A\hbox{X\pdfdest name{Dest}xyz\relax Y}\setbox1=\lastbox\par"#
        checkMissing(try compile(detached + #"\newpage\noindent\hyperlink{Dest}{P}"#), "Dest", text: "P")
        let repeated = try compile(#"""
        \noindent A\label{dest}B\par\newpage
        \setbox0=\hbox{X\label{dest}Y}\noindent C\unhbox0 D\par
        """#, profile: .dvi)
        XCTAssertEqual(repeated.pages.map { $0.anchors.map(\.id) }, [["dest"], []])
        XCTAssertEqual(repeated.messages.filter { $0.contains("multiply defined") }.count, 1)
        XCTAssertThrowsError(try compile(#"""
        \setbox0=\hbox{A\label{dest}B}\noindent X\unhcopy0 D\par
        \newpage\noindent P\unhbox0 Q\par
        """#, profile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor on shipped page 2"), "\($0)")
        }
    }

    func testUnpackedNestedDestinationAndRegluedDestination() throws {
        for contents in [
            #"{X\hbox{A\pdfdest name{Dest}xyz\relax Y}Z}"#,
            #"to100pt{X\hfil\pdfdest name{Dest}xyz\relax Y}"#
        ] {
            let doc = try compile(#"""
            \setbox0=\hbox \#(contents)
            \noindent\hyperlink{Dest}{P}\par\newpage
            \noindent A\unhcopy0 B\par
            """#)
            XCTAssertEqual(doc.pages.count, 2)
            let last = try XCTUnwrap(doc.pages.last)
            let y = try XCTUnwrap(last.runs.first { $0.text == "Y" })
            XCTAssertEqual(last.anchors.map(\.id), ["Dest"])
            XCTAssertEqual(last.anchors.first?.xSP, y.xSP)
            XCTAssertEqual(last.anchors.first?.ySP, y.ySP)
            XCTAssertEqual(doc.pages.first?.runs.first?.link, "#Dest")
        }
    }

    func testUnpackedDestinationsDoNotLeakOrSilentlyDuplicate() throws {
        let box = #"\setbox0=\hbox{X\pdfdest name{Dest}xyz\relax Y}"#
        let link = #"\noindent\hyperlink{Dest}{P}"#
        for second in [#"\unhbox0"#, #"\box0"#, #"\pdfdest name{Dest}xyz\relax B"#] {
            XCTAssertThrowsError(try compile(box + #"\noindent A\unhcopy0 B\par\newpage\noindent "# + second)) {
                XCTAssertTrue(String(describing: $0).contains("duplicate anchor on shipped page 2"), "\($0)")
            }
        }
        // Unpacking into another stored box doesn't register anything yet.
        let held = box + #"\setbox1=\hbox{A\unhcopy0 B}"#
        checkMissing(try compile(held + link), "Dest", text: "P")
        let doc = try compile(held + #"\noindent\box1\par "# + link)
        XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.id), ["Dest"])
    }

    func testUnpackingPreservesMathAndVerticalBoxDestinations() throws {
        for contents in [
            #"$x\hbox{a\pdfdest name{Dest}xyz\relax b}y$"#,
            #"X\vbox{\pdfdest name{Dest}xyz\relax\hbox{A}}Y"#
        ] {
            let doc = try compile(#"""
            \setbox0=\hbox{\#(contents)}
            \noindent A\unhbox0 B\par\newpage\noindent\hyperlink{Dest}{P}
            """#)
            XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [["Dest"], []])
            XCTAssertEqual(doc.pages.last?.runs.first?.link, "#Dest")
        }
    }

    func testDestinationOnUnshippedTerminalPageDoesNotResolveALink() throws {
        let pending = #"\noindent\hyperlink{Dest}{P}\newpage\pdfdest name{Dest}xyz\relax"#
        checkMissing(try compile(pending), "Dest", text: "P")
        let shipped = try compile(pending + #"\null"#)
        XCTAssertEqual(shipped.pages.map { $0.anchors.map(\.id) }, [[], ["Dest"]])
    }

    private func recompiled(_ body: String, noFiles: Bool = false, limit: Int = 5) throws -> CompilationOutput {
        let setup = #"\documentclass{baren}\makeatletter\def\saved{0}"# + (noFiles ? #"\nofiles"# : "")
        let source = setup + #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], maxPasses: limit,
                                        fontProfile: .computerModern, engineProfile: .pdfTeX)
    }

    private let provisionalDuplicate = #"""
    \setbox0=\hbox{X\pdfdest name{D}xyz\relax Y}
    \noindent A\unhcopy0\par\newpage
    \noindent B\ifnum\saved=0\relax\unhcopy0\else Z\fi\par
    """#
    private let writeSaved = #"\immediate\write\@auxout{\string\gdef\string\saved{1}}"#

    func testOnlyTheReturnedPassMustHaveUniqueDestinations() throws {
        // Real pdfTeX warns on pass one, then ships only the first D.
        for write in [writeSaved, #"\noindent W\write\@auxout{\string\gdef\string\saved{1}}\par"#] {
            let output = try recompiled(provisionalDuplicate + write)
            XCTAssertEqual(output.auxiliary.status, .stable)
            XCTAssertEqual(output.auxiliary.passes, 2)
            XCTAssertEqual(output.document.pages.map { $0.anchors.map(\.id) }, [["D"], []])
            XCTAssertEqual(output.document.pages.last?.runs.map(\.text).joined(),
                           write == writeSaved ? "BZ" : "BZW")
            XCTAssertNoThrow(try output.document.classicDVI())
        }
        let reversed = provisionalDuplicate.replacingOccurrences(of: "saved=0", with: "saved=1")
        let first = try recompiled(reversed + writeSaved, limit: 1)
        XCTAssertEqual(first.auxiliary.status, .passLimit)
        XCTAssertEqual(first.document.pages.map { $0.anchors.map(\.id) }, [["D"], []])
        XCTAssertThrowsError(try recompiled(reversed + writeSaved)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor on shipped page 2: D"), "\($0)")
        }
    }

    func testProvisionalMissingDestinationCanResolveAfterReplay() throws {
        let detached = #"""
        \noindent A\hbox{X\pdfdest name{D}xyz\relax Y}\ifnum\saved=0\relax\setbox1=\lastbox\fi\par
        """#
        let absent = #"\noindent A\ifnum\saved=0\relax Z\else\pdfdest name{D}xyz\relax Y\fi\par"#
        let link = #"\newpage\noindent B\hyperlink{D}{P}\par"#
        for first in [detached, absent] {
            let output = try recompiled(first + link + writeSaved)
            XCTAssertEqual(output.auxiliary.status, .stable)
            XCTAssertEqual(output.auxiliary.passes, 2)
            XCTAssertEqual(output.document.pages.map { $0.anchors.map(\.id) }, [["D"], []])
            XCTAssertEqual(output.document.pages.last?.runs.last?.link, "#D")
            XCTAssertFalse(output.document.messages.contains { $0.contains("missing destination") })
            let provisional = try recompiled(first + link + writeSaved, limit: 1)
            XCTAssertEqual(provisional.auxiliary.status, .passLimit)
            checkMissing(provisional.document, "D", text: "P")
        }
        let final = detached.replacingOccurrences(of: "saved=0", with: "saved=1")
        checkMissing(try recompiled(final + link + writeSaved).document, "D", text: "P")
    }

    func testNoFilesCycleAndPassLimitStillValidateTheReturnedDocument() throws {
        let conditional = #"\ifnum\saved=0\relax"# + writeSaved + #"\fi"#
        let cycle = try recompiled(provisionalDuplicate + conditional)
        XCTAssertEqual(cycle.auxiliary.status, .cycle)
        XCTAssertEqual(cycle.auxiliary.passes, 2)
        XCTAssertEqual(cycle.document.pages.map { $0.anchors.map(\.id) }, [["D"], []])

        let alternating = #"\ifnum\saved=0\relax"# + writeSaved
            + #"\else\immediate\write\@auxout{\string\gdef\string\saved{0}}\fi"#
        for (body, noFiles, limit) in [(provisionalDuplicate + writeSaved, false, 1),
                                       (provisionalDuplicate, true, 5),
                                       (provisionalDuplicate + alternating, false, 5)] {
            XCTAssertThrowsError(try recompiled(body, noFiles: noFiles, limit: limit)) {
                XCTAssertTrue(String(describing: $0).contains("duplicate anchor on shipped page 2: D"), "\($0)")
            }
        }
    }

    func testUnboxingVerticalDestinationsSplicesThemAtTheirGluePrefix() throws {
        let document = try compile(#"""
        \setbox0=\vbox{\pdfdest name{Before}xyz\relax
          \hbox{A}\vskip20pt\pdfdest name{Middle}xyz\relax\hbox{B}}
        \noindent X\par\unvbox0\noindent Z\par
        """#)
        let direct = try compile(#"""
        \noindent X\par\pdfdest name{Before}xyz\relax
        \nointerlineskip\hbox{A}\vskip20pt\pdfdest name{Middle}xyz\relax
        \nointerlineskip\hbox{B}\noindent Z\par
        """#)
        let page = try XCTUnwrap(document.pages.first)
        XCTAssertEqual(page.anchors.map(\.id), ["Before", "Middle"])
        let directPage = try XCTUnwrap(direct.pages.first)
        XCTAssertEqual(page.anchors.map(\.id), directPage.anchors.map(\.id))
        XCTAssertEqual(page.anchors.map(\.xSP), directPage.anchors.map(\.xSP))
        XCTAssertEqual(page.anchors.map(\.ySP), directPage.anchors.map(\.ySP))
        XCTAssertEqual(page.runs.map(\.text).joined(), "XABZ")
        XCTAssertEqual(page.anchors.map(\.xSP), [page.runs[0].xSP, page.runs[0].xSP])
    }

    func testOuterUnvcopyKeepsOnlyTheDestinationsActuallyShipped() throws {
        let setup = #"\setbox0=\vbox{\pdfdest name{Copy}xyz\relax\hbox{A}}\noindent X\par"#
        let doc = try compile(setup + #"\unvcopy0\ifvoid0\bad\fi\setbox0=\vbox{\pdfdest name{Unused}xyz\relax\hbox{B}}Z"#)
        XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.id), ["Copy"])
        XCTAssertThrowsError(try compile(setup + #"\unvcopy0\unvbox0"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
        }
    }

    func testSplitRemainderDestinationMovesToItsActualOutputPage() throws {
        let doc = try compile(#"""
        \setbox0=\vbox{\hbox{A}\penalty-10000\pdfdest name{Tail}xyz\relax\hbox{B}}
        \setbox1=\vsplit0 to16pt
        \box1\newpage\unvbox0
        \noindent\hyperlink{Tail}{Z}\par
        """#)
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [[], ["Tail"]])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "BZ"])
        XCTAssertEqual(doc.pages.last?.runs.last?.link, "#Tail")
        let dvi = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertEqual(dvi.components(separatedBy: "/Dest <5461696c>").count - 1, 2)
    }

    func testUnboxedDestinationsUseTheSecondColumnOfTheSamePage() throws {
        let doc = try compile(#"""
        \twocolumn
        \noindent A\par\newpage
        \setbox0=\vbox{\pdfdest name{Right}xyz\relax\hbox{B}\kern3pt
          \pdfdest name{Lower}xyz\relax\hbox{C}}
        \unvbox0
        """#)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(page.anchors.map(\.id), ["Right", "Lower"])
        let a = try XCTUnwrap(page.runs.first { $0.text == "A" })
        let b = try XCTUnwrap(page.runs.first { $0.text == "B" })
        XCTAssertEqual(page.anchors.map(\.xSP), [b.xSP, b.xSP])
        XCTAssertGreaterThan(b.xSP, a.xSP)
        XCTAssertLessThan(page.anchors[0].ySP, page.anchors[1].ySP)
    }

    func testMarginsAreInertForPlainXYZButCannotBeLostUnderAMatrix() throws {
        let target = #"\pdfdest name{P}xyz\relax "#
        let plain = #"\noindent A"# + target + "B"
        let scaled = #"\noindent A\hbox to0pt{\pdfsave\pdfsetmatrix{2 0 0 2}\hbox to0pt{\kern12pt "#
            + target + #"\hss}\pdfrestore\hss}B"#
        let start = try XCTUnwrap(compile(plain).pages.first?.anchors.first)
        let end = try XCTUnwrap(compile(scaled).pages.first?.anchors.first)
        XCTAssertEqual(end.xSP - start.xSP, 24 * 65536)
        XCTAssertEqual(end.ySP, start.ySP)
        let margin = #"\pdfdestmargin=3pt\relax "#
        let same = try XCTUnwrap(compile(margin + plain).pages.first?.anchors.first)
        XCTAssertEqual(same.xSP, start.xSP)
        XCTAssertEqual(same.ySP, start.ySP)
        XCTAssertThrowsError(try compile(margin + scaled))
        XCTAssertThrowsError(try compile(scaled + margin))
        XCTAssertThrowsError(try compile(margin + plain + #"\hbox{\pdfsave\pdfsetmatrix{2 0 0 2}\pdfrestore}"#))
    }

    func testBuiltInLinksAndTargetsCannotLoseMargins() throws {
        let linkMargin = #"\let\pad\pdflinkmargin\advance\pad by 1sp\relax "#
        for link in [#"\href{https://example.com}{X}"#, #"\hypertarget{A}{Y}\hyperlink{A}{X}"#] {
            _ = try compile(#"\pdflinkmargin=0pt\relax "# + link)
            for body in [linkMargin + link, link + linkMargin, #"\setbox1=\hbox{"# + link + "}" + linkMargin] {
                XCTAssertThrowsError(try compile(body)) { error in
                    XCTAssertTrue(String(describing: error).contains("PDF link margin"), "\(error)")
                }
            }
        }
        let matrix = #"\noindent\hbox{\pdfsave\pdfsetmatrix{2 0 0 2}\pdfrestore}"#
        let destMargin = #"\pdfdestmargin=-2pt\relax "#
        for target in [#"\hypertarget{B}{Y}"#, #"\label{B}"#] {
            _ = try compile(destMargin + target + "X")
            for body in [matrix + target + destMargin, destMargin + matrix + target, target + destMargin + matrix] {
                XCTAssertThrowsError(try compile(body)) { error in
                    XCTAssertTrue(String(describing: error).contains("PDF destination margin"), "\(error)")
                }
            }
        }
    }

    func testVerticalDestinationUsesItsOwnGluePrefix() throws {
        for saved in ["", #"\pdfsavepos"#] {
            let doc = try compile(#"\noindent A\par\vfill"# + saved + #"\pdfdest name{Last}xyz\relax\noindent B"#)
            let page = try XCTUnwrap(doc.pages.first)
            let spot = try XCTUnwrap(page.anchors.first)
            let last = try XCTUnwrap(page.runs.last)
            XCTAssertEqual(spot.ySP, last.ySP - 12 * 65536)
            XCTAssertTrue(page.rules.isEmpty)
            XCTAssertNil(page.paintOrder)
        }
        let start = try compile(#"\pdfdest name{First}xyz\relax\vspace*{24pt}\pdfdest name{After}xyz\relax X"#)
        let top = try XCTUnwrap(start.pages.first?.anchors.first)
        let after = try XCTUnwrap(start.pages.first?.anchors.last)
        XCTAssertEqual(after.ySP - top.ySP, 34 * 65536)
    }

    func testStarredSpaceKeepsEachDestinationAtItsGluePrefix() throws {
        let title = #"\pdfdest name{T}xyz\relax\noindent Title\vfill"#
        for (setup, shift) in [
            (#"\vspace*{0pt}"#, 0), (#"\vspace*{\fill}"#, 264),
            (#"\topskip=10pt plus 1fill\vspace*{2pt}"#, 265)
        ] {
            let page = try XCTUnwrap(compile(#"\pdfdest name{U}xyz\relax "# + setup + title).pages.first)
            let start = try XCTUnwrap(page.anchors.first)
            let target = try XCTUnwrap(page.anchors.last)
            let line = try XCTUnwrap(page.runs.first)
            XCTAssertEqual(target.ySP - start.ySP, Int64(10 + shift) * 65536, setup)
            XCTAssertEqual(line.ySP - target.ySP, 12 * 65536, setup)
        }
        let page = try XCTUnwrap(compile(#"""
        \pdfdest name{U}xyz\relax\vspace*{11pt plus 1fill}\pdfdest name{V}xyz\relax
        \vspace*{23pt plus 2fill}\pdfdest name{W}xyz\relax\noindent Title\vfill
        """#).pages.first)
        let y = try XCTUnwrap(page.anchors.first).ySP
        XCTAssertEqual(page.anchors.map { $0.ySP - y }, [0, 289 * 32768, 829 * 32768])
    }

    func testRunningDestinationsCannotDisappearThroughAnEmptyStyle() throws {
        for field in ["oddhead", "oddfoot"] {
            let setup = #"\makeatletter\let\dest\pdfdest\def\markhere{\dest name{F}xyz\relax}\def\@"#
                + field + #"{\markhere}\makeatother "#
            XCTAssertThrowsError(try compile(setup + "A")) { error in
                XCTAssertTrue(String(describing: error).contains("Changed running material"), "\(error)")
            }
            for reset in [#"\pagestyle{empty}"#, #"\thispagestyle{empty}"#] {
                let doc = try compile(setup + reset + "A")
                XCTAssertEqual(doc.pages.count, 1)
                XCTAssertTrue(doc.pages.flatMap(\.anchors).isEmpty)
            }
        }
        let live = #"\makeatletter\def\ps@custom{\def\@oddfoot{\pdfdest name{F}xyz\relax F}}\makeatother"#
        XCTAssertThrowsError(try compile(live + #"\pagestyle{custom} A"#))
    }

    func testOnePageEmptyStyleChecksTheSelectedProgramAtShipout() throws {
        let change = #"\makeatletter\def\ps@empty{\def\@oddfoot{\pdfdest name{F}xyz\relax}}\makeatother "#
        let select = #"\thispagestyle{empty}"#
        let alias = #"\makeatletter\let\ps@blank\ps@empty\makeatother "#
        for body in [
            change + select, select + change,
            alias + #"\thispagestyle{blank}\makeatletter\def\ps@blank{\typeout{BAD}}\makeatother "#,
            select + #"\makeatletter\def\@empty{\pdfdest name{F}xyz\relax}\makeatother "#
        ] {
            XCTAssertThrowsError(try compile(body + "X")) { error in
                XCTAssertTrue(String(describing: error).contains("Changed one-page empty style"), "\(error)")
            }
        }
        let selected = try compile(alias + change + #"\thispagestyle{blank}X"#)
        XCTAssertEqual(selected.pages.count, 1)
        XCTAssertTrue(selected.pages.flatMap(\.anchors).isEmpty)
        _ = try compile(change + "X")
    }

    func testCustomOnePageEmptyStyleKeepsItsCommand() throws {
        let alias = #"\let\ps@quiet\ps@empty\def\ps@empty{\def\@oddfoot{Changed}}"#
        let select = #"\makeatother\thispagestyle{quiet}"#
        let change = #"\makeatletter\def\ps@quiet{\def\@oddfoot{\pdfdest name{F}xyz\relax}}\makeatother "#
        for definition in [alias, #"\def\ps@quiet{\let\@oddhead\@empty\let\@oddfoot\@empty}"#,
                           #"\def\ps@quiet{\def\@oddhead{}\def\@oddfoot{}}"#, #"\def\ps@quiet{\ps@empty}"#] {
            let selected = #"\makeatletter"# + definition + select
            XCTAssertEqual(try compile(selected + "X").pages.count, 1)
            XCTAssertThrowsError(try compile(selected + change + "X")) { error in
                XCTAssertTrue(String(describing: error).contains("Changed one-page empty style"), "\(error)")
            }
            if definition != alias {
                _ = try compile(selected + #"\thispagestyle{empty}"# + change + "X")
            }
        }
    }

    func testTitleFieldsRespectLiveClassOptionsAndAssignmentOrder() throws {
        let setup = #"""
        \makeatletter
        \let\ifdraft\iffalse\let\ifcover\iftrue
        \def\ps@leaf{%
          \def\@oddhead{\hbox{}\pdfdest name{H}xyz\relax}\relax
          \let\@oddfoot\@empty
          \ifdraft\ifcover\def\@oddfoot{DRAFT}\else\relax\fi
          \else\ifdraft\def\@oddfoot{Unused}\fi\fi
          \ifcover\let\@oddhead=\@empty\fi}
        \makeatother\thispagestyle{leaf}
        """#
        let doc = try compile(setup + "X")
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertTrue(doc.pages.flatMap(\.anchors).isEmpty)
        for change in [#"\let\ifcover\iffalse"#, #"\let\ifdraft\iftrue"#,
                       #"\def\ps@leaf{\def\@oddhead{Y}}"#, #"\let\ifcover\ifnum"#] {
            XCTAssertThrowsError(try compile(setup + #"\makeatletter"# + change + #"\makeatother X"#))
        }
        let partial = #"\makeatletter\def\ps@leaf{\let\@oddhead\@empty}\makeatother\thispagestyle{leaf}"#
        XCTAssertThrowsError(try compile(partial + #"\makeatletter\def\@oddfoot{\pdfdest name{F}xyz\relax}\makeatother X"#))
    }

    func testUnsupportedNamesContextsAndActionsStop() throws {
        for item in [
            "num 1 xyz", "name{}xyz", "name{bad name}xyz", "name{pages}xyz",
            "name{baren-document}xyz", "name{baren-paper-style}xyz", "name{baren-document-view}xyz",
            "name{" + String(repeating: "x", count: 257) + "}xyz",
            "name{A}fit", "name{A}xyz zoom 2000", "name{A}fitr width 5pt height 4pt",
        ] {
            XCTAssertThrowsError(try compile("A\\pdfdest " + item + "\\relax B"), item)
        }
        let target = #"\pdfdest name{P}xyz\relax "#
        XCTAssertThrowsError(try compile("X" + target + "Y" + target))
        XCTAssertThrowsError(try compile("X$" + target + "$Y"))
        XCTAssertThrowsError(try compile(#"\noindent A\pdfliteral{q 1 0 0 1 10 12 cm}"# + target + #"\pdfliteral{Q}B"#))
        for format in [BarenEngineProfile.standard, .dvi, .pTeX, .upTeX] {
            XCTAssertThrowsError(try compile("A" + target, profile: format))
        }
    }
}
