// The traditional LaTeX2e class/package option protocol. A file owns its
// requested options until its input frame ends. Handlers are live TeX macros.
struct LaTeXOption {
    let key: String
    let tokens: [TeXToken]
}

final class LaTeXFileOptions {
    let name: String
    let ext: String
    var options: [LaTeXOption]
    let minimum: String?
    var processing = false
    var baseClassLoaded = false
    var requestedIdentity: String?
    var rollbackCandidate: String?
    var rollbackSelected = false
    var startedEndHook = false
    var hookFamily: String { ext == "cls" ? "class" : "package" }
    var endHookName: String { basename + "." + ext + "-h@@k" }
    // A package may override the kernel's current name, path or extension
    // before requiring a dependency. Restore that live, expanded identity,
    // independently of the physical file owning the option list.
    var previousName: [TeXToken] = []
    var previousExtension: [TeXToken] = []
    var previousPath: [TeXToken] = []
    var previousFilenameStack: [TeXToken] = []
    var previousPathStack: [TeXToken] = []

    init(name: String, ext: String, options: [LaTeXOption], minimum: String?) {
        self.name = name
        self.ext = ext
        self.options = options
        self.minimum = minimum
    }
    var filename: String { name + "." + ext }
    var basename: String { name.split(separator: "/").last.map(String.init) ?? name }
    // LaTeX identifies a loaded class/package by basename and extension.
    // The directory remains part of the lookup path, not the option/version key.
    var identity: String { Self.identity(name: name, ext: ext) }
    var path: String { String(name.dropLast(basename.count)) }

    static func identity(name: String, ext: String) -> String {
        (name.split(separator: "/").last.map(String.init) ?? name) + "." + ext
    }
}

// Advance one callback only after TeX finishes executing its predecessor.
// This preserves handler changes, dependency restrictions and the order of
// diagnostics, including calls to ExecuteOptions inside a handler.
final class LaTeXOptionExecution {
    enum Step { case defaultOption, declaration, global, local, key }
    let file: LaTeXFileOptions
    let steps: [(LaTeXOption,Step)]
    let restore: TeXMeaning?
    let processing: Bool
    var next = 0
    var retire: String?
    var module: String?
    var reload = false
    var registeredEndHook = false

    init(_ file: LaTeXFileOptions, _ steps: [(LaTeXOption,Step)], restore: TeXMeaning?, processing: Bool) {
        self.file = file
        self.steps = steps
        self.restore = restore
        self.processing = processing
    }
}

struct LaTeXLoader {
    // Comparison baseline for NeedsTeXFormat in this subset (TeX Live 2024).
    // A request for a later release issues a warning, as in the kernel.
    static let referenceRelease = "2024-11-01"
    var stack: [LaTeXFileOptions] = []
    // A logical filename changes the hook label but owns no file options.
    // Nested packages temporarily take precedence over that label.
    var filenameContexts: [(depth: Int, label: String, syntax: Bool)] = []
    var pendingFiles: [(file: LaTeXFileOptions, depth: Int)] = []
    var returningFiles: [Int] = []
    // A package has an outer request and an inner physical input. A
    // conditional input has just the latter. Both share the kernel sequence.
    struct FileContext {
        let caller: [[TeXToken]]
        let previousStack: TeXMeaning
        let activeStack: TeXMeaning
    }
    var fileContexts: [FileContext] = []
    var physicalInputs: [[[TeXToken]]] = []
    var hookLabel: String? {
        if let file = filenameContexts.last, file.depth == stack.count { return file.label }
        return stack.last?.basename
    }
    var keyProcessingDepth = 0
    var optionModules: [String: String] = [:]
    var globalOptions: [LaTeXOption] = []
    var passed: [String: [LaTeXOption]] = [:]
    var loaded: [String: Set<String>] = [:]
    var versions: [String: String] = [:]
    var graphicsRotation: (start: SourcePoint, end: SourcePoint)?
    var graphicsScale: (start: SourcePoint, end: SourcePoint)?
}

extension EngineJob {
    func setTokenMacro(_ name: String, _ tokens: [TeXToken], global: Bool = false) {
        let macro = TeXMacro(prefix: [], delimiters: [], body: tokens, optionalFirst: nil)
        assign(.control(name), .macro(macro), global: global)
    }

    func takeStar(matchingMeaning: Bool = false) throws -> Bool {
        var token = try raw(stopAtLoaderEnd: true)
        while token?.symbol.category == 10 { token = try raw(stopAtLoaderEnd: true) }
        guard let token else { return false }
        let star = TeXToken(symbol: .character("*", 12), point: point)
        if matchingMeaning {
            // The kernel tests the star with ifx, so a let alias also matches.
            // Its space-skipping macro, however, has a literal-space delimiter:
            // an alias of a space must not silently become ordinary whitespace.
            let space = TeXToken(symbol: .character(" ", 10), point: point)
            if sameMeaning(token, space) {
                throw fail("An option whitespace alias does not match the literal space delimiter")
            }
            if sameMeaning(token, star) { return true }
        } else if token.symbol == star.symbol { return true }
        try push([token])
        return false
    }

    private func rawOptionList(_ input: [TeXToken]) -> [[TeXToken]] {
        splitKeys(input, on: ",").filter { !$0.isEmpty }.map(keyValue)
    }

    private func optionList(_ input: [TeXToken]) throws -> [LaTeXOption] {
        var options: [LaTeXOption] = []
        var current: [TeXToken] = []
        func finish() throws {
            if !current.isEmpty {
                options.append(LaTeXOption(key: try spellTokens(current), tokens: current))
                current.removeAll(keepingCapacity: true)
            }
        }
        // The legacy option record uses protected@edef; key processing also
        // retains an independent copy of the original unexpanded input.
        let protect = TeXSymbol.control("protect")
        let old = state.definitions[protect]
        state.definitions[protect] = state.definitions[.control("@unexpandable@protect")]
        defer { state.definitions[protect] = old }
        var depth = 0
        for token in try expandList(input, use: .diagnostic) {
            let category = token.symbol.category
            if depth == 0 && category == 10 { continue }
            if depth == 0 && token.symbol == .character(",", 12) { try finish(); continue }
            if category == 1 { depth += 1 }
            if category == 2 { depth -= 1 }
            guard depth >= 0 else { throw EngineDiagnostic(point: token.point, reason: "Unbalanced class or package option") }
            current.append(token)
        }
        guard depth == 0 else { throw fail("Unbalanced group in class or package options") }
        try finish()
        return options
    }

    func ifFileWith(_ command: String) throws {
        let name = try filenameArgument()
        let requested = try optionList(argument())
        let yes = try argument(), no = try argument()
        let loaded = try recordedFileOptions(name + (command == "@ifclasswith" ? ".cls" : ".sty"))
        try push(requested.allSatisfy { loaded.contains($0.key) } ? yes : no)
    }

