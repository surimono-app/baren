import BarenCore
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif
#if os(WASI)
import WASILibc
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

enum CompileOperation: String, Decodable {
    case compileProject, classicDVI, inspectExpansion

    init(from decoder: Decoder) throws {
        let input = try decoder.singleValueContainer()
        guard let name = try? input.decode(String.self), let operation = Self(rawValue: name) else {
            throw BarenError("Unsupported Baren operation. Use compileProject, classicDVI or inspectExpansion.")
        }
        self = operation
    }
}

struct CompileRequest: Decodable {
    let entry: String
    let files: [String: String]
    var byteFiles: [String: Data]?
    var fileTimes: [String: BarenFileTime]?
    var origins: [String: String]?
    var distributionFiles: [String]?
    var stockTimesMetric: Data?
    var stockT1Metrics: [String: Data]?
    var operation: CompileOperation?
    var inspectionReplies: [String]?
    var maxPasses: Int?
    var timeoutMilliseconds: Int?
    var fontProfile: BarenFontProfile?
    var engineProfile: BarenEngineProfile?
    var latexEngine: LaTeXEngine?
    var readerLayout: ReaderPageLayout?
    var includeMissingInput: Bool?
    var generateBibliography: Bool?
    var generateIndex: Bool?
    var indexStyle: String?
}

struct CompileResponse: Encodable {
    let ok: Bool
    var document: PageDocument? = nil
    var auxiliary: AuxiliaryOutput? = nil
    var dvi: Data? = nil
    var error: String? = nil
    var missingInput: MissingTeXInput? = nil
    var inspection: ExpansionInspection? = nil
    var packageLookup: TeXPackageCatalog.Lookup? = nil
    var packageInventory: TeXPackageCatalog.Inventory? = nil
}

enum Request: Decodable {
    case compile(CompileRequest)
    case replayStop(StoppedProject)
    case lookupPackage(String, TeXPackageCatalog)
    case listPackages(TeXPackageCatalog)

    private enum Key: String, CodingKey { case protocolVersion, operation, replayStop, path, catalog, entry, files, byteFiles }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        // Requests predating the version field use the original protocol.
        // A future protocol, even on a diagnostic request, is not version 1.
        if container.contains(.protocolVersion),
           (try? container.decode(Int.self, forKey: .protocolVersion)) != 1 {
            throw BarenError("Unsupported Baren request protocol version. Expected 1.")
        }
        if container.contains(.replayStop) {
            guard !container.contains(.operation) else {
                throw BarenError("Diagnostic replay cannot specify a compilation operation.")
            }
            self = .replayStop(try container.decode(StoppedProject.self, forKey: .replayStop))
        } else if let operation = try? container.decode(String.self, forKey: .operation),
                  operation == "lookupPackage" || operation == "listPackages" {
            // Keep metadata queries separate from jobs, including entry resolution.
            guard !container.contains(.entry), !container.contains(.files), !container.contains(.byteFiles) else {
                throw BarenError("A package lookup cannot include project files.")
            }
            let path: String?
            if operation == "listPackages" {
                guard !container.contains(.path) else {
                    throw BarenError("A package inventory cannot include a file path.")
                }
                path = nil
            } else {
                path = try container.decode(String.self, forKey: .path)
            }
            let catalog = try container.contains(.catalog) ? container.decode(TeXPackageCatalog.self, forKey: .catalog)
                                                          : TeXPackageCatalog.standard()
            if let path { self = .lookupPackage(path, catalog) }
            else { self = .listPackages(catalog) }
        } else {
            self = .compile(try CompileRequest(from: decoder))
        }
    }
}

