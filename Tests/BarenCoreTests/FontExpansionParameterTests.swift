import XCTest
@testable import BarenCore

final class FontExpansionParameterTests: XCTestCase {
    private func compile(_ source: String, _ engine: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                          fontProfile: .computerModern, engineProfile: engine)
    }

    func testSpacingParameterFollowsAssignmentAndGrouping() throws {
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try compile(#"""
            \let\adjust\pdfadjustspacing
            \def\showlevel{\typeout{A\number\adjust}}
            \showlevel{\afterassignment\showlevel\adjust=2\relax
              \advance\adjust by1\relax\showlevel}\showlevel
            {\global\adjust=-3\relax}\showlevel
            \multiply\adjust by 2\relax\showlevel
            \ifpdfprimitive\pdfadjustspacing\else\bad\fi X\bye
            """#, mode)
            XCTAssertEqual(document.messages, ["A0", "A2", "A3", "A0", "A-3", "A-6"])
        }
    }

    func testCodesUsePhysicalSizeAndSurviveAGroup() throws {
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try compile(#"""
            \font\A=cmr10 \font\other=cmr10 \font\B=cmr10 at 11pt
            \let\factor\efcode
            \def\showcodes{\typeout{\the\factor\A65/\the\efcode\font65/\the\efcode\B65}}
            \A\showcodes{\afterassignment\showcodes\factor\other65=500\relax}\showcodes
            \global\efcode\A65=-100\relax\showcodes
            \efcode\A65=1023\relax\showcodes
            \efcode\nullfont65=300\relax
            \typeout{\the\efcode\nullfont65/\the\efcode\A66}
            X\bye
            """#, mode)
            // pdfTeX clamps the weight. A different size and another slot
            // both retain the initial value of 1000.
            XCTAssertEqual(document.messages, ["1000/1000/1000", "500/500/1000", "500/500/1000",
                                               "0/0/1000", "1000/1000/1000", "300/1000"])
        }
    }

    func testWeightsAloneDoNotStretchLetters() throws {
        let source = #"\font\A=cmr10 \A\hsize=120pt\noindent One two three four five six seven eight nine.\par\bye"#
        let plain = try compile(source)
        let configured = try compile(#"\pdfadjustspacing=2\efcode\font65=0\relax "# + source)
        XCTAssertEqual(configured.pages.flatMap(\.runs).map(\.xSP), plain.pages.flatMap(\.runs).map(\.xSP))
        XCTAssertEqual(configured.pages.flatMap(\.runs).map(\.ySP), plain.pages.flatMap(\.runs).map(\.ySP))
        XCTAssertThrowsError(try compile(#"\efcode\font256=0 X\bye"#)) { error in
            XCTAssertTrue(String(describing: error).contains("eight-bit character code"), "\(error)")
        }
    }

    func testExpansionPrimitivesAreProfileSpecific() throws {
        let source = #"\ifdefined\pdfadjustspacing\bad\fi\ifdefined\efcode\bad\fi\ifdefined\pdffontexpand\bad\fi X\bye"#
        _ = try compile(source, .pTeX)
        _ = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                              fontProfile: .bundled, engineProfile: .pdfTeX)
    }

    func testAutoexpandUsesFontIdentityAndDoesNotCompleteAnAssignment() throws {
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try compile(#"""
            \font\A=cmr10 \font\alias=cmr10 \font\B=cmr10 at 11pt
            \let\expandfont\pdffontexpand
            \def\observe{\typeout{C\number\count105}}
            \count105=3\relax\afterassignment\observe
            \expandfont\A=41 49 10 AuToExPaNd\relax\count105=9\relax
            \setbox0=\vbox{\pdffontexpand\alias 40 40 10 autoexpand\relax}
            \font\C=cmr10 at 12pt
            \pdffontexpand\C 5 20 10 autoexpand\relax
            \pdffontexpand\C 0 20 10 autoexpand\relax
            \pdffontexpand\B 1200 901 121 autoexpand\relax
            \pdffontexpand\B 1000 500 100 autoexpand\relax
            \ifpdfprimitive\pdffontexpand\else\bad\fi X\bye
            """#, mode)
            XCTAssertEqual(document.messages, ["C9"])
        }
    }

    func testExpansionUsesTheParagraphLevelAndTheFontSurvivesGroups() throws {
        let declarations = [
            #"\pdfadjustspacing=2\relax\setup"#,
            #"\setup\relax\pdfadjustspacing=1"#,
            #"\pdfadjustspacing=1\relax{\pdfadjustspacing=0\relax\setup\relax}"#,
            #"\setbox0=\vbox{\setup\relax}\pdfadjustspacing=2"#
        ]
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            for declarations in declarations {
                let source = #"\font\A=cmr10 \A\def\setup{\pdffontexpand\A 20 20 1 autoexpand}"#
                    + declarations + #"\relax\parindent=0pt \parfillskip=0pt \hsize=914523sp "#
                    + #"\noindent AV\par{\pdfadjustspacing=0 \noindent AV\par}\noindent AV\par\bye"#
                let document = try compile(source, mode)
                let runs = document.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.horizontalPermille), [1005, 1005, nil, nil, 1005, 1005])
                XCTAssertEqual(runs.map(\.advanceSP), [493_979, 493_979, 491_521, 491_521, 493_979, 493_979])
                guard runs.count == 6 else { return XCTFail("Expected three AV pairs") }
                XCTAssertEqual(runs[1].xSP - runs[0].xSP, 421_160)
                if mode == .dvi {
                    XCTAssertNotNil(try document.classicDVI().range(of: Data("cmr10+5".utf8)))
                }
            }
        }
    }

    func testExplicitDirectMeasureBeforeAndWithoutExpansion() throws {
        let plain = #"\hsize=1179650sp \parindent=0pt \spaceskip=3pt \noindent A A A\par\bye"#
        let expanded = #"\hsize=914523sp \parindent=0pt \parfillskip=0pt \font\A=cmr10 \A"#
            + #"\pdffontexpand\A 20 20 1 autoexpand\relax\pdfadjustspacing=2 \noindent AV\par\bye"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let runs = try compile(plain, profile).pages.flatMap(\.runs)
            let first = try XCTUnwrap(runs.first)
            XCTAssertEqual(runs.map { $0.xSP - first.xSP }, [0, 688_129, 0])
            let scaled = try compile(expanded, profile).pages.flatMap(\.runs)
            XCTAssertEqual(scaled.map(\.horizontalPermille), [1005, 1005])
        }
    }

    // Positions relative to the first glyph of the first line in pdfTeX
    // 1.40.26 DVI. The two narrow lines change with the sign of hangafter.
    func testLaterPassesKeepBothHangingMeasuresAndPhysicalRates() throws {
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            let source = #"""
            \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
            \efcode\F65=1000\pdfadjustspacing=2 \pdfprotrudechars=2
            \lpcode\F65=40\rpcode\F65=60
            \hsize=1200334sp \parindent=0pt \spaceskip=3pt plus 4000sp minus 4000sp
            \tolerance=10000 \pretolerance=100 \parfillskip=0pt plus 1fil
            """#
            let body = #"\relax\noindent A A A A A A A\par\bye"#
            let doc = try compile(source + #"\hangindent=1pt\hangafter=2"# + body, mode)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.horizontalPermille), [1020, 1020, 1020, 1020, 1020, 1020, nil])
            let first = try XCTUnwrap(runs.first)
            XCTAssertEqual(runs.map { $0.xSP - first.xSP }, [0, 764_519, 0, 764_519, 65_536, 764_519, 65_536])
            XCTAssertEqual(Set(runs.map(\.ySP)).count, 4)

            let reverse = try compile(source + #"\pdfprotrudechars=0 \hsize=1249486sp \hangindent=-1pt\hangafter=-2"# + body, mode)
            let reversed = reverse.pages.flatMap(\.runs)
            XCTAssertEqual(reversed.map(\.horizontalPermille), [1004, 1004, 1004, 1004, 1020, 1020, nil])
            let start = try XCTUnwrap(reversed.first)
            XCTAssertEqual(reversed.map { $0.xSP - start.xSP }, [0, 690_463, 0, 690_463, 0, 748_135, 0])
        }
    }

    func testProtrusionWithoutExpansionUsesTheHangingMeasure() throws {
        let doc = try compile(#"""
        \font\F=cmr10 \F\pdfadjustspacing=0 \pdfprotrudechars=2
        \lpcode\F65=40\rpcode\F65=60
        \hsize=1462478sp \parindent=0pt \spaceskip=3pt plus3pt minus1pt
        \pretolerance=10000 \hangindent=5pt\hangafter=1
        \noindent A A A A A A A A A\par\bye
        """#)
        let runs = doc.pages.flatMap(\.runs)
        let first = try XCTUnwrap(runs.first)
        XCTAssertTrue(runs.allSatisfy { $0.horizontalPermille == nil })
        XCTAssertEqual(runs.map { $0.xSP - first.xSP },
                       [0, 1_036_493, 327_680, 1_036_493, 327_680, 1_036_493, 327_680, 1_036_493, 327_680])
    }

    func testEmergencyOverfullWordKeepsItsExpandedPositions() throws {
        let doc = try compile(#"""
        \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
        \efcode\F65=1000 \pdfadjustspacing=2 \pdfprotrudechars=2
        \lpcode\F65=40\rpcode\F65=60
        \hsize=475136sp \pretolerance=-1 \tolerance=100 \emergencystretch=2pt
        \noindent AAAA\par\bye
        """#)
        let runs = doc.pages.flatMap(\.runs)
        let first = try XCTUnwrap(runs.first)
        XCTAssertEqual(runs.map(\.horizontalPermille), [980, 980, 980, 980])
        XCTAssertEqual(runs.map { $0.xSP - first.xSP }, [0, 481_691, 963_382, 1_445_073])
    }

    func testCaptionSpacingKeepsEveryGlueAndUsesTheScoredKernOnlyAtBreakTime() throws {
        // pdfTeX compares candidates after passing initial discardables,
        // then includes a leading kern in the actual line. With a zero
        // indent box, a split glue must stretch just like one 3pt skip.
        let header = #"""
        \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
        \efcode\F65=1000\pdfadjustspacing=1 \pdfprotrudechars=2
        \lpcode\F65=40\rpcode\F65=60
        \parindent=0pt \spaceskip=3pt plus 4000sp minus 4000sp
        \tolerance=10000 \pretolerance=100 \parfillskip=0pt\relax
        """#
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            for (body, rate, distance) in [
                (#"\hsize=1201734sp\noindent\kern1pt A A"#, Int64(996), Int64(685_965)),
                (#"\hsize=1136198sp\indent A A"#, 1020, 700_383),
                (#"\pdfadjustspacing=2 \parindent=3pt \hsize=1351067sp\indent A A"#, 1014, 695_379),
                (#"\hsize=1136198sp\indent A\hskip1pt plus1400sp minus400sp\hskip2pt plus2600sp minus3600sp A"#, 1020, 700_383),
                (#"\hsize=1201734sp\noindent A\kern1pt\rule{0pt}{8pt} A"#, 1020, 765_919)
            ] {
                let page = try XCTUnwrap(compile(header + body + #"\par\bye"#, mode).pages.first)
                XCTAssertEqual(page.runs.map(\.horizontalPermille), [rate, rate], body)
                let first = try XCTUnwrap(page.runs.first), last = try XCTUnwrap(page.runs.last)
                XCTAssertEqual(last.xSP - first.xSP, distance, body)
                XCTAssertEqual(last.ySP, first.ySP, body)
            }
        }
    }

    func testExpansionDistinguishesExplicitKernsBeforeAndAfterGlue() throws {
        let header = #"""
        \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
        \pdfadjustspacing=2 \pdfprotrudechars=2 \rpcode\F65=60
        \hsize=7.5pt \parindent=0pt \noindent
        """#
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            // LaTeX retains the rigid kern after interword glue in
            // this overfull line. The reverse order needs a different break.
            let page = try XCTUnwrap(compile(header + #" A \kern1pt A\par\bye"#, mode).pages.first)
            let first = try XCTUnwrap(page.runs.first), last = try XCTUnwrap(page.runs.last)
            XCTAssertEqual(page.runs.map(\.advanceSP), [481_691, 481_691])
            XCTAssertEqual(last.xSP - first.xSP, 692_790)
            XCTAssertEqual(last.ySP, first.ySP)
            XCTAssertThrowsError(try compile(header + #" A\kern1pt\ A\par\bye"#, mode)) { error in
                XCTAssertTrue(String(describing: error).contains("Font expansion requires ordinary"), "\(error)")
            }
        }
    }

    func testPhysicalECExpansionRetainsSignedDVIWidthsAndPerCharacterRates() throws {
        // The first A in each latex DVI. Optical sizes and selected sizes
        // need not be the same. Scale the latter before applying the rate.
        let cases: [(String, Int, Int64, Int64)] = [
            ("ecrm1000", 30, 1020, 501_228), ("ecrm1000", 15, 980, 481_572),
            ("ecsl1095", 30, 1020, 498_209), ("ecbx1000", 30, 1020, 581_053),
            ("ecti1000", 30, 1020, 496_772), ("ecbi1000", 30, 1020, 578_453)
        ]
        for (name, width, scale, advance) in cases {
            let source = #"""
            \font\F=\#(name) at 10pt \F\hsize=\#(width)pt \spaceskip=3pt plus 10pt minus 10pt
            \parfillskip=0pt \parindent=0pt \pdffontexpand\F 20 20 1 autoexpand\relax
            \pdfadjustspacing=2 \noindent A B.\par\bye
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, profile)
                let first = try XCTUnwrap(doc.pages.first?.runs.first)
                XCTAssertEqual(first.texFont, name)
                XCTAssertEqual(first.horizontalPermille, scale)
                XCTAssertEqual(first.advanceSP, advance)
                let suffix = scale > 1000 ? "+20" : "-20"
                XCTAssertNotNil(try doc.classicDVI().range(of: Data((name + suffix).utf8)))
            }
        }
        let mixed = try compile(#"""
        \font\F=ecrm1000 at 10pt \F\hsize=22pt \spaceskip=3pt plus 10pt minus 10pt
        \parfillskip=0pt \parindent=0pt \pdffontexpand\F 20 20 1 autoexpand\relax
        \pdfadjustspacing=2 \efcode\F65=500 \efcode\F66=0 \noindent A B.\par\bye
        """#)
        XCTAssertEqual(mixed.pages.first?.runs.map(\.horizontalPermille), [1010, nil, 1020])
        XCTAssertEqual(mixed.pages.first?.runs.map(\.advanceSP), [496_314, 464_100, 185_640])
        XCTAssertNotNil(try mixed.classicDVI().range(of: Data("ecrm1000+10".utf8)))
    }

    func testVirtualT1ExpansionUsesTheSlotAdvanceAndRetainsTheRate() throws {
        // First glyph of A B. in the original 10pt latex DVI.
        let widths: [(String, Int64, Int64, [Int64])] = [
            ("ptmr8t", 482_631, 463_705, [477_900, 437_120, 167_117]),
            ("ptmrc8t", 516_055, 495_817, [510_995, 469_888, 200_540]),
            ("pplr8t", 520_060, 499_666, [514_962, 400_424, 167_117]),
            ("pplrc8t", 553_484, 531_778, [548_057, 433_192, 200_540]),
            ("ptmb8t", 482_631, 463_705, [477_900, 437_120, 167_117]),
            ("pplb8t", 520_060, 499_666, [514_962, 437_120, 167_117]),
            ("ptmbc8t", 516_055, 495_817, [510_995, 469_888, 200_540]),
            ("pplbc8t", 553_484, 531_778, [548_057, 469_888, 200_540]),
            ("ptmri8t", 408_432, 392_416, [404_428, 400_424, 167_117]),
            ("ptmbi8t", 445_862, 428_378, [441_491, 437_120, 167_117]),
            ("pplri8t", 482_631, 463_705, [477_900, 400_424, 167_117]),
            ("pplbi8t", 482_631, 463_705, [477_900, 437_120, 167_117])
        ]
        for (name, wide, narrow, mixed) in widths {
            func sample(_ width: Int, _ extra: String = "") -> String {
                #"""
                \font\F=\#(name) at 10pt \F\hsize=\#(width)pt \spaceskip=3pt plus 10pt minus 10pt
                \parfillskip=0pt \parindent=0pt \pdffontexpand\F 20 20 1 autoexpand\relax
                \pdfadjustspacing=2 \#(extra)\noindent A B.\par\bye
                """#
            }
            for mode in [BarenEngineProfile.dvi, .pdfTeX] {
                for (width, expected, scale) in [(30, wide, 1020), (15, narrow, 980)] {
                    let doc = try compile(sample(width), mode)
                    let first = try XCTUnwrap(doc.pages.first?.runs.first)
                    XCTAssertEqual(first.texFont, name)
                    XCTAssertEqual(first.horizontalPermille, Int64(scale))
                    XCTAssertEqual(first.advanceSP, expected)
                    let label = name + (scale == 1020 ? "+20" : "-20")
                    XCTAssertNotNil(try doc.classicDVI().range(of: Data(label.utf8)))
                }
                let doc = try compile(sample(22, #"\efcode\F65=500 \efcode\F66=0 "#), mode)
                XCTAssertEqual(doc.pages.first?.runs.map(\.advanceSP), mixed)
                XCTAssertEqual(doc.pages.first?.runs.map(\.horizontalPermille), [1010, nil, 1020])
                XCTAssertNotNil(try doc.classicDVI().range(of: Data((name + "+10").utf8)))
            }
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": sample(30)],
                byteFiles: [name + ".tfm": Data(PackageResources.ecrm1000_tfm)],
                fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("Conflicting " + name + ".tfm"), "\($0)")
            }
        }
    }

    func testBoldVirtualExpansionUsesTheLowercaseBoldAdvances() throws {
        // A and B alone do not distinguish Times Roman from Times Bold.
        // In small caps even a and b can coincide. The DVI for "a r."
        // distinguishes the bold and regular series in both families.
        let advances: [(String, String, [Int64])] = [
            ("ptmri8t", "a n.", [334_234, 334_234, 167_117]), ("ptmbi8t", "a n.", [334_234, 371_664, 167_117]),
            ("pplri8t", "a n.", [296_796, 371_664, 167_117]), ("pplbi8t", "a n.", [371_664, 371_664, 167_117]),
            ("ptmb8t", "a b.", [334_234, 371_664, 167_117]), ("pplb8t", "a b.", [334_234, 408_432, 167_117]),
            ("ptmrc8t", "a r.", [419_122, 389_713, 200_540]), ("ptmbc8t", "a r.", [419_122, 419_122, 200_540]),
            ("pplrc8t", "a r.", [449_208, 390_383, 200_540]), ("pplbc8t", "a r.", [449_208, 419_122, 200_540])
        ]
        for (name, text, expected) in advances {
            let source = #"""
            \font\F=\#(name) at 10pt \F\hsize=25pt \spaceskip=3pt plus 10pt minus 10pt
            \parfillskip=0pt \parindent=0pt \pdffontexpand\F 20 20 1 autoexpand\relax
            \pdfadjustspacing=2 \noindent \#(text)\par\bye
            """#
            for mode in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, mode)
                XCTAssertEqual(doc.pages.first?.runs.map(\.advanceSP), expected)
            }
        }
    }

    func testTypewriterEdgeMetricsStillRejectExpansionInParagraphs() throws {
        for name in ["ectt1000", "pcrr8t"] {
            let source = #"""
            \font\F=\#(name) at 10pt \F\hsize=30pt \spaceskip=3pt plus 10pt minus 10pt
            \lpcode\F65=125 \pdfprotrudechars=2
            \parfillskip=0pt \pdffontexpand\F 20 20 5 autoexpand\relax
            \pdfadjustspacing=2 \noindent A B.\par\bye
            """#
            for mode in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try compile(source, mode)) {
                    XCTAssertTrue(String(describing: $0).contains("Unsupported expanded font " + name), "\($0)")
                }
            }
        }
    }

    func testExpansionDoesNotAdmitOtherPSNFSSVirtualFaces() throws {
        let source = #"""
        \font\F=ptmbo8t at 10pt \F\hsize=30pt \spaceskip=3pt plus 10pt minus 10pt
        \parfillskip=0pt \pdffontexpand\F 20 20 1 autoexpand\relax
        \pdfadjustspacing=2 \noindent A B.\par\bye
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported expanded font ptmbo8t"), "\($0)")
        }
    }

    func testECExpansionRejectsDifferentMetricsEvenWithoutProtrusion() throws {
        let source = #"\font\F=ecrm1000 \F\pdffontexpand\F 20 20 1 autoexpand\relax A\bye"#
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
            byteFiles: ["ecrm1000.tfm": Data(PackageResources.ecsl1000_tfm)],
            fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Conflicting ecrm1000.tfm"), "\($0)")
        }
    }

    func testExpansionLeavesPackedCharactersFixedButProtrusionCanReachThem() throws {
        // pdfTeX can see through explicit zero kerns and empty boxes.
        // Glue in the original child list, even hfil packed to zero,
        // blocks the margin search. Only the outer letters change size.
        let setup = #"""
        \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
        \efcode\F65=1000\pdfadjustspacing=2 \pdfprotrudechars=2
        \lpcode\F65=40\rpcode\F65=60
        \hsize=1134798sp \parindent=0pt \spaceskip=3pt plus 4000sp minus 4000sp
        \tolerance=10000 \pretolerance=100 \parfillskip=0pt\relax\noindent
        """#
        let cases: [(String, [Int64?], Int64)] = [
            (#"\hbox{\hbox{A}} A"#, [nil, 1020], 698_983),
            (#" A \hbox{\hbox{A}}"#, [1020, nil], 708_813),
            (#"\hbox{\kern0pt A} A"#, [nil, 1020], 698_983),
            (#"\hbox{\hfil A} A"#, [nil, 989], 688_006),
            (#"\hbox{\hskip0pt}A A"#, [994, 994], 685_548),
            (#"\hbox{}A A"#, [1020, 1020], 698_983),
            (#"\hbox{\kern0pt}A A"#, [1020, 1020], 698_983),
            (#" A A\hbox{\kern0pt}"#, [1020, 1020], 698_983),
            (#" A A\hbox{\penalty0}"#, [1020, 1020], 698_983),
            (#" A A\hbox{\hfil}"#, [981, 981], 678_830),
            (#"\setbox4=\hbox{A}A \box4"#, [1020, nil], 708_813)
        ]
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            for (body, rates, distance) in cases {
                let page = try XCTUnwrap(compile(setup + body + #"\par\bye"#, mode).pages.first)
                XCTAssertEqual(page.runs.map(\.text), ["A", "A"], body)
                XCTAssertEqual(page.runs.map(\.horizontalPermille), rates, body)
                let first = try XCTUnwrap(page.runs.first), last = try XCTUnwrap(page.runs.last)
                XCTAssertEqual(last.xSP - first.xSP, distance, body)
                XCTAssertEqual(last.ySP, first.ySP, body)
            }
        }
    }

    func testRulesBlockProtrusionWithoutExpandingOrPaintingZeroWidthInk() throws {
        // pdfTeX 1.40.26 DVI, fixed zero-width strut on the left or a
        // vertical rule of running height on the right. Both edges matter.
        let setup = #"""
        \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
        \efcode\F65=1000\pdfadjustspacing=2 \pdfprotrudechars=2
        \lpcode\F65=40\rpcode\F65=60
        \hsize=1134798sp \baselineskip=12pt \parindent=0pt \spaceskip=3pt plus 4000sp minus 4000sp
        \tolerance=10000 \pretolerance=100 \parfillskip=0pt\relax\noindent
        """#
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            for (body, rate, distance, dy) in [
                (#"\rule{0pt}{8pt}A A"#, 994, Int64(685_548), Int64(0)),
                (#"\vrule width0pt A A"#, 994, 685_548, 0),
                (#" A A\vrule width0pt height5pt"#, 981, 678_830, 0),
                (#"\rule{0pt}{8pt}A A\vrule width0pt height4pt depth1pt"#, 1020, -26_214, 786_432)
            ] {
                let doc = try compile(setup + body + #"\par\bye"#, mode)
                let page = try XCTUnwrap(doc.pages.first)
                XCTAssertTrue(page.rules.isEmpty)
                XCTAssertEqual(page.runs.map(\.text), ["A", "A"], body)
                let expected: [Int64?] = [Int64(rate), Int64(rate)]
                XCTAssertEqual(page.runs.map(\.horizontalPermille), expected, body)
                let a = try XCTUnwrap(page.runs.first), b = try XCTUnwrap(page.runs.last)
                XCTAssertEqual(b.xSP - a.xSP, distance, body)
                XCTAssertEqual(b.ySP - a.ySP, dy, body)
            }
        }
    }

    func testVisibleRuleFollowsTheExpandedGlyphBeforeIt() throws {
        let doc = try compile(#"""
        \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
        \efcode\F65=1000\pdfadjustspacing=2 \pdfprotrudechars=2
        \lpcode\F65=40\rpcode\F65=60
        \hsize=1200334sp \parindent=0pt \spaceskip=3pt plus 4000sp minus 4000sp
        \tolerance=10000 \pretolerance=100 \parfillskip=0pt
        \noindent A\rule{1pt}{5pt} A\par\bye
        """#, .dvi)
        let page = try XCTUnwrap(doc.pages.first)
        let first = try XCTUnwrap(page.runs.first), rule = try XCTUnwrap(page.rules.first)
        XCTAssertEqual(page.runs.map(\.horizontalPermille), [1020, 1020])
        XCTAssertEqual(page.runs.map { $0.xSP - first.xSP }, [0, 764_519])
        XCTAssertEqual(rule.xSP - first.xSP, 501_351)
        XCTAssertEqual(rule.ySP - first.ySP, -327_680)
        XCTAssertEqual(rule.widthSP, 65_536)
        XCTAssertEqual(rule.heightSP, 327_680)
    }

    func testExplicitLineShapesKeepProtrusionAndExpansionPerLine() throws {
        // DVI from pdfTeX. Each line uses its own measure, then the
        // second entry repeats; hsize is deliberately a different width.
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let page = try XCTUnwrap(compile(#"""
            \font\F=cmr10 \F\noindent X\par
            \pdffontexpand\F 20 20 1 autoexpand\relax
            \efcode\F65=1000 \pdfadjustspacing=2 \pdfprotrudechars=2
            \lpcode\F65=40 \rpcode\F65=60
            \hsize=1310498sp \parindent=0pt \spaceskip=3pt plus 4000sp minus 4000sp
            \tolerance=10000 \pretolerance=100 \parfillskip=0pt plus 1fil
            \parshape 2 1pt 1134798sp 3pt 1126198sp\relax
            \noindent A A A A A A A\par\bye
            """#, engine).pages.first)
            let origin = try XCTUnwrap(page.runs.first).xSP
            let letters = page.runs.filter { $0.text == "A" }
            XCTAssertEqual(letters.map { $0.xSP - origin },
                           [39_322, 738_305, 170_394, 864_709, 170_394, 864_709, 170_394])
            XCTAssertEqual(letters.map(\.horizontalPermille), [1020, 1020, 1012, 1012, 1012, 1012, nil])
            XCTAssertEqual(Set(letters.map(\.ySP)).count, 4)
        }
    }

    func testPackingMeasuresTheSelectedSpellingAfterAutomaticHyphenation() throws {
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            func typeset(_ text: String, cuts: String, width: Int, adjust: Int = 1, protrude: Int = 1,
                         offset: Int = 0) throws -> PageDocument {
                try compile(#"""
                \font\F=cmr10 \F
                \lpcode\font65=100 \rpcode\font45=350 \lpcode\font100=125 \rpcode\font46=100
                \pdffontexpand\font 20 20 1 autoexpand\relax
                \pdfprotrudechars=\#(protrude) \pdfadjustspacing=\#(adjust) \pretolerance=-1
                \hsize=\#(width * 65536 + offset)sp
                \hyphenation{\#(cuts)}
                \noindent A \#(text) A\par
                \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par\bye
                """#, engine)
            }
            let word = "abcdefghijkl", cuts = "abc-def-ghi-jkl"
            // latex DVI, no pattern-free pass. Both the hanging margin
            // and the expansion rate belong to the pre-break hyphen.
            for (adjust, protrude, x) in [(0, 1, 2_428_406), (1, 0, 2_447_339), (1, 1, 2_381_803),
                                          (0, 2, 2_428_406), (2, 0, 2_447_339), (2, 2, 2_381_803)] {
                let runs = try typeset(word, cuts: cuts, width: 36, adjust: adjust, protrude: protrude).pages.flatMap(\.runs)
                let origin = try XCTUnwrap(runs.last?.xSP)
                let hyphens = runs.filter { $0.texSlot == 45 }
                XCTAssertEqual(hyphens.map { $0.xSP - origin }, [Int64(x)])
                XCTAssertEqual(hyphens.first?.horizontalPermille, adjust == 0 ? nil : 980)
                XCTAssertEqual(runs.compactMap(\.texSlot), Array("Aabcdef-ghijklAX".utf8))
            }
            let joined = try typeset("office", cuts: "of-fi-ce", width: 36).pages.flatMap(\.runs)
            XCTAssertEqual(joined.compactMap(\.texSlot), [65, 111, 14, 99, 101, 65, 88])
            let broken = try typeset("office", cuts: "of-fi-ce", width: 24).pages.flatMap(\.runs)
            XCTAssertEqual(broken.compactMap(\.texSlot), [65, 111, 102, 45, 12, 99, 101, 65, 88])
            // The discretionary before v interrupts only the a/v kern.
            for (points, rate) in [("av-ail-able", 987), ("avail-able", 986)] {
                let line = try typeset("available", cuts: points, width: 47).pages.flatMap(\.runs)
                XCTAssertEqual(line.first?.horizontalPermille, Int64(rate))
                XCTAssertEqual(line.filter { $0.ySP == line.first?.ySP }.compactMap(\.texSlot), Array("Aavailable".utf8))
            }
            // At 1310277sp the same discretionary is selected. The
            // interrupted kern still contributes no expansion capacity.
            let split = try typeset("available", cuts: "av-ail-able", width: 20, offset: -443).pages.flatMap(\.runs)
            let first = split.filter { $0.ySP == split.first?.ySP }
            XCTAssertEqual(first.compactMap(\.texSlot), Array("Aav-".utf8))
            XCTAssertEqual(first.compactMap(\.horizontalPermille), [1015, 1015, 1015, 1015])
        }
    }

    func testScoringRebuildsEdgesAndCapacityForTheChosenSpelling() throws {
        // latex, 24pt. The right margin of the hyphen changes the
        // preferred prefix from av- to avail- when it affects scoring.
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            for (level, adjust, first, position) in [(1, 1, "Aav-", 1_579_418),
                                                      (0, 2, "Aav-", 1_356_159),
                                                      (2, 0, "Aavail-", 1_882_272),
                                                      (2, 2, "Aavail-", 1_845_134)] {
                let runs = try compile(#"""
                \font\F=cmr10 \F
                \lpcode\font65=100 \rpcode\font45=350
                \pdffontexpand\font 20 20 1 autoexpand\relax
                \pdfprotrudechars=\#(level) \pdfadjustspacing=\#(adjust) \pretolerance=-1 \hsize=24pt
                \hyphenation{av-ail-able}
                \noindent A available A\par
                \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par\bye
                """#, engine).pages.flatMap(\.runs)
                let origin = try XCTUnwrap(runs.last?.xSP)
                let line = runs.filter { $0.ySP == runs.first?.ySP }
                XCTAssertEqual(line.compactMap(\.texSlot), Array(first.utf8))
                XCTAssertEqual(try XCTUnwrap(line.last).xSP - origin, Int64(position))
            }
        }
    }

    func testOutputCannotChangePassiveFontPropertiesWithoutAnEvent() throws {
        for declaration in [false, true] {
            let job = EngineJob(project: .memory([:]), fontProfile: .computerModern, engineProfile: .pdfTeX)
            job.isMeasuringNativeColumn = true
            let selector = job.controlToken("F")
            job.assign(selector.symbol, .textFont(.init(name: "cmr10", size: 655_360)), global: false)
            let input = declaration ? "20 20 1 autoexpand" : "65=500"
            try job.push([selector] + input.unicodeScalars.map {
                TeXToken(symbol: .character($0, $0 == " " ? 10 : 12), point: job.point)
            } + [job.controlToken("relax")])
            XCTAssertThrowsError(try declaration ? job.declareFontExpansion() : job.assignExpansionCode()) {
                XCTAssertTrue(String(describing: $0).contains("running page material"), "\($0)")
            }
            XCTAssertTrue(job.expansionFonts.isEmpty)
            XCTAssertTrue(job.expansionCodes.isEmpty)
        }
    }

    func testUnreplayedChildPropertiesCannotDesynchronizeTheLayout() throws {
        let parent = EngineJob(project: .memory([:]), fontProfile: .computerModern, engineProfile: .pdfTeX)
        let child = EngineJob(project: .memory([:]), fontProfile: .computerModern, engineProfile: .pdfTeX)
        child.inheritTeXState(from: parent)
        XCTAssertNoThrow(try parent.adoptFontStateAndMatches(from: child))
        child.expansionCodes[.init(font: .init(name: "cmr10", size: 655_360), slot: 65)] = 0
        XCTAssertThrowsError(try parent.adoptFontStateAndMatches(from: child)) {
            XCTAssertTrue(String(describing: $0).contains("outside the page event stream"))
        }
        XCTAssertTrue(parent.expansionCodes.isEmpty)
    }

    func testDirectLocalWidthReturnsToOuterMeasure() throws {
        let document = try compile(#"""
        \hsize=1179650sp \parindent=0pt \spaceskip=3pt
        \setbox0=\vbox{\hsize=491521sp \noindent A A\par}\box0
        \noindent A A\par\bye
        """#)
        let runs = document.pages.flatMap(\.runs)
        let first = try XCTUnwrap(runs.first)
        XCTAssertEqual(runs.map { $0.xSP - first.xSP }, [0, 0, 0, 688_129])
    }

    func testExpansionCodeChangesInNestedBoxesReachLaterParagraphs() throws {
        let document = try compile(#"""
        \font\A=cmr10 \A\pdffontexpand\A 20 20 1 autoexpand\relax
        \pdfadjustspacing=2 \parindent=0pt \parfillskip=0pt \hsize=500000sp
        \noindent A\par
        \setbox0=\vbox{\efcode\A65=0\relax}\noindent A\par
        {\efcode\A65=1000\relax}\noindent A\par\bye
        """#)
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.horizontalPermille), [1017, nil, 1017])
    }

    func testExpansionOnFirstLineAndProtrusionOnBothLines() throws {
        let document = try compile(#"""
        \font\F=cmr10 \F\pdffontexpand\F 20 10 5 autoexpand\relax
        \pdfadjustspacing=2 \pdfprotrudechars=2
        \lpcode\F65=40 \rpcode\F65=60
        \parindent=0pt \spaceskip=3pt plus 4000sp minus 4000sp \hsize=1123943sp
        \noindent A A A\par\bye
        """#)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.horizontalPermille), [1010, 1010, nil])
        let first = try XCTUnwrap(runs.first)
        XCTAssertEqual(runs.map { $0.xSP - first.xSP }, [0, 693_043, 0])
    }

    func testAutoexpandRejectsConflictsAndUnimplementedUse() throws {
        for (body, reason) in [
            (#"\pdffontexpand\nullfont 40 40 10 autoexpand"#, "Invalid font identifier"),
            (#"\pdffontexpand\A 40 40 0 autoexpand"#, "step"),
            (#"\pdffontexpand\A -5 9 10 autoexpand"#, "limits"),
            (#"\pdffontexpand\A 5 5 10 autoexpand"#, "limits"),
            (#"\global\setup"#, "global prefix"),
            (#"\let\e\pdffontexpand\setbox0=\vbox{\e\A 40 40 10 autoexpand}\pdffontexpand\A 30 30 10 autoexpand"#, "Conflicting"),
            (#"\pdffontexpand\A 40 40 10 \relax"#, "Pre-expanded"),
            (#"{\setup\relax}\pdffontexpand\font 40 30 10 autoexpand"#, "Conflicting"),
            (#"\setup\relax\pdfadjustspacing=2\parindent=0pt\mathsurround=1pt\noindent A$\alpha$V\par"#, "ordinary text")
        ] {
            let source = #"\font\A=cmr10 \A\def\setup{\pdffontexpand\A 40 40 10 autoexpand}"#
            XCTAssertThrowsError(try compile(source + body + #"\relax X\bye"#)) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(body) \(error)")
            }
        }
    }
}
