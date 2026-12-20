import Foundation
import XCTest
@testable import BarenCore

final class HostInputsTests: XCTestCase {
    func testProjectAndDistributionLookupsRespectTheExactQueryAndReadOnce() throws {
        var calls: [String] = []
        let host = try HostInputs(entry: "main.tex", source: .text("Main"), dependencyLimit: 2, probeLimit: 4) { path, local in
            calls.append((local ? "./" : "") + path)
            if path == "part.tex" { return (Data([255]), false) }
            if path == "article.cls" && !local { return (Data("Class".utf8), true) }
            return nil
        }
        let project = ProjectInputs.host(host)
        for _ in 0..<3 {
            XCTAssertEqual(try project.read("main.tex").text, "Main")
            XCTAssertNil(try project.readIfPresent("./article.cls"))
            XCTAssertTrue(try XCTUnwrap(project.readIfPresent("article.cls")).isDistribution)
            XCTAssertEqual(try project.readIfPresent("./part.tex")?.file.originalBytes, Data([255]))
            XCTAssertEqual(try project.readIfPresent("part.tex")?.file.originalBytes, Data([255]))
            XCTAssertNil(try project.readIfPresent("missing"))
        }
        XCTAssertEqual(calls, ["./article.cls", "article.cls", "./part.tex", "missing"])
        XCTAssertNil(host.failure)
        XCTAssertNil(try project.distributionStockMetric("ptmr8t"))
        XCTAssertThrowsError(try project.readIfPresent("fifth"))
        XCTAssertNotNil(host.failure)
        XCTAssertEqual(calls.count, 4)
    }

    func testProbesStayInsideTheHostAndFailuresNeverBecomeMissingFiles() throws {
        enum ReadError: Error { case denied }
        var calls = 0
        let host = try HostInputs(entry: "main.tex", source: .text(""), dependencyLimit: 4, probeLimit: 5) { _, _ in
            calls += 1
            throw ReadError.denied
        }
        let project = ProjectInputs.host(host)
        for bad in ["/file", "../file", "a/../file", "", "a\0b"] {
            XCTAssertThrowsError(try project.readIfPresent(bad))
        }
        XCTAssertEqual(calls, 0)
        XCTAssertThrowsError(try project.readIfPresent("private.tex", conditional: true))
        XCTAssertTrue(host.failure is ReadError)
        XCTAssertThrowsError(try project.readIfPresent("private.tex"))
        XCTAssertEqual(calls, 1)
        let distribution = try HostInputs(entry: "main.tex", source: .text(""), dependencyLimit: 1, probeLimit: 1) { _, _ in
            (Data(), true)
        }
        XCTAssertThrowsError(try ProjectInputs.host(distribution).readIfPresent("./part.tex"))
        XCTAssertNotNil(distribution.failure)
    }

    func testCountsAndBytesCannotGrowAcrossPasses() throws {
        let full = Data(repeating: 32, count: ProjectInputs.fileLimit)
        func input(_ maximum: Int) throws -> ProjectInputs {
            .host(try HostInputs(entry: "main.tex", source: .text("A"), dependencyLimit: maximum, probeLimit: 16) { path, _ in
                if path == "huge" { return (full + Data([0]), false) }
                if path == "one" { return (Data([0]), false) }
                if path == "last" { return (full.dropLast(), false) }
                return (full, false)
            })
        }
        let limited = try input(1)
        XCTAssertNotNil(try limited.readIfPresent("a"))
        XCTAssertNotNil(try limited.readIfPresent("./a"))
        XCTAssertThrowsError(try limited.readIfPresent("one"))
        XCTAssertThrowsError(try input(1).readIfPresent("huge"))
        let all = try input(16)
        for i in 0..<7 { XCTAssertNotNil(try all.readIfPresent("part\(i)")) }
        XCTAssertNotNil(try all.readIfPresent("last"))
        XCTAssertThrowsError(try all.readIfPresent("one"))
    }

