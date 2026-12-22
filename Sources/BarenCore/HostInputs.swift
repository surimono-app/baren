#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// A single invocation's immutable view of files supplied by a confined host.
/// The host prefers the project over the distribution. A nil result means
/// "absent", never "access denied". Generated streams live above this layer.
final class HostInputs {
    typealias Lookup = (_ relative: String, _ projectOnly: Bool) throws -> (data: Data, distribution: Bool)?
    /// A host with file metadata supplies it from the same read as the bytes.
    /// Virtual files need not have a date. Never query a path a second time.
    typealias SnapshotLookup = (_ relative: String, _ projectOnly: Bool) throws
        -> (data: Data, distribution: Bool, modificationTime: BarenFileTime?)?

    // A confined host may identify formats it can handle outside the
    // EPS scanner. Classification never provides tokens or a replacement
    // graphic. Recognize the signature even for damaged or oversized
    // inputs. Validate before offering another renderer, after the typed
    // failure. A negative answer continues normal TeX stream processing.
    typealias ImageProbe = (_ path: String, _ bytes: Data) -> Bool
    private let isNonEPSImage: ImageProbe?

    private let prior: RetryBudget?
    private var dependencyCount: Int
    private var probeCount: Int
    private let entrySize: Int
    private let entryPath: String
    private var decodedEntry: String?
    private var entryWasRead = false
    // Opt in only when the host picked a Japanese profile after an
    // earlier operation failed. An explicit profile is authoritative.
    var validatesInferredJapaneseEngine = false
    // The host may request a missing .bbl without replacing a supplied one.
    // This is separate from an explicit request to regenerate a bibliography.
    var generatesMissingBibliography = false
    // This observation belongs to the invocation, including failed profiles.
    // False means no step has run yet, not that the document needs none.
    fileprivate(set) var usedBibliographyTool = false
    // After a byte assignment or an independent read of the raw entry,
    // even a failed compilation must not be retried by a text-only host.
    // Consuming a valid decoding candidate alone is not such a restriction.
    private(set) var requiresPhysicalEncoding = false
    // A single distribution probe is distinct from streams that have
    // supplied text or governed an arbitrary document conditional. Always
    // record the use, including failed opens and attempted reads.
    enum StreamOperation { case open, eof, read, other }
    private enum StreamHistory {
        case unused, opened(String), checked(String), firstRead(String), other
    }
    private var streams = StreamHistory.unused

    var usedInputStream: Bool {
        if case .unused = streams { return false }
        return true
    }

    fileprivate func recordStream(_ operation: StreamOperation, from file: String) {
        switch (streams, operation) {
        case (.unused, .open) where files[file]?.isDistribution == true: streams = .opened(file)
        case (.opened(let owner), .eof) where owner == file: streams = .checked(file)
        case (.checked(let owner), .read) where owner == file: streams = .firstRead(file)
        default: streams = .other
        }
    }

    // Use only after identifying the first read, before returning any
    // tokens. Even a binary image format may begin with valid UTF-8.
    func firstProbeData(from distribution: String, path: String) -> Data? {
        guard case .firstRead(let file) = streams, file == distribution,
              failure == nil, path != entryPath, let input = files[path], !input.isDistribution else { return nil }
        return input.file.originalBytes
    }
    private var distributionGraphics: Bool {
        files["dvips.def"]?.isDistribution == true && files["graphics.sty"]?.isDistribution == true &&
            files["graphics.cfg"]?.isDistribution != false && files["graphicx.sty"]?.isDistribution != false
    }

    private var canReportGraphics: Bool {
        isNonEPSImage != nil && !requiresPhysicalEncoding && failure == nil && distributionGraphics
    }

    fileprivate var permitsGraphicsSearch: Bool { !usedInputStream && canReportGraphics }

    fileprivate var checkedMissingGraphic: Bool {
        guard case .checked("graphics.sty") = streams else { return false }
        return canReportGraphics
    }

    fileprivate func rejectsEPSScan(of path: String) -> Bool {
        guard let isNonEPSImage, !requiresPhysicalEncoding, distributionGraphics,
              let data = firstProbeData(from: "graphics.sty", path: path) else { return false }
        return isNonEPSImage(path, data)
    }

