#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Files created by TeX belong to one compilation. The CLI publishes their
/// final contents in its own output generation, never in the source directory.
final class TeXFileState {
    struct Reader {
        let path: String
        let lines: [Substring]
        let lineOctets: [Int: Set<Int>]
        let pngEnvelope: Bool
        var index = 0
        var xeFile: XeTeXInputSession.File?
    }
    enum Operation {
        case open(Int, String)
        case close(Int)
        case write(Int, [TeXToken])
        case label(Int, String, ReferenceState.PendingLabel)
        case contents(ContentsRecord)
        case savePosition
    }
    // Each occurrence has its own numeric ID. Repacking a stored list can
    // change every ID without changing the operation, its source or order.
    final class Deferred {
        let operation: Operation
        let point: SourcePoint

        init(operation: Operation, point: SourcePoint) {
            self.operation = operation
            self.point = point
        }
    }
    var entry = ""
    var onEvent: (@Sendable (CompilationEvent) -> Void)?
    var capture: PortableInputCapture?
    private(set) var inputs: [String] = []
    private var seenInputs: Set<String> = []
    private var recordsOnlyExternalReads = false
    var readers: [Int: Reader] = [:]
    var writers: [Int: String] = [:]
    var requestedMissingBibliography = false
    var bibliographyCandidates: Set<String> = []

    func needsBibliography(_ name: String) -> Bool {
        requestedMissingBibliography && files[name] == nil &&
            !seenInputs.contains(name) && seenInputs.isDisjoint(with: bibliographyCandidates)
    }

    var files: [String: String] = [:]
    var inherited: [String: String] = [:]
    var pathSpellings: [String: String] = [:]
    var epsPaths: Set<String> = []
    // Derived images are private to this pass. They do not become
    // auxiliary text or inputs in a portable project.
    var convertedEPS: [String: (image: ConvertedEPS, time: BarenFileTime?, source: String)] = [:]
    // Generated images depend on their source EPS. Both the document's
    // input list and any timestamp query must name the original file.
    func sourcePath(_ name: String) -> String {
        convertedEPS[name]?.source ?? name
    }

    func recordInput(_ name: String) {
        let path = sourcePath(name)
        // Decide at open time. A later write can shadow an external file
        // whose original contents have already affected the replay.
        if recordsOnlyExternalReads && (inherited[path] != nil || files[path] != nil) { return }
        if seenInputs.insert(path).inserted { inputs.append(path) }
    }

    func inheritXeReplayInputs(from parent: TeXFileState) {
        recordsOnlyExternalReads = true
        capture = parent.capture
        pathSpellings = parent.pathSpellings
        readers = parent.readers.mapValues { reader in
            var copy = reader
            copy.xeFile = reader.xeFile?.copyForReplay()
            return copy
        }
    }

    func adoptXeReplayInputs(from replay: TeXFileState) throws {
        // Font adoption may have added metrics to the enclosing capture.
        if var combined = capture, let found = replay.capture {
            try combined.merge(found)
            capture = combined
        }
        pathSpellings.merge(replay.pathSpellings) { _, current in current }
        readers = replay.readers
        for path in replay.inputs { recordInput(path) }
    }

    var byteCount = 0
    var logOnly: [String] = []
    var transcriptBytes = 0
    var storedWrites: [Int: Deferred] = [:]
    var nextID = 0
    private(set) var pending: [Int: Deferred] = [:]
    // Track the occurrences actually on the contribution list. A box
    // merely held in a register must not force future pages through a
    // live column or claim the destination of a later physical label.
    private var pendingRepeats: [String: Int] = [:]

    func addPending(_ operation: Deferred, id: Int) {
        pending[id] = operation
        if case let .label(_, name, label) = operation.operation, label.occurrence == .pendingDuplicate {
            pendingRepeats[name, default: 0] += 1
        }
    }