    private func recordedFileOptions(_ key: String) throws -> Set<String> {
        let record = controlToken("opt@" + key)
        guard isDefined(record.symbol), primitiveName(record) != "relax" else { return [] }
        return Set(try optionList([record]).map(\.key))
    }

    private func literalTokens(_ text: String) -> [TeXToken] {
        text.unicodeScalars.map { TeXToken(symbol: .character($0,baseCategory($0) == 11 ? 11 : 12), point: point) }
    }

    private func bracket(_ tokens: [TeXToken], _ left: TeXSymbol, _ right: TeXSymbol) -> [TeXToken] {
        [TeXToken(symbol: left, point: point)] + tokens + [TeXToken(symbol: right, point: point)]
    }

    // Legacy packages such as geometry process the ordered, expanded list
    // themselves. The membership set used for clash detection discards both
    // order and duplicate keys, which must remain visible through \@ptionlist.
    private func exposeOptions(_ options: [LaTeXOption], as name: String, appending: Bool = false) throws {
        let comma = TeXToken(symbol: .character(",", 12), point: point)
        var tokens: [TeXToken] = []
        if appending, case let .macro(previous)? = getMeaning(controlToken(name)) {
            tokens = try previous.body.tokens(in: self)
            // @pass@ptions inserts this comma even when the new list is empty.
            // It remains observable through @ptionlist, though dispatch skips it.
            tokens.append(comma)
        }
        for (index, option) in options.enumerated() {
            if index > 0 { tokens.append(comma) }
            tokens += option.tokens
        }
        setTokenMacro(name, tokens, global: true)
    }

    // The kernel keeps opt@ (the legacy protected expansion) and @raw@opt@
    // independently. A raw record preserves spaces, groups and empty fields.
    // In both @pass@ptions and the key-handler reload path, expandafter
    // expands just the first token of the newly supplied list once.
    private func exposeRawOptions(_ input: [TeXToken], for key: String, appending: Bool) throws {
        let name = "@raw@opt@" + key
        var tokens = input
        if let first = input.first, first.symbol.category == nil {
            let expand = controlToken("expandafter")
            guard isOriginalPrimitive(expand) else { throw fail("Changed expandafter in raw file options") }
            let list = [expand] + bracket(input, .character("{", 1), .character("}", 2))
            tokens = try scanArgument(list) { try generalText() }
        }
        guard tokens.count <= 250_000 else { throw fail("Raw file option list is too large") }
        let record = controlToken(name)
        if appending, isDefined(record.symbol), primitiveName(record) != "relax" {
            guard case let .macro(previous)? = getMeaning(record),
                  previous.prefix.isEmpty, previous.delimiters.isEmpty,
                  previous.optionalFirst == nil, previous.documentArguments == nil else {
                throw fail("Unsupported raw option record for " + key)
            }
            let size = previous.body.count + 1 + tokens.count
            guard size <= 250_000 else { throw fail("Raw file option list is too large") }
            allocated += size
            guard allocated <= 5_000_000 else { throw fail("TeX expansion limit exceeded") }
            try JobDeadline.check()
            tokens = try previous.body.tokens(in: self) + [TeXToken(symbol: .character(",", 12), point: point)] + tokens
        }
        setTokenMacro(name, tokens, global: true)
    }

    // Like LaTeX's filename hook, scan the three undelimited arguments
    // *after* leaving expl3 syntax. Reinsert the original definition so a
    // package's \def and \edef keep their distinct expansion semantics.
    func pushFilename() throws {
        let syntax = state.explSyntax != nil
        setExplSyntax(false)
        let command = try argument(allowParagraph: false)
        let target = try argument(allowParagraph: false)
        let value = try argument(allowParagraph: false)
        let name = try hookNameText(value, normalized: false)
        loader.filenameContexts.append((loader.stack.count, name, syntax))
        setTokenMacro("g_file_curr_name_str",
            symbolList(name, point, rawUTF8: engineProfile.usesPDFTeXPrimitives), global: true)
        try push(command + target + braceKeyArgument(value))
    }

    func popFilename() throws {
        guard let saved = loader.filenameContexts.last, saved.depth == loader.stack.count else {
            throw fail("Unmatched LaTeX filename pop")
        }
        loader.filenameContexts.removeLast()
        setExplSyntax(saved.syntax)
    }

    private func restoreFilename(_ file: LaTeXFileOptions) {
        setTokenMacro("@currname", file.previousName)
        setTokenMacro("@currext", file.previousExtension)
        setTokenMacro("@currpath", file.previousPath)
        setTokenMacro("@currnamestack", file.previousFilenameStack)
        setTokenMacro("@kernel@currpathstack", file.previousPathStack)
    }

    // LaTeX retires its preamble commands after the begindocument hook, not
    // when document layout starts. Packages may load dependencies in that hook.
    var canUsePreambleCommands: Bool {
        !document || documentHooks[.begin]?.phase == .running
    }

    private func substitutedName(_ name: String, ext: String) -> String {
        if ext == "sty", name == "atbegshi", engineProfile == .dvi || engineProfile == .standard {
            return "atbegshi-ltx"
        }
        return name
    }

