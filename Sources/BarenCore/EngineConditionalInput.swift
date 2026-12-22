extension BarenEngineProfile {
    /// The historical standard profile keeps the legacy file lookup order
    /// even though it also supports pdfTeX primitives.
    var usesExplicitFileDriver: Bool { self == .dvi || self == .pdfTeX }
}

// Search requests are short lived. A selection describes the spelling to
// reopen, never the contents (or even the final physical candidate) of a file.
private struct ConditionalInputSearch {
    let job: EngineJob
    let graphics: GraphicsFileSearch.Trace?

    struct Selection {
        let readName: String
        let reportName: String

        init(_ name: String) {
            readName = name
            reportName = name
        }

        init(readName: String, reportName: String) {
            self.readName = readName
            self.reportName = reportName
        }
    }

    enum FileProbe {
        case resolved(String?, requested: String? = nil)
        case final(String)

        // Preserve the requested name separately from a hit on an input path.
        var requestedPath: String? {
            switch self {
            case .resolved(_, let path): return path
            case .final(let path): return path
            }
        }
    }

    func finish(_ probe: FileProbe, load: Bool) throws -> Selection? {
        switch probe {
        case .resolved(let hit, _): return hit.map(Selection.init)
        case .final(let path): return try resolve(path, check: .final(load: load))
        }
    }

    private func normalized(_ rawName: String) throws -> String {
        // Never shorten an over-budget request into an eligible path.
        job.engineProfile.usesExplicitFileDriver && rawName.utf8.count <= 1024
            ? try job.sanitizedLaTeXFilename(rawName, context: "conditional") : rawName
    }

    private func candidates(for source: String, dotted: Bool) -> [String] {
        if let first = job.preferredConditionalInputPath(source) { return [first, source] }
        // Keep legacy bare-first order and the original error for an
        // extensionless direct miss that exhausts the byte budget.
        return dotted ? [source] : [source, source + ".tex"]
    }

    private func lookup(_ source: String, fromPathList: Bool = false) throws -> String? {
        let dotted = source.split(separator: "/").last?.contains(".") == true
        for candidate in candidates(for: source, dotted: dotted) {
            // An optional prefix can be outside the virtual project. Check
            // every final spelling, including suffixes. Direct requests and
            // errors on eligible reads still throw.
            if fromPathList, (try? ProjectInputs.relativePath(candidate)) == nil { continue }
            // Keep a dotted logical name even when TeX opens its .tex sibling.
            if try job.virtualSource(candidate, conditional: job.engineProfile.usesExplicitFileDriver) != nil {
                return dotted ? source : candidate
            }
            graphics?.miss(candidate)
        }
        return nil
    }

    private enum Check {
        case initial
        case final(load: Bool)
    }

    private func resolve(_ request: String, check: Check = .initial) throws -> Selection? {
        if let direct = try lookup(request) { return Selection(direct) }
        guard !request.hasPrefix("./") else { return nil }
        return try job.searchLaTeXInputPaths(request) { combined in
            guard job.engineProfile.usesExplicitFileDriver, combined.unicodeScalars.contains("\"") else {
                return try lookup(combined, fromPathList: true).map(Selection.init)
            }
            return try quotedSelection(combined, check: check)
        }
    }

    private func quotedSelection(_ combined: String, check: Check) throws -> Selection? {
        // l3file appends a slash before expansion. TeX probes without
        // quotes and checks their balance only on the selected spelling.
        guard combined.utf8.count <= 1024 else { return nil }
        let scalars = combined.unicodeScalars.filter { $0 != "\"" }
        let physical = String(String.UnicodeScalarView(scalars))
        guard let hit = try lookup(physical, fromPathList: true) else { return nil }
        guard combined.unicodeScalars.filter({ $0 == "\"" }).count.isMultiple(of: 2) else {
            throw job.fail("Unbalanced quotes in conditional filename")
        }
        guard case .final(let load) = check else { return Selection(hit) }
        // LaTeX wraps the final result in quotes. Interior quotes can
        // expose spaces to TeX's filename scanner on a subsequent read.
        if load {
            var inside = false
            for scalar in combined.unicodeScalars {
                if scalar == "\"" { inside.toggle() }
                if inside && scalar == " " {
                    throw job.fail("Nested quoted conditional input with spaces is unsupported")
                }
            }
        }
        // The final probe has no further file-hook normalization.
        return Selection(readName: hit, reportName: hit == physical ? combined : combined + ".tex")
    }

