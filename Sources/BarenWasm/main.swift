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

struct CompileRequest: Decodable {
    let entry: String
    let files: [String: String]
    var byteFiles: [String: Data]?
    var fileTimes: [String: BarenFileTime]?
    var origins: [String: String]?
    var distributionFiles: [String]?
    var stockTimesMetric: Data?
    var stockT1Metrics: [String: Data]?
    var operation: String?
    var inspectionReplies: [String]?
    var maxPasses: Int?
    var timeoutMilliseconds: Int?
    var fontProfile: BarenFontProfile?
    var engineProfile: BarenEngineProfile?
    var latexEngine: LaTeXEngine?
    var readerLayout: ReaderPageLayout?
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
    var inspection: ExpansionInspection? = nil
}

enum Request: Decodable {
    case compile(CompileRequest)
    case replayStop(StoppedProject)

    private enum Key: String, CodingKey { case replayStop }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        if container.contains(.replayStop) {
            self = .replayStop(try container.decode(StoppedProject.self, forKey: .replayStop))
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
    do {
        let request: CompileRequest
        switch try readRequest() {
        case .replayStop(let stop):
            return CompileResponse(ok: false, error: try stop.replay())
        case .compile(let job):
            request = job
        }
        let profile = try BarenEngineProfile.resolve(latexEngine: request.latexEngine, engineProfile: request.engineProfile)
        if request.operation == "inspectExpansion" {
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
        let emitDVI = request.operation == "classicDVI"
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
        return CompileResponse(ok: false, error: String(describing: error))
    }
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
do {
    let response = try encoder.encode(compile())
    let written = response.withUnsafeBytes { bytes in
        fwrite(bytes.baseAddress, 1, bytes.count, stdout)
    }
    if written != response.count || fflush(stdout) != 0 { exit(1) }
} catch {
    print(#"{"ok":false,"error":"Cannot encode result"}"#)
}
