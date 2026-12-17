import Foundation
import BarenCore

let diagnoseUsage = "baren diagnose FILE.tex [--texmf DIRECTORY] [--latex-engine NAME] [--engine-profile standard|pdftex|dvi|ptex|uptex] [--font-profile bundled|computer-modern]"

/// One inspection never publishes the draft generated after an operator reply.
func diagnose(_ args: [String]) throws -> Int32 {
    let usage = "Usage: " + diagnoseUsage
    guard let entry = args.first else { throw BarenError(usage) }
    let input = URL(fileURLWithPath: entry).standardizedFileURL
    var texmf: URL?, engine = EngineOptions(), font = BarenFontProfile.bundled
    var i = 1
    while i < args.count {
        guard i + 1 < args.count else { throw BarenError(usage) }
        let value = args[i + 1]
        switch args[i] {
        case "--engine-profile", "--latex-engine":
            try engine.set(args[i], value: value)
        case "--font-profile":
            guard let profile = BarenFontProfile(rawValue: value) else { throw BarenError(usage) }
            font = profile
        case "--texmf": texmf = URL(fileURLWithPath: value)
        default: throw BarenError(usage)
        }
        i += 2
    }
    let report = try TeXEngine.inspect(entry: input.lastPathComponent, root: input.deletingLastPathComponent(),
                                       texmf: texmf, fontProfile: font, engineProfile: engine.resolve()) { diagnostic in
        FileHandle.standardError.write(Data(("! " + diagnostic.description + "\n").utf8))
        while true {
            FileHandle.standardError.write(Data("Return to continue, I to insert, 1–99 to delete tokens, X to stop: ".utf8))
            guard let line = readLine() else { return .stop }
            let reply = ExpansionReply(terminalLine: line) {
                FileHandle.standardError.write(Data("insert> ".utf8))
                return readLine()
            }
            if let reply { return reply }
        }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var data = try encoder.encode(report)
    data.append(0x0a)
    FileHandle.standardOutput.write(data)
    return report.status == .completed && report.diagnostics.isEmpty ? 0 : 1
}
