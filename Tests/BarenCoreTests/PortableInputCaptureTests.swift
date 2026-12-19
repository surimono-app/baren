import Foundation
import XCTest
@testable import BarenCore

final class PortableInputCaptureTests: XCTestCase {
    private func replay(_ captured: PortableProject) throws -> CompilationOutput {
        let encoded = try JSONEncoder().encode(captured)
        let packet = try JSONDecoder().decode(PortableProject.self, from: encoded)
        return try Baren.compileProject(entry: packet.entry, files: packet.files, byteFiles: packet.byteFiles ?? [:],
            origins: packet.origins, distributionFiles: packet.distributionFiles ?? [],
            fileTimes: packet.fileTimes ?? [:], stockTimesMetric: packet.stockTimesMetric, stockT1Metrics: packet.stockT1Metrics ?? [:],
            maxPasses: packet.maxPasses ?? 5, fontProfile: packet.fontProfile ?? .bundled,
            engineProfile: packet.engineProfile ?? .standard, readerLayout: packet.readerLayout,
            generateBibliography: packet.generateBibliography ?? false, generateIndex: packet.generateIndex ?? false,
            indexStyle: packet.indexStyle)
    }

    func testPTeXReplaysPhysicalBytesBeforeSourceDecoding() throws {
        let source = #"\documentclass{baren}\begin{document}\input{piece}\end{document}"#
        let iso = "\u{1b}$BF|K\\\u{1b}(B"
        let raw = Data(("\\typeout{READ:" + iso + "}\n" + iso + "\\par\n%").utf8) + Data([0xff, 0x0a])
        let project = try ProjectInputs(files: ["main.tex": source], byteFiles: ["piece.tex": raw])
        let measured = try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5, captureInputs: true,
                                                fontProfile: .computerModern, engineProfile: .pTeX)
        let packet = try XCTUnwrap(measured.portable)
        XCTAssertNil(packet.files["piece.tex"])
        XCTAssertEqual(packet.byteFiles?["piece.tex"], raw)
        XCTAssertTrue(measured.output.document.messages.contains("READ:日本"))
        let replayed = try replay(packet)
        XCTAssertEqual(replayed.document.messages, measured.output.document.messages)
        XCTAssertEqual(try Baren.json(replayed.document), try Baren.json(measured.output.document))
    }

    func testSearchAndReadAreDifferentObservations() throws {
        let job = EngineJob(project: .memory([
            "probe.tex": .text("not read"), "b.tex": .text("%\n"), "a.tex": .text("%\n")
        ]))
        job.io.capture = PortableInputCapture()
        XCTAssertNotNil(try job.virtualSource("probe.tex", conditional: true))
        XCTAssertTrue(job.inputs.isEmpty)
        XCTAssertNotNil(job.io.capture?.files["probe.tex"])
        for name in ["b.tex", "a.tex", "b.tex"] {
            try job.readFile(name)
            XCTAssertNil(try job.raw())
        }
        XCTAssertEqual(job.inputs, ["b.tex", "a.tex"])
        job.io.files["b.tex"] = "% generated\n"
        XCTAssertEqual(try job.virtualSource("b.tex")?.text, "% generated\n")
        XCTAssertEqual(job.io.capture?.files["b.tex"]?.file.originalBytes, Data("%\n".utf8))
    }

    func testLaterPassReplacesContentsOriginAndScopeAsOneFile() throws {
        let a = ResolvedInput(path: "piece.tex", file: .text("a"), origin: "tree/piece.tex", isDistribution: true)
        let b = ResolvedInput(path: "piece.tex", file: .bytes(Data([0xff])), origin: "piece.tex")
        var first = PortableInputCapture(), second = PortableInputCapture()
        first.record(a, as: a.path)
        first.record(ResolvedInput(path: "other.tex", file: .text("other"), origin: "other.tex"), as: "other.tex")
        second.record(b, as: b.path)
        try first.merge(second)
        let packet = first.project(entry: "other.tex")
        XCTAssertNil(packet.distributionFiles)
        XCTAssertEqual(packet.origins["piece.tex"], b.origin)
        XCTAssertEqual(packet.files, ["other.tex": "other"])
        XCTAssertEqual(packet.byteFiles, ["piece.tex": Data([0xff])])
        var third = PortableInputCapture()
        third.record(a, as: a.path)
        try first.merge(third)
        let back = first.project(entry: "other.tex")
        XCTAssertEqual(back.distributionFiles, ["piece.tex"])
        XCTAssertEqual(back.origins["piece.tex"], a.origin)
        XCTAssertEqual(back.files["piece.tex"], "a")
        XCTAssertNil(back.byteFiles)
    }

    func testConflictingTimestampFailsWithinAndAcrossPasses() throws {
        let time = BarenFileTime(seconds: 1_609_459_200)
        let changed = BarenFileTime(seconds: 1_609_459_201)
        var first = PortableInputCapture(), second = PortableInputCapture()
        try first.observe(time, for: "source.tex")
        try first.observe(time, for: "source.tex")
        XCTAssertThrowsError(try first.observe(changed, for: "source.tex"))
        try second.observe(changed, for: "source.tex")
        XCTAssertThrowsError(try first.merge(second)) {
            XCTAssertEqual(String(describing: $0), "Input modification time changed: source.tex")
        }
    }

    func testNamedDistributionMetricsDoNotBecomeTeXInputOrAliasTheLegacyField() throws {
        var first = PortableInputCapture(), second = PortableInputCapture()
        first.stockMetrics["ptmr8t"] = Data([0])
        XCTAssertNil(first.project(entry: "main.tex").stockT1Metrics)
        first.stockMetrics["pplr8t"] = Data([1])
        second.stockMetrics["ecrm1095"] = Data([2])
        try first.merge(second)
        let packet = try JSONDecoder().decode(PortableProject.self, from: JSONEncoder().encode(first.project(entry: "main.tex")))
        XCTAssertEqual(packet.stockTimesMetric, Data([0]))
        XCTAssertEqual(packet.stockT1Metrics, ["pplr8t": Data([1]), "ecrm1095": Data([2])])
        let inputs = try ProjectInputs(files: [:], stockTimesMetric: packet.stockTimesMetric,
                                       stockT1Metrics: try XCTUnwrap(packet.stockT1Metrics))
        let observations = InputDependencies()
        let observed = ProjectInputs.recording(inputs, observations)
        for (name, data) in first.stockMetrics {
            let resolved = try XCTUnwrap(observed.distributionStockMetric(name))
            XCTAssertEqual(resolved.file.originalBytes, data)
            XCTAssertTrue(resolved.isDistribution)
            XCTAssertNil(try observed.readIfPresent(name + ".tfm"))
            XCTAssertNil(try observed.readIfPresent(resolved.path))
        }
        XCTAssertNil(try observed.distributionStockMetric("ptmrc8t"))
        XCTAssertEqual(observations.stockMetrics.count, 4)
        XCTAssertTrue(observations.cacheable)
        let later = try ProjectInputs(files: [:], stockT1Metrics: ["ptmrc8t": Data([3])])
        _ = try ProjectInputs.recording(later, observations).distributionStockMetric("ptmrc8t")
        XCTAssertFalse(observations.cacheable)
    }

    func testNamedT1MetricsUseKnownPhysicalNamesAndShareTheInputLimit() throws {
        for name in ["ptmr8t", "../ptmrc8t", "ecrm1095.tfm", "ecrm1100", ""] {
            XCTAssertThrowsError(try ProjectInputs(files: [:], stockT1Metrics: [name: Data()]))
        }
        XCTAssertThrowsError(try ProjectInputs(files: [:]).distributionStockMetric("../pplr8t"))
        let full = Data(repeating: 0, count: ProjectInputs.fileLimit)
        XCTAssertThrowsError(try ProjectInputs(files: [:], stockT1Metrics: ["ptmrc8t": full + Data([0])]))
        let inputs = Dictionary(uniqueKeysWithValues: (0..<6).map { ("image\($0)", full) })
        XCTAssertNoThrow(try ProjectInputs(files: [:], byteFiles: inputs, stockTimesMetric: full,
                                           stockT1Metrics: ["ecrm1095": full]))
        XCTAssertThrowsError(try ProjectInputs(files: [:], byteFiles: inputs, stockTimesMetric: full,
                                               stockT1Metrics: ["ecrm1095": full, "pplr8t": Data([1])]))
    }

    func testMergedPassesCountEachPathOnceAndIncludeTheStockMetric() throws {
        var all = PortableInputCapture(), pass = PortableInputCapture()
        let bytes = Data(repeating: 1, count: ProjectInputs.fileLimit)
        for i in 0..<8 {
            let name = "image\(i)"
            pass.record(ResolvedInput(path: name, file: .bytes(bytes), origin: name), as: name)
        }
        try all.merge(pass)
        try all.merge(pass)
        var metric = PortableInputCapture()
        metric.stockMetrics["ptmr8t"] = Data([42])
        XCTAssertThrowsError(try all.merge(metric))
        var paths = PortableInputCapture(), extra = PortableInputCapture()
        for i in 0..<256 {
            let name = "\(i).tex"
            paths.record(ResolvedInput(path: name, file: .text(""), origin: name), as: name)
        }
        try extra.merge(paths)
        var last = PortableInputCapture()
        last.record(ResolvedInput(path: "last.tex", file: .text(""), origin: "last.tex"), as: "last.tex")
        XCTAssertThrowsError(try extra.merge(last))
    }

    func testPortableReplayPreservesObservedOriginsBytesAndOnlyQueriedTimes() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \typeout{BYTE:\pdffilesize{image.bin}}
        \typeout{WHEN:\pdffilemoddate{piece.tex}}
        \input{piece}\label{test}\ref{test}
        \end{document}
        """#
        let time = BarenFileTime(seconds: 1_609_459_200)
        let bytes = Data([0xC0, 0xFF, 0x00, 0x41])
        let project = try ProjectInputs(files: ["main.tex": source, "piece.tex": "Body", "unused.tex": "Unused"],
                                        byteFiles: ["image.bin": bytes], origins: ["piece.tex": "tex/latex/test/piece.tex"],
                                        distributionFiles: ["piece.tex"], fileTimes: ["image.bin": time, "piece.tex": time])
        let measured = try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 4, captureInputs: true,
                                                engineProfile: .pdfTeX)
        XCTAssertGreaterThan(measured.output.auxiliary.passes, 1)
        let packet = try XCTUnwrap(measured.portable)
        XCTAssertEqual(packet.files, ["main.tex": source, "piece.tex": "Body"])
        XCTAssertEqual(packet.byteFiles, ["image.bin": bytes])
        XCTAssertEqual(packet.origins["piece.tex"], "tex/latex/test/piece.tex")
        XCTAssertEqual(packet.distributionFiles, ["piece.tex"])
        XCTAssertEqual(packet.fileTimes, ["piece.tex": time])
        XCTAssertEqual(packet.maxPasses, 4)
        XCTAssertEqual(packet.engineProfile, .pdfTeX)
        let replayed = try replay(packet)
        XCTAssertEqual(try Baren.json(measured.output.document), try Baren.json(replayed.document))
        XCTAssertEqual(measured.output.auxiliary.files, replayed.auxiliary.files)
        let ordinary = try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 4, engineProfile: .pdfTeX)
        XCTAssertNil(ordinary.portable)
        XCTAssertEqual(try Baren.json(measured.output.document), try Baren.json(ordinary.output.document))
    }
}