    @discardableResult
    func takePending(_ id: Int) -> Deferred? {
        guard let operation = pending.removeValue(forKey: id) else { return nil }
        if case let .label(_, name, label) = operation.operation, label.occurrence == .pendingDuplicate {
            if pendingRepeats[name] == 1 { pendingRepeats.removeValue(forKey: name) }
            else { pendingRepeats[name]? -= 1 }
        }
        return operation
    }

    func needsDestinationRecovery(_ withheld: Set<String>) -> Bool {
        !withheld.isEmpty && !withheld.isDisjoint(with: pendingRepeats.keys)
    }

    // A recovered label has no explicit anchor in its stored box. Keep
    // its original operation identity even when a copy gets a fresh ID.
    var recoveredDestinations: [String: Deferred] = [:]
    var shippingPage: Int64?
    // A preamble can report messages and resolve inputs. A deferred
    // write is an immutable instruction. Copy its queue and counter, never
    // the stream objects or an already published result.
    var canResumeBeforeOutput: Bool {
        !requestedMissingBibliography && bibliographyCandidates.isEmpty &&
            readers.isEmpty && writers.isEmpty && files.isEmpty && inherited.isEmpty &&
            epsPaths.isEmpty && convertedEPS.isEmpty && byteCount == 0 &&
            storedWrites.isEmpty && pending.count <= 256 && recoveredDestinations.isEmpty && shippingPage == nil
    }

    func restoreBeforeOutput(from source: TeXFileState) {
        nextID = source.nextID
        pending = source.pending
        pendingRepeats = source.pendingRepeats
        entry = source.entry
        inputs = source.inputs
        seenInputs = source.seenInputs
        pathSpellings = source.pathSpellings
        capture = source.capture
        logOnly = source.logOnly
        transcriptBytes = source.transcriptBytes
    }

    var auxPath: String {
        let name = entry.split(separator: "/").last.map(String.init) ?? "texput"
        let stem = name.lastIndex(of: ".").map { String(name[..<$0]) } ?? name
        return stem + ".aux"
    }
}

extension EngineJob {
    func checkVirtualPathSpelling(_ path: String) throws {
        do {
            try ProjectInputs.checkPathSpelling(path, in: io.pathSpellings)
            try ProjectInputs.checkPathSpelling(path, in: io.files)
            try ProjectInputs.checkPathSpelling(path, in: io.inherited)
            if let capture = io.capture { try ProjectInputs.checkPathSpelling(path, in: capture.files) }
            try project.checkPathSpelling(path)
        } catch let error as BarenError { throw fail(error) }
    }

    func virtualSource(_ name: String, conditional: Bool = false) throws -> ResolvedInput? {
        let path = try ProjectInputs.relativePath(name)
        try checkVirtualPathSpelling(path)
        if let item = io.convertedEPS[path] {
            return ResolvedInput(path: path, file: .text(item.image.pdf), origin: path, modificationTime: item.time)
        }
        if let text = io.files[path] ?? io.inherited[path] {
            io.pathSpellings[path] = path
            return ResolvedInput(path: path, file: .text(text), origin: path)
        }
        guard let input = try project.readIfPresent(name, conditional: conditional) else { return nil }
        io.capture?.record(input, as: path)
        io.pathSpellings[path] = path
        if engineProfile == .pTeX {
            let decoded = try PTeXSourceEncoding.decode(input.file, path: input.path)
            return ResolvedInput(path: input.path, file: decoded, origin: input.origin, isDistribution: input.isDistribution, modificationTime: input.modificationTime)
        }
        return input
    }

    func virtualInput(_ name: String) throws -> (path: String, text: String)? {
        guard let input = try virtualSource(name) else { return nil }
        return (input.path, try input.text)
    }

    func synchronizeFileIO() throws {
        if io.shippingPage == nil { try advanceLayoutProbe() }
    }

