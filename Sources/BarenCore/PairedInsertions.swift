// Reserve separate insertion classes in encounter order. At @makecol a
// wrapper may append whole lists to footins in a different order. Keep
// only that ordering and the fixed inter-list skips for paint replay.
struct FootnoteJoin: Sendable {
    let register: Int
    let gap: Int64
}

extension FootnoteSeparator {
    func joined(_ notes: [ColumnFootnote]) throws -> [ColumnFootnote] {
        guard !joins.isEmpty else {
            if notes.contains(where: { $0.supplementary }) {
                throw BarenError("A supplementary insertion was not consumed by the column builder")
            }
            return notes
        }
        guard let primary = insertionRegister, skip != nil else {
            throw BarenError("Missing primary insertion register for joined notes")
        }
        var classes: [Int: [ColumnFootnote]] = [:]
        for note in notes {
            guard let key = note.material?.register, note.supplementary == (key != primary),
                  case .whole = note.reservation else {
                throw EngineDiagnostic(point: note.source, reason: "Cannot join a held, occupied or split insertion")
            }
            classes[key, default: []].append(note)
        }
        var result = classes.removeValue(forKey: primary) ?? []
        for join in joins {
            guard var group = classes.removeValue(forKey: join.register) else {
                throw BarenError("The selected insertion list has changed")
            }
            group[0].leadingGap = join.gap
            result.append(contentsOf: group)
        }
        guard classes.isEmpty else { throw BarenError("Unconsumed supplementary insertion") }
        return result
    }
}

struct PairedInsertionStep {
    let register: Int
    let actions: [TeXToken]
    let skip: [TeXToken]
}

extension EngineJob {
    // Only accept a sequence of void tests that append an entire register
    // to footins, followed by the original builder. Inspect the live tokens
    // without running any action while admitting a note or opening a group.
    func pairedInsertionSteps() throws -> [PairedInsertionStep]? {
        guard inTwoColumns, !usesBuiltinDocumentClass, !engineProfile.isJapanese,
              state.customOutputAt == nil,
              case .macro(let program)? = getMeaning(controlToken("@makecol")),
              program.body.first?.symbol == .control("ifvoid"),
              standardOutputMacroSymbols(.macro(program)) != nil,
              !program.body.contains(where: { $0.alignmentEnd }),
              let saved = program.body.last, try hasKernelMeaning(saved, named: "@makecol"),
              try hasKernelMeaning(controlToken("footins"), named: "footins"),
              case .characterConstant(let primary)? = getMeaning(controlToken("footins")),
              state.boxes[primary] == nil, state.globalDefinitions == 0,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true,
              ["ifvoid", "else", "fi", "setbox", "vbox", "boxmaxdepth", "unvbox"].allSatisfy({
                  isOriginalPrimitive(controlToken($0))
              }), try hasKernelMeaning(controlToken("@maxdepth"), named: "@maxdepth") else { return nil }

        var input = program.body.dropLast()
        func take(_ command: String) -> Bool {
            input.popFirst()?.symbol == .control(command)
        }
        var steps: [PairedInsertionStep] = []
        // Exclude the kernel slots for the enlargement, temporary
        // output box and held page, even when they appear empty here.
        var seen = Set([primary, 200, 30, 51])
        while !input.isEmpty {
            guard take("ifvoid"), let box = input.popFirst(),
                  case .characterConstant(let register)? = getMeaning(box),
                  (1...254).contains(register), seen.insert(register).inserted,
                  state.boxes[register] == nil, take("else") else { return nil }
            let actions = input.prefix { $0.symbol != .control("setbox") }
            guard validInsertionActions(Array(actions)) else { return nil }
            input = input.dropFirst(actions.count)
            guard take("setbox"), take("footins"), take("vbox"),
                  input.popFirst()?.symbol.category == 1, take("boxmaxdepth"), take("@maxdepth"),
                  take("ifvoid"), take("footins"), take("else"), take("unvbox"), take("footins"), take("fi") else {
                return nil
            }
            var skip: [TeXToken] = []
            if input.first?.symbol == .control("vskip") {
                guard isOriginalPrimitive(input.removeFirst()) else { return nil }
                skip = Array(input.prefix { [10, 11, 12].contains($0.symbol.category) })
                guard !skip.isEmpty else { return nil }
                input = input.dropFirst(skip.count)
            }
            guard take("unvbox"), input.popFirst()?.symbol == box.symbol,
                  input.popFirst()?.symbol.category == 2, take("fi") else { return nil }
            steps.append(PairedInsertionStep(register: register, actions: Array(actions), skip: skip))
        }
        return steps.isEmpty ? nil : steps
    }

