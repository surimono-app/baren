typealias ExperimentalLuaChunk = ([UInt8], ExperimentalTeXRegisters) throws -> Void
package typealias ExperimentalLuaLineFilter = ([UInt8], ExperimentalTeXRegisters) throws -> [UInt8]

/// One cursor per open, in-memory source. Only the currently requested line
/// can be filtered. A registration in that line affects subsequent reads.
final class ExperimentalLuaInput {
    let path: String
    private var bytes: ArraySlice<UInt8>
    private(set) var number = 0

    init(_ source: ResolvedInput) throws {
        path = source.path
        bytes = Array(try source.text.utf8)[...]
    }

    func next() throws -> [UInt8]? {
        guard !bytes.isEmpty else { return nil }
        number += 1
        var end = bytes.startIndex
        while end < bytes.endIndex, bytes[end] != 10, bytes[end] != 13 {
            if end.isMultiple(of: 4096) { try JobDeadline.check() }
            end += 1
        }
        var line = bytes[..<end]
        bytes = bytes[end...]
        if let separator = bytes.popFirst(), separator == 13, bytes.first == 10 {
            bytes.removeFirst()
        }
        // LuaTeX removes trailing ASCII spaces before invoking the filter.
        // A tab, including the tab in a tab-space suffix, remains visible.
        while line.last == 32 {
            if line.endIndex.isMultiple(of: 4096) { try JobDeadline.check() }
            line.removeLast()
        }
        return Array(line)
    }
}

extension TeXEngine {
    /// Experimental. A single in-memory job owns the register state. Failure
    /// discards the job and no engine result is published.
    package static func evaluateWithLuaChunks(
        entry: String, files: [String: String],
        filterInputLine: ExperimentalLuaLineFilter? = nil,
        executeChunk: @escaping ([UInt8], ExperimentalTeXRegisters) throws -> Void
    ) throws -> EngineResult {
        let job = EngineJob(project: try ProjectInputs(files: files), outputProduct: .events,
                            experimentalLuaChunk: executeChunk, experimentalLuaFilter: filterInputLine)
        return try job.run(entry)
    }
}

extension EngineJob {
    func nextLuaLine(_ input: ExperimentalLuaInput, _ filter: ExperimentalLuaLineFilter) throws -> TeXReader? {
        guard let original = try input.next() else { return nil }
        let old = point
        point = SourcePoint(file: input.path, line: input.number, column: 1)
        let access = ExperimentalTeXRegisters(job: self)
        defer {
            access.close()
            point = old
        }
        try spend()
        let replacement = try filter(original, access)
        guard !replacement.contains(10), !replacement.contains(13),
              var text = String(validating: replacement, as: UTF8.self) else {
            throw fail("Expected one UTF-8 line from experimental Lua input filter")
        }
        if replacement.count > original.count {
            // The original file has already consumed its source allowance.
            // Expansions consume input budget without increasing the step cap.
            try chargeInput(replacement.count - original.count, for: .data)
        }
        text.append("\n")
        return TeXReader(file: input.path, text: text, firstLine: input.number)
    }

    func runExperimentalLua(_ execute: ExperimentalLuaChunk, at origin: SourcePoint, mayRunTokens: Bool) throws {
        guard primitiveAlignmentEntry == nil, tabularCellDepth == nil else {
            throw fail("Unsupported directlua execution context", at: origin)
        }
        let source = try experimentalLuaSource()
        let registers = ExperimentalTeXRegisters(job: self, mayRunTokens: mayRunTokens)
        let end = point
        point = origin
        defer {
            registers.close()
            point = end
        }
        try execute(source, registers)
    }

    private func experimentalLuaSource() throws -> [UInt8] {
        var opening = try expandedOperand("opening brace of directlua")
        while primitiveName(opening) == "relax" {
            opening = try expandedOperand("opening brace of directlua")
        }
        try expect(opening, 1, "opening brace of directlua")
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        let tokens = try expandedListBody(use: .expandedText, balanced: true)
        // Accept portable ASCII character tokens from the expanded argument.
        // The caller can use TeX's detokenize to produce literal characters.
        var source: [UInt8] = []
        source.reserveCapacity(tokens.count)
        for token in tokens {
            // LuaTeX omits this exact token when serializing the expanded
            // list. A redefinition may already have expanded to characters.
            if token.symbol == .control("par") { continue }
            guard case let .character(scalar, category) = token.symbol,
                  (32...126).contains(scalar.value), category != 6 else {
                throw fail("Unsupported token in directlua source: " + token.symbol.notation, at: token.point)
            }
            source.append(UInt8(scalar.value))
        }
        return source
    }
}