    func prepare(_ rawName: String, retryMiss: Bool, trimmedRequest: String? = nil) throws -> FileProbe {
        let sourceName = try normalized(rawName)
        let first = try resolve(sourceName)?.readName
        guard job.engineProfile.usesExplicitFileDriver, (retryMiss && first == nil) ||
            sourceName.unicodeScalars.last == " " || first?.unicodeScalars.first == " " else {
            return .resolved(first, requested: sourceName)
        }
        func trimEnd(_ value: String) -> String {
            String(String.UnicodeScalarView(value.unicodeScalars.reversed().drop(while: { $0 == " " }).reversed()))
        }
        // The file hook keeps the selected path, or trims the
        // original request (before quote removal) on a miss.
        let next = try job.sanitizedLaTeXFilename(first ?? trimmedRequest ?? trimEnd(rawName), context: "conditional")
        guard !next.isEmpty, !next.hasSuffix("/") else { return .resolved(nil) }
        if sourceName.split(separator: "/").last?.contains(".") == true {
            return .final(next)
        }
        // Extensionless names go through one more lookup before
        // dropping .tex. A space inside "name .tex" survives unless
        // the resulting stem contains a dot, even in its folder.
        // On an unchanged miss, only the final existence check runs
        // after the caller's bindings return. A prefix found there
        // keeps its quotes in the report, not in the physical key.
        let second = next == (first ?? sourceName) ? first : try resolve(next)?.readName
        let path = trimEnd(second ?? next)
        let stem = path.hasSuffix(".tex") ? String(path.dropLast(4)) : path
        let final = try job.sanitizedLaTeXFilename(stem, context: "conditional")
        guard !final.isEmpty, !final.hasSuffix("/") else { return .resolved(nil) }
        if second == final || second == final + ".tex" { return .resolved(second, requested: final) }
        return .final(final)
    }
}

extension EngineJob {
    /// Probe and read may be separated by arbitrary branch and hook code.
    /// Compute the preferred spelling in both places, never saving a file
    /// handle or its contents. A suffix must not turn an invalid path into
    /// a valid one or displace a raw hit near the byte limit.
    func preferredConditionalInputPath(_ name: String) -> String? {
        guard engineProfile.usesExplicitFileDriver,
              !name.hasSuffix("/"), let last = name.split(separator: "/").last,
              last != ".", last != "..", (try? ProjectInputs.relativePath(name)) != nil else { return nil }
        let first = defaultPrimitiveInputPath(name)
        return first != name && first.utf8.count <= 1024 ? first : nil
    }
}

extension EngineJob {
    private enum ConditionalFilename {
        case ungrouped(String)
        case grouped(ConditionalInputSearch.FileProbe)
    }

