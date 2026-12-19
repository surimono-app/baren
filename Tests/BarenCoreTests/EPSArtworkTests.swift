import XCTest
@testable import BarenCore

final class EPSArtworkTests: XCTestCase {
    private let special = #"\special{PSfile="band.eps" llx=-6 lly=-3 urx=42 ury=21 rwi=480 }"#
    private let body = """
    %!PS-Adobe-3.0 EPSF-3.0
    %%BoundingBox: -6 -3 42 21
    %%Title: Narrow band
    %%EndComments
    .21 0.375 .75 setrgbcolor
    -4 0 44 18 rectfill
    0 setgray 1.25 setlinewidth
    -4 0 44 18 rectstroke
    showpage
    %%EOF
    """

    func testVirtualPDFKeepsBoundsDrawingAndCrossReferences() throws {
        let point = SourcePoint(file: "band.eps", line: 1, column: 1)
        let art = try EPSArtwork(body, at: point)
        let image = try ConvertedEPS(art, at: point)
        XCTAssertEqual(image.widthSP, 3_157_524)
        XCTAssertEqual(image.heightSP, 1_578_762)
        XCTAssertEqual(image.commands, try art.placed([-6,-3,42,21], width: 48, height: 24, clip: true, at: point))
        let bytes = image.pdf
        XCTAssertTrue(bytes.hasPrefix("%PDF-1.4\n"))
        XCTAssertTrue(bytes.contains("/MediaBox [0 0 48 24]"))
        XCTAssertFalse(bytes.contains("Narrow band"))
        let stream = try XCTUnwrap(bytes.range(of: "\nstream\n"))
        let end = try XCTUnwrap(bytes.range(of: "\nendstream"))
        let content = String(bytes[stream.upperBound..<end.lowerBound])
        XCTAssertTrue(bytes.contains("/Length \(content.utf8.count) >>"))
        XCTAssertTrue(content.hasPrefix("/Stroke gs\n"))
        XCTAssertEqual(try PDFDrawing.parse(String(content.dropFirst("/Stroke gs\n".count)), at: point), image.commands)
        XCTAssertEqual(image.importedObjectCount, 2)
        XCTAssertTrue(bytes.contains("/ExtGState << /Stroke 6 0 R >>"))
        XCTAssertTrue(bytes.contains("6 0 obj\n<< /Type /ExtGState /SA false >>"))
        XCTAssertTrue(bytes.contains("5 0 obj\n<< /Producer (Baren) >>"))
        XCTAssertTrue(bytes.contains("/Size 7 /Root 1 0 R /Info 5 0 R"))
        try verifyOffsets(bytes, objects: 6)
    }

    private func verifyOffsets(_ bytes: String, objects: Int) throws {
        let rows = bytes.split(separator: "\n")
        let start = try XCTUnwrap(rows.firstIndex(of: "xref"))
        let endPointer = try XCTUnwrap(rows.firstIndex(of: "startxref"))
        let offset = try XCTUnwrap(Int(rows[endPointer + 1]))
        XCTAssertTrue(bytes.dropFirst(offset).hasPrefix("xref\n0 \(objects + 1)\n"))
        XCTAssertEqual(endPointer - start, objects + 5)
        for i in 1...objects {
            let pos = try XCTUnwrap(Int(rows[start + 2 + i].prefix(10)))
            XCTAssertTrue(bytes.dropFirst(pos).hasPrefix("\(i) 0 obj\n"))
        }
    }

    func testFillOnlyPDFKeepsItsProducerWithoutAStrokeResource() throws {
        let point = SourcePoint(file: "band.eps", line: 1, column: 1)
        let plain = body.replacingOccurrences(of: "rectstroke", with: "rectfill")
        let image = try ConvertedEPS(EPSArtwork(plain, at: point), at: point)
        XCTAssertEqual(image.importedObjectCount, 1)
        XCTAssertFalse(image.pdf.contains("/ExtGState"))
        XCTAssertFalse(image.pdf.contains("/Stroke gs"))
        try verifyOffsets(image.pdf, objects: 5)
        XCTAssertTrue(image.pdf.contains("/Size 6 /Root 1 0 R /Info 5 0 R"))
        let stream = try XCTUnwrap(image.pdf.range(of: "\nstream\n"))
        let end = try XCTUnwrap(image.pdf.range(of: "\nendstream"))
        let content = String(image.pdf[stream.upperBound..<end.lowerBound])
        XCTAssertTrue(image.pdf.contains("/Length \(content.utf8.count) >>"))
        XCTAssertEqual(try PDFDrawing.parse(content, at: point), image.commands)
    }

