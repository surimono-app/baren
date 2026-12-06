import BarenCore
import Foundation

/// Foundation's mapped Data is a view of mutable external storage. Construct an
/// owning copy rather than relying on Data's usual copy-on-write value behavior.
func readerOwnedBytes(_ data: Data) -> Data {
    data.withUnsafeBytes { buffer in
        guard let address = buffer.baseAddress else { return Data() }
        return Data(bytes: address, count: buffer.count)
    }
}

/// Logical TeX names are separate from URLs. The host supplies an explicitly
/// approved manifest; a URL here is not permission to read arbitrary files.
public struct ReaderFileReference: Sendable {
    public let logicalPath: String
    public let url: URL
    public let origin: String
    public let isDistribution: Bool

    public init(logicalPath: String, url: URL, origin: String? = nil, isDistribution: Bool = false) {
        self.logicalPath = logicalPath
        self.url = url
        self.origin = origin ?? logicalPath
        self.isDistribution = isDistribution
    }
}

/// A bounded, immutable revision. Editor bytes override the entry on disk; other
/// inputs come only from the host's permission-checked reader. The compiler never
/// reopens a URL from this value, including URLs embedded in provenance labels.
public struct ReaderInputSnapshot: Sendable {
    public let entry: String
    public let byteFiles: [String: Data]
    public let origins: [String: String]
    public let distributionFiles: [String]

    public enum SnapshotError: Error, Equatable {
        case invalidPath(String), duplicatePath(String), tooManyFiles
        case fileTooLarge(String), inputsTooLarge, distributionEntry
    }

    public static let maximumFiles = 256
    public static let maximumFileBytes = 1_048_576
    public static let maximumInputBytes = 8 * maximumFileBytes

    public init(entry: String, editorData: Data, entryOrigin: String? = nil,
                references: [ReaderFileReference],
                read: @Sendable (ReaderFileReference) throws -> Data) throws {
        let entry = try Self.path(entry)
        guard references.count <= Self.maximumFiles else { throw SnapshotError.tooManyFiles }
        var files: [String: Data] = [:], origins: [String: String] = [:]
        var distributed: [String] = [], seen: Set<String> = []
        var total = 0
        func add(_ name: String, _ data: Data, _ origin: String) throws {
            guard data.count <= Self.maximumFileBytes else { throw SnapshotError.fileTooLarge(name) }
            total += data.count
            guard total <= Self.maximumInputBytes else { throw SnapshotError.inputsTooLarge }
            files[name] = readerOwnedBytes(data)
            origins[name] = origin
        }
        try add(entry, editorData, entryOrigin ?? entry)
        // Validate the entire manifest before performing any I/O.
        let normalized = try references.map { reference -> (String, ReaderFileReference) in
            let name = try Self.path(reference.logicalPath)
            guard seen.insert(name).inserted else { throw SnapshotError.duplicatePath(name) }
            if name == entry, reference.isDistribution { throw SnapshotError.distributionEntry }
            return (name, reference)
        }
        guard seen.union([entry]).count <= Self.maximumFiles else { throw SnapshotError.tooManyFiles }
        for (name, reference) in normalized {
            try Task.checkCancellation()
            if name == entry { continue } // Never reload an editor revision from disk.
            try add(name, read(reference), reference.origin)
            if reference.isDistribution { distributed.append(name) }
        }
        self.entry = entry
        self.byteFiles = files
        self.origins = origins
        self.distributionFiles = distributed.sorted()
    }

    public func request(layout: ReaderPageLayout?, fontProfile: BarenFontProfile = .bundled,
                        engineProfile: BarenEngineProfile = .standard, maxPasses: Int = 5,
                        generateBibliography: Bool = false, generateIndex: Bool = false,
                        indexStyle: String? = nil) -> ReaderRequest {
        ReaderRequest(entry: entry, files: [:], layout: layout,
                      fontProfile: fontProfile, engineProfile: engineProfile, maxPasses: maxPasses,
                      generateBibliography: generateBibliography, generateIndex: generateIndex,
                      indexStyle: indexStyle, byteFiles: byteFiles, origins: origins,
                      distributionFiles: distributionFiles)
    }

    private static func path(_ name: String) throws -> String {
        let parts = name.split(separator: "/")
        guard name.utf8.count <= 1024, !name.hasPrefix("/"), !name.contains("\0"),
              !parts.contains("..") else { throw SnapshotError.invalidPath(name) }
        let normalized = parts.filter { $0 != "." }.joined(separator: "/")
        guard !normalized.isEmpty else { throw SnapshotError.invalidPath(name) }
        return normalized
    }
}