    private let lookup: SnapshotLookup
    private let dependencyLimit: Int
    private let probeLimit: Int
    private var budget = ProjectInputs.ByteBudget()
    private var files: [String: ResolvedInput]
    private var probed = Set<String>()
    private(set) var failure: Error?

    /// An explicit retry can see newly installed packages. Retain only
    /// charges and identities, never a readable file or a grant. Each new
    /// attempt must open every input it needs under current permissions.
    struct RetryBudget: Sendable {
        fileprivate struct Identity: Sendable, Equatable {
            let distribution: Bool
            let digest: String
            let modificationTime: BarenFileTime?
            init(_ input: ResolvedInput) {
                modificationTime = input.modificationTime
                distribution = input.isDistribution
                digest = DisplayCatalogDigest.sha256(input.file.originalBytes)
            }
        }

        fileprivate static func changed(_ earlier: Identity, _ query: String) -> BarenError {
            let source = earlier.distribution ? "Distribution" : "Project"
            return BarenError(source + " input changed during retry: " + query)
        }

        fileprivate let entry: String
        fileprivate let entrySize: Int
        fileprivate let dependencyLimit: Int
        fileprivate let probeLimit: Int
        fileprivate let bytes: ProjectInputs.ByteBudget
        fileprivate let files: [String: Identity]
        fileprivate let probes: Set<String>
        fileprivate let usedBibliographyTool: Bool
    }

    /// Capture only when a retry is needed. A successful single attempt
    /// pays no digest cost. Misses count as queries but do not promise that
    /// a file will still be absent after the host resolves a dependency.
    func budgetForRetry() throws -> RetryBudget {
        if let failure { throw failure }
        try JobDeadline.check()
        var previous = prior?.files ?? [:]
        for (name, input) in files where previous[name] == nil {
            previous[name] = RetryBudget.Identity(input)
            try JobDeadline.check()
        }
        return RetryBudget(entry: entryPath, entrySize: entrySize,
                           dependencyLimit: dependencyLimit, probeLimit: probeLimit,
                           bytes: budget, files: previous, probes: probed.union(prior?.probes ?? []),
                           usedBibliographyTool: usedBibliographyTool)
    }

    static func fileLimitError(_ query: String) -> BarenError {
        limitError("Input exceeds 1 MiB: " + query)
    }

    static func byteLimitError(_ query: String, png: Bool) -> BarenError {
        if png { return limitError("Baren PNG inputs exceed 8 MiB: " + query) }
        return limitError("Baren project inputs exceed 8 MiB including the main file: " + query)
    }

    static func limitError(_ message: String) -> BarenError {
        var error = BarenError(message)
        error.requirement = .hostInputLimit
        return error
    }

    convenience init(entry: String, source: TeXInputFile, decodedEntry: String? = nil,
                     dependencyLimit: Int, probeLimit: Int, resuming prior: RetryBudget? = nil,
                     isNonEPSImage: ImageProbe? = nil, lookup: @escaping Lookup) throws {
        try self.init(snapshotLookup: { path, local in
            try lookup(path, local).map { ($0.data, $0.distribution, nil) }
        }, entry: entry, source: source, decodedEntry: decodedEntry, dependencyLimit: dependencyLimit,
           probeLimit: probeLimit, resuming: prior, isNonEPSImage: isNonEPSImage)
    }