    func classOrPackage(_ command: String) throws {
        guard canUsePreambleCommands, saved.isEmpty else { throw fail("Class and package loading requires the top-level preamble") }
        let outer = loader.stack.last
        let dispatcher = controlToken("@fileswith@pti@ns")
        if try hasKernelMeaning(dispatcher, named: "@badrequireerror") {
            throw fail("RequirePackage or LoadClass in Options Section")
        }
        guard try hasKernelMeaning(dispatcher, named: "@fileswith@pti@ns") else {
            throw fail("Unsupported class/package option dispatcher redefinition")
        }
        let isClass = command == "documentclass" || command.hasPrefix("LoadClass")
        let ext = isClass ? "cls" : "sty"
        let inherited = command.hasSuffix("WithOptions")
        if command.hasPrefix("LoadClass") {
            guard let outer, outer.ext == "cls" else { throw fail("LoadClass requires a class file") }
            guard !outer.baseClassLoaded else { throw fail("A class may load only one base class") }
            outer.baseClassLoaded = true
        }
        if command == "documentclass" {
            guard !preamble, !document else { throw fail("Duplicate documentclass") }
            preamble = true
        }
        let rawOptions = inherited ? [] : try option() ?? []
        let requested = try optionList(rawOptions)
        let input = try filenameArgument()
        let names = input.split(separator: ",", omittingEmptySubsequences: false)
            .map { trimTeXWhitespace($0, includeNewlines: false) }
        guard !names.isEmpty, names.allSatisfy({ !$0.isEmpty }), !isClass || names.count == 1 else { throw fail("Invalid class or package name") }
        if inherited {
            // The kernel assigns the option record for the literal argument,
            // then calls the ordinary loader with *empty* explicit options.
            // For a comma list this record is not the key of any member.
            let key = input + "." + ext
            let copied = outer?.options ?? []
            try exposeOptions(copied, as: "opt@" + key)
            let inherited = outer.flatMap { getMeaning(controlToken("@raw@opt@" + $0.identity)) }
            assign(.control("@raw@opt@" + key), inherited ?? .alias(.control("relax")), global: false)
            if key == LaTeXFileOptions.identity(name: input, ext: ext) {
                if loader.loaded[key] != nil { loader.loaded[key] = Set(copied.map(\.key)) }
                else {
                    loader.passed[key] = copied
                }
            }
        }
        let dateTokens = try option()
        let minimum = try dateTokens.map { try textValue($0) }
        if command == "documentclass" {
            loader.globalOptions = requested
            try exposeOptions(requested, as: "@classoptionslist")
            // The kernel's gdef retains the original optional argument, before
            // space removal and expansion used for option dispatch. Packages
            // such as Babel inspect its braces and live macro tokens directly.
            setTokenMacro("@raw@classoptionslist", rawOptions, global: true)
        }
        if names.count > 1 {
            // Defer the remaining calls: the first file may itself load another
            // member of this list, including with a different set of options.
            var later = [TeXToken(symbol: .control("RequirePackage"), point: point)]
            if !inherited && !rawOptions.isEmpty { later += bracket(rawOptions, .character("[",12), .character("]",12)) }
            later += bracket(literalTokens(names.dropFirst().joined(separator: ",")), .character("{",1), .character("}",2))
            if let dateTokens { later += bracket(dateTokens, .character("[",12), .character("]",12)) }
            try push(later)
        }
        // The pinned kernel substitutes the package before it opens a file.
        // Only a load initiated via the old name publishes the extra version
        // record. A later request for that name must not load a second copy.
        let actual = substitutedName(names[0], ext: ext)
        let substitute = actual != names[0]
        let key = LaTeXFileOptions.identity(name: actual, ext: ext)
        if let existing = loader.loaded[key] {
            if let module = loader.optionModules[key] {
                let file = LaTeXFileOptions(name: actual, ext: ext, options: requested, minimum: minimum)
                try exposeOptions(requested, as: "opt@" + key)
                try exposeRawOptions(rawOptions, for: key, appending: false)
                loader.loaded[key] = Set(requested.map(\.key))
                try enterFileContext(file, reload: true)
                try enqueueKeyOptions(file, module: module, reload: true)
                return
            }
            // The old option record is a snapshot, just like a full-path
            // alias. A later update under the real filename does not change it.
            let prior = substitute ? try recordedFileOptions(names[0] + "." + ext) : existing
            guard requested.allSatisfy({ prior.contains($0.key) }) else { throw fail("Option clash for " + key) }
            try checkVersion(key, minimum: minimum)
            return
        }
        // A class may supply a package's complete implementation and register
        // its version without opening a separate .sty file (e.g. amsart's
        // amsthm definitions). The public format record is authoritative for
        // this case; do not open the package again or cache a local marker.
        let registeredVersion = controlToken("ver@" + key)
        if isDefined(registeredVersion.symbol), primitiveName(registeredVersion) != "relax" {
            let existing = try recordedFileOptions(key)
            guard requested.allSatisfy({ existing.contains($0.key) }) else { throw fail("Option clash for " + key) }
            if let minimum, !minimum.isEmpty, !minimum.hasPrefix("=") {
                try checkVersion(key, minimum: minimum, declared: textValue([registeredVersion]))
            }
            return
        }
        let alias = substitute ? names[0] + "." + ext : nil
        if let alias {
            let passed = loader.passed.removeValue(forKey: alias) ?? []
            loader.passed[key, default: []] += passed
            if !passed.isEmpty { try exposeOptions(passed, as: "opt@" + key, appending: true) }
        }
        let options = (loader.passed.removeValue(forKey: key) ?? []) + requested
        // Earlier PassOptions/WithOptions calls already populated the public
        // option record. Append only this call's explicit list, as the format
        // does, preserving empty fields and full-path aliases captured earlier.
        try exposeOptions(requested, as: "opt@" + key, appending: true)
        try exposeRawOptions(rawOptions, for: key, appending: true)
        loader.loaded[key] = Set(options.map(\.key))
        if command == "documentclass" {
            usesBuiltinDocumentClass = key == "baren.cls"
            // The bare engine and the small built-in class retain their
            // Unicode scalar input contract. Real LaTeX class files use the
            // preloaded LaTeX UTF-8 macros and active input octets.
            if key != "baren.cls" { try installLaTeXUTF8Input() }
            setCurrentInputName("")
            if engineProfile.isJapanese { try installJapaneseClassFormat() }
            if !usesBuiltinDocumentClass, engineProfile.usesPDFTeXPrimitives, fontProfile == .computerModern {
                try installClassTextTables()
            }
            beginPageProfile()
        }
        setTokenMacro("ver@" + key, [], global: true)
        if key == "baren.cls" {
            for option in options { try markUnused(option.tokens) }
            try checkVersion(key, minimum: minimum)
            // Real classes select their initial font through normalsize.
            // The compact class keeps its physical font, but still needs
            // the pending NFSS encoding update before text is typeset.
            // Keep the pre-class format state untouched for early queries.
            try push([controlToken("enc@update")])
            return
        }
        let file = LaTeXFileOptions(name: actual, ext: ext, options: options, minimum: minimum)
        file.requestedIdentity = alias
        try enterFileContext(file, reload: false)
    }

    // latex.ltx stores *expanded* values in this order, not the current
    // definitions. A nested read can change one of their dependencies.
    private static let inputNames = ["CurrentFilePathUsed", "CurrentFileUsed", "CurrentFilePath", "CurrentFile"]

    private func currentInputValues() throws -> [[TeXToken]] {
        try Self.inputNames.map { name in
            let token = controlToken(name)
            if case .macro(let macro)? = getMeaning(token),
               macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.documentArguments == nil,
               macro.optionalFirst == nil, !macro.isOuter, !macro.isProtected {
                let body = try macro.body.tokens(in: self)
                if body.allSatisfy({ (10...12).contains($0.symbol.category ?? 0) }) { return body }
            }
            return try expandList([token], use: .expandedText)
        }
    }

