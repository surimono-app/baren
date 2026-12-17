#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// One history per compilation. Only the files participating in cross-references
/// and auxiliary tools determine whether another pass is needed.
struct AuxiliaryPassHistory {
    struct Completion {
        let status: AuxiliaryOutput.Status
        var unstableFiles: [String]? = nil
        var cycleLength: Int? = nil

        func warning(pass: Int) -> String? {
            switch status {
            case .cycle: return "Cross-reference cycle detected"
            case .passLimit: return "Cross-references did not stabilize by pass " + String(pass)
            case .stable, .singlePass: return nil
            }
        }
    }

    private let limit: Int
    private(set) var inherited: [String: String] = [:]
    private var seen: [[String: Data]: Int] = [:]
    private var customWritesSeen = false

    init(limit: Int) { self.limit = limit }

    /// A nil completion means the history already holds the next pass's inputs.
    mutating func finish(pass: Int, initial: [String: String], written: [String: String],
                         references: ReferenceState, tools: AuxiliaryToolState,
                         files: [String: String]) throws -> Completion? {
        // A pass without a new custom write can remove a previous one,
        // restoring an earlier state and completing a cycle.
        customWritesSeen = customWritesSeen || references.customAuxiliaryWrites
        guard references.writeEnabled,
              !tools.outputs.isEmpty || references.used || customWritesSeen || !references.initialLists.isEmpty else {
            return Completion(status: .singlePass)
        }
        // Canonically equivalent text can produce different TeX tokens.
        // Compare byte contents, preserving the tool presence markers.
        let before = initial.mapValues { Data($0.utf8) }
        let after = written.mapValues { Data($0.utf8) }
        if before == after { return Completion(status: .stable) }
        let earlier = seen[after]
        if earlier == nil && pass < limit {
            try prepareNextPass(files: files, tracked: written, published: tools.published)
            seen[before] = pass - 1
            return nil
        }
        let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
        return Completion(status: earlier == nil ? .passLimit : .cycle, unstableFiles: changed,
                          cycleLength: earlier.map { pass - $0 })
    }

    private mutating func prepareNextPass(files: [String: String], tracked: [String: String],
                                          published: Set<String>) throws {
        inherited = try retaining(files)
        // Tool comparison values have a marker distinguishing a missing file
        // from an empty one. Keep the actual tool output in the virtual tree.
        var additional = tracked
        for name in published { additional.removeValue(forKey: name) }
        inherited = try retaining(additional)
    }

    // A filecontents environment leaves an existing file untouched on later
    // passes. Retain those files just as TeX retains them on disk, without
    // reopening the current pass's streams or appending to old .aux contents.
    func retaining(_ current: [String: String]) throws -> [String: String] {
        let files = inherited.merging(current) { _, new in new }
        guard files.count <= 256, files.values.reduce(0, { $0 + $1.utf8.count }) <= ProjectInputs.jobLimit else {
            throw BarenError("Accumulated virtual output exceeds the job limit")
        }
        return files
    }
}
