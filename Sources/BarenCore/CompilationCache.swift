#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

#if compiler(>=6.0) && canImport(Synchronization)
import Synchronization
#endif

/// An optional, single-document cache. Keep one value per open editor document.
/// A successful hit returns both Page IR and the final auxiliary files.
public struct BarenCompilationCache: Sendable {
    private struct Key: Equatable, Sendable {
        var entry: String
        var root: URL?
        var texmf: URL?
        var maxPasses: Int
        var font: BarenFontProfile
        var engine: BarenEngineProfile
        var readerLayout: ReaderPageLayout?
        var generateBibliography: Bool
        var generateIndex: Bool
        var indexStyle: String?
    }

    private struct Entry: Sendable {
        let key: Key
        let clock: EngineClock
        let clockFields: EngineClock.Fields
        let pdfTime: PDFCreationTime?
        let inputs: RecordedInputs
        let output: CompilationOutput
        var preamble: EditorPreambleBuffer?
    }
    private var previous: Entry?
    private(set) var resumedPreamble = false

    public init() {}

    /// True only if the last successful call reused a validated result.
    public private(set) var reusedLastCompilation = false

    public mutating func compileProject(entry: String, files: [String: String], maxPasses: Int = 5,
                                        fontProfile: BarenFontProfile = .bundled,
                                        engineProfile: BarenEngineProfile = .standard,
                                        readerLayout: ReaderPageLayout? = nil, generateBibliography: Bool = false, generateIndex: Bool = false, indexStyle: String? = nil) throws -> CompilationOutput {
        let key = Key(entry: entry, maxPasses: maxPasses, font: fontProfile, engine: engineProfile,
                      readerLayout: readerLayout, generateBibliography: generateBibliography, generateIndex: generateIndex, indexStyle: indexStyle)
        return try compile(key, project: ProjectInputs(files: files))
    }

    /// Immutable editor inputs, including original byte encodings and lookup
    /// provenance. Changes to an observed file's bytes, origin or distribution
    /// status invalidate the cached result, just as they do for filesystem input.
    public mutating func compileProject(entry: String, files: [String: String], byteFiles: [String: Data],
                                        origins: [String: String] = [:], distributionFiles: [String] = [], fileTimes: [String: BarenFileTime] = [:],
                                        stockTimesMetric: Data? = nil, stockT1Metrics: [String: Data] = [:],
                                        maxPasses: Int = 5, fontProfile: BarenFontProfile = .bundled,
                                        engineProfile: BarenEngineProfile = .standard,
                                        readerLayout: ReaderPageLayout? = nil, generateBibliography: Bool = false,
                                        generateIndex: Bool = false, indexStyle: String? = nil) throws -> CompilationOutput {
        let key = Key(entry: entry, maxPasses: maxPasses, font: fontProfile, engine: engineProfile,
                      readerLayout: readerLayout, generateBibliography: generateBibliography,
                      generateIndex: generateIndex, indexStyle: indexStyle)
        return try compile(key, project: ProjectInputs(files: files, byteFiles: byteFiles,
                                                      origins: origins, distributionFiles: distributionFiles, fileTimes: fileTimes,
                                                      stockTimesMetric: stockTimesMetric, stockT1Metrics: stockT1Metrics))
    }

    #if !os(WASI)
    public mutating func compileProject(entry: String, root: URL, maxPasses: Int = 5, texmf: URL? = nil,
                                        fontProfile: BarenFontProfile = .bundled,
                                        engineProfile: BarenEngineProfile = .standard,
                                        readerLayout: ReaderPageLayout? = nil, generateBibliography: Bool = false, generateIndex: Bool = false, indexStyle: String? = nil) throws -> CompilationOutput {
        let key = Key(entry: entry, root: root.standardizedFileURL, texmf: texmf?.standardizedFileURL,
                      maxPasses: maxPasses, font: fontProfile, engine: engineProfile,
                      readerLayout: readerLayout, generateBibliography: generateBibliography, generateIndex: generateIndex, indexStyle: indexStyle)
        // A fresh index notices added TDS files and changes of priority/ambiguity.
        return try compile(key, project: ProjectInputs.sources(root: root, texmf: texmf, engineProfile: engineProfile))
    }
    #endif

