#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Each job has a single source of inputs and uses stable relative names in its
/// diagnostics. The virtual project is also useful for an editor's unsaved text.
enum ProjectInputs {
    case memory([String: TeXInputFile])
    case portable(files: [String: TeXInputFile], origins: [String: String], distributionFiles: Set<String>, fileTimes: [String: BarenFileTime] = [:], stockMetrics: [String: TeXInputFile] = [:])
    case host(HostInputs)
    indirect case recording(ProjectInputs, InputDependencies)
    #if !os(WASI)
    case directory(URL)
    case distribution(project: URL, tree: TeXSourceTree)
    #endif

    static let fileCountLimit = 256
    static let fileLimit = 1_048_576
    static let jobLimit = 8 * fileLimit
    static let rasterLimit = 8 * fileLimit

    // Project storage and portable capture count the same physical bytes.
    // Header recognition allocates a budget only. Painting still validates
    // every chunk, the complete compressed stream and the decoded work.
    struct ByteBudget {
        private var ordinary = 0
        private var raster = 0

        mutating func add(_ count: Int, png: Bool = false) -> Bool {
            if png {
                guard count <= rasterLimit - raster else { return false }
                raster += count
            } else {
                guard count <= jobLimit - ordinary else { return false }
                ordinary += count
            }
            return true
        }
    }

    /// Swift String equality folds canonical Unicode spellings. Virtual paths
    /// retain their UTF-8 spelling, so a lookup must not silently select an
    /// equivalent but differently encoded key.
    static func checkPathSpelling<Value>(_ path: String, in files: [String: Value]) throws {
        if let index = files.index(forKey: path),
           !files[index].key.utf8.elementsEqual(path.utf8) {
            throw BarenError("Canonically equivalent Unicode filenames are unsupported: " + path)
        }
    }

    var isEditorInput: Bool {
        switch self {
        case .memory, .portable: return true
        default: return false
        }
    }

    func checkPathSpelling(_ path: String) throws {
        switch self {
        case let .recording(base, dependencies):
            try base.checkPathSpelling(path)
            dependencies.recordSpelling(path)
        case .host(let inputs): try inputs.checkSpelling(path)
        case let .memory(files), let .portable(files, _, _, _, _):
            try Self.checkPathSpelling(path, in: files)
        #if !os(WASI)
        case .directory, .distribution: break
        #endif
        }
    }

    init(files: [String: String], byteFiles: [String: Data] = [:], origins: [String: String] = [:],
         distributionFiles: [String] = [], fileTimes: [String: BarenFileTime] = [:], stockTimesMetric: Data? = nil,
         stockT1Metrics: [String: Data] = [:]) throws {
        guard files.count + byteFiles.count <= Self.fileCountLimit else { throw BarenError("Project file count exceeds 256") }
        var normalized: [String: TeXInputFile] = [:]
        var budget = ByteBudget()
        func insert(_ name: String, size: Int, png: Bool = false, file: @autoclosure () -> TeXInputFile) throws {
            let path = try Self.relativePath(name)
            guard normalized[path] == nil else { throw BarenError("Duplicate project path: " + path) }
            guard size <= Self.fileLimit else { throw BarenError("Input exceeds 1 MiB: " + path) }
            guard budget.add(size, png: png) else { throw BarenError("Job input limit exceeded") }
            // Preflight the physical size before decoding or taking an owned copy.
            normalized[path] = file()
        }
        for (name, value) in files {
            try insert(name, size: value.utf8.count, file: .text(value))
        }
        for (name, data) in byteFiles {
            try insert(name, size: data.count, png: TeXInputFile.hasPNGEnvelope(data, path: name), file: TeXInputFile(data: data))
        }
        var metrics: [String: TeXInputFile] = [:]
        func addMetric(_ name: String, _ data: Data) throws {
            guard data.count <= Self.fileLimit, budget.add(data.count) else {
                throw BarenError("Stock T1 metric evidence exceeds the project input limit")
            }
            metrics[name] = TeXInputFile(data: data)
        }
        if let stockTimesMetric { try addMetric(StockT1Metric.timesRoman, stockTimesMetric) }
        for (name, data) in stockT1Metrics {
            guard name != StockT1Metric.timesRoman, StockT1Metric.faces[name] != nil else {
                throw BarenError("Invalid stock T1 metric name: " + name)
            }
            try addMetric(name, data)
        }
        var normalizedOrigins: [String: String] = [:]
        for (name, origin) in origins {
            let path = try Self.relativePath(name)
            guard normalized[path] != nil, normalizedOrigins[path] == nil else {
                throw BarenError("Invalid input origin key: " + name)
            }
            // Provenance is an opaque label, never an I/O path. Exporters can
            // prepend texmf-dist/ to an already maximal relative filename.
            normalizedOrigins[path] = origin
        }
        var distributed = Set<String>()
        for name in distributionFiles {
            let path = try Self.relativePath(name)
            guard normalized[path] != nil, distributed.insert(path).inserted else {
                throw BarenError("Invalid distribution input key: " + name)
            }
        }
        var times: [String: BarenFileTime] = [:]
        for (name, time) in fileTimes {
            let path = try Self.relativePath(name)
            try Self.checkPathSpelling(path, in: normalized)
            guard normalized[path] != nil, times[path] == nil, time.pdfString != nil else {
                throw BarenError("Invalid input modification time: " + name)
            }
            times[path] = time
        }
        self = normalizedOrigins.isEmpty && distributed.isEmpty && times.isEmpty && metrics.isEmpty ? .memory(normalized)
            : .portable(files: normalized, origins: normalizedOrigins, distributionFiles: distributed, fileTimes: times,
                        stockMetrics: metrics)
    }