    func applyShippedIO(_ nodes: [ShippedTeXOperation]) throws {
        // Both direct and standard physical shipouts reach this point,
        // including pages with no deferred writes.
        if engineProfile == .pdfTeX { try checkPDFHeader(at: point) }
        guard !nodes.isEmpty else { return }
        let oldPoint = point
        let oldMarks = activeOutputMarks
        let oldPage = io.shippingPage
        defer { io.shippingPage = oldPage; point = oldPoint; activeOutputMarks = oldMarks }
        var remaining: [Int: Int] = [:]
        for node in nodes { remaining[node.id, default: 0] += 1 }
        for node in nodes {
            guard let saved = io.pending[node.id] else { throw fail("Unknown deferred stream operation") }
            remaining[node.id, default: 0] -= 1
            // The same save-position node can be traversed repeatedly in a
            // leader. Stream writes are suppressed there; positions are not.
            if case .savePosition = saved.operation {
                if remaining[node.id] == 0 { io.takePending(node.id) }
            } else { io.takePending(node.id) }
            point = saved.point
            io.shippingPage = node.page
            activeOutputMarks = node.marks
            if case let .label(_, name, label) = saved.operation, label.occurrence == .pendingDuplicate {
                guard io.recoveredDestinations[name] !== saved else {
                    throw fail("Duplicate physical copy of a recovered destination: " + name)
                }
                if !refs.writtenLabels.contains(name) { io.recoveredDestinations[name] = saved }
            }
            if case .savePosition = saved.operation {
                try saveShippedPosition(x: node.xSP, y: node.ySP)
            } else {
                try performFileOperation(saved.operation, physicallyDeferred: true)
            }
        }
    }

    @discardableResult
    func fileOperation(_ operation: TeXFileState.Operation, immediate: Bool, at source: SourcePoint,
                       emitNode: Bool = true) throws -> Int? {
        try checkRunningHeadIO(at: source)
        if immediate { try performFileOperation(operation); return nil }
        let id = try queueOperation(.init(operation: operation, point: source), stored: storesBoxWrites)
        if emitNode {
            let savesPosition: Bool
            if case .savePosition = operation { savesPosition = true } else { savesPosition = false }
            emit(.deferredIO(id, savesPosition: savesPosition))
        }
        return id
    }

    func queueOperation(_ operation: TeXFileState.Deferred, stored: Bool) throws -> Int {
        guard io.nextID < 65_536 else { throw fail("Deferred stream operation limit exceeded") }
        let id = io.nextID
        io.nextID += 1
        if stored { io.storedWrites[id] = operation }
        else { io.addPending(operation, id: id) }
        return id
    }

    // Repeated save-position nodes in a packed leader retain one identity
    // within the copied list. Allocate once per original identity, then let
    // the caller preserve every occurrence in physical traversal order.
    func copyStoredOperations(_ identifiers: [Int], stored: Bool) throws -> [Int: Int] {
        var replacements: [Int: Int] = [:]
        for id in identifiers where replacements[id] == nil {
            guard let operation = io.storedWrites[id] else { throw fail("Missing stored stream operation") }
            replacements[id] = try queueOperation(operation, stored: stored)
        }
        return replacements
    }

    func appendOutput(_ text: String, to name: String) throws {
        try checkVirtualPathSpelling(name)
        let count = text.utf8.count
        guard io.convertedEPS[name] == nil else { throw fail("Cannot overwrite a converted EPS image: " + name) }
        guard io.files[name] != nil || io.files.count + io.convertedEPS.count < 256 else { throw fail("Virtual output file count exceeds 256") }
        guard (io.files[name]?.utf8.count ?? 0) + count <= ProjectInputs.fileLimit,
              io.byteCount + count <= ProjectInputs.jobLimit else { throw fail("Virtual output limit exceeded: " + name) }
        io.files[name, default: ""].append(text)
        io.pathSpellings[name] = name
        io.byteCount += count
        if let notify = io.onEvent { notify(.wroteVirtualFile(name)); try JobDeadline.check() }
    }