    private mutating func compile(_ key: Key, project: ProjectInputs) throws -> CompilationOutput {
        try JobDeadline.check()
        let clock = EngineClock.start()
        let pdfTime = PDFCreationTime.start()
        var sameContext = false
        if let previous, previous.key == key, previous.key.entry.utf8.elementsEqual(key.entry.utf8),
           (previous.key.indexStyle ?? "").utf8.elementsEqual((key.indexStyle ?? "").utf8),
           previous.clockFields.matches(previous.clock, clock),
           previous.pdfTime == nil || previous.pdfTime == pdfTime {
            if try previous.inputs.match(project), previous.clockFields.matches(previous.clock, EngineClock.start()),
               previous.pdfTime == nil || previous.pdfTime == PDFCreationTime.start() {
                try JobDeadline.check()
                reusedLastCompilation = true
                resumedPreamble = false
                return previous.output
            }
            sameContext = true
        }
        // A new job cannot mutate an earlier snapshot, even after a
        // value copy. Only publish its own checkpoint on success.
        let portable = key.root == nil && key.maxPasses > 1 && key.engine != .pTeX
        if !sameContext { previous?.preamble = nil }
        let canEvict = previous != nil && isKnownUniquelyReferenced(&previous!.preamble)
        let prior = portable ? previous?.preamble : nil
        let next = portable ? EditorPreambleBuffer() : nil
        let observed = InputDependencies(editor: project, rootQuery: key.entry)
        var didResume = false
        func build(_ slot: EditorPreamble?) throws -> CompilationOutput {
            let result = try Baren.compileProject(
                entry: key.entry, project: .recording(project, observed),
                maxPasses: key.maxPasses, fontProfile: key.font, engineProfile: key.engine,
                readerLayout: key.readerLayout, generateBibliography: key.generateBibliography,
                generateIndex: key.generateIndex, indexStyle: key.indexStyle, editorPreamble: slot)
            didResume = slot?.resumed == true
            try JobDeadline.check()
            return result.output
        }
        func borrow(_ source: EditorPreamble?) throws -> CompilationOutput {
            guard let next else { return try build(nil) }
            return try next.access { current in
                current?.prior = source
                current?.evictOnMiss = canEvict
                defer { current?.prior = nil }
                return try build(current)
            }
        }
        let output: CompilationOutput
        do {
            output = try prior?.access(borrow) ?? borrow(nil)
            try JobDeadline.check()
        } catch {
            // Preserve the last committed edit on interruption or a typo.
            // Drop it if the caller can no longer access its dependencies.
            if (try? shouldDiscard(key, project: project)) == true { previous = nil }
            throw error
        }
        // A change even during input validation must invalidate a result
        // when it affects a register observed in any compilation pass.
        if observed.cacheable, observed.clockFields.matches(clock, EngineClock.start()),
           !observed.readPDFTime || pdfTime == PDFCreationTime.start() {
            previous = Entry(key: key, clock: clock, clockFields: observed.clockFields,
                             pdfTime: observed.readPDFTime ? pdfTime : nil,
                             inputs: RecordedInputs(observed),
                             output: output, preamble: next)
        } else {
            previous = nil
        }
        resumedPreamble = didResume
        reusedLastCompilation = false
        return output
    }

    // If a deadline or cancellation interrupts validation, keep the prior
    // entry for revalidation on a later call. Never replace the job's error.
    private func shouldDiscard(_ key: Key, project: ProjectInputs) throws -> Bool {
        try JobDeadline.check()
        guard key.root == nil, let previous, previous.key.root == nil,
              previous.key.entry.utf8.elementsEqual(key.entry.utf8) else { return true }
        return try !previous.inputs.stillAccessible(in: project)
    }
}

// EngineJob is not Sendable. Borrow it only for a synchronous call.
// A concurrent edit of a copied cache can fall back to a fresh compile
// immediately. No lock spans an await, or nests a second shared lock.
private final class EditorPreambleBuffer: Sendable {
    let access: @Sendable ((EditorPreamble?) throws -> CompilationOutput) throws -> CompilationOutput

    init() {
        #if compiler(>=6.0) && canImport(Synchronization)
        if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *) {
            let buffer = Mutex(EditorPreamble())
            access = { build in
                try buffer.withLockIfAvailable { slot in try build(slot) } ?? build(nil)
            }
            return
        }
        #endif
        access = { try $0(nil) }
    }
}

// Immutable prefix of the dependency trace. A fresh read must match
// content, resolution, file times actually queried and failed lookups.
struct RecordedInputs: Sendable {
    let inputs: [String: InputObservation]
    let spellingOnly: Set<String>
    let conditionalOnly: Set<String>
    let fileTimes: [String: BarenFileTime]
    let stockMetrics: [String: InputObservation]

    init(_ reads: InputDependencies) {
        inputs = reads.files
        spellingOnly = reads.spellingOnly
        conditionalOnly = reads.conditionalOnly
        fileTimes = reads.fileTimes
        stockMetrics = reads.stockMetrics
    }

