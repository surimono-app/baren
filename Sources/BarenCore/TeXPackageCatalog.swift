#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// A versioned, read-only index of TeX distribution files. Describing a
/// provider neither installs its files nor grants access to them.
public struct TeXPackageCatalog: Sendable, Decodable {
    static let releaseLimit = 512

#if hasAttribute(nonexhaustive)
    @nonexhaustive
#endif
    public enum Origin: String, Codable, Sendable {
        case user, bundled, installed

        fileprivate var priority: Int {
            switch self {
            case .user: return 0
            case .bundled: return 1
            case .installed: return 2
            }
        }
    }

    /// The host assigns stable logical location IDs, not paths or URLs.
    public struct ID: Hashable, Codable, Sendable {
        public let package: String
        public let version: String
        public let origin: Origin
        public let location: String

        var isValid: Bool {
            TeXPackageCatalog.validKey(package) && TeXPackageCatalog.validKey(version)
                && TeXPackageCatalog.validKey(location)
        }

        public init(package: String, version: String, origin: Origin, location: String) {
            self.package = package
            self.version = version
            self.origin = origin
            self.location = location
        }
    }

    public struct File: Codable, Sendable {
        public let path: String
        public let sha256: String

        public init(path: String, sha256: String) {
            self.path = path
            self.sha256 = sha256
        }
    }

    public struct Dependency: Equatable, Codable, Sendable {
        public let package: String
        public let version: String

        public init(package: String, version: String) {
            self.package = package
            self.version = version
        }
    }

    public struct Release: Codable, Sendable {
        public let id: ID
        public let files: [File]
        public let dependencies: [Dependency]

        /// Other members of this package that the release does not supply.
        /// A local hit can establish ownership, never availability or permission.
        public let projectMembers: [String]

        private enum Key: String, CodingKey { case id, files, dependencies, projectMembers }

        public init(from decoder: Decoder) throws {
            let object = try decoder.container(keyedBy: Key.self)
            id = try object.decode(ID.self, forKey: .id)
            func records<T: Decodable>(_ key: Key, limit: Int) throws -> [T] {
                var list = try object.nestedUnkeyedContainer(forKey: key)
                var values = [T]()
                while !list.isAtEnd {
                    if values.count.isMultiple(of: 128) { try JobDeadline.check() }
                    guard values.count < limit else { throw BarenError("Invalid TeX package inventory size") }
                    values.append(try list.decode(T.self))
                }
                return values
            }
            files = try records(.files, limit: 8192)
            dependencies = try records(.dependencies, limit: 64)
            if object.contains(.projectMembers) {
                projectMembers = try records(.projectMembers, limit: 8192 - files.count)
                guard !projectMembers.isEmpty else { throw BarenError("Empty TeX project member list") }
            } else {
                projectMembers = []
            }
        }

        public func encode(to encoder: Encoder) throws {
            var object = encoder.container(keyedBy: Key.self)
            try object.encode(id, forKey: .id)
            try object.encode(files, forKey: .files)
            try object.encode(dependencies, forKey: .dependencies)
            if !projectMembers.isEmpty { try object.encode(projectMembers, forKey: .projectMembers) }
        }

        public init(id: ID, files: [File], dependencies: [Dependency] = []) {
            self.init(id: id, files: files, dependencies: dependencies, projectMembers: [])
        }

        public init(id: ID, files: [File], dependencies: [Dependency] = [], projectMembers: [String]) {
            self.id = id
            self.files = files
            self.dependencies = dependencies
            self.projectMembers = projectMembers
        }
    }

    public struct Candidate: Equatable, Encodable, Sendable {
        public let id: ID
        /// Covers name, version, supplied files, project members and dependencies.
        public let manifestSHA256: String
        public let fileSHA256: String
        public let dependencies: [Dependency]
    }

    public struct Lookup: Encodable, Sendable {
        public let path: String
        public let projectOnly: Bool
        /// Multiple package names claim this file. Never resolve by array order.
        public let ambiguous: Bool
        public let candidates: [Candidate]
    }

    /// A complete catalog that can be decoded as a TeXPackageCatalog.
    /// This lists metadata only. No file has been selected, read or authorized.
    public struct Inventory: Encodable, Sendable {
        public let formatVersion: Int
        public let releases: [Release]
    }