    func testConvertedSizeUsesPDFTeXRoundingAndRejectsUnsupportedBoxes() throws {
        let point = SourcePoint(file: "band.eps", line: 1, column: 1)
        func image(_ box: String) throws -> ConvertedEPS {
            try ConvertedEPS(EPSArtwork(body.replacingOccurrences(of: "-6 -3 42 21", with: box), at: point), at: point)
        }
        let full = try image("0 0 120 60")
        XCTAssertEqual(full.widthSP, 7_893_811)
        XCTAssertEqual(full.heightSP, 3_946_906)
        XCTAssertEqual(try image("12 7 13 9").widthSP, 65_782)
        XCTAssertThrowsError(try image("0 0 1.5 2"))
        XCTAssertThrowsError(try image("0 0 16384 2"))
        XCTAssertThrowsError(try image("-65536 0 65536 2"))
        XCTAssertThrowsError(try image("0 0 999999999999999999999999 2"))
    }

    private func compile(_ fragment: String, _ eps: String? = nil, profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# +
                fragment + #"\end{document}"#, "band.eps": eps ?? body
        ], fontProfile: .computerModern, engineProfile: profile, readerLayout: reader)
    }

    private let conversion = #"\immediate\write18{repstopdf --outfile=band-eps-converted-to.pdf band.eps}"#
    private let inclusion = #"\pdfximage cropbox {band-eps-converted-to.pdf}\pdfrefximage\pdflastximage"#

    func testImmediateObjectsReleaseFileAfterLastReference() throws {
        let image = #"\pdfximage{band-eps-converted-to.pdf}\typeout{NUMBER=\the\pdflastximage}"#
        let emitted = #"\immediate"# + image
        for (param, second) in [("", 5), (#"\pdfobjcompresslevel=0 "#, 4), (#"\pdfminorversion=4 "#, 4),
                                (#"\pdfobjcompresslevel=1 "#, 4), (#"\pdfobjcompresslevel=3 "#, 5)] {
            let doc = try compile(param + conversion + emitted + emitted + image +
                #"\pdfrefximage\pdflastximage"#, profile: .pdfTeX)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NUMBER=") },
                           ["NUMBER=1", "NUMBER=\(second)", "NUMBER=\(second + 3)"])
            XCTAssertEqual(doc.pages.first?.paths?.count, 2)
        }
        let fill = body.replacingOccurrences(of: "rectstroke", with: "rectfill")
        let plain = try compile(conversion + emitted + image + "A", fill, profile: .pdfTeX)
        XCTAssertTrue(plain.messages.contains("NUMBER=4"))
        let deferred = try compile(conversion + image + image + "A", profile: .pdfTeX)
        XCTAssertTrue(deferred.messages.contains("NUMBER=2"))
    }

    func testImmediateFormWritesResourceAndImageButNotTheBoxTwice() throws {
        let form = #"\setbox0=\hbox{\pdfrefximage1}\immediate\pdfxform0"#
        let doc = try compile(conversion + #"\pdfximage{band-eps-converted-to.pdf}"#
            + form + form + #"\pdfximage{band-eps-converted-to.pdf}\typeout{NEXT=\the\pdflastximage}\pdfrefxform2"#,
            profile: .pdfTeX)
        XCTAssertTrue(doc.messages.contains("NEXT=9"))
        let local = try compile(#"\pdfobjcompresslevel=1 "# + conversion + #"\pdfximage{band-eps-converted-to.pdf}"#
            + form + #"\pdfximage{band-eps-converted-to.pdf}\typeout{NEXT=\the\pdflastximage}A"#, profile: .pdfTeX)
        XCTAssertTrue(local.messages.contains("NEXT=7"))
        XCTAssertEqual(doc.pages.first?.paths?.count, 2)
        let uncompressed = try compile(#"\pdfobjcompresslevel=0 "# + conversion +
            #"\pdfximage{band-eps-converted-to.pdf}"# + form + form +
            #"\pdfximage{band-eps-converted-to.pdf}\typeout{NEXT=\the\pdflastximage}A"#, profile: .pdfTeX)
        XCTAssertTrue(uncompressed.messages.contains("NEXT=8"))
        XCTAssertThrowsError(try compile(conversion + #"\immediate\pdfximage{band-eps-converted-to.pdf}\pdfrefximage2"#,
                                         profile: .pdfTeX)) { error in
            XCTAssertTrue(String(describing: error).contains("Unknown PDF image or form reference"))
        }
    }

    func testLateImageCountsShippedPagesAndReopenedImports() throws {
        let image = #"\pdfximage{band-eps-converted-to.pdf}\typeout{NUMBER=\the\pdflastximage}"#
        let paint = #"\pdfrefximage\pdflastximage"#
        let next = #"\newpage\noindent B"# + image + paint
        let doc = try compile(conversion + "A" + image + paint + next + next, profile: .pdfTeX)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NUMBER=") }, ["NUMBER=1", "NUMBER=10", "NUMBER=16"])
        XCTAssertEqual(doc.pages.map { $0.paths?.count }, [2, 2, 2])
        let unpainted = try compile(conversion + image + #"\setbox0=\hbox{\pdfrefximage1}A"# + next,
                                    profile: .pdfTeX)
        XCTAssertTrue(unpainted.messages.contains("NUMBER=8"))
        XCTAssertNil(unpainted.pages.first?.paths)
        XCTAssertEqual(unpainted.pages.last?.paths?.count, 2)
    }

    func testLateImageIncludesPaintedFormAndItsRepeatedCopiesOnlyOnce() throws {
        let form = #"\setbox0=\hbox{\pdfrefximage1}\pdfxform0"#
        let next = #"\newpage\noindent B\pdfximage{band-eps-converted-to.pdf}\typeout{NEXT=\the\pdflastximage}\pdfrefximage\pdflastximage"#
        for (param, number) in [("", 12), (#"\pdfobjcompresslevel=0 "#, 11)] {
            let doc = try compile(param + conversion + #"\pdfximage{band-eps-converted-to.pdf}"#
                + form + #"A\pdfrefxform2\pdfrefxform2"# + next, profile: .pdfTeX)
            XCTAssertTrue(doc.messages.contains("NEXT=\(number)"))
            XCTAssertEqual(doc.pages.map { $0.paths?.count }, [4, 2])
        }
    }

    func testDeferredReferencesKeepOneSharedCopyUntilAllAreWritten() throws {
        let image = #"\pdfximage{band-eps-converted-to.pdf}"#
        let stamp = #"\typeout{NUMBER=\the\pdflastximage}"#
        for (text, number) in [("", 10), ("A", 11)] {
            let same = try compile(conversion + text + image + #"\immediate"# + image + stamp
                + #"\pdfrefximage1\newpage\noindent B"# + image + stamp, profile: .pdfTeX)
            XCTAssertEqual(same.messages.filter { $0.hasPrefix("NUMBER=") }, ["NUMBER=2", "NUMBER=\(number)"])
        }
        let across = try compile(conversion + image + "A" + #"\newpage\noindent B"# + image + stamp
            + #"\pdfrefximage\pdflastximage\newpage\noindent C\pdfrefximage1"# + image + stamp,
            profile: .pdfTeX)
        XCTAssertEqual(across.messages.filter { $0.hasPrefix("NUMBER=") }, ["NUMBER=8", "NUMBER=14"])
    }

    func testLateImageCountsPagesAndObjectStreamsAtTheirBoundaries() throws {
        let next = #"\newpage\noindent B"# + inclusion
        for (pages, number) in [(6, 22), (7, 26), (36, 117), (37, 121), (50, 162), (51, 166)] {
            let front = String(repeating: #"A\newpage\noindent "#, count: pages - 1)
            let doc = try compile(conversion + front + "A" + next + #"\typeout{LAST=\the\pdflastximage}"#, profile: .pdfTeX)
            XCTAssertTrue(doc.messages.contains("LAST=\(number)"), "\(pages) pages")
            XCTAssertEqual(doc.pages.count, pages + 1)
        }
        let withDestination = try compile(conversion + #"\pdfdest name{before} xyz A"# + next
            + #"\typeout{LAST=\the\pdflastximage}"#, profile: .pdfTeX)
        XCTAssertTrue(withDestination.messages.contains("LAST=8"))
        XCTAssertEqual(withDestination.pages.first?.anchors.map(\.id), ["before"])
        XCTAssertEqual(withDestination.pages.last?.paths?.count, 2)
    }

    func testNextImageCountsOnlyFontsUsedOnThePhysicalPage() throws {
        for (body, number) in [(#"A\textbf{ }B"#, 7), (#"A\textbf{B}C"#, 8),
                               (#"A{\font\sd=cmr10 at 20pt\sd B}C"#, 7),
                               (#"A$x$B"#, 8), (#"A$x+y=\alpha\cdot z$B"#, 9),
                               (#"A\setbox1=\hbox{\bfseries B}"#, 7)] {
            let doc = try compile(conversion + body + #"\newpage B"# + inclusion
                                  + #"\typeout{NEXT=\the\pdflastximage}"#, profile: .pdfTeX)
            XCTAssertTrue(doc.messages.contains("NEXT=\(number)"), "\(body) \(doc.messages)")
            XCTAssertEqual(doc.pages.count, 2)
        }
    }

    func testImagesObserveParagraphAndColumnShipoutTiming() throws {
        let article = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        """#
        let lines = Array(repeating: "X", count: 6).joined(separator: #"\\ "#)
        for (preamble, body, number) in [
            (#"{probe}\setlength{\textheight}{60pt}"#, lines, 1),
            (#"{probe}\setlength{\textheight}{60pt}"#, lines + #"\par\noindent "#, 7),
            (#"{probe}\twocolumn"#, #"A\newpage B"#, 1),
            (#"{probe}\twocolumn"#, #"A\newpage B\newpage C"#, 7)
        ] {
            for scan in [inclusion, #"\setbox4=\vbox{\noindent "# + inclusion + "}"] {
                let input = #"\documentclass"# + preamble + #"\pagestyle{empty}\begin{document}"#
                    + conversion + #"\noindent "# + body + "B" + scan
                    + #"\typeout{NEXT=\the\pdflastximage}\end{document}"#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": input, "band.eps": self.body,
                                                                          "probe.cls": article],
                                            fontProfile: .computerModern, engineProfile: .pdfTeX)
                XCTAssertTrue(doc.messages.contains("NEXT=\(number)"), "\(body) \(doc.messages)")
            }
        }
    }

    func testImmediatePDFConversionUsesNaturalBoxAndOrderedVectorContent() throws {
        let prefix = conversion + #"\pdfximage page 1 cropbox {band-eps-converted-to.pdf}"#
        let doc = try compile(prefix + #"A\pdfrefximage\pdflastximage B"#, profile: .pdfTeX)
        let page = doc.pages[0], paths = try XCTUnwrap(page.paths)
        let after = try XCTUnwrap(page.runs.last)
        XCTAssertEqual(page.runs.map(\.text), ["A", "B"])
        XCTAssertEqual(page.paintOrder?.map(\.kind), ["run", "path", "path", "run"])
        XCTAssertEqual(paths.map(\.style), [.fill, .stroke])
        XCTAssertEqual(paths[0].rgbComponents, try RGBComponents(red: 0.21, green: 0.375, blue: 0.75))
        XCTAssertEqual(paths[1].rgb, 0)
        XCTAssertEqual(paths[1].widthSP, sp(1.25))
        XCTAssertEqual(paths[0].clips.count, 1)
        XCTAssertEqual(paths[0].clips.first?.segments.first?.pointsSP, [after.xSP - sp(48), after.ySP])
        XCTAssertEqual(paths[0].segments.first?.pointsSP, [after.xSP - sp(48) + sp(2), after.ySP - sp(3)])
        XCTAssertNil(page.images)
        XCTAssertNil(doc.rasterImages)
    }

    func testGeneratedImageCanBeMeasuredAndReusedWithoutPublishingAnAuxiliaryPDF() throws {
        let name = "band-eps-converted-to.pdf"
        let src = #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + conversion + conversion +
            #"\typeout{RESULT=\pdffilemoddate{band-eps-converted-to.pdf}/\pdffilesize{band-eps-converted-to.pdf}}"# +
            #"\noindent\setbox0=\hbox{"# + inclusion + #"}\typeout{BOX=\number\wd0,\number\ht0,\number\dp0}"# +
            #"\copy0\box0\end{document}"#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": src, "band.eps": body],
            byteFiles: [:], fileTimes: ["band.eps": .init(seconds: 0)], engineProfile: .pdfTeX)
        let point = SourcePoint(file: "band.eps", line: 1, column: 1)
        let size = try ConvertedEPS(EPSArtwork(body, at: point), at: point).pdf.utf8.count
        XCTAssertTrue(output.document.messages.contains("RESULT=D:19700101000000Z/\(size)"))
        XCTAssertTrue(output.document.messages.contains("BOX=3157524,1578762,0"))
        XCTAssertEqual(output.document.pages.first?.paths?.count, 4)
        XCTAssertNil(output.auxiliary.files[name])
    }

    func testDerivedTimestampTracksTheSourceInPortableProjectsAndTheCache() throws {
        let cmd = #"\def\command{repstopdf --outfile=band-eps-converted-to.pdf band.eps}\immediate\write18{\command}"#
        let src = #"\documentclass{baren}\begin{document}"# + cmd +
            #"\typeout{DATE=\pdffilemoddate{band-eps-converted-to.pdf}}A\end{document}"#
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let eps = root.appendingPathComponent("band.eps")
        try Data(src.utf8).write(to: root.appendingPathComponent("main.tex"))
        try Data(body.utf8).write(to: eps)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_609_459_200)], ofItemAtPath: eps.path)
        let packet = try Baren.portableProject(entry: "main.tex", root: root, engineProfile: .pdfTeX)
        let snapshot = try XCTUnwrap(packet.fileTimes)
        XCTAssertEqual(snapshot.count, 1)
        XCTAssertEqual(snapshot["band.eps"]?.seconds, 1_609_459_200)
        XCTAssertNil(packet.files["band-eps-converted-to.pdf"])
        let replay = try Baren.compileProject(entry: packet.entry, files: packet.files, byteFiles: [:],
            fileTimes: snapshot, engineProfile: .pdfTeX)
        var cache = BarenCompilationCache()
        let first = try cache.compileProject(entry: packet.entry, root: root, engineProfile: .pdfTeX)
        XCTAssertEqual(first.document.messages, replay.document.messages)
        XCTAssertEqual(first.document.inputs, ["main.tex", "band.eps"])
        _ = try cache.compileProject(entry: packet.entry, root: root, engineProfile: .pdfTeX)
        XCTAssertTrue(cache.reusedLastCompilation)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_609_459_201)], ofItemAtPath: eps.path)
        let later = try cache.compileProject(entry: packet.entry, root: root, engineProfile: .pdfTeX)
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertNotEqual(first.document.messages, later.document.messages)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("band-eps-converted-to.pdf").path))
    }

    func testConversionRejectsOtherRequestsAndCannotOverwriteInputs() throws {
        for command in [
            "repstopdf --outfile=other.pdf band.eps",
            "repstopdf --outfile=band-eps-converted-to.pdf band.eps more",
            "repstopdf --outfile=../band-eps-converted-to.pdf ../band.eps",
            "epstopdf --outfile=-band-eps-converted-to.pdf -band.eps",
            "epstopdf --outfile=band-eps-converted-to.pdf absent.eps",
            "something else"
        ] {
            XCTAssertThrowsError(try compile(#"\immediate\write18{"# + command + "}A", profile: .pdfTeX), command)
        }
        XCTAssertThrowsError(try compile(conversion + "A", profile: .dvi))
        XCTAssertThrowsError(try compile(conversion.replacingOccurrences(of: #"\immediate"#, with: "") + "A", profile: .pdfTeX))
        XCTAssertThrowsError(try compile(conversion + "A", body.replacingOccurrences(of: "rectstroke", with: "stroke"), profile: .pdfTeX))
        XCTAssertThrowsError(try compile(conversion + #"\immediate\openout1=band-eps-converted-to.pdf A"#, profile: .pdfTeX))
        XCTAssertThrowsError(try compile(conversion + #"\immediate\openout1=band.eps A"#, profile: .pdfTeX))
        let src = #"\documentclass{baren}\begin{document}"# + conversion + #"A\end{document}"#
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": src, "band.eps": body, "band-eps-converted-to.pdf": "present"
        ], engineProfile: .pdfTeX))
    }

    private func sp(_ bp: Double) -> Int64 { Int64((bp * 72.27 / 72 * 65536).rounded()) }

    func testArtworkPaintsAtItsOwnOriginInOrderAndExportsOnlyTypedGeometry() throws {
        let doc = try compile("A" + special + "B")
        let page = doc.pages[0], paths = try XCTUnwrap(page.paths)
        let origin = try XCTUnwrap(page.runs.last)
        XCTAssertEqual(page.runs.map(\.text).joined(), "AB")
        XCTAssertEqual(page.paintOrder?.map(\.kind), ["run", "path", "path", "run"])
        XCTAssertNil(origin.fillRGB)
        XCTAssertEqual(paths.map(\.style), [.fill, .stroke])
        XCTAssertEqual(paths[0].segments, paths[1].segments)
        XCTAssertEqual(paths[0].segments.first?.pointsSP, [origin.xSP + sp(2), origin.ySP - sp(3)])
        XCTAssertEqual(paths[0].rgbComponents, try RGBComponents(red: 0.21, green: 0.375, blue: 0.75))
        XCTAssertEqual(paths[1].rgb, 0)
        XCTAssertEqual(paths[1].widthSP, sp(1.25))
        XCTAssertTrue(doc.inputs.contains("band.eps"))
        let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertFalse(bytes.contains("PSfile"))
        XCTAssertFalse(bytes.contains("band.eps"))
        XCTAssertFalse(bytes.contains("rectfill"))
        XCTAssertTrue(bytes.contains("0.21 0.375 0.75 setrgbcolor"))
        XCTAssertEqual(try compile("A" + special + "B", profile: .standard).pages[0].paths, paths)
    }

    func testPlacementScalesClipsAndSurvivesReaderScaling() throws {
        let half = special.replacingOccurrences(of: "rwi=480", with: "rhi=120 clip")
        let page = try compile(half + "X").pages[0]
        let a = try XCTUnwrap(page.paths?.last), origin = try XCTUnwrap(page.runs.first)
        XCTAssertEqual(a.widthSP, sp(0.625))
        XCTAssertEqual(a.clips.count, 1)
        XCTAssertEqual(a.clips[0].segments[0].pointsSP, [origin.xSP, origin.ySP])
        XCTAssertEqual(a.clips[0].segments[2].pointsSP, [origin.xSP + sp(24), origin.ySP - sp(12)])
        let reader = ReaderPageLayout(paperWidthMM: 180, paperHeightMM: 240,
            marginsMM: .init(top: 20.25, right: 18.5, bottom: 22.75, left: 15.125), textScalePercent: 200)
        let result = try compile(half + "X", reader: reader)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(result))
        let b = try XCTUnwrap(decoded.pages[0].paths?.last)
        XCTAssertEqual(b.widthSP, a.widthSP * 2)
        XCTAssertEqual(b.clips.count, 1)
        XCTAssertEqual(decoded.pages[0].paths?.first?.rgbComponents, page.paths?.first?.rgbComponents)
    }

    func testBoxCopiesRetainIndependentPositionsAndDiscardedBoxesHaveNoPaint() throws {
        let saved = #"\setbox0=\hbox{"# + special + "}"
        let untouched = try compile(saved + "X")
        XCTAssertTrue(untouched.pages[0].paths?.isEmpty ?? true)
        let page = try compile(saved + #"\copy0\kern50pt\box0 X"#).pages[0]
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.count, 4)
        XCTAssertEqual(paths[2].segments[0].pointsSP[0] - paths[0].segments[0].pointsSP[0], 50 * 65536)
    }

    func testDvipsOnlyTranslatesTheLowerLeftWhenResizing() throws {
        let artwork = body.replacingOccurrences(of: "1.25 setlinewidth", with: "")
        let plain = special.replacingOccurrences(of: "rwi=480", with: "")
        let page = try compile(plain + "X", artwork).pages[0]
        let origin = try XCTUnwrap(page.runs.first)
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths[0].segments[0].pointsSP, [origin.xSP - sp(4), origin.ySP])
        XCTAssertEqual(paths[1].widthSP, sp(1))
        let half = special.replacingOccurrences(of: "rwi=480", with: "rwi=240")
        XCTAssertEqual(try compile(half + "X", artwork).pages[0].paths?.last?.widthSP, sp(0.5))
    }

    func testSeparateWidthAndHeightScaleFillsButRejectNonuniformStrokes() throws {
        let resized = special.replacingOccurrences(of: "rwi=480", with: "rwi=240 rhi=480")
        XCTAssertThrowsError(try compile(resized + "X")) { error in
            XCTAssertTrue(String(describing: error).contains("Nonuniform PGF stroke"), "\(error)")
        }
        let filled = body.replacingOccurrences(of: "-4 0 44 18 rectstroke", with: "")
        let page = try compile(resized + "X", filled).pages[0]
        let origin = try XCTUnwrap(page.runs.first)
        let path = try XCTUnwrap(page.paths?.first)
        XCTAssertEqual(path.segments.first?.pointsSP, [origin.xSP + sp(1), origin.ySP - sp(6)])
        XCTAssertEqual(path.segments[2].pointsSP, [origin.xSP + sp(23), origin.ySP - sp(42)])
    }

    func testDeviceInputCannotAlsoBeAnOutputFile() throws {
        for write in [#"\immediate\openout1=band.eps "#, #"\openout1=band.eps "#] {
            XCTAssertThrowsError(try compile(special + "X" + write)) { error in
                XCTAssertTrue(String(describing: error).contains("overwrite an included EPS"), "\(error)")
            }
        }
        XCTAssertThrowsError(try compile(#"\immediate\openout1=band.eps "# + special + "X"))
    }

    func testBoundsAndIncompatibleGrammarFailExplicitly() throws {
        func reject(_ source: String, _ needle: String) {
            XCTAssertThrowsError(try compile(special + "A", source)) { error in
                XCTAssertTrue(String(describing: error).contains(needle), "\(error)")
            }
        }
        for (fragment, reason) in [
            ("2 3 moveto", "Unsupported EPS operator"), ("1 0 .2 3 rectfill", "missing explicit ink"),
            ("0 setgray 0 setlinewidth", "Unsupported EPS operator"), ("1.1 setgray", "Invalid EPS color"),
            ("1 2 3 4 5", "Too many EPS operands"), ("showpage 1", "Invalid or oversized EPS"),
            ("1 2 rectstroke", "Unsupported EPS operator"), ("%%BeginData: 12", "Unsupported EPS body"),
            ("1e99 setgray", "Unsupported EPS operator")
        ] {
            reject(body.replacingOccurrences(of: ".21 0.375 .75 setrgbcolor", with: fragment), reason)
        }
        reject(body + "\nA", "Unexpected material")
        reject(body + String(repeating: " ", count: 65_536), "EPS input limit")
        reject(body.replacingOccurrences(of: "%%EOF", with: ""), "Incomplete EPS")
        reject(body.replacingOccurrences(of: "42 21", with: "-7 21"), "Invalid EPS bounding box")
        reject(body.replacingOccurrences(of: "showpage", with: String(repeating: "0 0 2 3 rectfill\n", count: 255)), "Invalid EPS rectangle")
        for token in ["rwi=0", "rwi=NaN", "rwi=100 rwi=200", "clip clip", "angle=60",
                      "rwi=1234 stray"] {
            XCTAssertThrowsError(try compile(special.replacingOccurrences(of: "rwi=480", with: token) + "A"), token)
        }
        for name in ["missing.eps", "../band.eps", "/band.eps", "band.ps", "band.eps:"] {
            XCTAssertThrowsError(try compile(special.replacingOccurrences(of: "band.eps", with: name) + "A"), name)
        }
        XCTAssertThrowsError(try compile(special + "A", profile: .pdfTeX))
    }
}
