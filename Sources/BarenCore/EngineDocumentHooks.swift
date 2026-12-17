// LaTeX's one-shot document hooks group code by the file that registered
// it. Unlabelled document code runs after all class and package contributions.
enum DocumentHookKind { case begin, end }

struct DocumentHook {
    enum Phase { case pending, running, completed }
    enum Compilation { case automatic, topLevelOnly, withLabels }
    struct Contribution {
        let tokens: [TeXToken]
        let usesArguments: Bool
    }

    var phase = Phase.pending
    var declaredReversed: Bool?
    var argumentCount: Int?
    private(set) var names: [String] = []
    private var fromFile: [String: [Contribution]] = [:]
    private var fromDocument: [Contribution] = []
    var nextContributions: [Contribution] = []

    init(reversed: Bool? = nil, argumentCount: Int? = nil) {
        self.declaredReversed = reversed
        self.argumentCount = argumentCount
    }

    mutating func add(_ tokens: [TeXToken], file: String?, usesArguments: Bool = false) {
        let contribution = Contribution(tokens: tokens, usesArguments: usesArguments)
        if let file {
            if fromFile[file] == nil { names.append(file) }
            fromFile[file, default: []].append(contribution)
        } else {
            fromDocument.append(contribution)
        }
    }

    var hasContributions: Bool { !names.isEmpty || !fromDocument.isEmpty }

    // A removal changes the code pool, not the hook's declaration or one-time
    // state. The wildcard also removes next-use code, as the LaTeX kernel does.
    mutating func remove(label: String) -> Bool {
        if label == "*" {
            names.removeAll()
            fromFile.removeAll()
            fromDocument.removeAll()
            nextContributions.removeAll()
            return true
        }
        if label == "top-level" {
            fromDocument.removeAll()
            return true
        }
        guard fromFile.removeValue(forKey: label) != nil else { return false }
        names.removeAll { $0 == label }
        return true
    }

    func contributions(labels: [String], reversed: Bool) -> [Contribution] {
        let ordered = labels.flatMap { fromFile[$0] ?? [] }
        return reversed ? fromDocument + ordered : ordered + fromDocument
    }

    mutating func start() {
        self = DocumentHook()
        phase = .running
    }
}

extension EngineJob {
    // lthooks compiles registered hook bodies through the current exp_not:V.
    // Baren's direct hook storage cannot reproduce a replaced compiler helper.
    func checkHookCompilationValueProtection() throws {
        guard try hasKernelMeaning(controlToken("exp_not:V"), named: "exp_not:V") else {
            throw fail("Hook initialization with a redefined \\exp_not:V is unsupported")
        }
    }

    func normalizedHookName(_ name: String) -> String {
        var value = name[...]
        while value.first == " " { value.removeFirst() }
        while value.last == " " { value.removeLast() }
        if value == "." { return loader.hookLabel ?? "top-level" }
        if value.hasPrefix("./") { return (loader.hookLabel ?? "top-level") + "/" + value.dropFirst(2) }
        return String(value)
    }

    func hookNameArgument(normalized: Bool = true) throws -> String {
        try hookNameText(argument(), normalized: normalized)
    }

    func hookNameText(_ tokens: [TeXToken], normalized: Bool = true) throws -> String {
        var name = ""
        for token in try expandList(tokens) {
            guard let literal = token.symbol.literal else { throw fail("Invalid token in hook name: " + token.symbol.notation) }
            name += literal
        }
        let value = normalized ? normalizedHookName(name) : name
        guard !normalized || !value.isEmpty else { throw fail("Hook name cannot be empty") }
        return value
    }

    // geometry can run its real PDF page-size callback even while the rest of
    // the format uses DVI macros. Preserve every explicit driver selection.
    func selectGeometryOutputDriver() {
        if usesPDFTeXFormatPaper, loader.loaded["geometry.sty"] != nil,
           sameMeaning(controlToken("Gm@driver"), controlToken("@empty")),
           let driver = getMeaning(controlToken("Gm@pdftex")) {
            assign(.control("Gm@driver"), driver, global: false)
        }
    }

    private var requestsDVIStockDriver: Bool {
        let options: Set<String> = ["dvips", "xdvi", "oztex"]
        return !(loader.loaded["graphics.sty"] ?? []).isDisjoint(with: options) ||
            loader.globalOptions.contains { options.contains($0.key) }
    }