    /// Rebuild file lists on demand, so compiling a document does not retain
    /// another copy of the distribution's file index. List every origin, even
    /// if another version would take priority in a lookup.
    public func inventory() throws -> Inventory {
        try JobDeadline.check()
        var files = [ID: [File]]()
        var count = 0
        for path in providers.keys.sorted() {
            for match in providers[path] ?? [] {
                if count.isMultiple(of: 128) { try JobDeadline.check() }
                files[match.id, default: []].append(File(path: path, sha256: match.fileSHA256))
                count += 1
            }
        }
        var releases = [Release]()
        for versions in editions.values {
            for edition in versions {
                try JobDeadline.check()
                guard let entries = files.removeValue(forKey: edition.id) else {
                    throw BarenError("Incomplete file index for TeX package " + edition.id.package)
                }
                releases.append(Release(id: edition.id, files: entries, dependencies: edition.dependencies,
                                        projectMembers: edition.projectMembers))
            }
        }
        releases.sort(by: Self.precedes)
        try JobDeadline.check()
        return Inventory(formatVersion: projectIndex.isEmpty ? 1 : 2, releases: releases)
    }

    struct Edition: Equatable, Sendable {
        let id: ID
        let manifestSHA256: String
        let dependencies: [Dependency]
        let projectMembers: [String]
    }

    // Keep edition order independent of which file a document requests first.
    let editions: [String: [Edition]]
    private let providers: [String: [Candidate]]
    private let projectIndex: [String: [ID]]

    private enum Key: String, CodingKey { case formatVersion, releases }

    public init(from decoder: Decoder) throws {
        let object = try decoder.container(keyedBy: Key.self)
        let version = try object.decode(Int.self, forKey: .formatVersion)
        guard version == 1 || version == 2 else {
            throw BarenError("Unsupported TeX package catalog version")
        }
        var list = try object.nestedUnkeyedContainer(forKey: .releases)
        var releases: [Release] = []
        var fileCount = 0
        while !list.isAtEnd {
            try JobDeadline.check()
            guard releases.count < Self.releaseLimit else { throw BarenError("Too many TeX package releases") }
            let release = try list.decode(Release.self)
            fileCount += release.files.count + release.projectMembers.count
            guard fileCount <= 8192 else { throw BarenError("Invalid TeX package inventory size") }
            releases.append(release)
        }
        guard (version == 2) == releases.contains(where: { !$0.projectMembers.isEmpty }) else {
            throw BarenError("TeX package catalog version does not match its project members")
        }
        try self.init(releases: releases)
    }

    public init(releases: [Release]) throws {
        guard releases.count <= Self.releaseLimit else { throw BarenError("Too many TeX package releases") }
        var ids = Set<ID>()
        var count = 0
        var index = [String: [Candidate]]()
        var local = [String: [ID]]()
        var inventory = [String: [Edition]]()
        for release in releases {
            try JobDeadline.check()
            let id = release.id
            guard id.isValid, ids.insert(id).inserted else { throw BarenError("Invalid or duplicate TeX package identity") }
            guard !release.files.isEmpty, release.files.count <= 8192 - count,
                  release.projectMembers.count <= 8192 - count - release.files.count,
                  release.dependencies.count <= 64 else { throw BarenError("Invalid TeX package inventory size") }
            count += release.files.count + release.projectMembers.count
        }
        for release in releases.sorted(by: Self.precedes) {
            try JobDeadline.check()
            let id = release.id
            var dependencies = Set<String>()
            for dep in release.dependencies {
                guard Self.validKey(dep.package), Self.validKey(dep.version), dep.package != id.package,
                      dependencies.insert(dep.package).inserted else {
                    throw BarenError("Invalid dependency of TeX package " + id.package)
                }
            }
            var names = Set<String>()
            for file in release.files {
                if names.count.isMultiple(of: 128) { try JobDeadline.check() }
                guard Self.validKey(file.path), names.insert(file.path).inserted,
                      Self.validDigest(file.sha256)
                else { throw BarenError("Invalid file record in TeX package " + id.package) }
            }

            for name in release.projectMembers {
                if names.count.isMultiple(of: 128) { try JobDeadline.check() }
                guard Self.validKey(name), names.insert(name).inserted else {
                    throw BarenError("Invalid project member in TeX package " + id.package)
                }
                local[name, default: []].append(id)
            }

            let members = release.projectMembers.sorted()
            let deps = release.dependencies.sorted { $0.package < $1.package }
            // NUL cannot occur in keys. Distinct record tags and sorted keys
            // make the identity independent of JSON encoding and input order.
            var fields = ["baren-tex-package-v1", id.package, id.version]
            for dep in deps { fields += ["dependency", dep.package, dep.version] }
            for file in release.files.sorted(by: { $0.path < $1.path }) {
                fields += ["file", file.path, file.sha256]
            }
            for name in members { fields += ["project", name] }
            let digest = DisplayCatalogDigest.sha256(Data(fields.joined(separator: "\0").utf8))
            inventory[id.package, default: []].append(Edition(id: id, manifestSHA256: digest,
                                                              dependencies: deps, projectMembers: members))
            try JobDeadline.check()
            for file in release.files {
                index[file.path, default: []].append(Candidate(id: id, manifestSHA256: digest,
                                                              fileSHA256: file.sha256, dependencies: deps))
            }
        }
        projectIndex = local
        providers = index
        editions = inventory
    }

