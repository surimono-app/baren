// The dvips prologue option of xcolor writes a document-local dictionary.
// Lower only its literal record format to ordinary color specials. The driver
// reads the completed dictionary, even for material boxed before shipout.
struct DVIColorPrologue {
    private var definitions: [String: String] = [:]
    private var used: Set<String> = []
    private var hasHeaders = false

    mutating func registerHeaders() throws {
        guard !hasHeaders else { throw BarenError("Repeated xcolor prologue") }
        hasHeaders = true
    }

    mutating func parseSpecial(_ payload: String, contents: String?) throws -> DVIColorSpecial? {
        guard payload.hasPrefix("color "), payload.utf8.count <= 128 else { return nil }
        let parts = payload.split(separator: " ")
        guard let name = parts.last, name.hasPrefix("XC@"),
              parts.count == 2 || (parts.count == 3 && parts[1] == "push") else { return nil }
        return try resolve(String(name), push: parts.count == 3, contents: contents)
    }

    mutating func resolve(_ name: String, push: Bool, contents: String?) throws -> DVIColorSpecial {
        if definitions[name] == nil {
            let current = try Self.parse(contents, complete: false)
            try validateUses(current)
            definitions = current
        }
        guard let spec = definitions[name],
              let ink = DVIColorSpecial.parse((push ? "color push " : "color ") + spec) else {
            throw BarenError("Undefined xcolor prologue color")
        }
        used.insert(name)
        return ink
    }

    func finish(_ contents: String?, closed: Bool) throws {
        guard hasHeaders || !used.isEmpty else { return }
        guard hasHeaders, closed else { throw BarenError("Incomplete xcolor prologue") }
        try validateUses(Self.parse(contents, complete: true))
    }

    private func validateUses(_ current: [String: String]) throws {
        guard used.allSatisfy({ definitions[$0] == current[$0] }) else {
            throw BarenError("Changed xcolor prologue color")
        }
    }

    private static func parse(_ contents: String?, complete: Bool) throws -> [String: String] {
        let invalid = BarenError("Unsupported xcolor prologue dictionary")
        guard let contents, contents.utf8.count <= 65_536, contents.hasSuffix("\n") else { throw invalid }
        var lines = contents.dropLast().split(separator: "\n", omittingEmptySubsequences: false)[...]
        guard lines.popFirst() == "%!", lines.popFirst() == "TeXDict begin" else { throw invalid }
        if lines.last == "end" { lines.removeLast() } else if complete { throw invalid }
        guard lines.count <= 512 else { throw invalid }
        var table: [String: String] = [:]
        for line in lines {
            guard line.hasPrefix("/XC@"), let open = line.firstIndex(of: "{"),
                  let close = line.firstIndex(of: "}"), open < close else { throw invalid }
            let name = line[..<open].dropFirst()
            guard (4...96).contains(name.utf8.count), name.dropFirst(3).utf8.allSatisfy({
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
            }) else { throw invalid }
            let tag = line[line.index(after: close)...]
            guard ["XCgray", "XCrgb", "XCcmyk", "XChsb"].contains(tag) else { throw invalid }
            let values = line[line.index(after: open)..<close]
            guard values.utf8.count <= 128, values.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 || $0 == 32 })
            else { throw invalid }
            let spec = String(tag.dropFirst(2)) + " " + values
            guard DVIColorSpecial.parse("color " + spec) != nil,
                  table.updateValue(spec, forKey: String(name)) == nil else { throw invalid }
        }
        return table
    }
}

extension EngineJob {
    var colorProloguePath: String { String(io.auxPath.dropLast(4)) + ".xcp" }

    func prologueColor(_ payload: String, at source: SourcePoint) throws -> DVIColorSpecial? {
        guard engineProfile == .dvi, payload.hasPrefix("color ") else { return nil }
        do {
            return try dviOutput.colorPrologue.parseSpecial(payload, contents: io.files[colorProloguePath])
        } catch { throw fail(String(describing: error), at: source) }
    }
}
