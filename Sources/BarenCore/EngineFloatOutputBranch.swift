// A native here-float has already run the placement part of the LaTeX
// output routine. Check delegation at placement time, while the relevant
// meanings are live. A real page still executes the entire custom routine.
extension EngineJob {
    // A class can keep track of held insertions in a private dimension.
    // The clear-page penalty is distinct from the penalties that hold
    // those insertions. Inspect the selected branch without expanding a
    // saved copy of the entire output program or running user code here.
    func clearPageDimensionReset() throws -> Int? {
        let token = controlToken("@specialoutput")
        if case .macro(let macro)? = getMeaning(token),
           macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
           macro.documentArguments == nil, !macro.isOuter, !macro.isDocumentCommandWrapper,
           macro.body.count <= 8192 {
            var branch = FloatOutputBranch(job: self, input: Array(macro.body.reversed()))
            if let index = try branch.resetBeforeClearPage() { return index }
        }
        return nil
    }

    func requireStockFloatOutput(held: Bool, vertical: Bool, at source: SourcePoint) throws {
        guard let program = state.tokenLists[Self.outputRegister],
              program.count >= 2, program.count <= 8192,
              program.first?.symbol.category == 1, program.last?.symbol.category == 2,
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true,
              getMeaning(controlToken("@addtocurcol")) == nil,
              sameMeaning(controlToken("@currlist"), controlToken("@empty")),
              ["iftrue", "iffalse"].contains(primitiveName(controlToken("if@nobreak")) ?? ""),
              ["iftrue", "iffalse"].contains(primitiveName(controlToken("if@minipage")) ?? "") else {
            throw fail("Unsupported special output at in-text float placement", at: source)
        }
        // The saved output list still resolves helpers at use time.
        // In particular, a changed addpenalty may write or mark the page.
        let names = [
            "@specialoutput", "@M", "@Mii", "@Miii", "@Miv", "@MM", "@holdpg", "@cclv", "@tempboxa",
            "@next", "@xnext", "@empty", "@pageht", "@pagedp", "footins", "@kludgeins", "z@",
            "addpenalty", "baren@nativelistpenalty", "nobreak", "interlinepenalty",
            "ifnum", "ifdim", "ifx", "ifhmode", "ifvoid", "ifvbox", "outputpenalty", "else", "fi",
            "let", "global", "setbox", "vbox", "unvbox", "lastbox", "unskip", "advance", "count",
            "ht", "dp", "wd", "skip", "penalty", "lastskip", "relax", "expandafter", "def", "gdef",
            "@colroom", "textheight", "baselineskip", "vsize", "maxdimen", "@emptycol", "@latex@warning@no@line",
        ]
        let paired = usesStripOutput
        if paired { try validateStripOutput() }
        for name in names {
            if paired && name == "@specialoutput" { continue }
            let token = controlToken(name)
            guard sameMeaning(getMeaning(token), try Self.kernelControlMeaning(name),
                              leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                throw fail("Changed " + name + " in special float output is unsupported", at: source)
            }
        }
        if try !hasKernelMeaning(controlToken("@reinserts"), named: "@reinserts") {
            var inserts = FloatOutputBranch(job: self, input: [controlToken("relax"), controlToken("@reinserts")])
            guard try inserts.hasOnlyEmptyInsertions() else {
                throw fail("Changed insertion handling in a custom output routine is unsupported", at: source)
            }
        }
        // The initial token list includes its own braces. Only an outer
        // user assignment wraps a saved copy in another pair of braces.
        if state.customOutputAt == nil { return }
        let stock = try Self.formatOutputRoutine.get()
        var check = FloatOutputBranch(job: self, input: Array(program.dropFirst().dropLast().reversed()))
        guard try check.delegates(to: stock, held: held, vertical: vertical) else {
            throw fail("A custom output routine that can observe special float penalties is unsupported", at: source)
        }
    }

