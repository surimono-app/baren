import Foundation
import XCTest
@testable import BarenCore

final class PDFPageLabelTests: XCTestCase {
    private func compile(_ setup: String, _ body: String = #"A\newpage B"#, files: [String: String] = [:],
                         profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let text = "\\documentclass{probe}\n" + setup + "\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: files.merging(["main.tex": text, "probe.cls": ""]) { $1 },
                                        fontProfile: profile == .dvi ? .computerModern : .bundled, engineProfile: profile).document
    }

    private func ending(_ nums: String) -> String {
        #"\AtEndDocument{\pdfcatalog{/PageLabels<</Nums["# + nums + "]>>}}"
    }

    // The declarations are hyperref 7.01's, read back from pdfTeX 1.40.29 files.
    func testCatalogKeepsTheRangesThatHyperrefWrites() throws {
        typealias Label = PDFPageLabel
        let cases: [(String, [Label])] = [
            ("0<</S/D>>1<</S/D>>", [Label(index: 0, style: .decimal, start: 1), Label(index: 1, style: .decimal, start: 1)]),
            ("0<</S/r>>1<</S/D>>", [Label(index: 0, style: .roman, start: 1), Label(index: 1, style: .decimal, start: 1)]),
            ("0<</P()>>1<</S/D>>", [Label(index: 0, style: .prefixOnly, start: 1), Label(index: 1, style: .decimal, start: 1)]),
            ("0<</S/D /St 4>>", [Label(index: 0, style: .decimal, start: 4)]),
            (#"0<</P(\string\376\string\377\string\000A\string\000-)/S/A /St 2>>"#,
             [Label(index: 0, style: .upperAlpha, start: 2, prefixHex: "feff0041002d")]),
            ("0<</P(1/2)>>1<</P(2/2)>>", [Label(index: 0, style: .prefixOnly, start: 1, prefixHex: "312f32"),
                                          Label(index: 1, style: .prefixOnly, start: 1, prefixHex: "322f32")]),
            ("0 << /St 3 /S /R >> 1 << /S /a >>", [Label(index: 0, style: .upperRoman, start: 3),
                                                   Label(index: 1, style: .alpha, start: 1)]),
        ]
        for (nums, expected) in cases {
            let doc = try compile(ending(nums))
            XCTAssertEqual(doc.pdfPageLabels, expected, nums)
            XCTAssertNil(doc.documentView)
            let copy = try JSONDecoder().decode(PageDocument.self, from: Baren.json(doc))
            XCTAssertEqual(copy.pdfPageLabels, expected, nums)
            XCTAssertTrue(try Baren.html(doc).contains(#""pdfPageLabels":["#))
            XCTAssertThrowsError(try doc.classicDVI()) {
                XCTAssertTrue(String(describing: $0).contains("page labels"), "\($0)")
            }
        }
    }

    func testLabelsApplyImmediatelyAndOnceInEveryPass() throws {
        let box = try compile("", #"\setbox1=\hbox{\pdfcatalog{/PageLabels<</Nums[0<</S/r>>]>>}}A"#)
        XCTAssertEqual(box.pdfPageLabels?.map(\.style), [.roman])
        let preamble = #"\def\kind{r}\pdfcatalog{/PageMode/UseNone/PageLabels<</Nums[0<</S/\kind>>]>>/Lang(en)}openaction goto page 2{/Fit}"#
        let doc = try compile(preamble, #"See \ref{end}\newpage B\label{end}"#)
        XCTAssertEqual(doc.pdfPageLabels, [PDFPageLabel(index: 0, style: .roman, start: 1)])
        XCTAssertEqual(doc.documentView, DocumentView(pageMode: .useNone,
            destination: .init(page: 2, kind: .fit, parameters: []), language: "en"))
    }

    func testPageLabelsAreOnlyReadWhereTheCatalogExpectsAKey() throws {
        let entry = "/PageLabels<</Nums[0<</S/D>>]>>"
        for text in ["/PageMode" + entry + "/UseNone", "/Lang" + entry + "(en)", "/ViewerPreferences" + entry
                        + "<</DisplayDocTitle true>>", "/ViewerPreferences<<" + entry + "/DisplayDocTitle true>>",
                     "/ViewerPreferences<</DisplayDocTitle" + entry + " true>>", "/PageMode" + entry, "/F" + entry + "1"] {
            XCTAssertThrowsError(try compile(#"\pdfcatalog{"# + text + "}"), text)
        }
        let object = #"\immediate\pdfobj stream attr{/Type/Metadata/Subtype/XML}{<x/>}"#
        for text in [#"/Metadata "# + entry + #"\the\pdflastobj\space 0 R"#, #"/Metadata \the\pdflastobj "# + entry + " 0 R",
                     #"/Metadata \the\pdflastobj\space 0 "# + entry + "R"] {
            XCTAssertThrowsError(try compile(object + #"\pdfcatalog{"# + text + "}"), text)
        }
        for text in [entry + "/PageMode/UseNone/Lang(en)", "/PageMode/UseNone" + entry + "/Lang(en)",
                     "/PageMode/UseNone/Lang(en)" + entry] {
            let doc = try compile(#"\pdfcatalog{"# + text + "}")
            XCTAssertEqual(doc.pdfPageLabels?.count, 1, text)
            XCTAssertEqual(doc.documentView, DocumentView(pageMode: .useNone, language: "en"), text)
        }
    }

    func testPrefixKeepsTheBytesOfThePDFString() throws {
        let octal = try compile(ending(#"0<</P(\string\376\string\377\string\000A\string\0005)/S/D>>"#))
        XCTAssertEqual(octal.pdfPageLabels?.first?.prefixHex, "feff00410035")
        for raw in [#"\pdfunescapehex{FEFF00410035}"#, #"\pdfunescapehex{FEFF}\string\000A\pdfunescapehex{0035}"#] {
            XCTAssertEqual(try compile(ending("0<</P(" + raw + ")/S/D>>")).pdfPageLabels, octal.pdfPageLabels)
        }
        // A UTF-8 character of the source is its bytes, which are not PDF text.
        XCTAssertThrowsError(try compile(ending("0<</P(\u{e9})>>")))
    }

    func testPrefixCanHoldDelimitersOfPDFSyntax() throws {
        let doc = try compile(ending(#"0<</P(/PageLabels \string\(<<x>>[\string\)\pdfunescapehex{25})/S/D>>"#))
        XCTAssertEqual(doc.pdfPageLabels?.first?.prefixHex,
                       "/PageLabels (<<x>>[)%".utf8.map { String($0, radix: 16) }.joined())
    }

    func testDriverPrefixStopsAtARawByte() throws {
        func compiled(_ prefix: String) throws -> PageDocument {
            try compile("", #"\special{"# + DVIHyperrefSpecial.prolog
                + #"}\special{ps:SDict begin [ {Catalog} <</PageLabels<</Nums[0<</P("# + prefix
                + #")/S/D>>]>>>> /PUT pdfmark end}A"#, profile: .dvi)
        }
        XCTAssertNoThrow(try compiled(#"\string\376\string\377\string\000A"#))
        for raw in [#"\pdfunescapehex{FEFF0041}"#, #"\string\376\string\377\pdfunescapehex{C3A9}"#] {
            XCTAssertThrowsError(try compiled(raw)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported raw byte in hdvips page labels"), "\($0)")
            }
        }
    }

    func testDriverRecordChecksItsRowsWhenDecoding() throws {
        func record(_ row: String) -> Data {
            Data((#"{"kind":"pageLabels","source":{"file":"main.tex","line":1,"column":1},"pageLabels":["# + row + "]}").utf8)
        }
        let blank = try JSONDecoder().decode(DVIHyperrefSpecial.self, from: record(#"{"index":0,"style":"blank","start":1}"#))
        XCTAssertEqual(blank.pageLabels, [PDFPageLabel(index: 0, style: .prefixOnly, start: 1)])
        let later = try JSONDecoder().decode(DVIHyperrefSpecial.self, from: record(#"{"index":0,"style":"D","start":1,"kids":1}"#))
        XCTAssertEqual(later.pageLabels, [PDFPageLabel(index: 0, style: .decimal, start: 1)])
        for row in [#"{"index":0,"style":"D","start":0}"#, #"{"index":0,"style":"blank","start":2}"#,
                    #"{"index":0,"style":"D","start":1,"prefixHex":"01"}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(DVIHyperrefSpecial.self, from: record(row)), row)
        }
    }

    func testDriverPayloadAcceptsItsLastByte() throws {
        func payload(_ size: Int, _ start: Int) throws -> String? {
            let long = String(repeating: "78", count: 1000)
            var rows = (0..<32).map { PDFPageLabel(index: $0, style: .prefixOnly, start: 1, prefixHex: long) }
            rows.append(PDFPageLabel(index: 32, style: .decimal, start: start, prefixHex: String(repeating: "78", count: size)))
            let source = #"{"kind":"pageLabels","source":{"file":"main.tex","line":1,"column":1},"pageLabels":"#
            let record = Data(source.utf8) + (try JSONEncoder().encode(rows)) + Data("}".utf8)
            var state = HDvipsNavigationState()
            return try state.emit(JSONDecoder().decode(DVIHyperrefSpecial.self, from: record))
        }
        // One byte of a prefix takes four octal characters, one digit takes one.
        let room = 131_072 - (try XCTUnwrap(payload(1, 10)).utf8.count)
        let size = 1 + room / 4, digits = [10, 100, 1000, 10_000, 100_000]
        XCTAssertEqual(try payload(size, digits[room % 4])?.utf8.count, 131_072)
        XCTAssertThrowsError(try payload(size, digits[room % 4 + 1]))
    }

    func testLabelsOfTheAuxiliaryFilesFollowTheReturnedPass() throws {
        func catalog(_ style: String) -> String { #"\pdfcatalog{/PageLabels<</Nums[0<</S/"# + style + ">>]>>}" }
        func write(_ text: String) -> String {
            #"\makeatletter\immediate\write\@auxout{"# + text + #"}\makeatother "#
        }
        let atEnd = #"\AtEndDocument{\gdef\ending{}}"#
        let late = write(#"\string\ifdefined\string\ending\string"# + catalog("r") + #"\string\fi"#)
        XCTAssertEqual(try compile(atEnd, late + "A").pdfPageLabels?.map(\.style), [.roman])
        XCTAssertThrowsError(try compile(atEnd + catalog("D"), late + "A")) {
            XCTAssertTrue(String(describing: $0).contains("duplicate PDF catalog entry"), "\($0)")
        }
        // The first pass has no saved value yet. The second is returned.
        let save = write(#"\string\gdef\string\saved{}"#)
        XCTAssertNil(try compile("", save + #"\ifdefined\saved\else"# + catalog("r") + #"\fi A"#).pdfPageLabels)
        XCTAssertEqual(try compile("", save + #"\ifdefined\saved"# + catalog("r") + #"\fi A"#).pdfPageLabels?.count, 1)

        let part = try compile("", #"\include{part}B"#, files: ["part.tex": catalog("a") + "A"])
        XCTAssertEqual(part.pdfPageLabels?.map(\.style), [.alpha])
        let list = #"\makeatletter\@starttoc{toc}\makeatother\addtocontents{toc}{\string"# + catalog("A") + "}A"
        XCTAssertEqual(try compile("", list).pdfPageLabels?.map(\.style), [.upperAlpha])
    }

    func testDecodingAndExportFollowTheSharedTable() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/pdf-page-labels/cases.json")
        let table = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let base = try compile("", #"A\newpage B\newpage C"#)
        XCTAssertEqual(base.pages.count, table["pages"] as? Int)
        let record = try XCTUnwrap(JSONSerialization.jsonObject(with: Baren.json(base)) as? [String: Any])
        func decode(_ rows: Any) throws -> PageDocument {
            var record = record
            record["pdfPageLabels"] = rows
            return try JSONDecoder().decode(PageDocument.self, from: JSONSerialization.data(withJSONObject: record))
        }
        for rows in try XCTUnwrap(table["accept"] as? [Any]) {
            let doc = try decode(rows)
            XCTAssertNoThrow(try Baren.html(doc))
            let back = try XCTUnwrap(JSONSerialization.jsonObject(with: Baren.json(doc)) as? [String: Any])
            XCTAssertEqual(back["pdfPageLabels"] as? NSArray, rows as? NSArray)
        }
        // A field of a later version is dropped. The rest of the row still counts.
        let later = try XCTUnwrap(table["unknownFields"] as? [Any])
        XCTAssertFalse(later.isEmpty)
        for rows in later {
            let doc = try decode(rows)
            XCTAssertNoThrow(try Baren.html(doc))
            let back = try XCTUnwrap(JSONSerialization.jsonObject(with: Baren.json(doc)) as? [String: Any])
            XCTAssertEqual(back["pdfPageLabels"] as? NSArray, [["index": 0, "style": "D", "start": 1]] as NSArray)
        }
        let malformed = try XCTUnwrap(table["rejectDecoding"] as? [Any])
        XCTAssertGreaterThan(malformed.count, 30)
        for rows in malformed { XCTAssertThrowsError(try decode(rows), "\(String(describing: rows).prefix(200))") }
        // Each row is well formed. Only the whole document is wrong.
        for rows in try XCTUnwrap(table["rejectExport"] as? [Any]) {
            let doc = try decode(rows)
            XCTAssertThrowsError(try Baren.html(doc), "\(rows)")
            XCTAssertThrowsError(try Baren.json(doc), "\(rows)")
        }
        XCTAssertNil(try decode(NSNull()).pdfPageLabels)

        var mixed = base
        mixed.pdfPageLabels = [PDFPageLabel(index: 0, style: .decimal, start: 1)]
        XCTAssertNoThrow(try Baren.json(mixed))
        mixed.dviHyperrefDestinations = []
        XCTAssertThrowsError(try Baren.json(mixed))
        mixed.dviHyperrefDestinations = nil
        mixed.dviHyperrefLinks = []
        XCTAssertThrowsError(try Baren.json(mixed))
        var driver = try compile("", #"\special{"# + DVIHyperrefSpecial.prolog + "}A", profile: .dvi)
        XCTAssertNoThrow(try Baren.html(driver))
        driver.pdfPageLabels = [PDFPageLabel(index: 0, style: .decimal, start: 1)]
        XCTAssertThrowsError(try Baren.html(driver))
    }

    func testDocumentsWithoutLabelsOmitTheField() throws {
        for setup in ["", #"\pdfcatalog{/PageMode/UseNone}"#] {
            let doc = try compile(setup)
            XCTAssertNil(doc.pdfPageLabels)
            XCTAssertFalse(String(decoding: try Baren.json(doc), as: UTF8.self).contains("pdfPageLabels"))
        }
    }

    func testUnrepresentedOrRepeatedDeclarationsStillStop() {
        for nums in ["", "1<</S/D>>", "0<<>>", "0<</S/d>>", "0<</S/DD>>", "0<</S(D)>>", "0<</S/D /St 0>>",
                     "0<</S/D /St -1>>", "0<</S/D /St 2147483648>>", "0<</S/D /St 1.5>>", "0<</St 2>>",
                     "0<</P(A)/St 2>>", "0<</P()/S/D>>", "0<</S/D/S/D>>", "0<</P(A)/P(B)>>", "0<</S/D/St 1/St 1>>",
                     "0<</S/D/Type/PageLabel>>", "0<</S/D>>0<</S/r>>", "0<</S/D>>2<</S/r>>1<</S/D>>",
                     "0<</S/D>>2<</S/r>>", "-0<</S/D>>", "0 1 0 R", "0<</P(\\string\\001)>>", "0<</P/A>>",
                     "0<</P<41>/S/D>>", "0<</S/D"] {
            XCTAssertThrowsError(try compile(ending(nums)), nums)
        }
        for entry in ["/PageLabels 1 0 R", "/PageLabels<<>>", "/PageLabels<</Kids[1 0 R]>>",
                      "/PageLabels<</Nums[0<</S/D>>]/Limits[0 0]>>", "/PageLabels<</Nums[0<</S/D>>]",
                      "/PageLabels", "/Names<</PageLabels<</Nums[0<</S/D>>]>>>>", "/PageLabels<</Nums[0<</S/D>>]>>/F 1",
                      "/PageLabels<</Nums[0<</S/D>>]>>/PageLabels<</Nums[0<</S/D>>]>>"] {
            XCTAssertThrowsError(try compile(#"\pdfcatalog{"# + entry + "}"), entry)
        }
        let once = #"\pdfcatalog{/PageLabels<</Nums[0<</S/D>>]>>}"#
        XCTAssertThrowsError(try compile(once + once)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate PDF catalog entry"), "\($0)")
        }
        XCTAssertThrowsError(try compile(ending("0<</S/D>>2<</S/r>>"))) {
            XCTAssertTrue(String(describing: $0).contains("missing physical page"), "\($0)")
        }
    }

    func testFiniteLimitsAcceptTheirLastValue() throws {
        func read(_ nums: String) throws -> [PDFPageLabel]? {
            try PDFPageLabel.take(from: Array(("/PageLabels<</Nums[" + nums + "]>>").utf8))?.labels
        }
        let rows = (0..<4096).map { "\($0)<</P(\($0 + 1)/4096)>>" }
        XCTAssertEqual(try read(rows.joined())?.last?.prefixHex, "343039362f34303936")
        XCTAssertThrowsError(try read(rows.joined() + "4096<</S/D>>"))
        XCTAssertThrowsError(try read("0<</S/D>>65535<</S/D>>"))
        XCTAssertEqual(try read("0<</S/D /St 2147483647>>")?.first?.start, 2_147_483_647)
        XCTAssertEqual(try read("00000000000<</S/D /St 00000000002>>")?.first?.start, 2)
        XCTAssertThrowsError(try read("000000000000<</S/D>>"))

        let long = String(repeating: "x", count: 1024)
        XCTAssertEqual(try read("0<</P(" + long + ")>>")?.first?.prefixHex?.count, 2048)
        XCTAssertThrowsError(try read("0<</P(" + long + "x)>>"))
        let wide = (0..<1024).map { "\($0)<</P(" + long + ")>>" }.joined()
        XCTAssertEqual(try read(wide)?.count, 1024)
        XCTAssertThrowsError(try read(wide + "1024<</P(x)>>"))
    }

    func testDriverPayloadLimitCountsTheOctalSpelling() throws {
        func compiled(_ count: Int) throws -> PageDocument {
            let nums = (0..<count).map { "\($0)<</P(" + String(repeating: "x", count: 1000) + ")>>" }.joined()
            let pages = Array(repeating: "A", count: count).joined(separator: #"\newpage "#)
            return try compile("", #"\special{"# + DVIHyperrefSpecial.prolog
                + #"}\special{ps:SDict begin [ {Catalog} <</PageLabels<</Nums["# + nums + "]>>>> /PUT pdfmark end}" + pages,
                profile: .dvi)
        }
        XCTAssertNoThrow(try compiled(32).classicDVI())
        XCTAssertThrowsError(try compiled(33)) {
            XCTAssertTrue(String(describing: $0).contains("Excessive hdvips navigation payload"), "\($0)")
        }
    }

    func testBothDriversReadTheSameDeclaration() throws {
        let nums = #"0<</P(\string\376\string\377\string\000A\string\000-)/S/D /St 3>>1<</P()>>"#
        let direct = try compile(ending(nums))
        let special = #"\special{"# + DVIHyperrefSpecial.prolog + #"}\special{ps:SDict begin [ {Catalog} <</PageLabels<</Nums["#
            + nums + "]>>>> /PUT pdfmark end}"
        let driver = try compile("", special + #"A\newpage B"#, profile: .dvi)
        let labels = driver.pages.flatMap { $0.rules.compactMap { $0.dviHyperref?.pageLabels } }
        XCTAssertEqual(labels.first, direct.pdfPageLabels)
        XCTAssertNil(driver.pdfPageLabels)
    }
}
