import Foundation
import XCTest
@testable import BarenCore

final class PDFImageTests: XCTestCase {
    // Independent 192 x 72 RGB8 black PNG. The natural dimensions are those
    // observed from a raw pdfTeX image reference at 72 and 96 dpi.
    private let black = "iVBORw0KGgoAAAANSUhEUgAAAMAAAABICAIAAAAvXW3lAAAAPklEQVR4nO3BAQ0AAADCoPdP7ewBFAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA3okgAAQui7tsAAAAASUVORK5CYII="

    private func compile(_ body: String, data: Data? = nil, layout: ReaderPageLayout? = nil,
                         engine: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let file = try data ?? XCTUnwrap(Data(base64Encoded: black))
        let source = #"\documentclass{baren}\begin{document}"# + "\n" + body + "\n" + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                        byteFiles: ["tile.png": file], engineProfile: engine,
                                        readerLayout: layout).document
    }

    func testSRGBImageKeepsOriginalPNGAndNaturalSize() throws {
        var data = try XCTUnwrap(Data(base64Encoded: black))
        data.insert(contentsOf: try XCTUnwrap(Data(base64Encoded: "AAAAAXNSR0ICQMB9xQ==")), at: 33)
        let doc = try compile(#"\pdfximage{tile.png}\noindent\pdfrefximage\pdflastximage"#, data: data)
        XCTAssertEqual(doc.rasterImages?["png1"]?.png, data)
        let image = try XCTUnwrap(doc.pages.first?.images?.first)
        XCTAssertEqual(image.topRight.xSP - image.topLeft.xSP, 12_630_098)
        XCTAssertEqual(image.bottomLeft.ySP - image.topLeft.ySP, 4_736_287)
    }

    func testPNGMetadataIsRetainedWithoutEnablingGammaConversion() throws {
        var data = try XCTUnwrap(Data(base64Encoded: black))
        for chunk in ["AAAAAXNSR0IArs4c6Q==", "AAAABGdBTUEAALGPC/xhBQ==",
                      "AAAAB3RJTUUH0AIdFzs8DO1M5w==", "AAAAC3RFWHRDcmVhdG9yAERvY35VrSg="] {
            data.insert(contentsOf: try XCTUnwrap(Data(base64Encoded: chunk)), at: 33)
        }
        let source = #"\pdfximage{tile.png}\noindent\pdfrefximage\pdflastximage"#
        let document = try compile(source, data: data)
        XCTAssertEqual(document.rasterImages?["png1"]?.png, data)
        XCTAssertThrowsError(try compile(#"\pdfimageapplygamma=1 "# + source, data: data)) {
            XCTAssertTrue(String(describing: $0).contains("pdfimageapplygamma"), "\($0)")
        }
    }

    func testRGBMatrixProfileKeepsOriginalFileSizeAndDeviceRGBSamples() throws {
        let original = try XCTUnwrap(Data(base64Encoded: black))
        var data = original
        // Synthetic v2 display profile with a shared tone curve.
        let profile = try XCTUnwrap(Data(base64Encoded: "AAAAv2lDQ1BSR0IAAHicY2BgPMAABExAnJtXUhTk7qQQERmlwIAEEpOLCxjwgm/XGBhB9GVd/OqwAs7ykoISIP0BiEWKgJYzMDCygNjpELYEiJ0EYeuA1YQEOQPZDkA2XzoSOwmJnVxQBDSTMQDI5k1JLU4GshOA7HiE3xBuRojlL2ZgsPjOwMA8ESGWNIWBYXs7A4PEHYSYynwGBv4mBoZtB5JLi8qg/mBkMmZgKEmtAPmFISS1GExD7AYDVpgYNQEAgvMzFnq/1Gk="))
        data.insert(contentsOf: profile, at: 33)
        var first = PDFImageStore()
        _ = try first.raster(data, id: 1)
        var next = first.nextPass()
        let sliced = (Data([0, 0]) + data).dropFirst(2)
        _ = try next.raster(sliced, id: 2)
        XCTAssertEqual(next.reusedRasters, 1)
        XCTAssertEqual(next.assets[2]?.png, original)
        XCTAssertEqual(first.assets[1]?.png, next.assets[2]?.png)
        let source = #"\pdfximage{tile.png}\noindent\pdfrefximage\pdflastximage"#
        let expected = try compile(source, data: original)
        let document = try compile(source + #"\typeout{SIZE=\pdffilesize{tile.png}}"#, data: data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(document.pages), try encoder.encode(expected.pages))
        XCTAssertEqual(document.rasterImages?["png1"]?.png, original)
        XCTAssertTrue(document.messages.contains("SIZE=\(data.count)"))

        // Three different alphas (255, 128, 0) with unassociated RGB values.
        let rgba = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAAFklEQVR4nGMQWXDpv9uCSw0VCy4xAAAsaAao8fEgZQAAAABJRU5ErkJggg=="))
        var tagged = rgba
        tagged.insert(contentsOf: profile, at: 33)
        let alpha = try compile(source, data: tagged)
        XCTAssertEqual(alpha.rasterImages?["png1"]?.png, rgba)

        // Truncation, conflicting intents, invalid compression, duplicated
        // profiles and an out-of-order chunk must fail before presentation.
        let intent = try XCTUnwrap(Data(base64Encoded: "AAAAAXNSR0IArs4c6Q=="))
        let truncated = try XCTUnwrap(Data(base64Encoded: "AAAAv2lDQ1BSR0IAAHicY2BgPMAABExAnJtXUhTk7qQQERmlwIAEEpOLCxjwgm/XGBhB9GVd/OqwAs7ykoISIP0BiEWKgJYzMDCygNjpELYEiJ0EYeuA1YQEOQPZDkA2XzoSOwmJnVxQBDSTMQDI5k1JLU4GshOA7HiE3xBuRojlL2ZgsPjOwMA8ESGWNIWBYXs7A4PEHYSYynwGBv4mBoZtB5JLi8qg/mBkMmZgKEmtAPmFISS1GExD7AYDVpgY9QAAHMczFgMDQ5w="))
        let invalid = try XCTUnwrap(Data(base64Encoded: "AAAAv2lDQ1BSR0IAAHicY2BgPMAABExAnJtXUhTk7qQQERmlwIAEEpOLCxjwgm/XGBhB9GVd/OqwAs7ykoISIP0BiEWKgJYzMDCygNjpELYEiJ0EYeuA1YQEOQPZDkA2XzoSOwmJnVxQBDSTMQDI5k1JLU4GshOA7HiE3xBuRojlL2ZgsPjOwMA8ESGWNIWBYXs7A4PEHYSYynwGBv4mBoZtB5JLi8qg/mBkMmZgKEmtAPmFISS1GExD7AYDVpgYNQEAgvMzFeO2hdM="))
        let oversized = try XCTUnwrap(Data(base64Encoded: "AAAA8GlDQ1BSR0IAAHic7c+vTsNQGIbx9wwQE4BBVFYgN4VBEhBYslTADKylmQKatvzRGPSSeQT3ALb3QILiIlBg97UdOU0gu4Lnl5ycJ19OenokV8n0bF1dl/no+DA8PRuH6pgkRaaVvj/k6v19uPrcv/r3ZVba/mVrJ7fLJbde97TtoO647UFzJhodWR9Yb007HXc6yXL7pjux3rxMi8T6wvrcv83/s5/dvEj7P9LazM/iufT2JAWffrb7LG0/Sq9VcpvfLd/hentSmT7Ub1GUFs3e3t3Y+J0BAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPDHAonsMxbmtdGx"))
        for chunk in [profile + intent, intent + profile, profile + profile,
                      truncated, invalid, oversized] {
            var bad = original
            bad.insert(contentsOf: chunk, at: 33)
            XCTAssertThrowsError(try compile(source, data: bad))
        }
        var late = original
        late.insert(contentsOf: profile, at: late.count - 12)
        XCTAssertThrowsError(try compile(source, data: late))

        var stream = try PNGInflate(Array(profile[13..<(profile.count - 4)]))
        let bytes = try stream.decode(upTo: 16_384)
        XCTAssertTrue(RGBDisplayProfile.accepts(bytes))
        // Profile length, class, channels, signature, tag count, missing
        // signature, offset, length, shared range and curve size.
        for (i, value) in [(0, 1), (12, 0), (16, 0), (36, 0), (128, 255),
                           (136, 255), (140, 255), (151, 241), (144, 119), (331, 2)] {
            var bad = bytes
            bad[i] = UInt8(value)
            XCTAssertFalse(RGBDisplayProfile.accepts(bad), "offset \(i)")
        }
    }

    func testCatalogActionReservesPageAndCompressibleDictionary() throws {
        let action = #"\pdfcatalog{/PageMode/UseNone}openaction goto page1{/FitV null}"#
        let image = #"\pdfximage{tile.png}\typeout{IMAGE=\the\pdflastximage}"#
        let link = #"\noindent\pdfstartlink goto name{a}A\pdfendlink\typeout{LINK=\the\pdflastlink}\par"#
        let end = #"\noindent X\pdfdest name{a}xyz\relax"#
        for (level, first) in [(0, 3), (1, 4), (2, 4)] {
            let body = "\\pdfobjcompresslevel=\(level) " + action + image + link + end
            let doc = try compile(body)
            XCTAssertEqual(doc.messages, ["IMAGE=\(first)", "LINK=\(first + 1)"])
        }
        let reordered = try compile(image + action + link + image + end)
        XCTAssertEqual(reordered.messages, ["IMAGE=1", "LINK=5", "IMAGE=6"])
        let outline = try compile(action + #"\pdfoutline goto name{a}{A}"# + image + end)
        XCTAssertEqual(outline.messages, ["IMAGE=8"])
        XCTAssertThrowsError(try compile(action + #"\pdfminorversion=4 "# + image + end)) { error in
            XCTAssertTrue(String(describing: error).contains("PDF version changed"), "\(error)")
        }
    }

    func testBodyImageIncludesFontsUsedOnlyByShippedLayers() throws {
        for (level, id) in [(0, 7), (2, 8)] {
            let source = #"""
            \documentclass{probe}
            \pdfobjcompresslevel=\#(level)
            \AddToHook{shipout/background}{\put(2,-6){\bfseries G}}
            \begin{document}
            \noindent T1\newpage
            \pdfximage{tile.png}\typeout{ID=\the\pdflastximage}\noindent\pdfrefximage\pdflastximage
            \end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
                engineProfile: .pdfTeX).document
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("ID=") }, ["ID=\(id)"])
        }
    }

    func testCatalogPageReferenceIsCountedOnlyOnceAfterShipout() throws {
        let first = #"\noindent X\par\newpage "#
        let tail = #"\pdfximage{tile.png}\typeout{IMAGE=\the\pdflastximage}\noindent Y\par\end{document}"#
        for page in [1, 2] {
            let action = #"\pdfcatalog{/PageMode/UseNone}openaction goto page\#(page){/FitV null}"#
            for body in [action + first, first + action] {
                let source = #"\documentclass{probe}\pdfobjcompresslevel=2 \begin{document}"# + body + tail
                let cls = #"""
                \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
                \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
                \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
                \onecolumn\raggedbottom\pagestyle{empty}
                """#
                let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls],
                    byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
                    engineProfile: .pdfTeX).document
                XCTAssertEqual(doc.pages.count, 2)
                XCTAssertEqual(doc.messages, ["IMAGE=\(page + 7)"])
            }
        }
    }

    func testImageScanInsideNestedBoxesUsesPreviouslyShippedPages() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        // pdfTeX creates a second Pages parent when page seven ships.
        for (pages, first, next) in [(0, 1, 8), (1, 7, 11), (2, 10, 14), (7, 26, 30)] {
            let front = String(repeating: #"\noindent A\newpage "#, count: pages)
            let image = #"\pdfximage{tile.png}\typeout{ID=\the\pdflastximage}\pdfrefximage\pdflastximage"#
            let source = #"""
            \documentclass{probe}\pdfobjcompresslevel=2 \begin{document}
            \#(front)
            \setbox4=\vbox{\setbox2=\vbox{\noindent\#(image)\par}\box2}\box4
            \noindent B\newpage\noindent\#(image)\par\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls],
                byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
                engineProfile: .pdfTeX).document
            XCTAssertEqual(doc.messages, ["ID=\(first)", "ID=\(next)"])
            XCTAssertEqual(doc.pages.count, pages + 2)
            XCTAssertEqual(doc.pages.suffix(2).map { $0.images?.count }, [1, 1])
        }
    }

    func testBitmapFontObjectsFollowTheDesignAndThePhysicalSize() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        // Numbers from pdfLaTeX with bbm.sty. The 10pt and 10.95pt
        // uses both select bbm10, but at different PK resolutions.
        for (first, expected) in [
            (#"$\mathbbm{1}\mathbbm{A}$"#, 6),
            (#"$\mathbbm{1}^{\mathbbm{A}}$"#, 7),
            (#"$\mathbbm{1}_{\mathbbm{A}_{\mathbbm{B}}}$"#, 8),
            (#"$\mathbbm{1}$ {\fontsize{10.95}{13}\selectfont $\mathbbm{1}$}"#, 7),
            (#"{\fontsize{12}{15}\selectfont $\mathbbm{1}$}{\fontsize{14.4}{18}\selectfont $\mathbbm{A}$}"#, 7),
            (#"{\fontsize{17.28}{21}\selectfont $\mathbbm{1}$}{\fontsize{20.74}{25}\selectfont $\mathbbm{A}$}"#, 7),
            (#"{\fontsize{20.74}{25}\selectfont $\mathbbm{1}$}{\fontsize{24.88}{30}\selectfont $\mathbbm{A}$}"#, 7)
        ] {
            for level in [0, 2] {
                let src = #"""
                \documentclass{probe}
                \DeclareMathAlphabet{\mathbbm}{U}{bbm}{m}{n}
                \pdfobjcompresslevel=\#(level)
                \def\pic{\pdfximage{tile.png}\typeout{I=\number\pdflastximage}\noindent\pdfrefximage\pdflastximage\par}
                \begin{document}
                \noindent \#(first)\par\newpage
                \pic\noindent $\mathbbm{2}$\par\newpage
                \pic
                \end{document}
                """#
                let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "probe.cls": cls],
                    byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))],
                    fontProfile: .computerModern, engineProfile: .pdfTeX).document
                let n = expected + (level == 0 ? 0 : 1)
                let second = n + (first.hasPrefix("{") ? 5 : 4) // First 10pt use on page two adds a font.
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("I=") }, ["I=\(n)", "I=\(second)"], first)
                XCTAssertEqual(doc.pages.count, 3)
            }
        }
    }

    func testStockTS1DesignsReserveTheirOwnFontsBeforeImageScans() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        // Two scans with pdfLaTeX. The first image ships on a page
        // using cmr10 even if the first page used only a TS1 symbol.
        let cases = [
            (#"\textasteriskcentered{}"#, 6, 11),
            (#"A\textbullet{}\textdagger{}\textcopyright{}"#, 7, 11),
            (#"A\textbullet{}{\fontsize{12}{14}\selectfont\textbullet{}}"#, 8, 12),
            (#"A\textdagger{}{\bfseries\textbullet{}}{\itshape\textdagger{}}{\slshape\textbullet{}}"#, 10, 14),
            (#"A\setbox0=\hbox{B\textbullet{}}"#, 6, 10)
        ]
        for (body, first, second) in cases {
            for level in [0, 2] {
                let source = #"""
                \documentclass{probe}\pdfobjcompresslevel=\#(level)
                \begin{document}\noindent \#(body)\par\newpage
                \noindent B\pdfximage{tile.png}\typeout{I=\the\pdflastximage}\pdfrefximage\pdflastximage\par\newpage
                \noindent\pdfximage{tile.png}\typeout{I=\the\pdflastximage}X\end{document}
                """#
                let doc = try Baren.compileProject(entry: "main.tex", files: ["probe.cls": cls, "main.tex": source],
                    byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))],
                    fontProfile: .computerModern, engineProfile: .pdfTeX).document
                let stream = level == 0 ? 0 : 1
                XCTAssertEqual(doc.messages, ["I=\(first + stream)", "I=\(second + stream)"], body)
                XCTAssertEqual(doc.pages.count, 3)
                XCTAssertEqual(doc.pages[1].images?.count, 1)
            }
        }
    }

    func testShippedTS1CompanionAndBodyShareOnePhysicalPDFFont() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
        let image = #"\pdfximage{tile.png}\typeout{I=\number\pdflastximage}\noindent\pdfrefximage\pdflastximage\par"#
        for (family, series, shape) in [("ptm", "m", "n"), ("ptm", "b", "it"), ("pcr", "m", "n"), ("pcr", "b", "it")] {
            var files = ["probe.cls": cls]
            for encoding in ["t1", "ts1"] {
                let file = encoding + family + ".fd"
                let folder = family == "pcr" && encoding == "t1" ? "psnfss-courier" : "psnfss-symbols"
                files[file] = try String(contentsOf: root.appendingPathComponent(folder).appendingPathComponent(file),
                                         encoding: .utf8)
            }
            // Observed with pdfLaTeX, with and without object streams.
            for (level, expected) in [(0, ["I=6", "I=10"]), (2, ["I=7", "I=11"])] {
                for (first, next) in [(#"\textbullet"#, "A"), ("A", #"\textdagger"#)] {
                    files["main.tex"] = #"""
                    \documentclass{probe}\pdfobjcompresslevel=\#(level)
                    \begin{document}\usefont{T1}{\#(family)}{\#(series)}{\#(shape)}%
                    \noindent \#(first)\par\newpage\#(image)
                    \noindent \#(next)\par\newpage\#(image)
                    \end{document}
                    """#
                    let doc = try Baren.compileProject(entry: "main.tex", files: files,
                        byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))],
                        fontProfile: .computerModern, engineProfile: .pdfTeX).document
                    XCTAssertEqual(doc.messages, expected, family + series + shape)
                    XCTAssertEqual(doc.pages.suffix(2).map { $0.images?.count }, [1, 1])
                }
            }
        }
    }

    func testTextVirtualPacketsWithoutGlyphsDoNotAllocateFontObjects() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        let fd = #"\DeclareFontFamily{T1}{ptm}{}\DeclareFontShape{T1}{ptm}{m}{n}{<->ptmr8t}{}"#
        for (slot, expected) in [(23, 6), (32, 6), (65, 7)] {
            let source = #"""
            \documentclass{probe}\pdfobjcompresslevel=2 \begin{document}
            \noindent \usefont{T1}{ptm}{m}{n}\hbox{\char\#(slot)\relax}\newpage
            \pdfximage{tile.png}\typeout{ID=\the\pdflastximage}
            \noindent\pdfrefximage\pdflastximage\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": source, "probe.cls": cls, "t1ptm.fd": fd],
                byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
                engineProfile: .pdfTeX).document
            XCTAssertTrue(doc.messages.contains("ID=\(expected)"), "\(slot) \(doc.messages)")
        }
    }

    func testShippedDestinationsCopiesAndLineContinuationsAffectTheNextImage() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        let link = #"\pdfstartlink goto name{A}m\pdfendlink"#
        let dest = #"\pdfdest name{A}xyz\relax "#
        let outline = #"\pdfoutline goto name{A}{See}"#
        let wrapped = #"\pdfstartlink goto name{A}one two three four five six seven eight nine ten eleven.\pdfendlink"#
        let examples: [(String, Int, Int)] = [
            (dest + "Y", 8, 0), (link + dest, 9, 1),
            (link + link + link + dest, 11, 3),
            (#"\setbox4=\hbox{"# + link + "}Y", 8, 0),
            (#"\setbox4=\hbox{"# + link + #"}\copy4\copy4\box4"# + dest, 11, 3),
            (#"\setbox4=\hbox{"# + link + #"}\copy4\newpage\noindent\box4"# + dest, 13, 2),
            (wrapped + dest, 11, 3), (outline + link + dest, 12, 1),
            (outline + outline + link + dest, 15, 1),
            (String(repeating: link, count: 108) + dest, 117, 108)
        ]
        func check(_ body: String, _ first: Int, _ second: Int, _ links: Int,
                   preamble: String = "", definitions: String = "", end: String = "") throws {
            let source = #"""
            \documentclass{probe}\pdfobjcompresslevel=2 \textwidth=\#(body.hasPrefix(wrapped) ? 76 : 345)pt
            \#(preamble)
            \begin{document}\noindent \#(body)\par\newpage
            \noindent\pdfximage{tile.png}\typeout{ID=\the\pdflastximage}\pdfrefximage\pdflastximage\par
            \#(definitions)
            \newpage\noindent\pdfximage{tile.png}\typeout{ID=\the\pdflastximage}X\#(end)\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls],
                byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
                engineProfile: .pdfTeX).document
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("ID=") }, ["ID=\(first)", "ID=\(second)"])
            XCTAssertEqual(doc.pages.reduce(0) { $0 + ($1.pdfLinks?.count ?? 0) }, links)
        }
        for (body, first, links) in examples { try check(body, first, first + 4, links) }

        // pdfTeX starts the next object stream on the 101st dictionary.
        // A forward GoTo reserves the name, but writes it only at the target.
        try check(String(repeating: link, count: 96), 104, 108, 96, end: dest)
        try check(String(repeating: link, count: 96) + dest, 104, 109, 96)
        try check(String(repeating: link, count: 97) + dest, 105, 110, 97)
        try check(String(repeating: link, count: 98), 106, 111, 98, end: dest)
        try check(String(repeating: link, count: 98) + dest, 107, 111, 98)

        let reserve = String(repeating: #"\pdfobj reserveobjnum "#, count: 3)
            + #"\pdfpageresources{/ExtGState 1 0 R /Pattern 2 0 R /ColorSpace 3 0 R}"#
        let define = (1...3).map { #"\immediate\pdfobj useobjnum \#($0) {<<>>}"# }.joined()
        let body = dest + "X" + String(repeating: link, count: 95)
        try check(body, 106, 111, 95, preamble: reserve, definitions: define)
        try check(body, 107, 111, 95, preamble: reserve + define)
    }

    func testSyntheticAnchorsCannotBeCountedAsPDFObjectReservations() throws {
        let next = #"\newpage\noindent B\pdfximage{tile.png}"#
        func run(_ first: String) throws -> PageDocument {
            let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + first + next + #"\end{document}"#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
                engineProfile: .pdfTeX).document
        }
        XCTAssertEqual(try run("A").pages.count, 2)
        let labeled = try run(#"A\label{before}"#)
        XCTAssertEqual(labeled.pages.first?.anchors.map(\.id), ["before"])
        for first in [#"\hypertarget{before}{A}"#, #"A\label{first}\hypertarget{before}{B}"#,
                      #"A\label{first}\href{https://example.org}{B}"#] {
            XCTAssertThrowsError(try run(first)) { error in
                XCTAssertTrue(String(describing: error).contains("object numbering after shipout"), "\(error)")
            }
        }
    }

    func testImageNumbersDistinguishLabelWritesFromPhysicalDestinations() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \def\thepage{\arabic{page}}\onecolumn\raggedbottom\pagestyle{empty}
        """#
        func numbers(_ body: String, compression: Int = 2) throws -> [String] {
            let source = #"""
            \documentclass{probe}
            \pdfobjcompresslevel=\#(compression)
            \begin{document}\noindent \#(body)\par\newpage
            \noindent B\pdfximage{tile.png}\typeout{ID=\the\pdflastximage}\pdfrefximage\pdflastximage\par\newpage
            \noindent\pdfximage{tile.png}\typeout{ID=\the\pdflastximage}X\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls],
                byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
                engineProfile: .pdfTeX).document
            return doc.messages.filter { $0.hasPrefix("ID=") }
        }
        // pdfLaTeX reserves a destination only on the page that ships
        // it. Labels do not create PDF dictionaries or object streams.
        let label = #"\label{x}"#, destination = #"\pdfdest name{z}xyz\relax "#
        let many = (0..<112).map { #"\label{key\#($0)}"# }.joined()
        for body in ["A", label + "A", "A" + label, "A" + many,
                     #"A\setbox0=\hbox{B\label{x}}"#, #"A$1\label{x}+2$"#] {
            XCTAssertEqual(try numbers(body), ["ID=7", "ID=11"])
            XCTAssertEqual(try numbers(body, compression: 0), ["ID=6", "ID=10"])
        }
        for body in [destination + label, label + destination] {
            XCTAssertEqual(try numbers("A" + body), ["ID=8", "ID=12"])
            XCTAssertEqual(try numbers("A" + body, compression: 0), ["ID=7", "ID=11"])
        }
        let between = #"A\label{x}\newpage\noindent B\pdfximage{tile.png}"#
        XCTAssertThrowsError(try numbers(between + #"\pdfdest name{x}xyz\relax"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
        }
        XCTAssertThrowsError(try numbers(#"A\setbox0=\hbox{C\label{x}\pdfdest name{z}xyz\relax}\copy0\box0"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
        }
        let later = #"A\label{one}\newpage\noindent B"#
        XCTAssertEqual(try numbers(later + label), ["ID=10", "ID=14"])
        XCTAssertEqual(try numbers(later + destination), ["ID=11", "ID=15"])
        XCTAssertEqual(try numbers("A" + label + #"\setbox0=\hbox{"# + destination + "}"), ["ID=7", "ID=11"])
        XCTAssertThrowsError(try numbers("A" + label + #"\setbox0=\hbox{\pdfdest name{x}xyz\relax}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Ambiguous PDF destination"), "\($0)")
        }
    }

    func testBoundedPDFAnchorOriginsNeverGuess() {
        var origins = PDFAnchorOrigins()
        origins.note(.label, "one")
        origins.note(.label, "one")
        XCTAssertEqual(origins["one"], .label)
        XCTAssertEqual(origins["unknown"], .ambiguous)
        origins.note(.destination, "one")
        origins.note(.label, "one")
        XCTAssertEqual(origins["one"], .ambiguous)
        for n in 1..<8192 { origins.note(.destination, String(n)) }
        XCTAssertEqual(origins["1"], .destination)
        XCTAssertTrue(origins.complete)
        origins.note(.label, "past limit")
        XCTAssertFalse(origins.complete)
        XCTAssertEqual(origins["1"], .ambiguous)
        origins.note(.label, "one")
        XCTAssertEqual(origins["one"], .ambiguous)
        var bytes = PDFAnchorOrigins()
        for n in 0..<1024 {
            let suffix = String(n)
            bytes.note(.label, String(repeating: "x", count: 1024 - suffix.count) + suffix)
        }
        let last = String(repeating: "x", count: 1020) + "1023"
        XCTAssertEqual(bytes[last], .label)
        XCTAssertTrue(bytes.complete)
        bytes.note(.label, "z")
        XCTAssertFalse(bytes.complete)
        XCTAssertEqual(bytes[last], .ambiguous)
    }

    func testDiscardedAndCopiedLinksReserveObjectsWhenScanned() throws {
        let link = #"\pdfstartlink goto name{dest}\relax B\pdfendlink "#
        let image = #"\pdfximage{tile.png}\typeout{ID=\the\pdflastximage/\the\pdflastlink}\noindent\pdfdest name{dest}xyz\relax A"#
        let initial = #"\typeout{INIT=\the\pdflastlink}"#
        // Original pdflatex reserves one number per scanned link, even
        // for a discarded box. Copies don't reserve until physical output.
        let dropped = try compile(initial + #"\setbox0=\hbox{"# + link + "}" + image)
        XCTAssertEqual(dropped.messages, ["INIT=0", "ID=2/1"])
        let copied = try compile(initial + #"\setbox0=\hbox{"# + link + link + #"}\noindent\copy0\box0"# + image)
        XCTAssertEqual(copied.messages, ["INIT=0", "ID=3/2"])
        XCTAssertEqual(copied.pages.first?.pdfLinks?.count, 4)
        XCTAssertThrowsError(try compile(#"\noindent X\newpage\noindent A"# + link + #"\typeout{\the\pdflastlink}"# + image))
    }

    func testImmediateOutlineAffectsImageObjectNumberAndFreezesPDFVersion() throws {
        let entry = #"\pdfoutline goto name{a}{A}"#
        let text = #"\pdfximage{tile.png}\typeout{IMAGE=\the\pdflastximage}\noindent X\pdfdest name{a}xyz\relax"#
        XCTAssertEqual(try compile(entry + text).messages, ["IMAGE=6"])
        XCTAssertThrowsError(try compile(entry + #"\pdfminorversion=4 "# + entry + text))
    }

    func testFigureWithOnlyImageOrRulesRetainsUnexpandedLineGeometry() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        let figure = #"""
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        func render(expand: Int, protrude: Int, suffix: String = "") throws -> (pages: Data, baseline: Int64) {
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
            \lpcode\F65=40\rpcode\F65=60
            \pdfadjustspacing=\#(expand) \pdfprotrudechars=\#(protrude)
            \pdfximage{tile.png}
            \begin{figure}[ht]\centering
              \rule{28mm}{2mm}\par
              \parindent=0pt\indent\hbox{\pdfrefximage\pdflastximage}\par
              \setbox0=\hbox{\pdfrefximage\pdflastximage}\wd0=0pt
              \noindent\pdfsave\pdfsetmatrix{.5 0 0 .5}\box0\pdfrestore\kern96bp\#(suffix)\par
            \end{figure}
            \pdfadjustspacing=0 \pdfprotrudechars=0 \noindent A\par\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls + "\n" + figure],
                byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
                engineProfile: .pdfTeX).document
            XCTAssertEqual(doc.pages.count, 1)
            XCTAssertEqual(doc.pages.first?.images?.count, 2)
            XCTAssertEqual(doc.pages.first?.rules.filter { $0.widthSP == 5_221_103 }.count, 1)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let following = try XCTUnwrap(doc.pages.first?.runs.first { $0.text == "A" })
            return (try encoder.encode(doc.pages), following.ySP)
        }
        let plain = try render(expand: 0, protrude: 0)
        for (adjustment, points) in [
            ("", 0), (#" \vspace{-5pt}"#, -5), (#" \vspace*{5pt}"#, 5), (#"\vspace{2pt}"#, 2),
            (#" \vspace{3pt}\vspace{2pt}"#, 5), (#" \vspace{3pt} \vspace{2pt}"#, 5)
        ] {
            let expected = try render(expand: 0, protrude: 0, suffix: adjustment)
            XCTAssertEqual(expected.baseline - plain.baseline, Int64(points) * 65_536, adjustment)
            for (expansion, protrusion) in [(0, 2), (2, 0), (2, 2)] {
                XCTAssertEqual(try render(expand: expansion, protrude: protrusion, suffix: adjustment).pages,
                               expected.pages, adjustment)
            }
        }
        XCTAssertThrowsError(try render(expand: 2, protrude: 2, suffix: #" \vspace{2pt} A"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Font expansion"), "\(error)")
        }
        XCTAssertThrowsError(try render(expand: 2, protrude: 2, suffix: " A")) { error in
            XCTAssertTrue(String(describing: error).contains("Font expansion"), "\(error)")
        }
    }

    func testPackedImageStopsProtrusionButAZeroWidthTransformDoesNot() throws {
        for kind in ["empty", "image", "form"] {
            let picture = kind != "empty"
            let content = picture ? #"\copy0"# : ""
            let form = kind == "form" ? #"\pdfxform0\setbox0=\hbox{\pdfrefxform\pdflastxform}"# : ""
            let source = #"""
            \documentclass{baren}\pagestyle{empty}\begin{document}\parindent=0pt
            \hsize=100pt\font\F=cmr10 \F\lpcode\F65=125 \rpcode\F65=125 \pdfprotrudechars=2
            \pdfximage{tile.png}\setbox0=\hbox{\pdfrefximage\pdflastximage}\#(form)\wd0=0pt
            \def\T{\pdfsave\pdfsetmatrix{.5 0 0 .5}\#(content)\pdfrestore}
            \noindent\hbox{\T A} B\par
            {\leftskip=0pt plus1fil\parfillskip=0pt
             \noindent B \hbox{A\T}\par}
            \pdfprotrudechars=0 \noindent X\par\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
                engineProfile: .pdfTeX).document
            let page = try XCTUnwrap(doc.pages.first)
            let first = try XCTUnwrap(page.runs.first { $0.text == "A" })
            let origin = try XCTUnwrap(page.runs.last { $0.text == "X" })
            let last = try XCTUnwrap(page.runs.last { $0.text == "A" })
            XCTAssertEqual(first.xSP - origin.xSP, picture ? 0 : -81_920, kind)
            XCTAssertEqual(last.xSP + last.advanceSP - origin.xSP, 100 * 65_536 + (picture ? 0 : 81_920), kind)
            XCTAssertEqual(page.images?.count ?? 0, picture ? 2 : 0, kind)
        }
    }

    func testPendingBitmapUsesTheSideChosenAtPhysicalOutput() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\makeatletter\@twosidetrue\makeatother
        \oddsidemargin=20pt\evensidemargin=42pt
        \begin{document}\pdfximage{tile.png}\noindent\pdfrefximage1\par
        \setcounter{page}{4}\noindent A\end{document}
        """#
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls],
            byteFiles: ["tile.png": XCTUnwrap(Data(base64Encoded: black))], fontProfile: .computerModern,
            engineProfile: .pdfTeX).document
        let page = try XCTUnwrap(doc.pages.first)
        let image = try XCTUnwrap(page.images?.first)
        XCTAssertEqual(image.topLeft.xSP, 7_488_799)
        XCTAssertEqual(image.bottomLeft.xSP, 7_488_799)
        XCTAssertEqual(page.runs.last?.xSP, image.topLeft.xSP)
    }

    func testVectorAndRasterOccupyDistinctNumbersInPaintOrder() throws {
        let src = #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}
        \immediate\write18{repstopdf --outfile=shape-eps-converted-to.pdf shape.eps}
        \pdfximage{shape-eps-converted-to.pdf}\typeout{V=\the\pdflastximage}
        \pdfximage{tile.png}\typeout{R=\the\pdflastximage}
        \noindent\pdfrefximage1\pdfrefximage2\pdfrefximage1\end{document}
        """#
        let eps = "%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 10 20\n0 setgray 0 0 10 20 rectfill\n%%EOF"
        let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "shape.eps": eps],
            byteFiles: ["tile.png": try XCTUnwrap(Data(base64Encoded: black))], engineProfile: .pdfTeX).document
        XCTAssertTrue(doc.messages.contains("V=1"))
        XCTAssertTrue(doc.messages.contains("R=2"))
        XCTAssertEqual(doc.pages[0].paintOrder?.map(\.kind), ["path", "image", "path"])
        XCTAssertEqual(doc.pages[0].images?.first?.asset, "png2")
        XCTAssertNotNil(doc.rasterImages?["png2"])
    }

    func testScanlineWorkBudgetChargesDistinctInputBytesOnlyOnce() throws {
        // Each 1365 x 2048 RGB image has exactly 8 MiB of scanlines.
        // Distinct pHYs chunks do not change the compressed image data.
        let original = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAABVUAAAgACAIAAACpbERsAAAf40lEQVR42uzBAQEAAACAkP6v7ggK"
            + String(repeating: "A", count: 5458) + "CA24MDAgAAAAAh/183J"
            + String(repeating: "A", count: 5377) + "CcBQeAAAG+30agAAAAAElFTkSuQmCC"))
        let densities = [
            "AAAACXBIWXMAALiIAAC4iAEzCzw9",
            "AAAACXBIWXMAALiJAAC4iAH4V++Y",
            "AAAACXBIWXMAALiKAAC4iAF+w502",
            "AAAACXBIWXMAALiLAAC4iAG1n06T",
            "AAAACXBIWXMAALiMAAC4iAGomn4r",
            "AAAACXBIWXMAALiNAAC4iAFjxq2O",
            "AAAACXBIWXMAALiOAAC4iAHlUt8g",
            "AAAACXBIWXMAALiPAAC4iAEuDgyF",
        ]
        var images = ["extra.png": original]
        var source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent A"#
        for (index, density) in densities.enumerated() {
            let path = "file\(index).png"
            var data = original
            data.insert(contentsOf: try XCTUnwrap(Data(base64Encoded: density)), at: 33)
            images[path] = data
            source += #"\pdfximage{\#(path)}"#
        }
        func scan(_ path: String) throws -> PageDocument {
            let end = #"\pdfximage{\#(path)}\pdfrefximage\pdflastximage\end{document}"#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source + end],
                byteFiles: images, engineProfile: .pdfTeX).document
        }
        let repeated = try scan("file0.png")
        XCTAssertEqual(repeated.rasterImages?.count, 1)
        XCTAssertEqual(repeated.rasterImages?["png1"]?.png, images["file0.png"])
        XCTAssertThrowsError(try scan("extra.png")) {
            XCTAssertTrue(String(describing: $0).contains("oversized PNG dimensions"), "\($0)")
        }
    }

    func testDistinctPNGsCanExceedEightMiBOfScanlinesTogether() throws {
        // Each RGB8 scanline buffer is slightly over 4 MiB. Keep only
        // the original compressed bytes in the output, shared across uses.
        let first = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAABAAAAAVaCAIAAAD7HZzxAAAQBklEQVR42u3BAQ0AAADCoPdPbQ8HF"
            + String(repeating: "A", count: 5439) + "3wZBGgABHcbkTgAAAABJRU5ErkJggg=="))
        let second = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAgAAAAqsCAIAAAAmK9xfAAAP/ElEQVR42u3BMQEAAADCoPVPbQ0Po"
            + String(repeating: "A", count: 5424) + "IAHAxZsAAFus8MoAAAAAElFTkSuQmCC"))
        let source = #"""
        \documentclass{baren}\begin{document}
        \pdfimageresolution=1200
        \noindent\pdfximage{a.png}\pdfrefximage\pdflastximage
        \pdfximage{b.png}\pdfrefximage\pdflastximage
        \pdfximage{a.png}\pdfrefximage\pdflastximage
        \end{document}
        """#
        let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex":source],
            byteFiles: ["a.png":first, "b.png":second], engineProfile: .pdfTeX).document
        XCTAssertEqual(doc.rasterImages?.count, 2)
        XCTAssertEqual(doc.pages.flatMap { $0.images ?? [] }.map(\.asset), ["png1", "png2", "png1"])
        XCTAssertEqual(doc.rasterImages?["png1"]?.png, first)
        XCTAssertEqual(doc.rasterImages?["png2"]?.png, second)
    }

    func testResourceIdentityAndBoxMetricsAreSeparate() throws {
        let doc = try compile(#"""
        \typeout{BEFORE=\the\pdflastximage,\the\pdflastximagepages,\the\pdflastxform}
        {\pdfimageresolution=96\immediate\pdfximage{tile.png}}
        \pdfximage page 1 mediabox {tile.png}
        \typeout{AFTER=\the\pdflastximage,\the\pdflastximagepages,\the\pdflastobj,\the\pdfimageresolution}
        \setbox0=\hbox{\pdfrefximage1}\setbox1=\hbox{\pdfrefximage2}
        \typeout{SIZE=\number\wd0,\number\ht0,\number\dp0,\number\wd1,\number\ht1,\number\dp1}
        \noindent A\box0 B\box1 C
        """#)
        XCTAssertTrue(doc.messages.contains("BEFORE=0,0,0"))
        XCTAssertTrue(doc.messages.contains("AFTER=2,1,0,72"))
        XCTAssertTrue(doc.messages.contains("SIZE=9472573,3552215,0,12630098,4736287,0"))
        XCTAssertEqual(doc.rasterImages?.count, 1)
        let page = try XCTUnwrap(doc.pages.first)
        let images = try XCTUnwrap(page.images)
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(Set(images.map(\.asset)).count, 1)
        XCTAssertEqual(images.map { $0.topRight.xSP - $0.topLeft.xSP }, [9_472_573, 12_630_098])
        XCTAssertEqual(images.map { $0.bottomLeft.ySP - $0.topLeft.ySP }, [3_552_215, 4_736_287])
        XCTAssertTrue(images.allSatisfy { $0.clip == nil })
        XCTAssertTrue(page.rules.isEmpty)
        XCTAssertEqual(page.paintOrder?.map(\.kind), ["run", "image", "run", "image", "run"])
        let id = try XCTUnwrap(images.first?.asset)
        let asset = try XCTUnwrap(doc.rasterImages?[id])
        XCTAssertEqual(asset.pixelWidth, 192)
        XCTAssertEqual(asset.pixelHeight, 72)
        XCTAssertEqual(asset.png, Data(base64Encoded: black))
        let recovered = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(doc))
        XCTAssertEqual(recovered.rasterImages?[id]?.png, asset.png)
        XCTAssertEqual(recovered.pages.first?.images?.count, 2)
        XCTAssertThrowsError(try recovered.classicDVI()) {
            XCTAssertTrue(String(describing: $0).contains("PDF images"))
        }
    }

    private func vectorForm(_ body: String, stroke: Bool = false) throws -> PageDocument {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}
        \immediate\write18{repstopdf --outfile=tile-eps-converted-to.pdf tile.eps}
        \pdfximage{tile-eps-converted-to.pdf}
        """# + "\n" + body + "\n" + #"\end{document}"#
        let operation = stroke ? "1 setlinewidth -2 3 42 28 rectstroke" : "-2 3 42 28 rectfill"
        let eps = "%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: -2 3 40 31\n0 setgray \(operation)\n%%EOF"
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "tile.eps": eps],
                                        engineProfile: .pdfTeX).document
    }

    func testVectorFormClipsBeforeMovingTheSourceAndRestoresTheFrame() throws {
        let doc = try vectorForm(#"""
        \setbox0=\hbox{\kern-2pt\lower3pt\hbox{\pdfrefximage1}}
        \wd0=12pt\ht0=5pt\dp0=0pt\immediate\pdfxform0
        \ifvoid0\typeout{FORM=\the\pdflastxform}\fi
        \noindent\pdfrefxform2 Z\pdfrefximage1
        """#)
        XCTAssertTrue(doc.messages.contains("FORM=2"))
        let page = try XCTUnwrap(doc.pages.first)
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(page.paintOrder?.map(\.kind), ["path", "run", "path"])
        XCTAssertEqual(paths.map { $0.clips.count }, [2, 1])
        let z = try XCTUnwrap(page.runs.first)
        let unit: Int64 = 65_536, x = z.xSP - 12 * unit, y = z.ySP
        let outer = paths[0].clips[0].segments
        XCTAssertEqual(outer[0].pointsSP, [x, y])
        XCTAssertEqual(outer[2].pointsSP, [z.xSP, y - 5 * unit])
        let corner = [x - 2 * unit, y + 3 * unit]
        XCTAssertEqual(paths[0].clips[1].segments.first?.pointsSP, corner)
        XCTAssertEqual(paths[0].segments.first?.pointsSP, corner)
        XCTAssertEqual(paths[1].segments.first?.pointsSP, [z.xSP + z.advanceSP, y])
        XCTAssertNil(doc.rasterImages)
    }

    func testVectorFormRotatesTheCropAndTheRaisedImageTogether() throws {
        let doc = try vectorForm(#"""
        \setbox0=\hbox{\kern-2pt\raise1pt\hbox{\pdfrefximage1}}
        \wd0=12pt\ht0=5pt\dp0=0pt\pdfxform0
        \setbox0=\hbox to0pt{\pdfrefxform2\hss}
        \noindent\pdfsave\pdfsetmatrix{0 1 -1 0}\copy0\pdfrestore\box0 Z
        """#)
        let z = try XCTUnwrap(doc.pages.first?.runs.first)
        let paths = try XCTUnwrap(doc.pages.first?.paths)
        XCTAssertEqual(paths.map { $0.clips.count }, [2, 2])
        let unit: Int64 = 65_536, x = z.xSP, y = z.ySP
        XCTAssertEqual(paths[0].clips[0].segments[2].pointsSP, [x - 5 * unit, y - 12 * unit])
        XCTAssertEqual(paths[0].clips[1].segments[0].pointsSP, [x - unit, y + 2 * unit])
        XCTAssertEqual(paths[0].segments.first?.pointsSP, [x - unit, y + 2 * unit])
        XCTAssertEqual(paths[1].segments.first?.pointsSP, [x - 2 * unit, y - unit])
    }

    func testVectorImageMatrixAppliesOnlyToTheImageAndBothCrops() throws {
        let body = #"""
        \setbox0=\hbox{\kern-2pt\lower3pt\hbox{\pdfrefximage1}}
        \wd0=12pt\ht0=5pt\dp0=0pt\pdfxform0
        \setbox0=\hbox to0pt{\pdfrefxform2\hss}
        \noindent\pdfsave\pdfsetmatrix{2 0 0 3}\copy0\pdfrestore\box0 Z
        """#
        let doc = try vectorForm(body)
        let z = try XCTUnwrap(doc.pages.first?.runs.first)
        let paths = try XCTUnwrap(doc.pages.first?.paths)
        XCTAssertEqual(paths.map { $0.clips.count }, [2, 2])
        let unit: Int64 = 65_536, x = z.xSP, y = z.ySP
        XCTAssertEqual(paths[0].clips[0].segments[2].pointsSP, [x + 24 * unit, y - 15 * unit])
        XCTAssertEqual(paths[0].clips[1].segments[0].pointsSP, [x - 4 * unit, y + 9 * unit])
        XCTAssertEqual(paths[0].segments.first?.pointsSP, [x - 4 * unit, y + 9 * unit])
        XCTAssertEqual(paths[1].segments.first?.pointsSP, [x - 2 * unit, y + 3 * unit])
        XCTAssertEqual(doc.pages[0].paintOrder?.map(\.kind), ["path", "path", "run"])
        XCTAssertNil(doc.pages[0].images)

        let alias = #"\let\stretchtile\pdfsetmatrix"#
            + body.replacingOccurrences(of: #"\pdfsetmatrix"#, with: #"\stretchtile"#)
        let copied = try XCTUnwrap(vectorForm(alias).pages.first?.paths)
        XCTAssertEqual(copied.map { $0.segments.map(\.pointsSP) }, paths.map { $0.segments.map(\.pointsSP) })
    }

    func testVectorStrokeAndFillUseSeparateImageMatrixConstraints() throws {
        let job = #"""
        \setbox0=\hbox to0pt{\pdfrefximage1\hss}
        \noindent\pdfsave\pdfsetmatrix{1.2 1.6 -1.6 1.2}\copy0\pdfrestore\box0
        """#
        let doc = try vectorForm(job, stroke: true)
        let paths = try XCTUnwrap(doc.pages.first?.paths)
        XCTAssertEqual(paths.map(\.style), [.stroke, .stroke])
        XCTAssertEqual(paths[0].widthSP, paths[1].widthSP * 2)
        let p = paths[1].segments[0].pointsSP, right = paths[1].segments[1].pointsSP
        let width = Double(right[0] - p[0])
        XCTAssertEqual(paths[0].segments[1].pointsSP,
                       [p[0] + Int64((width * 1.2).rounded()), p[1] - Int64((width * 1.6).rounded())])
        let stretched = job.replacingOccurrences(of: "1.2 1.6 -1.6 1.2", with: "2 0 0 3")
        XCTAssertThrowsError(try vectorForm(stretched, stroke: true)) { error in
            XCTAssertTrue(String(describing: error).contains("Non-uniform scaling"), "\(error)")
        }
        XCTAssertThrowsError(try vectorForm(job.replacingOccurrences(of: "1.2 1.6 -1.6 1.2",
                                                                     with: "0.00000001 0 0 2"))) { error in
            XCTAssertTrue(String(describing: error).contains("Collapsed"), "\(error)")
        }
    }

    func testReflectedVectorStrokeRespectsOuterScaleAndPageOrder() throws {
        let doc = try vectorForm(#"""
        \noindent\pdfliteral{q 0 g 0 0 10 10 re f Q}A\newpage
        \setbox0=\hbox to0pt{\pdfrefximage1\hss}
        \noindent\pdfsave\pdfsetmatrix{2 0 0 2}%
        \pdfsave\pdfsetmatrix{-1 0 0 1}\copy0\pdfrestore\pdfrestore\box0
        """#, stroke: true)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.pages[0].paths?.count, 1)
        let paths = try XCTUnwrap(doc.pages.last?.paths)
        XCTAssertEqual(paths[0].widthSP, paths[1].widthSP * 2)
        let base = paths[1].segments[0].pointsSP[0], end = paths[1].segments[1].pointsSP[0]
        XCTAssertEqual(paths[0].segments[1].pointsSP[0], base - 2 * (end - base))
    }

    func testAnImageDoesNotAuthorizeArbitraryDrawingInAnImageMatrix() throws {
        XCTAssertThrowsError(try vectorForm(#"""
        \setbox0=\hbox to0pt{\pdfrefximage1\hss}
        \noindent\pdfsave\pdfsetmatrix{2 0 0 3}\box0
        \pdfliteral{q 0 g 0 0 10 10 re f Q}\pdfrestore
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Only images"), "\(error)")
        }
    }

    func testVectorFormRejectsNestedOrMixedMaterial() throws {
        for box in [#"\pdfrefximage1\pdfrefximage1"#, #"\pdfrefximage1 X"#,
                    #"\pdfrefximage1\special{other}"#] {
            XCTAssertThrowsError(try vectorForm(#"\setbox0=\hbox{"# + box + #"}\pdfxform0 X"#))
        }
        XCTAssertThrowsError(try vectorForm(#"""
        \setbox0=\hbox{\pdfrefximage1}\pdfxform0
        \setbox2=\hbox{\pdfrefxform2}\pdfxform2 X
        """#))
    }

    func testFormConsumesItsBoxAndClipsInTheLocalFrame() throws {
        let doc = try compile(#"""
        \pdfximage{tile.png}
        \setbox0=\hbox{\kern-2pt\raise1pt\hbox{\pdfrefximage1}}
        \wd0=12pt\ht0=5pt\dp0=0pt\immediate\pdfxform0
        \ifvoid0\typeout{FORM=\the\pdflastxform}\fi
        \setbox2=\hbox{\pdfrefxform2}
        \typeout{BOX=\number\wd2,\number\ht2,\number\dp2}
        \noindent\box2\newpage\noindent\pdfrefximage1
        """#)
        XCTAssertTrue(doc.messages.contains("FORM=2"))
        XCTAssertTrue(doc.messages.contains("BOX=786432,327680,0"))
        XCTAssertEqual(doc.pages.count, 2)
        let img = try XCTUnwrap(doc.pages.first?.images?.first)
        let clip = try XCTUnwrap(img.clip)
        XCTAssertEqual(clip.xSP, 2 * 65_536)
        XCTAssertEqual(clip.ySP, 4_736_287 - 4 * 65_536)
        XCTAssertEqual(clip.widthSP, 12 * 65_536)
        XCTAssertEqual(clip.heightSP, 5 * 65_536)
        XCTAssertEqual(clip.sourceWidthSP, 12_630_098)
        XCTAssertEqual(clip.sourceHeightSP, 4_736_287)
        XCTAssertNil(doc.pages.last?.images?.first?.clip)
        XCTAssertEqual(doc.pages.last?.images?.first?.asset, img.asset)
    }

    func testRotationOfImageDoesNotChangeTextOrFollowingPlacement() throws {
        let doc = try compile(#"""
        \pdfximage{tile.png}
        \setbox0=\hbox to0pt{\pdfrefximage1\hss}
        \noindent\pdfsave\pdfsetmatrix{.8 .6 -.6 .8}\copy0\pdfrestore\copy0 V
        """#)
        let images = try XCTUnwrap(doc.pages.first?.images)
        XCTAssertEqual(images.count, 2)
        let rot = try XCTUnwrap(images.first), plain = try XCTUnwrap(images.last)
        XCTAssertEqual(rot.bottomLeft.xSP, plain.bottomLeft.xSP)
        XCTAssertEqual(rot.bottomLeft.ySP, plain.bottomLeft.ySP)
        XCTAssertEqual(rot.topLeft.xSP, plain.bottomLeft.xSP - 2_841_772)
        XCTAssertEqual(rot.topLeft.ySP, plain.bottomLeft.ySP - 3_789_030)
        XCTAssertEqual(plain.topRight.xSP - plain.topLeft.xSP, 12_630_098)
        XCTAssertEqual(doc.pages.first?.runs.map(\.text), ["V"])
    }

    func testReflectionsKeepTheImageOriginAndReverseOnlyTheChosenAxis() throws {
        let doc = try compile(#"""
        \pdfximage{tile.png}\setbox0=\hbox to0pt{\pdfrefximage1\hss}
        \noindent\copy0\pdfsave\pdfsetmatrix{-1 0 0 1}\copy0\pdfrestore
        \pdfsave\pdfsetmatrix{1 0 0 -1}\copy0\pdfrestore
        """#)
        let images = try XCTUnwrap(doc.pages.first?.images)
        guard images.count == 3 else { return XCTFail("Missing reflected image") }
        for image in images.dropFirst() {
            XCTAssertEqual(image.bottomLeft.xSP, images[0].bottomLeft.xSP)
            XCTAssertEqual(image.bottomLeft.ySP, images[0].bottomLeft.ySP)
        }
        XCTAssertEqual(images[1].topRight.xSP - images[1].topLeft.xSP, -12_630_098)
        XCTAssertEqual(images[1].bottomLeft.ySP - images[1].topLeft.ySP, 4_736_287)
        XCTAssertEqual(images[2].topRight.xSP - images[2].topLeft.xSP, 12_630_098)
        XCTAssertEqual(images[2].bottomLeft.ySP - images[2].topLeft.ySP, -4_736_287)
    }

    func testReaderMapsAbsoluteCornersOnlyOnce() throws {
        let body = #"\pdfximage{tile.png}\noindent\pdfrefximage1"#
        func leaf(_ percent: Int) throws -> PageImage {
            let layout = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                          marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125),
                                          textScalePercent: percent)
            let doc = try compile(body, layout: layout)
            return try XCTUnwrap(doc.pages.first?.images?.first)
        }
        for percent in [80, 137, 200] {
            let p = try leaf(percent)
            XCTAssertEqual(Double(p.topRight.xSP - p.topLeft.xSP), 12_630_098 * Double(percent) / 100, accuracy: 1)
            XCTAssertEqual(Double(p.bottomLeft.ySP - p.topLeft.ySP), 4_736_287 * Double(percent) / 100, accuracy: 1)
        }
    }

    func testRepeatedRegistrationChargesThePixelBudgetOnceAndUsesCurrentDensity() throws {
        let copies = ProjectInputs.jobLimit / 41_544 + 1
        XCTAssertLessThanOrEqual(copies, 4096)
        let repeated = String(repeating: #"\pdfximage{tile.png}"#, count: copies - 1)
        let doc = try compile(repeated + #"""
        \pdfimageresolution=96\pdfximage{tile.png}
        \typeout{COUNT=\the\pdflastximage}
        \noindent\pdfrefximage1\par\noindent\pdfrefximage\pdflastximage
        """#)
        XCTAssertTrue(doc.messages.contains("COUNT=\(copies)"))
        XCTAssertEqual(doc.rasterImages?.count, 1)
        let images = try XCTUnwrap(doc.pages.first?.images)
        XCTAssertEqual(images.map { $0.topRight.xSP - $0.topLeft.xSP }, [12_630_098, 9_472_573])
    }

    func testRepeatedRegistrationPreservesEmbeddedAxisDensities() throws {
        var bytes = try XCTUnwrap(Data(base64Encoded: black))
        let density = try XCTUnwrap(Data(base64Encoded: "AAAACXBIWXMAAA7EAAAdhwFQHw/0"))
        bytes.insert(contentsOf: density, at: 33)
        let doc = try compile(#"""
        \pdfimageresolution=93\pdfximage{tile.png}
        \pdfimageresolution=110\pdfximage{tile.png}
        \noindent\pdfrefximage1\par\noindent\pdfrefximage2
        """#, data: bytes)
        XCTAssertEqual(doc.rasterImages?.count, 1)
        let images = try XCTUnwrap(doc.pages.first?.images)
        XCTAssertEqual(images.map { $0.topRight.xSP - $0.topLeft.xSP }, [9_472_573, 9_472_573])
        XCTAssertEqual(images.map { $0.bottomLeft.ySP - $0.topLeft.ySP }, [1_776_108, 1_776_108])
    }

    func testAlphaMasksArePerImageEvenWhenPixelsAreIdentical() throws {
        // The opaque fixture also has color type 6. pdfTeX reserves the
        // group even when all of the alpha samples are 255.
        for png in ["iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAAFklEQVR4nGMQWXDpv9uCSw0VCy4xAAAsaAao8fEgZQAAAABJRU5ErkJggg==",
                    "iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAAEklEQVR4nGMQWXDpvxsQVwAxAC/iCCb+8CcIAAAAAElFTkSuQmCC"] {
            let data = try XCTUnwrap(Data(base64Encoded: png))
            for (minor, compression, second) in [(4, 2, 4), (7, 0, 4), (7, 1, 4), (7, 2, 5), (7, 3, 5)] {
                let doc = try compile("\\pdfminorversion=\(minor) \\pdfobjcompresslevel=\(compression)\n" + #"""
                \immediate\pdfximage{tile.png}\typeout{I=\the\pdflastximage}
                \immediate\pdfximage{tile.png}\typeout{J=\the\pdflastximage}
                \noindent\pdfrefximage1\pdfrefximage\pdflastximage
                \pdfximage{tile.png}\typeout{K=\the\pdflastximage}
                """#, data: data)
                XCTAssertTrue(doc.messages.contains("I=1"))
                XCTAssertTrue(doc.messages.contains("J=\(second)"))
                XCTAssertTrue(doc.messages.contains("K=\(second + 2)"))
                XCTAssertEqual(doc.rasterImages?.count, 1)
                XCTAssertEqual(doc.rasterImages?["png1"]?.png, data)
                XCTAssertEqual(doc.pages.first?.images?.map(\.asset), ["png1", "png1"])
            }
        }
    }

    func testAlphaNumberingWithDeferredImagesAndRepeatedForms() throws {
        let data = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAAFklEQVR4nGMQWXDpv9uCSw0VCy4xAAAsaAao8fEgZQAAAABJRU5ErkJggg=="))
        let doc = try compile(#"""
        \pdfximage{tile.png}\setbox0=\hbox{\pdfrefximage1}
        \immediate\pdfxform0\typeout{FORM=\the\pdflastxform}
        \pdfximage{tile.png}\typeout{NEXT=\the\pdflastximage}
        \noindent\pdfrefxform3\pdfrefxform3\pdfrefximage1
        """#, data: data)
        XCTAssertTrue(doc.messages.contains("FORM=3"))
        XCTAssertTrue(doc.messages.contains("NEXT=7"))
        XCTAssertEqual(doc.pages.first?.images?.count, 3)
        let deferred = try compile(#"""
        \pdfximage{tile.png}\pdfximage{tile.png}\typeout{N=\the\pdflastximage}
        \noindent\pdfrefximage1\pdfrefximage1
        """#, data: data)
        XCTAssertTrue(deferred.messages.contains("N=3"))
        XCTAssertThrowsError(try compile(#"\pdfminorversion=3 \pdfximage{tile.png}A"#, data: data)) {
            XCTAssertTrue(String(describing: $0).contains("RGBA PNG requires PDF 1.4"))
        }
        XCTAssertThrowsError(try compile(#"\pdfximage{tile.png}\noindent\pdfrefximage2"#, data: data))
    }

    func testImmediatePngAndFormUseSeparateObjectNumbers() throws {
        for (param, number) in [("", 5), (#"\pdfobjcompresslevel=1 "#, 5), (#"\pdfobjcompresslevel=0 "#, 4)] {
            let doc = try compile(param + #"""
            \immediate\pdfximage{tile.png}
            \setbox0=\hbox{\pdfrefximage1}\immediate\pdfxform0
            \pdfximage{tile.png}
            \typeout{FORM=\the\pdflastxform,IMAGE=\the\pdflastximage}
            \noindent\pdfrefxform2\pdfrefximage\pdflastximage
            """#)
            XCTAssertTrue(doc.messages.contains("FORM=2,IMAGE=\(number)"))
            XCTAssertEqual(doc.pages.first?.images?.count, 2)
            XCTAssertEqual(doc.rasterImages?.count, 1)
        }
    }

    func testImmediateCannotBypassPackedBoxRestrictions() {
        for command in ["", #"\immediate"#] {
            for operation in [#"\pdfximage{tile.png}"#, #"\pdfxform0"#] {
                let src = #"\pdfximage{tile.png}\setbox0=\hbox{\pdfrefximage1}\setbox5=\vbox{"#
                    + command + operation + "}A"
                XCTAssertThrowsError(try compile(src)) { error in
                    XCTAssertTrue(String(describing: error).contains("Unsupported material in a packed vbox"))
                }
            }
        }
    }

    func testNoPlacementDoesNotPublishInputBytes() throws {
        let doc = try compile(#"\pdfximage{tile.png}\setbox0=\hbox{\pdfrefximage1}\noindent A"#)
        XCTAssertNil(doc.rasterImages)
        XCTAssertNil(doc.pages.first?.images)
        let json = String(decoding: try JSONEncoder().encode(doc), as: UTF8.self)
        XCTAssertFalse(json.contains(black))
    }

    func testUnsupportedImagesAndMixedMatricesDoNotDisappear() throws {
        for body in [
            #"\pdfximage{missing.png}V"#,
            #"\pdfoutput=0\pdfximage{tile.png}\noindent\pdfrefximage1"#,
            #"\pdfximage{tile.png}\noindent\href{https://example.com}{\pdfrefximage1}"#,
            #"\pdfximage{tile.png}\noindent\pdfsave\pdfsetmatrix{0 0 0 1}\pdfrefximage1\pdfrestore"#,
            #"\pdfximage attr{/Interpolate true}{tile.png}V"#,
            #"\noindent\pdfrefximage42"#,
            #"\pdfximage{tile.png}\noindent\pdfrefxform1"#,
            #"\pdfximage{tile.png}\setbox0=\hbox{A\pdfrefximage1}\pdfxform0 V"#,
            #"\pdfximage{tile.png}\noindent\pdfsave\pdfsetmatrix{1 0 0 2}V\pdfrestore"#,
            #"\pdfximage{tile.png}\noindent\pdfsave\pdfsetmatrix{.8 .6 -.6 .8}\pdfrestore V"#,
            #"\pdfximage{tile.png}\noindent\pdfsave\pdfsetmatrix{1 .1 0 1}\pdfrefximage1\pdfrestore"#,
            #"\pdfximage{tile.png}\noindent A\newpage\pdfximage{tile.png}B"#
        ] {
            XCTAssertThrowsError(try compile(body), body)
        }
        let call = #"\pdfximage{tile.png}\noindent\pdfrefximage1"#
        XCTAssertThrowsError(try compile(call, data: Data([137, 80, 78, 71])))
        XCTAssertThrowsError(try compile(call, engine: .dvi))
    }
}
