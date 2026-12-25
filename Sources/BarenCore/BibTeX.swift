// A virtual-file BibTeX job. The style file supplies the program. No installed
// BibTeX executable, filesystem writes or external commands are required.
public enum BarenBibTeX {
    public struct Output: Sendable {
        public let bibliography: String
        public let warnings: [String]
        public let messages: [String]
    }

    public static func generate(auxiliary: String, files: [String: String]) throws -> Output {
        let project = try ProjectInputs(files: files)
        guard let output = try generate(auxiliary: auxiliary, input: { try project.readIfPresent($0)?.text }) else {
            throw BarenError("BibTeX requires both a bibliography database and a style")
        }
        return output
    }

    // isNewline also accepts U+0085, which upTeX leaves in a key such as Å when
    // it reads that letter as two bytes.
    static func auxiliaryLines(_ source: String) -> [Substring] {
        source.split { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }
    }

    // pLaTeX and upLaTeX documents use the rules of upBibTeX, which knows
    // letters and punctuation outside ASCII. The others use BibTeX itself.
    static func generate(auxiliary: String, japanese: Bool = false, input: (String) throws -> String?) throws -> Output? {
        var citations: [String] = [], data: [String] = [], style: String?
        var visited: Set<String> = [], total = 0
        // Retain the project-only instruction both for the initial lookup
        // and for validation of cached inputs on subsequent passes.
        func read(_ name: String, path: String) throws -> String? {
            try input(name.hasPrefix("./") ? "./" + path : path)
        }
        // Keep the failed lookup itself. The message has a normalized path,
        // which cannot tell a project-only request from an ordinary one.
        func required(_ name: String, path: String, as role: String) throws -> String {
            if let contents = try read(name, path: path) { return contents }
            var error = BarenError("Cannot read bibliography \(role): " + path)
            error.missingInput = MissingTeXInput(path: path, projectOnly: name.hasPrefix("./"))
            throw error
        }
        func readAux(_ source: String, depth: Int) throws {
            total += source.utf8.count
            guard total <= ProjectInputs.jobLimit, depth <= 16 else { throw BarenError("BibTeX auxiliary input exceeds the job limit") }
            for line in auxiliaryLines(source) {
                guard let brace = line.firstIndex(of: "{") else { continue }
                let command = line[..<brace]
                guard [#"\citation"#,#"\bibdata"#,#"\bibstyle"#,#"\@input"#].contains(command) else { continue }
                guard line.last == "}" else { throw BarenError("Malformed BibTeX auxiliary record: " + String(command)) }
                let body = line[line.index(after: brace)..<line.index(before: line.endIndex)]
                let limit = command == #"\citation"# ? 32_768 - citations.count : 256
                let names = body.split(separator: ",", maxSplits: max(0,limit), omittingEmptySubsequences: false).map(String.init)
                guard names.count <= limit, names.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 1024 }) else {
                    throw BarenError("Invalid or excessive BibTeX auxiliary names")
                }
                switch command {
                case #"\citation"#: citations += names
                case #"\bibdata"#:
                    guard data.isEmpty else { throw BarenError("Repeated BibTeX database declaration") }
                    data = names
                case #"\bibstyle"#:
                    guard style == nil, names.count == 1 else { throw BarenError("Repeated or invalid BibTeX style declaration") }
                    style = names[0]
                default:
                    let path = try ProjectInputs.relativePath(String(body))
                    guard visited.insert(path).inserted, let nested = try read(String(body), path: path) else { throw BarenError("Repeated or missing BibTeX auxiliary input: " + path) }
                    try readAux(nested, depth: depth + 1)
                }
            }
        }
        try readAux(auxiliary, depth: 0)
        if data.isEmpty { return nil }
        guard let style, !style.isEmpty else { throw BarenError("Missing BibTeX style") }
        let file = try ProjectInputs.relativePath(style + ".bst")
        let source = try required(style, path: file, as: "style")
        var parser = try BibStyleParser(source: source, filename: file)
        guard citations.count <= 32_768, data.count <= 256 else { throw BarenError("BibTeX citation or file count limit exceeded") }
        let commands = try parser.parse()
        let machine = BibMachine(style: file, japanese: japanese)
        for command in commands {
            machine.line = command.line
            switch command.name {
            case "read":
                guard !machine.hasRead else { throw machine.error("Repeated READ") }
                var database = BibDatabase(macros: machine.macros)
                for name in data {
                    let path = try ProjectInputs.relativePath(name + ".bib")
                    let contents = try required(name, path: path, as: "database")
                    total += contents.utf8.count
                    guard total <= ProjectInputs.jobLimit else { throw BarenError("BibTeX inputs exceed the job limit") }
                    try database.read(contents, filename: path)
                }
                try machine.select(database, citations: citations)
            default: try machine.run(command)
            }
        }
        guard machine.hasRead else { throw machine.error("Missing READ") }
        return Output(bibliography: machine.output, warnings: machine.warnings, messages: machine.messages)
    }
}