    // A void class skips the complete prelude. In particular the page
    // saved by a title macro need not have been defined yet. TeX sees
    // conditional aliases, but does not expand a macro on this path.
    private func validInsertionActions(_ actions: [TeXToken]) -> Bool {
        var depth = 0
        for token in actions {
            if case .macro(let macro)? = getMeaning(token), macro.isOuter { return false }
            guard let name = primitiveName(token) else { continue }
            if conditionalCode(name) != nil { depth += 1 }
            else if name == "fi" { depth -= 1 }
            else if name == "or" || (depth == 0 && name == "else") { return false }
            if depth < 0 { return false }
        }
        return depth == 0
    }

    // The optional global action must be a newif setter. Execute only
    // the selected placement diagnostics, with the live page and column.
    private func applyInsertionActions(_ actions: [TeXToken]) throws {
        var rest = actions[...]
        if rest.first?.symbol == .control("global") {
            guard isOriginalPrimitive(rest.removeFirst()), let setter = rest.popFirst(),
                  let body = standardOutputMacroSymbols(getMeaning(setter)), body.count == 3,
                  body[0] == .control("let"), body[2] == .control("iffalse"),
                  let flag = body[1].name, flag.hasPrefix("if"),
                  !["iftrue", "iffalse", "if@firstcolumn"].contains(flag),
                  setter.symbol == .control(String(flag.dropFirst(2)) + "false"),
                  ["iftrue", "iffalse"].contains(primitiveName(controlToken(flag)) ?? ""),
                  ["let", "iffalse"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }) else {
                throw fail("Unsupported assignment before joining an insertion")
            }
            assign(body[1], .alias(body[2]), global: true)
        }
        guard !rest.isEmpty else { return }
        // The complete lists belong to the layout, not state.boxes.
        // A nested macro must not see a false void test or a zero height.
        guard !checkingInsertionPlacement else { throw fail("Nested insertion placement test") }
        checkingInsertionPlacement = true
        defer { checkingInsertionPlacement = false }
        let depth = conditions.count, group = saved.count
        try scanArgument(Array(rest)) {
            while let token = try nextExpanded(ordinaryExecution: true) {
                switch primitiveName(token) {
                case "relax": continue
                case "begingroup": try execute(token)
                case "endgroup", "let", "def":
                    guard saved.count > group else { throw fail("Unscoped insertion diagnostic") }
                    try execute(token)
                case "immediate":
                    guard saved.count > group,
                          let write = try raw(), primitiveName(write) == "write",
                          let stream = try raw(), stream.symbol == .control("@unused"),
                          try hasKernelMeaning(stream, named: "@unused") else {
                        throw fail("Unsupported insertion diagnostic stream")
                    }
                    try push([stream])
                    _ = try outputCommand("write", immediate: true, at: token.point)
                default:
                    guard token.symbol.category == 10 else {
                        throw fail("Unsupported action before joining an insertion")
                    }
                }
            }
        }
        guard conditions.count == depth, saved.count == group, assignmentPrefixes.isEmpty else {
            throw fail("Unbalanced insertion placement test")
        }
    }

    func joinPairedInsertions(_ notes: [ColumnFootnote]) throws -> [FootnoteJoin] {
        guard let steps = try pairedInsertionSteps() else { return [] }
        guard groups.last?.kind == .output, afterAssignmentToken == nil,
              assignmentPrefixes.isEmpty else {
            throw fail("Supplementary insertions require a standard output group")
        }
        let present = Set(notes.compactMap { $0.insertion?.register })
        var joins: [FootnoteJoin] = []
        for step in steps where present.contains(step.register) {
            try applyInsertionActions(step.actions)
            let gap: Int64 = try step.skip.isEmpty ? 0 : scanArgument(step.skip) { try readDimension() }
            joins.append(FootnoteJoin(register: step.register, gap: gap))
        }
        return joins
    }
}