    // The standard profile internally selects DVI-mode graphics. Capture
    // the primitive tokens for each paired operation separately at load.
    // The driver's raw PostScript hook must not enable transformations.
    private var usesImplicitDVIPSTransforms: Bool {
        let name = "dvips.def"
        guard engineProfile == .standard, !requestsDVIStockDriver,
              case .macro(let driver)? = getMeaning(controlToken("Gin@driver")),
              driver.prefix.isEmpty, driver.delimiters.isEmpty, driver.optionalFirst == nil,
              driver.documentArguments == nil, !driver.isLong, !driver.isOuter, !driver.isProtected,
              driver.body.count == name.utf8.count else { return false }
        return zip(driver.body, name.unicodeScalars).allSatisfy { token, scalar in
            !token.protected && !token.frozenRelax &&
            token.symbol == .character(scalar, scalar == "." ? 12 : 11)
        }
    }

    func captureGraphicsTransforms() {
        loader.graphicsRotation = nil
        loader.graphicsScale = nil
        guard usesImplicitDVIPSTransforms else { return }
        func origin(_ name: String) -> SourcePoint? {
            guard case .macro(let macro)? = getMeaning(controlToken(name)),
                  macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
                  macro.documentArguments == nil, !macro.isOuter, !macro.isProtected,
                  let first = macro.body.first, first.symbol == .control("special"),
                  !first.protected, !first.frozenRelax,
                  first.point.file == "dvips.def" else { return nil }
            return first.point
        }
        if let start = origin("Grot@start"), let end = origin("Grot@end"), start != end {
            loader.graphicsRotation = (start, end)
        }
        if let start = origin("Gscale@start"), let end = origin("Gscale@end"), start != end {
            loader.graphicsScale = (start, end)
        }
    }

    func allowsGraphicsTransform(_ operation: GraphicsTransformSpecial) -> Bool {
        if engineProfile == .dvi { return true }
        guard usesImplicitDVIPSTransforms else { return false }
        switch operation.body {
        case .begin: return operation.source == loader.graphicsRotation?.start
        case .end: return operation.source == loader.graphicsRotation?.end
        case .beginScale: return operation.source == loader.graphicsScale?.start
        case .endScale: return operation.source == loader.graphicsScale?.end
        case .pdfSave, .matrix, .scaleMatrix, .imageMatrix: return false
        }
    }

    // The graphics driver also computes stock in a begin-document callback.
    // Our DVI-format macros select dvips.def by default. Its conditional stock
    // calculation corresponds to the one in pdftex.def at normal magnification.
    func applyPDFStockDriver(_ material: [TeXToken], at source: SourcePoint) throws -> Bool {
        let driver = source.file.split(separator: "/").last
        guard usesPDFTeXFormatPaper, document, beginningDocument,
              driver == "geometry.sty" || driver == "dvips.def" else { return false }
        let paper = try readDVIPaper(material, expected: nil, allowLandscape: driver == "geometry.sty")
        if driver == "dvips.def" {
            guard engineProfile != .pdfTeX else { return false }
            // An author who explicitly selected dvips asked for DVI specials;
            // pdfTeX ignores that stock declaration when writing a physical PDF.
            if requestsDVIStockDriver { return true }
        }
        if driver == "dvips.def", let width = paper?.width, let height = paper?.height {
            try setDimension("pdfpagewidth", width, global: false)
            try setDimension("pdfpageheight", height, global: false)
        }
        return true
    }

    func validateFirstPageDVI(width: Int64, height: Int64) throws {
        let material = firstPageDVIMaterial
        firstPageDVIMaterial.removeAll()
        let useIndependentStock = (usesPDFTeXFormatPaper && readerPageFrame == nil) || engineProfile == .dvi
        firstPageDVIPaper = try readDVIPaper(material, expected: useIndependentStock ? nil : (width, height))
    }

