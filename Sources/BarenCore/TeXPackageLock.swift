/// A document's observed TeX dependencies. The document, permissions, render
/// settings, clock and compiler identity are separate inputs to a cache key.
/// A lock is neither an access grant nor a source of trusted package metadata.
public struct TeXPackageLock: Codable, Equatable, Sendable {
    public struct Release: Codable, Equatable, Sendable {
        public let id: TeXPackageCatalog.ID
        /// Includes the inventory and the exact declared dependencies.
        public let manifestSHA256: String
    }

    public struct File: Codable, Equatable, Sendable {
        public let path: String
        public let projectOnly: Bool
        /// Nil for project files and negative probes.
        public let provider: TeXPackageCatalog.ID?
        /// Nil only for an observed absence.
        public let sha256: String?
        public let isOverride: Bool

        public var missing: Bool { sha256 == nil }
        var query: String { projectOnly ? "./" + path : path }

        // Swift equality alone folds canonically equivalent file names.
        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.path.utf8.elementsEqual(rhs.path.utf8) && lhs.projectOnly == rhs.projectOnly &&
                lhs.provider == rhs.provider && lhs.sha256 == rhs.sha256 && lhs.isOverride == rhs.isOverride
        }
    }

    public let formatVersion: Int
    /// Bound releases, including transitive requirements, in package order.
    public let releases: [Release]
    /// Effective probes in observation order. No file data or host URLs.
    public let files: [File]

    init(releases: [Release], files: [File]) {
        formatVersion = 1
        self.releases = releases
        self.files = files
    }

    private enum CodingKeys: String, CodingKey { case formatVersion, releases, files }

    public init(from decoder: Decoder) throws {
        let object = try decoder.container(keyedBy: CodingKeys.self)
        guard try object.decode(Int.self, forKey: .formatVersion) == 1 else {
            throw BarenError("Unsupported TeX package lock version")
        }
        let invalid = BarenError("Invalid TeX package lock")
        var editions = try object.nestedUnkeyedContainer(forKey: .releases)
        var releases = [Release]()
        var ids = Set<TeXPackageCatalog.ID>()
        while !editions.isAtEnd {
            try JobDeadline.check()
            guard releases.count < 512 else { throw invalid }
            let release = try editions.decode(Release.self)
            let id = release.id
            guard TeXPackageCatalog.validKey(id.package), TeXPackageCatalog.validKey(id.version),
                  TeXPackageCatalog.validKey(id.location), TeXPackageCatalog.validDigest(release.manifestSHA256),
                  releases.last.map({ $0.id.package < id.package }) ?? true else { throw invalid }
            ids.insert(id)
            releases.append(release)
        }

        var observations = try object.nestedUnkeyedContainer(forKey: .files)
        var files = [File]()
        var queries = Set<String>()
        var byPath = [String: File]()
        var hits = 0
        while !observations.isAtEnd {
            try JobDeadline.check()
            guard files.count < 1024 else { throw invalid }
            let file = try observations.decode(File.self)
            guard try ProjectInputs.relativePath(file.path).utf8.elementsEqual(file.path.utf8),
                  queries.insert(file.query).inserted else { throw invalid }
            if let digest = file.sha256 {
                hits += 1
                guard hits < ProjectInputs.fileCountLimit, TeXPackageCatalog.validDigest(digest) else { throw invalid }
            } else if file.provider != nil || file.isOverride { throw invalid }
            if let id = file.provider {
                guard !file.projectOnly, !file.isOverride, ids.contains(id),
                      TeXPackageCatalog.validKey(file.path) else { throw invalid }
            }
            if file.isOverride, !TeXPackageCatalog.validKey(file.path) { throw invalid }
            if let previous = byPath[file.path] {
                // An ordinary distribution hit can coexist with a project-only
                // miss. A project file would satisfy either scope on its own.
                let local = file.projectOnly ? file : previous
                let ordinary = file.projectOnly ? previous : file
                guard previous.path.utf8.elementsEqual(file.path.utf8), local.missing,
                      ordinary.missing || ordinary.provider != nil else { throw invalid }
            }
            byPath[file.path] = file
            files.append(file)
        }
        self.init(releases: releases, files: files)
    }
}
