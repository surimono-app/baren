#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Resolution failures must never be converted to negative existence probes.
/// A host can offer a different selection or permission and start a new job.
#if hasAttribute(nonexhaustive)
@nonexhaustive
#endif
public enum TeXPackageResolutionError: Error, Equatable, CustomStringConvertible, Sendable {
    case ambiguousPackage(String)
    case ambiguousVersion(String)
    case sourceConflict(String, String)
    case requiredVersion(String, String)
    case unavailable(TeXPackageCatalog.ID)
    case missingOverride(String)
    case missingFile(TeXPackageCatalog.ID, String)
    case modifiedFile(TeXPackageCatalog.ID, String)
    case unverifiedProjectVersion(String, String)
    case modifiedRelease(TeXPackageCatalog.ID)
    case projectConflict(String)
    case modifiedProjectFile(String)
    case missingProjectFile(String)
    case presenceChanged(String)
    case unrecorded(String)

    public var description: String {
        switch self {
        case let .unverifiedProjectVersion(package, version):
            return "Cannot verify project files for \(package) \(version). Select this release and mark any intentional project overrides."
        case let .modifiedRelease(id): return "Changed inventory for \(id.package) \(id.version) at \(id.location). Restore or update the document lock."
        case let .projectConflict(path): return "A project file conflicts with the locked source: \(path). Choose the project file or restore the locked source."
        case let .modifiedProjectFile(path): return "Changed project dependency: \(path). Restore it or update the document lock."
        case let .missingProjectFile(path): return "Missing project dependency: \(path). Restore it or update the document lock."
        case let .presenceChanged(path): return "Previously absent input is now available: \(path). Review and update the document lock."
        case let .unrecorded(path): return "New dependency query: \(path). Review and update the document lock."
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
        fileprivate let verifiedDigest: String?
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
    // Editions whose recorded digests match every project member read so far.
    // An empty set marks a package with at least one unidentified local file.
    private var localEditions = [String: Set<Catalog.ID>]()
    // The same for files opened under another letter case, which a host may
    // treat as the same file. They cannot claim a package, but a package with
    // project members must not be completed around an edited one.
    private var variantEditions = [String: Set<Catalog.ID>]()
    // The editions each claiming project file is an unmodified copy of.
    private var claims = [String: [String: Set<Catalog.ID>]]()
    private lazy var namesByLowercase = catalog.namesByLowercase()
    // If a name belongs to two packages, resolving it from one prevents
    // an unrelated preference from silently filling a gap in the other.
    private var claimedElsewhere = [String: String]()
    private var selected = [String: Catalog.Edition]()
    private var inputs = [String: Input]()
    private var locked: [String: TeXPackageLock.File]?
    private var pin: TeXPackageLock?
    private var order = [String]()
    private var probes = Set<String>()
    private var budget: ProjectInputs.ByteBudget
    private var failure: Error?
    private var reading = false

    /// The project has precedence. An override explicitly authorizes a single
    /// named project file to coexist with the rest of a distribution release.
    /// Reserve the main input's byte count, including any larger decoded
    /// representation. Hosts enforcing the root separately may omit it.
    public init(catalog: TeXPackageCatalog, preferred: [TeXPackageCatalog.ID] = [],
                projectOverrides: Set<String> = [], entryByteCount: Int = 0,
                project: @escaping (String) throws -> Data?,
                distribution: @escaping (TeXPackageCatalog.ID, String) throws -> Data?) throws {
        var initialBudget = ProjectInputs.ByteBudget()
        guard entryByteCount >= 0 else { throw BarenError("Invalid TeX main input size") }
        guard entryByteCount <= ProjectInputs.fileLimit, initialBudget.add(entryByteCount) else {
            throw HostInputs.fileLimitError("main file")
        }
        guard preferred.count <= Catalog.releaseLimit, projectOverrides.count < ProjectInputs.fileCountLimit else {
            throw BarenError("Too many TeX package choices")
        }
        var choices = [String: Catalog.ID]()
        for id in preferred {
            guard id.isValid,
                  choices.updateValue(id, forKey: id.package) == nil else {
                throw BarenError("Invalid or duplicate TeX package choice")
            }
            guard catalog.editions[id.package]?.contains(where: { $0.id == id }) == true else {
                throw Failure.unavailable(id)
            }
        }
        for path in projectOverrides {
            guard Catalog.validKey(path), try !catalog.projectOwners(for: path).isEmpty else {
                throw BarenError("Invalid TeX package override: " + path)
            }
        }
        budget = initialBudget
        self.catalog = catalog
        self.preferred = choices
        overrides = projectOverrides
        self.project = project
        self.distribution = distribution
    }

    /// Restore a document selection using a freshly authorized catalog. No file
    /// is read by this initializer. New requests require an explicit update.
    public convenience init(catalog: TeXPackageCatalog, locked lock: TeXPackageLock,
                            entryByteCount: Int = 0,
                            project: @escaping (String) throws -> Data?,
                            distribution: @escaping (TeXPackageCatalog.ID, String) throws -> Data?) throws {
        // If an overridden member disappeared, report the changed inventory
        // before checking whether that name can still be overridden.
        var versions = [String: String]()
        for edition in lock.releases { versions[edition.id.package] = edition.id.version }
        for edition in lock.releases {
            try JobDeadline.check()
            guard let release = catalog.editions[edition.id.package]?.first(where: { $0.id == edition.id }) else {
                throw Failure.unavailable(edition.id)
            }
            guard release.manifestSHA256 == edition.manifestSHA256 else { throw Failure.modifiedRelease(edition.id) }
            for dependency in release.dependencies where versions[dependency.package] != dependency.version {
                throw Failure.requiredVersion(dependency.package, dependency.version)
            }
        }
        try self.init(catalog: catalog, preferred: lock.releases.map(\.id),
                      projectOverrides: Set(lock.files.filter(\.isOverride).map(\.path)),
                      entryByteCount: entryByteCount, project: project, distribution: distribution)
        var observations = [String: TeXPackageLock.File]()
        for file in lock.files {
            try JobDeadline.check()
            if file.isOverride {
                let members = try catalog.projectOwners(for: file.path).filter { preferred[$0.package] == $0 }
                guard members.count == 1 else { throw Failure.unrecorded(file.path) }
            } else if let id = file.provider {
                guard preferred[id.package] == id,
                      let member = try catalog.lookup(file.path).candidates.first(where: { $0.id == id }) else {
                    throw Failure.missingFile(id, file.path)
                }
                guard member.fileSHA256 == file.sha256 else { throw Failure.modifiedFile(id, file.path) }
            }
            guard observations.updateValue(file, forKey: file.query) == nil else { throw BarenError("Invalid TeX package lock") }
        }
        locked = observations
        pin = lock
    }

    /// Resolve all explicitly selected IDs together before fetching anything.
    /// The planner binds the same metadata as a real job. It cannot access
    /// project files, authorize their replacement or perform a download.
    fileprivate static func plan(_ ids: [TeXPackageCatalog.ID], in catalog: TeXPackageCatalog) throws
        -> [TeXPackageLock.Release] {
        try JobDeadline.check()
        guard ids.count <= Catalog.releaseLimit else { throw BarenError("Too many TeX package choices") }
        var choices = [String: Catalog.ID]()
        for id in ids {
            guard id.isValid else { throw BarenError("Invalid TeX package choice") }
            if let previous = choices.updateValue(id, forKey: id.package), previous != id {
                throw Failure.ambiguousVersion(id.package)
            }
        }
        let roots = choices.values.sorted { $0.package < $1.package }
        let resolver = try TeXPackageResolver(catalog: catalog, preferred: roots,
                                              project: { _ in nil }, distribution: { _, _ in nil })
        for id in roots {
            _ = try resolver.bind(id.package, for: id.package)
        }
        return try resolver.snapshot().releases
    }

    /// Capture the observations of a successful job. This does not retain any
    /// file data. The host should commit the result only after compilation and
    /// cancellation checks have succeeded.
    public func snapshot() throws -> TeXPackageLock {
        if let failure { throw failure }
        try JobDeadline.check()
        guard !reading else { throw BarenError("A TeX package read is in progress") }
        let editions = selected.values.sorted { $0.id.package < $1.id.package }.map {
            TeXPackageLock.Release(id: $0.id, manifestSHA256: $0.manifestSHA256)
        }
        var files = [TeXPackageLock.File]()
        for query in order {
            try JobDeadline.check()
            let local = query.hasPrefix("./")
            let path = local ? String(query.dropFirst(2)) : query
            let input = inputs[path].flatMap { local && $0.distribution ? nil : $0 }
            let digest = input.map { $0.verifiedDigest ?? DisplayCatalogDigest.sha256($0.data) }
            files.append(.init(path: path, projectOnly: local, provider: input?.provider, sha256: digest,
                               isOverride: Catalog.validKey(path) && overrides.contains(path)))
        }
        try JobDeadline.check()
        return TeXPackageLock(releases: editions, files: files)
    }

    /// Recheck a previous trusted observation on a fresh resolver before
    /// reusing a result. Pass the current permissions, catalog and preferences.
    /// On a miss discard this resolver and compile normally. Errors propagate.
    /// The host must independently match the document, settings and clock.
    public func revalidate(_ previous: TeXPackageLock) throws -> Bool {
        guard probes.isEmpty, !reading else { throw BarenError("Revalidation requires a fresh TeX package resolver") }
        if let pin, pin != previous { return false }
        for file in previous.files {
            _ = try read(file.path, projectOnly: file.projectOnly)
        }
        return try snapshot() == previous
    }

    /// Use this same instance for both ordinary and project-only probes.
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
            let expected = locked?[query]
            if locked != nil {
                guard let expected, expected.path.utf8.elementsEqual(path.utf8) else { throw Failure.unrecorded(query) }
            }
            order.append(query)
            probes.insert(query)
            if inputs[path] != nil {
                if let expected, !expected.missing { throw Failure.presenceChanged(path) }
                return nil
            }
            let file = try resolve(path, local: local, expected: expected)
            if let failure { throw failure }
            try JobDeadline.check()
            guard let file else { return nil }
            guard inputs.count < ProjectInputs.fileCountLimit - 1 else {
                throw HostInputs.limitError("Baren dependency file limit exceeded (255): " + query)
            }
            let png = TeXInputFile.hasPNGEnvelope(file.data, path: path)
            guard budget.add(file.data.count, png: png) else {
                throw HostInputs.byteLimitError(query, png: png)
            }
            inputs[path] = file
            return file
        } catch {
            // A later optional read cannot turn an earlier failure into success.
            failure = error
            throw error
        }
    }

