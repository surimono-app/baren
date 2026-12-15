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
