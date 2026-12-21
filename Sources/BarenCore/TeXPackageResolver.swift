#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Resolution failures must never be converted to negative existence probes.
/// A host can offer a different selection or permission and start a new job.
public enum TeXPackageResolutionError: Error, Equatable, CustomStringConvertible, Sendable {
    case ambiguousPackage(String)
    case ambiguousVersion(String)
    case sourceConflict(String, String)
    case requiredVersion(String, String)
    case unavailable(TeXPackageCatalog.ID)
    case missingOverride(String)
    case missingFile(TeXPackageCatalog.ID, String)
    case modifiedFile(TeXPackageCatalog.ID, String)

    public var description: String {
        switch self {
        case let .ambiguousPackage(path): return "Select a TeX package for " + path
        case let .ambiguousVersion(package): return "Select a single release of TeX package " + package
        case let .sourceConflict(path, package):
            return "Cannot mix sources of TeX package \(package) for \(path). Supply one complete package or explicitly choose a project override."
        case let .requiredVersion(package, version): return "TeX package \(package) requires version \(version)."
        case let .unavailable(id): return "Unavailable TeX package: \(id.package) \(id.version) at \(id.location)"
        case let .missingOverride(path): return "Missing project override: " + path
        case let .missingFile(id, path): return "Missing file from \(id.package) \(id.version) at \(id.location): \(path)"
        case let .modifiedFile(id, path): return "Modified file from \(id.package) \(id.version) at \(id.location): \(path)"
        }
    }
}

/// One synchronous document job, including its passes and engine retries.
/// Supply only authorized releases. Callbacks return nil exclusively for a
/// missing file and throw on denial, resource limits or other read errors.
/// Neither callback may install a package or prompt for a new permission.
public final class TeXPackageResolver {
    public struct Input: Sendable {
        public let data: Data
        /// A nil provider denotes the project.
        public let provider: TeXPackageCatalog.ID?
        public var distribution: Bool { provider != nil }
    }

    private typealias Catalog = TeXPackageCatalog
    private typealias Failure = TeXPackageResolutionError

    private let catalog: Catalog
    private let preferred: [String: Catalog.ID]
    private let overrides: Set<String>
    private let project: (String) throws -> Data?
    private let distribution: (Catalog.ID, String) throws -> Data?
    private var localOwners = Set<String>()
    // If a name belongs to two packages, resolving it from one prevents
    // an unrelated preference from silently filling a gap in the other.
    private var claimedElsewhere = [String: String]()
    private var selected = [String: Catalog.Edition]()
    private var inputs = [String: Input]()
    private var probes = Set<String>()
    private var budget = ProjectInputs.ByteBudget()
    private var failure: Error?
    private var reading = false

    /// The project has precedence. An override explicitly authorizes a single
    /// named project file to coexist with the rest of a distribution release.
    public init(catalog: TeXPackageCatalog, preferred: [TeXPackageCatalog.ID] = [],
                projectOverrides: Set<String> = [],
                project: @escaping (String) throws -> Data?,
                distribution: @escaping (TeXPackageCatalog.ID, String) throws -> Data?) throws {
        guard preferred.count <= 512, projectOverrides.count < ProjectInputs.fileCountLimit else {
            throw BarenError("Too many TeX package choices")
        }
        var choices = [String: Catalog.ID]()
        for id in preferred {
            guard Catalog.validKey(id.package), Catalog.validKey(id.version), Catalog.validKey(id.location),
                  choices.updateValue(id, forKey: id.package) == nil else {
                throw BarenError("Invalid or duplicate TeX package choice")
            }
            guard catalog.editions[id.package]?.contains(where: { $0.id == id }) == true else {
                throw Failure.unavailable(id)
            }
        }
        for path in projectOverrides {
            guard Catalog.validKey(path), try !catalog.lookup(path).candidates.isEmpty else {
                throw BarenError("Invalid TeX package override: " + path)
            }
        }
        self.catalog = catalog
        self.preferred = choices
        overrides = projectOverrides
        self.project = project
        self.distribution = distribution
    }

    /// Use this same instance for both ordinary and project-only probes.
    /// The compiler host separately charges the root against the job budget.
    public func read(_ name: String, projectOnly: Bool = false) throws -> Input? {
        if let failure { throw failure }
        do {
            try JobDeadline.check()
            guard !reading else { throw BarenError("Reentrant TeX package lookup") }
            reading = true
            defer { reading = false }
            let path = try ProjectInputs.relativePath(name)
            let local = projectOnly || name.hasPrefix("./")
            let query = local ? "./" + path : path
            try ProjectInputs.checkPathSpelling(path, in: inputs)
            for key in [path, "./" + path] {
                if let i = probes.firstIndex(of: key), !probes[i].utf8.elementsEqual(key.utf8) {
                    throw BarenError("Canonically equivalent Unicode filenames are unsupported: " + path)
                }
            }
            if let known = inputs[path], !local || !known.distribution { return known }
            if probes.contains(query) { return nil }
            guard probes.count < 1024 else {
                throw HostInputs.limitError("Baren file lookup limit exceeded (1024): " + query)
            }
            probes.insert(query)
            if inputs[path] != nil { return nil }
            let file = try resolve(path, local: local)
            if let failure { throw failure }
            try JobDeadline.check()
            guard let file else { return nil }
            guard inputs.count < ProjectInputs.fileCountLimit - 1 else {
                throw HostInputs.limitError("Baren dependency file limit exceeded (255): " + query)
            }
            let png = TeXInputFile.hasPNGEnvelope(file.data, path: path)
            guard budget.add(file.data.count, png: png) else {
                throw HostInputs.limitError("Baren \(png ? "PNG" : "project") inputs exceed 8 MiB: " + query)
            }
            inputs[path] = file
            return file
        } catch {
            // A later optional read cannot turn an earlier failure into success.
            failure = error
            throw error
        }
    }