private final class BibMachine {
    enum Value { case integer(Int), text(String), missing, reference(String), function([BibInstruction]) }
    let style: String, japanese: Bool
    var line = 1, hasRead = false
    var macros: [String: String] = [:]
    var warnings: [String] = [], messages: [String] = []
    var output: String { buffer.text }
    private var buffer: BibOutputBuffer, preamble = ""
    private var fields: Set<String> = ["crossref"], entryInts: Set<String> = [], entryStrings: Set<String> = ["sort.key$"]
    private var global: [String: Value] = [:], functions: [String: [BibInstruction]] = [:]
    private var records: [BibRecord] = [], values: [[String: Value]] = [], order: [Int] = [], current: Int?
    private var stack: [Value] = [], steps = 0, depth = 0, bytesProcessed = 0, warningBytes = 0
    init(style: String, japanese: Bool) {
        self.style = style
        self.japanese = japanese
        buffer = BibOutputBuffer(japanese: japanese)
    }
    func error(_ reason: String) -> BarenError { BarenError("\(style):\(line): \(reason)") }

    func select(_ database: BibDatabase, citations: [String]) throws {
        hasRead = true
        preamble = database.preamble
        for diagnostic in database.warnings { try warn(diagnostic) }
        let byKey = Dictionary(uniqueKeysWithValues: database.records.enumerated().map { (BibCharacters.key($0.element.key), $0.offset) })
        var spelling: [[UInt8]: String] = [:], ordered: [String] = []
        for key in citations {
            let lc = BibCharacters.key(key)
            if let previous = spelling[lc] {
                guard previous.utf8.elementsEqual(key.utf8), key != "*" else { throw error("Repeated wildcard or inconsistent citation key case: " + key) }
            } else { spelling[lc] = key; ordered.append(key) }
        }
        var seen: Set<Int> = []
        func add(_ idx: Int) {
            if seen.insert(idx).inserted {
                let record = database.records[idx]
                records.append(BibRecord(key: spelling[BibCharacters.key(record.key)] ?? record.key, type: record.type, fields: record.fields))
            }
        }
        for key in ordered {
            if key == "*" { for idx in database.records.indices { add(idx) } }
            else if let idx = byKey[BibCharacters.key(key)] { add(idx) }
            else { try warn("I didn't find a database entry for \"" + key + "\"") }
        }
        // An unlisted parent cited by at least two selected children becomes a
        // bibliography entry. With a single child BibTeX inherits its fields.
        var refCounts: [Int:Int] = [:], parents: [Int] = []
        for record in records {
            guard let name = record.fields["crossref"] else { continue }
            guard let idx = byKey[BibCharacters.key(name)] else { throw error("Missing crossref parent: " + name) }
            if !seen.contains(idx), let child = byKey[BibCharacters.key(record.key)], idx <= child {
                throw error("A crossref parent must follow its child in the database: " + name)
            }
            if refCounts[idx] == nil { parents.append(idx) }
            refCounts[idx, default: 0] += 1
        }
        for idx in parents where refCounts[idx, default: 0] >= 2 { add(idx) }
        var inheritedFields = 0
        for i in records.indices {
            guard let name = records[i].fields["crossref"], let idx = byKey[BibCharacters.key(name)] else { continue }
            let parent = database.records[idx]
            guard parent.fields["crossref"] == nil else { throw error("Nested bibliography crossrefs are not supported") }
            inheritedFields += parent.fields.count
            guard inheritedFields <= 131_072 else { throw error("Bibliography crossref inheritance limit exceeded") }
            records[i].fields.merge(parent.fields) { child, _ in child }
            records[i].fields["crossref"] = seen.contains(idx) ? (spelling[BibCharacters.key(parent.key)] ?? parent.key) : nil
        }
        values = Array(repeating: [:], count: records.count)
        order = Array(records.indices)
    }

