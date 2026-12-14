import Foundation
import XCTest
@testable import BarenCore

final class PDFFileInformationTests: XCTestCase {
    private func run(_ commands: String, _ assets: [String: Data] = [:],
                     profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let text = #"\documentclass{baren}\begin{document}"# + "\n" + commands + "\n" + #"A\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": text], byteFiles: assets,
                                        engineProfile: profile).document
    }

    func testSizeUsesActualBytesAndDistinguishesMissingFromZero() throws {
        let assets = ["blob.bin": Data([0, 128, 191, 255, 13, 10]), "empty.bin": Data(),
                      "bom.txt": Data([239, 187, 191, 65]), "slug.txt": Data("橋".utf8)]
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi] {
            let doc = try run(#"""
            \def\n{blob}\def\e{bin}\let\sz\pdffilesize
            \edef\amount{\sz{\n.\e}}
            \ifnum\amount=6 \typeout{PROBE=yes}\fi
            \typeout{PROBE=[\pdffilesize{empty.bin}][\pdffilesize{absent.bin}][\pdffilesize{}]}
            \typeout{PROBE=[\pdffilesize{bom.txt}][\pdffilesize{slug.txt}]}
            \def\pdffilesize#1{changed}
            \typeout{PROBE=[\sz{blob.bin}][\pdffilesize{ignored}]}
            """#, assets, profile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE=") },
                           ["PROBE=yes", "PROBE=[0][][]", "PROBE=[4][3]", "PROBE=[6][changed]"])
            XCTAssertEqual(doc.inputs.filter { $0 == "blob.bin" }.count, 1)
            XCTAssertFalse(doc.inputs.contains("absent.bin"))
        }
    }

    func testExpandedNameFollowsTeXSearchOrderAndKeepsSpaces() throws {
        let assets = ["pic.png": Data([1]), "pic.png.tex": Data([2, 3]), "two words.bin": Data([1, 2, 3]),
                      "sub/a_b": Data([1, 2, 3, 4]), "foo.cls": Data([1]), "foo.cls.tex": Data([1, 2])]
        let doc = try run(#"""
        \def\name{two words.bin}
        \typeout{PROBE=[\pdffilesize{pic.png}][\pdffilesize{foo.cls}][\pdffilesize{./sub/a_b}]}
        \typeout{PROBE=[\pdffilesize{"\name"}][\pdffilesize{two words.bin}]}
        \typeout{PROBE=[\pdffilesize{ two words.bin}][\pdffilesize{two words.bin }]}
        \typeout{PROBE=[\pdffilesize{{pic.png}}][\pdffilesize{two "words".bin}]}
        """#, assets)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE=") },
                       ["PROBE=[2][1][4]", "PROBE=[3][3]", "PROBE=[][]", "PROBE=[][3]"])
        XCTAssertTrue(doc.inputs.contains("pic.png.tex"))
        XCTAssertFalse(doc.inputs.contains("pic.png"))
    }

    func testSizeInNumberScannerAndJapaneseProfiles() throws {
        let assets = ["data.bin": Data([1, 2])]
        let doc = try run(#"""
        \ifnum\pdffilesize{data.bin}=2 \typeout{PROBE=number}\fi
        \typeout{PROBE=[\pdffilesize\relax{data.bin}]}
        \let\open\bgroup
        \edef\m{\pdffilesize\open data.bin}}
        \typeout{PROBE=\m}
        """#, assets)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE=") },
                       ["PROBE=number", "PROBE=[2]", "PROBE=2"])
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            let other = try run(#"\ifdefined\pdffilesize\else\typeout{PROBE=undefined}\fi"#, assets, profile: profile)
            XCTAssertTrue(other.messages.contains("PROBE=undefined"))
        }
    }

    func testNamesKeepUTF8ByteSpelling() throws {
        let assets = ["橋.bin": Data([1, 2]), "é.bin": Data([3])]
        let doc = try run(#"""
        \typeout{PROBE=[\pdffilesize{橋.bin}]}
        \typeout{PROBE=[\pdffilesize{é.bin}]}
        """#, assets)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE=") }, ["PROBE=[2]", "PROBE=[1]"])
    }

    func testSizeAtPathLimitStillFindsRawName() throws {
        let name = String(repeating: "a", count: 1024)
        let doc = try run(#"\typeout{PROBE=[\pdffilesize{"# + name + "}]}", [name: Data([0])])
        XCTAssertTrue(doc.messages.contains("PROBE=[1]"))
    }

    func testMetadataDoesNotLoadADriverOrConsumeItsSourceCredit() throws {
        let job = EngineJob(project: try ProjectInputs(files: [
            "main.tex": #"\edef\probe{\pdffilesize{hdvips.def}}A"#, "hdvips.def": "abc"
        ]))
        let result = try job.run("main.tex")
        job.loader.loaded["hyperref.sty"] = []
        XCTAssertEqual(result.inputs, ["main.tex", "hdvips.def"])
        XCTAssertFalse(job.usesHDvipsPackage)
        XCTAssertEqual(job.loadedTeXSources, ["main.tex"])
        try job.readFile("hdvips.def")
        XCTAssertTrue(job.usesHDvipsPackage)
        XCTAssertEqual(job.loadedTeXSources, ["main.tex", "hdvips.def"])
        XCTAssertEqual(job.inputs, result.inputs)
    }

    func testOpenStreamBeforeInputOnlyCountsExecutedSourcesForStepCredit() throws {
        let job = EngineJob(project: try ProjectInputs(files: [
            "main.tex": #"\openin0=read.tex \closein0 A"#, "read.tex": "abc"
        ]))
        let result = try job.run("main.tex")
        XCTAssertEqual(result.inputs, ["main.tex", "read.tex"])
        XCTAssertEqual(job.loadedTeXSources, ["main.tex"])
        try job.readFile("read.tex")
        XCTAssertEqual(job.loadedTeXSources, ["main.tex", "read.tex"])
        XCTAssertEqual(job.inputs, result.inputs)
    }

    func testSizeReadsVirtualWritesAndPreservesGrouping() throws {
        let doc = try run(#"""
        \immediate\openout0=local.dat
        \immediate\write0{ABC}
        \immediate\closeout0
        {\let\saved\pdffilesize\let\pdffilesize\relax
         \typeout{PROBE=[\saved{local.dat}]}}
        \typeout{PROBE=[\pdffilesize{local.dat}]}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE=") }, ["PROBE=[4]", "PROBE=[4]"])
    }

    func testSizeChecksPathAndBudgetEvenWithoutOpeningATeXStream() throws {
        for name in ["/tmp/data", "../data", "dir/../data", "..", #""../data""#, String(repeating: "x", count: 1025)] {
            XCTAssertThrowsError(try run(#"\typeout{\pdffilesize{"# + name + "}}")) {
                let message = String(describing: $0)
                XCTAssertTrue(message.contains("Invalid project path") || message.contains("Filename exceeds"), message)
            }
        }
        let asset = Data(repeating: 255, count: ProjectInputs.fileLimit)
        XCTAssertThrowsError(try run(String(repeating: #"\edef\counted{\pdffilesize{asset.png}}"#, count: 8),
                                     ["asset.png": asset])) {
            XCTAssertTrue(String(describing: $0).contains("Job input limit"), String(describing: $0))
        }
        XCTAssertThrowsError(try run(#"\edef\counted{\pdffilesize X}"#))
    }

    func testSizeQueriesCaptureBytesAndInvalidateNegativeDependencies() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let entry = #"\documentclass{baren}\begin{document}\typeout{PROBE=[\pdffilesize{photo.png}]}A\end{document}"#
        try Data(entry.utf8).write(to: dir.appendingPathComponent("main.tex"))
        var cache = BarenCompilationCache()
        func check(_ size: String, reused: Bool = false) throws {
            let doc = try cache.compileProject(entry: "main.tex", root: dir, engineProfile: .pdfTeX).document
            XCTAssertTrue(doc.messages.contains("PROBE=[" + size + "]"))
            XCTAssertEqual(cache.reusedLastCompilation, reused)
        }
        try check("")
        try check("", reused: true)
        let data = Data([137, 80, 78, 71, 13, 10, 26, 10])
        try data.write(to: dir.appendingPathComponent("photo.png"))
        try check("8")
        try check("8", reused: true)
        let project = try Baren.portableProject(entry: "main.tex", root: dir, engineProfile: .pdfTeX)
        let replay = try JSONDecoder().decode(PortableProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(replay.byteFiles?["photo.png"], data)
        try Data([1, 2]).write(to: dir.appendingPathComponent("photo.png.tex"))
        try check("2")
        let doc = try Baren.compileProject(entry: replay.entry, files: replay.files, byteFiles: replay.byteFiles ?? [:],
                                           engineProfile: .pdfTeX).document
        XCTAssertTrue(doc.messages.contains("PROBE=[8]"))
    }
}