    // The virtual layer checks the normalized spelling before trying
    // a physical read. Even a missing ./ query can be shadowed by a
    // generated file. Matching by Swift key also catches a canonically
    // equivalent spelling, which the normal interpreter must diagnose.
    func overlaps(_ inherited: [String: String]) -> Bool {
        guard !inherited.isEmpty else { return false }
        if spellingOnly.contains(where: { inherited[$0] != nil }) { return true }
        return inputs.keys.contains { key in
            let path = key.hasPrefix("./") ? String(key.dropFirst(2)) : key
            return inherited.index(forKey: path) != nil
        }
    }

    // A failed edit of an included chapter is just as undoable as an
    // edit of the root. Only retain results whose sources are still
    // available under the same provenance. This never authorizes a hit.
    func stillAccessible(in project: ProjectInputs) throws -> Bool {
        for (name, expected) in inputs {
            try JobDeadline.check()
            let current = try? project.readIfPresent(name, conditional: conditionalOnly.contains(name))
            if !expected.hasAccess(to: current) { return false }
        }
        for (name, expected) in stockMetrics {
            try JobDeadline.check()
            if !expected.hasAccess(to: try? project.distributionStockMetric(name)) { return false }
        }
        return true
    }

    func match(_ project: ProjectInputs, excludingRoot: String? = nil) throws -> Bool {
        // Opening a virtual output checks its spelling against the project
        // without reading the file. Its content and existence are immaterial.
        for name in spellingOnly {
            try JobDeadline.check()
            do { try project.checkPathSpelling(name) }
            catch { return false }
        }
        for (name, expected) in inputs {
            if let excludingRoot, name.utf8.elementsEqual(excludingRoot.utf8) { continue }
            try JobDeadline.check()
            do {
                let now = try project.readIfPresent(name, conditional: conditionalOnly.contains(name))
                if let now, let time = fileTimes[now.path], now.modificationTime != time {
                    return false
                }
                if !expected.matches(now) { return false }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A changed source may no longer ask for this invalid or ambiguous file.
                // Only the current compiler run can decide whether to diagnose it.
                return false
            }
        }
        for (name, expected) in stockMetrics {
            try JobDeadline.check()
            do {
                if !expected.matches(try project.distributionStockMetric(name)) { return false }
            } catch is CancellationError { throw CancellationError() }
            catch { return false }
        }
        return true
    }
}

/// A cached page already owns these pixels. Keep only the missing chunk
/// separately, without a slice retaining the full original PNG allocation.
struct SharedRasterInput: Sendable {
    let display: Data
    let offset: Int
    let chunk: Data

    init?(source: Data, display: Data, profile: Range<Int>?) {
        self.display = display
        let omitted = profile ?? (0..<0)
        guard omitted.lowerBound >= 0, omitted.upperBound <= source.count else { return nil }
        offset = omitted.lowerBound
        chunk = source.subdata(in: (source.startIndex + offset)..<(source.startIndex + omitted.upperBound))
        // A future presentation transform must never weaken byte identity.
        guard matches(.bytes(source)) else { return nil }
    }

    func matches(_ file: TeXInputFile) -> Bool {
        guard case let .bytes(data) = file, data.count == display.count + chunk.count else { return false }
        if chunk.isEmpty { return data == display }
        return data.prefix(offset) == display.prefix(offset)
            && data.dropFirst(offset).prefix(chunk.count) == chunk
            && data.dropFirst(offset + chunk.count) == display.dropFirst(offset)
    }
}

enum InputObservation: Sendable {
    case missing
    case found(path: String, file: TeXInputFile, origin: String, isDistribution: Bool)
    case shared(path: String, raster: SharedRasterInput, origin: String, isDistribution: Bool)

    init(_ input: ResolvedInput?) {
        if let input { self = .found(path: input.path, file: input.file, origin: input.origin, isDistribution: input.isDistribution) }
        else { self = .missing }
    }

    func hasAccess(to input: ResolvedInput?) -> Bool {
        switch self {
        case .missing: return true
        case let .found(path, _, origin, distributed), let .shared(path, _, origin, distributed):
            guard let input else { return false }
            return path.utf8.elementsEqual(input.path.utf8) && origin.utf8.elementsEqual(input.origin.utf8)
                && distributed == input.isDistribution
        }
    }

    func matches(_ input: ResolvedInput?) -> Bool {
        switch (self, input) {
        case (.missing, nil): return true
        case let (.shared(_, raster, _, _), input?):
            return hasAccess(to: input) && raster.matches(input.file)
        case let (.found(_, file, _, _), input?):
            // TeX consumes scalars. Swift String equality folds canonically
            // equivalent Unicode spellings, which can have different TeX tokens.
            return hasAccess(to: input) && file.sameBytes(as: input.file)
        default: return false
        }
    }
}