    private func names(_ tokens: [BibInstruction]) throws -> [String] {
        try tokens.map { guard case let .name(name) = $0 else { throw error("Expected a BST identifier") }; return name }
    }
    private func single(_ tokens: [BibInstruction]) throws -> String {
        let names = try names(tokens)
        guard names.count == 1 else { throw error("Expected one BST identifier") }
        return names[0]
    }

    func run(_ command: BibStyleCommand) throws {
        let args = command.arguments
        switch command.name {
        case "entry":
            fields.formUnion(try names(args[0])); entryInts.formUnion(try names(args[1])); entryStrings.formUnion(try names(args[2]))
        case "strings", "integers":
            for name in try names(args[0]) { global[name] = command.name == "strings" ? .text("") : .integer(0) }
        case "function": functions[try single(args[0])] = args[1]
        case "macro":
            guard args[1].count == 1, case let .text(text) = args[1][0] else { throw error("Invalid BST macro") }
            macros[try single(args[0])] = text
        case "sort":
            guard hasRead else { throw error("SORT before READ") }
            func key(_ i: Int) -> String { if case let .text(s)? = values[i]["sort.key$"] { return s }; return "" }
            order.sort { key($0).utf8.lexicographicallyPrecedes(key($1).utf8) }
        case "execute": try top(try single(args[0]), record: nil)
        case "iterate", "reverse":
            guard hasRead else { throw error("Iteration before READ") }
            let name = try single(args[0])
            for i in command.name == "reverse" ? Array(order.reversed()) : order { try top(name, record: i) }
        default: throw error("Unhandled BST command: " + command.name)
        }
    }

    private func top(_ name: String, record: Int?) throws {
        current = record
        try call(.reference(name))
        guard stack.isEmpty else { throw error("BST stack is not empty after " + name) }
    }

    private func tick(_ bytes: Int = 0) throws {
        steps += 1
        bytesProcessed += bytes
        guard steps <= 4_000_000, bytesProcessed <= 64 * 1_048_576, depth < 96, stack.count <= 2048 else { throw error("BST execution limit exceeded") }
        if steps.isMultiple(of: 1024) { try JobDeadline.check() }
    }

    private func pop() throws -> Value {
        guard let value = stack.popLast() else { throw error("BST stack underflow") }
        return value
    }
    private func int() throws -> Int {
        guard case let .integer(value) = try pop() else { throw error("Expected a BST integer") }
        return value
    }
    private func string() throws -> String {
        guard case let .text(value) = try pop() else { throw error("Expected a BST string") }
        try tick(value.utf8.count)
        return value
    }
    private func warn(_ message: String) throws {
        warningBytes += message.utf8.count
        guard warningBytes < ProjectInputs.fileLimit, warnings.count < 8192 else { throw error("BST warning limit exceeded") }
        warnings.append(message)
    }