    func beginFileContext(_ path: String) throws {
        let caller = try currentInputValues()
        let stack = controlToken("g__filehook_input_file_seq")
        let old = try explVariableValue(stack)
        guard let previous = getMeaning(stack), old.first?.symbol == .control("s__seq") else {
            throw fail("Invalid LaTeX file hook stack")
        }
        // Packages registering file hooks halfway through a nested load use
        // this live sequence to discover inputs whose before-hook they missed.
        let item = caller.flatMap(braceKeyArgument)
        let top = [controlToken("s__seq"), controlToken("__seq_item:n")] + braceKeyArgument(item)
        try assignExplTokenList(stack, value: top + old.dropFirst(), global: true)
        guard let active = getMeaning(stack) else { throw fail("Missing LaTeX file hook stack") }
        loader.fileContexts.append(.init(caller: caller, previousStack: previous, activeStack: active))
        setCurrentInputName(path)
    }

    // Freeze after success code but before @addtofilelist and either before
    // hook. The body cannot redirect a file-specific after hook by modifying
    // CurrentFile. This is separate from restoring the caller after both hooks.
    func prepareFileRead(package: Bool) throws {
        if package {
            guard let file = loader.stack.last else { throw fail("Missing package reader") }
            try beginFileContext(file.filename)
        }
        loader.physicalInputs.append(try currentInputValues())
    }

    func restoreFileRead() throws {
        guard let fields = loader.physicalInputs.popLast() else { throw fail("Unmatched physical input") }
        if afterAssignmentToken != nil {
            // The callback can read the next \tl_set:Nn or observe the
            // partially restored tuple. Do not batch these four assignments.
            try push([controlToken("@expl@@@filehook@file@pop@assign@@nnnn")] + fields.flatMap(braceKeyArgument))
        } else {
            try assignInputValues(fields)
        }
    }

    private func assignInputValues(_ fields: [[TeXToken]]) throws {
        for (name, value) in zip(Self.inputNames, fields) {
            try assignExplTokenList(controlToken(name), value: value)
        }
    }

    func endFileContext() throws {
        guard let frame = loader.fileContexts.popLast() else { throw fail("Unmatched LaTeX file input") }
        let stack = controlToken("g__filehook_input_file_seq")
        guard sameMeaning(getMeaning(stack), frame.activeStack, leftSymbol: stack.symbol, rightSymbol: stack.symbol) else {
            throw fail("Modified LaTeX file hook stack")
        }
        if afterAssignmentToken != nil {
            // l3seq shortens the global stack before assigning its local
            // result. The continuation must be ordinary TeX input here too.
            try push([controlToken("@expl@@@filehook@file@pop@@")])
        } else {
            assign(stack.symbol, frame.previousStack, global: true)
            try assignExplTokenList(controlToken("l__filehook_internal_tl"), value: frame.caller.flatMap(braceKeyArgument))
            try assignInputValues(frame.caller)
        }
    }

    // The l3kernel configuration loader uses the same file context as packages
    // but supplies .def explicitly. Keep its live option/version records and
    // syntax restoration instead of substituting a backend name for the file.
    func loadConfigurationFile() throws {
        let name = try filenameArgument()
        let rawOptions = try argument()
        let date = try textValue(argument())
        let ext = try textValue(argument())
        guard ext == "def" else {
            throw fail("Configuration file loader currently supports the def extension")
        }
        let requested = try optionList(rawOptions)
        let key = LaTeXFileOptions.identity(name: name, ext: ext)
        let registered = controlToken("ver@" + key)
        if isDefined(registered.symbol), primitiveName(registered) != "relax" {
            let existing = try recordedFileOptions(key)
            guard requested.allSatisfy({ existing.contains($0.key) }) else { throw fail("Option clash for " + key) }
            try checkVersion(key, minimum: date, declared: textValue([registered]))
            return
        }
        let options = (loader.passed.removeValue(forKey: key) ?? []) + requested
        try exposeOptions(requested, as: "opt@" + key, appending: true)
        try exposeRawOptions(rawOptions, for: key, appending: true)
        loader.loaded[key] = Set(options.map(\.key))
        setTokenMacro("ver@" + key, [], global: true)
        let file = LaTeXFileOptions(name: name, ext: ext, options: options, minimum: date)
        try enterFileContext(file, reload: false)
    }

    func consumeExplBackendOption(_ tokens: [TeXToken]) throws {
        try consumeUnused(tokens, all: true)
    }

    // Run the live kernel macro. A class can wrap or replace it before
    // loading the next package, and duplicate explicit entries are significant.
    func fileListEntry(_ filename: String) -> [TeXToken] {
        [controlToken("@addtofilelist")] + bracket(literalTokens(filename), .character("{", 1), .character("}", 2))
    }

    private func enterFileContext(_ file: LaTeXFileOptions, reload: Bool) throws {
        if reload {
            try enterOptionContext(file)
            return
        }
        // Package code can wrap the public push and pop macros independently.
        // Queue the pop behind the reader so a definition in the file itself
        // takes effect after all end hooks, just as it does in the kernel.
        loader.pendingFiles.append((file, loader.filenameContexts.count))
        var tokens = [controlToken("@pushfilename"), controlToken("xdef"), controlToken("@currname")]
        tokens += braceKeyArgument(literalTokens(file.basename))
        tokens += [controlToken("baren@startfile"), controlToken("@popfilename"), controlToken("baren@finishfilename")]
        try push(tokens)
    }

    func startFile() throws {
        guard let (file, depth) = loader.pendingFiles.popLast(),
              loader.filenameContexts.count == depth + 1,
              loader.filenameContexts.last?.depth == loader.stack.count,
              loader.hookLabel == file.basename else {
            throw fail("Unsupported replacement of LaTeX filename push")
        }
        loader.returningFiles.append(depth)
        setTokenMacro("@currext", literalTokens(file.ext), global: true)
        setTokenMacro("@currpath", literalTokens(file.path), global: true)
        try readFile(file.filename, makeAtLetter: true)
        setTokenMacro("CurrentOption", [])
        setTokenMacro("@declaredoptions", [], global: true)
        setTokenMacro("ds@", [], global: true)
        let defaultHandler = controlToken(file.ext == "cls" ? "OptionNotUsed" : "@unknownoptionerror")
        assign(.control("default@ds"), getMeaning(defaultHandler) ?? .alias(defaultHandler.symbol), global: true)
        try beginFileContext(file.filename)
        frames.last?.endsLoader = true
        setTokenMacro(file.endHookName, [])
        loader.stack.append(file)
        try push([controlToken("baren@packageinput")] + fileListEntry(file.filename) + [controlToken("baren@filebefore")])
        try push(hookInvocation(file.hookFamily + "/" + file.basename + "/before", once: true))
        try useNamedHook(file.hookFamily + "/before")
    }