    // Check that the live @makecol returns the same empty registers in
    // placement order. Unrelated queue operations cannot stand in for it.
    func expectedInTextRelease(_ registers: [NativeFloatRegister]) throws -> [TeXSymbol]? {
        guard !registers.isEmpty else { return nil }
        try requireInTextFloatRegisters(registers)
        guard case .macro(let free)? = getMeaning(controlToken("@freelist")),
              free.prefix.isEmpty, free.delimiters.isEmpty, free.optionalFirst == nil,
              free.documentArguments == nil, !free.isOuter, !free.isLong, !free.isProtected,
              Set(registers.map(\.number)).count == registers.count,
              registers.allSatisfy({ register in
                  state.counts[register.number] == register.placement
                      && !free.body.contains(where: { $0.symbol == register.tokens[1].symbol })
              }) else {
            throw fail("Invalid in-text float registers before custom output")
        }
        return free.body.map(\.symbol) + registers.flatMap { $0.tokens.map(\.symbol) }
    }

    func checkInTextRelease(_ expected: [TeXSymbol]?, registers: [NativeFloatRegister]) throws {
        guard let expected else { return }
        guard nativeCustomStandardOutput?.enteredColumn == true, nativeCustomStandardOutput?.used == true,
              sameMeaning(controlToken("@midlist"), controlToken("@empty")),
              case .macro(let free)? = getMeaning(controlToken("@freelist")),
              free.prefix.isEmpty, free.delimiters.isEmpty, free.optionalFirst == nil,
              free.documentArguments == nil, !free.isOuter, !free.isLong, !free.isProtected,
              free.body.map(\.symbol) == expected,
              registers.allSatisfy({ register in
                  guard case .characterConstant(register.number)? = getMeaning(register.tokens[1]) else { return false }
                  return state.boxes[register.number] == nil
              }) else {
            throw fail("Custom output did not release the in-text floats through the standard column")
        }
    }
}

// Inspect only pure, parameterless wrapper expansions. Never execute user
// code speculatively during a layout callback. A selector is safe to skip
// only when neither special penalty can select its nonstandard branch.
private struct FloatOutputBranch {
    let job: EngineJob
    var input: [TeXToken]
    private var remaining = 8192

    init(job: EngineJob, input: [TeXToken]) {
        self.job = job
        self.input = input
    }

    private mutating func raw() throws -> TeXToken? {
        guard let token = input.popLast(), remaining > 0, !token.protected,
              !token.frozenRelax, !token.alignmentEnd else { return nil }
        remaining -= 1
        try job.spend()
        return token
    }

    private mutating func expanded() throws -> TeXToken? {
        while let token = try raw() {
            if case .macro(let macro)? = job.getMeaning(token) {
                guard macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
                      macro.documentArguments == nil, !macro.isOuter, !macro.isDocumentCommandWrapper,
                      macro.body.count <= remaining - input.count else { return nil }
                input.append(contentsOf: macro.body.reversed())
            } else if job.primitiveName(token) == "the" {
                guard let register = try raw(), case .tokenRegister(let id)? = job.getMeaning(register),
                      let value = job.state.tokenLists[id], value.count <= remaining - input.count else { return nil }
                input.append(contentsOf: value.reversed())
            } else { return token }
        }
        return nil
    }

    private mutating func number() throws -> Int? {
        var token = try expanded()
        while token?.symbol.category == 10 { token = try expanded() }
        let negative = token?.symbol == .character("-", 12)
        if negative { token = try expanded() }
        var value = 0
        var digits = 0
        while case .character(let digit, 12)? = token?.symbol, (48...57).contains(digit.value) {
            guard digits < 9 else { return nil }
            value = value * 10 + Int(digit.value - 48)
            digits += 1
            token = try expanded()
        }
        // TeX continues expanding while scanning a number. In particular
        // a following macro can append digits before the first brace.
        guard digits > 0, let end = token else { return nil }
        if end.symbol.category != 10 {
            guard end.symbol.category == 1 || ["relax", "unvbox"].contains(job.primitiveName(end) ?? "") else {
                return nil
            }
            input.append(end)
        }
        return negative ? -value : value
    }