    private func resolve(_ path: String, local: Bool, expected: TeXPackageLock.File?) throws -> Input? {
        let data = try project(path)
        try JobDeadline.check()
        if let data {
            guard !probes.contains(local ? path : "./" + path) else {
                throw BarenError("Project input changed during compilation: " + path)
            }
            guard data.count <= ProjectInputs.fileLimit else { throw HostInputs.fileLimitError(path) }
            var digest = expected?.sha256
            if let expected {
                if expected.missing { throw Failure.presenceChanged(path) }
                guard expected.provider == nil else { throw Failure.projectConflict(path) }
                guard expected.sha256 == DisplayCatalogDigest.sha256(data) else { throw Failure.modifiedProjectFile(path) }
            }
            if Catalog.validKey(path), overrides.contains(path) {
                // A substitution replaces just this file. Bind the rest of the
                // chosen release, including its dependencies, without reading it.
                _ = try bindMember(path, among: projectOwners(for: path))
            } else {
                // An explicitly named subdirectory cannot supply a fallback
                // query, but a local member still identifies its package.
                let leaf = path.split(separator: "/").last.map(String.init) ?? path
                try claim(leaf, for: path) {
                    let hash = digest ?? DisplayCatalogDigest.sha256(data)
                    digest = hash
                    return hash
                }
            }
            return Input(data: data, verifiedDigest: digest, provider: nil)
        }
        if let expected, !expected.missing, expected.provider == nil { throw Failure.missingProjectFile(path) }
        if Catalog.validKey(path), overrides.contains(path) { throw Failure.missingOverride(path) }
        guard !local else { return nil }
        if let expected, expected.missing {
            guard try catalog.lookup(path).candidates.isEmpty else { throw Failure.presenceChanged(path) }
            return nil
        }
        guard let candidate = try provider(for: path) else {
            if let id = expected?.provider { throw Failure.missingFile(id, path) }
            return nil
        }
        let id = candidate.id
        if let expected {
            guard expected.provider == id else { throw Failure.sourceConflict(path, id.package) }
            guard expected.sha256 == candidate.fileSHA256 else { throw Failure.modifiedFile(id, path) }
        }
        guard let bytes = try distribution(id, path) else { throw Failure.missingFile(id, path) }
        try JobDeadline.check()
        guard bytes.count <= ProjectInputs.fileLimit else { throw HostInputs.fileLimitError(path) }
        guard DisplayCatalogDigest.sha256(bytes) == candidate.fileSHA256 else { throw Failure.modifiedFile(id, path) }
        return Input(data: bytes, verifiedDigest: candidate.fileSHA256, provider: id)
    }