// WASI preview 1 command. The host grants stdin, stdout and stderr only.
// Use buffered reads so malformed or unbounded input cannot fill guest memory.
func readRequest() throws -> Request {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 16_384)
    while true {
        let count = buffer.withUnsafeMutableBytes { bytes in
            fread(bytes.baseAddress, 1, bytes.count, stdin)
        }
        if count == 0 {
            guard ferror(stdin) == 0 else { throw BarenError("Failed to read input") }
            break
        }
        // Two 8 MiB byte budgets, with room for Base64 and JSON metadata.
        guard data.count + count <= 24 * 1_048_576 else { throw BarenError("JSON input exceeds 24 MiB") }
        data.append(contentsOf: buffer.prefix(count))
    }
    return try JSONDecoder().decode(Request.self, from: data)
}

func compile() -> CompileResponse {
    var includeMissingInput = false
    do {
        let request: CompileRequest
        switch try readRequest() {
        case .replayStop(let stop):
            return CompileResponse(ok: false, error: try stop.replay())
        case let .lookupPackage(path, catalog):
            return CompileResponse(ok: true, packageLookup: try catalog.lookup(path))
        case .listPackages(let catalog):
            return CompileResponse(ok: true, packageInventory: try catalog.inventory())
        case .compile(let job):
            request = job
            includeMissingInput = job.includeMissingInput == true
        }
        let profile = try BarenEngineProfile.resolve(latexEngine: request.latexEngine, engineProfile: request.engineProfile)
        let emitDVI: Bool
        switch request.operation ?? .compileProject {
        case .compileProject: emitDVI = false
        case .classicDVI: emitDVI = true
        case .inspectExpansion:
            let answers = request.inspectionReplies ?? []
            var cursor = 0
            func readReply() -> String? {
                guard cursor < answers.count else { return nil }
                defer { cursor += 1 }
                return answers[cursor]
            }
            let report = try Baren.withTimeLimit(milliseconds: request.timeoutMilliseconds) {
                try TeXEngine.inspect(entry: request.entry, files: request.files, byteFiles: request.byteFiles ?? [:], origins: request.origins ?? [:], distributionFiles: request.distributionFiles ?? [], fileTimes: request.fileTimes ?? [:], stockTimesMetric: request.stockTimesMetric, stockT1Metrics: request.stockT1Metrics ?? [:], fontProfile: request.fontProfile ?? .bundled,
                                      engineProfile: profile) { _ in
                    while let line = readReply() {
                        if let reply = ExpansionReply(terminalLine: line, readInsertion: readReply) { return reply }
                    }
                    return .stop
                }
            }
            return CompileResponse(ok: true, inspection: report)
        }
        if emitDVI { try profile.validateClassicDVIOutput(fontProfile: request.fontProfile ?? .bundled) }
        return try Baren.withTimeLimit(milliseconds: request.timeoutMilliseconds) {
            let compiled = try Baren.compileProject(entry: request.entry, files: request.files, byteFiles: request.byteFiles ?? [:], origins: request.origins ?? [:], distributionFiles: request.distributionFiles ?? [], fileTimes: request.fileTimes ?? [:], stockTimesMetric: request.stockTimesMetric, stockT1Metrics: request.stockT1Metrics ?? [:], maxPasses: request.maxPasses ?? 5, fontProfile: request.fontProfile ?? .bundled, engineProfile: profile, readerLayout: request.readerLayout, generateBibliography: request.generateBibliography ?? false, generateIndex: request.generateIndex ?? false, indexStyle: request.indexStyle)
            if emitDVI {
                // Keep the response bounded to a single representation.
                return CompileResponse(ok: true, dvi: try compiled.document.classicDVI())
            }
            return CompileResponse(ok: true, document: compiled.document, auxiliary: compiled.auxiliary)
        }
    } catch {
        return CompileResponse(ok: false, error: String(describing: error),
                               missingInput: includeMissingInput ? (error as? EngineDiagnostic)?.missingInput : nil)
    }
}

do {
    for response in try PageResponseJSON().encode(compile()) {
        let written = response.withUnsafeBytes { bytes in
            fwrite(bytes.baseAddress, 1, bytes.count, stdout)
        }
        if written != response.count { exit(1) }
    }
    if fflush(stdout) != 0 { exit(1) }
} catch {
    print(#"{"ok":false,"error":"Cannot encode result"}"#)
}