    func finishFilename() throws {
        guard let depth = loader.returningFiles.popLast(), loader.filenameContexts.count == depth else {
            throw fail("Unsupported replacement of LaTeX filename pop")
        }
    }

    // Replaying options on an already loaded file has no input stream.
    private func enterOptionContext(_ file: LaTeXFileOptions) throws {
        func expanded(_ name: String) throws -> [TeXToken] {
            try expandList([controlToken(name)], use: .macroReplacement)
        }
        file.previousName = try expanded("@currname")
        file.previousExtension = try expanded("@currext")
        file.previousPath = try expanded("@currpath")
        file.previousFilenameStack = try expanded("@currnamestack")
        file.previousPathStack = try expanded("@kernel@currpathstack")
        var filenameStack: [TeXToken] = []
        for value in [file.previousName, file.previousExtension, literalTokens(String(state.categories["@"]))] {
            filenameStack += braceKeyArgument(value)
        }
        filenameStack += file.previousFilenameStack
        let pathStack = braceKeyArgument(file.previousPath) + file.previousPathStack
        try spend(filenameStack.count + pathStack.count)
        setTokenMacro("@currnamestack", filenameStack)
        setTokenMacro("@kernel@currpathstack", pathStack)
        loader.stack.append(file)
        setTokenMacro("@currname", literalTokens(file.basename))
        setTokenMacro("@currext", literalTokens(file.ext))
        setTokenMacro("@currpath", literalTokens(file.path))
    }

    func finishLoadedFile() throws {
        guard loader.filenameContexts.last?.depth != loader.stack.count else {
            throw fail("Unclosed LaTeX filename context at end of file")
        }
        guard let file = loader.stack.popLast() else { throw fail("Class loader stack underflow") }
        try endFileContext()
        if let alias = file.requestedIdentity {
            for field in ["opt@", "@raw@opt@", "ver@"] {
                let current = controlToken(field + file.identity)
                if let value = getMeaning(current) { assign(.control(field + alias), value, global: true) }
            }
        }
        try checkVersion(file.identity, minimum: file.minimum)
        if file.identity == "graphics.sty" { captureGraphicsTransforms() }
    }

    func passOptions(_ command: String) throws {
        guard canUsePreambleCommands else { throw fail("PassOptions requires the preamble") }
        let tokens = try argument()
        let options = try optionList(tokens)
        let name = try filenameArgument()
        let ext = command == "PassOptionsToClass" ? "cls" : "sty"
        let requestedKey = name + "." + ext
        let key = LaTeXFileOptions.identity(name: substitutedName(name, ext: ext), ext: ext)
        try exposeOptions(options, as: "opt@" + key, appending: true)
        try exposeRawOptions(tokens, for: requestedKey, appending: true)
        if requestedKey != key {
            // The kernel lets the requested path to the current basename
            // record. Later additions to the basename do not update this copy.
            let record = controlToken("opt@" + key)
            assign(.control("opt@" + requestedKey), getMeaning(record) ?? .alias(record.symbol), global: false)
        }
        if loader.loaded[key] != nil {
            loader.loaded[key]?.formUnion(options.map(\.key))
            if let active = loader.stack.last(where: { $0.identity == key }) {
                active.options += options
            }
        } else {
            loader.passed[key, default: []] += options
        }
    }