    private func logTop() throws {
        let text: String
        switch try pop() {
        case let .text(s): text = s
        case let .integer(n): text = String(n)
        case let .reference(name): text = name
        case .missing: text = "missing field"
        case .function: text = "anonymous function"
        }
        warningBytes += text.utf8.count
        guard warningBytes < ProjectInputs.fileLimit, messages.count < 8192 else { throw error("BST transcript limit exceeded") }
        messages.append(text)
    }

    private func call(_ value: Value) throws {
        depth += 1
        defer { depth -= 1 }
        try tick()
        switch value {
        case let .reference(name): try execute(name)
        case let .function(body): try block(body)
        default: throw error("Expected executable BST function")
        }
    }

    private func block(_ body: [BibInstruction]) throws {
        for instruction in body {
            try tick()
            switch instruction {
            case let .integer(n): stack.append(.integer(n))
            case let .text(s): stack.append(.text(s))
            case let .name(name): try call(.reference(name))
            case let .quoted(name): stack.append(.reference(name))
            case let .function(body): stack.append(.function(body))
            }
        }
    }

    private func execute(_ name: String) throws {
        if let body = functions[name] { try block(body); return }
        if let value = global[name] { stack.append(value); return }
        if let value = macros[name] { stack.append(.text(value)); return }
        if fields.contains(name) || entryInts.contains(name) || entryStrings.contains(name) {
            guard let i = current else { throw error("Entry access outside ITERATE: " + name) }
            if fields.contains(name) { stack.append(records[i].fields[name].map(Value.text) ?? .missing) }
            else { stack.append(values[i][name] ?? (entryInts.contains(name) ? .integer(0) : .text(""))) }
            return
        }
        switch name {
        case "skip$": break
        case "top$": try logTop()
        case "stack$": while !stack.isEmpty { try logTop() }
        case "pop$": _ = try pop()
        case "duplicate$": let a = try pop(); stack += [a,a]
        case "swap$": let b = try pop(), a = try pop(); stack += [b,a]
        case ":=":
            guard case let .reference(key) = try pop() else { throw error("Expected a quoted BST variable") }
            let value = try pop()
            if case .integer = value {
                if case .integer? = global[key] { global[key] = value; return }
                if let i = current, entryInts.contains(key) { values[i][key] = value; return }
            } else if case let .text(text) = value {
                func limited(_ bound: Int) throws -> Value {
                    guard text.utf8.count > bound else { return value }
                    try warn("String assignment to " + key + " truncated to " + String(bound) + " characters")
                    return .text(BibCharacters.prefix(text, bytes: bound))
                }
                if case .text? = global[key] { global[key] = try limited(200_000); return }
                if let i = current, entryStrings.contains(key) { values[i][key] = try limited(500); return }
            }
            throw error("Invalid BST assignment to " + key)
        case "+" , "-", ">", "<":
            let b = try int(), a = try int()
            switch name {
            case "+": stack.append(.integer(Int(Int32(truncatingIfNeeded: Int64(a) + Int64(b)))))
            case "-": stack.append(.integer(Int(Int32(truncatingIfNeeded: Int64(a) - Int64(b)))))
            case ">": stack.append(.integer(a > b ? 1 : 0))
            default: stack.append(.integer(a < b ? 1 : 0))
            }
        case "=":
            let b = try pop(), a = try pop()
            switch (a,b) {
            case let (.integer(a),.integer(b)): stack.append(.integer(a == b ? 1 : 0))
            case let (.text(a),.text(b)): try tick(a.utf8.count + b.utf8.count); stack.append(.integer(a.utf8.elementsEqual(b.utf8) ? 1 : 0))
            default: throw error("Incompatible BST comparison")
            }
        case "*":
            let b = try string(), a = try string()
            guard a.utf8.count + b.utf8.count <= ProjectInputs.fileLimit else { throw error("BST string limit exceeded") }
            stack.append(.text(a + b))
        case "if$":
            let no = try pop(), yes = try pop()
            try call(try int() > 0 ? yes : no)
        case "while$":
            let body = try pop(), condition = try pop()
            while true {
                try call(condition)
                if try int() <= 0 { break }
                try call(body)
            }
        case "empty$":
            switch try pop() {
            case .missing: stack.append(.integer(1))
            case let .text(s): stack.append(.integer(s.utf8.allSatisfy { $0 <= 32 } ? 1 : 0))
            default: throw error("Expected a field or string")
            }
        case "missing$":
            if case .missing = try pop() { stack.append(.integer(1)) } else { stack.append(.integer(0)) }
        case "cite$", "type$", "call.type$":
            guard let i = current else { throw error("Entry access outside ITERATE: " + name) }
            let record = records[i]
            if name == "cite$" { stack.append(.text(record.key)) }
            else if name == "type$" { stack.append(.text(record.type)) }
            else { try call(.reference(functions[record.type] == nil ? "default.type" : record.type)) }
        case "entry.max$": stack.append(.integer(500))
        case "global.max$": stack.append(.integer(200_000))
        case "preamble$": stack.append(.text(preamble))
        case "quote$": stack.append(.text("\""))
        case "warning$": try warn(try string())
        case "write$": try buffer.write(try string())
        case "newline$": try buffer.newline()
        case "int.to.str$": stack.append(.text(String(try int())))
        case "int.to.chr$":
            let n = try int()
            guard japanese || (0...127).contains(n) else { throw error("Non-ASCII BST character code") }
            guard let c = UInt32(exactly: n).flatMap(UnicodeScalar.init) else { throw error("Invalid BST character code") }
            stack.append(.text(String(c)))
        case "chr.to.int$":
            let s = try string()
            guard s.unicodeScalars.count == 1, let c = s.unicodeScalars.first else { throw error("Expected a single character") }
            // Styles take a text apart with substring$ to look for digits.
            // BibTeX gets the first byte of a longer character there.
            stack.append(.integer(japanese ? Int(c.value) : Int(s.utf8.first!)))
        default: try textFunction(name)
        }
    }

