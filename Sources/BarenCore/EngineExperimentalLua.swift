typealias ExperimentalLuaChunk = ([UInt8], ExperimentalTeXRegisters) throws -> Void

extension TeXEngine {
    /// Experimental. A single in-memory job owns the register state. Failure
    /// discards the job and no engine result is published.
    package static func evaluateWithLuaChunks(
        entry: String, files: [String: String],
        executeChunk: @escaping ([UInt8], ExperimentalTeXRegisters) throws -> Void
    ) throws -> EngineResult {
        let job = EngineJob(project: try ProjectInputs(files: files), outputProduct: .events,
                            experimentalLuaChunk: executeChunk)
        return try job.run(entry)
    }
}

extension EngineJob {
    func runExperimentalLua(_ execute: ExperimentalLuaChunk, at origin: SourcePoint) throws {
        guard primitiveAlignmentEntry == nil, tabularCellDepth == nil else {
            throw fail("Unsupported directlua execution context", at: origin)
        }
        let source = try experimentalLuaSource()
        let registers = ExperimentalTeXRegisters(job: self)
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
            guard case let .character(scalar, category) = token.symbol,
                  (32...126).contains(scalar.value), category != 6 else {
                throw fail("Unsupported token in directlua source: " + token.symbol.notation, at: token.point)
            }
            source.append(UInt8(scalar.value))
        }
        return source
    }
}

/// Experimental. TeX access is synchronous and scoped to one directlua call.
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

    fileprivate init(job: EngineJob) { self.job = job }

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
