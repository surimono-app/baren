import Foundation
import XCTest
@testable import BarenCore

final class HyperrefPackageTests: XCTestCase {
    // A small self-contained macro driver exercises the normal loader, output
    // routine and first-page hook, without requiring a host TeX installation.
    private func compile(_ preamble: String = "", scale: Int? = nil,
                         profile: BarenEngineProfile = .dvi, direct: Bool = false,
                         info: String = DVIHyperrefSpecial.defaultInfo, byteFiles: [String: Data] = [:],
                         body: String = #"\noindent A\point{a}B\newpage\noindent X\point{b}Y"#) throws -> PageDocument {
        let source = #"""
        \documentclass{proof}\usepackage{hyperref}\pagestyle{empty}
        \makeatletter\#(preamble)\makeatother
        \begin{document}
        \#(body)
        \end{document}
        """#
        let format = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn
        """#
        let shim = #"""
        \ProvidesPackage{atbegshi-ltx}\let\AtBeginShipoutBox\ShipoutBox
        \def\AtBeginShipout#1{\AddToHook{shipout/before}{#1}}
        \def\AtBeginShipoutFirst{\@expl@@@shipout@add@firstpage@material@@Nn\AtBeginShipoutFirst}
        """#
        let file = direct ? "hpdftex.def" : "hdvips.def"
        let style = #"""
        \ProvidesPackage{hyperref}\RequirePackage{atbegshi}
        \AtBeginShipout{\setbox\AtBeginShipoutBox=\vbox{\offinterlineskip\Hy@EveryPageBoxHook\box\AtBeginShipoutBox}}
        \AtBeginShipoutFirst{\Hy@FirstPageHook}\input{\#(file)}
        """#
        let driver = direct ? #"""
        \def\Hy@FirstPageHook{\pdfinfo{/Author(A)/Title(One)}\global\let\Hy@FirstPageHook\@empty}
        \def\point#1{\pdfdest name{#1}xyz\relax}
        \def\Hy@EveryPageBoxHook{\vbox to0pt{\kern\voffset\kern\topmargin\kern-1bp\relax
          \hbox to0pt{\kern\hoffset\kern\ifodd\c@page\oddsidemargin\else\evensidemargin\fi\kern-1bp\relax
          \point{page.\thepage}\hss}\vss}}
        """# : #"""
        \def\Hy@FirstPageHook{\begingroup\def\local{inside}\special{\#(DVIHyperrefSpecial.setup)}%
          \special{\#(info)}\special{\#(DVIHyperrefSpecial.prolog)}%
          \special{papersize=614.295pt,794.96999pt}\endgroup}
        \def\Hy@EveryPageBoxHook{\begingroup\let\misc\@empty\special{\#(DVIHyperrefSpecial.distiller)}\endgroup}
        \def\point#1{\special{ps:SDict begin H.S end}\special{ps:SDict begin 12 H.A end}%
          \special{ps:SDict begin [/View [/XYZ H.V]/Dest (#1) cvn /DEST pdfmark end}}
        """#
        let files = ["main.tex": source, "proof.cls": format, "hyperref.sty": style, "atbegshi-ltx.sty": shim,
                     file: driver, "l3backend-dvips.def": #"\AddToHook{shipout/firstpage}{\special{header=l3backend-dvips.pro}}"#]
        let layout = scale.map { ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 6.25, right: 8.5, bottom: 9.75, left: 7.125), textScalePercent: $0) }
        return try Baren.compileProject(entry: "main.tex", files: files, byteFiles: byteFiles,
                                        fontProfile: .computerModern, engineProfile: profile, readerLayout: layout).document
    }

    func testPackagePreservesDanglingNamedAnnotationsWithAnExplicitWarning() throws {
        let body = #"""
        \def\link#1{\special{ps:SDict begin H.S end}X\special{ps:SDict begin H.R end}%
        \special{ps:SDict begin [/Color [1 0 0]/H /I/Border [0 0 0]BorderArrayPatch/Subtype /Link/Dest (#1) cvn H.B /ANN pdfmark end}}
        \noindent\link{a}\link{b}\link{a}\newpage\noindent\point{b}B
        """#
        var doc = try compile(body: body)
        let links = try XCTUnwrap(doc.dviHyperrefLinks)
        XCTAssertEqual(links.map(\.unresolved), [true, nil, true])
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.nameHex), ["62"])
        XCTAssertTrue(doc.messages.contains { $0.contains("2 link(s) reference 1 missing destination(s)") })
        let data = try doc.classicDVI()
        XCTAssertNotNil(data.range(of: Data(#"/Dest (\141) cvn H.B /ANN pdfmark"#.utf8)))
        doc.dviHyperrefLinks?[0].unresolved = nil
        XCTAssertThrowsError(try doc.classicDVI())
        let resolved = try compile(body: body + #"\point{a}"#)
        XCTAssertTrue(try XCTUnwrap(resolved.dviHyperrefLinks).allSatisfy { $0.unresolved == nil })
        XCTAssertFalse(resolved.messages.contains { $0.contains("missing destination") })
    }

    func testOnlyEnabledPhysicalPageAnchorsReserveANameBeforeTheNextImage() throws {
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAECAwAOAActojPsAAAAAElFTkSuQmCC"))
        let body = #"\noindent A\newpage\noindent B\pdfximage{a.png}\typeout{ID=\the\pdflastximage}\pdfrefximage\pdflastximage"#
        for (setting, number) in [("", 8), (#"\let\Hy@EveryPageBoxHook\@empty"#, 7)] {
            let doc = try compile(setting, profile: .pdfTeX, direct: true, byteFiles: ["a.png": png], body: body)
            XCTAssertTrue(doc.messages.contains("ID=\(number)"), "\(doc.messages)")
            XCTAssertEqual(doc.pages.first?.anchors.count, number - 7)
        }
    }

    func testDirectPDFPageAnchorUsesTheShippedPageRegisterAndLiveMargins() throws {
        let document = try compile(#"\evensidemargin=20pt"#, profile: .pdfTeX, direct: true)
        XCTAssertEqual(document.pdfInfo, ["Author": "A", "Title": "One"])
        XCTAssertNil(document.dviHyperrefDestinations)
        XCTAssertEqual(document.pdfXYZDestinations, true)
        XCTAssertEqual(document.pages.map { $0.anchors.map(\.id) }, [["page.1", "a"], ["page.2", "b"]])
        // TeX's -1bp kern is 65,781sp. PageIR's one-inch origin is 4,736,287sp.
        XCTAssertEqual(document.pages.map { $0.anchors.first?.xSP }, [8_733_738, 5_981_226])
        XCTAssertEqual(document.pages.map { $0.anchors.first?.ySP }, [5_719_082, 5_719_082])
    }

    func testDirectPDFAnchorFollowsReaderGeometryOrCanBeDisabled() throws {
        let body = #"\noindent A\newpage\noindent B"#
        for percent in [80, 113, 200] {
            let result = try compile(scale: percent, profile: .pdfTeX, direct: true, body: body)
            XCTAssertEqual(result.pdfXYZDestinations, true)
            XCTAssertEqual(result.pages.map { $0.anchors.map(\.id) }, [["page.1"], ["page.2"]])
            for page in result.pages {
                let anchor = try XCTUnwrap(page.anchors.first)
                let glyph = try XCTUnwrap(page.runs.first)
                XCTAssertEqual(Double(glyph.xSP - anchor.xSP), 65781 * Double(percent) / 100, accuracy: 1)
            }
        }
        let disabled = try compile(#"\let\Hy@EveryPageBoxHook\@empty"#, profile: .pdfTeX, direct: true, body: body)
        XCTAssertTrue(disabled.pages.allSatisfy { $0.anchors.isEmpty })
        XCTAssertNil(disabled.pdfXYZDestinations)
        XCTAssertEqual(disabled.pdfInfo?["Title"], "One")
    }

    func testBoxPrefixUsesLongDefinitionsLocallyAndRetainsPageAnchors() throws {
        let body = #"""
        \noindent A\newpage\noindent B\clearpage
        \typeout{PFX:after=\the\serial/\noted}
        """#
        for direct in [true, false] {
            for define in [#"\long\def"#, #"\long\edef"#, #"\let\prefix\long\prefix\def"#] {
                let preamble = #"""
                \def\noted{outer}\newcount\serial
                \let\originalboxhook\Hy@EveryPageBoxHook
                \def\Hy@EveryPageBoxHook{\#(define)\noted##1{\global\advance\serial1\relax}%
                    \noted{a\par b}\originalboxhook}
                """#
                let result = try compile(preamble, profile: direct ? .pdfTeX : .dvi, direct: direct, body: body)
                XCTAssertEqual(result.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:after=2/outer"])
                XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
                if direct {
                    XCTAssertEqual(result.pages.map { $0.anchors.map(\.id) }, [["page.1"], ["page.2"]])
                } else {
                    XCTAssertEqual(result.pages.map { $0.rules.compactMap(\.dviHyperref).filter { $0.kind == .distiller }.count }, [1, 1])
                }
            }
            for (invalid, reason) in [
                (#"\long"#, "shipout box wrapper"),
                (#"\long\let\x\relax"#, "Expected a macro definition"),
                (#"\long\def\x{X}\x"#, "shipout box wrapper"),
                (#"\def\x##1{}\x{a\par b}"#, "Paragraph ended before a non-long macro argument")
            ] {
                let hook = #"\let\saved\Hy@EveryPageBoxHook\def\Hy@EveryPageBoxHook{\saved\#(invalid)}"#
                XCTAssertThrowsError(try compile(hook, profile: direct ? .pdfTeX : .dvi, direct: direct, body: "X")) {
                    XCTAssertTrue(String(describing: $0).contains(reason), "\(invalid) \($0)")
                }
            }
        }
    }

    func testDirectWrapperRejectsMaterialItCannotPreserve() throws {
        for change in [#"\def\point#1{X\pdfdest name{#1}xyz}"#,
                       #"\def\point#1{\pdfdest name{#1}xyz\pdfdest name{other}xyz}"#,
                       #"\def\Hy@FirstPageHook{\special{ignored}}"#,
                       #"\def\Hy@EveryPageBoxHook{\kern2pt}"#,
                       #"\let\original\Hy@EveryPageBoxHook\def\Hy@EveryPageBoxHook{\original\original}"#] {
            XCTAssertThrowsError(try compile(change, profile: .pdfTeX, direct: true, body: "X"), change)
        }
    }

    func testStandardHeadersKeepTheirSideOfTheDriverSetup() throws {
        let header = "header=l3backend-dvips.pro"
        let special = #"\special{header=l3backend-dvips.pro}"#
        let change = #"\let\oldfirst\Hy@FirstPageHook\def\Hy@FirstPageHook{\#(special)\#(special)\oldfirst\#(special)}"#
        for scale in [nil, 80, 137, 200] as [Int?] {
            let doc = try compile(change, scale: scale)
            let encoded = try JSONEncoder().encode(doc)
            let copy = try JSONDecoder().decode(PageDocument.self, from: encoded)
            let counts = copy.pages.flatMap(\.rules).compactMap { $0.dviHyperref?.leadingHeaderCount }
            XCTAssertEqual(counts, [2])
            let dvi = try copy.classicDVI()
            XCTAssertEqual(dvi, try doc.classicDVI())
            let setup = try XCTUnwrap(dvi.range(of: Data(DVIHyperrefSpecial.setup.utf8)))
            let before = String(decoding: dvi[..<setup.lowerBound], as: UTF8.self)
            let after = String(decoding: dvi[setup.upperBound...], as: UTF8.self)
            XCTAssertEqual(before.components(separatedBy: header).count - 1, 2)
            XCTAssertEqual(after.components(separatedBy: header).count - 1, (doc.dviHeaderFiles?.count ?? 0) - 2)
            XCTAssertTrue(after.contains(header))
            let json = String(decoding: encoded, as: UTF8.self)
            let misplaced = json.replacingOccurrences(of: #""kind":"distiller""#,
                with: #""kind":"distiller","leadingHeaderCount":1"#)
            XCTAssertNotEqual(misplaced, json)
            XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(misplaced.utf8)))
            for bad in ["0", "-1", "1025", "null", "12"] {
                let forged = json.replacingOccurrences(of: #""leadingHeaderCount":2"#, with: "\"leadingHeaderCount\":" + bad)
                XCTAssertNotEqual(forged, json)
                XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(forged.utf8)).classicDVI())
            }
        }
        for wrong in [
            #"\def\Hy@FirstPageHook{\special{header=other.pro}\oldfirst}"#,
            #"\def\Hy@FirstPageHook{\special{\#(DVIHyperrefSpecial.setup)}\#(special)\special{\#(DVIHyperrefSpecial.defaultInfo)}\special{\#(DVIHyperrefSpecial.prolog)}}"#
        ] {
            XCTAssertThrowsError(try compile(#"\let\oldfirst\Hy@FirstPageHook"# + wrong))
        }
    }

    func testAdjacentDriverSpecialsDoNotSynthesizeDocumentInfo() throws {
        let hook = #"\def\Hy@FirstPageHook{\special{\#(DVIHyperrefSpecial.setup)}\special{\#(DVIHyperrefSpecial.prolog)}}"#
        for scale in [nil, 80, 137, 200] as [Int?] {
            let doc = try compile(hook, scale: scale)
            let data = try Baren.json(doc)
            let json = String(decoding: data, as: UTF8.self)
            XCTAssertTrue(json.contains(#""omitsDocumentInfo":true"#))
            let decoded = try JSONDecoder().decode(PageDocument.self, from: data)
            let dvi = try decoded.classicDVI()
            XCTAssertNotNil(dvi.range(of: Data(DVIHyperrefSpecial.setup.utf8)))
            XCTAssertNotNil(dvi.range(of: Data(DVIHyperrefSpecial.prolog.utf8)))
            XCTAssertNil(dvi.range(of: Data("/DOCINFO".utf8)))
            for value in ["false", "null", "1", #""true""#] {
                let bad = json.replacingOccurrences(of: #""omitsDocumentInfo":true"#, with: "\"omitsDocumentInfo\":" + value)
                XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(bad.utf8)))
            }
        }
        let truncated = #"\def\Hy@FirstPageHook{\special{\#(DVIHyperrefSpecial.setup)}}"#
        XCTAssertThrowsError(try compile(truncated))
        let changed = #"\def\Hy@FirstPageHook{\special{\#(DVIHyperrefSpecial.setup)}\special{\#(DVIHyperrefSpecial.prolog) extra}}"#
        XCTAssertThrowsError(try compile(changed))
        let oldData = try Baren.json(compile())
        XCTAssertNil(oldData.range(of: Data("omitsDocumentInfo".utf8)))
        let oldDoc = try JSONDecoder().decode(PageDocument.self, from: oldData)
        XCTAssertNotNil(try oldDoc.classicDVI().range(of: Data(DVIHyperrefSpecial.defaultInfo.utf8)))
    }

    func testDriverRunsAtPhysicalShipoutWithOneFirstPageAndTwoPatches() throws {
        for scale in [nil, 80, 137, 200] as [Int?] {
            let result = try compile(scale: scale)
            XCTAssertEqual(result.pages.count, 2)
            XCTAssertEqual(result.dviHeaderFiles, ["l3backend-dvips.pro"])
            XCTAssertEqual(result.dviHyperrefDestinations?.map(\.nameHex), ["61", "62"])
            XCTAssertEqual(result.dviHyperrefDestinations?.map(\.page), [1, 2])
            let origin = (PageCoordinateOrigin.physicalOneInchSP * Int64(scale ?? 100) + 50) / 100
            for (index, page) in result.pages.enumerated() {
                let markers = try XCTUnwrap(page.paintOrder).filter { $0.kind == "rule" }.map { page.rules[$0.index] }
                let expected: [DVIHyperrefSpecial.Kind] = index == 0 ? [.packageProlog, .distiller] : [.distiller]
                XCTAssertEqual(markers.compactMap(\.dviHyperref).map(\.kind), expected + [.start, .anchor, .destination])
                for marker in markers.prefix(expected.count) {
                    XCTAssertEqual(marker.xSP, origin)
                    XCTAssertEqual(marker.ySP, origin)
                }
            }
            let copy = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(result))
            XCTAssertEqual(try result.classicDVI(), try copy.classicDVI())
        }
    }

    func testPrefixDoesNotMoveNestedBoxRangesOrLeakLocalDefinitions() throws {
        let code = #"""
        \AtBeginShipoutFirst{\xdef\savedvalue{\local}\global\let\savedpoint\point}
        """#
        // Set the local before the package closes its temporary group.
        let prefix = #"""
        \def\local{outer}\let\original\Hy@FirstPageHook
        \def\Hy@FirstPageHook{\original\def\local{first}}
        """#
        let body = #"""
        \noindent F\hbox{ii\hbox{iiiiii\point{x}iiiiii}\point{a}iiii}X\newpage
        \typeout{STATE=\savedvalue/\local}
        \noindent F\hbox{ii\hbox{iiiiii\savedpoint{y}iiiiii}\savedpoint{b}iiii}X
        """#
        let doc = try compile(prefix + code, body: body)
        XCTAssertTrue(doc.messages.contains("STATE=first/outer"))
        XCTAssertEqual(doc.pages.map { $0.dviBoxRanges?.count }, [2, 2])
        let values = try XCTUnwrap(doc.dviHyperrefDestinations)
        XCTAssertEqual(values.prefix(2).map(\.xBP), [179.441391, 179.441391])
        XCTAssertEqual(values.prefix(2).map(\.page), [1, 2])
        _ = try doc.classicDVI()
    }

    func testShipoutCounterChangesStayWithinNestedGroups() throws {
        let preamble = #"""
        \AtBeginShipout{\begingroup\advance\c@page-1\relax
          {\advance\count0 by 4\relax\xdef\nestedpage{\the\c@page}}%
          \xdef\lastpage{\the\count0}\endgroup\xdef\restoredpage{\the\c@page}}
        """#
        let body = #"""
        \noindent A\newpage\typeout{Pages=\nestedpage/\lastpage/\restoredpage/\thepage}
        \noindent B\newpage\typeout{Pages=\nestedpage/\lastpage/\restoredpage/\thepage}
        \noindent C
        """#
        for profile in [BarenEngineProfile.dvi, .standard] {
            let result = try compile(preamble, profile: profile, body: body)
            XCTAssertEqual(result.pages.count, 3)
            XCTAssertTrue(result.messages.contains("Pages=4/0/1/2"), "\(result.messages)")
            XCTAssertTrue(result.messages.contains("Pages=5/1/2/3"), "\(result.messages)")
        }
        for code in [#"\AtBeginShipout{\advance\c@page-1\relax}"#,
                     #"\AtBeginShipout{\begingroup\global\count0=5\relax\endgroup}"#] {
            XCTAssertThrowsError(try compile(code)) {
                XCTAssertTrue(String(describing: $0).contains("Persistent page counter"), "\($0)")
            }
        }
    }

    private let pageAnchor = #"""
    \let\defaultpatch\Hy@EveryPageBoxHook
    \def\Hy@EveryPageBoxHook{\defaultpatch
      \vbox to0pt{\kern\voffset\kern\topmargin\kern-1bp\relax
        \hbox to0pt{\kern\hoffset\kern\oddsidemargin\kern-1bp\relax
          \special{ps:SDict begin H.S end}\special{ps:SDict begin H.R end}%
          \special{ps:SDict begin [/View [/XYZ H.V]/Dest (page.\the\c@page) cvn /DEST pdfmark end}\hss}\vss}}
    """#

    func testShippedPageAnchorsUseLiveFolioAndReaderOffsets() throws {
        for scale in [nil, 80, 137, 200] as [Int?] {
            let doc = try compile(pageAnchor, scale: scale)
            let standard = try compile(pageAnchor, scale: scale, profile: .standard)
            XCTAssertEqual(try doc.classicDVI(), try standard.classicDVI())
            let targets = try XCTUnwrap(doc.dviHyperrefDestinations)
            XCTAssertEqual(targets.map(\.nameHex), ["61", "62", "706167652e31", "706167652e32"])
            XCTAssertEqual(targets.map(\.page), [1, 2, 1, 2])
            var x: Int64 = 8_733_738, y: Int64 = 5_719_082
            if let scale {
                let frame = try ReaderPageFrame(ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 9.75, left: 7.125), textScalePercent: scale))
                x = frame.physical(frame.left - 65_781)
                y = frame.physical(frame.top - 37 * 65_536 - 65_781)
            }
            for (i, page) in doc.pages.enumerated() {
                let markers = try XCTUnwrap(page.paintOrder).filter { $0.kind == "rule" }.map { page.rules[$0.index] }
                let ordered = markers.dropFirst(i == 0 ? 2 : 1)
                XCTAssertEqual(ordered.compactMap(\.dviHyperref).map(\.kind),
                               [.start, .rectangle, .destination, .start, .anchor, .destination])
                for rule in ordered.prefix(3) {
                    XCTAssertEqual(rule.xSP, x)
                    XCTAssertEqual(rule.ySP, y)
                }
            }
        }
    }

    func testAnchorWrapperRejectsMalformedOrObservableContent() throws {
        for change in [#"\kern1pt"#, #"\kern0pt\special{ps:SDict begin H.S end}"#,
                       #"\write16{later}"#, #"X"#, #"\special{ps:unknown}"#, #"\vrule width1pt"#] {
            let code = pageAnchor.replacingOccurrences(of: #"\special{ps:SDict begin H.R end}"#,
                with: change + #"\special{ps:SDict begin H.R end}"#)
            XCTAssertThrowsError(try compile(code), change)
        }
        for (old, replacement) in [
            (#"H.R"#, #"H.S"#), (#"\hbox to0pt"#, #"\hbox to1pt"#),
            (#"\vbox to0pt"#, #"\vbox to1pt"#), (#"\vss"#, #"\vfil"#),
            (#"\vbox"#, #"\global\vbox"#), (#"\vss}}"#, #"\vss}\global}"#)
        ] {
            XCTAssertThrowsError(try compile(pageAnchor.replacingOccurrences(of: old, with: replacement)), old)
        }
    }

    func testClassSuppliedCreatorIsTextAndSurvivesDVIExport() throws {
        func withCreator(_ text: String) -> String {
            DVIHyperrefSpecial.defaultInfo.replacingOccurrences(of: "LaTeX with hyperref", with: text)
        }
        for (text, expected) in [("Typesetter", "Typesetter"), (#"A\(B\)"#, "A(B)"),
                                 (#"\376\377\156\057"#, "港"), ("", "")] {
            let record = try HDvipsDocumentInfo.parse(withCreator(text))
            let creator = try HyperrefStringBytes(hex: XCTUnwrap(record.creatorHex))
            XCTAssertEqual(creator.documentText, expected)
            XCTAssertEqual(try HDvipsDocumentInfo.parse(record.payload()), record)
            XCTAssertTrue(try record.payload().contains("/Creator (" + creator.octal + ")"))
        }
        let info = withCreator("Writer (v2)")
        for profile in [BarenEngineProfile.dvi, .standard] {
            let doc = try compile(pageAnchor, profile: profile, info: info)
            let encoded = try JSONEncoder().encode(doc)
            let copy = try JSONDecoder().decode(PageDocument.self, from: encoded)
            let record = try HDvipsDocumentInfo.parse(info)
            XCTAssertEqual(copy.pages.flatMap(\.rules).compactMap { $0.dviHyperref?.documentInfo }, [record])
            XCTAssertNotNil(try copy.classicDVI().range(of: Data(try record.payload().utf8)))
            let forged = String(decoding: encoded, as: UTF8.self)
                .replacingOccurrences(of: try XCTUnwrap(record.creatorHex), with: "feffd800")
            XCTAssertNotEqual(Data(forged.utf8), encoded)
            XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(forged.utf8)).classicDVI())
        }
        for malformed in ["X) other (Y", #"\376\377\330\000"#, #"\010"#, String(repeating: "a", count: 1025)] {
            XCTAssertThrowsError(try HDvipsDocumentInfo.parse(withCreator(malformed)))
        }
        let long = String(repeating: "y", count: 1024)
        let tooLong = withCreator(long).replacingOccurrences(of: "()", with: "(" + long + ")")
        XCTAssertThrowsError(try HDvipsDocumentInfo.parse(tooLong))
        // 119 fixed bytes and 4 octal characters per input byte.
        let limit = withCreator(String(repeating: "c", count: 226)).replacingOccurrences(of: "()", with: "(" + long + ")")
        XCTAssertEqual(try HDvipsDocumentInfo.parse(limit).payload().utf8.count, 17_407)
        XCTAssertThrowsError(try HDvipsDocumentInfo.parse(limit.replacingOccurrences(of: "/Creator (", with: "/Creator (c")))
        let bad = #"{"titleHex":"61","subjectHex":"","authorHex":"","keywordsHex":"","creatorHex":null}"#
        XCTAssertThrowsError(try JSONDecoder().decode(HDvipsDocumentInfo.self, from: Data(bad.utf8)))
    }

    func testDocumentInfoRoundTripsByFieldAndNeverAsCode() throws {
        let payload = DVIHyperrefSpecial.defaultInfo
            .replacingOccurrences(of: "/Title ()", with: #"/Title (\376\377\156\057)"#)
            .replacingOccurrences(of: "/Subject ()", with: "/Subject (Reader Test)")
            .replacingOccurrences(of: "/Author ()", with: #"/Author (A\(B\))"#)
            .replacingOccurrences(of: "/Keywords ()", with: #"/Keywords (\376\377\330\075\336\200)"#)
        let info = try HDvipsDocumentInfo.parse(payload)
        XCTAssertEqual([info.titleHex, info.subjectHex, info.authorHex, info.keywordsHex],
                       ["feff6e2f", "5265616465722054657374", "41284229", "feffd83dde80"])
        XCTAssertEqual(try HDvipsDocumentInfo.parse(info.payload()), info)
        let plain = payload.replacingOccurrences(of: #"\376\377\156\057"#, with: "Writing")
            .replacingOccurrences(of: #"A\(B\)"#, with: "Reader")
            .replacingOccurrences(of: #"\376\377\330\075\336\200"#, with: "alpha")
        for profile in [BarenEngineProfile.dvi, .standard] {
            let doc = try compile(pageAnchor, profile: profile, info: plain)
            let records = doc.pages.flatMap(\.rules).compactMap { $0.dviHyperref?.documentInfo }
            let record = try HDvipsDocumentInfo.parse(plain)
            XCTAssertEqual(records, [record])
            let exported = try doc.classicDVI()
            XCTAssertNotNil(exported.range(of: Data(try record.payload().utf8)))
            let bytes = try JSONEncoder().encode(doc)
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("creatorHex"))
            let copy = try JSONDecoder().decode(PageDocument.self, from: bytes)
            XCTAssertEqual(try copy.classicDVI(), exported)
            for bad in ["feff", "feff002", "feffd800", "feff0000", "ff", "0d", "3A", String(repeating: "42", count: 1025)] {
                let forged = String(decoding: bytes, as: UTF8.self)
                    .replacingOccurrences(of: record.titleHex, with: bad)
                XCTAssertNotEqual(Data(forged.utf8), bytes)
                XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(forged.utf8)).classicDVI(), bad)
            }
        }
        for invalid in [
            plain + " other", plain.replacingOccurrences(of: "/Keywords", with: "/More"),
            plain.replacingOccurrences(of: "Writing", with: "Title) run ("),
            plain.replacingOccurrences(of: "dvips + Distiller", with: "Alternate"),
            plain.replacingOccurrences(of: "Writing", with: String(repeating: "x", count: 1025))
        ] {
            XCTAssertThrowsError(try HDvipsDocumentInfo.parse(invalid))
            XCTAssertThrowsError(try compile(info: invalid))
        }
    }

    func testAnchorUsesBothKernsWithAlternatingAndReaderMargins() throws {
        let patch = pageAnchor.replacingOccurrences(of: #"\kern\oddsidemargin"#,
            with: #"\ifodd\c@page\kern\oddsidemargin\else\kern\evensidemargin\fi"#)
        let prefix = #"\hoffset7pt\voffset-3pt\evensidemargin42pt"#
        for scale in [nil, 80, 137, 200] as [Int?] {
            let result = try compile(prefix + patch, scale: scale)
            let direct = try compile(prefix, scale: scale, profile: .pdfTeX, direct: true)
            XCTAssertEqual(result.pages.count, 2)
            XCTAssertEqual(direct.pages.count, 2)
            for (index, page) in result.pages.enumerated() {
                let box = try XCTUnwrap(page.rules.first { $0.dviHyperref?.kind == .rectangle })
                var x: Int64 = 8_733_738 + (index.isMultiple(of: 2) ? 14 : -6) * 65_536
                var y: Int64 = 5_719_082 - 6 * 65_536
                // TeX adds the shipout displacement, and the anchor box
                // explicitly inserts the same two kerns inside the page.
                if let scale {
                    let frame = try ReaderPageFrame(ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                        marginsMM: .init(top: 6.25, right: 8.5, bottom: 9.75, left: 7.125), textScalePercent: scale))
                    // Reader subtracts one displacement in the margin
                    // registers to keep the text area fixed on both sides.
                    x = frame.physical(frame.left - 65_781 + 7 * 65_536)
                    y = frame.physical(frame.top - 65_781 - 40 * 65_536)
                }
                XCTAssertEqual(box.xSP, x)
                XCTAssertEqual(box.ySP, y)
                let anchor = try XCTUnwrap(direct.pages[index].anchors.first)
                XCTAssertEqual(anchor.xSP, x)
                XCTAssertEqual(anchor.ySP, y)
            }
        }
    }

    func testNonpaintingLocalColorCannotAffectThePage() throws {
        let start = #"\special{ps:SDict begin H.S end}"#
        let push = #"\special{color push gray 0}"#
        let local = pageAnchor.replacingOccurrences(of: start, with: push + start)
        let balanced = local.replacingOccurrences(of: #"\hss"#, with: #"\special{color pop}\hss"#)
        let original = try compile(pageAnchor)
        let result = try compile(balanced)
        XCTAssertEqual(result.dviHyperrefDestinations, original.dviHyperrefDestinations)
        XCTAssertEqual(try result.classicDVI(), try original.classicDVI())
        _ = try compile(body: #"\noindent A\special{color gray 0}B"#).classicDVI()
        for invalid in [local, local.replacingOccurrences(of: push, with: #"\special{color gray 0}"#),
                        local.replacingOccurrences(of: push, with: #"\special{color pop}"#)] {
            XCTAssertThrowsError(try compile(invalid))
        }
    }

    func testDocumentInformationMustBelongToTheProlog() throws {
        let doc = try compile(pageAnchor)
        let text = String(decoding: try JSONEncoder().encode(doc), as: UTF8.self)
        let fields = #""documentInfo":{"titleHex":"61","subjectHex":"","authorHex":"","keywordsHex":""},"#
        XCTAssertFalse(text.contains(#""documentInfo":"#))
        XCTAssertFalse(text.contains(#""pageOffset":"#))
        for (kind, extra) in [
            ("distiller", fields), ("start", fields), ("packageProlog", #""documentInfo":null,"#),
            ("distiller", #""omitsDocumentInfo":true,"#),
            ("packageProlog", fields + #""omitsDocumentInfo":true,"#),
            ("distiller", #""pageOffset":null,"#),
            ("rectangle", #""pageOffset":{"xSP":1,"ySP":0,"percent":100},"#)
        ] {
            let needle = #""kind":"\#(kind)""#
            let bad = text.replacingOccurrences(of: needle, with: extra + needle)
            XCTAssertNotEqual(text, bad)
            XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(bad.utf8)).classicDVI(), kind)
        }
    }

    func testShiftedPageDeclarationsUseActualOffsetsBeforeScaling() throws {
        for scale in [nil, 80, 137, 200] as [Int?] {
            let result = try compile(#"\hoffset7pt\voffset-3pt"#, scale: scale)
            let percent = Int64(scale ?? 100)
            for page in result.pages {
                for rule in page.rules where rule.dviHyperref?.isPagePrefix == true {
                    XCTAssertEqual(rule.xSP, (5_195_039 * percent + 50) / 100)
                    XCTAssertEqual(rule.ySP, (4_539_679 * percent + 50) / 100)
                }
            }
            let data = try JSONEncoder().encode(result)
            let restored = try JSONDecoder().decode(PageDocument.self, from: data)
            XCTAssertEqual(try result.classicDVI(), try restored.classicDVI())
            let bad = String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""xSP":458752"#, with: #""xSP":458751"#)
            XCTAssertNotEqual(Data(bad.utf8), data)
            XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(bad.utf8)).classicDVI())
        }
    }

    func testStandardProfileUsesOnlyTheLoadedPackageDriver() throws {
        for scale in [nil, 80, 137, 200] as [Int?] {
            let classic = try compile(scale: scale)
            let standard = try compile(scale: scale, profile: .standard)
            XCTAssertEqual(standard.dviHyperrefDestinations, classic.dviHyperrefDestinations)
            XCTAssertEqual(try standard.classicDVI(), try classic.classicDVI())
        }
    }

    func testChangedDeclarationsOpaqueWrappersAndUnsupportedProfilesFail() throws {
        for code in [
            #"\let\Hy@FirstPageHook\@empty"#,
            #"\AtBeginShipout{\AtBeginShipoutDiscard}"#,
            #"\def\Hy@EveryPageBoxHook{\special{ps: bogus}}"#,
            #"\def\Hy@EveryPageBoxHook{\kern1pt}"#,
            #"\let\oldpatch\Hy@EveryPageBoxHook\def\Hy@EveryPageBoxHook{\oldpatch\let\box\copy}"#,
            #"\def\Hy@FirstPageHook{\special{header=l 3backend-dvips.pro}}"#,
            #"\AddToHook{shipout/firstpage}{\special{ps: arbitrary}}"#,
            #"\AddToHook{shipout/before}{\setbox\AtBeginShipoutBox=\vbox{X}}"#
        ] {
            XCTAssertThrowsError(try compile(code), code)
        }
        XCTAssertThrowsError(try compile(profile: .pdfTeX))
    }
}