    private func readDVIPaper(_ material: [TeXToken], expected: (width: Int64, height: Int64)?,
                              allowLandscape: Bool = false) throws -> PDFMediaRegisters? {
        var selected: PDFMediaRegisters?
        try scanArgument(material) {
            let outerGroups = saved.count, outerConditions = conditions.count
            while let token = try nextExpanded(ordinaryExecution: true) {
                if token.symbol.category == 10 || primitiveName(token) == "relax" { continue }
                // dvips.def selects stock or paper dimensions inside a group.
                // Only balanced groups and the metadata special may execute here.
                if primitiveName(token) == "begingroup" {
                    guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
                    beginGroup(.semiSimple, semi: true)
                    continue
                }
                if primitiveName(token) == "endgroup" {
                    guard saved.count > outerGroups else { throw fail("Unexpected DVI end group") }
                    state = saved.removeLast()
                    groups.removeLast()
                    continue
                }
                guard primitiveName(token) == "special" else {
                    throw EngineDiagnostic(point: token.point, reason: "Unsupported first-page DVI material")
                }
                let declaration = try textArg()
                if allowLandscape && declaration == "! /landplus90 true store" {
                    // geometry's dvips landscape switch rotates PostScript coordinates.
                    // In PDF/SVG coordinates the paper dimensions already include this rotation.
                    continue
                }
                guard let paper = try dviPaperSpecial(declaration, at: token.point) else {
                    throw EngineDiagnostic(point: token.point, reason: "Unsupported first-page DVI special: " + declaration)
                }
                let w = paper.widthSP, h = paper.heightSP
                if let expected {
                    let fromManuscript = manuscriptPaperBeforeReaderFrame.map { $0.width == w && $0.height == h } ?? false
                    guard (w == expected.width && h == expected.height) || fromManuscript else {
                        throw EngineDiagnostic(point: token.point, reason: "DVI papersize differs from the first page's physical sheet")
                    }
                }
                selected = PDFMediaRegisters(width: w, height: h)
            }
            guard saved.count == outerGroups, conditions.count == outerConditions else {
                throw fail("Unbalanced first-page DVI material")
            }
        }
        return selected
    }

    func addToNamedHook(usesArguments: Bool) throws {
        let hook = try hookNameArgument()
        let requested = try option().map { try hookNameText($0) }
        let label: String?
        if let requested { label = requested == "top-level" ? nil : requested }
        else { label = loader.hookLabel }
        let code = try argument()
        try addHookCode(hook, label: label, code: code, usesArguments: usesArguments)
    }

    func addExplHookCode(usesArguments: Bool) throws {
        let hook = try hookNameArgument()
        let label = try hookNameArgument()
        let code = try argument()
        try addHookCode(hook, label: label == "top-level" ? nil : label,
                        code: code, usesArguments: usesArguments)
    }

    private func addHookCode(_ hook: String, label: String?, code: [TeXToken], usesArguments: Bool) throws {
        guard label != nil || loader.hookLabel == nil else {
            throw fail("LaTeX Error: A class or package cannot use the top-level hook label")
        }
        if usesArguments {
            if let count = namedHooks[hook]?.argumentCount {
                guard count > 0 else { throw fail("LaTeX Error: Hook '" + hook + "' has no arguments") }
                try validateBody(code, parameters: count)
            }
            guard hook != "begindocument", hook != "enddocument", namedHooks[hook]?.phase != .completed else {
                throw fail("LaTeX Error: Hook '" + hook + "' cannot supply arguments")
            }
        }
        // Before document initialization the original defers compilation, so
        // a temporary preamble redefinition may still be restored safely.
        if documentInitializationStarted && hook == "shipout/firstpage" {
            try checkHookCompilationValueProtection()
        }
        hookOrderingCache.removeValue(forKey: hook)
        switch hook {
        case "begindocument": try registerDocumentHook(.begin, tokens: code, file: label)
        case "enddocument": try registerDocumentHook(.end, tokens: code, file: label)
        default:
            if namedHooks[hook]?.phase == .completed { try push(code) }
            else { namedHooks[hook, default: DocumentHook()].add(code, file: label, usesArguments: usesArguments) }
        }
    }