    private mutating func skipFalseBranch() throws -> String? {
        var nested = 0
        while let token = try raw() {
            if case .macro(let macro)? = job.getMeaning(token), macro.isOuter { return nil }
            guard let name = job.primitiveName(token) else { continue }
            if job.conditionalCode(name) != nil { nested += 1 }
            else if name == "fi" {
                if nested == 0 { return name }
                nested -= 1
            } else if name == "else", nested == 0 { return name }
            else if name == "or", nested == 0 { return nil }
        }
        return nil
    }

    // Classes may reinsert additional footnote streams. Prove that
    // each is empty and that its selected branch has no instructions.
    // The trailing relax distinguishes normal exhaustion from an
    // unsupported expansion. Exclude boxes touched by @specialoutput.
    mutating func hasOnlyEmptyInsertions() throws -> Bool {
        while let token = try expanded() {
            if token.symbol.category == 10 { continue }
            if input.isEmpty { return token.symbol == .control("relax") }
            let test = job.primitiveName(token)
            guard test == "ifvoid" || test == "ifvbox", let box = try raw(),
                  case .characterConstant(let index)? = job.getMeaning(box),
                  (0...254).contains(index), index != 30, index != 51,
                  job.state.boxes[index] == nil else { return false }
            if test == "ifvoid" {
                guard let branch = try raw(), job.primitiveName(branch) == "else" else { return false }
            }
            guard try skipFalseBranch() == "fi" else { return false }
        }
        return false
    }

    // Accept a single global reset to the kernel's zero dimension and a
    // tail call to the original helper. The only optional conditional is
    // false at -10001. In particular, no unmodeled true arm is discarded.
    mutating func resetBeforeClearPage() throws -> Int? {
        guard let prefix = try raw(), job.primitiveName(prefix) == "global",
              let target = try raw(), case .dimensionRegister(let index)? = job.getMeaning(target),
              try job.isAllocatedOutputDimension(index),
              let zero = try raw(), case .dimensionRegister(12)? = job.getMeaning(zero),
              job.state.dimensions["z@"] == 0, var tail = try raw() else { return nil }
        if job.primitiveName(tail) == "ifnum" {
            guard let lhs = try raw(), job.primitiveName(lhs) == "outputpenalty",
                  try raw()?.symbol == .character("<", 12), try raw()?.symbol == .character("-", 12),
                  let rhs = try raw(), case .mathCharacterConstant(let bound)? = job.getMeaning(rhs),
                  bound >= 10_001, try skipFalseBranch() == "fi",
                  let next = try raw() else { return nil }
            tail = next
        }
        guard input.isEmpty, try job.hasKernelMeaning(tail, named: "@specialoutput") else { return nil }
        return index
    }

    mutating func delegates(to stock: [TeXToken], held: Bool, vertical: Bool) throws -> Bool {
        var pendingEnds = 0
        var used = false
        while !input.isEmpty {
            guard let token = try expanded() else { return false }
            if token.symbol.category == 10 { continue }
            if token.symbol == stock.first?.symbol {
                guard !used else { return false }
                for expected in stock.dropFirst() {
                    guard try raw()?.symbol == expected.symbol else { return false }
                }
                used = true
                continue
            }
            switch job.primitiveName(token) {
            case "ifnum":
                guard let lhs = try expanded(), job.primitiveName(lhs) == "outputpenalty",
                      try expanded()?.symbol == .character("=", 12),
                      let value = try number(), (!held || value != -10_004),
                      value != (vertical ? -10_003 : -10_002),
                      let boundary = try skipFalseBranch() else { return false }
                if boundary == "else" { pendingEnds += 1 }
            case "fi" where pendingEnds > 0: pendingEnds -= 1
            default: return false
            }
        }
        return used && pendingEnds == 0
    }
}