    // The entry can be an unsaved buffer. Supply a time only for a known
    // snapshot of the bytes being compiled, never for a backing path alone.
    init(snapshotLookup lookup: @escaping SnapshotLookup, entry: String, source: TeXInputFile,
         entryModificationTime: BarenFileTime? = nil, decodedEntry: String? = nil, dependencyLimit: Int, probeLimit: Int,
         resuming prior: RetryBudget? = nil, isNonEPSImage: ImageProbe? = nil) throws {
        let path = try ProjectInputs.relativePath(entry)
        entryPath = path
        // Keep the host's pre-existing UTF-8 limit even when a single-byte
        // file is smaller and succeeds without a second attempt.
        self.decodedEntry = decodedEntry
        let size = max(source.byteCount, decodedEntry?.utf8.count ?? 0)
        guard size <= ProjectInputs.fileLimit else { throw Self.fileLimitError(path) }
        entrySize = size
        self.prior = prior
        let root = ResolvedInput(path: path, file: source, origin: path, modificationTime: entryModificationTime)
        self.dependencyLimit = min(dependencyLimit, ProjectInputs.fileCountLimit - 1, prior?.dependencyLimit ?? .max)
        self.probeLimit = min(probeLimit, 1024, prior?.probeLimit ?? .max)
        if let prior {
            try JobDeadline.check()
            guard prior.entry.utf8.elementsEqual(path.utf8), prior.entrySize == size,
                  prior.files[path] == RetryBudget.Identity(root) else {
                throw BarenError("Main input changed during retry: " + path)
            }
            usedBibliographyTool = prior.usedBibliographyTool
            dependencyCount = prior.files.count - 1
            probeCount = prior.probes.count
            guard dependencyCount <= self.dependencyLimit, probeCount <= self.probeLimit else {
                throw Self.limitError("Existing input exceeds retry limits: " + path)
            }
            budget = prior.bytes
        } else {
            guard budget.add(size) else { throw Self.fileLimitError(path) }
            dependencyCount = 0
            probeCount = 0
        }
        files = [path: root]
        self.isNonEPSImage = isNonEPSImage
        self.lookup = lookup
    }

    // A host may already have a lossless decoding of a single-byte root.
    // Start a separate job only for the root's own unassigned byte. Keep
    // the lookup results and the original reservation across this restart.
    func decodingEntry(after diagnostic: EngineDiagnostic) throws -> HostInputs? {
        if let failure { throw failure }
        guard entryWasRead, diagnostic.requirement == .unassignedInputByte,
              diagnostic.point.file.utf8.elementsEqual(entryPath.utf8),
              let decodedEntry, let entry = files[entryPath], case .bytes(let original) = entry.file else { return nil }
        try JobDeadline.check()
        let next = try HostInputs(snapshotLookup: lookup, entry: entryPath,
                                  source: .decodedUTF8(decodedEntry, original), entryModificationTime: entry.modificationTime,
                                  dependencyLimit: dependencyLimit, probeLimit: probeLimit, resuming: prior,
                                  isNonEPSImage: isNonEPSImage)
        self.decodedEntry = nil
        next.budget = budget
        next.dependencyCount = dependencyCount
        next.probeCount = probeCount
        next.probed = probed
        next.streams = streams
        next.validatesInferredJapaneseEngine = validatesInferredJapaneseEngine
        next.generatesMissingBibliography = generatesMissingBibliography
        next.usedBibliographyTool = usedBibliographyTool
        for (name, input) in files where name != entryPath { next.files[name] = input }
        return next
    }

    // After the host has discarded a failed job and selected another
    // profile, its initial read is not a second stream in the new job.
    // A real reopen or byte assignment has already cleared decodedEntry.
    // Never restore it, clear a failure, or reset dependencies and limits.
    func discardFailedProfile(verifiedTextForUpTeX: Bool = false) {
        guard failure == nil, decodedEntry != nil else { return }
        entryWasRead = false
        if verifiedTextForUpTeX { allowVerifiedEntryForUpTeX() }
    }

    // A host can identify the encoding before selecting upTeX, whether
    // selected explicitly or after a failed profile. Never enable a retry
    // for an already consumed root, a dependency, or an opened stream.
    func allowVerifiedEntryForUpTeX() {
        guard failure == nil, !entryWasRead, decodedEntry != nil,
              case .bytes = files[entryPath]?.file else { return }
        files[entryPath]?.verifiedTextForUpTeX = true
    }

    fileprivate func retainPhysicalEncoding() {
        requiresPhysicalEncoding = true
        decodedEntry = nil
    }

    func checkSpelling(_ path: String) throws {
        if let failure { throw failure }
        do {
            try ProjectInputs.checkPathSpelling(path, in: files)
            // Swift compares canonically equivalent keys as equal. Preserve
            // the physical spelling of misses, including across ./ lookups.
            for query in [path, "./" + path] {
                if let index = probed.firstIndex(of: query),
                   !probed[index].utf8.elementsEqual(query.utf8) {
                    throw BarenError("Canonically equivalent Unicode filenames are unsupported: " + path)
                }
            }
        } catch {
            failure = error
            throw error
        }
    }

