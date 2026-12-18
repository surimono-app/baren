import Foundation
import XCTest
@testable import BarenCore

final class FontCharacterWidthTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/font-character-width")
    }

    private func compile(_ source: String, engine: BarenEngineProfile = .standard,
                         font: BarenFontProfile = .computerModern) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                    with: #"\documentclass{probe}"#),
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ], fontProfile: font, engineProfile: engine)
    }

    private func fixture(_ name: String, engine: BarenEngineProfile = .standard) throws -> [String] {
        let file = fixtures.appendingPathComponent(name + ".tex")
        let document = try compile(String(contentsOf: file, encoding: .utf8), engine: engine)
        return document.messages.filter { $0.hasPrefix("FW:") }
    }

    func testMetricOnlyFontUsesTheProvidedBinaryWithoutEnablingGlyphs() throws {
        // Substitute a known *input file* in this test. Widths must come
        // from its bytes, not from a font table keyed by the requested name.
        let cm = Data(PackageResources.cmr10_tfm)
        let input = #"""
        \font\review = phvb at 9pt
        \font\heading = ptmb.tfm scaled 1000
        \typeout{FW:\fontname\review/\fontname\heading}
        \typeout{FW:\number\fontcharwd\review65/\number\fontcharwd\heading65}
        \typeout{FW:\number\fontdimen6\heading/\iffontchar\review65Y\else N\fi}
        """#
        for engine in [BarenEngineProfile.standard, .pdfTeX, .dvi] {
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": input + #"\relax X\bye"#],
                byteFiles: ["phvb.tfm": cm, "ptmb.tfm": cm], fontProfile: .computerModern, engineProfile: engine).document
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FW:") }, [
                "FW:phvb at 9.0pt/ptmb", "FW:442369/491521", "FW:655361/Y"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text), ["X"])
        }
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": #"\font\review=phvb \review X\bye"#],
            byteFiles: ["phvb.tfm": cm], fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable physical text font: phvb"))
        }
    }

    func testExternalMetricsRetainLookupPrecedenceAndInvalidateCachedResults() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tree = root.appendingPathComponent("texmf")
        let metrics = tree.appendingPathComponent("fonts/tfm/adobe/times/ptmb.tfm")
        try FileManager.default.createDirectory(at: tree.appendingPathComponent("tex"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: metrics.deletingLastPathComponent(), withIntermediateDirectories: true)
        let source = #"\font\heading = ptmb \typeout{FW:\number\fontcharwd\heading65}X\bye"#
        try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
        var cache = BarenCompilationCache()
        func run() throws -> [String] {
            try cache.compileProject(entry: "main.tex", root: root, texmf: tree, fontProfile: .computerModern)
                .document.messages.filter { $0.hasPrefix("FW:") }
        }
        XCTAssertThrowsError(try run()) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable physical text font: ptmb"))
        }
        try Data(PackageResources.cmr10_tfm).write(to: metrics)
        XCTAssertEqual(try run(), ["FW:491521"])
        XCTAssertEqual(try run(), ["FW:491521"])
        XCTAssertTrue(cache.reusedLastCompilation)
        let project = try Baren.portableProject(entry: "main.tex", root: root, texmf: tree, fontProfile: .computerModern)
        XCTAssertEqual(project.distributionFiles, ["ptmb.tfm"])
        XCTAssertEqual(project.origins["ptmb.tfm"], "texmf-dist/fonts/tfm/adobe/times/ptmb.tfm")
        let copy = try Baren.compileProject(entry: project.entry, files: project.files, byteFiles: project.byteFiles ?? [:],
            origins: project.origins, distributionFiles: project.distributionFiles ?? [], fontProfile: .computerModern)
        XCTAssertEqual(copy.document.messages.filter { $0.hasPrefix("FW:") }, ["FW:491521"])
        try Data(PackageResources.ptmr8t_tfm).write(to: root.appendingPathComponent("ptmb.tfm"))
        XCTAssertNotEqual(try run(), ["FW:491521"])
        XCTAssertFalse(cache.reusedLastCompilation)
        try Data([0, 1, 2]).write(to: root.appendingPathComponent("ptmb.tfm"))
        XCTAssertThrowsError(try run()) {
            XCTAssertTrue(String(describing: $0).contains("Invalid physical font metric: ptmb.tfm"))
        }
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
            byteFiles: ["ptmb.tfm": Data(PackageResources.cmr10_tfm)], fontProfile: .bundled)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable physical text font: ptmb"))
        }
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                byteFiles: ["ptmb.tfm": Data(PackageResources.cmr10_tfm)], fontProfile: .computerModern, engineProfile: engine)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported Japanese metric file ptmb"), String(describing: $0))
            }
        }
    }

    func testFirstMetricLookupInRunningHeadReplaysFromPortableInput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tree = root.appendingPathComponent("texmf")
        let metrics = tree.appendingPathComponent("fonts/tfm/adobe/helvetic/phvb.tfm")
        try FileManager.default.createDirectory(at: tree.appendingPathComponent("tex"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: metrics.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(PackageResources.cmr10_tfm).write(to: metrics)
        let source = #"""
        \documentclass{baren}\makeatletter
        \def\ps@probe{\ps@empty\def\@oddhead{\hbox{}\normalfont\leftmark\hfil\thepage}}
        \def\leftmark{\font\review=phvb \relax\number\fontcharwd\review65}
        \makeatother\begin{document}\pagestyle{probe}X\end{document}
        """#
        try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
        let project = try Baren.portableProject(entry: "main.tex", root: root, texmf: tree, fontProfile: .computerModern)
        XCTAssertEqual(project.distributionFiles, ["phvb.tfm"])
        let copy = try Baren.compileProject(entry: project.entry, files: project.files, byteFiles: project.byteFiles ?? [:],
            origins: project.origins, distributionFiles: project.distributionFiles ?? [], fontProfile: .computerModern)
        XCTAssertEqual(copy.document.pages.first?.runs.filter { $0.role == "header" }.map(\.text).joined(), "4915211")
    }

    func testCompletedChildTransfersMetricDependencyWithoutLeakingItsSelector() throws {
        let project = try ProjectInputs(files: [:], byteFiles: ["phvb.tfm": Data(PackageResources.cmr10_tfm)])
        let parent = EngineJob(project: project, fontProfile: .computerModern)
        parent.io.capture = PortableInputCapture()
        let child = EngineJob(project: project, fontProfile: .computerModern)
        child.inheritTeXState(from: parent)
        try child.definePhysicalFont("phvb", selector: .control("review"), global: false)
        XCTAssertTrue(parent.nfssFonts.externalMetrics.isEmpty)
        try parent.adoptFontStateAndMatches(from: child)
        XCTAssertEqual(parent.inputBudget.bytesRead, PackageResources.cmr10_tfm.count)
        try parent.adoptFontStateAndMatches(from: child)
        XCTAssertEqual(parent.inputBudget.bytesRead, PackageResources.cmr10_tfm.count)
        XCTAssertNil(parent.state.definitions[.control("review")])
        XCTAssertEqual(parent.io.capture?.files["phvb.tfm"]?.file.originalBytes, Data(PackageResources.cmr10_tfm))
        XCTAssertEqual(try parent.physicalMetrics("phvb").width(of: 65, at: 655360), 491521)
    }

    func testWidthIsAnInternalDimensionNotAnIntegerOrRegister() throws {
        for engine in [BarenEngineProfile.standard, .pdfTeX, .dvi] {
            XCTAssertEqual(try fixture("01-dimension", engine: engine), [
                "FW:metrics=655361/491521/182045/0", "FW:named=491521/442369/0",
                "FW:dimen-as-int=182045", "FW:display=7.50002pt/0.0pt", "FW:ifdim=yes"
            ], engine.rawValue)
        }
        XCTAssertEqual(try fixture("06-glue"), [
            "FW:big=7434258", "FW:glue=7.50002pt plus 2.77779pt minus 0.00002pt",
            "FW:branch=Y", "FW:freeze=7.50002pt/364090"
        ])
    }

    func testWidthDeterminesThePhysicalMinipageAndInnerKern() throws {
        let dist = try ReferenceTeX.current.distribution()
        let doc = try Baren.compileProject(entry: "02-minipage.tex", root: fixtures, texmf: dist,
            fontProfile: .computerModern, engineProfile: .dvi).document
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FW:") }, [
            "FW:inside=cmr9/2031620/454561/491521", "FW:outside=cmr10/491521"
        ])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text), ["A", "A"])
        XCTAssertEqual(runs.compactMap(\.texFont), ["cmr9", "cmr9"])
        XCTAssertEqual(runs.map(\.advanceSP), [454561, 454561])
        if runs.count == 2 { XCTAssertEqual(runs[1].xSP - runs[0].xSP, 909122) }
    }

    func testWidthScanDoesNotConsumeAfterAssignmentOrConditionalBoundaries() throws {
        let document = try compile(#"""
        \documentclass{article}
        \pagestyle{empty}
        \begin{document}
        \def\probe{\typeout{FW:after=\the\count80}}
        \afterassignment\probe \count80=\fontcharwd\font65\relax
        \typeout{FW:c=\ifnum\fontcharwd\font65=\fontcharwd\font65Y\else N\fi}
        \typeout{FW:cond=\iftrue\number\fontcharwd\font65\else Z\fi}
        \typeout{FW:alias=\meaning\fontcharwd}
        \noindent X\end{document}
        """#)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("FW:") }, [
            "FW:after=491521", "FW:c=Y", "FW:cond=491521", #"FW:alias=\fontcharwd"#
        ])
    }

    func testAliasAndFrozenSelectorKeepTheirIdentities() throws {
        XCTAssertEqual(try fixture("03-selectors"), [
            "FW:identity=Y/Y/N/Y", "FW:select=491521/442369/442369/442369", "FW:return=491521"
        ])
    }

    func testMathFamilyBeforeAndAfterSelection() throws {
        XCTAssertEqual(try fixture("04-math"), [
            #"FW:prefam=\nullfont / 0/0"#, "FW:family=491521/394128/339518",
            "FW:id=394128/491521", "FW:un=0"
        ])
    }

    func testPhysicalSelectorsUseOriginalSlotsAndScaledPointArithmetic() throws {
        XCTAssertEqual(try fixture("05-physical"), [
            "FW:ptm=473168/163840/327680", "FW:normalize=472", "FW:tx=903873/0"
        ])
    }

    func testCurrentNamedAndFrozenWidthsMatchPhysicalBoxAndKern() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        \font\stock=cmr10 \font\nine=cmr10 at 9pt \font\other=ptmr8t
        \font\sansface=cmss10 \font\ec=ecrm1000 \font\palatino=pplr8t
        \def\probe#1#2{{#1\setbox0=\hbox{\char#2}\typeout{FW:\number\wd0/%
          \number\fontcharwd\font#2/\number\fontcharwd#1#2/\number\fontcharwd\the\font#2}}}
        \probe\stock{65}\probe\stock{46}\probe\nine{65}\probe\other{65}
        \probe\sansface{65}\probe\ec{65}\probe\palatino{65}
        \probe\nullfont{65}
        \noindent {\stock A\kern\fontcharwd\stock65 A}\end{document}
        """#
        let doc = try compile(source)
        let widths = [491521, 182045, 442369, 473168, 436908, 491400, 509863, 0]
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FW:") },
                       widths.map { "FW:" + Array(repeating: String($0), count: 4).joined(separator: "/") })
        let runs = doc.pages.flatMap(\.runs).filter { $0.texFont == "cmr10" && $0.text == "A" }
        XCTAssertEqual(runs.map(\.advanceSP), [491521, 491521])
        if runs.count == 2 { XCTAssertEqual(runs[1].xSP - runs[0].xSP, 983042) }
    }

    func testMathAndTextCatalogsAgreeForAllSharedSlotsAtTwoSizes() throws {
        let text = try StockTextFace.catalog.get(), math = try MathFont.catalog.get()
        let shared = Set(text.keys).intersection(math.keys)
        XCTAssertTrue(shared.contains("cmr10"))
        for name in shared.sorted() {
            let a = try XCTUnwrap(text[name]?.metrics), b = try XCTUnwrap(math[name])
            XCTAssertEqual(a.checksum, b.checksum, name)
            XCTAssertEqual(a.designSizeSP, b.designSizeSP, name)
            for size: Int64 in [a.designSizeSP, 9_912_320] {
                for slot in UInt8.min...UInt8.max {
                    XCTAssertEqual(a.width(of: slot, at: size), b.width(of: slot, at: size),
                                   "\(name) slot \(slot) at \(size)sp")
                }
            }
        }
    }

    func testMeasuredZeroAndMissingSlotsAreDistinctFromUnmeasuredTXWidths() throws {
        let doc = try compile(#"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        \setbox0=\hbox{$x$}\expandafter\let\expandafter\sy\the\textfont2
        \mathchardef\zero=8758 \setbox0=\hbox{$\zero$}
        \typeout{FW:zero=\number\wd0/\iffontchar\textfont2 54Y\else N\fi/%
          \number\fontcharwd\textfont2 54/\number\fontcharwd\sy54/%
          \iffontchar\font128Y\else N\fi/\number\fontcharwd\font128}
        \font\ring=txsy at 16pt \ring
        \setbox0=\hbox{\char13}
        \typeout{FW:tx=\number\wd0/\number\fontcharwd\font13/\number\fontcharwd\ring13/%
          \iffontchar\ring0Y\else N\fi/\iffontchar\ring127Y\else N\fi/%
          \iffontchar\ring128Y\else N\fi/\number\fontcharwd\ring128}
        \normalfont \noindent X\end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FW:") }, [
            "FW:zero=0/Y/0/0/N/0", "FW:tx=903873/903873/903873/Y/Y/N/0"
        ])
    }

    func testWidthUsesCurrentMeaningButPrimitiveAliasSurvivesRelax() throws {
        let redefine = #"\def\fontcharwd#1{7pt}\dimen0=\fontcharwd{}\relax\typeout{FW:redef=\the\dimen0}"#
        for (engine, font) in [(BarenEngineProfile.standard, BarenFontProfile.computerModern),
                               (.pdfTeX, .computerModern), (.pTeX, .computerModern),
                               (.upTeX, .computerModern), (.standard, .bundled)] {
            let doc = try compile(redefine + #"X\bye"#, engine: engine, font: font)
            XCTAssertEqual(doc.messages, ["FW:redef=7.0pt"], engine.rawValue)
        }
        let saved = try compile(#"""
        \let\savedwd\fontcharwd \let\fontcharwd\relax
        \typeout{FW:relax=\meaning\fontcharwd/\number\savedwd\font65}X\bye
        """#)
        XCTAssertEqual(saved.messages, [#"FW:relax=\relax/491521"#])
        XCTAssertThrowsError(try compile(#"\let\fontcharwd\relax \typeout{\the\fontcharwd\font65}X\bye"#)) {
            XCTAssertTrue(String(describing: $0).contains("Expected an internal integer, dimension, glue or token register"))
        }
    }

    func testInvalidAndUnmeasuredOperandsAreNotMissingSlots() throws {
        for (body, diagnostic) in [
            (#"\fontcharwd\font-1"#, "eight-bit character code"),
            (#"\fontcharwd\nullfont256"#, "eight-bit character code"),
            (#"\fontcharwd\relax65"#, "font identifier"),
            (#"\fontcharwd\textfont16 65"#, "Invalid math family register")
        ] {
            XCTAssertThrowsError(try compile(#"\typeout{\the"# + body + "}")) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), "\($0)")
            }
        }
        for selector in [#"\test"#, #"\font"#] {
            XCTAssertThrowsError(try compile(#"\font\test=txsy \test\typeout{\number\fontcharwd"# + selector + "0}")) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable TX symbol width"), "\($0)")
            }
        }
        XCTAssertThrowsError(try compile(#"\advance\fontcharwd\font65 by 1pt X\bye"#)) {
            XCTAssertTrue(String(describing: $0).contains("Expected a count or dimension register after advance"))
        }
        XCTAssertThrowsError(try compile(#"\muskip0=\fontcharwd\font65 X\bye"#)) {
            XCTAssertTrue(String(describing: $0).contains("Incompatible glue units"))
        }
    }

    func testBarenDeliberatelyDoesNotAdvertiseWidthOutsideTheStockEightBitProfile() throws {
        for (engine, font) in [(BarenEngineProfile.pTeX, BarenFontProfile.computerModern),
                               (.upTeX, .computerModern), (.standard, .bundled)] {
            let probe = #"\typeout{\ifdefined\fontcharwd Y\else N\fi}X\bye"#
            XCTAssertEqual(try compile(probe, engine: engine, font: font).messages, ["N"])
            XCTAssertThrowsError(try compile(#"\typeout{\the\fontcharwd\font65}"#, engine: engine, font: font)) {
                XCTAssertTrue(String(describing: $0).contains("Fontcharwd requires"), "\($0)")
            }
        }
    }
}