    func optionCommand(_ command: String) throws {
        guard let file = loader.stack.last else { throw fail(command + " requires an active class or package") }
        switch command {
        case "DeclareOption":
            // These are the kernel's actual operations. A let must participate
            // in TeX grouping and afterassignment before the star is read.
            try push(["let", "@fileswith@pti@ns", "@badrequireerror",
                      "@ifstar", "@defdefault@ds", "@declareoption"].map(controlToken))
        case "@unknownoptionerror":
            let option = try textValue([controlToken("CurrentOption")])
            let kind = file.startedEndHook ? "Unprocessed package option" : "Unknown option"
            throw fail(kind + " '" + option + "' for " + file.filename)
        case "OptionNotUsed":
            if file.ext == "cls" { try markUnused(expandList([controlToken("CurrentOption")])) }
        case "ExecuteOptions":
            let defaults = try optionList(argument())
            let previous = state.definitions[.control("CurrentOption")]
            try enqueueOptions(file, defaults.map { ($0, .defaultOption) }, restore: previous, processing: false)
        default:
            // The public wrapper executes the original leading let and
            // protected@edef before this boundary. Native star selection can
            // finish at file EOF without fabricating a futurelet input token.
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment at an option execution boundary is unsupported")
            }
            let starred = try takeStar(matchingMeaning: true)
            guard !file.processing else { throw fail("Recursive ProcessOptions in " + file.filename) }
            let globals = file.ext == "sty" ? loader.globalOptions : []
            var steps: [(LaTeXOption, LaTeXOptionExecution.Step)] = []
            if starred {
                steps = globals.map { ($0, .global) }
            } else {
                var requested: [String: LaTeXOption] = [:]
                for option in globals + file.options { requested[option.key] = option }
                let declared = try optionList([controlToken("@declaredoptions")])
                steps = declared.compactMap { requested[$0.key].map { ($0, .declaration) } }
            }
            steps += file.options.map { ($0, .local) }
            file.processing = true
            try enqueueOptions(file, steps, restore: nil, processing: true)
        }
    }

    func processKeyOptions() throws {
        guard canUsePreambleCommands else { throw fail("ProcessKeyOptions requires the preamble") }
        let module = try optionKeyModule()
        // A preamble caller can consume recognized global class options even
        // after the class file has returned and there is no local option list.
        let file = loader.stack.last ?? LaTeXFileOptions(name: "", ext: "", options: [], minimum: nil)
        try enqueueKeyOptions(file, module: module, reload: false)
    }

    // The same public records feed ProcessKeyOptions. The kernel permits
    // changes before dispatch, and a package reload replaces the local list.
    private func rawOptionRecord(_ name: String) throws -> [[TeXToken]] {
        let token = controlToken(name)
        guard isDefined(token.symbol), primitiveName(token) != "relax" else { return [] }
        guard case let .macro(macro)? = getMeaning(token), macro.prefix.isEmpty,
              macro.delimiters.isEmpty, macro.optionalFirst == nil, macro.documentArguments == nil else {
            throw fail("Unsupported raw option record for " + name)
        }
        return rawOptionList(try macro.body.tokens(in: self))
    }

    private func enqueueKeyOptions(_ file: LaTeXFileOptions, module: String, reload: Bool) throws {
        guard !file.processing else { throw fail("Recursive ProcessKeyOptions in " + file.filename) }
        let isClass = file.ext == "cls"
        let hasUnknown = formatKey(module: module, name: "unknown")?.action != nil
        let local = try rawOptionRecord("@raw@opt@" + file.identity)
        let global = try isClass ? local : rawOptionRecord("@raw@classoptionslist")
        var steps: [(LaTeXOption, LaTeXOptionExecution.Step)] = []
        for tokens in global {
            let (name, _) = try parseKeyField(tokens)
            let known = formatKey(module: module, name: name)?.action != nil
            if isClass {
                if known { state.classOnlyKeys.insert(name) }
                else if !hasUnknown { try markUnused(literalTokens(name), unique: true); continue }
            } else if !known || (state.classOnlyKeys.contains(name) && !state.keysPassedToPackages.contains(name)) {
                continue
            }
            try consumeUnused(literalTokens(name), all: true)
            steps.append((LaTeXOption(key: name, tokens: tokens), .key))
        }
        if !isClass {
            for tokens in local {
                steps.append((LaTeXOption(key: "", tokens: tokens), .key))
            }
        }
        file.processing = true
        loader.keyProcessingDepth += 1
        loader.optionModules[file.identity] = module
        try enqueueOptions(file, steps, restore: nil, processing: true, module: module, reload: reload)
    }

    private func enqueueOptions(_ file: LaTeXFileOptions, _ steps: [(LaTeXOption, LaTeXOptionExecution.Step)],
                                restore: TeXMeaning?, processing: Bool, module: String? = nil, reload: Bool = false) throws {
        guard frames.count < 512, steps.count <= 250_000 else { throw fail("Class option expansion is too large") }
        let frame = TeXFrame([])
        frame.optionExecution = LaTeXOptionExecution(file, steps, restore: restore, processing: processing)
        frame.optionExecution?.module = module
        frame.optionExecution?.reload = reload
        frames.append(frame)
    }

    private func pushOptionBody(_ body: [TeXToken]) throws {
        guard !body.isEmpty else { return }
        try push(body)
        // Numeric scanners must finish their current assignment before the
        // next callback can expand anything. Unlike relax, this private token
        // also survives nested numexpr scanners until normal execution.
        frames.last?.endsOptionBody = true
    }

    // ProcessOptions registers this live, global end-hook operation in the
    // kernel. Keeping it in the token stream preserves later replacements,
    // grouping, nested packages, and hooks that inspect the marker itself.
    private func processedOptionsEndHook() -> [TeXToken] {
        let body = ["expandafter", "let", "csname"].map(controlToken)
            + literalTokens("unprocessedoptions-") + [controlToken("@currname")]
            + literalTokens(".") + ["@currext", "endcsname", "relax"].map(controlToken)
        return [controlToken("AtEndOfPackage")]
            + bracket(body, .character("{", 1), .character("}", 2))
    }

    func advanceOption(_ execution: LaTeXOptionExecution) throws -> Bool {
        // The kernel performs several bookkeeping assignments after a handler.
        // Until that exact assignment sequence is modeled, do not defer its
        // pending callback to the later dispatcher restore (a different state).
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment at an option execution boundary is unsupported")
        }
        let file = execution.file
        if let key = execution.retire {
            setTokenMacro("ds@" + key, [])
            execution.retire = nil
        }
        guard execution.next < execution.steps.count else {
            if let module = execution.module {
                if !execution.registeredEndHook {
                    execution.registeredEndHook = true
                    // ProcessKeyOptions uses the legacy sentinel in the pinned
                    // kernel. It is consumed once after the live end-hook.
                    let body = ["cs_set_eq:NN", "@unprocessedoptions", "scan_stop:"].map(controlToken)
                    try pushOptionBody([controlToken("AtEndOfPackage")]
                        + bracket(body, .character("{", 1), .character("}", 2)))
                    return true
                }
                loader.keyProcessingDepth -= 1
                lockLoadKeys(module)
                file.processing = false
                if execution.reload {
                    _ = loader.stack.popLast()
                    restoreFilename(file)
                    try checkVersion(file.identity, minimum: file.minimum)
                }
                return false
            }
            if execution.processing {
                // Named option control sequences become \relax. The kernel
                // retains the declarations list and the wildcard action.
                for option in try optionList([controlToken("@declaredoptions")]) {
                    assign(.control("ds@" + option.key), .alias(.control("relax")), global: false)
                }
                file.processing = false
            }
            if execution.processing {
                setTokenMacro("CurrentOption", [])
                // Reuse this frame for the trailing kernel assignment. A new
                // frame would be removed by raw() while it retires this one.
                // Read the saved dispatcher at execution time, so aliases and
                // local/global changes retain their ordinary TeX semantics.
                let frame = frames[frames.count - 1]
                frame.optionExecution = nil
                frame.tokens = ["let", "@fileswith@pti@ns", "@@fileswith@pti@ns"].map(controlToken)
                    + processedOptionsEndHook()
                frame.cursor = 0
                return true
            }
            state.definitions[.control("CurrentOption")] = execution.restore
            return false
        }
        let (option, step) = execution.steps[execution.next]
        execution.next += 1
        setTokenMacro("CurrentOption", option.tokens)
        let handler = controlToken("ds@" + option.key)
        let defined = isDefined(handler.symbol)
        let known = defined && primitiveName(handler) != "relax"
        switch step {
        case .key:
            guard let module = execution.module else { throw fail("Missing key option module") }
            let (name, rawValue) = try parseKeyField(option.tokens)
            try pushOptionBody(keyApplication(module: module, name: name, rawValue: rawValue))
            return true
        case .defaultOption:
            // ExecuteOptions uses csname even for an undeclared name.
            if !defined { assign(handler.symbol, .alias(.control("relax")), global: false) }
            if known { try pushOptionBody([handler]) }
            return true
        case .global where !known:
            return true
        case .global, .declaration:
            execution.retire = option.key
        case .local: break
        }
        try consumeUnused(option.tokens)
        if !defined { assign(handler.symbol, .alias(.control("relax")), global: false) }
        if known { try pushOptionBody([handler]) }
        else if step == .local { try pushOptionBody([controlToken("default@ds")]) }
        return true
    }

    // Packages may both inspect and redefine the kernel's comma-list. Read the
    // TeX definition on every update so a scoped or external change is visible.
    private func unusedOptionTokens() throws -> [TeXToken] {
        try expandList([controlToken("@unusedoptionlist")])
    }

    private func optionKeyTokens(_ tokens: [TeXToken]) -> [TeXToken] {
        keyValue(splitKeys(tokens, on: "=", once: true)[0])
    }

    private func markUnused(_ tokens: [TeXToken], unique: Bool = false) throws {
        let key = optionKeyTokens(tokens)
        guard !key.isEmpty else { return }
        var list = try unusedOptionTokens()
        if unique, splitKeys(list, on: ",").contains(where: { identicalKeyTokens($0, key) }) { return }
        if !list.isEmpty { list.append(optionComma) }
        list += key
        setTokenMacro("@unusedoptionlist", list, global: true)
    }

    private var optionComma: TeXToken { TeXToken(symbol: .character(",", 12), point: point) }

    private func identicalKeyTokens(_ left: [TeXToken], _ right: [TeXToken]) -> Bool {
        left.elementsEqual(right) { $0.symbol == $1.symbol }
    }

    private func consumeUnused(_ tokens: [TeXToken], all: Bool = false) throws {
        let key = optionKeyTokens(tokens)
        let current = try unusedOptionTokens()
        guard !current.isEmpty else { return }
        var items = splitKeys(current, on: ",", trim: false)
        guard let first = items.firstIndex(where: { identicalKeyTokens($0, key) }) else { return }
        if all { items.removeAll { identicalKeyTokens($0, key) } }
        else { items.remove(at: first) }
        setTokenMacro("@unusedoptionlist", Array(items.joined(separator: [optionComma])))
    }

    func reportUnusedOptions() throws {
        let list = try unusedOptionTokens()
        if !list.isEmpty { messages.append("Unused global option(s): [" + (try spellTokens(list)) + "]") }
    }

    private func releaseDate(_ value: String) -> Int? {
        let prefix = Array(value.prefix(10).utf8)
        guard prefix.count == 10, [45,47].contains(prefix[4]), prefix[4] == prefix[7] else { return nil }
        var number = 0
        for i in prefix.indices where i != 4 && i != 7 {
            guard (48...57).contains(prefix[i]) else { return nil }
            number = number * 10 + Int(prefix[i] - 48)
        }
        return number
    }

    func needsFormat() throws {
        let format = try textArg()
        guard format == "LaTeX2e" || (format == "pLaTeX2e" && engineProfile.isJapanese) else { throw fail("Unsupported format name") }
        let reference = format == "pLaTeX2e" ? japaneseFormatRelease : LaTeXLoader.referenceRelease
        if let raw = try option(), !raw.isEmpty {
            let required = try textValue(raw)
            guard let date = releaseDate(required), let baseline = releaseDate(reference) else {
                throw fail("Invalid LaTeX format release date: " + required)
            }
            if date > baseline {
                messages.append("Requested " + format + " " + required + " exceeds the Baren profile reference date " + reference)
            }
        }
    }

    func provides(_ command: String) throws {
        let name = try filenameArgument()
        // The kernel reads this as a delimited macro argument. A single
        // enclosing brace group protects the metadata but is not part of it.
        let raw = keyValue(try option() ?? [])
        let key = name + (command == "ProvidesFile" ? "" : command == "ProvidesClass" ? ".cls" : ".sty")
        let expanded = try expandList(raw)
        let metadata = expanded.map { $0.symbol.literal ?? $0.symbol.notation }.joined()
        let registered = command == "ProvidesFile" ? key : loader.stack.last?.identity ?? key
        if command != "ProvidesFile", let file = loader.stack.last, file.name != name {
            messages.append("Requested " + file.filename + " but the file provides " + key)
        }
        loader.versions[registered] = metadata
        setTokenMacro("ver@" + registered, expanded, global: true)
    }

    func declareRelease(current: Bool) throws {
        let label = try argument(), date = try argument()
        let historical = current ? nil : try argument()
        guard let file = loader.stack.last, !file.rollbackSelected,
              let request = file.minimum, request.hasPrefix("=") else { return }
        let target = String(request.dropFirst())
        let select: String?
        if let targetDate = releaseDate(target) {
            let stamp = try textValue(date)
            if stamp.isEmpty && !current { return }
            guard let declared = releaseDate(stamp) else { throw fail("Invalid declared release date: " + stamp) }
            if declared <= targetDate {
                if let historical { file.rollbackCandidate = try textValue(historical) }
                else { file.rollbackSelected = true }
                return
            }
            guard let candidate = file.rollbackCandidate else {
                throw fail("Suspicious rollback date precedes first release for " + file.filename)
            }
            select = candidate
        } else if try textValue(label) == target {
            select = try historical.map(textValue)
        } else if current {
            throw fail("Unknown release label '" + target + "' for " + file.filename)
        } else { return }
        file.rollbackSelected = true
        if let select {
            // The format reads the alternate source in the current package's
            // context, then stops the original input at its current line.
            frames.last(where: { $0.reader != nil })?.reader?.endAfterCurrentLine()
            try readFile(select)
        }
    }

    private func checkVersion(_ key: String, minimum: String?, declared: String? = nil) throws {
        guard let minimum, !minimum.isEmpty, !minimum.hasPrefix("=") else { return }
        guard let requested = releaseDate(minimum) else { throw fail("Invalid class or package release date: " + minimum) }
        let version = declared ?? loader.versions[key]
        if (releaseDate(version ?? "") ?? 0) < requested {
            messages.append("Requested " + key + " version " + minimum + " exceeds declared version " + (version ?? "(undeclared)"))
        }
    }
}

