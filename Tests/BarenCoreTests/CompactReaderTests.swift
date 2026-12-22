import Foundation
import XCTest
@testable import BarenCore

final class CompactReaderTests: XCTestCase {
    private let layout = ReaderPageLayout(paperWidthMM: 114.88, paperHeightMM: 83,
        marginsMM: .init(top: 0, right: 0, bottom: 0, left: 0), textScalePercent: 137)

    func testDefaultReaderSettingsKeepTheLegacyJSONFieldsAndCompactRoundTrips() throws {
        let old = #"{"paperWidthMM":114.88,"paperHeightMM":83,"marginsMM":{"top":0,"right":0,"bottom":0,"left":0},"textScalePercent":137}"#
        let decoder = JSONDecoder()
        let parsed = try decoder.decode(ReaderPageLayout.self, from: Data(old.utf8))
        XCTAssertEqual(parsed, layout)
        let encoder = JSONEncoder()
        let legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(parsed)) as? [String: Any])
        XCTAssertNil(legacy["compactHandout"])

        var compact = parsed
        compact.compactHandout = true
        let data = try encoder.encode(compact)
        XCTAssertEqual(try decoder.decode(ReaderPageLayout.self, from: data), compact)
        XCTAssertNotEqual(compact, parsed)
    }

    func testOnlyFixedChapterGapsShrinkAndPageNumberStaysOnTheSheet() throws {
        let files = ["test.tex": #"""
        \documentclass{baren}
        \makeatletter
        \def\chapter{\secdef\@chapter\@schapter}
        \def\@chapter[#1]#2{\@schapter{#2}}
        \def\@schapter#1{\vspace*{32pt}\noindent #1\par\vskip48pt}
        \makeatother
        \footskip=28pt
        \begin{document}\pagestyle{plain}\chapter{Title}
        \noindent A\par\vskip18pt\noindent B\end{document}
        """#]
        var regular = layout
        regular.textScalePercent = 100
        regular.marginsMM = .init(top: 4, right: 4, bottom: 0, left: 4)
        var compact = regular
        compact.compactHandout = true
        var cache = BarenCompilationCache()
        let full = try cache.compileProject(entry: "test.tex", files: files, readerLayout: regular).document
        let small = try cache.compileProject(entry: "test.tex", files: files, readerLayout: compact).document
        XCTAssertFalse(cache.reusedLastCompilation)
        let repeated = try cache.compileProject(entry: "test.tex", files: files, readerLayout: compact).document
        XCTAssertTrue(cache.reusedLastCompilation)
        XCTAssertEqual(try Baren.json(small), try Baren.json(repeated))
        let original = full.pages.flatMap(\.runs)
        let adjusted = small.pages.flatMap(\.runs)
        func run(_ glyph: String, _ runs: [GlyphRun]) throws -> GlyphRun {
            try XCTUnwrap(runs.first { $0.text == glyph })
        }
        let a = try run("A", original), b = try run("B", original)
        let c = try run("A", adjusted), d = try run("B", adjusted)
        XCTAssertLessThan(c.ySP, a.ySP)
        XCTAssertEqual(c.xSP, a.xSP)
        XCTAssertEqual(c.sizeSP, a.sizeSP)
        XCTAssertEqual(d.ySP - c.ySP, b.ySP - a.ySP)
        XCTAssertTrue(full.pages.contains { page in page.runs.contains { $0.role == "footer" && $0.ySP > page.heightSP } })
        XCTAssertTrue(small.pages.allSatisfy { page in page.runs.contains { $0.role == "footer" && $0.ySP < page.heightSP } })
    }

    func testJsreportChapterLabelIsWrittenBeforeTheSectionStartsANewHandoutPage() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Examples/japanese-chapters")
        var compact = layout
        compact.compactHandout = true
        let result = try Baren.compileProject(entry: "platex.tex", root: folder,
            fontProfile: .computerModern, engineProfile: .pTeX, readerLayout: compact)
        let pages = result.document.pages
        XCTAssertEqual(pages.count, 3)
        let front = try XCTUnwrap(pages.first)
        XCTAssertTrue(front.anchors.contains { $0.id == "type" })
        let last = try XCTUnwrap(pages.last)
        XCTAssertTrue(last.runs.map(\.text).joined().contains("第1章は1ページから始まる"))
        XCTAssertTrue(try XCTUnwrap(result.auxiliary.files["platex.aux"])
            .contains(#"\newlabel{type}{{1}{1}"#))
    }

    func testSufficientUserBottomMarginKeepsTheOriginalPage() throws {
        let files = ["t.tex": #"\documentclass{baren}\footskip=12pt\begin{document}\pagestyle{plain}Body\end{document}"#]
        var ordinary = layout
        ordinary.marginsMM = .init(top: 9, right: 7, bottom: 14, left: 8)
        var compact = ordinary
        compact.compactHandout = true
        let expected = try Baren.compile(entry: "t.tex", files: files, readerLayout: ordinary)
        let actual = try Baren.compile(entry: "t.tex", files: files, readerLayout: compact)
        XCTAssertEqual(try Baren.json(expected), try Baren.json(actual))
    }

    func testWrappedChapterTitleCanSplitAcrossTheSmallestHandoutSlots() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Examples/japanese-chapters")
        var compact = ReaderPageLayout(paperWidthMM: 78.08, paperHeightMM: 67,
            marginsMM: .init(top: 0, right: 0, bottom: 0, left: 0), textScalePercent: 200)
        compact.compactHandout = true
        let result = try Baren.compileProject(entry: "platex.tex", root: folder,
            fontProfile: .computerModern, engineProfile: .pTeX, readerLayout: compact)
        // The independent pLaTeX fixture produces nine pages with the same
        // edge and folio reserves; every page must contain actual text.
        XCTAssertEqual(result.document.pages.count, 9)
        XCTAssertTrue(result.document.pages.allSatisfy { page in
            page.runs.contains { $0.role != "footer" && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        })
        XCTAssertEqual(result.document.pages.enumerated().filter { _, page in
            page.anchors.contains { $0.id == "type" }
        }.map { $0.offset + 1 }, [2])
        XCTAssertTrue(try XCTUnwrap(result.auxiliary.files["platex.aux"])
            .contains(#"\newlabel{type}{{1}{2}"#))
    }

    func testFolioReserveRejectsEmptyAreaOnlyWhenRequested() throws {
        let files = ["t.tex": #"\documentclass{baren}\footskip=200pt\begin{document}X\end{document}"#]
        _ = try Baren.compile(entry: "t.tex", files: files, readerLayout: layout)
        var compact = layout
        compact.compactHandout = true
        XCTAssertThrowsError(try Baren.compile(entry: "t.tex", files: files, readerLayout: compact)) {
            XCTAssertTrue(String(describing: $0).contains("no body height"))
        }
    }

    private func japaneseOutputFontProbe(setup: String = "",
                                        profile: BarenEngineProfile = .pTeX,
                                        noMagnification: Bool = false, afterClass: String = "",
                                        reader: Bool = true, initialization: String? = nil,
                                        hyphen: Int = 45) throws -> PageDocument {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Examples/japanese-chapters")
        var files = try Dictionary(uniqueKeysWithValues: ["jsreport.cls", "jslogo.sty"].map {
            ($0, try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8))
        })
        if let initialization {
            let original = try XCTUnwrap(files["jsreport.cls"])
            let start = "%% initialize\n\\normalsize\n"
            XCTAssertTrue(original.contains(start))
            files["jsreport.cls"] = original.replacingOccurrences(of: start, with: initialization + "\n")
        }
        let profileOption = profile == .pTeX ? "platex" : "uplatex"
        if noMagnification {
            // Reduced continuous OT1 family. The optional '=' in the
            // hyphen assignment differs from the preloaded declaration.
            files["type1cm.sty"] = #"""
            \DeclareFontFamily{OT1}{cmr}{\hyphenchar\font=\#(hyphen)}
            \DeclareFontShape{OT1}{cmr}{m}{n}{<-9>cmr8<9-10>cmr9<10-12>cmr10<12->cmr12}{}
            """#
        }
        let scaling = noMagnification ? ",nomag*" : ""
        files["probe.tex"] = "\\documentclass[" + profileOption + scaling + ",10pt,oneside]{jsreport}\n"
            + afterClass + "\n" + "\\begin{document}\\makeatletter\n" + setup
            + "\n\\noindent 日本語 A\\newpage\\noindent 日本語 B\\end{document}"
        return try Baren.compile(entry: "probe.tex", files: files,
                                 fontProfile: .computerModern, engineProfile: profile, readerLayout: reader ? layout : nil)
    }

    func testJapaneseOutputReusesTheNormalFontAfterScaling() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let check = #"""
            \expandafter\ifx\csname OT1/cmr/m/n/10\endcsname\relax\errmessage{Missing selector}\fi
            {\expandafter\let\csname OT1/cmr/m/n/10\endcsname\relax}
            """#
            for reader in [false, true] {
                let document = try japaneseOutputFontProbe(setup: check, profile: profile,
                                                            noMagnification: true, reader: reader)
                XCTAssertEqual(document.pages.count, 2)
                for (page, letter) in zip(document.pages, ["A", "B"]) {
                    let run = try XCTUnwrap(page.runs.first { $0.text == letter })
                    XCTAssertEqual(run.texFont, "cmr10")
                    // 10 pt in the original, scaled once by Reader at 137%.
                    XCTAssertEqual(run.sizeSP, reader ? 897_843 : 655_360)
                }
            }
        }
    }

    func testJapaneseClassChecksASecondSizeEvenInsideAGroup() throws {
        let plain = #"\normalsize{\fontsize{9}{11}\selectfont}\normalsize"#
        XCTAssertEqual(try japaneseOutputFontProbe(noMagnification: true, initialization: plain).pages.count, 2)
        let changed = #"""
        \normalsize
        {\let\savedhelper\extract@font
         \def\extract@font{\global\def\marker{true}\savedhelper}
         \fontsize{9}{11}\selectfont}
        \normalsize
        """#
        XCTAssertThrowsError(try japaneseOutputFontProbe(noMagnification: true, initialization: changed)) { error in
            XCTAssertTrue(String(describing: error).contains("A changed NFSS helper"), String(describing: error))
        }
    }

    func testJapaneseClassRejectsTemporaryChangesOfTheNFSSConstants() throws {
        for (name, value, saved) in [
            ("z@", "10pt", "0pt"), ("p@", "2pt", "1pt"),
            ("m@ne", "0", "-1"), ("maxdimen", "5pt", "16383.99999pt")
        ] {
            let initialization = "\\\(name)=\(value) \\normalsize \\\(name)=\(saved)"
            XCTAssertThrowsError(try japaneseOutputFontProbe(noMagnification: true, initialization: initialization), name) { error in
                XCTAssertTrue(String(describing: error).contains("A changed NFSS helper"), "\(name): \(error)")
            }
        }
    }

    func testJapaneseSelectorCannotStandInForAChangedHyphenPolicy() throws {
        XCTAssertThrowsError(try japaneseOutputFontProbe(noMagnification: true, hyphen: -1)) { error in
            XCTAssertTrue(String(describing: error).contains("A new Japanese font lookup"), String(describing: error))
        }
    }

    func testJapaneseClassCannotHideChangesDuringFontSelection() throws {
        for helper in ["extract@font", "define@newfont", "curr@fontshape", "jsc@fstrunc",
                       "@iwhiledim", "@gobble", "rem@pt", "@firstofone"] {
            let initialization = #"""
            \let\savedhelper\\#(helper)
            \def\\#(helper){\typeout{CALLBACK}\savedhelper}
            \normalsize
            \let\\#(helper)\savedhelper

            """#
            XCTAssertThrowsError(try japaneseOutputFontProbe(noMagnification: true, initialization: initialization), helper) { error in
                let expected = helper == "define@newfont"
                    ? "A changed NFSS pickup" : "A changed NFSS helper"
                XCTAssertTrue(String(describing: error).contains(expected), "\(helper): \(error)")
            }
        }
    }

    func testJapaneseOutputRejectsAResetBetweenClassAndDocument() throws {
        let reset = #"\expandafter\let\csname OT1/cmr/m/n/10\endcsname\relax"#
        XCTAssertThrowsError(try japaneseOutputFontProbe(noMagnification: true, afterClass: reset)) { error in
            XCTAssertTrue(String(describing: error).contains("A new Japanese font lookup"), String(describing: error))
        }
    }

    func testJapaneseOutputRejectsAResetAfterTheClassSelectedItsFont() throws {
        for reset in [
            #"\expandafter\let\csname OT1/cmr/m/n/10\endcsname\relax"#,
            #"\expandafter\let\csname OT1/cmr/m/n/10\endcsname\undefined"#,
            #"{\expandafter\global\expandafter\let\csname OT1/cmr/m/n/10\endcsname\relax}"#,
            #"\expandafter\def\csname OT1/cmr/m/n/10\endcsname{\typeout{CALLBACK}}"#,
            #"\expandafter\let\expandafter\saved\csname OT1/cmr/m/n/10\endcsname\expandafter\let\csname OT1/cmr/m/n/10\endcsname\saved"#
        ] {
            XCTAssertThrowsError(try japaneseOutputFontProbe(setup: reset, noMagnification: true)) { error in
                XCTAssertTrue(String(describing: error).contains("A new Japanese font lookup"), String(describing: error))
            }
        }
    }

    func testJapaneseOutputKeepsTheKernelGetterAfterLocalRestoration() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let ordinary = try japaneseOutputFontProbe(profile: profile)
            XCTAssertEqual(ordinary.pages.count, 2)
            let restored = try japaneseOutputFontProbe(setup:
                #"{\def\get@external@font{\typeout{UNUSED}}\let\jsc@get@external@font\undefined}"#,
                profile: profile)
            XCTAssertEqual(try Baren.json(ordinary), try Baren.json(restored))
        }
    }

    func testJapaneseOutputRejectsChangedKernelGetters() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            for setup in [#"\def\get@external@font{\typeout{CALLBACK}}"#,
                          #"\let\get@external@font\undefined"#, #"\let\get@external@font\relax"#] {
                XCTAssertThrowsError(try japaneseOutputFontProbe(setup: setup, profile: profile), setup) { error in
                    XCTAssertTrue(String(describing: error).contains("A redefined get@external@font"), String(describing: error))
                }
            }
        }
    }

    func testJapaneseScalingAliasRetainsOnlyTheUnchangedKernelGetter() throws {
        // jsclasses saves the installed getter before replacing the public
        // command. Check this meaning contract without loading type1cm or
        // broadening the existing nomag* acquisition/cache boundary.
        for (setup, unchanged) in [
            ("", true), (#"{\let\jsc@get@external@font\undefined}"#, true),
            (#"\def\jsc@get@external@font{\typeout{CALLBACK}}"#, false),
            (#"\let\jsc@get@external@font\undefined"#, false),
            (#"\let\jsc@get@external@font\relax"#, false)
        ] {
            let source = #"""
            \makeatletter
            \let\jsc@get@external@font\get@external@font
            \def\get@external@font{%
              \jsc@preadjust@extract@font
              \jsc@get@external@font}
            """# + "\n" + setup + "\n\\bye"
            let job = EngineJob(project: try ProjectInputs(files: ["probe.tex": source]))
            _ = try job.run("probe.tex")
            XCTAssertEqual(try job.hasKernelMeaning(job.controlToken("jsc@get@external@font"),
                                                   named: "get@external@font"), unchanged)
            XCTAssertFalse(try job.hasKernelMeaning(job.controlToken("get@external@font"),
                                                   named: "get@external@font"))
        }
    }
}