    func transcriptLine(_ text: String) -> String {
        var lines = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if Int(scalar.value) == state.newLineCharacter && (usesXeTokens || scalar.value < 256) {
                lines.append("\n")
            } else if scalar.value < 32 || scalar.value == 127 {
                // TeX prints nonprinting ASCII using its double-caret spelling.
                lines.append("^")
                lines.append("^")
                lines.append(Unicode.Scalar(scalar.value ^ 64)!)
            } else if usesXeTokens, (128..<160).contains(scalar.value) {
                // XeTeX prints C1 controls with two lower-case hex digits.
                lines.append("^")
                lines.append("^")
                lines.append(contentsOf: String(scalar.value, radix: 16).unicodeScalars)
            } else {
                lines.append(scalar)
            }
        }
        return String(lines)
    }

    func recordTranscript(_ value: String, logOnly: Bool = false) throws {
        let bytes = value.utf8.count + 1
        guard bytes <= ProjectInputs.jobLimit - io.transcriptBytes else { throw fail("Stream transcript limit exceeded") }
        io.transcriptBytes += bytes
        if logOnly { io.logOnly.append(value) } else { messages.append(value) }
    }

    func performFileOperation(_ operation: TeXFileState.Operation, physicallyDeferred: Bool = false) throws {
        let previousWriteMode = inWriteExpansion
        inWriteExpansion = true
        defer { inWriteExpansion = previousWriteMode }
        switch operation {
        case .savePosition:
            throw fail("A saved position requires a physical shipout location")
        case let .open(number, path):
            try checkVirtualPathSpelling(path)
            // dvips reads the artwork after TeX closes its output streams.
            guard !io.epsPaths.contains(path) else { throw fail("Cannot overwrite an included EPS file: " + path) }
            guard !io.writers.contains(where: { $0.key != number && $0.value == path }) else {
                throw fail("Two output streams cannot hold the same virtual file: " + path)
            }
            guard io.files[path] != nil || io.files.count + io.convertedEPS.count < 256 else { throw fail("Virtual output file count exceeds 256") }
            if let ext = path.split(separator: ".").last.map(String.init),
               path == listFilename(ext), ext != "aux",
               case .characterConstant(let stream)? = state.definitions[.control("tf@" + ext)], stream == number {
                refs.initialLists[path] = try virtualInput(path)?.text ?? ""
            }
            io.byteCount -= io.files[path]?.utf8.count ?? 0
            io.files[path] = ""
            io.pathSpellings[path] = path
            io.writers[number] = path
        case let .close(number):
            io.writers.removeValue(forKey: number)
        case let .write(number, tokens):
            let protect = TeXSymbol.control("protect")
            let old = state.definitions[protect]
            let protectsAtShipout = physicallyDeferred && pageProfileActive
            if protectsAtShipout { state.definitions[protect] = .alias(.control("noexpand")) }
            defer { if protectsAtShipout { state.definitions[protect] = old } }
            let text = try diagnosticText(tokens: tokens, typeout: false)
            let value = transcriptLine(text)
            if let path = io.writers[number] {
                try appendOutput(value + "\n", to: path)
                // Package-defined records can affect the next run without
                // invoking a built-in reference. Count only executed writes;
                // an unused stored box or an unrelated file needs no rerun.
                if refs.openedDocumentAuxiliary && (path == io.auxPath || refs.initialPartAux[path] != nil) {
                    refs.customAuxiliaryWrites = true
                }
            }
            else { try recordTranscript(value, logOnly: number < 0) }
        case let .contents(record): try writeContents(record)
        case let .label(stream, key, record):
            let firstWrite = refs.writtenLabels.insert(key).inserted
            if record.occurrence == .pendingDuplicate && refs.withheld.contains(key) {
                throw fail("A repeated label lost its destination before physical shipout")
            }
            // A top float can physically write a later occurrence before
            // the body writes the original. Count duplicate writes once,
            // regardless of which occurrence reached the page first.
            if firstWrite && record.occurrence == .pendingDuplicate {
                refs.pendingFirstWrites.insert(key)
            } else if !firstWrite && (record.occurrence == .pendingDuplicate
                        || (record.occurrence == .original && refs.pendingFirstWrites.remove(key) != nil)) {
                messages.append("Label '" + key + "' multiply defined")
            }
            let protect = TeXSymbol.control("protect")
            let oldProtect = state.definitions[protect]
            defer { state.definitions[protect] = oldProtect }
            state.definitions[protect] = .alias(.control("noexpand"))
            let label = try diagnosticText(tokens: record.value, typeout: false)
            let page = try diagnosticText(tokens: [controlToken("thepage")], typeout: false)
            let rest = try [record.title, record.target, record.extra].map { try diagnosticText(tokens: $0, typeout: false) }
            let fields = ([label, page] + rest).map { "{" + $0 + "}" }.joined()
            try writeAuxRecord("\\newlabel{" + key + "}{" + fields + "}", to: stream)
        }
    }

    func streamNumber() throws -> Int {
        let n = try integer()
        guard (0...15).contains(n) else { throw fail("File stream number outside 0...15") }
        return n
    }

    func streamPath(defaultExtension ext: String, preserveCurrentDirectory: Bool = false) throws -> String {
        try scanOptionalEquals()
        let path = try fileArgument()
        guard !path.isEmpty else { throw fail("Empty stream filename") }
        let last = path.split(separator: "/").last ?? ""
        let full = !ext.isEmpty && !last.unicodeScalars.contains(".") ? path + "." + ext : path
        do {
            let relative = try ProjectInputs.relativePath(full)
            return preserveCurrentDirectory && full.hasPrefix("./") ? "./" + relative : relative
        }
        catch let error as BarenError { throw fail(error) }
    }

    @discardableResult
    func outputCommand(_ name: String, immediate: Bool, at source: SourcePoint,
                       emitNode: Bool = true) throws -> Int? {
        try checkRunningHeadIO(at: source)
        let operation: TeXFileState.Operation
        switch name {
        case "openout":
            operation = try .open(streamNumber(), streamPath(defaultExtension: "tex"))
        case "closeout":
            operation = try .close(streamNumber())
        case "write":
            let number = try integer()
            guard number != 18 || (immediate && engineProfile == .pdfTeX) else {
                throw fail("Shell write stream is unavailable")
            }
            let opening = try expandedOperand("opening brace of write")
            try expect(opening, 1, "opening brace of write")
            // Both immediate and deferred writes first scan an unexpanded
            // token list. Expansion is a separate read even for \immediate.
            let tokens = try groupBody(storing: true)
            if number == 18 {
                try convertEPSRequest(diagnosticText(tokens: tokens, typeout: false), at: source)
                return nil
            }
            operation = .write(number, tokens)
        default: throw fail("Expected openout, write or closeout")
        }
        return try fileOperation(operation, immediate: immediate, at: source, emitNode: emitNode)
    }

    func openInputStream(at source: SourcePoint) throws {
        let number = try streamNumber()
        let path = try streamPath(defaultExtension: "tex", preserveCurrentDirectory: true)
        guard let input = try virtualSource(path) else {
            io.readers.removeValue(forKey: number)
            if let search = loader.graphicsSearch, !search.missed.isEmpty,
               isGraphicsReaderOperation("openin", in: "Gread@generic@aux", at: source) {
                loader.graphicsSearch?.missingStream = (number, path)
            }
            return
        }
        try checkInputSession()
        if let xeInput {
            // Capture the default encoding when the stream is opened.
            // Read and normalize each line only when TeX requests it.
            let cursor = try openXeSource(input, in: xeInput, asStream: true)
            io.recordInput(input.path)
            io.readers[number] = .init(path: input.path, lines: [], lineOctets: [:],
                                       pngEnvelope: input.file.hasPNGHeaderAndTrailer, xeFile: cursor)
            return
        }
        try chargeInput(input.file.byteCount, for: .data)
        io.recordInput(input.path)
        func endOfLine(_ c: Character) -> Bool { c == "\n" || c == "\r" || c == "\r\n" }
        let source = input.file.forTeX()
        var lines = source.text.split(omittingEmptySubsequences: false, whereSeparator: endOfLine)
        if source.text.isEmpty { lines = [] }
        else if let last = source.text.last, endOfLine(last) { lines.removeLast() }
        var lineOctets: [Int: Set<Int>] = [:]
        if !source.rawOctets.isEmpty {
            var line = 0, column = 0, afterCR = false
            for (offset, scalar) in source.text.unicodeScalars.enumerated() {
                if source.rawOctets.contains(offset) { lineOctets[line, default: []].insert(column) }
                if scalar == "\r" || scalar == "\n" {
                    if scalar == "\r" || !afterCR { line += 1 }
                    column = 0
                } else { column += 1 }
                afterCR = scalar == "\r"
            }
        }
        io.readers[number] = .init(path: input.path, lines: lines, lineOctets: lineOctets,
                                   pngEnvelope: input.file.hasPNGHeaderAndTrailer)
    }

    func readStream(lineMode: Bool, global: Bool, at source: SourcePoint) throws {
        let number = try integer()
        guard try glueKeyword("to") else { throw fail("Expected to after input stream number") }
        let target = try definitionTarget(nonspace("read target"))
        guard var reader = io.readers[number] else { throw fail("Interactive terminal input is unavailable for closed stream") }
        var body: [TeXToken] = [], depth = 0
        repeat {
            let line = reader.index + 1
            let octets = reader.lineOctets[reader.index] ?? []
            let decoded: XeTeXInput.Line?
            let eof: Bool
            var raw: Substring
            if let file = reader.xeFile {
                decoded = try readXeLine(file)
                eof = decoded == nil
                raw = decoded?.text[...] ?? Substring()
            } else {
                decoded = nil
                eof = reader.index >= reader.lines.count
                raw = eof ? Substring() : reader.lines[reader.index]
                while raw.last == " " { raw = raw.dropLast() }
            }
            if eof { io.readers.removeValue(forKey: number) }
            else { reader.index += 1; io.readers[number] = reader }
            let position = SourcePoint(file: reader.path, line: line, column: 1)
            if lineMode {
                body = symbolList(String(raw), position, rawUTF8: reader.xeFile == nil && !engineProfile.isJapanese)
                for offset in octets { body[offset].spelling = .single }
                if (0...255).contains(state.endLineCharacter), let end = Unicode.Scalar(state.endLineCharacter) {
                    body.append(TeXToken(symbol: .character(end, end == " " ? 10 : 12), point: position))
                }
            } else {
                // A host can reject a format before this scanner consumes
                // text. A PNG signature with an assigned category still
                // belongs to TeX, as do raw line reads and ordinary streams.
                if line == 1, !eof, source.file == "graphics.sty", isEPSBoundingBoxRead(at: source) {
                    let png = reader.pngEnvelope && (reader.xeFile != nil || octets.contains(0)) &&
                        !state.categories.acceptsPhysicalOctet("\u{89}")
                    let rejected = (!reader.pngEnvelope || png) && hostRejectsEPSScan(of: reader.path)
                    if png || rejected {
                        let image = png ? "PNG image" : "image"
                        var diagnostic = fail("Unsupported \(image) in an EPS bounding box scan", at: position)
                        diagnostic.requirement = rejected ?
                            .hostImageInEPSReader(generated: generatedGraphicNames) : .pngInEPSReader
                        throw diagnostic
                    }
                }
                let lexer: TeXReader
                if let decoded {
                    lexer = TeXReader(file: reader.path, xeLine: decoded)
                } else {
                    lexer = TeXReader(file: reader.path, text: String(raw) + "\n", firstLine: line,
                                      octets: octets, physicalOctets: !octets.isEmpty)
                }
                while let token = try lexer.next(categories: state.categories, endLineCharacter: state.endLineCharacter) {
                    if token.symbol.category == 1 { depth += 1 }
                    if token.symbol.category == 2 { depth -= 1 }
                    if depth < 0 { depth = 0; break }
                    if token.symbol.category == 6 { body.append(token) }
                    body.append(token)
                    guard body.count <= 250_000 else { throw fail("Read token list exceeds limit") }
                }
            }
            if eof && depth > 0 { throw fail("Unbalanced input at end of read stream") }
        } while depth > 0
        assign(target, .macro(TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)), global: global)
    }
}