    private func textFunction(_ name: String) throws {
        switch name {
        case "format.name$":
            let format = try string(), number = try int(), names = try string()
            stack.append(.text(try BibText.formatName(names, number: number, format: format, japanese: japanese)))
        case "num.names$": stack.append(.integer(BibText.names(try string(), japanese: japanese).count))
        case "add.period$":
            let s = try string()
            let last = s.unicodeScalars.last(where: { $0 != "}" })
            let ends = last.map { ".!?".unicodeScalars.contains($0) || japanese && BibText.japaneseStops.contains($0) } ?? true
            stack.append(.text(ends ? s : s + "."))
        case "change.case$":
            let mode = try string(), s = try string()
            stack.append(.text(try BibText.changeCase(s, mode: mode, japanese: japanese)))
        case "substring$":
            let n = try int(), start = try int()
            stack.append(.text(BibCharacters.substring(try string(), start: start, count: n, japanese: japanese)))
        case "text.prefix$":
            let n = try int()
            stack.append(.text(BibCharacters.process(try string(), .prefix(max(0,n))).text))
        case "text.length$": stack.append(.integer(BibCharacters.process(try string(), .length).value))
        case "purify$": stack.append(.text(BibCharacters.process(try string(), .purify).text))
        case "width$": stack.append(.integer(BibCharacters.process(try string(), .width, japanese: japanese).value))
        default: throw error("Unsupported BST function: " + name)
        }
    }


}

#if !os(WASI)
import Foundation

extension BarenBibTeX {
    public static func generate(entry: String, root: URL, texmf: URL? = nil) throws -> Output {
        let inputs = try ProjectInputs.sources(root: root, texmf: texmf)
        let text = try inputs.read(entry).text
        guard let output = try generate(auxiliary: text, input: { try inputs.readIfPresent($0)?.text }) else {
            throw BarenError("BibTeX requires both a bibliography database and a style")
        }
        return output
    }
}
#endif
