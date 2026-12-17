import XCTest
@testable import BarenCore
import BarenParagraph

final class JapaneseTests: XCTestCase {
    private func evaluate(_ source: String, profile: BarenEngineProfile = .upTeX) throws -> [String] {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile).messages
    }

    func testJapaneseCharactersBelongToTheJob() throws {
        let source = #"\immediate\write16{\ifdefined\kcatcode yes\else no\fi}\end"#
        XCTAssertEqual(try evaluate(source), ["yes"])
        XCTAssertEqual(try evaluate(source, profile: .standard), ["no"])
        XCTAssertEqual(try evaluate(source), ["yes"])
    }

    func testBracesPreserveJapaneseEndOfLineButNotAnExplicitSpace() throws {
        let source = #"""
        \def\report#1{\immediate\write16{\meaning#1}}
        \def\sample{日{本}
         日}\report\sample
        \def\sample{日{本} 日}\report\sample
        \def\sample{{{本}}{}
         A}\report\sample
        \def\sample{日{A}
         日}\report\sample
        \kcatcode`本=19
        \def\sample{日{本}
         日}\report\sample
        \end
        """#
        XCTAssertEqual(try evaluate(source),
                       ["macro:->日{本}日", "macro:->日{本} 日", "macro:->{{本}}{}A", "macro:->日{A} 日", "macro:->日{本} 日"])
    }

    func testGroupRestoresSharedCharacterBlocks() throws {
        let source = #"""
        \def\observe{\immediate\write16{\the\kcatcode`日/\the\kcatcode`本/\the\kcatcode`あ}}
        \observe{\kcatcode`日=18 \observe}\observe
        {\global\kcatcode`本=19 }\observe\end
        """#
        XCTAssertEqual(try evaluate(source), ["16/16/17", "18/18/17", "16/16/17", "19/19/17"])
    }

    func testExtendedNumericCategoryAddresses() throws {
        let source = #"\kcatcode16777215=19 \immediate\write16{\the\kcatcode2228224/\the\kcatcode2162688}\end"#
        XCTAssertEqual(try evaluate(source), ["19/18"])
        XCTAssertThrowsError(try evaluate(#"\the\kcatcode16777216\end"#))
    }

    func testEncodingAliasesAndUnmappedCodes() throws {
        XCTAssertEqual(UpTeXCharacters.convert(0x467c, using: "jis"), 0x65e5)
        XCTAssertEqual(UpTeXCharacters.convert(0x93fa, using: "sjis"), 0x65e5)
        XCTAssertEqual(UpTeXCharacters.convert(0xc6fc, using: "euc"), 0x65e5)
        XCTAssertEqual(UpTeXCharacters.convert(0x265c, using: "kuten"), 0x65e5)
        XCTAssertEqual(UpTeXCharacters.convert(0xa5, using: "tojis"), 0x216f)
        XCTAssertEqual(UpTeXCharacters.convert(0x817f, using: "sjis"), -1)
        XCTAssertEqual(UpTeXCharacters.convert(0x7e7e, using: "jis"), -1)
    }

    func testPhysicalJapaneseInputAndNumeralTokens() throws {
        let source = #"""
        \def\A日本{OK}\immediate\write16{\A日本}
        \def\word{日
        本}\immediate\write16{\meaning\word}
        \def\first#1#2\stop{\immediate\write16{\number`#1}}
        \first é\stop{\kcatcode`あ=15 \first あ\stop}
        \kansujichar1=`壱 \immediate\write16{\kansuji101/\kansuji-12/\kansuji0}
        \end
        """#
        XCTAssertEqual(try evaluate(source), ["OK", "macro:->日本", "195", "227", "壱〇壱//〇"])
    }

    func testOriginalJFMHorizontalAndVerticalDimensions() throws {
        let h = try JapaneseFontSelection(name:"upjisr-h", sizeSP:655360).metrics()
        let v = try JapaneseFontSelection(name:"upjisr-v", sizeSP:655360).metrics()
        XCTAssertEqual(h.direction, .horizontal)
        XCTAssertEqual(v.direction, .vertical)
        let normal = try h.dimensions(of: 0x65e5, at: 655360)
        let tate = try v.dimensions(of: 0x65e5, at: 655360)
        XCTAssertEqual([normal.widthSP, normal.heightSP, normal.depthSP], [655360,576716,78643])
        XCTAssertEqual([tate.widthSP,tate.heightSP,tate.depthSP], [655360,327680,327680])
        XCTAssertEqual(h.characterType(0x300c), 1)
        XCTAssertEqual(try h.adjustment(from:0x65e5, to:0x300c, at:655360), .glue(widthSP:327680,stretchSP:0,shrinkSP:327680))
        XCTAssertEqual(try h.adjustment(from:0x2026, to:0x2026, at:655360), .kern(0))
        XCTAssertThrowsError(try JapaneseFontMetrics(data: Data(repeating: 0, count: 28)))
    }

    func testJlreqFontsReadTheirJFMsAndMoveThePhysicalHyphen() throws {
        for name in ["ujlreq", "ujlreqg", "ujlreq-jidori", "ujlreqg-jidori"] {
            let horizontal = JapaneseFontSelection(name: name, sizeSP: 655360)
            XCTAssertEqual(try horizontal.metrics().direction, .horizontal)
            XCTAssertEqual(horizontal.inkOffset(for: 0x2010), -245760)
            XCTAssertEqual(horizontal.inkOffset(for: 0x300c), -327680)
            XCTAssertNil(horizontal.inkOffset(for: 0x6c49))
        }
        for name in ["ujlreq-v", "ujlreqg-v", "ujlreq-v-jidori", "ujlreqg-v-jidori"] {
            let vertical = JapaneseFontSelection(name: name, sizeSP: 655360)
            XCTAssertTrue(vertical.vertical)
            XCTAssertEqual(try vertical.metrics().direction, .vertical)
        }
        let source = #"""
        \jfont\m=ujlreq at 10pt \jfont\g=ujlreqg at 10pt
        \setbox0=\hbox{\m「漢‐字」、仮名。}
        \typeout{\number\wd0/\number\ht0/\number\dp0}
        \hbox{\m 漢‐字\g 漢‐字}\end
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], engineProfile: .upTeX)
        XCTAssertEqual(doc.messages, ["4423680/576716/78643"])
        let hyphens = doc.pages.flatMap(\.runs).filter { $0.text == "‐" }
        XCTAssertEqual(hyphens.compactMap(\.japaneseFont), ["ujlreq", "ujlreqg"])
        XCTAssertEqual(hyphens.compactMap(\.inkOffsetSP), [-245760, -245760])
    }

    func testHboxMetricsVFMovesAndGlue() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt
        \kanjiskip=2pt
        \setbox0=\hbox{\j 日本}\immediate\write16{\number\wd0}
        \autospacing\setbox0=\hbox{\j 日本}\immediate\write16{\number\wd0}
        \hbox{\j 「本・語」}\end
        """#
        let doc = try Baren.compile(entry:"main.tex", files:["main.tex":source], engineProfile:.upTeX)
        XCTAssertEqual(doc.messages.prefix(2), ["1310720","1441792"])
        let glyphs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(glyphs.map(\.text), ["「","本","・","語","」"])
        XCTAssertEqual(glyphs.map(\.inkOffsetSP), [-327680,0,-163840,0,0])
        XCTAssertEqual(Set(glyphs.compactMap(\.japaneseFont)), ["upjisr-h"])
        let html = try Baren.html(doc)
        XCTAssertTrue(html.contains("data:font/woff2;base64,"))
        XCTAssertFalse(html.contains("__BAREN_JP_FONT__"))
    }

    func testMetricsUnitsAndSelectedFontRestore() throws {
        let source = #"""
        \font\j=upjisr-h \j
        \dimen0=1zw \dimen1=1zh
        \immediate\write16{\fontname\jfont/\number\dimen0/\number\dimen1}
        {\jfont\b=upjisr-h at 12pt \b\immediate\write16{\fontname\jfont}}
        \immediate\write16{\fontname\jfont}\end
        """#
        XCTAssertEqual(try evaluate(source),["upjisr-h/655360/655359","upjisr-h at 12.0pt","upjisr-h"])
    }

    func testPackedPunctuationClosesAgainstExplicitNodesEvenAtZeroWidth() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \j
        \def\m#1{\setbox0=\hbox{#1}\immediate\write16{\number\wd0}}
        \m{（日）}\m{\kern0pt（日）\kern0pt}
        \m{\kern-.5zw（日）\kern-.5zw}\m{\hskip0pt（日）\hskip0pt}
        \m{\penalty0（日）\penalty0}\m{\vrule width2pt（日）\vrule width1pt}
        \m{\kern0pt・日・\kern0pt}
        \end
        """#
        XCTAssertEqual(try evaluate(source),
                       ["1310720", "1966080", "1310720", "1966080", "1966080", "2162688", "1966080"])
    }

    func testPackedPunctuationHonorsInhibitionAndTheEdgesOfNestedBoxes() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \j \autospacing\kanjiskip=2pt
        \def\m#1{\setbox0=\hbox{#1}\immediate\write16{\number\wd0}}
        \m{\kern0pt\inhibitglue（日）\inhibitglue\kern0pt}
        \m{\kern0pt\hbox{（日）}\kern0pt}
        \m{\kern0pt\kern0pt（日）\kern0pt\kern0pt}
        \m{日\kern0pt日}\m{日\hskip0pt日}
        \end
        """#
        // The two internal kanjiskips each contribute 2pt. A kern or
        // explicit glue between two ideographs suppresses that spacing.
        XCTAssertEqual(try evaluate(source), ["1572864", "1572864", "2228224", "1310720", "1310720"])
    }

    func testUnskipConsumesOnlyThePendingTrailingJFMGlue() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \j
        \def\m#1{\setbox0=\hbox{#1}\immediate\write16{\number\wd0}}
        \m{日）\hfil}\m{{日）}\unskip\hfil}
        \m{日）\unskip\kern0pt}\m{日）\unskip（日}
        \m{日）\hskip0pt\unskip\kern0pt}\m{日）\kern0pt\unkern\hfil}
        \m{\hbox{日）}\unskip\hfil}
        \end
        """#
        XCTAssertEqual(try evaluate(source),
                       ["1310720", "983040", "983040", "2293760", "1310720", "1310720", "983040"])
    }

    func testUnboxingDoesNotProduceAnotherPairOfJFMAdjustments() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \j
        \def\m#1{\setbox0=\hbox{#1}\immediate\write16{\number\wd0}}
        \setbox2=\hbox{日）（日}\m{日）（日}\m{\unhcopy2}\m{\unhbox2}
        \setbox2=\hbox{\kern0pt（日）\kern0pt}\m{\unhcopy2}\m{\unhbox2}
        \m{\vrule width1pt height2pt depth0pt（日）}
        \m{日\inhibitglue\kern0pt（日）}
        \end
        """#
        XCTAssertEqual(try evaluate(source),
                       ["2293760", "2293760", "2293760", "1966080", "1966080", "1703936", "2293760"])
    }

    func testUnboxingKeepsChildOffsetsAndAllowsRemovingActualJFMGlue() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \j
        \setbox4=\hbox{\kern0pt（日）\kern0pt\hbox{日}\hbox{明朝}}
        \setbox0=\hbox{\unhbox4\setbox5=\lastbox\setbox6=\lastbox
          \immediate\write16{\number\wd5/\number\wd6}}
        \immediate\write16{\number\wd0}
        \setbox4=\hbox{（日）\kern0pt}
        \setbox0=\hbox{\unhcopy4\unkern\unskip\kern0pt}
        \immediate\write16{\number\wd0}
        \end
        """#
        XCTAssertEqual(try evaluate(source), ["1310720/655360", "1966080", "1310720"])
    }

    func testUnboxingDoesNotRestartJFMProgramsAtExposedEdges() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \j
        \def\m#1{\setbox0=\hbox{#1}\immediate\write16{\number\wd0}}
        \setbox2=\hbox{（日）}
        \m{\kern0pt\unhcopy2}\m{日\unhcopy2日}\m{日）\unhcopy2（日}\m{\kern0pt\unhbox2\kern0pt}
        \setbox2=\hbox{日）\inhibitglue}
        \m{\unhcopy2\kern0pt}\m{\unhbox2\hskip0pt}
        \end
        """#
        XCTAssertEqual(try evaluate(source), ["1310720", "2621440", "3932160", "1310720", "983040", "983040"])
    }

    func testExposedJFMGlueAndWritesSeparateNewJapaneseMaterial() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \j
        \def\m#1{\setbox0=\hbox{#1}\immediate\write16{\number\wd0}}
        \setbox2=\hbox{）\kern0pt}
        \m{\unhcopy2\unkern（}
        \m{\unhcopy2\unkern\inhibitglue（}
        \m{日）\write16{}\unskip\kern0pt}
        \m{日）\write16{}（日}
        \end
        """#
        XCTAssertEqual(try evaluate(source), ["1310720", "983040", "1310720", "2621440"])
    }

    func testWhatsitsAreTransparentOnlyForMixedScriptSpacing() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \j
        \autospacing\kanjiskip=2pt\autoxspacing\xkanjiskip=3pt
        \def\m#1{\setbox0=\hbox{#1}\immediate\write16{\number\wd0}}
        \m{日\write16{}日}
        \setbox2=\hbox{A}
        \def\m#1{\setbox0=\hbox{#1}\immediate\write16{\number\dimexpr\wd0-\wd2\relax}}
        \m{日\write16{}A}\m{A\write16{}日}
        \m{日\write16{}\write16{}A}
        \m{\hbox{日\write16{}}A}\m{A\hbox{\write16{}日}}
        \m{日\hbox{\write16{}}A}
        \end
        """#
        XCTAssertEqual(try evaluate(source), ["1310720", "851968", "851968", "851968",
                                              "851968", "851968", "655360"])
    }

    func testBoxEdgesSkipEmptyChildrenAndWhatsitsInBothDirections() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \j
        \autoxspacing\xkanjiskip=3pt\setbox2=\hbox{A}
        \def\m#1{\setbox0=\hbox{#1}\immediate\write16{\number\dimexpr\wd0-\wd2\relax}}
        \m{A\hbox{\hbox{\write16{}}日}}\m{\hbox{日\hbox{\write16{}}}A}
        \m{A\hbox{\hbox{}日}}\m{\hbox{日\hbox{}}A}
        \m{A\hbox{\penalty0日}}\m{\hbox{日\penalty0}A}
        \m{A\hbox{\kern0pt日}}\m{\hbox{日\hskip0pt}A}
        \m{日\hbox{}A}
        \end
        """#
        XCTAssertEqual(try evaluate(source), ["851968", "851968", "851968", "851968", "851968",
                                              "851968", "655360", "655360", "655360"])
    }

    func testJFMFontChangesAndSealedBoxEdges() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \jfont\k=upjisr-h at 12pt
        \def\m#1{\setbox0=\hbox{\j #1}\immediate\write16{\number\wd0}}
        \autospacing\kanjiskip=2pt
        \m{日{\k 「}本}\m{」{\k 「}}\m{・{\k ・}}
        \m{日\hbox{「本」}語}\m{日\hbox to 20pt{日}本}
        \end
        """#
        XCTAssertEqual(try evaluate(source), ["2228224","1441792","1081344","3014656","2883584"])
    }

    func testEmptyHBoxBlocksMixedSpacingButWidthPaddingKeepsTheCharacterEdge() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \hsize=120pt \parindent=0pt
        \rightskip=0pt plus 1fil \autoxspacing\xkanjiskip=2pt\j
        \noindent 日\hbox{1}\hbox{}本\par
        \noindent 日\hbox{1}{}本\par
        \noindent 日\hbox{1}\hbox to 3pt{}本\par
        \noindent 日\hbox spread 3pt{1}本\par\end
        """#
        let pages = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                      fontProfile: .computerModern, engineProfile: .upTeX).pages
        let lines = Dictionary(grouping: pages.flatMap(\.runs), by: \.ySP).sorted { $0.key < $1.key }
        let gaps = try lines.map { row -> Int64 in
            let digit = try XCTUnwrap(row.value.first { $0.text == "1" })
            let next = try XCTUnwrap(row.value.first { $0.text == "本" })
            return next.xSP - digit.xSP - digit.advanceSP
        }
        XCTAssertEqual(gaps, [0, 2 * 65_536, 3 * 65_536, 5 * 65_536])
    }

    func testExplicitSpacingKeepsParagraphFontMetricBoundaries() throws {
        // platex min10 and uplatex upjisr-h have different punctuation
        // widths. Each non-character neighbour starts a new JFM program.
        for (profile, boundary, full) in [(BarenEngineProfile.pTeX, Int64(300_288), Int64(630_598)),
                                          (.upTeX, 315_300, 630_600)] {
            let step: Int64 = 3 * 65_536
            let examples: [(String, Int64)] = [
                (#"\kern0pt "#, boundary),
                (#"\hskip3pt "#, step + boundary),
                (#"A\kern3pt "#, 491_521 + step + boundary),
                (#"日\kern3pt "#, full + step + boundary),
                (#"」\kern3pt "#, full + step + boundary),
                (#"」\hskip3pt "#, full + step + boundary),
                (#"」\kern3pt\inhibitglue "#, full + step),
                (#"日A\\\kern3pt "#, step + boundary),
                (#"日A\penalty-10000\kern3pt "#, 0)
            ]
            for (prefix, expected) in examples {
                let source = #"""
                \documentclass{probe}\pagestyle{empty}\parindent=0pt
                \begin{document}\noindent \#(prefix)「本」\par\noindent By\par\end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                let origin = try XCTUnwrap(runs.first { $0.text.hasPrefix("B") })
                let opening = try XCTUnwrap(runs.first { $0.text == "「" })
                XCTAssertEqual(opening.xSP - origin.xSP, expected, "\(profile) \(prefix)")
            }
        }
    }

    func testRemovingExplicitNodesExposesOneMetricSkip() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let boundary = profile == .pTeX ? 300_288 : 315_300
            let full = profile == .pTeX ? 630_598 : 630_600
            let cases = [
                (#"」\kern3pt\unkern "#, boundary, 0, full + boundary),
                (#"」\hskip3pt\unskip "#, boundary, 0, full + boundary),
                (#"」\hskip3pt\unskip\unskip "#, 0, 0, full),
                (#"」\kern2pt\kern1pt\unkern "#, 0, 131_072, full + 131_072 + boundary),
                (#"」\kern2pt\hskip3pt\unskip\unkern "#, boundary, 0, full + boundary),
                (#"日\hskip3pt\kern2pt\unkern\unskip "#, 0, 0, full + boundary)
            ]
            for (prefix, skip, kern, expected) in cases {
                let source = #"""
                \documentclass{probe}\pagestyle{empty}\parindent=0pt
                \begin{document}
                \noindent \#(prefix)\edef\seen{\number\lastskip/\number\lastkern}\typeout{PFX:tail=\seen}「本」\par
                \noindent Byg\par\end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                let label = "\(profile) \(prefix)"
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:tail=\(skip)/\(kern)"], label)
                let origin = try XCTUnwrap(runs.first { $0.text.hasPrefix("B") })
                let opening = try XCTUnwrap(runs.first { $0.text == "「" })
                XCTAssertEqual(opening.xSP - origin.xSP, Int64(expected), label)
            }
        }
    }

    func testExplicitKernAndMetricGlueAreDiscardedAtTheChosenBreak() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            for prefix in [#"」\kern3pt "#, #"日\kern3pt "#, #"\hbox{」}\kern3pt "#,
                           #"」\hskip3pt "#, #"」\kern3pt\unkern "#] {
                let source = #"""
                \documentclass{probe}\pagestyle{empty}\parindent=0pt
                \begin{document}
                \hsize=24pt\pretolerance=10000\rightskip=0pt plus1fil
                \noindent \#(prefix)「本」\par\noindent Byg\par\end{document}
                """#
                let initial = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                let a = try XCTUnwrap(runs.first)
                let b = try XCTUnwrap(runs.first { $0.text == "「" })
                XCTAssertEqual(b.xSP, a.xSP, "\(profile) \(prefix)")
                XCTAssertEqual(b.ySP - a.ySP, 12 * 65_536, "\(profile) \(prefix)")
            }
        }
    }

    func testUnboxedJapaneseEntersTheParagraphAndWrapsAtFourEm() throws {
        let source = #"""
        \jfont\j=upjisr-h at 10pt \hsize=40pt \parindent=0pt
        \rightskip=0pt plus 1fil \j 日本語の組版日本\par\end
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], engineProfile: .upTeX)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "日本語の組版日本")
        let lines = Dictionary(grouping: runs, by: \.ySP).sorted { $0.key < $1.key }
        XCTAssertEqual(lines.map { $0.value.map(\.text).joined() }, ["日本語の", "組版日本"])
        for (_, line) in lines {
            XCTAssertEqual(line.map { $0.xSP - line[0].xSP }, [0,655360,1310720,1966080])
        }
    }

    func testKinsokuRegisterKindAndScope() throws {
        let source = #"""
        \prebreakpenalty`日=100 \postbreakpenalty`日=20
        \def\log{\immediate\write16{\the\prebreakpenalty`日/\the\postbreakpenalty`日/\the\jcharwidowpenalty}}
        \log{\jcharwidowpenalty=17 \prebreakpenalty`日=300 \log}\log
        {\global\prebreakpenalty`日=5 }\log\end
        """#
        XCTAssertEqual(try evaluate(source), ["0/20/0", "300/0/17", "0/20/0", "5/0/0"])
    }

    func testZeroWidthIndentStillOpensTheJFMProgram() throws {
        let source = #"""
        \documentclass{baren}\begin{document}\jfont\ja=upjisr-h at 10pt
        \hsize=90pt\parindent=0pt\rightskip=0pt plus 1fil\ja
        「日本」\par\noindent「日本」\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex":source], engineProfile: .upTeX)
        let starts = doc.pages.flatMap(\.runs).filter { $0.text == "「" }
        XCTAssertEqual(starts.count, 2)
        if starts.count == 2 { XCTAssertEqual(starts[0].xSP - starts[1].xSP, 327680) }
    }

    func testExplicitBreakPenaltyCombinesWithFollowingKinsoku() throws {
        let source = #"""
        \documentclass{baren}\begin{document}\jfont\ja=upjisr-h at 10pt
        \hsize=50pt\parindent=0pt\kanjiskip=0pt plus 1pt minus 1pt\autospacing\ja
        日本語\penalty-10000 。日本の組版日本語\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex":source], engineProfile: .upTeX)
        let lines = Dictionary(grouping: doc.pages.flatMap(\.runs), by: \.ySP).sorted { $0.key < $1.key }
        XCTAssertEqual(lines.map { $0.value.map(\.text).joined() }, ["日本語。日", "本の組版日", "本語"])
    }

    func testRepositionedJapaneseGlyphPreservesTheFontAndVirtualFontOffset() {
        let glyph = GlyphRun(text: "「", xSP: 10, ySP: 20, sizeSP: 655360, advanceSP: 327680,
                             role: "body", link: nil, source: nil, japaneseFont: "upjisr-h", inkOffsetSP: -327680)
        let moved = glyph.offset(byX: 14, y: 27)
        XCTAssertEqual([moved.xSP,moved.ySP], [24,47])
        XCTAssertEqual(moved.japaneseFont, glyph.japaneseFont)
        XCTAssertEqual(moved.inkOffsetSP, glyph.inkOffsetSP)
    }

    func testInhibitingJapaneseGlueInVerticalModeProducesNoPage() throws {
        let source = #"\documentclass{baren}\begin{document}\inhibitglue\inhibitglue\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex":source], engineProfile: .upTeX)
        XCTAssertTrue(doc.pages.isEmpty)
    }

    func testJapaneseCharacterAliasStartsEveryPar() throws {
        let source = #"""
        \documentclass{baren}\begin{document}\jfont\ja=upjisr-h \ja
        \let\lead=日\everypar{A}\lead 本\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex":source], engineProfile:.upTeX)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "A日本")
    }

    func testInlineMathUsesXspcodeOfAsciiZero() throws {
        let source = #"""
        \documentclass{baren}\begin{document}\jfont\ja=upjisr-h at 10pt \ja
        \parindent=0pt\xkanjiskip=2pt\autoxspacing
        \noindent 日$A$日\par
        \xspcode`0=0 \noindent 日$A$日\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex":source], engineProfile:.upTeX)
        let lines = Dictionary(grouping: doc.pages.flatMap(\.runs), by: \.ySP).sorted { $0.key < $1.key }
        XCTAssertEqual(lines.count, 2)
        if lines.count == 2 {
            let first = lines[0].value, second = lines[1].value
            XCTAssertEqual(first[1].xSP - second[1].xSP, 2 * 65536)
            XCTAssertEqual(first[2].xSP - second[2].xSP, 4 * 65536)
        }
    }

    func testSuccessiveJapaneseCodeAssignmentsRetainOnlyOneTableSnapshot() throws {
        let body = (0..<120).map { index in
            "\\inhibitxspcode\(21000 + index)=0\\relax " + (index.isMultiple(of: 2) ? "日" : "\\hbox{本}")
        }.joined()
        let source = #"\documentclass{baren}\begin{document}\jfont\ja=upjisr-h \ja "# + body + #"\par\end{document}"#
        let job = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":source], engineProfile:.upTeX)
        var snapshots = 0, changes = 0, hboxes = 0
        for event in job.events {
            switch event {
            case .japaneseParagraphSettings: snapshots += 1
            case .japaneseCodeChange(.japanese(let index, _)) where (21000..<21120).contains(index): changes += 1
            case .packCurrentJapaneseBox: hboxes += 1
            case .prepareJapaneseBox: XCTFail("A packed box retained a complete table")
            default: break
            }
        }
        XCTAssertEqual(snapshots, 1)
        XCTAssertEqual(changes, 120)
        XCTAssertGreaterThanOrEqual(hboxes, 60)
    }

    func testLocalJapaneseCodeRestorationReachesEachSubsequentHbox() throws {
        let source = #"""
        \documentclass{baren}\begin{document}\jfont\ja=upjisr-h at 10pt \ja
        \xkanjiskip=2pt\autoxspacing\xspcode`A=3
        \def\observe{\setbox0=\hbox{日A}\immediate\write16{\number\wd0}}
        \observe{\inhibitxspcode`日=0 \observe}\observe
        {\global\inhibitxspcode`日=0 }\observe\end{document}
        """#
        let logs = try evaluate(source).compactMap(Int.init)
        XCTAssertEqual(logs.count, 4)
        if logs.count == 4 {
            XCTAssertEqual(logs[0] - logs[1], 2 * 65536)
            XCTAssertEqual(logs[0], logs[2])
            XCTAssertEqual(logs[1], logs[3])
        }
    }

    func testInlineRuleDoesNotIntroduceMathBoundarySpacing() throws {
        let source = #"""
        \documentclass{baren}\begin{document}\jfont\ja=upjisr-h at 10pt \ja
        \parindent=0pt\autoxspacing\xkanjiskip=4pt
        \noindent 日\rule{10pt}{1pt}本\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex":source], engineProfile:.upTeX)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.count, 2)
        if runs.count == 2 { XCTAssertEqual(runs[1].xSP-runs[0].xSP,20*65536) }
    }

    func testMissingJapanesePhysicalGlyphIsDiagnosed() throws {
        let source = #"\jfont\j=upjisr-h \hbox{\j 𠮷}\end"#
        XCTAssertThrowsError(try Baren.compile(entry: "input.tex", files: ["input.tex":source], engineProfile:.upTeX))
    }
    func testJfamTriggersAfterassignment() throws {
        let source = #"\documentclass{baren}\begin{document}\def\record{\typeout{FAM=\the\jfam}}\afterassignment\record\jfam=4\relax X\end{document}"#
        XCTAssertTrue(try evaluate(source).contains("FAM=4"))
    }

}
