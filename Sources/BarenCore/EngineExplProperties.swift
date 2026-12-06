// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// Flat l3prop property lists use normal token-list definitions. Keeping the
// kernel's pair delimiters preserves TeX scoping, copying by let and meaning.
extension EngineJob {
    private struct PropertyEntry {
        var key: [TeXToken]
        var value: [TeXToken]
    }

    private func propertyEntries(_ variable: TeXToken) throws -> [PropertyEntry] {
        let contents = try explVariableValue(variable)
        return try scanArgument(contents) {
            guard try raw()?.symbol == .control("s__prop"), try raw()?.symbol == .control("__prop_chk:w") else {
                throw fail("Expected a flat expl3 property list: " + variable.symbol.notation)
            }
            var entries: [PropertyEntry] = []
            while let next = try raw() {
                guard next.symbol == .control("__prop_pair:wn") else { throw fail("Malformed property list entry") }
                var key: [TeXToken] = []
                while true {
                    let token = try take("property list key delimiter")
                    if token.symbol == .control("s__prop") { break }
                    key.append(token)
                }
                let opening = try take("opening brace of property value")
                try expect(opening, 1, "opening brace of property value")
                entries.append(PropertyEntry(key: key, value: try groupBody()))
            }
            return entries
        }
    }

    private func propertyKey() throws -> [TeXToken] {
        try symbolList(spellTokens(argument()), point)
    }

    private func propertyIndex(_ key: [TeXToken], in entries: [PropertyEntry]) -> Int? {
        entries.firstIndex { $0.key.elementsEqual(key) { $0.symbol == $1.symbol } }
    }

    func putProperty(global: Bool) throws {
        let variable = try nonspace("property list")
        var entries = try propertyEntries(variable)
        let key = try propertyKey(), value = try argument()
        if let index = propertyIndex(key, in: entries) { entries[index].value = value }
        else { entries.append(PropertyEntry(key: key, value: value)) }
        var body = [controlToken("s__prop"), controlToken("__prop_chk:w")]
        for entry in entries {
            body.append(controlToken("__prop_pair:wn"))
            body += entry.key
            body.append(controlToken("s__prop"))
            body += braceKeyArgument(entry.value)
            guard body.count <= 250_000 else { throw fail("Property list exceeds token limit") }
        }
        try assignExplTokenList(variable, value: body, global: global)
    }

    func lookupProperty(chooseBranch: Bool) throws {
        let entries = try propertyEntries(nonspace("property list"))
        let index = try propertyIndex(propertyKey(), in: entries)
        if chooseBranch {
            try push([controlToken(index != nil ? "@firstoftwo" : "@secondoftwo")])
        } else if let index {
            try push([controlToken("unexpanded")] + braceKeyArgument(entries[index].value))
        }
    }

    func getProperty(conditional: Bool) throws {
        let entries = try propertyEntries(nonspace("property list"))
        let index = try propertyIndex(propertyKey(), in: entries)
        let destination = try nonspace("token list destination")
        if let index {
            try assignExplTokenList(destination, value: entries[index].value)
        } else if !conditional {
            try assignExplTokenList(destination, value: [controlToken("q_no_value")])
        }
        if conditional { try push([controlToken(index != nil ? "@firstoftwo" : "@secondoftwo")]) }
    }

    func putPropertyKeyValues() throws {
        let variable = try nonspace("property list")
        var calls: [TeXToken] = []
        for field in splitKeys(try argument(), on: ",") where !field.isEmpty {
            let pair = splitKeys(field, on: "=")
            guard pair.count == 2 else { throw fail("Expected a single equals sign in property key-value pair") }
            calls += [controlToken("prop_put:Nnn"), variable]
            calls += braceKeyArgument(keyValue(pair[0])) + braceKeyArgument(keyValue(pair[1]))
            guard calls.count <= 250_000 else { throw fail("Property key-value input exceeds token limit") }
        }
        try push(calls)
    }

    func mapPropertyInline() throws {
        let entries = try propertyEntries(nonspace("property list"))
        let body = try argument()
        try validateBody(body, parameters: 2)
        var calls: [TeXToken] = []
        for entry in entries {
            calls += try replacingParameters(in: body, arguments: [entry.key, entry.value])
            guard calls.count <= 250_000 else { throw fail("Property map exceeds token limit") }
        }
        try push(calls)
    }
}
