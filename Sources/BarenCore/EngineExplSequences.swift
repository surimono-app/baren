// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// The supported flat l3seq representation is a protected marker followed by
// item macros with balanced arguments. Compare items as TeX token lists.
extension EngineJob {
    private func sequenceItems(_ variable: TeXToken) throws -> [[TeXToken]] {
        try scanArgument(explVariableValue(variable)) {
            guard try raw()?.symbol == .control("s__seq") else {
                throw fail("Expected an expl3 sequence: " + variable.symbol.notation)
            }
            var values: [[TeXToken]] = []
            while let next = try raw() {
                guard next.symbol == .control("__seq_item:n") else { throw fail("Malformed sequence entry") }
                let opening = try take("opening brace of sequence item")
                try expect(opening, 1, "opening brace of sequence item")
                values.append(try groupBody())
            }
            return values
        }
    }

    func putSequenceLeft(global: Bool) throws {
        let variable = try nonspace("sequence variable")
        var items = try sequenceItems(variable)
        let value = try argument()
        items.insert(value, at: 0)
        // Keep the primitive assignment visible to afterassignment. The
        // sequence representation is captured before that callback executes.
        let assignment = controlToken(global ? "tex_xdef:D" : "tex_edef:D")
        try push([assignment, variable] + braceKeyArgument(
            [controlToken("exp_not:n")] + braceKeyArgument(sequenceTokens(items))))
    }

    func accessSequenceElement(conditional: Bool) throws {
        let operation = try spellTokens(argument())
        guard ["get-left", "get-right", "pop-left", "pop-right", "gpop-left", "gpop-right"].contains(operation) else {
            throw fail("Unknown sequence operation: " + operation)
        }
        let source = try nonspace("sequence variable"), destination = try nonspace("token list destination")
        var items = try sequenceItems(source)
        // Validate both destinations before modifying either variable.
        _ = try definitionTarget(destination)
        let value = operation.hasSuffix("left") ? items.first : items.last
        if operation.hasSuffix("left") {
            var calls: [TeXToken] = []
            if let value {
                if operation.contains("pop") {
                    items.removeFirst()
                    calls += [controlToken(operation.hasPrefix("g") ? "tl_gset:Nn" : "tl_set:Nn"), source]
                        + braceKeyArgument(sequenceTokens(items))
                }
                // l3seq assigns the shortened source before the result. A
                // callback may observe or change state between those steps.
                if operation == "get-left" {
                    calls += [controlToken("__kernel_tl_set:Nx"), destination]
                        + braceKeyArgument([controlToken("exp_not:n")] + braceKeyArgument(value))
                } else {
                    calls += [controlToken("tl_set:Nn"), destination] + braceKeyArgument(value)
                }
            } else if !conditional {
                if operation == "get-left" {
                    calls += [controlToken("__kernel_tl_set:Nx"), destination]
                        + braceKeyArgument([controlToken("exp_not:n")]
                            + braceKeyArgument([controlToken("q_no_value")]))
                } else {
                    calls += [controlToken("tl_set:Nn"), destination]
                        + braceKeyArgument([controlToken("q_no_value")])
                }
            }
            if conditional { calls.append(controlToken(value != nil ? "@firstoftwo" : "@secondoftwo")) }
            try push(calls)
            return
        }
        if let value {
            if operation.contains("pop") {
                if operation.hasSuffix("left") { items.removeFirst() }
                else { items.removeLast() }
                try storeSequence(source, items: items, global: operation.hasPrefix("g"))
            }
            // A global pop changes the sequence globally, but its result is a
            // local token-list assignment. The normal assignment policy still
            // applies when TeX's globaldefs parameter overrides that scope.
            try assignExplTokenList(destination, value: value)
        } else if !conditional {
            try assignExplTokenList(destination, value: [controlToken("q_no_value")])
        }
        // A failed conditional leaves its destination untouched, unlike the
        // nonconditional form which writes q_no_value. An empty item succeeds.
        if conditional { try push([controlToken(value != nil ? "@firstoftwo" : "@secondoftwo")]) }
    }

    private func sequenceTokens(_ items: [[TeXToken]]) -> [TeXToken] {
        var result = [controlToken("s__seq")]
        for value in items {
            result.append(controlToken("__seq_item:n"))
            result += braceKeyArgument(value)
        }
        return result
    }

    private func storeSequence(_ variable: TeXToken, items: [[TeXToken]], global: Bool = false) throws {
        try assignExplTokenList(variable, value: sequenceTokens(items), global: global)
    }

    func uniqueSequenceItems() throws {
        let variable = try nonspace("sequence variable")
        var seen = Set<[TeXSymbol]>()
        let items = try sequenceItems(variable).filter { seen.insert($0.map(\.symbol)).inserted }
        try storeSequence(variable, items: items)
    }

    func mapSequenceInline() throws {
        let items = try sequenceItems(nonspace("sequence variable"))
        let body = try argument()
        try validateBody(body, parameters: 1)
        var calls: [TeXToken] = []
        for item in items {
            calls += try replacingParameters(in: body, arguments: [item])
            guard calls.count <= 250_000 else { throw fail("Sequence map exceeds token limit") }
        }
        try push(calls)
    }

    func assignExplTokenList(_ token: TeXToken, value: [TeXToken], global: Bool = false) throws {
        var body: [TeXToken] = []
        for element in value {
            if element.symbol.category == 6 { body.append(element) }
            body.append(element)
            guard body.count <= 250_000 else { throw fail("Token list exceeds token limit") }
        }
        let macro = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
        assign(try definitionTarget(token), .macro(macro), global: global)
    }
}