    static func validDigest(_ digest: String) -> Bool {
        digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    // Only canonical, single-component distribution keys are indexed.
    // Project files retain the ordinary TeX virtual path contract.
    static func validKey(_ key: String) -> Bool {
        guard (1...255).contains(key.utf8.count), key != ".", key != ".." else { return false }
        return key.utf8.allSatisfy { byte in
            switch byte {
            case 48...57, 65...90, 97...122, 43, 45, 46, 64, 95: return true
            default: return false
            }
        }
    }

    private static func precedes(_ lhs: Release, _ rhs: Release) -> Bool {
        let a = lhs.id, b = rhs.id
        return (a.origin.priority, a.package, a.location, a.version)
             < (b.origin.priority, b.package, b.location, b.version)
    }

    /// Editions to consider when the project itself supplies this exact file.
    /// Use lookup(_:) for distribution reads and missing-file suggestions.
    public func projectOwners(for name: String) throws -> [ID] {
        guard Self.validKey(name) else {
            _ = try ProjectInputs.relativePath(name)
            return []
        }
        return (providers[name]?.map(\.id) ?? []) + (projectIndex[name] ?? [])
    }

    /// Every known member, grouped by its lowercase name. Lookups stay exact.
    /// This only recognizes a project file opened under another letter case.
    func namesByLowercase() -> [String: [String]] {
        Dictionary(grouping: Set(providers.keys).union(projectIndex.keys)) { $0.lowercased() }
    }

    /// Use the effective name of a failed open. This never strips directory
    /// prefixes, synthesizes extensions or reinterprets a negative probe.
    public func lookup(_ name: String) throws -> Lookup {
        let path = try ProjectInputs.relativePath(name)
        let local = name.hasPrefix("./")
        let matches = !local && Self.validKey(path) ? providers[path] ?? [] : []
        // A supplier may also be claiming a name from a partial package.
        // With no bytes on offer this stays an ordinary negative probe.
        let ambiguous = matches.first.map { first in
            matches.contains { $0.id.package != first.id.package } ||
                projectIndex[path]?.contains { $0.package != first.id.package } == true
        } ?? false
        return Lookup(path: path, projectOnly: local, ambiguous: ambiguous, candidates: matches)
    }

    public func lookup(_ missing: MissingTeXInput) throws -> Lookup {
        try lookup((missing.projectOnly ? "./" : "") + missing.path)
    }

    /// Metadata for the unmodified article class and its size files,
    /// generated from LaTeX2e 2024-11-01 PL2. The host supplies the bytes.
    public static func standard() throws -> TeXPackageCatalog {
        try standard(adding: [])
    }

    /// Supplement the built-in inventory with releases allowed by the host.
    /// Only the built-in inventory can contribute bundled IDs here. Use the
    /// full initializer for a host with a different bundle.
    public static func standard(adding releases: [Release]) throws -> TeXPackageCatalog {
        try JobDeadline.check()
        guard releases.count <= releaseLimit else { throw BarenError("Too many TeX package releases") }
        guard !releases.contains(where: { $0.id.origin == .bundled }) else {
            throw BarenError("Additional TeX packages must come from user or installed locations")
        }
        return try TeXPackageCatalog(releases: [
            Release(id: ID(package: "latex-classes", version: "2024-06-29-v1.4n",
                           origin: .bundled, location: "latex2e-2024-11-01-pl2"),
                    files: [
                        File(path: "article.cls", sha256: "44171ebeb4bbfd734a0fff29351073a0b51ed7407cd09dbd7a4530c669d3f833"),
                        File(path: "size10.clo", sha256: "ae73585b23be32320e6dba47659ebc7300922fd87abdc50eb1eb81cf7faaac4e"),
                        File(path: "size11.clo", sha256: "950a10f20ed0acf40eb01fd83c8f59c9b79f6022f4daae156248779217d1b492"),
                        File(path: "size12.clo", sha256: "690c1b1684b0959d086201804e62c4758ad040f2c5e0401fe5e313707f7ec1da")
                    ])
        ] + releases)
    }
}