extension EngineJob {
    /// Probe and read may be separated by arbitrary branch and hook code.
    /// Compute the preferred spelling in both places, never saving a file
    /// handle or its contents. A suffix must not turn an invalid path into
    /// a valid one or displace a raw hit near the byte limit.
    func preferredConditionalInputPath(_ name: String) -> String? {
        guard engineProfile == .dvi || engineProfile == .pdfTeX,
              !name.hasSuffix("/"), let last = name.split(separator: "/").last,
              last != ".", last != "..", (try? ProjectInputs.relativePath(name)) != nil else { return nil }
        let first = defaultPrimitiveInputPath(name)
        return first != name && first.utf8.count <= 1024 ? first : nil
    }

    /// The success branch executes before InputIfFileExists reads the file.
    /// Absence is a branch result. Invalid paths and unreadable data are errors.
    func conditionalInput(load: Bool) throws {
        let explicitDriver = engineProfile == .dvi || engineProfile == .pdfTeX
        func normalized(_ rawName: String) throws -> String {
            // Never shorten an over-budget request into an eligible path.
            explicitDriver && rawName.utf8.count <= 1024
                ? try sanitizedLaTeXFilename(rawName, context: "conditional") : rawName
        }
        func lookup(_ source: String, fromPathList: Bool = false) throws -> String? {
            let last = source.split(separator: "/").last ?? ""
            let dotted = last.contains(".")
            let candidates: [String]
            if let first = preferredConditionalInputPath(source) {
                candidates = [first, source]
            } else {
                // Keep legacy bare-first order and the original error for
                // an extensionless direct miss that exhausts the byte budget.
                candidates = dotted ? [source] : [source, source + ".tex"]
            }
            for candidate in candidates {
                // Optional list entries can be outside the virtual project or
                // synthesize "/" from an empty entry. Validate each final
                // spelling, including any suffix, before consulting storage.
                // Direct requests and errors on eligible reads still throw.
                if fromPathList, (try? ProjectInputs.relativePath(candidate)) == nil { continue }
                // LaTeX retains a dotted logical name in the hook, file list
                // and @filef@und even when TeX opens its .tex sibling.
                if try virtualSource(candidate, conditional: explicitDriver) != nil { return dotted ? source : candidate }
            }
            return nil
        }
        var quotedReport: String?
        func resolve(_ request: String, finalCheck: Bool = false) throws -> String? {
            if let direct = try lookup(request) { return direct }
            // ./ is a project-only lookup; no fallback to the distribution.
            guard !request.hasPrefix("./") else { return nil }
            return try searchLaTeXInputPaths(request) { combined in
                guard explicitDriver, combined.unicodeScalars.contains("\"") else {
                    return try lookup(combined, fromPathList: true)
                }
                // l3file appends a slash before expansion. TeX probes without
                // the quotes, but only a selected spelling is subsequently
                // checked for balance. A miss must not poison a later hit.
                guard combined.utf8.count <= 1024 else { return nil }
                let scalars = combined.unicodeScalars.filter { $0 != "\"" }
                let physical = String(String.UnicodeScalarView(scalars))
                guard let hit = try lookup(physical, fromPathList: true) else { return nil }
                guard combined.unicodeScalars.filter({ $0 == "\"" }).count.isMultiple(of: 2) else {
                    throw fail("Unbalanced quotes in conditional filename")
                }
                // A prefix selected on the final existence check has no
                // further file-hook normalization. Keep its spelling in
                // the report, never as a key in the virtual input tree.
                if finalCheck {
                    // LaTeX wraps the whole result in quotes. Interior
                    // quotes then expose any space between them to TeX's
                    // filename scanner. Never read a different file.
                    var inside = false
                    for scalar in combined.unicodeScalars {
                        if scalar == "\"" { inside.toggle() }
                        if load && inside && scalar == " " {
                            throw fail("Nested quoted conditional input with spaces is unsupported")
                        }
                    }
                    quotedReport = hit == physical ? combined : combined + ".tex"
                }
                return hit
            }
        }
        enum FileProbe {
            case resolved(String?)
            case final(String)
        }
        func prepare(_ rawName: String, retryMiss: Bool, trimmedRequest: String? = nil) throws -> FileProbe {
            let sourceName = try normalized(rawName)
            let first = try resolve(sourceName)
            guard explicitDriver, (retryMiss && first == nil) ||
                sourceName.unicodeScalars.last == " " || first?.unicodeScalars.first == " " else {
                return .resolved(first)
            }
            func trimEnd(_ value: String) -> String {
                String(String.UnicodeScalarView(value.unicodeScalars.reversed().drop(while: { $0 == " " }).reversed()))
            }
            // The file hook keeps the selected path, or trims the
            // original request (before quote removal) on a miss.
            let next = try sanitizedLaTeXFilename(first ?? trimmedRequest ?? trimEnd(rawName), context: "conditional")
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
            let second = next == (first ?? sourceName) ? first : try resolve(next)
            let path = trimEnd(second ?? next)
            let stem = path.hasSuffix(".tex") ? String(path.dropLast(4)) : path
            let final = try sanitizedLaTeXFilename(stem, context: "conditional")
            guard !final.isEmpty, !final.hasSuffix("/") else { return .resolved(nil) }
            if second == final || second == final + ".tex" { return .resolved(second) }
            return .final(final)
        }

        var prepared: FileProbe?
        let rawName = try conditionalFilename { raw, trimmed in
            // Prefixes and intermediate extension checks can both
            // expand the local binding. Only the final existence
            // check below uses the restored caller bindings.
            prepared = try prepare(raw, retryMiss: true, trimmedRequest: trimmed)
        }
        let yes = try argument(), no = try argument()
        let found: String?
        switch try prepared ?? prepare(rawName, retryMiss: false) {
        case .resolved(let name): found = name
        case .final(let path): found = try resolve(path, finalCheck: true)
        }
        guard let name = found else {
            setTokenMacro("@filef@und", [])
            try executeFileConditionalBranch(no)
            return
        }
        let report = quotedReport ?? name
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
            let context = explicitDriver && name.unicodeScalars.first == " "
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
    private func conditionalFilename(probe: (String, String?) throws -> Void) throws -> String {
        let unsupported = "Pending afterassignment during conditional file lookup is unsupported"
        let hook = afterAssignmentToken
        guard state.globalDefinitions == 0 else {
            guard hook == nil else { throw fail(unsupported) }
            return try filenameArgument()
        }
        let explicitDriver = engineProfile == .dvi || engineProfile == .pdfTeX
        guard let hook, !isGenuineConditionalRelaxHook(hook) else {
            let filename = try argument()
            afterAssignmentToken = nil
            guard explicitDriver else { return try filenameText(filename) }
            return try groupedConditionalFilename(filename, callback: nil, probe: probe)
        }
        // The longest admitted program has a primitive, a target, two
        // braces and at most the virtual path budget in literal tokens.
        guard explicitDriver,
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
        return try groupedConditionalFilename(filename, callback: hook, probe: probe)
    }

    /// Even without a pending operation, the kernel expands the name
    /// and searches path prefixes in a group with no escape character.
    private func groupedConditionalFilename(
        _ filename: [TeXToken], callback: TeXToken?, probe: (String, String?) throws -> Void
    ) throws -> String {
        beginGroup(.semiSimple, semi: true)
        state.escapeCharacter = -1
        let name: String
        do {
            if let callback {
                try scanArgument([callback]) {
                    while let token = try nextExpanded(ordinaryExecution: true) { try execute(token) }
                }
            }
            name = try filenameText(filename)
            // The hook trims unexpanded trailing spaces on a miss.
            // Never strip a space contributed by the last macro. With
            // actual trailing tokens, rely on a one-to-one mapping only
            // for literal expansions; an arbitrary macro can consume
            // tokens. Otherwise preserve the legacy expanded-name retry.
            let trailing = filename.reversed().prefix { $0.symbol == .character(" ", 10) }.count
            if trailing == 0 {
                try probe(name, name)
            } else if filename.allSatisfy({ isLiteralFileToken($0) || isLiteralFileMacro($0) }) {
                try probe(name, String(name.unicodeScalars.dropLast(trailing)))
            } else {
                try probe(name, nil)
            }
        } catch {
            try endGroup(semi: true)
            throw error
        }
        try endGroup(semi: true)
        return name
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