    func removeHookCode(expl: Bool) throws {
        let hook = try hookNameArgument()
        let label: String
        if expl { label = try hookNameArgument() }
        else { label = try option().map { try hookNameText($0) } ?? loader.hookLabel ?? "top-level" }
        let removed: Bool
        switch hook {
        case "begindocument": removed = documentHooks[.begin, default: DocumentHook()].remove(label: label)
        case "enddocument": removed = documentHooks[.end, default: DocumentHook()].remove(label: label)
        default: removed = namedHooks[hook]?.remove(label: label) ?? false
        }
        if removed { hookOrderingCache.removeValue(forKey: hook) }
        // Document hooks keep next-use code separately from their permanent
        // contributions. Removing every label must clear both stores.
        if label == "*", hook == "begindocument" || hook == "enddocument" {
            namedHooks[hook]?.nextContributions.removeAll()
        }
        if !removed {
            try recordTranscript("LaTeX hooks Warning: Cannot remove label '" + label + "' from hook '" + hook + "'")
        }
    }

    private func isUsableHook(_ hook: String) -> Bool {
        if namedHooks[hook]?.declaredReversed != nil || namedHooks[hook]?.phase == .completed { return true }
        if ["begindocument", "begindocument/before", "begindocument/end", "enddocument",
            "enddocument/afterlastpage", "enddocument/afteraux", "enddocument/info", "enddocument/end"].contains(hook) { return true }
        if ["rmfamily", "sffamily", "ttfamily", "normalfont"].contains(hook) { return true }
        let parts = hook.split(separator: "/", omittingEmptySubsequences: false)
        guard let family = parts.first else { return false }
        if parts.count == 2 {
            if ["class", "package", "file"].contains(family) { return ["before", "after"].contains(parts[1]) }
            if family == "include" { return ["before", "end", "after", "excluded"].contains(parts[1]) }
            return false
        }
        guard parts.count >= 3 else { return false }
        switch family {
        case "class", "package", "file", "cmd": return ["before", "after"].contains(parts[2])
        case "env": return ["before", "begin", "end", "after"].contains(parts[2])
        case "include": return ["before", "end", "after", "excluded"].contains(parts[2])
        default: return false
        }
    }

    func addToNextNamedHook(usesArguments: Bool) throws {
        let hook = try hookNameArgument()
        let code = try argument()
        if usesArguments && (hook == "begindocument" || hook == "enddocument") {
            throw fail("LaTeX Error: Hook '" + hook + "' has no arguments")
        }
        if usesArguments, let count = namedHooks[hook]?.argumentCount {
            guard count > 0 else { throw fail("LaTeX Error: Hook '" + hook + "' has no arguments") }
            try validateBody(code, parameters: count)
        }
        namedHooks[hook, default: DocumentHook()].nextContributions.append(.init(tokens: code, usesArguments: usesArguments))
    }

    func clearNextNamedHook() throws {
        let hook = try hookNameArgument()
        namedHooks[hook]?.nextContributions.removeAll()
    }

    private func nextHookInvocation(_ hook: String, arguments: [[TeXToken]]) -> [TeXToken] {
        [controlToken("baren@usenexthook")] + braceKeyArgument(symbolList(hook, point))
            + braceKeyArgument(symbolList(String(arguments.count), point)) + arguments.flatMap(braceKeyArgument)
    }

    func useNextNamedHook() throws {
        let hook = try textArg()
        let count = try hookArgumentCount(argument())
        let arguments = try (0..<count).map { _ in try argument() }
        guard let registered = namedHooks[hook] else { return }
        // Merely storing next code does not declare an arbitrary hook. It
        // remains available when NewHook later makes that hook usable.
        guard isUsableHook(hook) else { return }
        if isPackingRunningHead && !registered.nextContributions.isEmpty {
            throw fail("An effectful hook inside a running head is unsupported: " + hook)
        }
        if !registered.nextContributions.isEmpty && state.globalDefinitions != 0 {
            throw fail("Nonzero globaldefs is unsupported while consuming next-use hook code")
        }
        namedHooks[hook]?.nextContributions.removeAll()
        var tokens: [TeXToken] = []
        for contribution in registered.nextContributions {
            let code = contribution.usesArguments
                ? try replacingParameters(in: contribution.tokens, arguments: arguments) : contribution.tokens
            guard tokens.count + code.count <= 250_000 else { throw fail("Next hook invocation is too large") }
            tokens += code
        }
        try push(tokens)
    }

    func hookArgumentCount(_ tokens: [TeXToken]) throws -> Int {
        let count = try scanArgument(tokens) { try integerExpression(deferBranchAt: nil) }
        guard (0...9).contains(count) else { throw fail("A hook accepts between zero and nine arguments") }
        return count
    }