    // An unselected update may add a name already owned by a locked
    // release or the project. Only the locked inventories determine who
    // owns an observed hit. Former misses still check the entire catalog.
    private func projectOwners(for path: String) throws -> [Catalog.ID] {
        let all = try catalog.projectOwners(for: path)
        guard pin != nil else { return all }
        return all.filter { preferred[$0.package] == $0 }
    }

    /// Record which editions a project file was copied from. Only a digest
    /// identifies an edition. A name, a version string in the file or a known
    /// project member without a recorded digest does not.
    private func claim(_ name: String, for path: String, digest: () -> String) throws {
        // Which spellings each edition uses for this name.
        var members = [Catalog.ID: [String]]()
        for spelling in namesByLowercase[name.lowercased()] ?? [] {
            for id in try projectOwners(for: spelling) { members[id, default: []].append(spelling) }
        }
        guard !members.isEmpty else { return }
        let hash = digest()
        for (owner, editions) in Dictionary(grouping: members.keys, by: \.package).sorted(by: { $0.key < $1.key }) {
            let matching = Set(try editions.filter { id in
                let names = members[id] ?? []
                // The exact name decides if this edition has it. Otherwise the
                // host may have opened any of the other spellings.
                return try (names.contains(name) ? [name] : names).allSatisfy {
                    try catalog.lookup($0).candidates.contains { $0.id == id && $0.fileSHA256 == hash }
                }
            })
            claims[owner, default: [:]][path] = matching
            if editions.contains(where: { members[$0]?.contains(name) == true }) {
                if let member = claimedElsewhere[owner] { throw Failure.sourceConflict(member, owner) }
                localEditions[owner] = localEditions[owner]?.intersection(matching) ?? matching
            } else {
                variantEditions[owner] = variantEditions[owner]?.intersection(matching) ?? matching
            }
            if let edition = selected[owner], projectEditions(of: owner)?.contains(edition.id) == false {
                throw Failure.sourceConflict(path, owner)
            }
        }
    }