    func testMacroSelectedDependenciesAndAuxiliaryReplayAgreeWithAnOwnedProject() throws {
        let source = #"""
        \documentclass{baren}
        \def\chapterName{part}
        \begin{document}
        \InputIfFileExists{missing}{}{A}
        See page \pageref{found}.
        \newpage
        \input{\chapterName}
        \end{document}
        """#
        let text = #"\section{Part}\label{found}Done."#
        var seen: [String] = []
        let input = try HostInputs(entry: "main.tex", source: .text(source), dependencyLimit: 64, probeLimit: 256) { path, local in
            seen.append((local ? "./" : "") + path)
            return path == "part.tex" ? (Data(text.utf8), false) : nil
        }
        let trace = InputDependencies()
        let hosted = try Baren.compileProject(entry: "main.tex", project: .recording(.host(input), trace), maxPasses: 5).output
        let owned = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "part.tex": text])
        XCTAssertTrue(trace.cacheable)
        XCTAssertNil(input.failure)
        XCTAssertGreaterThan(hosted.auxiliary.passes, 1)
        XCTAssertTrue(hosted.auxiliary.unresolved.isEmpty)
        XCTAssertEqual(seen.count, Set(seen).count)
        XCTAssertEqual(seen.filter { $0 == "part.tex" }.count, 1)
        XCTAssertEqual(try Baren.json(hosted.document), try Baren.json(owned.document))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try encoder.encode(hosted.auxiliary), try encoder.encode(owned.auxiliary))
    }

    func testCanonicalSpellingMismatchInvalidatesTheHost() throws {
        for supply in [true, false] {
            var calls = 0
            let host = try HostInputs(entry: "main.tex", source: .text("Entry"), dependencyLimit: 2, probeLimit: 5) { _, _ in
                calls += 1
                return supply ? (Data(), false) : nil
            }
            let project = ProjectInputs.host(host)
            _ = try project.readIfPresent("K.tex")
            XCTAssertThrowsError(try project.readIfPresent("\u{212A}.tex"))
            XCTAssertNotNil(host.failure)
            XCTAssertThrowsError(try project.readIfPresent("main.tex"))
            XCTAssertEqual(calls, 1)
        }
    }

    func testMissCannotChangeSpellingOrBecomeLocalAcrossScopes() throws {
        for (first, second, probes) in [("K.tex", "./K.tex", 2), ("./K.tex", "K.tex", 2), ("K.tex", "./\u{212A}.tex", 1)] {
            var calls = 0
            let host = try HostInputs(entry: "main.tex", source: .text("Main"), dependencyLimit: 1, probeLimit: 2) { _, _ in
                calls += 1
                return calls == 1 ? nil : (Data(), false)
            }
            let project = ProjectInputs.host(host)
            XCTAssertNil(try project.readIfPresent(first))
            XCTAssertThrowsError(try project.readIfPresent(second))
            XCTAssertNotNil(host.failure)
            XCTAssertEqual(calls, probes)
        }
    }

    func testOriginalOctetsAndLimitsArePreservedOnEntry() throws {
        var bytes = Data("\\documentclass{baren}\n%".utf8)
        bytes.append(0xed)
        bytes.append(contentsOf: "\n\\begin{document}Entry.\\end{document}".utf8)
        func project(_ data: Data) throws -> ProjectInputs {
            .host(try HostInputs(entry: "main.tex", source: TeXInputFile(data: data),
                                 dependencyLimit: 0, probeLimit: 8) { _, _ in nil })
        }
        let hosted = try project(bytes)
        XCTAssertEqual(try hosted.readIfPresent("./main.tex")?.file.originalBytes, bytes)
        let result = try Baren.compileProject(entry: "main.tex", project: hosted, maxPasses: 5)
        let expected = try Baren.compileProject(entry: "main.tex", files: [:], byteFiles: ["main.tex": bytes])
        XCTAssertEqual(try Baren.json(result.output.document), try Baren.json(expected.document))
        XCTAssertThrowsError(try project(Data(repeating: 0, count: ProjectInputs.fileLimit + 1)))
    }
}