    func declareNamedHook(reversed: Bool, withArguments: Bool) throws {
        let hook = try hookNameArgument()
        let count = withArguments ? try hookArgumentCount(argument()) : 0
        let parts = hook.split(separator: "/")
        let builtInInclude = parts.count == 2 && parts[0] == "include" && ["before", "end", "after", "excluded"].contains(parts[1])
        guard namedHooks[hook]?.declaredReversed == nil, !builtInInclude else {
            throw fail("LaTeX Error: Hook '" + hook + "' has already been declared")
        }
        var pending = namedHooks[hook] ?? DocumentHook()
        for entry in pending.contributions(labels: pending.names, reversed: false) + pending.nextContributions where entry.usesArguments {
            try validateBody(entry.tokens, parameters: count)
        }
        pending.declaredReversed = reversed
        pending.argumentCount = count
        namedHooks[hook] = pending
        hookOrderingCache.removeValue(forKey: hook)
    }

    private func registeredContributions(_ hook: String, once: Bool) throws -> [DocumentHook.Contribution] {
        guard let registered = namedHooks[hook], once || isUsableHook(hook) else { return [] }
        func ordered(_ reversed: Bool) throws -> [DocumentHook.Contribution] {
            let labels = try orderedLabels(registered.names, for: hook, reversed: reversed)
            return registered.contributions(labels: labels, reversed: reversed)
        }
        if let reversed = registered.declaredReversed { return try ordered(reversed) }
        let parts = hook.split(separator: "/", omittingEmptySubsequences: false)
        if parts.first == "include", parts.count >= 3 {
            // LaTeX's generic hook parser tests the third path component.
            // A subdirectory in an include name can therefore make the hook
            // require an explicit declaration before any stored code runs.
            switch parts[2] {
            case "before", "excluded": return try ordered(false)
            case "end", "after": return try ordered(true)
            default: return []
            }
        }
        let reversed = parts.last == "after" && ["class", "package", "env", "file", "include", "cmd"].contains(parts.first ?? "")
            || parts.first == "include" && parts.last == "end"
        return try ordered(reversed)
    }

    func hookInvocation(_ name: String, once: Bool = false) -> [TeXToken] {
        [controlToken(once ? "UseOneTimeHook" : "UseHook")] + braceKeyArgument(symbolList(name, point))
    }

    func useNamedHookOnce(_ hook: String) throws { try useNamedHook(hook, once: true) }

    func useNamedHook(_ hook: String, fallbackCount: [TeXToken]? = nil, once: Bool = false,
                      compilation: DocumentHook.Compilation = .automatic) throws {
        if compilation == .automatic, hook == "file/after", !once, fallbackCount == nil,
           !documentInitializationStarted, afterAssignmentToken != nil {
            // The generic hook is declared even when empty. Replay the
            // observable preamble assignments before resolving its code.
            // Without labels the kernel compiles a reference to live top-level
            // and next code. Otherwise it copies labels *after* the first let.
            let labelled = !(namedHooks[hook]?.names.isEmpty ?? true)
            let setup = labelled ? [controlToken("baren@reversefilehook")] : []
            let run = controlToken(labelled ? "baren@runfileafter" : "baren@runtoplevelfileafter")
            try push([controlToken("baren@compilefileafter")] + braceKeyArgument(setup) + [run])
            return
        }
        if once && namedHooks[hook]?.phase == .completed { return }
        // A declared hook itself reads its arguments. LaTeX uses the count
        // supplied at the call site to discard arguments for a missing hook.
        let count = try namedHooks[hook]?.argumentCount ?? fallbackCount.map(hookArgumentCount) ?? 0
        let arguments = try (0..<count).map { _ in try argument() }
        var tokens: [TeXToken] = []
        if !once && (hook == "begindocument" || hook == "enddocument") {
            let kind: DocumentHookKind = hook == "begindocument" ? .begin : .end
            if let registered = documentHooks[kind], registered.phase == .pending { tokens = try orderedDocumentTokens(registered, name: hook) }
        } else if fallbackCount == nil || namedHooks[hook]?.argumentCount != nil {
            let contributions = compilation == .topLevelOnly
                ? namedHooks[hook]?.contributions(labels: [], reversed: true) ?? []
                : try registeredContributions(hook, once: once)
            for contribution in contributions {
                let code = contribution.usesArguments
                    ? try replacingParameters(in: contribution.tokens, arguments: arguments) : contribution.tokens
                guard tokens.count + code.count <= 250_000 else { throw fail("Hook invocation is too large") }
                tokens += code
            }
        }
        if isPackingRunningHead && (once || !tokens.isEmpty) {
            throw fail("An effectful hook inside a running head is unsupported: " + hook)
        }
        if once {
            var finished = DocumentHook(reversed: namedHooks[hook]?.declaredReversed,
                                        argumentCount: namedHooks[hook]?.argumentCount)
            finished.phase = .completed
            finished.nextContributions = namedHooks[hook]?.nextContributions ?? []
            namedHooks[hook] = finished
        }
        // Resolve the next-code queue after permanent code has run. Permanent
        // contributions may add or clear it for this very invocation.
        tokens += nextHookInvocation(hook, arguments: arguments)
        try push(tokens)
    }