    /// Project files that keep a package from being completed, for a host
    /// explaining a source conflict. The error itself names only the file that
    /// stopped the job. Unmodified copies of the chosen edition are left out.
    func conflictingProjectFiles(of package: String) -> [String] {
        guard localEditions[package] != nil else { return [] }
        let edition = selected[package]?.id ?? preferred[package]
        return (claims[package] ?? [:]).filter { _, copies in edition.map { !copies.contains($0) } ?? true }
            .keys.sorted()
    }

    /// The editions that can complete a package with project members. Nil when
    /// the project has none.
    private func projectEditions(of package: String) -> Set<Catalog.ID>? {
        guard let editions = localEditions[package] else { return nil }
        return variantEditions[package].map(editions.intersection) ?? editions
    }

    private func provider(for path: String) throws -> Catalog.Candidate? {
        let all = try catalog.lookup(path).candidates
        let matches = pin == nil ? all : all.filter { preferred[$0.id.package] == $0.id }
        guard !matches.isEmpty else { return nil }
        let id = try bindMember(path, among: projectOwners(for: path))
        guard let candidate = matches.first(where: { $0.id == id }) else {
            throw Failure.sourceConflict(path, id.package)
        }
        return candidate
    }

    private func bindMember(_ path: String, among candidates: [Catalog.ID]) throws -> Catalog.ID {
        guard let first = candidates.first else { throw Failure.missingOverride(path) }
        var owner = first.package
        if candidates.contains(where: { $0.package != owner }) {
            let explicit = candidates.filter { preferred[$0.package] == $0 }
            guard explicit.count == 1, let only = explicit.first else { throw Failure.ambiguousPackage(path) }
            owner = only.package
            // When refreshing explicit choices, a file present only in an
            // unchosen edition of a different selected package is not an
            // overlap. Keep protecting the companions of unbound packages.
            for other in candidates where other.package != owner && preferred[other.package] == nil {
                let name = other.package
                guard selected[name] == nil, localEditions[name] == nil else { throw Failure.sourceConflict(path, name) }
                claimedElsewhere[name] = path
            }
        }
        let id = try bind(owner, for: path)
        guard candidates.contains(id) else { throw Failure.sourceConflict(path, owner) }
        return id
    }

