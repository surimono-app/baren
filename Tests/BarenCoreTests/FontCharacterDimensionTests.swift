import Foundation
import XCTest
@testable import BarenCore

final class FontCharacterDimensionTests: XCTestCase {
    private let stockProfiles: [BarenEngineProfile] = [.standard, .pdfTeX, .dvi]

    private func compile(_ source: String, engine: BarenEngineProfile = .standard,
                         font: BarenFontProfile = .computerModern, bytes: [String: Data] = [:]) throws -> PageDocument {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ], byteFiles: bytes, fontProfile: font, engineProfile: engine).document
    }

    private let probes = #"""
    \def\out#1{\immediate\write16{M:#1}}
    \def\probe#1#2{\number\fontcharwd#1#2 /\number\fontcharht#1#2 /%
    \number\fontchardp#1#2 /\number\fontcharic#1#2 /\iffontchar#1#2 Y\else N\fi}
    """#

    private func trace(_ document: PageDocument) -> [String] {
        document.messages.filter { $0.hasPrefix("M:") }
    }

    // Reference values are from pdfTeX 1.40.26. The size just above 128pt
    // exercises the preliminary halving in TeX's fixed-point scaling.
    func testAllDimensionsUsePhysicalSlotsAndTeXScaling() throws {
        let source = probes + #"""
        \font\roman=cmr10
        \font\italic=cmti10
        \font\large=cmr10 at 13.125pt
        \font\ratio=cmr10 scaled 1095
        \font\bigitalic=cmti10 at 8388611sp
        \font\high=ecrm1000
        \out{roman=\probe\roman{65}}
        \out{italic=\probe\italic{102}}
        \out{large=\probe\large{65}}
        \out{scaled=\probe\ratio{65}}
        \out{huge=\probe\bigitalic{102}}
        \out{ec=\probe\high{255}}
        \out{limits=\probe\roman{0};\probe\roman{127};\probe\roman{128};\probe\roman{255}}
        \let\copied\nullfont
        \out{null=\probe\nullfont{65};\probe\copied{255}}
        X\end
        """#
        for engine in stockProfiles {
            XCTAssertEqual(trace(try compile(source, engine: engine)), [
                "M:roman=491521/447828/0/0/Y",
                "M:italic=200976/455111/127431/138900/Y",
                "M:large=645121/587775/0/0/Y",
                "M:scaled=538215/490372/0/0/Y",
                "M:huge=2572496/5825425/1631120/1777920/Y",
                "M:ec=327600/451360/0/0/Y",
                "M:limits=409601/447828/0/0/Y;327681/437688/0/0/Y;0/0/0/0/N;0/0/0/0/N",
                "M:null=0/0/0/0/N;0/0/0/0/N"
            ], engine.rawValue)
        }
    }

    func testDimensionsParticipateInExpressionsAssignmentsAndConditions() throws {
        let source = probes + #"""
        \font\roman=cmr10
        \font\italic=cmti10
        \def\report#1#2#3{\out{\string#1=\the#1#2#3 /\number#1#2#3 /\number\dimexpr#1#2#3+1sp\relax}}
        \report\fontcharwd\roman{65}
        \report\fontcharht\roman{'101}
        \report\fontchardp\roman{"67}
        \report\fontcharic\italic{`f}
        \out{expr=\number\dimexpr\fontcharwd\roman65-\fontcharht\roman65+2\fontcharic\italic102\relax}
        \out{ifdim=\ifdim\fontcharht\roman65>6pt Y\else N\fi/\ifdim\fontchardp\roman103=127431sp Y\else N\fi}
        \dimen0=\fontcharht\roman\numexpr64+1\relax
        \count80=\fontcharic\italic102
        \skip0=\fontchardp\roman103 plus 1pt
        \out{assigned=\number\dimen0/\the\count80/\the\skip0}
        \out{condition=\iftrue\number\fontchardp\roman103\else N\fi}
        X\end
        """#
        XCTAssertEqual(trace(try compile(source)), [
            #"M:\fontcharwd=7.50002pt/491521/491522"#,
            #"M:\fontcharht=6.83331pt/447828/447829"#,
            #"M:\fontchardp=1.94444pt/127431/127432"#,
            #"M:\fontcharic=2.11945pt/138900/138901"#,
            "M:expr=321493", "M:ifdim=Y/Y", "M:assigned=447828/138900/1.94444pt plus 1.0pt", "M:condition=127431"
        ])
    }

    func testPrimitiveIdentitySurvivesNoexpandAndLocalShadowing() throws {
        let source = probes + #"""
        \def\check#1{\out{\string#1=\ifdefined#1Y\else N\fi/\ifpdfprimitive#1Y\else N\fi/%
        \expandafter\ifpdfprimitive\noexpand#1Y\else N\fi/\expandafter\ifx\noexpand#1#1Y\else N\fi/%
        \expandafter\meaning\noexpand#1}}
        \check\fontcharwd
        \check\fontcharht
        \check\fontchardp
        \check\fontcharic
        \font\roman=cmr10
        \let\copy\fontcharht
        \out{alias=\ifx\copy\fontcharht Y\else N\fi/\ifpdfprimitive\copy Y\else N\fi}
        {\let\fontcharht\relax
        \out{shadow=\meaning\fontcharht/\number\copy\roman65 /\ifpdfprimitive\fontcharht Y\else N\fi}}
        \out{restored=\number\fontcharht\roman65 /\ifpdfprimitive\fontcharht Y\else N\fi}
        X\end
        """#
        for engine in stockProfiles {
            XCTAssertEqual(trace(try compile(source, engine: engine)), [
                #"M:\fontcharwd=Y/Y/Y/Y/\fontcharwd"#, #"M:\fontcharht=Y/Y/Y/Y/\fontcharht"#,
                #"M:\fontchardp=Y/Y/Y/Y/\fontchardp"#, #"M:\fontcharic=Y/Y/Y/Y/\fontcharic"#,
                "M:alias=Y/N", #"M:shadow=\relax/447828/N"#, "M:restored=447828/Y"
            ], engine.rawValue)
        }
    }

    func testCurrentAndFrozenFontAliasesUseTheirOwnPhysicalInstances() throws {
        let source = probes + #"""
        \font\roman=cmr10
        \font\italic=cmti10
        \let\current\font
        \italic
        \expandafter\let\expandafter\fixed\the\font
        \let\alias\italic
        \out{before=\probe\current{102}}
        {\roman \out{local=\probe\current{102};\probe\fixed{102}}}
        \out{after=\probe\font{102};\probe\alias{102}}
        {\nullfont \out{null=\probe\font{65};\probe{\the\font}{65}}}
        \roman X\end
        """#
        let italic = "200976/455111/127431/138900/Y"
        XCTAssertEqual(trace(try compile(source)), [
            "M:before=" + italic, "M:local=200250/455111/0/50973/Y;" + italic,
            "M:after=" + italic + ";" + italic, "M:null=0/0/0/0/N;0/0/0/0/N"
        ])
    }

    func testMathOnlyFontInspectionAgreesBeforeAndAfterFreezingTheIdentifier() throws {
        let source = #"\documentclass{probe}\pagestyle{empty}\begin{document}"# + probes + #"""
        \out{before=\probe{\scriptfont1 }{103}}
        \noindent $A_g$\par
        \let\family\scriptfont
        \expandafter\let\expandafter\frozen\the\family1
        \out{name=\fontname\family1/\fontname\frozen}
        \out{text=\probe{\textfont0 }{65}}
        \out{script=\probe{\scriptfont1 }{103}}
        \out{expanded=\probe{\the\scriptfont1 }{103}}
        \out{fixed=\probe\frozen{103}}
        \out{tiny=\probe{\the\scriptscriptfont1 }{102}}
        \out{empty=\probe{\the\textfont15 }{65}}
        \end{document}
        """#
        for engine in stockProfiles {
            XCTAssertEqual(trace(try compile(source, engine: engine)), [
                "M:before=0/0/0/0/N", "M:name=cmmi7/cmmi7", "M:text=491521/447828/0/0/Y",
                "M:script=255675/197518/89201/16460/Y", "M:expanded=255675/197518/89201/16460/Y",
                "M:fixed=255675/197518/89201/16460/Y", "M:tiny=224144/227555/63715/38685/Y",
                "M:empty=0/0/0/0/N"
            ], engine.rawValue)
        }
    }

    func testMetricOnlyFontsDoNotShadowBuiltInMathDimensions() throws {
        // Inspection via a saved identifier must resolve to the same TFM
        // as inspection via the family register that produced it.
        let mathNames = Set(try MathFont.catalog.get().keys)
        let externalNames = NFSSFontInventory.metricPaths.keys.map { String($0.dropLast(4)) }
        XCTAssertEqual(mathNames.intersection(externalNames), [])
    }

    private func signedMetrics(missingRecord: UInt32 = 0) -> Data {
        // A small TFM in the existing metric-only inventory. A has negative
        // depth. B's nonzero width index points to zero. C is missing inside
        // the character range. D has a negative italic correction.
        let directory: [UInt16] = [23, 2, 65, 68, 3, 3, 2, 3, 0, 0, 0, 0]
        let words: [UInt32] = [
            0, 10 << 20, 0x0111_0400, 0x0220_0000, missingRecord, 0x0110_0800,
            0, 0x0008_0000, 0, 0, 0x000C_0000, 0x0006_0000,
            0, 0xFFFC_0000, 0, 0x0003_0000, 0xFFFE_0000
        ]
        return Data(directory.flatMap { withUnsafeBytes(of: $0.bigEndian) { Array($0) } }
            + words.flatMap { withUnsafeBytes(of: $0.bigEndian) { Array($0) } })
    }

    func testSignedTFMValuesAndZeroWidthAreIndependentOfRendering() throws {
        let data = signedMetrics()
        let source = probes + #"""
        \font\sample=phvb
        \out{A=\probe\sample{65}}
        \out{B=\probe\sample{66}}
        \out{C=\probe\sample{67}}
        \out{D=\probe\sample{68}}
        \out{sign=\the\fontchardp\sample65 /\the\fontcharic\sample68}
        \out{negative=\ifdim\fontchardp\sample65<0pt Y\else N\fi}
        X\end
        """#
        let result = try compile(source, bytes: ["phvb.tfm": data])
        XCTAssertEqual(trace(result), [
            "M:A=327680/491520/-163840/122880/Y", "M:B=0/245760/0/0/Y", "M:C=0/0/0/0/N",
            "M:D=327680/491520/0/-81920/Y", "M:sign=-2.5pt/-1.25pt", "M:negative=Y"
        ])
        XCTAssertEqual(result.pages.flatMap(\.runs).map(\.text), ["X"])
        XCTAssertThrowsError(try compile(#"\font\sample=phvb \sample A\end"#, bytes: ["phvb.tfm": data])) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable physical text font: phvb"))
        }
    }

    func testMissingCharacterCanStillHaveIndexedDimensions() throws {
        // pdfTeX 1.40.26 queries the in-range TFM record even when its
        // width index says the glyph does not exist. Slot 69 is out of range.
        let data = signedMetrics(missingRecord: 0x0011_0400)
        let metrics = try TeXFontMetrics(data: data)
        XCTAssertNil(metrics.width(of: 67, at: 655360))
        XCTAssertNil(metrics.height(of: 67, at: 655360))
        XCTAssertNil(metrics.depth(of: 67, at: 655360))
        XCTAssertNil(metrics.italicCorrection(of: 67, at: 655360))
        let source = probes + #"""
        \font\sample=phvb
        \out{C=\probe\sample{67}}
        \out{outside=\probe\sample{69}}
        X\end
        """#
        for engine in stockProfiles {
            let result = try compile(source, engine: engine, bytes: ["phvb.tfm": data])
            XCTAssertEqual(trace(result), ["M:C=0/491520/-163840/122880/N", "M:outside=0/0/0/0/N"])
        }
    }

    func testSharedMathAndTextSlotsHaveIdenticalVerticalAndItalicMetrics() throws {
        let text = try StockTextFace.catalog.get(), math = try MathFont.catalog.get()
        let shared = Set(text.keys).intersection(math.keys)
        XCTAssertTrue(shared.contains("cmr10"))
        for name in shared.sorted() {
            let a = try XCTUnwrap(text[name]?.metrics), b = try XCTUnwrap(math[name])
            for size: Int64 in [a.designSizeSP, 9_912_320] {
                for slot in UInt8.min...UInt8.max {
                    let context = "\(name) slot \(slot) at \(size)sp"
                    XCTAssertEqual(a.height(of: slot, at: size), b.height(of: slot, at: size), context)
                    XCTAssertEqual(a.depth(of: slot, at: size), b.depth(of: slot, at: size), context)
                    XCTAssertEqual(a.italicCorrection(of: slot, at: size), b.italicCorrection(of: slot, at: size), context)
                }
            }
        }
    }

    func testDimensionsInRunningHeads() throws {
        let result = try compile(#"""
        \documentclass{baren}\makeatletter
        \def\ps@probe{\ps@empty\def\@oddhead{\hbox{}\normalfont\leftmark\hfil\thepage}}
        \def\leftmark{\font\review=cmti10 \relax\number\fontcharht\review102/%
          \number\fontchardp\review102/\number\fontcharic\review102/}
        \makeatother\begin{document}\pagestyle{probe}X\end{document}
        """#)
        XCTAssertEqual(result.pages.first?.runs.filter { $0.role == "header" }.map(\.text).joined(),
                       "455111/127431/138900/1")
    }

    func testSkippedBranchCountsTheSavedConditional() throws {
        let source = #"""
        \ExplSyntaxOn
        \immediate\write16{M:\iffalse\tex_iffontchar:D\nullfont65 A\else B\fi C\else D\fi}
        \ExplSyntaxOff
        X\end
        """#
        for engine in stockProfiles + [.pTeX, .upTeX] {
            XCTAssertEqual(trace(try compile(source, engine: engine)), ["M:D"])
        }
    }

    func testTXCoverageDoesNotSupplyUnknownDimensions() throws {
        let source = probes + #"""
        \font\ring=txsy at 16pt
        \out{ring=\probe\ring{13}}
        \out{outside=\probe\ring{128}}
        \out{physical=\iffontchar\ring0 Y\else N\fi/\iffontchar\ring127 Y\else N\fi}
        X\end
        """#
        XCTAssertEqual(trace(try compile(source)), [
            "M:ring=903873/696778/162529/0/Y", "M:outside=0/0/0/0/N", "M:physical=Y/Y"
        ])
        for suffix in ["wd", "ht", "dp", "ic"] {
            let text = #"\font\ring=txsy \typeout{\the\fontchar"# + suffix + #"\ring0}X\end"#
            XCTAssertThrowsError(try compile(text)) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable TX symbol"), String(describing: $0))
            }
        }
    }

    func testDimensionsRemainReadOnlyAndCheckBothOperands() throws {
        for suffix in ["wd", "ht", "dp", "ic"] {
            let command = #"\fontchar"# + suffix
            for (source, reason) in [
                (#"\typeout{\the"# + command + #"\font-1}"#, "eight-bit character code"),
                (#"\typeout{\the"# + command + #"\nullfont256}"#, "eight-bit character code"),
                (#"\typeout{\the"# + command + #"\relax65}"#, "font identifier"),
                (#"\advance"# + command + #"\font65 by 1pt"#, "Expected a count or dimension register after advance"),
                (#"\muskip0="# + command + #"\font65"#, "Incompatible glue units")
            ] {
                XCTAssertThrowsError(try compile(source + #" X\end"#)) {
                    XCTAssertTrue(String(describing: $0).contains(reason), "\(source): \($0)")
                }
            }
        }
    }

    func testDimensionAvailabilityFollowsTheStockEightBitProfile() throws {
        let source = probes + #"""
        \def\available#1{\ifdefined#1Y\else N\fi}
        \out{profile=\available\fontcharwd/\available\fontcharht/\available\fontchardp/\available\fontcharic/\available\iffontchar}
        X\end
        """#
        for engine in stockProfiles + [.pTeX, .upTeX] {
            for font in [BarenFontProfile.computerModern, .bundled] {
                let visible = stockProfiles.contains(engine) && font == .computerModern
                XCTAssertEqual(trace(try compile(source, engine: engine, font: font)),
                               [visible ? "M:profile=Y/Y/Y/Y/Y" : "M:profile=N/N/N/N/Y"])
                if !visible {
                    XCTAssertThrowsError(try compile(#"\typeout{\the\fontcharht\font65}X\end"#, engine: engine, font: font)) {
                        XCTAssertTrue(String(describing: $0).contains("Fontcharht requires"), String(describing: $0))
                    }
                }
            }
        }
    }

    func testExplFontAliasesRetainPrimitiveMeaningsAndAllowLocalRebinding() throws {
        // Both latex and pdflatex keep the primitive behind each alias, but
        // the alias itself does not have the original primitive spelling.
        let source = #"""
        \ExplSyntaxOn
        \def\out#1{\immediate\write16{M:#1}}
        \def\identity#1#2{\ifx#1#2Y\else N\fi/\ifpdfprimitive#1Y\else N\fi/\ifpdfprimitive#2Y\else N\fi}
        \out{wd=\identity\tex_fontcharwd:D\fontcharwd}
        \out{ht=\identity\tex_fontcharht:D\fontcharht}
        \out{dp=\identity\tex_fontchardp:D\fontchardp}
        \out{ic=\identity\tex_fontcharic:D\fontcharic}
        \out{exists=\identity\tex_iffontchar:D\iffontchar}
        \font\sample=cmti10~
        \out{values=\number\tex_fontcharwd:D\sample102/\number\tex_fontcharht:D\sample102/%
          \number\tex_fontchardp:D\sample102/\number\tex_fontcharic:D\sample102/\tex_iffontchar:D\sample102 Y\else N\fi}
        \let\saved\tex_fontcharht:D
        {\let\fontcharht\relax
         \let\iffontchar\relax
         \out{shadow=\identity\tex_fontcharht:D\fontcharht/\number\tex_fontcharht:D\sample102/%
            \tex_iffontchar:D\sample102 Y\else N\fi/\tex_iffontchar:D\sample255 Y\else N\fi}
         \let\tex_fontcharht:D\tex_fontchardp:D
         \out{rebound=\identity\tex_fontcharht:D\fontchardp/\number\tex_fontcharht:D\sample102/\number\saved\sample102}}
        \out{restored=\identity\tex_fontcharht:D\fontcharht/\number\tex_fontcharht:D\sample102}
        \ExplSyntaxOff
        \documentclass{probe}\pagestyle{empty}\begin{document}X\end{document}
        """#
        for engine in stockProfiles {
            XCTAssertEqual(trace(try compile(source, engine: engine)), [
                "M:wd=Y/N/Y", "M:ht=Y/N/Y", "M:dp=Y/N/Y", "M:ic=Y/N/Y", "M:exists=Y/N/Y",
                "M:values=200976/455111/127431/138900/Y", "M:shadow=N/N/N/455111/Y/N",
                "M:rebound=Y/N/Y/127431/455111", "M:restored=Y/N/Y/455111"
            ], engine.rawValue)
        }
    }

    func testExplAliasesOnlyExposeTheirAvailablePrimitives() throws {
        let source = #"""
        \ExplSyntaxOn
        \def\available#1{\ifdefined#1Y\else N\fi}
        \immediate\write16{M:aliases=\available\tex_fontcharwd:D/\available\tex_fontcharht:D/%
          \available\tex_fontchardp:D/\available\tex_fontcharic:D/\available\tex_iffontchar:D}
        \immediate\write16{M:condition=\ifx\tex_iffontchar:D\iffontchar Y\else N\fi/\tex_iffontchar:D\nullfont65 Y\else N\fi}
        \ExplSyntaxOff
        X\end
        """#
        for engine in stockProfiles + [.pTeX, .upTeX] {
            for font in [BarenFontProfile.computerModern, .bundled] {
                let visible = stockProfiles.contains(engine) && font == .computerModern
                XCTAssertEqual(trace(try compile(source, engine: engine, font: font)),
                               [visible ? "M:aliases=Y/Y/Y/Y/Y" : "M:aliases=N/N/N/N/Y", "M:condition=Y/N"])
            }
        }
    }
}
