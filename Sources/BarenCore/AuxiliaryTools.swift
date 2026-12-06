/// Records the job-local inputs and output of one bibliography or index step.
/// Paths use the same relative names as AuxiliaryOutput.files.
public struct AuxiliaryToolStep: Codable, Equatable, Sendable {
    public enum Tool: String, Codable, Sendable { case bibtex, makeindex }
    public enum Action: String, Codable, Sendable { case generated, reused, retained }
    public let pass: Int
    public let tool: Tool
    public let action: Action
    public let inputs: [String]
    public let output: String
}

/// Reuse is local to this compilation. A document can rewrite an input in any
/// pass, so the scheduler compares the actual bytes before reusing an output.
struct BibliographyPassCache {
    var records: [String] = []
    var sources: [String: String] = [:]
    var output: BarenBibTeX.Output?

    mutating func evaluate(_ aux: String, input: (String) throws -> String?) throws -> (BarenBibTeX.Output, Bool)? {
        // Citation order and include position affect BibTeX. TeX's other
        // records (including newly written bibcite labels) do not.
        let relevant = aux.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let commands = [#"\citation{"#, #"\bibdata{"#, #"\bibstyle{"#, #"\@input{"#]
            return commands.contains(where: { line.hasPrefix($0) }) ? String(line) : nil
        }
        if let output, relevant.count == records.count,
           zip(relevant, records).allSatisfy({ $0.0.utf8.elementsEqual($0.1.utf8) }) {
            var same = true
            for (name, previous) in sources {
                guard let contents = try input(name), contents.utf8.elementsEqual(previous.utf8) else { same = false; break }
            }
            if same { return (output, true) }
        }
        var read: [String: String] = [:]
        let result = try BarenBibTeX.generate(auxiliary: aux) { name in
            let contents = try input(name)
            read[name] = contents
            return contents
        }
        sources = read
        records = relevant
        output = result
        return result.map { ($0, false) }
    }
}

extension EngineJob {
    func runAuxiliaryTools(state: inout AuxiliaryToolState, pass: Int, indexStyle: MakeIndexStyle?,
                           bibtex: Bool, initial: inout [String:String], written: inout [String:String]) throws -> [String] {
        var warnings: [String] = []
        state.published.removeAll(keepingCapacity: true)
        func publish(_ contents: String, tool: AuxiliaryToolStep.Tool, inputs: [String], ext: String, reused: Bool) throws {
            let name = listFilename(ext)
            guard io.files[name] == nil else { throw BarenError("Generated output conflicts with a TeX output: " + name) }
            let old = try virtualInput(name)?.text
            try appendOutput(contents, to: name)
            state.outputs[name] = contents
            state.published.insert(name)
            state.steps.append(.init(pass: pass, tool: tool, action: reused ? .reused : .generated, inputs: inputs, output: name))
            initial[name] = old.map { "1" + $0 } ?? "0"
            written[name] = "1" + contents
        }
        // A child aux can change a reference without changing the text of the
        // generated bibliography. Include any job-written tool input in the
        // convergence state, preserving absent versus present-but-empty files.
        func trackInput(_ name: String) throws {
            guard initial[name] == nil, written[name] == nil,
                  io.files[name] != nil || io.inherited[name] != nil else { return }
            let prior = try io.inherited[name] ?? project.readIfPresent(name)?.text
            initial[name] = prior
            written[name] = io.files[name] ?? prior
        }
        if refs.writeEnabled {
            let idx = listFilename("idx")
            if let indexStyle, let entries = io.files[idx] {
                try trackInput(idx)
                let unchanged = state.indexInput?.utf8.elementsEqual(entries.utf8) == true
                let reuse = unchanged ? state.outputs[listFilename("ind")] : nil
                let index = try reuse ?? BackOfBookIndex.generate(entries, with: indexStyle)
                try publish(index, tool: .makeindex, inputs: [idx], ext: "ind", reused: reuse != nil)
                state.indexInput = entries
            }
            if bibtex, let aux = io.files[io.auxPath],
               let (bibliography, reused) = try state.bibliography.evaluate(aux, input: { try virtualInput($0)?.text }) {
                for name in state.bibliography.sources.keys { try trackInput(name) }
                try publish(bibliography.bibliography, tool: .bibtex, inputs: [io.auxPath] + state.bibliography.sources.keys.sorted(),
                            ext: "bbl", reused: reused)
                warnings = (bibliography.messages + bibliography.warnings).map { "BibTeX: " + $0 }
            }
        }
        for name in state.outputs.keys.sorted() where !state.published.contains(name) {
            guard let contents = state.outputs[name] else { continue }
            if io.files[name] == nil {
                try appendOutput(contents, to: name)
                let tool: AuxiliaryToolStep.Tool = name.hasSuffix(".bbl") ? .bibtex : .makeindex
                state.steps.append(.init(pass: pass, tool: tool, action: .retained, inputs: [name], output: name))
            } else { state.outputs.removeValue(forKey: name) }
        }
        return warnings
    }
}

struct AuxiliaryToolState {
    var outputs: [String:String] = [:]
    var published: Set<String> = []
    var steps: [AuxiliaryToolStep] = []
    var bibliography = BibliographyPassCache()
    var indexInput: String?
}
