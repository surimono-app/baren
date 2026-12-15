#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// A bounded observation of one failed job. This is intentionally a different
/// request from an editable project. It contains no expected diagnostic, and
/// replay can never publish a document, even if compilation now succeeds.
package struct StoppedProject: Codable {
    let project: PortableProject
    let found: [String]
    let missing: [String]
    let timeoutMilliseconds: Int?

    private static func observe(_ settings: PortableProject, inputs: ProjectInputs) throws -> (InputDependencies, String) {
        let profile = try BarenEngineProfile.resolve(latexEngine: settings.latexEngine, engineProfile: settings.engineProfile)
        let reads = InputDependencies()
        do {
            _ = try Baren.compileProject(entry: settings.entry, project: .recording(inputs, reads),
                maxPasses: settings.maxPasses ?? 5, fontProfile: settings.fontProfile ?? .bundled,
                engineProfile: profile, readerLayout: settings.readerLayout,
                generateBibliography: settings.generateBibliography ?? false,
                generateIndex: settings.generateIndex ?? false, indexStyle: settings.indexStyle)
        } catch {
            try JobDeadline.check()
            guard reads.cacheable, case .found? = reads.files[settings.entry] else {
                throw BarenError("Cannot capture a stable input trace for this stop: " + String(describing: error))
            }
            return (reads, String(describing: error))
        }
        throw BarenError("Diagnostic replay requires a stopped compilation")
    }

    private static func queries(_ reads: InputDependencies) -> (found: [String], missing: [String]) {
        var found: [String] = [], missing: [String] = []
        for name in reads.files.keys.sorted() {
            if case .found? = reads.files[name] { found.append(name) }
            else { missing.append(name) }
        }
        return (found, missing)
    }

    private func inputs() throws -> ProjectInputs {
        try ProjectInputs(files: project.files, byteFiles: project.byteFiles ?? [:], origins: project.origins,
                          distributionFiles: project.distributionFiles ?? [], fileTimes: project.fileTimes ?? [:],
                          stockTimesMetric: project.stockTimesMetric)
    }

    #if !os(WASI)
    package static func capture(entry: String, root: URL, texmf: URL? = nil, maxPasses: Int = 5,
                                fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard,
                                latexEngine: LaTeXEngine? = nil, readerLayout: ReaderPageLayout? = nil,
                                generateBibliography: Bool = false, generateIndex: Bool = false,
                                indexStyle: String? = nil, timeoutMilliseconds: Int? = nil) throws -> (StoppedProject, String) {
        func settings(text: [String: String] = [:], bytes: [String: Data] = [:],
                      origins: [String: String] = [:], distributed: Set<String> = []) -> PortableProject {
            PortableProject(entry: entry, files: text, origins: origins, distributionFiles: distributed.sorted(),
                byteFiles: bytes, fontProfile: fontProfile, engineProfile: engineProfile, latexEngine: latexEngine,
                readerLayout: readerLayout, generateBibliography: generateBibliography, generateIndex: generateIndex,
                indexStyle: indexStyle, maxPasses: maxPasses)
        }
        return try Baren.withTimeLimit(milliseconds: timeoutMilliseconds) {
            let source = try ProjectInputs.sources(root: root, texmf: texmf, engineProfile: engineProfile)
            let (reads, diagnostic) = try observe(settings(), inputs: source)
            let queries = queries(reads)
            var text: [String: String] = [:], bytes: [String: Data] = [:], origins: [String: String] = [:]
            var distributed = Set<String>()
            for (name, observation) in reads.files {
                guard case let .found(path, file, origin, isDistribution) = observation else { continue }
                guard try ProjectInputs.relativePath(name).utf8.elementsEqual(path.utf8) else {
                    throw BarenError("Cannot replay a project file alias: " + name)
                }
                switch file {
                case .text(let value): text[path] = value
                case .bytes(let data), .decodedUTF8(_, let data): bytes[path] = data
                }
                origins[path] = origin
                if isDistribution { distributed.insert(path) }
            }
            var packet = settings(text: text, bytes: bytes, origins: origins, distributed: distributed)
            if case let .found(_, file, _, _)? = reads.stockTimesMetric { packet.stockTimesMetric = file.originalBytes }
            if !reads.fileTimes.isEmpty { packet.fileTimes = reads.fileTimes }
            let stop = Self(project: packet, found: queries.found, missing: queries.missing, timeoutMilliseconds: timeoutMilliseconds)
            // Explicit ./ queries and distribution lookups can refer to the
            // same virtual key. Require that every answer survives export.
            let portable = try stop.inputs()
            for (name, observation) in reads.files {
                guard observation.matches(try portable.readIfPresent(name)) else {
                    throw BarenError("Cannot reproduce project lookup: " + name)
                }
            }
            if let metric = reads.stockTimesMetric, !metric.matches(try portable.distributionStockTimesMetric()) {
                throw BarenError("Cannot reproduce the stock Times distribution metric")
            }
            return (stop, diagnostic)
        }
    }
    #endif

    package func replay() throws -> String {
        try Baren.withTimeLimit(milliseconds: timeoutMilliseconds) {
            let (reads, diagnostic) = try Self.observe(project, inputs: inputs())
            let queries = Self.queries(reads)
            guard found.elementsEqual(queries.found, by: { $0.utf8.elementsEqual($1.utf8) }),
                  missing.elementsEqual(queries.missing, by: { $0.utf8.elementsEqual($1.utf8) }) else {
                throw BarenError("Diagnostic replay input lookups differ")
            }
            return diagnostic
        }
    }
}