    // ProjectInputs normalizes the query and checks its spelling first.
    func read(_ path: String, projectOnly: Bool) throws -> ResolvedInput? {
        if let failure { throw failure }
        do {
            try JobDeadline.check()
            if let input = files[path], !projectOnly || !input.isDistribution {
                // Another open may have observed the original octets through
                // a stream, metadata probe or earlier pass of this job.
                // The current reader alone cannot certify a new decoding.
                if decodedEntry != nil, path == entryPath {
                    if entryWasRead { retainPhysicalEncoding() }
                    entryWasRead = true
                }
                return input
            }
            let query = projectOnly ? "./" + path : path
            if probed.contains(query) { return nil }
            if let previous = prior?.probes {
                for name in [path, "./" + path] {
                    if let i = previous.firstIndex(of: name), !previous[i].utf8.elementsEqual(name.utf8) {
                        throw BarenError("Canonically equivalent Unicode filenames are unsupported: " + path)
                    }
                }
            }
            if prior?.probes.contains(query) != true {
                guard probeCount < probeLimit else {
                    throw Self.limitError("Baren file lookup limit exceeded (\(probeLimit)): " + query)
                }
                probeCount += 1
            }
            probed.insert(query)
            if files[path]?.isDistribution == true { return nil }
            let item = try lookup(path, projectOnly)
            try JobDeadline.check()
            let earlier = prior?.files[path]
            guard let item else {
                if let earlier, !projectOnly || !earlier.distribution {
                    throw RetryBudget.changed(earlier, query)
                }
                return nil
            }
            guard !projectOnly || !item.distribution else {
                throw BarenError("Expected a project file: " + path)
            }
            // An earlier project-only miss permits a distribution hit, but
            // the two lookups cannot disagree on a physical project file.
            let other = projectOnly ? path : "./" + path
            guard item.distribution || !probed.contains(other) else {
                throw BarenError("Project input changed during compilation: " + path)
            }
            let size = item.data.count
            guard earlier != nil || dependencyCount < dependencyLimit else {
                throw Self.limitError("Baren dependency file limit exceeded (\(dependencyLimit)): " + query)
            }
            guard size <= ProjectInputs.fileLimit else {
                throw Self.fileLimitError(query)
            }
            // Classify the owned snapshot once, after the per-file check.
            // A PNG envelope selects storage only. Decoding and repeated
            // interpreter reads still have their own limits.
            let file = TeXInputFile(data: item.data)
            let png = file.hasPNGEnvelope(path: path)
            let input = ResolvedInput(path: path, file: file, origin: path, isDistribution: item.distribution,
                                      modificationTime: item.modificationTime)
            if let earlier {
                guard earlier == RetryBudget.Identity(input) else {
                    throw RetryBudget.changed(earlier, query)
                }
                try JobDeadline.check()
            } else {
                guard budget.add(size, png: png) else { throw Self.byteLimitError(query, png: png) }
                dependencyCount += 1
            }
            files[path] = input
            return input
        } catch {
            // A probe may catch an error. The host checks the first failure
            // again before it accepts output or retries another profile.
            failure = error
            throw error
        }
    }
}

extension ProjectInputs {
    // The decision belongs to the invocation. Leaving a group restores
    // catcodes, but it cannot undo the interpretation of earlier input.
    func retainPhysicalEncoding() {
        hostInputs?.retainPhysicalEncoding()
    }

    func recordInputStream(_ operation: HostInputs.StreamOperation, from file: String) {
        hostInputs?.recordStream(operation, from: file)
    }

    func recordBibliographyTool() {
        hostInputs?.usedBibliographyTool = true
    }

    var generatesMissingBibliography: Bool { hostInputs?.generatesMissingBibliography == true }
    var validatesInferredJapaneseEngine: Bool { hostInputs?.validatesInferredJapaneseEngine == true }
    var permitsGraphicsSearch: Bool { hostInputs?.permitsGraphicsSearch == true }
    var checkedMissingGraphic: Bool { hostInputs?.checkedMissingGraphic == true }

    func rejectsEPSScan(of path: String) -> Bool {
        hostInputs?.rejectsEPSScan(of: path) == true
    }

    private var hostInputs: HostInputs? {
        switch self {
        case .host(let inputs): return inputs
        case .recording(let base, _): return base.hostInputs
        default: return nil
        }
    }
}