    static func relativePath(_ name: String) throws -> String {
        let parts = name.split(separator: "/")
        guard name.utf8.count <= 1024, !name.hasPrefix("/"), !name.contains("\0"),
              !parts.contains("..") else { throw BarenError("Invalid project path: " + name) }
        let path = parts.filter { $0 != "." }.joined(separator: "/")
        guard !path.isEmpty else { throw BarenError("Invalid project path: " + name) }
        return path
    }

    func read(_ name: String) throws -> (path: String, text: String) {
        guard let file = try readIfPresent(name) else { throw BarenError("Cannot read input: " + name) }
        return (file.path, try file.text)
    }

    func readIfPresent(_ name: String, conditional: Bool = false) throws -> ResolvedInput? {
        let relative = try Self.relativePath(name)
        try checkPathSpelling(relative)
        // A leading ./ is a lookup instruction, even though the resolved path
        // is canonical. LaTeX filecontents[nosearch] relies on this distinction.
        let projectOnly = name.hasPrefix("./")
        let query = projectOnly ? "./" + relative : relative
        switch self {
        case let .recording(base, dependencies):
            do {
                let input = try base.readIfPresent(query, conditional: conditional)
                dependencies.record(query, input, conditional: conditional)
                return input
            } catch {
                dependencies.invalidate()
                throw error
            }
        case .host(let inputs):
            return try inputs.read(relative, projectOnly: projectOnly)
        case .memory(let files):
            guard let file = files[relative] else { return nil }
            return ResolvedInput(path: relative, file: file, origin: relative)
        case let .portable(files, origins, distributionFiles, times, _):
            let origin = origins[relative] ?? relative
            let distributed = distributionFiles.contains(relative)
            if projectOnly && distributed { return nil }
            guard let file = files[relative] else { return nil }
            return ResolvedInput(path: relative, file: file, origin: origin, isDistribution: distributed, modificationTime: times[relative])
        #if !os(WASI)
        case .directory(let root):
            return try Self.readDisk(relative, root: root, conditional: conditional)
        case let .distribution(root, tree):
            if let local = try Self.readDisk(relative, root: root, conditional: conditional) { return local }
            if projectOnly { return nil }
            return try tree.read(relative).map { ResolvedInput(path: relative, file: $0.file, origin: $0.origin, isDistribution: true, modificationTime: $0.modificationTime) }
        #endif
        }
    }

    /// This lookup never searches TeX inputs or the project directory.
    func distributionStockMetric(_ name: String) throws -> ResolvedInput? {
        guard let path = StockT1Metric.faces[name]?.path else {
            throw BarenError("Invalid stock T1 metric name: " + name)
        }
        let metric: TeXInputFile?
        switch self {
        case let .recording(base, dependencies):
            do {
                let input = try base.distributionStockMetric(name)
                dependencies.recordStockMetric(name, input)
                return input
            } catch {
                dependencies.invalidate()
                throw error
            }
        case .memory, .host: return nil
        case let .portable(_, _, _, _, metrics): metric = metrics[name]
        #if !os(WASI)
        case .directory: return nil
        case let .distribution(_, tree): metric = try Self.readDisk(path, root: tree.root)?.file
        #endif
        }
        return metric.map { ResolvedInput(path: path, file: $0,
            origin: "texmf-dist/" + path, isDistribution: true) }
    }

    #if !os(WASI)
    static func sources(root: URL, texmf: URL?, engineProfile: BarenEngineProfile = .standard) throws -> Self {
        let directory = root.standardizedFileURL.resolvingSymlinksInPath()
        if let texmf { return .distribution(project: directory, tree: try TeXSourceTree(root: texmf, engineProfile: engineProfile)) }
        return .directory(directory)
    }

    static func readDisk(_ name: String, root: URL, conditional: Bool = false) throws -> ResolvedInput? {
        let relative = try relativePath(name)
        let candidate = root.appendingPathComponent(relative)
        let url = candidate.standardizedFileURL.resolvingSymlinksInPath()
        let prefix = root.path == "/" ? "/" : root.path + "/"
        guard url.path.hasPrefix(prefix) else { throw BarenError("Input is outside project: " + name) }
        let path = String(url.path.dropFirst(prefix.count))
        let attr: [FileAttributeKey: Any]
        do { attr = try FileManager.default.attributesOfItem(atPath: url.path) }
        catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && [4,260].contains(error.code) { return nil }
            throw BarenError("Cannot inspect project file: " + name)
        }
        // A directory is not a TeX file candidate. Continue the conditional
        // search only for an actual in-project directory, never through an
        // alias. Unknown types, oversized files and read errors still fail.
        if conditional, attr[.type] as? FileAttributeType == .typeDirectory,
           candidate.path.utf8.elementsEqual(url.path.utf8) { return nil }
        guard attr[.type] as? FileAttributeType == .typeRegular,
              let size = attr[.size] as? NSNumber, size.int64Value <= Int64(Self.fileLimit) else {
            throw BarenError("Input must be a regular file of at most 1 MiB: " + name)
        }
        guard let data = try? Data(contentsOf: url), data.count <= Self.fileLimit else {
            throw BarenError("Cannot read input: " + name)
        }
        let modified = (attr[.modificationDate] as? Date).flatMap {
            Int64(exactly: $0.timeIntervalSince1970.rounded(.down)).flatMap(BarenFileTime.disk)
        }
        return ResolvedInput(path: path, file: TeXInputFile(data: data), origin: path, modificationTime: modified)
    }
    #endif
}