    /// The success branch executes before InputIfFileExists reads the file.
    /// Absence is a branch result. Invalid paths and unreadable data are errors.
    func conditionalInput(load: Bool, at source: SourcePoint) throws {
        let trace = !load && loader.graphicsSearch?.probe == source ? GraphicsFileSearch.Trace() : nil
        let search = ConditionalInputSearch(job: self, graphics: trace)
        let request = try conditionalFilename(search)
        let yes = try argument(), no = try argument()
        let probe: ConditionalInputSearch.FileProbe
        switch request {
        case .ungrouped(let raw): probe = try search.prepare(raw, retryMiss: false)
        case .grouped(let result): probe = result
        }
        // Only the final existence check of a grouped name uses the
        // restored caller bindings. Branch tokens have now been scanned.
        let result = try search.finish(probe, load: load)
        if loader.graphicsSearch != nil {
            loader.graphicsSearch?.missed = result == nil ? trace?.names ?? [] : []
        }
        // A positive existence test can be followed by a separate read
        // of the resolved name. Match it against actual inputs at pass end:
        // a probe in a temporary search path can also go unused.
        if load || result != nil, project.generatesMissingBibliography,
           let path = probe.requestedPath, path.hasSuffix(".bbl"),
           try ProjectInputs.relativePath(path).utf8.elementsEqual(listFilename("bbl").utf8) {
            if let hit = result {
                io.bibliographyCandidates.insert(try ProjectInputs.relativePath(hit.readName))
                if let preferred = preferredConditionalInputPath(hit.readName) {
                    io.bibliographyCandidates.insert(try ProjectInputs.relativePath(preferred))
                }
            } else {
                io.requestedMissingBibliography = true
            }
        }
        guard let found = result else {
            setTokenMacro("@filef@und", [])
            try executeFileConditionalBranch(no)
            return
        }
        let name = found.readName, report = found.reportName
        setTokenMacro("@filef@und", symbolList("\"" + report + "\" ", point))
        var selected = yes
        if load {
            func bracedName(_ path: String) -> [TeXToken] {
                [TeXToken(symbol: .character("{", 1), point: point)] + symbolList(path, point)
                    + [TeXToken(symbol: .character("}", 2), point: point)]
            }
            let filename = bracedName(name)
            // File hooks trim a leading space in the final selected
            // folder. The physical read must keep the actual spelling.
            let context = engineProfile.usesExplicitFileDriver && name.unicodeScalars.first == " "
                ? bracedName(try sanitizedLaTeXFilename(name, context: "conditional")) : filename
            selected = [controlToken("baren@beginfound")] + context + yes
            selected += [controlToken("baren@freezeinput")] + fileListEntry(report) + [controlToken("baren@filebefore")]
            selected += [controlToken("baren@readfound")] + filename
            selected += [controlToken("baren@fileafter")]
        }
        try executeFileConditionalBranch(selected)
    }

    /// LaTeX collects the raw name before the file hook assigns
    /// \escapechar=-1. A pending token then runs inside that group, not
    /// after the branch definition. Only accept callbacks whose entire
    /// effect on filename expansion can be checked before execution.
    private func conditionalFilename(_ search: ConditionalInputSearch) throws -> ConditionalFilename {
        let unsupported = "Pending afterassignment during conditional file lookup is unsupported"
        let hook = afterAssignmentToken
        guard state.globalDefinitions == 0 else {
            guard hook == nil else { throw fail(unsupported) }
            return .ungrouped(try filenameArgument())
        }
        guard let hook, !isGenuineConditionalRelaxHook(hook) else {
            let filename = try argument()
            afterAssignmentToken = nil
            guard engineProfile.usesExplicitFileDriver else { return .ungrouped(try filenameText(filename)) }
            return try groupedConditionalFilename(filename, callback: nil, search: search)
        }
        // The longest admitted program has a primitive, a target, two
        // braces and at most the virtual path budget in literal tokens.
        guard engineProfile.usesExplicitFileDriver,
              let callback = conditionalFileMacro(hook), callback.body.count <= 1024 + 4 else {
            throw fail(unsupported)
        }
        let filename = try argument()
        let body = callback.body
        if body.isEmpty {
            // An argument-taking macro can consume trailing tokens.
            // Keep the same literal-space invariant as the assignment case.
            guard filename.allSatisfy({ isLiteralFileToken($0) || isLiteralFileMacro($0) }) else {
                throw fail(unsupported)
            }
        } else {
            guard body.count >= 3, !body[0].protected, !body[0].frozenRelax, !body[0].alignmentEnd,
                  let command = primitiveName(body[0]),
                  let target = body[1].symbol.name, target != "protect", !isBuiltin(target),
                  !target.isEmpty, target.allSatisfy({ $0.isASCII && $0.isLetter }),
                  isLiteralFileMacro(body[1]),
                  filename.contains(where: { $0.symbol == body[1].symbol }),
                  filename.allSatisfy({ $0.symbol == body[1].symbol || isLiteralFileToken($0) }) else {
                throw fail(unsupported)
            }
            switch command {
            case "def", "gdef", "edef", "xdef":
                // A literal replacement has no expansion-time effects.
                // Let the real primitive apply its own assignment scope.
                guard body.count >= 4, body[2].symbol.category == 1, body.last?.symbol.category == 2,
                      body.dropFirst(3).dropLast().allSatisfy(isLiteralFileToken) else {
                    throw fail(unsupported)
                }
            case "let":
                // Accept only a single literal source macro, optionally
                // preceded by a category-12 equals and one literal space.
                var source = body.dropFirst(2)
                if source.first?.symbol == .character("=", 12) {
                    source = source.dropFirst()
                    if source.first?.symbol == .character(" ", 10) { source = source.dropFirst() }
                }
                guard source.count == 1, let value = source.first, isLiteralFileMacro(value) else {
                    throw fail(unsupported)
                }
            default: throw fail(unsupported)
            }
        }
        afterAssignmentToken = nil
        return try groupedConditionalFilename(filename, callback: hook, search: search)
    }

