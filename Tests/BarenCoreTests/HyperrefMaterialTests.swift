import Foundation
import XCTest
@testable import BarenCore

final class HyperrefMaterialTests: XCTestCase {
    private func compile(_ body: String, profile: BarenEngineProfile = .dvi,
                         layout: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = #"""
        \documentclass{proof}\pagestyle{empty}
        \def\setup{\special{\#(DVIHyperrefSpecial.prolog)}}
        \def\hs{\special{ps:SDict begin H.S end}}
        \def\ha{\special{ps:SDict begin 12 H.A end}}
        \def\hr{\special{ps:SDict begin H.R end}}
        \def\dest#1{\special{ps:SDict begin [/View [/XYZ H.V]/Dest (#1) cvn /DEST pdfmark end}}
        \def\ptarget#1{\hs\ha\dest{#1}}
        \begin{document}\#(body)\end{document}
        """#
        let format = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "proof.cls": format],
                                        fontProfile: .computerModern, engineProfile: profile, readerLayout: layout).document
    }

    private let annotation = #"[/Color [0 .75 1]/H /I/Border [0 0 1]BorderArrayPatch/Subtype /Link/Dest (a) cvn H.B /ANN pdfmark"#

    func testTextLinksUseDestinationsOfTheDriverByTheirExactBytes() throws {
        let doc = try compile(#"""
        \setup\noindent\hyperlink{a}{P}\hyperlink{b}{Q}\hyperlink{c}{R}
        \newpage\noindent\ptarget{a}B\hypertarget{c}{C}
        """#)
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.nameHex), ["61"])
        let runs = doc.pages[0].runs.filter { $0.link != nil }
        XCTAssertEqual(runs.map(\.text), ["P", "Q", "R"])
        XCTAssertEqual(runs.map(\.unresolvedLink), [nil, true, nil])
        XCTAssertEqual(doc.messages.filter { $0.contains("missing destination") },
                       ["Link warning: text link(s) reference 1 missing destination(s). First target: b"])
        let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertEqual(bytes.components(separatedBy: "/Dest <61>").count - 1, 1)
        XCTAssertFalse(bytes.contains("/Dest <62>"))
        XCTAssertEqual(bytes.components(separatedBy: "/Dest <63>").count - 1, 2)
    }

    func testMissingTextLinksDoNotStopTheDriverPositions() throws {
        // The driver positions resolve before any link is marked. Neither an
        // empty name nor one beyond the DVI string limit may stop them.
        let long = String(repeating: "x", count: 65_536)
        for (link, name) in [(#"\href{#}{P}"#, ""), (#"\hyperlink{}{P}"#, ""), (#"\hyperlink{\#(long)}{P}"#, long)] {
            let doc = try compile(#"""
            \setup\noindent \#(link) \hyperlink{a}{Q} \hyperlink{c}{R}
            \newpage\noindent\ptarget{a}B\hypertarget{c}{C}
            """#)
            let runs = doc.pages[0].runs.filter { $0.link != nil }
            XCTAssertEqual(runs.map(\.text), ["P", "Q", "R"])
            XCTAssertEqual(runs.map(\.unresolvedLink), [true, nil, nil])
            XCTAssertEqual(doc.messages.filter { $0.contains("missing destination") },
                           ["Link warning: text link(s) reference 1 missing destination(s). First target: "
                            + (name.isEmpty ? "(empty)" : name)])
            let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
            XCTAssertEqual(bytes.components(separatedBy: "/ANN pdfmark").count - 1, 2)
            XCTAssertNoThrow(try Baren.html(doc))
        }
    }

    func testLongMissingNameIsCopiedOncePerLink() throws {
        // Every glyph of a link is a run that carries the whole name.
        let long = String(repeating: "x", count: 4_096)
        var copies: Set<Int> = []
        for words in [40, 160] {
            let text = Array(repeating: "abcdefgh", count: words).joined(separator: " ")
            let doc = try compile(#"""
            \noindent\hyperlink{\#(long)}{\#(text)} \hyperlink{a}{\#(text)}
            \hyperlink{\#(long)}{P}\hyperlink{K}{Q}\hypertarget{a}{R}
            """#)
            let runs = doc.pages.flatMap(\.runs)
            func marks(_ link: String) -> [Bool?] { runs.filter { $0.link == link }.map(\.unresolvedLink) }
            XCTAssertEqual(marks("#" + long), Array(repeating: true, count: 8 * words + 1))
            XCTAssertEqual(marks("#a"), Array(repeating: nil, count: 8 * words))
            XCTAssertEqual(marks("#K"), [true])
            XCTAssertEqual(doc.messages.filter { $0.contains("missing destination") },
                           ["Link warning: text link(s) reference 2 missing destination(s). First target: " + long])
            var links = try TextLinkLookup(doc)
            for run in runs { XCTAssertEqual(links.isMissing(run.link), run.unresolvedLink == true) }
            XCTAssertEqual(links.missing, [long, "K"])
            // At most one copy for each of the four links.
            XCTAssertLessThanOrEqual(links.copies, 4)
            copies.insert(links.copies)
            // This name equals K as a String, but not as bytes.
            XCTAssertTrue(links.isMissing("#\u{212A}"))
            XCTAssertEqual(links.missing.map { Array($0.utf8) }, [long, "K", "\u{212A}"].map { Array($0.utf8) })
            XCTAssertNoThrow(try doc.classicDVI())
        }
        XCTAssertEqual(copies.count, 1, "The copies must not grow with the glyphs")
    }

    func testAlternatingLongMissingNamesAreReportedOnce() throws {
        let long = String(repeating: "x", count: 4_096)
        let pairs = 200
        let doc = try compile(#"""
        \def\a{\hyperlink{\#(long)a}{P}}\def\b{\hyperlink{\#(long)b}{Q}}\noindent \#(String(repeating: #"\a\b "#, count: pairs))
        """#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), String(repeating: "PQ", count: pairs))
        XCTAssertTrue(runs.allSatisfy { $0.unresolvedLink == true })
        XCTAssertEqual(doc.messages.filter { $0.contains("missing destination") },
                       ["Link warning: text link(s) reference 2 missing destination(s). First target: " + long + "a"])
        var links = try TextLinkLookup(doc)
        for run in runs { XCTAssertTrue(links.isMissing(run.link)) }
        XCTAssertEqual(links.missing, [long + "a", long + "b"])
    }

    func testEmptyTextLinkReachesAnEmptyDriverDestination() throws {
        for link in [#"\href{#}{P}"#, #"\hyperlink{}{P}"#] {
            var doc = try compile(#"\setup\noindent "# + link + #"\newpage\noindent\ptarget{}B"#)
            XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.nameHex), [""])
            XCTAssertEqual(doc.pages[0].runs.map(\.unresolvedLink), [nil])
            XCTAssertFalse(doc.messages.contains { $0.contains("missing destination") })
            let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
            XCTAssertEqual(bytes.components(separatedBy: "/Dest <> /Subtype /Link /ANN pdfmark").count - 1, 1)
            XCTAssertNoThrow(try Baren.html(doc))
            // Only the target of a link may be empty, not a page anchor.
            doc.pages[1].anchors.append(PageAnchor(id: "", xSP: 0, ySP: 0))
            XCTAssertThrowsError(try doc.classicDVI()) {
                XCTAssertTrue(String(describing: $0).contains("invalid navigation string length"))
            }
        }
    }

    func testAdjacentTextLinksToEquivalentNamesKeepTwoAnnotations() throws {
        // Both glyphs share the source position in the macro. U+212A and K
        // are equal as Strings, but name different destinations.
        var doc = try compile(#"""
        \setup\def\both#1{\hyperlink{#1}{P}}\noindent\both{k}\both{K}
        \newpage\noindent\ptarget{K}B\hypertarget{k}{C}
        """#)
        let anchor = try XCTUnwrap(doc.pages[1].anchors.first)
        XCTAssertEqual(anchor.id, "k")
        doc.pages[1].anchors = [PageAnchor(id: "\u{212A}", xSP: anchor.xSP, ySP: anchor.ySP)]
        let old = try XCTUnwrap(doc.pages[0].runs.first)
        var run = GlyphRun(text: old.text, xSP: old.xSP, ySP: old.ySP, sizeSP: old.sizeSP, advanceSP: old.advanceSP,
                           role: old.role, link: "#\u{212A}", source: old.source)
        run.texFont = old.texFont
        run.texSlot = old.texSlot
        doc.pages[0].runs[0] = run
        XCTAssertEqual(doc.pages[0].runs.first?.source, doc.pages[0].runs.last?.source)
        let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertEqual(bytes.components(separatedBy: "/ANN pdfmark").count - 1, 2)
        XCTAssertEqual(bytes.components(separatedBy: "/Dest <4b>").count - 1, 1)
        XCTAssertEqual(bytes.components(separatedBy: "/Dest <e284aa>").count - 1, 2)
    }

    func testLinkRectanglesAreBoundToTheFinalShippedMarkOrder() throws {
        let body = #"""
        \def\link{\special{ps:SDict begin \#(annotation) end}}
        \setup\setbox0=\hbox{\hs A\raise 8pt\hbox{\hr}\link}
        \setbox2=\hbox{\link}
        \noindent\copy0\kern15pt\box0
        \newpage\noindent\ptarget{a}B
        """#
        let doc = try compile(body)
        let links = try XCTUnwrap(doc.dviHyperrefLinks)
        XCTAssertEqual(links.map(\.nameHex), ["61", "61"])
        XCTAssertEqual(links.map(\.page), [1, 1])
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.page), [2])
        XCTAssertLessThan(links[0].rightBP, links[1].leftBP)
        XCTAssertLessThan(links[0].bottomBP, links[0].topBP)
        let dvi = try doc.classicDVI()
        XCTAssertNotNil(dvi.range(of: Data(#"/Dest (\141) cvn H.B /ANN pdfmark"#.utf8)))
        let encoded = try JSONEncoder().encode(doc)
        var copy = try JSONDecoder().decode(PageDocument.self, from: encoded)
        XCTAssertEqual(try copy.classicDVI(), dvi)
        func stagedHTML(_ document: PageDocument) throws -> String {
            var writes = 0
            defer { XCTAssertEqual(writes, 1) }
            return try Baren.buildHTML(document, psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                       bitmapOrigin: .metafont) { data in
                writes += 1
                XCTAssertEqual(data, try Baren.json(document))
            }
        }
        func checkRejected(_ document: PageDocument) {
            var reason: String?
            XCTAssertThrowsError(try document.classicDVI()) { reason = String(describing: $0) }
            XCTAssertThrowsError(try stagedHTML(document)) { XCTAssertEqual(String(describing: $0), reason) }
            XCTAssertThrowsError(try Baren.html(document)) { XCTAssertEqual(String(describing: $0), reason) }
        }
        XCTAssertEqual(try stagedHTML(copy), try Baren.html(copy))
        copy.dviHyperrefLinks = links.reversed()
        checkRejected(copy)
        copy.dviHyperrefLinks = nil
        checkRejected(copy)
        for edit in [("highlight", "X"), ("nameHex", "00")] {
            let json = String(decoding: encoded, as: UTF8.self)
            let before = edit.0 == "highlight" ? "I" : "61"
            let patched = json.replacingOccurrences(of: "\"\(edit.0)\":\"\(before)\"", with: "\"\(edit.0)\":\"\(edit.1)\"")
            XCTAssertNotEqual(json, patched)
            XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(patched.utf8)).classicDVI())
        }
    }

    func testLineEndpointHasIndependentHeightAndDoesNotSetTheView() throws {
        let command = #"[/Subtype /Link/Dest (a) cvn/H /N/Border [0 0 0]BorderArrayPatch/Color [1 0 0] H.B /ANN pdfmark"#
        let doc = try compile(#"\setup\noindent\hs A\special{ps:SDict begin 12 H.L end}\special{ps:SDict begin \#(command) end}\ptarget{a}"#)
        let link = try XCTUnwrap(doc.dviHyperrefLinks?.first)
        XCTAssertEqual(link.topBP - link.bottomBP, 11 * 72 / 72.27, accuracy: 0.002)
        XCTAssertNoThrow(try doc.classicDVI())
        let mark = try XCTUnwrap(doc.pages[0].rules.compactMap { $0.dviHyperref?.annotation }.first)
        XCTAssertEqual(mark.highlight, HDvipsAnnotation.Highlight.none)
        XCTAssertEqual(mark.borderWidth, 0)
        XCTAssertEqual(mark.color, [1, 0, 0])
    }

    func testURIActionSurvivesCopyAndReencodingWithoutAnInternalDestination() throws {
        let uri = "https://example.org/a(b)?x=1"
        let action = "/Action <</Subtype/URI/URI(" + uri + ")>>"
        let mark = annotation.replacingOccurrences(of: "/Dest (a) cvn", with: action)
        XCTAssertNotEqual(mark, annotation)
        let doc = try compile(#"""
        \setup\setbox0=\hbox{\hs A\raise 8pt\hbox{\hr}\special{ps:SDict begin \#(mark) end}}
        \noindent\copy0\kern12pt\box0
        """#)
        let links = try XCTUnwrap(doc.dviHyperrefLinks)
        XCTAssertEqual(links.map(\.uri), [uri, uri])
        XCTAssertEqual(links.map(\.nameHex), ["", ""])
        XCTAssertLessThan(links[0].rightBP, links[1].leftBP)
        XCTAssertEqual(doc.dviHyperrefDestinations, [])
        let dvi = try doc.classicDVI()
        XCTAssertNotNil(dvi.range(of: Data(#"/Action <</Subtype/URI/URI(\150\164\164\160\163\072"#.utf8)))
        let encoded = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: encoded)
        XCTAssertEqual(try decoded.classicDVI(), dvi)
        _ = try Baren.html(decoded)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var altered = try XCTUnwrap(json["dviHyperrefLinks"] as? [[String: Any]])
        altered[0]["uri"] = "https://other.example/"
        json["dviHyperrefLinks"] = altered
        let changed = try JSONDecoder().decode(PageDocument.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertThrowsError(try changed.classicDVI())
        XCTAssertThrowsError(try Baren.html(changed))
    }

    func testOnlyLiteralURIActionIsAccepted() throws {
        let source = SourcePoint(file: "uri.tex", line: 1, column: 7)
        let action = "/Action <</Subtype/URI/URI(https://example.org/)>>"
        let text = "ps:SDict begin " + annotation.replacingOccurrences(of: "/Dest (a) cvn", with: action) + " end"
        for uri in ["https://example.org/a%20b?x=two&b=3#c", "http://localhost:8080/a_~",
                    "mailto:name.test+two@example.org", "HTTPS://EXAMPLE.ORG", "http://example.org/%C3%A9"] {
            let raw = text.replacingOccurrences(of: "https://example.org/", with: uri)
            let item = try XCTUnwrap(DVIHyperrefSpecial.parse(raw, at: source)?.annotation)
            XCTAssertEqual(item.uri, uri)
            XCTAssertEqual(try HDvipsAnnotation.parse(item.payload()), item)
        }
        let escaped = #"ps:SDict begin [/Action <</Subtype/URI/URI(https\072//example.org/\(x\))>>/Subtype /Link/H /I/Color [0 1 1]/Border [0 0 1]BorderArrayPatch H.B /ANN pdfmark end"#
        XCTAssertEqual(try HDvipsAnnotation.parse(escaped)?.uri, "https://example.org/(x)")
        for bad in ["", "file:///a", "javascript:alert(1)", "https://u@host", "https:///missing", "http://:80",
                    "http://0x7f.1", "https://2130706433/", "https://1.2.3.4/", "https://a.0xff/",
                    "https://a:0", "http://a:65536", "mailto:missing", "mailto:a@b?cc=c", "mailto:a..b@c",
                    "http://a/#a b", "https://a/%0d", "https://a/%7F", "https://a/%5C", "https://a/%", "https://a/%+1",
                    "https://a/é", "https://a/" + String(repeating: "b", count: 1025)] {
            XCTAssertFalse(HDvipsAnnotation.acceptsURI(bad), bad)
            let raw = text.replacingOccurrences(of: "https://example.org/", with: bad)
            XCTAssertThrowsError(try DVIHyperrefSpecial.parse(raw, at: source), bad)
        }
        for (from, to) in [("/Subtype/URI", "/Subtype/Launch"), ("/URI(", "/F("), (">>", "/Next 1>>"),
                           (">>", ">> pop"), ("/H /I", "/Dest (x) cvn"), ("/H /I", action)] {
            let raw = text.replacingOccurrences(of: from, with: to)
            XCTAssertNotEqual(raw, text)
            XCTAssertThrowsError(try DVIHyperrefSpecial.parse(raw, at: source), raw)
        }
    }

    func testInvalidLinkFormsAndMissingGeometryDoNotProduceClickableOutput() throws {
        let source = SourcePoint(file: "link.tex", line: 1, column: 7)
        let text = "ps:SDict begin " + annotation + " end"
        let name = "ps:SDict begin [/Dest (/ANN H.B)/View [/XYZ H.V] /DEST pdfmark end"
        XCTAssertEqual(try DVIHyperrefSpecial.parse(name, at: source)?.kind, .destination)
        for (from, to) in [("0 .75 1", "0 1.1 1"), ("0 .75 1", "0 1 0 add"), ("0 0 1", "0 1 1"),
                           ("0 0 1", "0 0 -1"), ("0 0 1", "0 0 1 [2 1]"), ("BorderArrayPatch", "pop"),
                           ("/Link", "/Text"), ("/I", "/Bad"), ("(a)", #"(\000a)"#),
                           ("cvn", "cvn pop"), ("H.B", "H.S H.B"), ("/H /I", "/Dest (b) cvn"),
                           ("pdfmark end", "pdfmark end pop")] {
            let changed = text.replacingOccurrences(of: from, with: to)
            XCTAssertNotEqual(changed, text)
            XCTAssertThrowsError(try DVIHyperrefSpecial.parse(changed, at: source), changed)
        }
        let ann = #"\special{\#(text)}"#
        for source in [#"\setup\noindent X"# + ann, #"\setup\noindent\hs X\hr"# + ann,
                       #"\setup\noindent\ptarget{a}\newpage X"# + ann,
                       #"\setup\noindent\ptarget{a}\newpage X\special{ps:SDict begin 12 H.L end}"# + ann,
                       #"\setup\noindent\hs X\hr"# + ann + #"\setbox0=\hbox{\ptarget{a}}"#] {
            XCTAssertThrowsError(try compile(source))
        }
    }

    func testOutlineTreeAndPageLabelsFollowShippedMaterial() throws {
        let doc = try compile(#"""
        \setup
        \def\entry#1#2#3{\special{ps:SDict begin [/Count #1/Dest (#2) cvn/Title (#3) /OUT pdfmark end}}
        \setbox0=\hbox{\entry{1}{unused}{Dropped}}
        \setbox2=\hbox{\entry{-1}{two}{Parent}\entry{0}{one}{Child}}
        \noindent\copy2\ptarget{one}A
        \special{ps:SDict begin [ {Catalog} <</PageLabels<</Nums[0<</S/r>>1<</S/D /St 12>>]>>>> /PUT pdfmark end}
        \newpage\noindent\box2\ptarget{two}B
        """#)
        let markers = doc.pages.flatMap { $0.rules.compactMap(\.dviHyperref) }
        XCTAssertEqual(markers.compactMap { $0.outline?.count }, [-1, 0, -1, 0])
        XCTAssertEqual(markers.compactMap { $0.outline?.titleHex }, ["506172656e74", "4368696c64", "506172656e74", "4368696c64"])
        let labels = try XCTUnwrap(markers.compactMap(\.pageLabels).first)
        XCTAssertEqual(labels.map(\.index), [0, 1])
        XCTAssertEqual(labels.map(\.style), [.roman, .decimal])
        XCTAssertEqual(labels.map(\.start), [1, 12])
        let dvi = try doc.classicDVI()
        let copy = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(doc))
        XCTAssertEqual(try copy.classicDVI(), dvi)
        XCTAssertNotNil(dvi.range(of: Data(#"/Count -1/Dest (\164\167\157) cvn/Title (\120\141\162\145\156\164)"#.utf8)))
        XCTAssertNotNil(dvi.range(of: Data("/Nums[0<</S/r>>1<</S/D /St 12>>]".utf8)))
    }

    func testATimeoutOrCancellationIsNotReportedAsAMistakeInTheDocument() async throws {
        let point = SourcePoint(file: "main.tex", line: 8, column: 2)
        let payload = "ps:SDict begin [ {Catalog} <</PageLabels<</Nums[0<</S/R>>]>>>> /PUT pdfmark end"
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 1) {
            Thread.sleep(forTimeInterval: 0.01)
            return try DVIHyperrefSpecial.parse(payload, at: point)
        }) { XCTAssertTrue($0 is BarenTimeLimitError, "\($0)") }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try DVIHyperrefSpecial.parse(payload, at: point)
        }
        do {
            _ = try await cancelled.value
            XCTFail("A cancelled job returned a value")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertThrowsError(try DVIHyperrefSpecial.parse(payload.replacingOccurrences(of: "/S/R", with: "/S/Q"), at: point)) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.point, point)
        }
    }

    func testLiteralOutlinesAndLabelsAreRevalidatedAtExport() throws {
        let point = SourcePoint(file: "main.tex", line: 8, column: 2)
        func parse(_ s: String) throws -> DVIHyperrefSpecial {
            try XCTUnwrap(DVIHyperrefSpecial.parse("ps:SDict begin [" + s + " pdfmark end", at: point))
        }
        let utf16 = try parse(#"/Count -0/Dest (a\050b) cvn/Title (\376\377\060\102) /OUT"#)
        XCTAssertEqual(utf16.outline?.nameHex, "612862")
        XCTAssertEqual(utf16.outline?.titleHex, "feff3042")
        for args in ["0<</S/R>>1<</S/A>>2<</S/a>>", "0<</P()>>", #"0<</P(\376\377\000A\000-)/S/D /St 2>>1<</P(1/2)>>"#] {
            let mark = try parse(" {Catalog} <</PageLabels<</Nums[" + args + "]>>>> /PUT")
            var nav = HDvipsNavigationState()
            let text = try XCTUnwrap(nav.emit(mark))
            XCTAssertEqual(try DVIHyperrefSpecial.parse(text, at: point), mark)
        }
        let base = try compile(#"\setup\noindent\special{ps:SDict begin [/Count -0/Dest (a) cvn/Title (A) /OUT pdfmark end}\ptarget{a}X"#)
        let json = String(decoding: try JSONEncoder().encode(base), as: UTF8.self)
        for (field, value) in [(#""titleHex":"41""#, #""titleHex":"feffd844""#),
                               (#""count":0"#, #""count":-9223372036854775808"#),
                               (#""nameHex":"61""#, #""nameHex":"00""#),
                               (#""kind":"outline""#, #""kind":"outline","operand":1"#),
                               (#""kind":"outline""#, #""kind":"outline","pageLabels":[]"#)] {
            let changed = json.replacingOccurrences(of: field, with: value)
            XCTAssertNotEqual(changed, json)
            XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(changed.utf8)).classicDVI())
        }
    }

    func testDecodedPageLabelRangesCannotChangeTheDriverVocabulary() throws {
        let doc = try compile(#"\setup\special{ps:SDict begin [ {Catalog} <</PageLabels<</Nums[0<</S/D>>1<</S/R>>]>>>> /PUT pdfmark end}A\newpage B"#)
        let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(doc))
        let pages = try XCTUnwrap((raw as? [String: Any])?["pages"] as? [[String: Any]])
        let rules = try XCTUnwrap(pages.first?["rules"] as? [[String: Any]])
        let index = try XCTUnwrap(rules.firstIndex { ($0["dviHyperref"] as? [String: Any])?["kind"] as? String == "pageLabels" })
        let first: [String: Any] = ["index": 0, "style": "D", "start": 1]
        let invalid: [[[String: Any]]] = [[], [first, first], [["index": 1, "style": "D", "start": 1]],
            [first, ["index": 2, "style": "D", "start": 1]], [["index": 0, "style": "blank", "start": 2]],
            [["index": 0, "style": "D", "start": 0]], [["index": 0, "style": "D/Bad", "start": 1]],
            [["index": 0, "style": "D", "start": 1, "prefixHex": ""]], [["index": 0, "style": "D", "start": 1, "prefixHex": "01"]]]
        for values in invalid {
            var record = try XCTUnwrap(raw as? [String: Any])
            var edited = pages, rows = rules
            var data = try XCTUnwrap(rows[index]["dviHyperref"] as? [String: Any])
            data["pageLabels"] = values
            rows[index]["dviHyperref"] = data
            edited[0]["rules"] = rows
            record["pages"] = edited
            let encoded = try JSONSerialization.data(withJSONObject: record)
            XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: encoded).classicDVI())
        }
        XCTAssertThrowsError(try HyperrefPositionCommand.parse("ps:SDict begin << /X (H.S) >> end"))
        XCTAssertNil(try HDvipsNavigation.parse("!" + String(repeating: "/OUTPUT", count: 20_000)))
    }

    func testMalformedNavigationAndUnshippedTargetsAreDiagnostics() {
        let valid = "/Count -1/Dest (a) cvn/Title (Root) /OUT"
        for cmd in [valid, "/Count 0/Dest (b) cvn/Title (Missing) /OUT",
                    "/Count 1 add/Dest (a) cvn/Title (X) /OUT", "/Count 0/Dest (a) cvn/Title (X) /OUT pop",
                    "/Count 0/Dest (a) cvn/Title (X)/Action (bad) /OUT"] {
            XCTAssertThrowsError(try compile(#"\setup\noindent\ptarget{a}\special{ps:SDict begin [\#(cmd) pdfmark end}A"#))
        }
        for nums in ["", "1<</S/D>>", "0<</S/d>>", "0<</S/r /St 0>>", "0<</P(X)/St 2>>", "0<</P()/S/D>>",
                     "0<</St 2/S/D>>", "0<</S/D/P(X)>>", "0<</P(X)/St 2/S/D>>",
                     "0<</S/D>>0<</S/R>>", "0<</S/D>>1<</S/R>>", "0<</S/D /Bad 1>>"] {
            XCTAssertThrowsError(try compile(#"\setup\special{ps:SDict begin [ {Catalog} <</PageLabels<</Nums[\#(nums)]>>>> /PUT pdfmark end}A"#))
        }
        let entry = #"\special{ps:SDict begin [ {Catalog} <</PageLabels<</Nums[0<</S/D>>]>>>> /PUT pdfmark end}"#
        XCTAssertThrowsError(try compile(#"\setup"# + entry + entry + "A"))
        // A box that never ships has no page count to compare with.
        func unshipped(_ count: Int) -> String {
            let nums = (0..<count).map { "\($0)<</S/D>>" }.joined()
            return #"\setup\setbox1=\hbox{\special{ps:SDict begin [ {Catalog} <</PageLabels<</Nums["# + nums
                + "]>>>> /PUT pdfmark end}}A"
        }
        XCTAssertNoThrow(try compile(unshipped(4096)))
        XCTAssertThrowsError(try compile(unshipped(4097)))
    }

    func testFormulaDestinationsAreResolvedInTheShippedListOnly() throws {
        let doc = try compile(#"\setup\noindent A$a\mathchoice{\ptarget{omit}}{\ptarget{eq}}{}{}=b$C"#)
        let target = try XCTUnwrap(doc.dviHyperrefDestinations?.first)
        XCTAssertEqual(doc.dviHyperrefDestinations?.count, 1)
        XCTAssertEqual(target.nameHex, "6571")
        let markers = doc.pages[0].rules.filter { $0.dviHyperref?.kind == .start }
        let start = try XCTUnwrap(markers.first)
        XCTAssertEqual(markers.count, 1)
        let a = try XCTUnwrap(doc.pages[0].runs.first { $0.text == "a" })
        let equal = try XCTUnwrap(doc.pages[0].runs.first { $0.text == "=" })
        XCTAssertEqual(start.xSP, a.xSP + a.advanceSP)
        XCTAssertEqual(start.ySP, a.ySP)
        XCTAssertLessThan(start.xSP, equal.xSP)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(doc))
        XCTAssertEqual(try decoded.classicDVI(), try doc.classicDVI())
    }

    func testNestedBoxesRestoreTheCursorBeforeTheNextDestination() throws {
        for material in [
            #"\noindent F\hbox{ii\hbox{iiiiii\ptarget{inner}iiiiii}\ptarget{after}iiii}\ptarget{end}X"#,
            #"\setbox1=\hbox{iiiiii\ptarget{inner}iiiiii}\setbox2=\hbox{ii\copy1\ptarget{after}iiii}\noindent F\box2\ptarget{end}X"#
        ] {
            let doc = try compile(#"\setup"# + material)
            let names = try XCTUnwrap(doc.dviHyperrefDestinations)
            XCTAssertEqual(names.count, 3)
            // The flattened list produces 179.320953 here.
            let after = try XCTUnwrap(names.first { $0.nameHex == "6166746572" })
            XCTAssertEqual(after.xBP, 179.441391)
            XCTAssertEqual(after.yBP, 716.894531)
            let spans = try XCTUnwrap(doc.pages.first?.dviBoxRanges)
            XCTAssertEqual(spans.count, 2)
            XCTAssertLessThan(spans[0].first, spans[1].first)
            XCTAssertGreaterThan(spans[0].last, spans[1].last)
            let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(doc))
            XCTAssertEqual(try decoded.classicDVI(), try doc.classicDVI())
        }
    }

    func testOnlyNestedBoxRemainsAfterUnboxing() throws {
        let doc = try compile(#"\setup\setbox1=\hbox{ii\hbox{iii\ptarget{a}}}\noindent F\unhbox1\ptarget{b}"#)
        XCTAssertEqual(doc.pages.first?.dviBoxRanges, [DVIBoxRange(first: 4, last: 9)])
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.xBP), [154.387787, 154.387787])
        let discarded = try compile(#"\setup\setbox0=\hbox{\ptarget{x}}\noindent X"#)
        XCTAssertEqual(discarded.dviHyperrefDestinations, [])
        _ = try discarded.classicDVI()
    }

    func testColorChangesDoNotSplitBoxesOrPaintTheirPositionMarkers() throws {
        let doc = try compile(#"""
        \setup\noindent X\special{color push rgb 0 0 1}%
        \hbox{ii\special{color push rgb 1 0 0}i\special{color pop}iii\ptarget{test}i}%
        \special{color pop}\ptarget{outer}X
        """#)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(page.dviBoxRanges?.count, 1)
        XCTAssertEqual(page.runs.map(\.fillRGB), [nil, 255, 255, 0xff0000, 255, 255, 255, 255, nil])
        XCTAssertTrue(page.rules.allSatisfy { $0.fillRGB == nil })
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.xBP), [160.89209, 158.12175])
        _ = try doc.classicDVI()
    }

    func testParagraphFormulaAndVerticalMarkersFollowShipoutAcrossModes() throws {
        let doc = try compile(#"""
        \setup\setbox0=\vbox{\ptarget{X}\hbox{discard}}
        \setbox0=\vbox{\ptarget{C}\hbox{tail}}
        \setbox1=\hbox{$x\ptarget{B}$}
        \noindent A\ptarget{A}\box1\par\newpage\box0
        """#)
        let markers = doc.pages.map { page in
            page.rules.compactMap(\.dviHyperref).filter { $0.kind == .destination }.compactMap(\.nameHex)
        }
        XCTAssertEqual(markers, [["41", "42"], ["43"]])
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.page), [1, 1, 2])
        XCTAssertNoThrow(try doc.classicDVI())
    }

    func testRepeatedMathDestinationUsesTheLastShippedCopy() throws {
        let doc = try compile(#"\setup\setbox0=\hbox{$x\ptarget{eq}$}\noindent\copy0\newpage\noindent\box0"#)
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.page), [2])
        for page in doc.pages {
            XCTAssertEqual(page.rules.filter { $0.dviHyperref?.kind == .destination }.count, 1)
        }
    }

    func testOnlyShippedInstructionsCountAndTheLastByteNameWins() throws {
        let doc = try compile(#"""
        \setbox0=\hbox{\ptarget{discard}}\setbox0=\hbox{\ptarget{used}X}
        \noindent\copy0\newpage\noindent\kern40pt\copy0\box0\setup
        """#)
        let values = try XCTUnwrap(doc.dviHyperrefDestinations)
        XCTAssertEqual(values.map(\.nameHex), ["75736564"])
        XCTAssertEqual(values.first?.page, 2)
        let specials = doc.pages.flatMap { $0.rules.compactMap(\.dviHyperref) }
        XCTAssertEqual(specials.filter { $0.kind == .destination }.count, 3)
        XCTAssertEqual(specials.filter { $0.kind == .prolog }.count, 1)
        XCTAssertTrue(specials.allSatisfy { $0.source.file == "main.tex" })
        let empty = try compile(#"\setbox0=\hbox{\setup\ptarget{x}}\noindent X"#)
        XCTAssertNil(empty.dviHyperrefDestinations)
        XCTAssertNil(empty.dviHyperrefDefaultA4)
        XCTAssertNil(empty.pages.first?.dviBoxRanges)
    }

    func testVerticalSplitAndUnboxingPreservePhysicalOrder() throws {
        let doc = try compile(#"""
        \setup\setbox0=\vbox{\hbox{A\ptarget{first}}\penalty-10000\ptarget{second}\hbox{B\ptarget{third}}}
        \setbox1=\vsplit0 to 16pt\box1\newpage\unvbox0\ptarget{after}Z
        """#)
        XCTAssertEqual(doc.pages.count, 2)
        let values = try XCTUnwrap(doc.dviHyperrefDestinations)
        XCTAssertEqual(values.map(\.page), [2, 1, 2, 2])
        let last = try XCTUnwrap(doc.pages.last)
        let b = try XCTUnwrap(last.runs.first { $0.text == "B" })
        let z = try XCTUnwrap(last.runs.first { $0.text == "Z" })
        XCTAssertEqual(z.ySP - b.ySP, 786_432)
        XCTAssertNoThrow(try doc.classicDVI())
    }

    func testReaderMapsAbsolutePositionsBeforeResolvingTheDriver() throws {
        var horizontal = Set<Double>()
        for scale in [80, 137, 200] {
            let frame = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                marginsMM: .init(top: 6.25, right: 8.5, bottom: 9.75, left: 7.125), textScalePercent: scale)
            let doc = try compile(#"\setup\noindent A\kern10pt\ptarget{point}B"#, layout: frame)
            let value = try XCTUnwrap(doc.dviHyperrefDestinations?.first)
            XCTAssertEqual(value.nameHex, "706f696e74")
            XCTAssertNil(doc.dviHyperrefDefaultA4)
            let rules = try XCTUnwrap(doc.pages.first?.rules)
            XCTAssertEqual(rules.compactMap(\.dviHyperref).first { $0.kind == .anchor }?.operand, 12)
            horizontal.insert(value.xBP)
            XCTAssertNoThrow(try doc.classicDVI())
        }
        XCTAssertEqual(horizontal.count, 3)
    }

    func testInvalidLifetimesUnsupportedEffectsAndProfilesStop() throws {
        for input in [#"\setbox0=\hbox{\setup}\noindent X\ptarget{unshipped}"#,
                      #"\setup\noindent X\hs\dest{missing}"#,
                      #"\setup\noindent X\hs\newpage Y\ha\dest{cross}"#,
                      #"\setup\noindent X\hs\special{ps:SDict begin 12 H.L end}\dest{missingview}"#,
                      #"\setup\noindent X\special{ps:SDict begin [/View [/Fit]/Dest (x) cvn /DEST pdfmark end}"#,
                      #"\setup\hbox to 30pt{\leaders\hbox{\ptarget{x}X}\hfil}"#,
                      #"\setup\hbox to 30pt{\leaders\hbox{$\ptarget{x}X$}\hfil}"#,
                      #"\setup\vbox to 30pt{\leaders\hbox{$\ptarget{x}X$}\vfil}"#,
                      #"\setup\vbox to 30pt{\leaders\hbox{\ptarget{x}X}\vfil}"#] {
            XCTAssertThrowsError(try compile(input), input)
        }
        for profile in [BarenEngineProfile.standard, .pdfTeX] {
            XCTAssertThrowsError(try compile(#"\setup\noindent X\ptarget{x}"#, profile: profile))
        }
    }
}
