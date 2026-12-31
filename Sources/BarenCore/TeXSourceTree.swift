#if !os(WASI)
import Foundation
#if os(Linux) && canImport(Glibc)
import Glibc
#endif

/// A snapshot of the names in one explicitly selected, read-only distribution.
/// TeX source files and bibliography styles have separate search trees. Project files continue to take precedence.
struct TeXSourceTree {
    let root: URL
    let paths: [String: [String]]
    private static let extensions: Set<String> = ["tex","sty","cls","clo","def","cfg","fd","ldf","ltx","rtx","sto","ini"]

    init(root directory: URL, engineProfile: BarenEngineProfile = .standard) throws {
        let root = directory.standardizedFileURL.resolvingSymlinksInPath()
        let tex = root.appendingPathComponent("tex", isDirectory: true)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: tex.path, isDirectory: &isDir), isDir.boolValue,
              tex.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else {
            throw BarenError("TeX distribution must contain a tex directory")
        }
        var areas: Set<String> = ["latex", "generic", "plain"]
        if engineProfile == .pTeX { areas.formUnion(["platex", "ptex"]) }
        if engineProfile == .upTeX { areas.formUnion(["uplatex", "platex", "uptex", "ptex"]) }
        self.root = root
        var names = try Self.index(tex, prefix: "tex/", areas: areas, extensions: Self.extensions)
        let styles = root.appendingPathComponent("bibtex/bst", isDirectory: true)
        if fm.fileExists(atPath: styles.path, isDirectory: &isDir), isDir.boolValue {
            guard styles.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else {
                throw BarenError("Bibliography style directory is outside the selected distribution")
            }
            let bibliography = try Self.index(styles, prefix: "bibtex/bst/", areas: nil, extensions: ["bst"])
            names.merge(bibliography) { indexed, additional in indexed + additional }
        }
        self.paths = names
    }

    private static func index(_ directory: URL, prefix: String, areas: Set<String>?,
                              extensions: Set<String>) throws -> [String: [String]] {
        #if os(Linux) && canImport(Glibc)
        // Walk without following directory symlinks. The selected input is also
        // checked at read time because the distribution can change after indexing.
        let failure = BarenError("Could not enumerate all TeX sources")
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let root = open(directory.resolvingSymlinksInPath().path, flags)
        guard root >= 0 else { throw failure }
        defer { close(root) }
        var pending = [""], paths: [String: [String]] = [:]
        var visited = 0
        while let relative = pending.popLast() {
            var fd = dup(root)
            guard fd >= 0 else { throw failure }
            // Open each component without following symlinks. Close the parent
            // immediately so deep, legitimate trees do not exhaust the fd limit.
            for part in relative.split(separator: "/") {
                let child = openat(fd, String(part), flags)
                close(fd)
                guard child >= 0 else { throw failure }
                fd = child
            }
            guard let stream = fdopendir(fd) else { close(fd); throw failure }
            defer { closedir(stream) }
            while true {
                errno = 0
                guard let entry = readdir(stream) else {
                    guard errno == 0 else { throw failure }
                    break
                }
                if entry.pointee.d_name.0 == 46 { continue }
                visited += 1
                if visited.isMultiple(of: 1024) { try JobDeadline.check() }
                guard visited <= 300_000 else { throw BarenError("TeX distribution index exceeds 300000 entries") }
                let length = MemoryLayout.size(ofValue: entry.pointee.d_name)
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: length) { String(validatingCString: $0) }
                }
                guard let name, !relative.isEmpty || areas?.contains(name) != false else { continue }
                let path = relative.isEmpty ? name : relative + "/" + name
                var directory = entry.pointee.d_type == DT_DIR
                if entry.pointee.d_type == DT_UNKNOWN {
                    var info = stat()
                    guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure }
                    directory = info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR)
                }
                if directory { pending.append(path) }
                if !directory, let dot = name.lastIndex(of: "."), extensions.contains(String(name[name.index(after: dot)...])) {
                    paths[name, default: []].append(prefix + path)
                }
            }
        }
        return paths
        #else
        var traversalIssue: Error?
        guard let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles], errorHandler: { _, error in traversalIssue = error; return false }) else {
            throw BarenError("Cannot enumerate TeX distribution")
        }
        var paths: [String: [String]] = [:], visited = 0
        var components: [String] = []
        for case let url as URL in entries {
            visited += 1
            if visited.isMultiple(of: 1024) { try JobDeadline.check() }
            guard visited <= 300_000 else { throw BarenError("TeX distribution index exceeds 300000 entries") }
            // Keep the relative name supplied by each level of the walk.
            // A parent can have an alias such as /tmp and /private/tmp.
            // Its spelling and the length of its absolute path are immaterial.
            let depth = entries.level
            guard depth > 0, depth <= components.count + 1 else {
                throw BarenError("Invalid TeX distribution entry depth")
            }
            components.removeLast(components.count - (depth - 1))
            let name = url.lastPathComponent
            if depth == 1, let areas, !areas.contains(name) {
                entries.skipDescendants()
                continue
            }
            components.append(name)
            guard extensions.contains(url.pathExtension) else { continue }
            paths[name, default: []].append(prefix + components.joined(separator: "/"))
        }
        if traversalIssue != nil { throw BarenError("Could not enumerate all TeX sources") }
        return paths
        #endif
    }

    func read(_ name: String) throws -> ResolvedInput? {
        try ProjectInputs.checkPathSpelling((name as NSString).lastPathComponent, in: paths)
        // Only the explicitly supported TFM names participate. Do not
        // enumerate the distribution's whole font tree for every job.
        if let path = NFSSFontInventory.metricPaths[name] {
            guard let input = try ProjectInputs.readDisk(path, root: root) else { return nil }
            return ResolvedInput(path: name, file: input.file, origin: "texmf-dist/" + input.path,
                                 isDistribution: true, modificationTime: input.modificationTime)
        }
        var candidates = paths[(name as NSString).lastPathComponent] ?? []
        if name.contains("/") { candidates = candidates.filter { $0 == name || $0.hasSuffix("/" + name) } }
        guard !candidates.isEmpty else { return nil }
        if !name.contains("/") {
            for prefix in ["tex/latex/", "tex/generic/", "tex/plain/", "bibtex/bst/base/"] {
                let matching = candidates.filter { $0.hasPrefix(prefix) }
                if !matching.isEmpty { candidates = matching; break }
            }
        }
        guard candidates.count == 1 else {
            throw BarenError("Ambiguous TeX distribution source '" + name + "': " + candidates.sorted().joined(separator: ", "))
        }
        if name.contains("/") {
            let candidate = candidates[0]
            let suffix = candidate.utf8.suffix(name.utf8.count)
            guard suffix.elementsEqual(name.utf8) else {
                throw BarenError("Canonically equivalent Unicode filenames are unsupported: " + name)
            }
        }
        guard let file = try ProjectInputs.readDisk(candidates[0], root: root) else {
            throw BarenError("Indexed TeX source disappeared: " + candidates[0])
        }
        return ResolvedInput(path: name, file: file.file, origin: "texmf-dist/" + file.path, isDistribution: true, modificationTime: file.modificationTime)
    }
}
#endif