    private func resolve(_ path: String, local: Bool) throws -> Input? {
        let data = try project(path)
        try JobDeadline.check()
        if let data {
            guard !probes.contains(local ? path : "./" + path) else {
                throw BarenError("Project input changed during compilation: " + path)
            }
            guard data.count <= ProjectInputs.fileLimit else { throw HostInputs.limitError("Input exceeds 1 MiB: " + path) }
            if Catalog.validKey(path), overrides.contains(path) {
                // A substitution replaces just this file. Bind the rest of the
                // chosen release, including its dependencies, without reading it.
                guard try provider(for: path) != nil else { throw Failure.missingOverride(path) }
            } else {
                // An explicitly named subdirectory cannot supply a fallback
                // query, but a local member still identifies its package.
                let leaf = path.split(separator: "/").last.map(String.init) ?? path
                for candidate in try catalog.lookup(leaf).candidates {
                    let owner = candidate.id.package
                    if let member = claimedElsewhere[owner] { throw Failure.sourceConflict(member, owner) }
                    guard selected[owner] == nil else { throw Failure.sourceConflict(path, owner) }
                    localOwners.insert(owner)
                }
            }
            return Input(data: data, provider: nil)
        }
        if Catalog.validKey(path), overrides.contains(path) { throw Failure.missingOverride(path) }
        guard !local else { return nil }
        guard let candidate = try provider(for: path) else { return nil }
        let id = candidate.id
        guard let bytes = try distribution(id, path) else { throw Failure.missingFile(id, path) }
        try JobDeadline.check()
        guard bytes.count <= ProjectInputs.fileLimit else { throw HostInputs.limitError("Input exceeds 1 MiB: " + path) }
        guard DisplayCatalogDigest.sha256(bytes) == candidate.fileSHA256 else { throw Failure.modifiedFile(id, path) }
        return Input(data: bytes, provider: id)
    }

    private func provider(for path: String) throws -> Catalog.Candidate? {
        let lookup = try catalog.lookup(path)
        guard let first = lookup.candidates.first else { return nil }
        var owner = first.id.package
        if lookup.ambiguous {
            let explicit = Set(lookup.candidates.map(\.id.package)).filter { preferred[$0] != nil }
            guard explicit.count == 1, let only = explicit.first else { throw Failure.ambiguousPackage(path) }
            owner = only
            for other in lookup.candidates where other.id.package != owner {
                let name = other.id.package
                guard selected[name] == nil, !localOwners.contains(name) else { throw Failure.sourceConflict(path, name) }
                claimedElsewhere[name] = path
            }
        }
        let id = try bind(owner, for: path)
        guard let candidate = lookup.candidates.first(where: { $0.id == id }) else {
            throw Failure.sourceConflict(path, owner)
        }
        return candidate
    }

    // Bind metadata only. An exact dependency can constrain a later read, but
    // does not cause a speculative file open. Bind before following edges so a
    // cycle terminates and every edge is still checked for version conflicts.
    private func bind(_ package: String, for path: String) throws -> Catalog.ID {
        var pending = [Catalog.Dependency]()
        func select(_ name: String, version: String?) throws -> Catalog.ID {
            try JobDeadline.check()
            if let member = claimedElsewhere[name] { throw Failure.sourceConflict(member, name) }
            guard !localOwners.contains(name) else { throw Failure.sourceConflict(path, name) }
            if let edition = selected[name] {
                if let version, edition.id.version != version { throw Failure.requiredVersion(name, version) }
                return edition.id
            }
            let available = catalog.editions[name] ?? []
            let edition: Catalog.Edition
            if let id = preferred[name] {
                if let version, id.version != version { throw Failure.requiredVersion(name, version) }
                guard let exact = available.first(where: { $0.id == id }) else { throw Failure.unavailable(id) }
                edition = exact
            } else {
                let eligible = available.filter { version == nil || $0.id.version == version }
                guard let first = eligible.first else { throw Failure.requiredVersion(name, version ?? "") }
                guard eligible.dropFirst().first?.id.origin != first.id.origin else { throw Failure.ambiguousVersion(name) }
                edition = first
            }
            selected[name] = edition
            pending.append(contentsOf: edition.dependencies)
            return edition.id
        }
        let id = try select(package, version: nil)
        while let next = pending.popLast() { _ = try select(next.package, version: next.version) }
        return id
    }
}