    /// Even without a pending operation, the kernel expands the name
    /// and searches path prefixes in a group with no escape character.
    private func groupedConditionalFilename(
        _ filename: [TeXToken], callback: TeXToken?, search: ConditionalInputSearch
    ) throws -> ConditionalFilename {
        beginGroup(.semiSimple, semi: true)
        state.escapeCharacter = -1
        let result: ConditionalInputSearch.FileProbe
        do {
            if let callback {
                try scanArgument([callback]) {
                    while let token = try nextExpanded(ordinaryExecution: true) { try execute(token) }
                }
            }
            let name = try filenameText(filename)
            // The hook trims unexpanded trailing spaces on a miss.
            // Never strip a space contributed by the last macro. With
            // actual trailing tokens, rely on a one-to-one mapping only
            // for literal expansions; an arbitrary macro can consume
            // tokens. Otherwise preserve the legacy expanded-name retry.
            let trailing = filename.reversed().prefix { $0.symbol == .character(" ", 10) }.count
            let trimmed: String?
            if trailing == 0 {
                trimmed = name
            } else if filename.allSatisfy({ isLiteralFileToken($0) || isLiteralFileMacro($0) }) {
                trimmed = String(name.unicodeScalars.dropLast(trailing))
            } else {
                trimmed = nil
            }
            result = try search.prepare(name, retryMiss: true, trimmedRequest: trimmed)
        } catch {
            try endGroup(semi: true)
            throw error
        }
        try endGroup(semi: true)
        return .grouped(result)
    }

    private func conditionalFileMacro(_ token: TeXToken) -> TeXMacro? {
        guard token.symbol.name != nil, !token.protected, !token.frozenRelax, !token.alignmentEnd,
              case .macro(let macro)? = getMeaning(token), !macro.isOuter, !macro.isDocumentCommandWrapper,
              macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
              macro.documentArguments == nil else { return nil }
        return macro
    }

    private func isLiteralFileMacro(_ token: TeXToken) -> Bool {
        guard let macro = conditionalFileMacro(token), !macro.isProtected else { return false }
        return macro.body.count <= 1024 && macro.body.allSatisfy(isLiteralFileToken)
    }

    private func isLiteralFileToken(_ token: TeXToken) -> Bool {
        guard case .character(let c, let category) = token.symbol else { return false }
        return category == 10 || category == 11 || category == 12 || (category == 8 && c == "_")
    }

    private func isGenuineConditionalRelaxHook(_ token: TeXToken) -> Bool {
        // Do not conflate a saved primitive meaning with a one-read
        // suppression marker or a copied noexpand-relax meaning.
        guard !token.frozenRelax, !token.alignmentEnd else { return false }
        switch getMeaning(token) {
        case nil: return token.symbol == .control("relax")
        case .alias(let primitive)?: return primitive == .control("relax")
        default: return false
        }
    }

    /// LaTeX's IfFileExists@ defines and invokes the selected branch as
    /// reserved@a. That definition is observable: ## becomes # on invocation,
    /// an unmatched parameter is rejected, and ordinary TeX scope applies.
    /// Pushing the branch directly bypasses all three semantics.
    private func executeFileConditionalBranch(_ tokens: [TeXToken]) throws {
        let open = TeXToken(symbol: .character("{", 1), point: point)
        let close = TeXToken(symbol: .character("}", 2), point: point)
        try push([controlToken("def"), controlToken("reserved@a"), open]
            + tokens + [close, controlToken("reserved@a")])
    }
}