/// One recorder spans all passes. Generated local streams do not reach ProjectInputs.
final class InputDependencies {
    private(set) var files: [String: InputObservation] = [:]
    // A directory can be a miss only for a conditional lookup. If any
    // pass also reads the same query strictly, strict revalidation wins.
    private(set) var conditionalOnly: Set<String> = []
    private(set) var stockMetrics: [String: InputObservation] = [:]
    private var valid = true
    private let inMemoryEditor: Bool
    private(set) var spellingOnly = Set<String>()
    private var borrowedBytes = 0
    var cacheable: Bool { valid && bytes + borrowedBytes <= ProjectInputs.jobLimit }
    var clockFields: EngineClock.Fields = []
    var readClock: Bool { !clockFields.isEmpty }
    var readPDFTime = false
    var fileTimes: [String: BarenFileTime] = [:]
    private var bytes = 0

    private(set) var rootQuery: String?

    init(editor: ProjectInputs? = nil, rootQuery: String? = nil) {
        self.rootQuery = rootQuery
        // Both forms of in-memory editor input own these bytes for the
        // entire invocation. Filesystem, diagnostic replay and ordinary
        // pass recorders must continue charging every read immediately.
        inMemoryEditor = editor?.isEditorInput == true
    }

    // A snapshot cannot escape over budget. Reconcile the borrowed bytes
    // only against PNGs present in the final, returned page document.
    func shareRasters(_ images: PDFImageStore, in document: PageDocument) throws {
        guard valid, borrowedBytes > 0, !cacheable, document.rasterImages != nil else { return }
        for name in Array(files.keys) {
            try JobDeadline.check()
            guard case let .found(path, file, origin, distributed) = files[name],
                  file.hasPNGEnvelope(path: path), case let .bytes(source) = file,
                  let output = images.presentation(of: source, in: document),
                  let raster = SharedRasterInput(source: source, display: output.png, profile: output.profile)
            else { continue }
            files[name] = .shared(path: path, raster: raster, origin: origin, isDistribution: distributed)
            borrowedBytes -= source.count
            bytes += raster.chunk.count
        }
    }

    // A failed physical read is different from a successful "not found".
    // Neither reuse nor a portable replay may silently turn it into a miss.
    func invalidate() {
        files.removeAll()
        spellingOnly.removeAll()
        conditionalOnly.removeAll()
        stockMetrics.removeAll()
        valid = false
    }
    func recordStockMetric(_ name: String, _ input: ResolvedInput?) {
        guard valid else { return }
        if let old = stockMetrics[name] {
            if !old.matches(input) { invalidate() }
            return
        }
        bytes += input?.file.byteCount ?? 0
        guard bytes <= ProjectInputs.jobLimit else { invalidate(); return }
        stockMetrics[name] = InputObservation(input)
    }

    // Only in-memory projects compare virtual names against an input map.
    // Swift also folds some ASCII keys (for example K and the Kelvin sign).
    func recordSpelling(_ path: String) {
        guard valid, inMemoryEditor else { return }
        if let existing = files.index(forKey: path) {
            if !files[existing].key.utf8.elementsEqual(path.utf8) { invalidate() }
        } else if let existing = spellingOnly.firstIndex(of: path) {
            if !spellingOnly[existing].utf8.elementsEqual(path.utf8) { invalidate() }
        } else {
            guard spellingOnly.count < 1024, path.utf8.count <= ProjectInputs.jobLimit - bytes
            else { invalidate(); return }
            spellingOnly.insert(path)
            bytes += path.utf8.count
        }
    }

    func record(_ name: String, _ input: ResolvedInput?, conditional: Bool = false) {
        guard valid else { return }
        // A full lookup will recheck the spelling. Transfer its charge
        // instead of retaining the same name twice at the input limit.
        if !spellingOnly.isEmpty {
            let path = name.hasPrefix("./") ? String(name.dropFirst(2)) : name
            if let old = spellingOnly.remove(path) {
                guard old.utf8.elementsEqual(path.utf8) else { invalidate(); return }
                bytes -= old.utf8.count
            }
        }
        if let index = files.index(forKey: name) {
            if name == rootQuery { rootQuery = nil }
            let previous = files[index]
            if name.utf8.elementsEqual(previous.key.utf8), previous.value.matches(input) {
                if !conditional { conditionalOnly.remove(name) }
                return
            }
        } else {
            bytes += name.utf8.count
            if inMemoryEditor, let input, input.file.hasPNGEnvelope(path: input.path) {
                borrowedBytes += input.file.byteCount
                guard borrowedBytes <= ProjectInputs.rasterLimit else { invalidate(); return }
            } else {
                bytes += input?.file.byteCount ?? 0
            }
            if files.count < 1024 && bytes <= ProjectInputs.jobLimit {
                files[name] = InputObservation(input)
                if conditional { conditionalOnly.insert(name) }
                return
            }
        }
        // Inconsistent disk reads or a large trace disable reuse for this job.
        // The document itself still follows the ordinary compiler's limits.
        invalidate()
    }
}
