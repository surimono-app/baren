import Foundation
import XCTest
@testable import BarenCore

final class PDFUnicodeGenerationMetadataTests: XCTestCase {
    private func compile(_ setup: String, body: String = "A", reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = "\\documentclass{baren}\n" + setup + "\n\\begin{document}" + body + "\\end{document}"
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                 fontProfile: .computerModern, readerLayout: reader)
    }

    func testFinalRawValueAndDefaultOmissionSurviveJSON() throws {
        for value in [-1, 0, 1, 2] {
            let document = try compile("\\pdfgentounicode=" + String(value))
            XCTAssertEqual(document.pdfGenerateUnicode, value == 1 ? nil : Int64(value))
            let encoded = try Baren.json(document)
            let roundTrip = try JSONDecoder().decode(PageDocument.self, from: encoded)
            XCTAssertEqual(roundTrip.pdfGenerateUnicode, document.pdfGenerateUnicode)
            XCTAssertEqual(String(decoding: encoded, as: UTF8.self).contains("pdfGenerateUnicode"), value != 1)
        }
        XCTAssertNil(try compile("").pdfGenerateUnicode)
    }

    func testLegacyDocumentsDecodeWithoutGenerationMetadata() throws {
        let legacy = Data(#"{"inputs":[],"messages":[],"pages":[],"producer":"legacy","units":"sp","version":1}"#.utf8)
        let document = try JSONDecoder().decode(PageDocument.self, from: legacy)
        XCTAssertNil(document.pdfGenerateUnicode)
        XCTAssertEqual(try Baren.json(document), legacy)
    }

    func testFinalValueAfterPagesAndGroupRestorationIsPublished() throws {
        XCTAssertNil(try compile(#"\pdfgentounicode=0"#, body: #"A\newpage\pdfgentounicode=1 B"#).pdfGenerateUnicode)
        let disabled = try compile(#"\pdfgentounicode=1"#, body: #"A\newpage\pdfgentounicode=0 B"#)
        XCTAssertEqual(disabled.pages.count, 2)
        XCTAssertEqual(disabled.pdfGenerateUnicode, 0)
        XCTAssertNil(try compile("", body: #"{\pdfgentounicode=0 A\newpage}B"#).pdfGenerateUnicode)
        XCTAssertEqual(try compile(#"\pdfgentounicode=0"#, body: #"{\pdfgentounicode=1 A\newpage}B"#).pdfGenerateUnicode, 0)
    }

    func testReaderLayoutAndMediaTransformsPreserveFlagWithoutChangingDrawing() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                      marginsMM: .init(top: 12, right: 10, bottom: 15, left: 12.5),
                                      textScalePercent: 137)
        for layout in [nil, reader] {
            let plain = try compile("", reader: layout)
            var disabled = try compile(#"\pdfgentounicode=0"#, reader: layout)
            XCTAssertEqual(disabled.pdfGenerateUnicode, 0)
            XCTAssertEqual(try disabled.classicDVI(), try plain.classicDVI())
            disabled.pdfGenerateUnicode = nil
            XCTAssertEqual(try Baren.json(disabled), try Baren.json(plain))
        }
    }

    func testFinalAuxiliaryReplayPublishesItsFinalFlag() throws {
        let source = #"""
        \documentclass{baren}
        \pdfgentounicode=1
        \begin{document}\makeatletter
        \@starttoc{toc}
        \immediate\write\@auxout{\string\pdfgentounicode=0}
        \makeatother A\end{document}
        """#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.auxiliary.status, .stable)
        XCTAssertEqual(output.document.pdfGenerateUnicode, 0)
    }

    func testFailedAuxiliaryReplayDoesNotPublishPartialFlag() throws {
        let job = EngineJob(project: .memory(["main.tex": .text("")]))
        job.io.entry = "main.tex"
        job.refs.initialLists = ["main.toc": ""]
        job.io.files["main.aux"] = #"\pdfgentounicode=0\undefinedAuxiliaryCommand"#
        job.state.pdfIntegerParameters.generateUnicode = 2
        XCTAssertThrowsError(try job.finishContents())
        XCTAssertEqual(job.state.pdfIntegerParameters.generateUnicode, 2)
    }

    func testPassLimitWarningDoesNotDiscardFlag() throws {
        let source = #"\documentclass{baren}\pdfgentounicode=2\begin{document}\pageref{target}\label{target}A\end{document}"#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], maxPasses: 1)
        XCTAssertEqual(output.auxiliary.status, .passLimit)
        XCTAssertEqual(output.document.pdfGenerateUnicode, 2)
    }

    func testFrozenOriginalFinalGenerationValuesReachEveryCompletedDocument() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/pdf-unicode-generation")
        let data = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("portable-expected.json"))) as! [String: Any]
        for (name, record) in data["cases"] as! [String: [String: Any]] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("portable").appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
            let output = try Baren.compile(entry: name, files: [name: source], fontProfile: .computerModern)
            let expected = (record["finalGenerateUnicode"] as! NSNumber).int64Value
            XCTAssertEqual(output.pdfGenerateUnicode ?? 1, expected, name)
            XCTAssertEqual(output.pages.count, record["pageCount"] as! Int, name)
            XCTAssertEqual(output.messages.filter { $0.hasPrefix("BAREN-GEN-") }, record["trace"] as! [String], name)
        }
    }
}
