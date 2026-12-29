import XCTest
@testable import BarenCore

final class ParagraphUnskipTests: XCTestCase {
    private func paragraph(_ body: String) throws -> PageDocument {
        let text = #"\documentclass{baren}\pagestyle{empty}\begin{document}\hsize=51pt\mathsurround=3pt\noindent "#
            + body + #"\par\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": text], fontProfile: .computerModern)
    }

    // TeX's resume_after_display starts a new horizontal list even when
    // the paragraph continues. Read the tail before adding any more nodes.
    func testDisplayResumesWithAnEmptyHorizontalTail() throws {
        let displays = [
            #"$$a=b$$"#, #"\abovedisplayskip=4pt $$a=b$$"#,
            #"$$\halign{#\hfil\cr a\cr}$$"#, #"\begin{equation}a=b\end{equation}"#
        ]
        let prefixes = [#"Hello\hskip3pt"#, #"Hello\spacefactor=1500\relax"#, #"Hello\penalty42"#, #"Hello\kern3pt"#]
        for display in displays {
            for before in prefixes {
                let doc = try paragraph(before + display
                    + #"\edef\check{\number\lastskip/\number\spacefactor/\number\lastpenalty/\number\lastkern}\typeout{PFX:\check}X"#)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:0/1000/0/0"], before + display)
            }
        }
    }

    func testLabelAfterDisplayDoesNotSwallowItsFollowingSpace() throws {
        func firstX(_ separator: String) throws -> Int64 {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}\makeatletter
            \def\record#1{\@bsphack\label{#1}\@esphack}
            \begin{document}\noindent Hello \begin{equation}a=b\end{equation}\#(separator)where.
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            let page = try XCTUnwrap(doc.pages.first)
            return try XCTUnwrap(page.runs.first { $0.text == "w" }).xSP
        }
        let noSpace = try firstX(#"\record{post}"#)
        // Original LaTeX with article, 10 pt: 9017972 - 8799519 sp.
        XCTAssertEqual(try firstX(#"\record{post} "#) - noSpace, 218_453)
        XCTAssertEqual(try firstX(" "), noSpace)
    }

    func testPackedKernAndPenaltyStayHiddenUntilUnpacking() throws {
        let doc = try paragraph(#"""
        \def\peek{\edef\seen{\number\lastskip/\number\lastkern/\number\lastpenalty}\typeout{PFX:node=\seen}}
        \setbox1=\hbox{\kern3pt\penalty42}
        \setbox0=\hbox{\copy1\kern4pt\penalty19\peek\unpenalty\peek\unkern\peek\unpenalty\unkern\peek}
        \typeout{PFX:packed=\number\wd0}
        \setbox2=\hbox{\unhcopy1\peek\unpenalty\peek\unkern\peek}
        \typeout{PFX:unpacked=\number\wd2}
        Z
        """#)
        // LaTeX, article, 10 pt. A copied hbox keeps its own kern and
        // penalty hidden even after removing the two nodes following it.
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:node=0/0/19", "PFX:node=0/262144/0", "PFX:node=0/0/0", "PFX:node=0/0/0",
            "PFX:packed=196608", "PFX:node=0/0/42", "PFX:node=0/196608/0", "PFX:node=0/0/0",
            "PFX:unpacked=0"
        ])
    }

    func testUnpenaltyDoesNotExposeGlueInsideAPackedBox() throws {
        let doc = try paragraph(#"""
        \def\peek{\edef\seen{\number\lastskip/\number\lastkern/\number\lastpenalty}\typeout{PFX:node=\seen}}
        \setbox1=\hbox{A\hskip3pt}
        \setbox0=\hbox{\copy1\penalty19\unpenalty\peek\unskip\peek}
        \typeout{PFX:packed=\number\wd0}
        \copy1\penalty19\unpenalty\peek\unskip\peek
        \setbox2=\hbox{\unhcopy1\penalty19\unpenalty\peek\unskip\peek}
        \typeout{PFX:unpacked=\number\wd2}
        Z
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:node=0/0/0", "PFX:node=0/0/0", "PFX:packed=688129",
            "PFX:node=0/0/0", "PFX:node=0/0/0",
            "PFX:node=196608/0/0", "PFX:node=0/0/0", "PFX:unpacked=491521"
        ])
    }

    func testLineBreakKeepsKernsInsidePackedBoxes() throws {
        // LaTeX, cmr10 at 10 pt. The first line is flush right, the
        // second starts at the left margin. A is 491521 sp wide.
        for (body, offset) in [
            (#"\hbox{A\kern3pt} B"#, 229_375),
            (#"\hbox{A\kern3pt}\hskip2pt B"#, 229_375),
            (#"\hbox{A\kern-2pt} B"#, 557_055),
            (#"\hbox{A\kern1pt\kern2pt} B"#, 229_375),
            (#"\hbox{\hbox{A\kern3pt}} B"#, 229_375),
            (#"\setbox1=\hbox{A\kern3pt}\copy1\hskip2pt B"#, 229_375),
            (#"\hbox{A\kern3pt} \unskip\hskip2pt B"#, 229_375),
            (#"A\hbox{\kern3pt} B"#, 229_375),
            (#"\setbox1=\hbox{\hbox{A\kern3pt}}\unhcopy1\hskip0pt B"#, 229_375),
            (#"\hbox{A}\kern3pt\hskip2pt B"#, 425_983),
            (#"A\kern3pt\hskip2pt B"#, 425_983),
            (#"\setbox1=\hbox{A\kern3pt}\unhbox1\hskip2pt B"#, 425_983)
        ] {
            let doc = try paragraph(#"\hsize=14pt\baselineskip=12pt\hfill "# + body)
            let page = try XCTUnwrap(doc.pages.first)
            let a = try XCTUnwrap(page.runs.first { $0.text == "A" })
            let b = try XCTUnwrap(page.runs.first { $0.text == "B" })
            XCTAssertEqual(a.xSP - b.xSP, Int64(offset), body)
            XCTAssertEqual(b.ySP - a.ySP, 12 * 65_536, body)
        }
    }

    func testPackedKernCountsWhenChoosingTheLineBreak() throws {
        let doc = try paragraph(#"\hsize=19pt\rightskip=0pt plus1fil\baselineskip=12pt X \hbox{A\kern3pt} B"#)
        let runs = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(runs.map(\.text), ["X", "A", "B"])
        let start = try XCTUnwrap(runs.first)
        XCTAssertEqual(runs.map { $0.ySP - start.ySP }, [0, 786_432, 1_572_864])
        XCTAssertEqual(runs.map { $0.xSP - start.xSP }, [0, 0, 0])
    }

    func testUndoingSkipKeepsTheKernInsideTheBox() throws {
        let doc = try paragraph(#"\hbox{A\kern3pt}\hskip2pt\unskip\message{LAST(\number\lastkern)}\hskip2pt B"#)
        XCTAssertTrue(doc.messages.contains("LAST(0)"))
        let runs = try XCTUnwrap(doc.pages.first).runs
        let a = try XCTUnwrap(runs.first { $0.text == "A" })
        let b = try XCTUnwrap(runs.first { $0.text == "B" })
        XCTAssertEqual(b.ySP, a.ySP)
        XCTAssertEqual(b.xSP - a.xSP, 819_201)
    }

    func testBoxedKernKeepsTheBuiltInClassLineBreakingMode() throws {
        // No explicit line settings. The space still selects TeX line
        // breaking for this paragraph, even for a zero-width kern.
        for kern in ["0pt", "3pt"] {
            let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent \hbox{A\kern"# + kern
                + "} " + String(repeating: "AA ", count: 22) + #"Z\par\end{document}"#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
            let runs = try XCTUnwrap(doc.pages.first).runs
            let first = try XCTUnwrap(runs.first)
            XCTAssertEqual(runs.prefix { $0.ySP == first.ySP }.map(\.text).joined(), String(repeating: "A", count: 33), kern)
            XCTAssertEqual(runs.map(\.text).joined(), String(repeating: "A", count: 45) + "Z", kern)
        }
    }

    func testPackedKernKeepsTheBoxIntactForFontExpansionAndProtrusion() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        let source = #"""
        \documentclass{probe}\begin{document}
        \hsize=14pt \parindent=0pt \baselineskip=12pt \rightskip=0pt plus1fil
        \lpcode\font65=125 \rpcode\font65=75 \pdfprotrudechars=2
        \pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2
        \noindent \hbox{A\kern3pt} B\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": cl],
                                    fontProfile: .computerModern, engineProfile: .pdfTeX)
        let runs = try XCTUnwrap(doc.pages.first).runs
        let a = try XCTUnwrap(runs.first { $0.text == "A" })
        let b = try XCTUnwrap(runs.first { $0.text == "B" })
        XCTAssertEqual(a.xSP - b.xSP, -81_920)
        XCTAssertEqual(b.ySP - a.ySP, 786_432)
    }

    // Widths and break positions from reference LaTeX, article, 10 pt.
    func testItalicCorrectionIsDiscardedAtAnInterwordBreak() throws {
        for end in [#"\textit{and }"#, #"\textit{and\hskip4pt}"#, #"\textit{and} "#,
                    #"\textit{and}\hskip4pt "#, #"{\itshape and\/ }"#, #"{\itshape and\/\hskip4pt}"#] {
            let page = try XCTUnwrap(paragraph(#"\baselineskip=12pt\hsize=44pt X Y Z "# + end + "Nextword.").pages.first)
            let runs = page.runs
            let x = try XCTUnwrap(runs.first?.xSP)
            let baseline = try XCTUnwrap(runs.first?.ySP)
            XCTAssertEqual(runs.prefix(7).map { $0.xSP - x },
                           [0, 645410, 1290821, 1845208, 2180168, 2548624, 0], end)
            XCTAssertEqual(runs.first { $0.text == "N" }?.ySP, baseline + 12 * 65536, end)
        }
    }

    func testRestoredItalicCorrectionIsDiscardedWithTheGlueAtAMarginBreak() throws {
        // Reference LaTeX, article at 10 pt. The second italic correction
        // in "of A of A." starts the chosen break in the narrow measure.
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (width, level, positions) in [
                (150, 0, [0, 334960, 909307, 1635299, 1970259, 2544606, 3036127]),
                (29, 0, [0, 334960, 842316, 1501250, 1836210, -31676, 459845]),
                (29, 2, [0, 328261, 844221, 1505961, 1834222, -31676, 459845])
            ] {
                let text = #"""
                \documentclass{baren}\pagestyle{empty}\begin{document}
                \rmfamily\lpcode\font65=125 \rpcode\font46=200
                \pdffontexpand\font 20 20 1 autoexpand\relax \itshape
                \lpcode\font111=75 \rpcode\font102=120
                \pdffontexpand\font 20 20 1 autoexpand\relax
                \pdfprotrudechars=2 \pdfadjustspacing=\#(level) \pretolerance=-1
                \baselineskip=12pt \hsize=\#(width)pt \parindent=0pt \noindent of \textup{A} of \textup{A}.\par
                \end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": text],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                let first = try XCTUnwrap(runs.first)
                XCTAssertEqual(runs.map { $0.xSP - first.xSP }, positions.map { Int64($0) })
                XCTAssertEqual(runs.last?.ySP, first.ySP + (width == 29 ? 12 * 65536 : 0))
            }
        }
    }

    func testPrimitiveItalicCorrectionCanPrecedeTheRestoredSkip() throws {
        // LaTeX DVI. The token program for textsc removes the space,
        // calls the correction primitive, then restores the skip.
        for (width, body, expected) in [(150, #"of\/\ A"#, 909307), (19, #"of\/\ A"#, 831597),
                                        (19, #"of\/\hskip3pt A"#, 860725),
                                        (19, #"of\/\ \unskip\hskip2pt A"#, 795189),
                                        (19, #"of \textup{\unskip\ B}"#, 840497)] {
            let text = #"""
            \documentclass{baren}\pagestyle{empty}\begin{document}
            \lpcode\font65=125 \rpcode\font46=200
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \itshape \lpcode\font111=75 \rpcode\font102=120
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1
            \hsize=\#(width)pt \parindent=0pt \baselineskip=12pt
            \noindent \#(body) of \textup{A}.\par\end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": text],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                let first = try XCTUnwrap(runs.first)
                let letter = try XCTUnwrap(runs.first { $0.text == "A" || $0.text == "B" })
                XCTAssertEqual(letter.xSP - first.xSP, Int64(expected))
                XCTAssertEqual(letter.ySP, first.ySP)
            }
        }
    }

    func testExplicitKernCannotStandInForAMeasuredItalicCorrection() throws {
        for body in [#"of\kern1pt\ \textup{A}"#, #"of\kern1pt\ \unskip\ B"#] {
            let header = #"\itshape\lpcode\font111=75 \rpcode\font102=120 \pdfprotrudechars=2 "#
            XCTAssertThrowsError(try paragraph(header + body), body) { error in
                XCTAssertTrue(String(describing: error).contains("Margin protrusion requires"), "\(error)")
            }
        }
    }

    func testSmallCapsRestoresSpaceAfterThePalatinoItalicCorrection() throws {
        let dist = try ReferenceTeX.current.distribution()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = #"""
        \documentclass{article}\pagestyle{empty}
        \usepackage[T1]{fontenc}\renewcommand{\rmdefault}{ppl}
        \usepackage{microtype}
        \begin{document}
        \rmfamily\itshape\noindent of \textsc{Glm} following.\par
        \end{document}
        """#
        try source.write(to: dir.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compileProject(entry: "main.tex", root: dir, maxPasses: 1, texmf: dist,
                fontProfile: .computerModern, engineProfile: profile).document
            let runs = doc.pages.flatMap(\.runs)
            let first = try XCTUnwrap(runs.first)
            XCTAssertEqual(runs.prefix(6).map(\.texFont), ["pplri8t", "pplri8t", "pplrc8t", "pplrc8t", "pplrc8t", "pplri8t"])
            XCTAssertEqual(runs.prefix(6).map { $0.xSP - first.xSP }, [0, 290976, 725471, 1258271, 1610846, 2302902])
        }
    }

    func testTrailingItalicGlueBeforeInlineMathBreaksAtTheKern() throws {
        for end in [#"\textit{and }"#, #"\textit{and} "#, #"\textit{and\hskip4pt}"#] {
            let doc = try paragraph(#"\mathsurround=0pt\hsize=65pt X Y Z up "# + end + "$D=11$ test.")
            let runs = try XCTUnwrap(doc.pages.first?.runs)
            let x = try XCTUnwrap(runs.first?.xSP)
            XCTAssertEqual(runs.prefix(9).map { $0.xSP - x },
                           [0, 768942, 1537884, 2215803, 2579893, 3221464, 3556424, 3924880, 0], end)
        }
    }

    func testRemovedItalicGlueRestoresTheCorrectionBeforeUnkern() throws {
        let observation = #"\unskip\edef\k{\number\lastkern}\typeout{K=\k}"#
        for end in [#"\textit{and }"#, #"\textit{and} "#, #"\textit{and\hskip4pt}"#] {
            let retained = try paragraph(end + observation + "Q")
            let removed = try paragraph(end + observation + #"\unkern Q"#)
            XCTAssertEqual(retained.messages, ["K=67721"], end)
            XCTAssertEqual(removed.messages, retained.messages, end)
            let a = try XCTUnwrap(retained.pages.first?.runs.last?.xSP)
            let b = try XCTUnwrap(removed.pages.first?.runs.last?.xSP)
            XCTAssertEqual(a - b, 67721, end)
        }
    }

    func testUnkernPeelsSingleNodesAfterABreakOpportunity() throws {
        for (suffix, tail, gap) in [
            (#"\kern3pt\unkern "#, "327680/0/0", 5),
            (#"\kern1pt\hskip2pt\unkern "#, "131072/0/0", 8),
            (#"\kern1pt\kern2pt\unkern "#, "0/65536/0", 6),
            (#"\kern1pt\kern2pt\unkern\unkern "#, "327680/0/0", 5),
            (#"\kern-1pt\hskip3pt\kern2pt\unkern\unskip\unkern "#, "327680/0/0", 5),
            (#"\kern-1pt\kern2pt\hskip2pt\unskip\unkern "#, "0/-65536/0", 4),
            (#"\kern4pt\penalty17 \unpenalty\unkern "#, "327680/0/0", 5),
            (#"\kern1pt\kern2pt\unkern\unkern\unskip "#, "0/0/0", 0)
        ] {
            let doc = try paragraph(#"A\hskip5pt "# + suffix +
                #"\edef\seen{\number\lastskip/\number\lastkern/\number\lastpenalty}\typeout{PFX:tail=\seen}B"#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:tail=" + tail], suffix)
            let runs = try XCTUnwrap(doc.pages.first).runs
            let a = try XCTUnwrap(runs.first { $0.text == "A" })
            let b = try XCTUnwrap(runs.first { $0.text == "B" })
            XCTAssertEqual(b.xSP - a.xSP, 491_521 + Int64(gap * 65_536), suffix)
            XCTAssertEqual(b.ySP, a.ySP, suffix)
        }
    }

    func testRepeatedUnskipKeepsTheExplicitKern() throws {
        let observe = #"\edef\k{\the\lastkern}\typeout{K=\k}"#
        for (left, right, width) in [(#"f\kern2pt"#, "i", Int64(331322)), (#"A\hskip2pt\kern2pt"#, "B", 753665)] {
            let doc = try paragraph(left + #"\hskip3pt\unskip\unskip"# + observe + right)
            XCTAssertEqual(doc.messages, ["K=2.0pt"])
            let runs = try XCTUnwrap(doc.pages.first).runs
            XCTAssertEqual(runs.count, 2)
            if runs.count == 2 { XCTAssertEqual(runs[1].xSP - runs[0].xSP, width) }
        }
    }

    func testRemovingInterveningNodesDoesNotReshapeFinishedCharacters() throws {
        for separator in [#"\hskip0pt\unskip "#, #"\ \unskip "#,
                          #"\kern1pt\hskip1pt\unskip\unkern "#, #"\penalty42\hskip1pt\unskip\unpenalty "#] {
            let runs = try XCTUnwrap(paragraph("f" + separator + "i").pages.first).runs
            XCTAssertEqual(runs.map(\.texSlot), [102, 105], separator)
            if runs.count == 2 { XCTAssertEqual(runs[1].xSP - runs[0].xSP, 200250, separator) }
        }
    }

    func testRemovedMathBoundaryGlueLeavesBothSurroundsIntact() throws {
        for separator in [#"\hskip2pt"#, " "] {
            let runs = try XCTUnwrap(paragraph("$x$" + separator + #"\unskip\unskip X"#).pages.first).runs
            XCTAssertEqual(runs.count, 2)
            if runs.count == 2 { XCTAssertEqual(runs[1].xSP - runs[0].xSP, 571164) }
        }
    }

    func testUndoAfterMathDiscretionaryPreservesTheFormulaAndLaterCharacters() throws {
        for pt in [0, 3] {
            for disc in [#"\discretionary{-}{}{}"#, #"\-"#] {
                let start = #"\mathsurround=\#(pt)pt $x"# + disc + #"$\hskip2pt\unskip"#
                for (tail, slots, width) in [(#"\penalty5\unpenalty\unskip "#, [120, 88], 374556),
                                              (#" Y\penalty5\unpenalty "#, [120, 89, 88], 866077),
                                              (#" Y\penalty5\unpenalty\hskip1pt\unskip "#, [120, 89, 88], 866077)] {
                    let text = start + tail + "X"
                    let runs = try XCTUnwrap(paragraph(text).pages.first).runs
                    XCTAssertEqual(runs.compactMap(\.texSlot).map(Int.init), slots, text)
                    let advance = try XCTUnwrap(runs.last).xSP - XCTUnwrap(runs.first).xSP
                    XCTAssertEqual(advance, Int64(width + pt * 65536), text)
                }
            }
        }
    }

    func testAdjacentSpaceLimitCountsAdditionalNodesAfterTheFirst() throws {
        let repeated = String(repeating: #"\ "#, count: 8192)
        for font in [#"\spaceskip=1sp\relax"#, #"\nullfont"#] {
            let start = "A{" + font + #"\ "# + repeated
            XCTAssertNoThrow(try paragraph(start + "}B"))
            XCTAssertThrowsError(try paragraph(start + #"\ }B"#)) {
                XCTAssertTrue(String(describing: $0).contains("Too many adjacent horizontal glue nodes"), "\($0)")
            }
        }
    }

    func testConsecutiveZeroSpacesAreRemovedOneAtATime() throws {
        for prefix in [#"\nullfont"#, #"\fontdimen2\font=0pt\fontdimen3\font=0pt\fontdimen4\font=0pt"#] {
            let start = #"\rightskip=0pt plus1fil ABCDE{"# + prefix + #"\ \ \ }\unskip\unskip"#
            for (last, expected) in [("", "ABCDE"), (#"\unskip"#, "ABCDEFGHIJKL")] {
                let doc = try paragraph(start + last + " FGHIJKL")
                let runs = try XCTUnwrap(doc.pages.first).runs
                let y = try XCTUnwrap(runs.first).ySP
                XCTAssertEqual(runs.filter { $0.ySP == y }.map(\.text).joined(), expected, start + last)
            }
        }
    }

    func testOnlyTheGlueBreakIsRemoved() throws {
        for (boundary, expected) in [(#"\discretionary{-}{}{}\hskip2pt"#, "ABCDE-"),
                                     (#"\kern2pt\hskip2pt"#, "ABCDEF"), (" ", "ABCDEF")] {
            let doc = try paragraph("A B C D E" + boundary +
                #"\unskip\penalty10000\hskip2pt F G H I J K L M N O P Q R S T U V W X Y Z"#)
            let runs = try XCTUnwrap(doc.pages.first).runs
            let y = try XCTUnwrap(runs.first).ySP
            XCTAssertEqual(runs.filter { $0.ySP == y }.map(\.text).joined(), expected, boundary)
        }
    }
}