    // Bind metadata only. An exact dependency can constrain a later read, but
    // does not cause a speculative file open. Bind before following edges so a
    // cycle terminates and every edge is still checked for version conflicts.
    private func bind(_ package: String, for path: String) throws -> Catalog.ID {
        var pending = [Catalog.Dependency]()
        func select(_ name: String, version: String?) throws -> Catalog.ID {
            try JobDeadline.check()
            if let member = claimedElsewhere[name] { throw Failure.sourceConflict(member, name) }
            if let edition = selected[name] {
                if let version, edition.id.version != version { throw Failure.requiredVersion(name, version) }
                return edition.id
            }
            // The project already supplies part of this package. Complete it
            // only from an edition those files are unmodified copies of.
            let copies = projectEditions(of: name)
            if let copies, !copies.contains(where: { version == nil || $0.version == version }) {
                if let version { throw Failure.unverifiedProjectVersion(name, version) }
                throw Failure.sourceConflict(path, name)
            }
            if pin != nil, preferred[name] == nil { throw Failure.unrecorded(path) }
            let available = catalog.editions[name] ?? []
            let edition: Catalog.Edition
            if let id = preferred[name] {
                if let version, id.version != version { throw Failure.requiredVersion(name, version) }
                guard let exact = available.first(where: { $0.id == id }) else { throw Failure.unavailable(id) }
                guard copies?.contains(id) ?? true else { throw Failure.sourceConflict(path, name) }
                edition = exact
            } else {
                let eligible = available.filter {
                    (version == nil || $0.id.version == version) && copies?.contains($0.id) ?? true
                }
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

extension TeXPackageCatalog {
    /// Metadata only. Pass up to 512 explicit choices, including the preferred
    /// location for any ambiguous requirement. Repeated identical IDs are
    /// coalesced. Results include the requested releases and their transitive
    /// dependencies, sorted by package. Real reads still need a fresh resolver
    /// with the currently authorized inputs.
    public func requiredReleases(for choices: [ID]) throws -> [TeXPackageLock.Release] {
        try TeXPackageResolver.plan(choices, in: self)
    }
}