/// Experimental. TeX access is synchronous and scoped to one chunk or line filter.
package final class ExperimentalTeXRegisters {
    package enum Kind {
        case count, dimen

        fileprivate func register(at index: Int) -> NumericRegister {
            switch self {
            case .count: return .count(index)
            case .dimen: return .dimension(.numbered(index))
            }
        }

        fileprivate var valueRange: ClosedRange<Int64> {
            switch self {
            case .count: return -2_147_483_647...2_147_483_647
            case .dimen: return -1_073_741_823...1_073_741_823
            }
        }
    }

    private weak var job: EngineJob?

    private var mayRunTokens: Bool

    fileprivate init(job: EngineJob, mayRunTokens: Bool = false) {
        self.job = job
        self.mayRunTokens = mayRunTokens
    }

    fileprivate func close() { job = nil }

    package func read(_ kind: Kind, at index: Int64) throws -> Int64 {
        let job = try checkedJob(at: index)
        try job.spend()
        return try job.value(of: kind.register(at: Int(index)))
    }

    package func write(_ kind: Kind, at index: Int64, value: Int64, explicitlyGlobal: Bool) throws {
        let job = try checkedJob(at: index)
        guard kind.valueRange.contains(value) else { throw job.fail("Value outside supported TeX register range") }
        // LuaTeX's explicit "global" overrides a negative globaldefs.
        let global = explicitlyGlobal || job.assignmentIsGlobal(false)
        if job.document, job.pageProfileActive, !job.canUpdateFloatQuotas {
            try checkColumnWrite(kind, at: Int(index), global: global, in: job)
        }
        // A deferred write sees the page currently being shipped, while
        // assignments to the page counter normally enqueue a layout event.
        // Do not let a subsequent read observe the old page as a successful write.
        if job.io.shippingPage != nil {
            if kind == .count, index == 0, job.pageProfileActive {
                throw job.fail("Lua cannot change the page counter during shipout")
            }
            if kind == .dimen, job.standardOutputPageContext != nil,
               let name = EngineJob.formatDimensions[Int(index)],
               !(name == "leftmargin" && (job.usesColumnGeometry || job.appliedReaderPageFrame)),
               EngineJob.layoutDefaults[name] != nil || name == "columnseprule" ||
                    (job.usesColumnGeometry && EngineJob.columnOriginRegisters.contains(name)) {
                // setDimension can emit layout changes even for a local
                // assignment. Report the chunk here, before output resumes.
                throw job.fail("Lua cannot change the layout dimension \\" + name + " during standard shipout")
            }
        }
        try job.spend(1 + (global ? job.saved.count : 0))
        switch kind {
        case .count: try job.writeCount(Int(index), value: value, global: global)
        case .dimen: try job.setDimension(.numbered(Int(index)), value, global: global)
        }
    }

    // Output actions run with a suspended page builder. A changed
    // register cannot update the pending column in that state.
    private func checkColumnWrite(_ kind: Kind, at index: Int, global: Bool, in job: EngineJob) throws {
        if kind == .dimen {
            if let name = EngineJob.formatDimensions[index],
               ["@colht", "@colroom", "@toproom", "@botroom", "@dbltoproom",
                "@textmin", "@fpmin", "@maxdepth"].contains(name) {
                throw job.fail("Lua cannot change the column dimension \\" + name + " during output")
            }
            return
        }

        // The four current slots precede the four next-column defaults
        // by six registers in both the Latin and Japanese formats.
        let offset = index - job.firstFloatCountRegister
        guard (-6 ... -3).contains(offset) || (0...3).contains(offset) else { return }
        let name = offset < 0 ? "live float counts" : "float defaults"
        if global { throw job.fail("Lua cannot change " + name + " globally during output") }

        // A local write inside the shipout group expires there. In a
        // wrapper, LaTeX can copy a local value to the next column. This
        // includes aftergroup actions *after* shipping but before the
        // standard page action has returned to its caller.
        if let context = job.standardOutputPageContext {
            if let depth = context.luaShipoutGroupDepth, job.saved.count >= depth { return }
        } else if job.io.shippingPage != nil && !job.isApplyingPageCounterActions {
            // A direct shipout has no extra group. A deferred write
            // shares the surrounding routine's current local scope.
            return
        }
        throw job.fail("Lua cannot change " + name + " in an output wrapper or routine")
    }

    // Execute one bounded, isolated list. Use the job's own TeX scanners,
    // grouping and register writes. No input, general macro expansion or
    // continuation from the calling source is available inside the list.
    package func runTokenList(_ index: Int64, execute: ([UInt8], ExperimentalTeXRegisters) throws -> Void) throws {
        let job = try checkedJob(at: index)
        guard mayRunTokens, !job.inMathMode, job.assignmentPrefixes.isEmpty,
              job.canUpdateFloatQuotas, job.standardOutputPageContext == nil,
              !job.isPackingRunningHead, !job.isPackingRunningPageMaterial,
              job.afterAssignmentToken == nil, job.primitiveAlignmentEntry == nil,
              job.tabularCellDepth == nil, job.integerScanDepth == 0, job.restrictedScanDepth == 0 else {
            throw job.fail("Unsupported experimental token run context")
        }
        guard index <= 32_767 else { throw job.fail("Token register index outside 0...32767") }
        let list = job.state.tokenLists[Int(index)] ?? []
        guard list.count <= 4096 else { throw job.fail("Experimental token run exceeds 4096 tokens") }
        try job.spend(1 + list.count)
        mayRunTokens = false
        defer { mayRunTokens = true }
        func unsupported(_ token: TeXToken) -> EngineDiagnostic {
            job.fail("Unsupported token in experimental token run", at: token.point)
        }
        func command(_ token: TeXToken) -> String? {
            guard !token.protected, !token.frozenRelax, !token.alignmentEnd,
                  case let .control(name) = token.symbol,
                  job.primitiveName(token) == name else { return nil }
            return name
        }

        // Split off the complete operands before invoking any scanner.
        // In particular a number cannot look ahead into a later directlua.
        var rest = list[...]
        while let start = rest.popFirst() {
            if start.symbol.category == 10 {
                // The token register has already been tokenized. Two spaces
                // from separate commands can therefore give two glue nodes.
                try job.execute(start)
                continue
            }
            guard let name = command(start) else { throw unsupported(start) }
            let first = rest.startIndex
            switch name {
            case "relax": continue
            case "count", "dimen":
                while let token = rest.first, command(token) != "relax" {
                    guard case let .character(c, category) = token.symbol,
                          (10...12).contains(category), (32...126).contains(c.value) else {
                        throw unsupported(token)
                    }
                    rest.removeFirst()
                }
                guard rest.popFirst() != nil else {
                    throw job.fail("Expected relax after experimental register assignment", at: start.point)
                }
                try job.scanArgument(Array(list[first..<rest.startIndex])) {
                    if job.assignmentIsGlobal(false) { try job.spend(job.saved.count) }
                    try job.execute(start)
                }
            case "directlua":
                while rest.first?.symbol.category == 10 { rest.removeFirst() }
                guard rest.first?.symbol.category == 1 else { throw unsupported(start) }
                var depth = 0
                repeat {
                    guard let token = rest.popFirst(),
                          case let .character(c, category) = token.symbol,
                          (32...126).contains(c.value), category != 6 else { throw unsupported(start) }
                    if category == 1 { depth += 1 }
                    if category == 2 { depth -= 1 }
                } while depth > 0
                try job.scanArgument(Array(list[first..<rest.startIndex])) {
                    try job.runExperimentalLua(execute, at: start.point, mayRunTokens: false)
                }
            default: throw unsupported(start)
            }
        }
    }

    package func tokenIsDefined(_ name: [UInt8]?) throws -> Bool {
        try checkedTokenJob().experimentalTokenIsDefined(name)
    }

    package func tokenMacro(_ name: [UInt8]?, checkpoint: () throws -> Void) throws -> [UInt8]? {
        try checkedTokenJob().experimentalTokenMacro(name, checkpoint: checkpoint)
    }

    private func checkedJob(at index: Int64) throws -> EngineJob {
        guard let job else { throw BarenError("Expired experimental TeX register access") }
        guard (0...65_535).contains(index) else { throw job.fail("TeX register index outside 0...65535") }
        try JobDeadline.check()
        return job
    }

    private func checkedTokenJob() throws -> EngineJob {
        guard let job else { throw BarenError("Expired experimental TeX token access") }
        try JobDeadline.check()
        return job
    }
}
