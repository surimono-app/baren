import Foundation
import XCTest
@testable import BarenCore

final class HostInputsTests: XCTestCase {
    func testHostTimestampTravelsWithTheBytesAndIsNotInvented() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \typeout{PROBE=[\pdffilemoddate{plot.eps}][\pdffilemoddate{./plot.eps}][\pdffilesize{plot.eps}]}
        A\end{document}
        """#
        let time = BarenFileTime(seconds: 1_767_225_600, utcOffset: 9 * 3600)
        var opens = 0
        let inputs = try HostInputs(snapshotLookup: { path, _ in
            guard path == "plot.eps" else { return nil }
            opens += 1
            return (Data("ABC".utf8), false, time)
        }, entry: "main.tex", source: .text(source), dependencyLimit: 1, probeLimit: 64)
        let output = try Baren.compileProject(entry: "main.tex", project: .host(inputs), maxPasses: 5,
                                              engineProfile: .pdfTeX).output
        XCTAssertTrue(output.document.messages.contains("PROBE=[D:20260101090000+09'00'][D:20260101090000+09'00'][3]"))
        XCTAssertEqual(opens, 1)
        let undated = try HostInputs(entry: "main.tex", source: .text(source), dependencyLimit: 1, probeLimit: 64) { path, _ in
            path == "plot.eps" ? (Data("ABC".utf8), false) : nil
        }
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", project: .host(undated), maxPasses: 5,
                                                     engineProfile: .pdfTeX)) {
            XCTAssertTrue(String(describing: $0).contains("No modification time for virtual input: plot.eps"))
        }
    }

    func testRootAndDistributionDatesAreIndependentAndRequireExplicitEvidence() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \typeout{ROOT=\pdffilemoddate{main.tex}}
        \typeout{DIST=\pdffilemoddate{data.bin}}
        A\end{document}
        """#
        func probe(_ entry: BarenFileTime?, _ dist: BarenFileTime?) throws -> [String] {
            let inputs = try HostInputs(snapshotLookup: { path, local in
                guard !local, path == "data.bin" else { return nil }
                return (Data([0]), true, dist)
            }, entry: "main.tex", source: .text(source), entryModificationTime: entry,
               dependencyLimit: 1, probeLimit: 64)
            return try Baren.compileProject(entry: "main.tex", project: .host(inputs), maxPasses: 5,
                                            engineProfile: .pdfTeX).output.document.messages
        }
        let root = BarenFileTime(seconds: 0), package = BarenFileTime(seconds: 1_609_459_200)
        let messages = try probe(root, package)
        XCTAssertTrue(messages.contains("ROOT=D:19700101000000Z"))
        XCTAssertTrue(messages.contains("DIST=D:20210101000000Z"))
        XCTAssertThrowsError(try probe(nil, package)) {
            XCTAssertTrue(String(describing: $0).contains("No modification time for virtual input: main.tex"))
        }
        XCTAssertThrowsError(try probe(root, nil)) {
            XCTAssertTrue(String(describing: $0).contains("No modification time for virtual input: data.bin"))
        }
    }

    func testDecodingPreservesFileTimesAndExplicitRetryRechecksThem() throws {
        let time = BarenFileTime(seconds: 40)
        var calls: [String] = []
        func open(_ stamp: BarenFileTime?, entry: BarenFileTime? = .init(seconds: 25),
                  after budget: HostInputs.RetryBudget? = nil) throws -> HostInputs {
            try HostInputs(snapshotLookup: { path, _ in
                calls.append(path)
                return (Data([1]), false, stamp)
            }, entry: "main.tex", source: .bytes(Data([0xED])), entryModificationTime: entry,
               decodedEntry: "í", dependencyLimit: 2, probeLimit: 2, resuming: budget)
        }
        let original = try open(time)
        _ = try original.read("main.tex", projectOnly: false)
        XCTAssertEqual(try original.read("first", projectOnly: true)?.modificationTime, time)
        var error = EngineDiagnostic(point: .init(file: "main.tex", line: 1, column: 1), reason: "raw")
        error.requirement = .unassignedInputByte
        let decoded = try XCTUnwrap(original.decodingEntry(after: error))
        XCTAssertEqual(try decoded.read("main.tex", projectOnly: true)?.modificationTime, .init(seconds: 25))
        XCTAssertEqual(try decoded.read("first", projectOnly: false)?.modificationTime, time)
        XCTAssertEqual(try decoded.read("next", projectOnly: false)?.modificationTime, time)
        XCTAssertEqual(calls, ["first", "next"])
        let prior = try decoded.budgetForRetry()
        XCTAssertThrowsError(try open(time, entry: nil, after: prior)) {
            XCTAssertTrue(String(describing: $0).contains("Main input changed during retry: main.tex"))
        }
        let stable = try open(time, after: prior)
        XCTAssertEqual(try stable.read("first", projectOnly: true)?.modificationTime, time)
        XCTAssertEqual(calls, ["first", "next", "first"])
        XCTAssertThrowsError(try stable.read("third", projectOnly: true))
        for changed in [nil, BarenFileTime(seconds: 41), BarenFileTime(seconds: 40, utcOffset: 3600)] {
            let retry = try open(changed, after: prior)
            XCTAssertThrowsError(try retry.read("first", projectOnly: true)) {
                XCTAssertTrue(String(describing: $0).contains("Project input changed during retry: ./first"))
            }
            XCTAssertThrowsError(try retry.budgetForRetry())
        }
    }

    func testExplicitRetryReopensKnownInputsButKeepsDistinctNamesAndLookupLimits() throws {
        var calls: [String] = []
        var installed = false
        func open(_ previous: HostInputs.RetryBudget? = nil) throws -> HostInputs {
            try HostInputs(entry: "main.tex", source: .text("First"), dependencyLimit: previous == nil ? 2 : 255,
                           probeLimit: previous == nil ? 4 : 1024, resuming: previous) { path, local in
                calls.append((local ? "./" : "") + path)
                if path == "chapter.tex" { return (Data("Chapter".utf8), false) }
                if path == "extra.sty" { return installed && !local ? (Data("Package".utf8), true) : nil }
                return (Data(), false)
            }
        }
        let first = try open()
        _ = try first.read("chapter.tex", projectOnly: false)
        XCTAssertNil(try first.read("extra.sty", projectOnly: false))
        let request = try first.budgetForRetry()
        installed = true
        let second = try open(request)
        XCTAssertEqual(try second.read("chapter.tex", projectOnly: false)?.text, "Chapter")
        _ = try second.read("chapter.tex", projectOnly: true)
        XCTAssertEqual(try second.read("extra.sty", projectOnly: false)?.text, "Package")
        // An explicit local query still spends a slot even if the host
        // already returned a distribution file on a previous open.
        XCTAssertNil(try second.read("extra.sty", projectOnly: true))
        XCTAssertEqual(calls, ["chapter.tex", "extra.sty", "chapter.tex", "extra.sty"])
        let budget = try second.budgetForRetry()
        let third = try open(budget)
        XCTAssertThrowsError(try third.read("next.tex", projectOnly: false)) {
            XCTAssertTrue(String(describing: $0).contains("dependency file limit exceeded (2): next.tex"))
        }
        XCTAssertThrowsError(try third.budgetForRetry())
        let misses = try HostInputs(entry: "main.tex", source: .text("First"), dependencyLimit: 255,
                                     probeLimit: 1024, resuming: budget) { _, _ in nil }
        XCTAssertNil(try misses.read("absent", projectOnly: false))
        XCTAssertThrowsError(try misses.read("more", projectOnly: false)) {
            XCTAssertTrue(String(describing: $0).contains("lookup limit exceeded (4): more"))
        }
    }

    func testRetryCannotReuseEarlierAccessOrAcceptAChangedDependency() throws {
        let first = try HostInputs(entry: "paper", source: .text("Body"), dependencyLimit: 2, probeLimit: 4) { _, _ in
            (Data("Original".utf8), false)
        }
        _ = try first.read("file.tex", projectOnly: false)
        let budget = try first.budgetForRetry()
        XCTAssertThrowsError(try HostInputs(entry: "paper", source: .text("Edit"), dependencyLimit: 2,
                                            probeLimit: 4, resuming: budget) { _, _ in nil })
        XCTAssertThrowsError(try HostInputs(entry: "paper", source: .text("Body"), dependencyLimit: 0,
                                            probeLimit: 4, resuming: budget) { _, _ in nil })
        enum Permission: Error { case revoked }
        let revoked = try HostInputs(entry: "paper", source: .text("Body"), dependencyLimit: 2,
                                     probeLimit: 4, resuming: budget) { _, _ in throw Permission.revoked }
        XCTAssertThrowsError(try revoked.read("file.tex", projectOnly: false)) { XCTAssertTrue($0 is Permission) }
        for changed in [nil, (Data("Modified".utf8), false), (Data("Original".utf8), true)] {
            let next = try HostInputs(entry: "paper", source: .text("Body"), dependencyLimit: 2,
                                      probeLimit: 4, resuming: budget) { _, _ in changed }
            XCTAssertThrowsError(try next.read("file.tex", projectOnly: false)) {
                XCTAssertTrue(String(describing: $0).contains("changed during retry"))
            }
        }
    }

    func testRetryChecksRootPathAndDistinguishesChangedPackageFiles() throws {
        let first = try HostInputs(entry: "paper.tex", source: .text("Same"), dependencyLimit: 1, probeLimit: 2) {
            _, _ in (Data("Original".utf8), true)
        }
        _ = try first.read("style.sty", projectOnly: false)
        let budget = try first.budgetForRetry()
        XCTAssertThrowsError(try HostInputs(entry: "other.tex", source: .text("Same"), dependencyLimit: 1,
                                            probeLimit: 2, resuming: budget) { _, _ in nil }) {
            XCTAssertTrue(String(describing: $0).contains("Main input changed during retry: other.tex"))
        }
        for newer in [nil, (Data("New".utf8), true), (Data("Original".utf8), false)] {
            let next = try HostInputs(entry: "paper.tex", source: .text("Same"), dependencyLimit: 1,
                                      probeLimit: 2, resuming: budget) { _, _ in newer }
            XCTAssertThrowsError(try next.read("style.sty", projectOnly: false)) {
                XCTAssertTrue(String(describing: $0).contains("Distribution input changed during retry: style.sty"))
            }
        }
    }

    func testRetryRefusesExpiredAndCancelledInputSnapshots() async throws {
        // Exercise the inner checks even though the time-limit wrapper
        // also checks the clock when the operation finishes.
        let interrupted = Task.detached { () throws -> [[String]] in
            func open(_ prior: HostInputs.RetryBudget? = nil) throws -> HostInputs {
                try HostInputs(entry: "a", source: .text("A"), dependencyLimit: 1, probeLimit: 1,
                               resuming: prior) { _, _ in (Data("B".utf8), false) }
            }
            let original = try open()
            _ = try original.read("b", projectOnly: false)
            let prior = try original.budgetForRetry()
            func exercise(_ next: HostInputs) -> [String] {
                func inspect(_ op: () throws -> Void) -> String {
                    do { try op(); return "accepted" }
                    catch is CancellationError { return "cancelled" }
                    catch { return String(describing: error) }
                }
                return [
                    inspect { _ = try original.budgetForRetry() },
                    inspect { _ = try open(prior) },
                    inspect { _ = try next.read("b", projectOnly: false) },
                    inspect { _ = try next.budgetForRetry() },
                ]
            }
            let expiring = try open(prior)
            var deadline: [String] = []
            do {
                try Baren.withTimeLimit(milliseconds: 10) {
                    Thread.sleep(forTimeInterval: 0.025)
                    deadline = exercise(expiring)
                }
            } catch { deadline.append(String(describing: error)) }
            let cancelled = try open(prior)
            withUnsafeCurrentTask { $0?.cancel() }
            return [deadline, exercise(cancelled)]
        }
        let observed = try await interrupted.value
        XCTAssertEqual(observed, [Array(repeating: "Compilation time limit exceeded", count: 5),
                                  Array(repeating: "cancelled", count: 4)])
    }

    func testRetryCarriesOrdinaryAndRasterBytesEvenWhenLaterBranchesSkipOldFiles() throws {
        let limit = ProjectInputs.fileLimit
        let text = Data(repeating: 32, count: limit)
        var png = Data([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82])
        png.append(Data(repeating: 0, count: limit - 28))
        png.append(contentsOf: [0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130])
        func open(_ prior: HostInputs.RetryBudget? = nil) throws -> HostInputs {
            try HostInputs(entry: "main.tex", source: .bytes(text), dependencyLimit: 255,
                           probeLimit: 1024, resuming: prior) { path, _ in
                if path == "over.tex" { return (Data([32]), false) }
                return (path.hasSuffix(".png") ? png : text, true)
            }
        }
        let first = try open()
        for n in 0..<6 { _ = try first.read("text\(n)", projectOnly: false) }
        for n in 0..<7 { _ = try first.read("figure\(n).png", projectOnly: false) }
        let second = try open(first.budgetForRetry())
        for name in ["text3", "figure2.png", "last.tex", "last.png"] {
            XCTAssertNotNil(try second.read(name, projectOnly: false))
        }
        let full = try second.budgetForRetry()
        for path in ["over.tex", "over.png"] {
            let third = try open(full)
            XCTAssertThrowsError(try third.read(path, projectOnly: false)) {
                XCTAssertTrue(String(describing: $0).contains("8 MiB"))
                XCTAssertTrue(String(describing: $0).contains(path))
                XCTAssertEqual(String(describing: $0).contains("PNG"), path.hasSuffix(".png"))
            }
        }
    }

    func testRetryKeepsMissSpellingAcrossLocalAndOrdinaryProbes() throws {
        let first = try HostInputs(entry: "paper", source: .text("Body"), dependencyLimit: 2,
                                   probeLimit: 2) { _, _ in nil }
        XCTAssertNil(try first.read("caf\u{e9}.tex", projectOnly: false))
        let second = try HostInputs(entry: "paper", source: .text("Body"), dependencyLimit: 2,
                                    probeLimit: 2, resuming: first.budgetForRetry()) { _, _ in
            XCTFail("The host must not open a different spelling")
            return nil
        }
        XCTAssertThrowsError(try second.read("cafe\u{301}.tex", projectOnly: true)) {
            XCTAssertTrue(String(describing: $0).contains("equivalent Unicode"))
        }
    }

    func testRetryCountersSurviveDecodingTheWesternEntry() throws {
        let raw = TeXInputFile(data: Data([0xED]))
        func open(_ previous: HostInputs.RetryBudget? = nil) throws -> HostInputs {
            try HostInputs(entry: "main.tex", source: raw, decodedEntry: "í", dependencyLimit: 3,
                           probeLimit: 3, resuming: previous) { path, _ in
                (Data(path.utf8), false)
            }
        }
        let first = try open()
        _ = try first.read("first", projectOnly: false)
        let next = try open(first.budgetForRetry())
        _ = try next.read("main.tex", projectOnly: false)
        _ = try next.read("second", projectOnly: false)
        var diagnostic = EngineDiagnostic(point: .init(file: "main.tex", line: 1, column: 1), reason: "raw")
        diagnostic.requirement = .unassignedInputByte
        let decoded = try XCTUnwrap(next.decodingEntry(after: diagnostic))
        _ = try decoded.read("second", projectOnly: false)
        _ = try decoded.read("third", projectOnly: false)
        let lastAttempt = try open(decoded.budgetForRetry())
        XCTAssertEqual(try lastAttempt.read("third", projectOnly: false)?.text, "third")
        XCTAssertThrowsError(try lastAttempt.read("fourth", projectOnly: false)) {
            XCTAssertTrue(String(describing: $0).contains("lookup limit exceeded (3): fourth"))
        }
        XCTAssertThrowsError(try decoded.read("fourth", projectOnly: false))
    }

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
        XCTAssertThrowsError(try project.readIfPresent("fifth")) { error in
            XCTAssertEqual((error as? BarenError)?.requirement, .hostInputLimit)
            XCTAssertEqual((error as? BarenError)?.description, "Baren file lookup limit exceeded (4): fifth")
        }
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

    func testHostBudgetStopsAtFirstExcessAndCannotBecomeAnOptionalMiss() throws {
        var calls: [String] = []
        let host = try HostInputs(entry: "main.tex", source: .text("Main"),
                                  dependencyLimit: 64, probeLimit: 256) { path, local in
            calls.append(path)
            if path == "missing" { return nil }
            return (Data(), !local)
        }
        let inputs = ProjectInputs.host(host)
        for index in 1...64 {
            XCTAssertNotNil(try inputs.readIfPresent("part\(index)"))
        }
        // An absent file after the last admitted dependency is still a valid probe.
        XCTAssertNil(try inputs.readIfPresent("missing", conditional: true))
        XCTAssertNotNil(try inputs.readIfPresent("part64"))
        XCTAssertNil(host.failure)
        for path in ["./extra", "part64", "missing", "new"] {
            XCTAssertThrowsError(try inputs.readIfPresent(path, conditional: true)) { error in
                XCTAssertEqual((error as? BarenError)?.requirement, .hostInputLimit)
                XCTAssertEqual((error as? BarenError)?.description, "Baren dependency file limit exceeded (64): ./extra")
            }
        }
        XCTAssertEqual((host.failure as? BarenError)?.requirement, .hostInputLimit)
        XCTAssertEqual(calls.count, 66)
        XCTAssertEqual(calls.last, "extra")
    }

    func testEngineRetainsTheHostLimitThroughInputAndAProfileRetry() throws {
        let source = #"\documentclass{baren}\begin{document}\input{a}\input{b}\end{document}"#
        var calls: [String] = []
        let host = try HostInputs(entry: "main.tex", source: .text(source), dependencyLimit: 1, probeLimit: 16) { name, _ in
            guard name == "a.tex" || name == "b.tex" else { return nil }
            calls.append(name)
            return (Data("Body".utf8), false)
        }
        let project = ProjectInputs.recording(.host(host), InputDependencies())
        let message = "Baren dependency file limit exceeded (1): b.tex"
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, message)
            XCTAssertEqual((error as? EngineDiagnostic)?.requirement, .hostInputLimit)
        }
        XCTAssertEqual((host.failure as? BarenError)?.description, message)
        XCTAssertEqual(calls, ["a.tex", "b.tex"])
        host.discardFailedProfile()
        XCTAssertThrowsError(try project.read("main.tex")) { error in
            XCTAssertEqual((error as? BarenError)?.requirement, .hostInputLimit)
            XCTAssertEqual((error as? BarenError)?.description, message)
        }
        XCTAssertEqual(calls, ["a.tex", "b.tex"])
    }

    func testHostLimitKindIsIndependentOfTheMessage() throws {
        let full = String(repeating: "x", count: ProjectInputs.fileLimit)
        XCTAssertThrowsError(try HostInputs(entry: "main.tex", source: .text(full + "x"),
                                           dependencyLimit: 1, probeLimit: 1) { _, _ in nil }) { error in
            XCTAssertEqual((error as? BarenError)?.requirement, .hostInputLimit)
        }
        let host = try HostInputs(entry: "main.tex", source: .text(full),
                                  dependencyLimit: 1, probeLimit: 1) { _, _ in
            throw BarenError("Baren dependency file limit exceeded (1): other")
        }
        XCTAssertThrowsError(try ProjectInputs.host(host).readIfPresent("other")) { error in
            XCTAssertNil((error as? BarenError)?.requirement)
        }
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
        XCTAssertThrowsError(try limited.readIfPresent("one")) { error in
            XCTAssertEqual((error as? BarenError)?.requirement, .hostInputLimit)
            XCTAssertEqual((error as? BarenError)?.description, "Baren dependency file limit exceeded (1): one")
        }
        XCTAssertThrowsError(try input(1).readIfPresent("huge")) { error in
            XCTAssertEqual((error as? BarenError)?.requirement, .hostInputLimit)
            XCTAssertEqual((error as? BarenError)?.description, "Input exceeds 1 MiB: huge")
        }
        let all = try input(16)
        for i in 0..<7 { XCTAssertNotNil(try all.readIfPresent("part\(i)")) }
        XCTAssertNotNil(try all.readIfPresent("last"))
        XCTAssertThrowsError(try all.readIfPresent("one")) { error in
            XCTAssertEqual((error as? BarenError)?.requirement, .hostInputLimit)
            XCTAssertEqual((error as? BarenError)?.description,
                           "Baren project inputs exceed 8 MiB including the main file: one")
        }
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

    func testHostDecodingKeepsEveryDependencyAndProbeAcrossTheRestart() throws {
        let source = #"\documentclass{baren}\begin{document}X\typeout{Café}\end{document}"#
        var original = Data(#"\documentclass{baren}\begin{document}X\typeout{Caf"#.utf8)
        original.append(0xE9)
        original.append(contentsOf: #"}\end{document}"#.utf8)
        var visits: [String] = []
        let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: original), decodedEntry: source,
                                  dependencyLimit: 1, probeLimit: 8) { path, _ in
            visits.append(path)
            return path == "part" ? (Data("Y".utf8), false) : nil
        }
        let project = ProjectInputs.host(host)
        XCTAssertNil(try project.readIfPresent("absent"))
        XCTAssertEqual(try project.readIfPresent("part")?.text, "Y")
        let diagnostic: EngineDiagnostic
        do {
            _ = try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5)
            return XCTFail("The raw entry must reject a byte without a category")
        } catch let error as EngineDiagnostic { diagnostic = error }
        XCTAssertEqual(diagnostic.requirement, .unassignedInputByte)
        XCTAssertEqual(diagnostic.point.file, "main.tex")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(diagnostic), as: UTF8.self).contains("requirement"))
        for i in visits.count..<8 {
            let name = "absent-\(i)"
            XCTAssertNil(try project.readIfPresent(name))
        }
        let originalVisits = visits
        let next = try XCTUnwrap(host.decodingEntry(after: diagnostic))
        XCTAssertFalse(host.requiresPhysicalEncoding)
        XCTAssertFalse(next.requiresPhysicalEncoding)
        XCTAssertNil(try host.decodingEntry(after: diagnostic))
        let decoded = ProjectInputs.host(next)
        XCTAssertEqual(try decoded.readIfPresent("part")?.text, "Y")
        XCTAssertNil(try decoded.readIfPresent("absent"))
        let output = try Baren.compileProject(entry: "main.tex", project: decoded, maxPasses: 5).output
        let expected = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(try Baren.json(output.document), try Baren.json(expected.document))
        XCTAssertEqual(try project.readIfPresent("main.tex")?.file.originalBytes, original)
        XCTAssertNil(try next.decodingEntry(after: diagnostic))
        XCTAssertThrowsError(try decoded.readIfPresent("third"))
        XCTAssertEqual(visits, originalVisits)
    }

    func testHostDoesNotRedecodeOtherFilesOrAnExplicitByteRegime() throws {
        let prefix = Data(#"\documentclass{baren}\begin{document}"#.utf8)
        let suffix = Data([0xED]) + Data(#"\end{document}"#.utf8)
        let original = prefix + suffix
        let entry = try HostInputs(entry: "main.tex", source: TeXInputFile(data: original), decodedEntry: "X",
                                   dependencyLimit: 1, probeLimit: 4) { _, _ in nil }
        let cases: [(String, Data, TypesettingRequirement?)] = [
            ("other.tex", original, .unassignedInputByte),
            ("main.tex", prefix + Data(#"\catcode233=13 "#.utf8) + suffix, nil),
            ("main.tex", prefix + Data(#"{\catcode233=13 \def^^e9{Y}"#.utf8)
                + Data([0xE9, 0x7D]) + suffix, nil)
        ]
        XCTAssertNotNil(try ProjectInputs.host(entry).readIfPresent("main.tex"))
        for (file, bytes, hint) in cases {
            do {
                _ = try Baren.compileProject(entry: file, files: [:], byteFiles: [file: bytes])
                XCTFail("Unassigned octet after an explicit category")
            } catch let d as EngineDiagnostic {
                XCTAssertEqual(d.requirement, hint)
                XCTAssertNil(try entry.decodingEntry(after: d))
            }
        }
    }

    func testAnEarlierHighByteAssignmentPreventsReinterpretationAfterTheGroup() throws {
        let cases = [
            #"{\catcode233=13 \gdef^^e9{Y}}"#,
            #"{\catcode233=12 }"#,
            #"\lccode`\~=233 \lowercase{\gdef~{Y}}"#
        ]
        for setup in cases {
            let text = #"\documentclass{baren}"# + setup + #"\begin{document}X\iffalse é\fi\end{document}"#
            let original = Data(text.unicodeScalars.map { UInt8($0.value) })
            let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: original), decodedEntry: text,
                                      dependencyLimit: 1, probeLimit: 8) { _, _ in nil }
            let project = ProjectInputs.recording(.host(host), InputDependencies())
            do {
                _ = try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5)
                XCTFail("A restored category must not hide the unassigned byte")
            } catch let error as EngineDiagnostic {
                XCTAssertTrue(error.reason.contains("0xE9"))
                XCTAssertTrue(host.requiresPhysicalEncoding)
                XCTAssertNil(try host.decodingEntry(after: error))
            }
        }
    }

    func testOnlyAnImplicitDistributionSearchReportsTheObservedStems() throws {
        let graphics = #"""
        \ProvidesPackage{graphics}
        \DeclareOption{dvips}{}\ProcessOptions\relax
        \def\Gin@driver{dvips.def}\input{dvips.def}
        \def\Gin@getbase#1{\IfFileExists{\@curr@file#1}{\def\Gin@ext{#1}}{}}
        \def\Ginclude@graphics#1{%
          \def\@curr@file{#1}\let\Gin@ext\relax\let\filename@ext\relax
          \Gin@getbase{.eps}\ifx\Gin@ext\relax\Gin@getbase{.mps}\fi
          \ifx\Gin@ext\relax
            \ifdefined\explicitext\let\filename@ext\explicitext\fi
            \ifdefined\dotted
              \let\Gin@extsaved\relax\def\Gin@savedext{v2}\def\Gin@ext{.v2}%
              \Gread@generic@aux{\opened}%
            \else
              \@latex@error{Missing image}{Search exhausted}%
            \fi
          \fi}
        \def\Gread@generic@aux#1{\openin3=#1 \Gread@eps@aux}
        \def\Gread@eps@aux{\ifeof\readerstream\relax
          \@latex@error{Missing image}{No size}%
          \else\@latex@error{Missing image}{Unexpected file}\fi}
        \def\readerstream{3}
        \let\pictureprobe\Ginclude@graphics
        """#
        func check(_ prefix: String = "", name: String = "plate", option: String = "",
                   local: String? = nil, optIn: Bool = true, found: Bool = false,
                   expected: [String]? = nil, generated: Set<String> = [], delegated: Bool = false,
                   file: StaticString = #filePath, line: UInt = #line) throws {
            let main = #"""
            \documentclass{baren}\usepackage\#(option){graphics}\begin{document}
            \makeatletter\def\input@path{{../outside/}{figures/}{./plots/}}%
            \#(prefix)\pictureprobe{\#(name)}X\end{document}
            """#
            var queries: [String] = []
            let probe: HostInputs.ImageProbe = { _, _ in XCTFail("No image opened"); return false }
            let job = try HostInputs(entry: "main.tex", source: .text(main), dependencyLimit: 4, probeLimit: 24,
                                     isNonEPSImage: optIn ? probe : nil) { path, projectOnly in
                queries.append((projectOnly ? "./" : "") + path)
                switch path {
                case "graphics.sty": return (Data(graphics.utf8), local != path)
                case "dvips.def": return (Data(#"\def\Gin@extensions{.eps,.mps}"#.utf8), local != path)
                case "figures/plate.eps" where found: return (Data("Picture".utf8), false)
                default: return nil
                }
            }
            let project = ProjectInputs.recording(.host(job), InputDependencies())
            let result = Result { try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 1) }
            if found {
                _ = try result.get()
                XCTAssertFalse(queries.contains("plate.mps"))
                return
            }
            XCTAssertThrowsError(try result.get(), file: file, line: line) { error in
                let issue = error as? EngineDiagnostic
                if delegated {
                    XCTAssertEqual(issue?.reason, "LaTeX Error: Missing image", file: file, line: line)
                    XCTAssertEqual(issue?.operation, .errorMessage, file: file, line: line)
                } else {
                    XCTAssertEqual(issue?.reason, "LaTeX error: Missing image", file: file, line: line)
                }
                XCTAssertEqual(issue?.requirement, expected.map { .implicitGraphicSearch($0, generated: generated) },
                               file: file, line: line)
                XCTAssertNil(issue?.missingInput)
            }
            if let expected {
                XCTAssertEqual(queries.filter { $0.hasSuffix(".mps") }, expected.map { $0 + ".mps" })
            }
            XCTAssertFalse(queries.contains { $0.hasSuffix(".png") || $0.contains("outside") })
        }

        try check(expected: ["plate", "figures/plate", "./plots/plate"])
        // A document wrapper may pass on the text of an error. It cannot
        // forward the authority to retry a search for an image.
        try check(#"\let\saved\GenericError\def\GenericError#1#2#3#4{\saved{#1}{#2}{#3}{#4}}"#, delegated: true)
        try check(name: "./plate", expected: ["./plate"])
        try check(#"\edef\Gin@extensions{\detokenize\expandafter{\Gin@extensions}}"#,
                  expected: ["plate", "figures/plate", "./plots/plate"])
        try check(#"\def\explicitext{png}"#, name: "plate.png")
        // An unknown suffix can be part of the stem. The real driver
        // checks the unsuffixed file again in its EPS reader.
        let dotted = #"\let\dotted\relax\def\opened{plate.v2}\def\explicitext{v2}"#
        try check(dotted, name: "plate.v2", expected: ["plate.v2", "figures/plate.v2", "./plots/plate.v2"])
        try check(dotted + #"\def\readerstream{4}"#, name: "plate.v2")
        try check(dotted + #"\def\opened{other.v2}"#, name: "plate.v2")
        try check(dotted + #"\ifeof1 X\fi "#, name: "plate.v2")
        try check(dotted + #"\immediate\openout2=plate.v2 "#, name: "plate.v2")
        try check(dotted + #"\let\saved\Gread@eps@aux\def\Gread@eps@aux{\saved}"#, name: "plate.v2")
        try check(dotted, name: "plate.v2", local: "graphics.sty")
        try check(dotted, name: "plate.v2", option: "[dvips]")
        try check(dotted, name: "plate.v2", optIn: false)
        let stems = ["plate", "figures/plate", "./plots/plate"]
        try check(#"\immediate\openout2=plate.png "#, expected: stems, generated: ["plate.png"])
        try check(#"\immediate\openout2=plate.aux "#, expected: stems, generated: ["plate.aux"])
        try check(#"\immediate\openout2=./plots/plate.jpg "#, expected: stems, generated: ["plots/plate.jpg"])
        try check(#"\immediate\openout2=other.png "#, expected: stems, generated: ["other.png"])
        try check(#"\immediate\openout2=Plate.PNG "#, expected: stems, generated: ["Plate.PNG"])
        try check(found: true)
        try check(optIn: false)
        try check(option: "[dvips]")
        try check(local: "graphics.sty")
        try check(local: "dvips.def")
        try check(#"\def\Gin@extensions{.ps,.mps}"#)
        try check(#"\let\saved\Gin@getbase\def\Gin@getbase#1{\saved{#1}}"#)
        try check(#"\def\Ginclude@graphics#1{}"#)
        try check(#"\ifeof2 Closed\fi "#)
        try check(#"{\catcode239=12 }"#)
        try check(#"\immediate\openout2=plate.png \immediate\write2{Local}\immediate\closeout2 "#,
                  expected: stems, generated: ["plate.png"])
        try check(#"\IfFileExists{plate.mps}{}{}\@latex@error{Missing image}{Search exhausted}"#)
    }

    func testHostCanRejectAnIncompatibleImageBeforeTheEPSReaderConsumesText() throws {
        let graphics = #"""
        \ProvidesPackage{graphics}
        \DeclareOption{dvips}{}\ProcessOptions\relax
        \def\Gin@driver{dvips.def}\input{dvips.def}
        \def\Gread@eps#1{\Gread@generic{#1}}
        \def\Gread@generic#1{\Gread@generic@aux{#1}}
        \def\Gread@generic@aux#1{\openin1=#1 \Gread@eps@aux{#1}}
        \def\Gread@eps@aux#1{\ifeof1\else\read1 to\@tempa\fi}
        \def\probe{\Gread@eps{plate.pdf}\closein1}
        """#
        // A PDF starts with ordinary TeX comment lines. Unlike a raw
        // JPEG octet, reading that first line need not raise a lexer error.
        func check(_ prefix: String = "", option: String = "", local: String? = nil,
                   data: Data = Data("%PDF-1.5\n%%EOF\n".utf8), recognize: Bool = true, called: Bool = false,
                   pngDiagnostic: Bool = false, generated: Set<String> = []) throws {
            let main = #"""
            \documentclass{baren}\usepackage\#(option){graphics}\begin{document}
            \#(prefix)\probe X\end{document}
            """#
            var observations: [String] = []
            let job = try HostInputs(
                entry: "main.tex", source: .text(main), dependencyLimit: 3, probeLimit: 24,
                isNonEPSImage: { name, bytes in
                    observations.append(name)
                    XCTAssertEqual(bytes, data)
                    return recognize
                }
            ) { path, _ in
                switch path {
                case "graphics.sty": return (Data(graphics.utf8), local != path)
                case "dvips.def": return (Data("% driver\n".utf8), local != path)
                case "plate.pdf": return (data, false)
                default: return nil
                }
            }
            let project = ProjectInputs.recording(.host(job), InputDependencies())
            let run = Result { try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 1) }
            if called && recognize || pngDiagnostic {
                XCTAssertThrowsError(try run.get()) { error in
                    let diagnostic = error as? EngineDiagnostic
                    XCTAssertEqual(diagnostic?.point, SourcePoint(file: "plate.pdf", line: 1, column: 1))
                    XCTAssertEqual(diagnostic?.requirement, pngDiagnostic ? .pngInEPSReader :
                                   .hostImageInEPSReader(generated: generated))
                    XCTAssertNil(diagnostic?.missingInput)
                }
            } else {
                _ = try run.get()
            }
            XCTAssertTrue(job.usedInputStream)
            XCTAssertEqual(observations, called ? ["plate.pdf"] : [])
        }
        try check(called: true)
        try check(#"\immediate\openout2=second.pdf "#, called: true, generated: ["second.pdf"])
        try check(#"\immediate\openout2=fig.aux \immediate\closeout2 "#, called: true, generated: ["fig.aux"])
        try check(data: Data([0xff, 0xd8, 0xff, 0xd9]), called: true)
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"))
        try check(data: png, called: true)
        try check(data: png, recognize: false, called: true, pngDiagnostic: true)
        try check(#"\catcode"89=12 "#, data: png)
        try check(recognize: false, called: true)
        try check(#"\iffalse\ifeof1 Unused\fi\fi "#, called: true)
        try check(#"\ifeof1 Closed\fi "#)
        try check(#"\openin1=plate.pdf \closein1 "#)
        try check(#"\makeatletter\def\Gread@eps#1{\relax\Gread@generic{#1}}\makeatother "#)
        try check(#"\makeatletter\def\Gin@driver{other.def}\makeatother "#)
        try check(#"""
        \IfFileExists{plate.pdf}{Found}{Missing}
        \immediate\openout2=plate.pdf \immediate\write2{Replacement}\immediate\closeout2
        """#)
        try check(option: "[dvips]")
        try check(local: "graphics.sty")
        try check(local: "dvips.def")
    }

    func testFirstReadBelongsToOneDistributionProbeOnly() throws {
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"))
        let graphics = #"""
        \ProvidesPackage{graphics}
        \def\Gread@eps@aux#1{\ifeof1\else\read1 to\@tempa\fi}
        \def\openfigure{\openin1=figure.png }
        \def\probe{\openfigure\Gread@eps@aux{figure.png}}
        \def\negated{\openfigure\unless\ifeof1\read1 to\@tempa\fi}
        \def\check{\openfigure\ifeof1\fi}
        """#
        for (command, distribution, isolated) in [
            (#"\probe"#, true, true),
            (#"\probe"#, false, false),
            (#"\openin2=figure.png \closein2 \probe"#, true, false),
            (#"\ifeof1 Empty\fi \probe"#, true, false),
            (#"\unless\ifeof1 Open\fi \probe"#, true, false),
            (#"\iffalse\ifeof1 Empty\fi\fi \probe"#, true, true),
            (#"\negated"#, true, false),
            (#"\openfigure\ifeof1\else\read1 to\x\fi"#, true, false),
            (#"\check\read1 to\x"#, true, false)
        ] {
            let main = #"""
            \documentclass{baren}\usepackage{graphics}\begin{document}
            \#(command)\end{document}
            """#
            let host = try HostInputs(entry: "main.tex", source: .text(main),
                                      dependencyLimit: 2, probeLimit: 16) { path, _ in
                switch path {
                case "graphics.sty": return (Data(graphics.utf8), distribution)
                case "figure.png": return (png, false)
                default: return nil
                }
            }
            let project = ProjectInputs.recording(.host(host), InputDependencies())
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.point.file, "figure.png", "\(command) \(error)")
            }
            XCTAssertTrue(host.usedInputStream)
            XCTAssertEqual(host.firstProbeData(from: "graphics.sty", path: "figure.png"), isolated ? png : nil, command)
            XCTAssertNil(host.firstProbeData(from: "other.sty", path: "figure.png"))
            XCTAssertNil(host.firstProbeData(from: "graphics.sty", path: "main.tex"))
            XCTAssertNil(host.firstProbeData(from: "graphics.sty", path: "missing.png"))
        }
    }

    func testHostDistinguishesExecutedInputStreamsFromSkippedTokensAndOrdinaryInputs() throws {
        for (setup, streams) in [
            (#"\openin1=part.tex \read1 to \valueX \closein1 \valueX"#, true),
            (#"\let\reader\openin \reader1=part.tex \readline1 to \valueX \valueX"#, true),
            (#"\openin1=missing.tex "#, true),
            (#"\closein1 "#, true),
            (#"\ifeof1 Lake\else Ocean\fi "#, true),
            (#"\input{part.tex}"#, false),
            (#"\def\later{\readline1 to\x}"#, false),
            (#"\iffalse \openin1=part.tex \read1 to\x \closein1 \ifeof1\fi\fi "#, false)
        ] {
            let text = #"\documentclass{baren}\begin{document}"# + setup + #" \UnknownControl\end{document}"#
            let host = try HostInputs(entry: "main.tex", source: .text(text),
                                      dependencyLimit: 3, probeLimit: 12) { path, _ in
                path == "part.tex" ? (Data("Lake\n".utf8), false) : nil
            }
            let project = ProjectInputs.recording(.recording(.host(host), InputDependencies()), InputDependencies())
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5)) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains("UnknownControl") == true, "\(setup): \(error)")
            }
            XCTAssertEqual(host.usedInputStream, streams, setup)
            XCTAssertFalse(host.requiresPhysicalEncoding, setup)
        }
    }

    func testHostPreservesStreamUseAcrossAnIndependentRootDecoding() throws {
        let text = #"\documentclass{baren}\begin{document}\openin1=other.tex \typeout{Café}Lake\end{document}"#
        let raw = Data(text.unicodeScalars.map { UInt8($0.value) })
        let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: raw), decodedEntry: text,
                                  dependencyLimit: 2, probeLimit: 12) { _, _ in nil }
        do {
            _ = try Baren.compileProject(entry: "main.tex", project: .host(host), maxPasses: 5)
            XCTFail("The raw entry must first reject an unassigned byte")
        } catch let diagnostic as EngineDiagnostic {
            XCTAssertTrue(host.usedInputStream)
            XCTAssertFalse(host.requiresPhysicalEncoding)
            let next = try XCTUnwrap(host.decodingEntry(after: diagnostic))
            XCTAssertTrue(next.usedInputStream)
            XCTAssertFalse(next.requiresPhysicalEncoding)
            let output = try Baren.compileProject(entry: "main.tex", project: .host(next), maxPasses: 5).output
            XCTAssertEqual(output.document.messages, ["Café"])
        }
    }

    func testHostSeesByteUsageEvenOnAnUnrelatedFailure() throws {
        for (setup, locked) in [
            (#"{\catcode147=13 \def^^93{Lake}\noindent “ }\par "#, true),
            (#"% “"# + "\n", false)
        ] {
            let text = #"\documentclass{baren}\begin{document}"# + setup + #"\UnknownControl\end{document}"#
            let raw = Data(text.unicodeScalars.map { $0.value == 0x201C ? 147 : UInt8($0.value) })
            let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: raw), decodedEntry: text,
                                      dependencyLimit: 1, probeLimit: 8) { _, _ in nil }
            let project = ProjectInputs.recording(.host(host), InputDependencies())
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5)) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains("UnknownControl") == true)
            }
            host.discardFailedProfile()
            XCTAssertEqual(host.requiresPhysicalEncoding, locked, setup)
        }
    }

    func testASecondOpenOfTheRootForbidsRedecodingAcrossReadersAndPasses() throws {
        // The plain stream case must be independent of the category guard.
        for setup in ["", #"\catcode233=13 \def^^e9{Y}"#] {
            let source = "%é\n" + #"""
            \documentclass{baren}
            \begin{document}
            {\#(setup)\openin1=main.tex \readline1 to\currentline \closein1}
            \iffalse é\fi X
            \end{document}
            """#
            let input = Data(source.unicodeScalars.map { UInt8($0.value) })
            let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: input), decodedEntry: source,
                                      dependencyLimit: 1, probeLimit: 8) { _, _ in nil }
            let project = ProjectInputs.host(host)
            do {
                _ = try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5)
                XCTFail("A previous stream already observed raw input")
            } catch let diagnostic as EngineDiagnostic {
                XCTAssertEqual(diagnostic.requirement, .unassignedInputByte)
                XCTAssertTrue(diagnostic.reason.contains("0xE9"))
                XCTAssertTrue(host.requiresPhysicalEncoding)
                XCTAssertNil(try host.decodingEntry(after: diagnostic))
            }
        }
        let text = "é"
        let bytes = Data([0xE9])
        var hint = EngineDiagnostic(point: .init(file: "main.tex", line: 1, column: 1), reason: "raw")
        hint.requirement = .unassignedInputByte
        let shared = try HostInputs(entry: "main.tex", source: TeXInputFile(data: bytes), decodedEntry: text,
                                    dependencyLimit: 1, probeLimit: 8) { _, _ in nil }
        XCTAssertNil(try shared.decodingEntry(after: hint))
        for name in ["main.tex", "./main.tex"] {
            let pass = ProjectInputs.recording(.host(shared), InputDependencies())
            XCTAssertEqual(try pass.readIfPresent(name)?.file.originalBytes, bytes)
        }
        XCTAssertNil(try shared.decodingEntry(after: hint))
    }

    func testDiscardedProfileDoesNotLookLikeASecondStream() throws {
        // The first attempt stops at the font before reaching the octet.
        // A real input stream or assignment in that attempt must still win.
        for (setup, mayDecode) in [("", true), (#"{\openin1=main.tex \closein1}"#, false),
                                   (#"{\catcode233=12 }"#, false)] {
            let text = "%é\n" + #"""
            \documentclass{baren}\begin{document}
            \#(setup)\font\x=cmr10 \x X\typeout{Café}Lake
            \end{document}
            """#
            let raw = Data(text.unicodeScalars.map { UInt8($0.value) })
            var visits: [String] = []
            let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: raw), decodedEntry: text,
                                      dependencyLimit: 1, probeLimit: 32) { name, _ in
                visits.append(name)
                return name == "part" ? (Data([65]), false) : nil
            }
            func compile(_ input: HostInputs, fonts: BarenFontProfile) throws -> CompilationOutput {
                try Baren.compileProject(entry: "main.tex", project: .host(input), maxPasses: 5, fontProfile: fonts).output
            }
            XCTAssertNotNil(try ProjectInputs.host(host).readIfPresent("part"))
            XCTAssertNil(try ProjectInputs.host(host).readIfPresent("absent"))
            do {
                _ = try compile(host, fonts: .bundled)
                return XCTFail("The first profile cannot load the requested font")
            } catch let d as EngineDiagnostic {
                XCTAssertEqual(d.requirement, .stockTextFont)
                host.discardFailedProfile()
            }
            let project = ProjectInputs.host(host)
            XCTAssertNotNil(try project.readIfPresent("part"))
            XCTAssertNil(try project.readIfPresent("absent"))
            XCTAssertEqual(visits.filter { $0 == "part" || $0 == "absent" }, ["part", "absent"])
            do {
                _ = try compile(host, fonts: .computerModern)
                XCTFail("The font switch must still read the original octets first")
            } catch let d as EngineDiagnostic {
                XCTAssertTrue(d.reason.contains("0xE9"))
                let decoded = try host.decodingEntry(after: d)
                XCTAssertEqual(decoded != nil, mayDecode, setup)
                XCTAssertEqual(host.requiresPhysicalEncoding, !mayDecode, setup)
                if let decoded {
                    let actual = try compile(decoded, fonts: .computerModern)
                    let reference = try Baren.compileProject(entry: "main.tex", files: ["main.tex": text],
                                                             fontProfile: .computerModern)
                    XCTAssertEqual(try Baren.json(actual.document), try Baren.json(reference.document))
                    XCTAssertEqual(actual.document.messages, ["Café"])
                }
            }
        }
    }

    func testHostTextCanSurviveAutomaticUpTeXSelection() throws {
        try checkUpTeXEntry(explicit: false)
    }

    func testVerifiedHostTextCanStartWithUpTeX() throws {
        try checkUpTeXEntry(explicit: true)
    }

    private func checkUpTeXEntry(explicit: Bool) throws {
        // The host positively identified the coding of this root before
        // compilation. A Japanese engine alone is not that evidence.
        for (setup, mayDecode) in [("", true), (#"{\openin1=main.tex \closein1}"#, false),
                                   (#"{\catcode233=12 }"#, false)] {
            let text = #"""
            \documentclass{baren}\begin{document}
            \jfont\kana=upjisr-h at 10pt \#(setup)\typeout{Café}Lake
            \end{document}
            """#
            let raw = Data(text.unicodeScalars.map { UInt8($0.value) })
            let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: raw), decodedEntry: text,
                                      dependencyLimit: 2, probeLimit: 32) { _, _ in nil }
            func compile(_ input: HostInputs, _ profile: BarenEngineProfile) throws -> CompilationOutput {
                try Baren.compileProject(entry: "main.tex", project: .host(input), maxPasses: 5,
                                         engineProfile: profile).output
            }
            if explicit {
                host.allowVerifiedEntryForUpTeX()
            } else {
                do {
                    _ = try compile(host, .standard)
                    return XCTFail("Expected the Japanese font definition to require another engine")
                } catch let d as EngineDiagnostic {
                    XCTAssertEqual(d.requirement, .japaneseFontDefinition)
                }
                host.discardFailedProfile(verifiedTextForUpTeX: true)
            }
            do {
                _ = try compile(host, .upTeX)
                return XCTFail("upTeX cannot read the original octet")
            } catch let d as EngineDiagnostic {
                XCTAssertTrue(d.reason.contains("0xE9"), d.reason)
                let next = try host.decodingEntry(after: d)
                XCTAssertEqual(next != nil, mayDecode, setup)
                if let next {
                    let actual = try compile(next, .upTeX)
                    let expected = try Baren.compileProject(entry: "main.tex", files: ["main.tex": text],
                                                            engineProfile: .upTeX)
                    XCTAssertEqual(try Baren.json(actual.document), try Baren.json(expected.document))
                    XCTAssertEqual(actual.document.messages, expected.document.messages)
                    XCTAssertNil(try next.decodingEntry(after: d))
                }
            }
        }
    }

    func testUpTeXOptInIsLimitedToAnUnreadVerifiedRoot() throws {
        let bytes = Data([0xe9])
        let cases: [(TeXInputFile, String?, Bool, Bool)] = [
            (.bytes(bytes), "é", false, true),
            (.bytes(bytes), "é", true, false),
            (.bytes(bytes), nil, false, false),
            (.text("é"), "é", false, false),
            (.decodedUTF8("é", bytes), "é", false, false)
        ]
        for (source, candidate, readBefore, allowed) in cases {
            let host = try HostInputs(entry: "main.tex", source: source, decodedEntry: candidate,
                                      dependencyLimit: 1, probeLimit: 8) { _, _ in (bytes, false) }
            let project = ProjectInputs.host(host)
            if readBefore {
                XCTAssertFalse(try XCTUnwrap(project.readIfPresent("main.tex")).verifiedTextForUpTeX)
            }
            host.allowVerifiedEntryForUpTeX()
            host.allowVerifiedEntryForUpTeX()
            XCTAssertFalse(try XCTUnwrap(project.readIfPresent("part.tex")).verifiedTextForUpTeX)
            XCTAssertEqual(try XCTUnwrap(project.readIfPresent("main.tex")).verifiedTextForUpTeX, allowed)
        }
    }

    func testUpTeXOptInCannotClearAnEarlierHostFailure() throws {
        enum ReadError: Error { case denied }
        let host = try HostInputs(entry: "main.tex", source: .bytes(Data([0xe9])), decodedEntry: "é",
                                  dependencyLimit: 1, probeLimit: 8) { _, _ in throw ReadError.denied }
        let project = ProjectInputs.host(host)
        XCTAssertThrowsError(try project.readIfPresent("part.tex"))
        host.allowVerifiedEntryForUpTeX()
        host.discardFailedProfile(verifiedTextForUpTeX: true)
        XCTAssertThrowsError(try project.readIfPresent("main.tex")) { error in
            XCTAssertTrue(error is ReadError)
        }
    }

    func testHostRetryNeedsBothOptInAndUpTeXInJapaneseModes() throws {
        let text = #"\documentclass{baren}\begin{document}X\typeout{Café}\end{document}"#
        let raw = Data(text.unicodeScalars.map { UInt8($0.value) })
        for (profile, verified) in [(BarenEngineProfile.upTeX, false), (.pTeX, true)] {
            let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: raw), decodedEntry: text,
                                      dependencyLimit: 1, probeLimit: 16) { _, _ in nil }
            XCTAssertNotNil(try ProjectInputs.host(host).readIfPresent("main.tex"))
            host.discardFailedProfile(verifiedTextForUpTeX: verified)
            do {
                _ = try Baren.compileProject(entry: "main.tex", project: .host(host), maxPasses: 5, engineProfile: profile)
                XCTFail("The current profile has no host-approved text candidate")
            } catch let d as EngineDiagnostic {
                XCTAssertTrue(d.reason.contains("0xE9"))
                XCTAssertNil(d.requirement)
                XCTAssertNil(try host.decodingEntry(after: d))
            }
        }
    }

    func testWesternRetryIsUnavailableInJapaneseProfiles() throws {
        let raw = Data(#"\documentclass{baren}\begin{document}X\iffalse "#.utf8) +
            Data([0x82, 0xA0]) + Data(#"\fi\end{document}"#.utf8)
        let western = String(decoding: raw.map { UInt16($0) }, as: UTF16.self)
        for profile: BarenEngineProfile in [.pTeX, .upTeX] {
            let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: raw), decodedEntry: western,
                                      dependencyLimit: 1, probeLimit: 8) { _, _ in nil }
            do {
                _ = try Baren.compileProject(entry: "main.tex", project: .host(host), maxPasses: 5, engineProfile: profile)
                XCTFail("A byte in Japanese input is not evidence of a Western encoding")
            } catch let d as EngineDiagnostic {
                XCTAssertTrue(d.reason.contains("0x82"))
                XCTAssertNil(d.requirement)
                XCTAssertNil(try host.decodingEntry(after: d))
            }
        }
    }

    func testDependentByteDoesNotTriggerRootDecoding() throws {
        let text = "%é\n" + #"\documentclass{baren}\begin{document}X\input{other.tex}\end{document}"#
        let raw = Data(text.unicodeScalars.map { UInt8($0.value) })
        let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: raw), decodedEntry: text,
                                  dependencyLimit: 1, probeLimit: 8) { path, _ in
            path == "other.tex" ? (Data([0xE9]), false) : nil
        }
        do {
            _ = try Baren.compileProject(entry: "main.tex", project: .host(host), maxPasses: 5)
            XCTFail("An unassigned byte in a separate file must be diagnosed")
        } catch let d as EngineDiagnostic {
            XCTAssertEqual(d.point.file, "other.tex")
            XCTAssertEqual(d.requirement, .unassignedInputByte)
            XCTAssertNil(try host.decodingEntry(after: d))
        }
    }

    func testFileSizeKeepsPhysicalBytesAfterHostDecoding() throws {
        let source = #"\documentclass{baren}\begin{document}\iffalse é\fi\typeout{File=\pdffilesize{main.tex}}Done\end{document}"#
        let original = Data(source.unicodeScalars.map { UInt8($0.value) })
        let host = try HostInputs(entry: "main.tex", source: TeXInputFile(data: original), decodedEntry: source,
                                  dependencyLimit: 0, probeLimit: 32) { _, _ in nil }
        func compile(_ inputs: HostInputs) throws -> CompilationOutput {
            try Baren.compileProject(entry: "main.tex", project: .host(inputs), maxPasses: 5, engineProfile: .pdfTeX).output
        }
        do {
            _ = try compile(host)
            XCTFail("The original byte needs a decoding")
        } catch let diagnostic as EngineDiagnostic {
            let next = try XCTUnwrap(host.decodingEntry(after: diagnostic))
            let output = try compile(next)
            XCTAssertEqual(output.document.messages, ["File=\(original.count)"])
            let value = try XCTUnwrap(ProjectInputs.host(next).readIfPresent("main.tex")?.file)
            XCTAssertEqual(value.originalBytes, original)
            XCTAssertEqual(value.byteCount, source.utf8.count)
            XCTAssertGreaterThan(value.byteCount, value.physicalByteCount)
            XCTAssertFalse(value.sameBytes(as: .decodedUTF8("different", original)))
        }
    }

    func testHostSnapshotsKeepSeparateProjectAndPNGBudgetsAcrossRetries() throws {
        // Only the envelope determines storage. These are not for rendering.
        func envelope(_ count: Int) -> Data {
            var data = Data([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82])
            data.append(Data(repeating: 0, count: count - 28))
            data.append(contentsOf: [0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130])
            return data
        }
        let limit = ProjectInputs.fileLimit
        let png = envelope(limit)
        let text = Data(repeating: 32, count: limit)
        let raw = TeXInputFile(data: Data([0xED]))
        var diagnostic = EngineDiagnostic(point: .init(file: "main.tex", line: 1, column: 1), reason: "raw")
        diagnostic.requirement = .unassignedInputByte
        for extra in ["extra.png", "extra.tex", "fake.png", "upper.PNG", "large.png"] {
            var calls: [String] = []
            let host = try HostInputs(entry: "main.tex", source: raw, decodedEntry: "í",
                                      dependencyLimit: 17, probeLimit: 17) { path, _ in
                calls.append(path)
                switch path {
                case "extra.tex": return (Data([32]), false)
                case "fake.png": return (Data(png.dropLast()), false)
                case "large.png": return (envelope(limit + 1), false)
                case "last.tex": return (Data(text.dropLast(2)), false)
                default: return path.hasSuffix(".tex") ? (text, true) : (png, false)
                }
            }
            let project = ProjectInputs.host(host)
            for i in 0..<7 {
                XCTAssertNotNil(try project.readIfPresent("text\(i).tex"))
                XCTAssertNotNil(try project.readIfPresent("image\(i).png"))
            }
            host.discardFailedProfile()
            XCTAssertNotNil(try project.readIfPresent("main.tex"))
            XCTAssertNotNil(try project.readIfPresent("./image0.png"))
            XCTAssertNotNil(try project.readIfPresent("image7.png"))
            XCTAssertNotNil(try project.readIfPresent("last.tex"))
            let next = try XCTUnwrap(host.decodingEntry(after: diagnostic))
            let retry = ProjectInputs.host(next)
            XCTAssertNotNil(try retry.readIfPresent("./image7.png"))
            XCTAssertNotNil(try retry.readIfPresent("text0.tex"))
            XCTAssertEqual(calls.count, 16)
            let message: String
            switch extra {
            case "large.png": message = "Input exceeds 1 MiB: "
            case "extra.png": message = "Baren PNG inputs exceed 8 MiB: "
            default: message = "Baren project inputs exceed 8 MiB including the main file: "
            }
            for query in [extra, "image0.png"] {
                XCTAssertThrowsError(try retry.readIfPresent(query, conditional: true)) { error in
                    XCTAssertEqual((error as? BarenError)?.requirement, .hostInputLimit)
                    XCTAssertEqual((error as? BarenError)?.description, message + extra)
                }
            }
            XCTAssertEqual(calls.count, 17)
            XCTAssertThrowsError(try next.decodingEntry(after: diagnostic))
        }
    }

    func testHostDecodingChargesTheLargerRepresentationFromTheFirstAttempt() throws {
        let original = Data([0xED])
        let full = Data(repeating: 32, count: ProjectInputs.fileLimit)
        func input(_ text: String?) throws -> HostInputs {
            try HostInputs(entry: "main.tex", source: TeXInputFile(data: original), decodedEntry: text,
                           dependencyLimit: 9, probeLimit: 10) { name, _ in
                switch name {
                case "last": return (full.dropLast(2), false)
                case "one": return (Data([65]), false)
                default: return (full, false)
                }
            }
        }
        XCTAssertThrowsError(try input(String(repeating: "é", count: ProjectInputs.fileLimit)))
        var diagnostic = EngineDiagnostic(point: .init(file: "main.tex", line: 1, column: 1), reason: "raw")
        let host = try input("í")
        XCTAssertNil(try host.decodingEntry(after: diagnostic))
        diagnostic.requirement = .unassignedInputByte
        XCTAssertNil(try input(nil).decodingEntry(after: diagnostic))
        let project = ProjectInputs.host(host)
        XCTAssertNotNil(try project.readIfPresent("main.tex"))
        for i in 0..<7 { XCTAssertNotNil(try project.readIfPresent("part\(i)")) }
        XCTAssertNotNil(try project.readIfPresent("last"))
        let next = try XCTUnwrap(host.decodingEntry(after: diagnostic))
        XCTAssertThrowsError(try ProjectInputs.host(next).readIfPresent("one"))
        XCTAssertThrowsError(try project.readIfPresent("one"))
        XCTAssertThrowsError(try host.decodingEntry(after: diagnostic))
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