    func registerDocumentHook(_ kind: DocumentHookKind) throws {
        if kind == .begin && documentHooks[kind]?.phase == .completed {
            throw fail("AtBeginDocument can be used only in the preamble")
        }
        try registerDocumentHook(kind, tokens: argument(), file: loader.hookLabel)
    }

    private func registerDocumentHook(_ kind: DocumentHookKind, tokens: [TeXToken], file: String?) throws {
        hookOrderingCache.removeValue(forKey: kind == .begin ? "begindocument" : "enddocument")
        switch documentHooks[kind, default: DocumentHook()].phase {
        case .pending:
            documentHooks[kind, default: DocumentHook()].add(tokens, file: file)
        case .running, .completed:
            try push(tokens)
        }
    }

    private func orderedDocumentTokens(_ registered: DocumentHook, name: String) throws -> [TeXToken] {
        let labels = try orderedLabels(registered.names, for: name, reversed: false)
        return registered.contributions(labels: labels, reversed: false).flatMap(\.tokens)
    }

    func startDocumentHook(_ kind: DocumentHookKind) throws {
        guard documentHooks[kind, default: DocumentHook()].phase == .pending else {
            throw fail("Recursive document hook")
        }
        var tokens = try orderedDocumentTokens(documentHooks[kind, default: DocumentHook()],
                                               name: kind == .begin ? "begindocument" : "enddocument")
        tokens += nextHookInvocation(kind == .begin ? "begindocument" : "enddocument", arguments: [])
        documentHooks[kind, default: DocumentHook()].start()
        if kind == .end && (!tokens.isEmpty || hasPendingRunIn) {
            // LaTeX runs its end hook before the clearpage that finishes any
            // run-in title still waiting for its first body paragraph.
            tokens += [controlToken("if@noskipsec"), controlToken("leavevmode"),
                       controlToken("global"), controlToken("@noskipsecfalse"), controlToken("fi")]
        }
        if kind == .end {
            // A class can scan past the hook with a delimited argument and
            // replay the check, page flush and auxiliary group separately.
            // TeX scans those delimiters without expanding a continuation.
            let name = "document".unicodeScalars.map { TeXToken(symbol: .character($0, 11), point: point) }
            tokens.append(controlToken("@checkend"))
            tokens += braceKeyArgument(name)
            tokens += ["clearpage", "baren@afterlastpage", "begingroup", "baren@afteraux",
                       "baren@endinfo", "endgroup", "baren@afterend"].map(controlToken)
        }
        if tokens.isEmpty {
            guard frames.count < 512 else { throw fail("Document hook nesting limit exceeded") }
            frames.append(TeXFrame([]))
        } else {
            try push(tokens)
            frames.last?.endsOptionBody = true
        }
        frames.last?.completesDocumentHook = kind
    }

    func finishDocumentHook(_ kind: DocumentHookKind) throws {
        if kind == .end { try finishCustomOutput(at: point) }
        documentHooks[kind, default: DocumentHook()].phase = .completed
        if kind == .begin {
            for symbol in preambleOnly { assign(symbol, .alias(.control("baren@notpreamble")), global: true) }
            preambleOnly.removeAll()
        } else {
            document = false
            done = true
        }
    }
}
