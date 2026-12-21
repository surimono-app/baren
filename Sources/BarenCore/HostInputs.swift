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

    private let entryPath: String
    private var decodedEntry: String?
    private var entryWasRead = false
    // After a byte assignment or an independent read of the raw entry,
    // even a failed compilation must not be retried by a text-only host.
    // Consuming a valid decoding candidate alone is not such a restriction.
    private(set) var requiresPhysicalEncoding = false
    // A text-only host cannot reproduce a stream's contents or EOF state.
    // Opening a separate file need not prevent decoding the root in TeX.
    fileprivate(set) var usedInputStream = false
    private let lookup: Lookup
    private let dependencyLimit: Int
    private let probeLimit: Int
    private var budget = ProjectInputs.ByteBudget()
    private var files: [String: ResolvedInput]
    private var probed = Set<String>()
    private(set) var failure: Error?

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

    init(entry: String, source: TeXInputFile, decodedEntry: String? = nil, dependencyLimit: Int, probeLimit: Int,
         lookup: @escaping Lookup) throws {
        let path = try ProjectInputs.relativePath(entry)
        entryPath = path
        // Keep the host's pre-existing UTF-8 limit even when a single-byte
        // file is smaller and succeeds without a second attempt.
        self.decodedEntry = decodedEntry
        let size = max(source.byteCount, decodedEntry?.utf8.count ?? 0)
        guard size <= ProjectInputs.fileLimit, budget.add(size) else {
            throw Self.fileLimitError(path)
        }
        files = [path: ResolvedInput(path: path, file: source, origin: path)]
        self.dependencyLimit = min(dependencyLimit, ProjectInputs.fileCountLimit - 1)
        self.probeLimit = min(probeLimit, 1024)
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
        let next = try HostInputs(entry: entryPath, source: .decodedUTF8(decodedEntry, original),
                                  dependencyLimit: dependencyLimit, probeLimit: probeLimit, lookup: lookup)
        self.decodedEntry = nil
        next.budget = budget
        next.probed = probed
        next.usedInputStream = usedInputStream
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
            guard probed.count < probeLimit else {
                throw Self.limitError("Baren file lookup limit exceeded (\(probeLimit)): " + query)
            }
            probed.insert(query)
            if files[path]?.isDistribution == true { return nil }
            let item = try lookup(path, projectOnly)
            try JobDeadline.check()
            guard let item else { return nil }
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
            guard files.count - 1 < dependencyLimit else {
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
            guard budget.add(size, png: png) else {
                throw Self.byteLimitError(query, png: png)
            }
            let input = ResolvedInput(path: path, file: file, origin: path, isDistribution: item.distribution)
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

    func recordInputStream() {
        hostInputs?.usedInputStream = true
    }

    private var hostInputs: HostInputs? {
        switch self {
        case .host(let inputs): return inputs
        case .recording(let base, _): return base.hostInputs
        default: return nil
        }
    }
}
