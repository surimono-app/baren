#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Answers available when the expansion scanner has a well-defined continuation.
#if hasAttribute(nonexhaustive)
@nonexhaustive
#endif
public enum ExpansionReply: Sendable {
    case resume
    case insert(String)
    case deleteTokens(Int)
    case stop

    /// Empty reply, I<text>, I followed by another input line, 1–99, or X.
    /// An unrecognized answer prompts again. EOF at an insertion prompt stops.
    public init?(terminalLine line: String, readInsertion: () -> String? = { nil }) {
        var command = line[...]
        while command.last == " " { command.removeLast() }
        guard let first = command.first else { self = .resume; return }
        switch first {
        case "i", "I":
            if command.count == 1 {
                self = readInsertion().map(Self.insert) ?? .stop
            } else { self = .insert(String(command.dropFirst())) }
        case "x", "X":
            guard command.count == 1 else { return nil }
            self = .stop
        default:
            guard command.utf8.count <= 2, command.utf8.allSatisfy({ (48...57).contains($0) }),
                  let count = Int(command), (1...99).contains(count) else { return nil }
            self = .deleteTokens(count)
        }
    }

}

public struct ExpansionInspection: Encodable, Sendable {
#if hasAttribute(nonexhaustive)
    @nonexhaustive
#endif
    public enum Status: String, Encodable, Sendable { case completed, stopped, failed }
    public let status: Status
    public let inputs: [String]
    public let messages: [String]
    public let diagnostics: [EngineDiagnostic]
}

final class ExpansionInteraction {
    let reply: (EngineDiagnostic) -> ExpansionReply
    var diagnostics: [EngineDiagnostic] = []
    init(_ reply: @escaping (EngineDiagnostic) -> ExpansionReply) { self.reply = reply }
}

struct StoppedExpansion: Error {}
struct InterruptedMacroArgument: Error {
    let diagnostic: EngineDiagnostic
    let paragraph: TeXToken
}

extension TeXEngine {
    /// Inspect one expansion pass. A completed inspection may contain errors
    /// that the caller explicitly continued through. No document is published.
    public static func inspect(entry: String, files: [String: String],
                               fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard,
                               onError: @escaping (EngineDiagnostic) -> ExpansionReply) throws -> ExpansionInspection {
        try inspect(entry: entry, project: ProjectInputs(files: files), fontProfile: fontProfile,
                    engineProfile: engineProfile, onError: onError)
    }

    public static func inspect(entry: String, files: [String: String], byteFiles: [String: Data], origins: [String: String] = [:],
                               distributionFiles: [String] = [], fileTimes: [String: BarenFileTime] = [:], stockTimesMetric: Data? = nil, stockT1Metrics: [String: Data] = [:],
                               fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard,
                               onError: @escaping (EngineDiagnostic) -> ExpansionReply) throws -> ExpansionInspection {
        try inspect(entry: entry, project: ProjectInputs(files: files, byteFiles: byteFiles, origins: origins, distributionFiles: distributionFiles,
                                                          fileTimes: fileTimes, stockTimesMetric: stockTimesMetric, stockT1Metrics: stockT1Metrics),
                    fontProfile: fontProfile, engineProfile: engineProfile, onError: onError)
    }

    #if !os(WASI)
    public static func inspect(entry: String, root: URL, texmf: URL? = nil,
                               fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard,
                               onError: @escaping (EngineDiagnostic) -> ExpansionReply) throws -> ExpansionInspection {
        try inspect(entry: entry, project: ProjectInputs.sources(root: root, texmf: texmf, engineProfile: engineProfile),
                    fontProfile: fontProfile, engineProfile: engineProfile, onError: onError)
    }
    #endif

    private static func inspect(entry: String, project: ProjectInputs, fontProfile: BarenFontProfile,
                                engineProfile: BarenEngineProfile, onError: @escaping (EngineDiagnostic) -> ExpansionReply) throws -> ExpansionInspection {
        let job = EngineJob(project: project, fontProfile: fontProfile, engineProfile: engineProfile)
        let interaction = ExpansionInteraction(onError)
        job.interaction = interaction
        let status: ExpansionInspection.Status
        do {
            _ = try job.run(entry)
            status = .completed
        } catch is StoppedExpansion {
            status = .stopped
        } catch let error as EngineDiagnostic {
            interaction.diagnostics.append(error)
            status = .failed
        } catch let error as InterruptedMacroArgument {
            interaction.diagnostics.append(error.diagnostic)
            status = .failed
        } catch let error as BarenError {
            // Layout can be consulted while macros measure boxes. Such a
            // structural failure has no safe token-stream continuation, but
            // inspection must still preserve its inputs and source context.
            interaction.diagnostics.append(job.fail(error))
            status = .failed
        }
        return ExpansionInspection(status: status, inputs: job.inputs, messages: job.messages, diagnostics: interaction.diagnostics)
    }
}

extension EngineJob {
    func recover(_ diagnostic: EngineDiagnostic) throws {
        guard let interaction else { throw diagnostic }
        // Operator responses can create more errors. Share the existing log
        // budget with write16 and charge every recorded input-stack position.
        let bytes = diagnostic.inputStack.reduce(diagnostic.reason.utf8.count + diagnostic.point.file.utf8.count + 48) {
            $0 + $1.file.utf8.count + 48
        }
        guard bytes <= ProjectInputs.jobLimit - io.transcriptBytes else { throw fail("Stream transcript limit exceeded") }
        io.transcriptBytes += bytes
        interaction.diagnostics.append(diagnostic)
        while true {
            switch interaction.reply(diagnostic) {
            case .stop: throw StoppedExpansion()
            case .resume: return
            case .deleteTokens(let count):
                guard (1...99).contains(count) else { throw fail("Recovery deletion must be between 1 and 99 tokens") }
                for _ in 0..<count { _ = try singleInputToken(take("recovery deletion")) }
            case .insert(let line):
                guard !line.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) else {
                    throw fail("Recovery input must be one line")
                }
                guard canPushInputFrame() else { throw fail("Input stack limit exceeded") }
                try chargeInput(line.utf8.count, for: .recovery)
                let reader = TeXReader(file: "<inserted input>", text: line, firstLine: inputLineNumber, terminalLine: true)
                frames.append(TeXFrame(reader, restoreAt: nil))
                return
            }
        }
    }
}
