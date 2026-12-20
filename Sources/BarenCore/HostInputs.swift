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

    private let lookup: Lookup
    private let dependencyLimit: Int
    private let probeLimit: Int
    private var bytes: Int
    private var files: [String: ResolvedInput]
    private var probed = Set<String>()
    private(set) var failure: Error?

    init(entry: String, source: TeXInputFile, dependencyLimit: Int, probeLimit: Int,
         lookup: @escaping Lookup) throws {
        let path = try ProjectInputs.relativePath(entry)
        let size = source.byteCount
        guard size <= ProjectInputs.fileLimit else { throw BarenError("Input exceeds 1 MiB: " + path) }
        files = [path: ResolvedInput(path: path, file: source, origin: path)]
        bytes = size
        self.dependencyLimit = min(dependencyLimit, ProjectInputs.fileCountLimit - 1)
        self.probeLimit = min(probeLimit, 1024)
        self.lookup = lookup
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
            if let input = files[path], !projectOnly || !input.isDistribution { return input }
            let query = projectOnly ? "./" + path : path
            if probed.contains(query) { return nil }
            guard probed.count < probeLimit else { throw BarenError("Baren exceeded its file lookup limit.") }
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
            // Hosts charge every file, including images, to one byte budget
            // across all passes and profile retries. The root is already held.
            guard files.count - 1 < dependencyLimit, size <= ProjectInputs.fileLimit,
                  size <= ProjectInputs.jobLimit - bytes else {
                throw BarenError("Baren project inputs exceed the allowed size.")
            }
            let input = ResolvedInput(path: path, file: TeXInputFile(data: item.data),
                                      origin: path, isDistribution: item.distribution)
            files[path] = input
            bytes += size
            return input
        } catch {
            // A probe may catch an error. The host checks the first failure
            // again before it accepts output or retries another profile.
            failure = error
            throw error
        }
    }
}
