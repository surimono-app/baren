// A contents list is populated only when the document opens it. The aux record
// and the list use different spellings for the kernel's protected line ending.
struct ContentsRecord {
    let stream: Int
    let ext: String
    let level: String?
    let tokens: [TeXToken]
}

extension EngineJob {
    // Adapted from ltsect.dtx. LPPL-1.3c-or-later.
    // See Notices/LaTeX-command-format.md.
    static let contentsWriterDefinitions = #"""
    \long\def\addtocontents#1#2{%
      \protected@write\@auxout
          {\let\label\@gobble \let\index\@gobble \let\glossary\@gobble}%
          {\string\@writefile{#1}{#2}}}
    """#

    func listExtension() throws -> String {
        try validatedListExtension(textArg())
    }

    private func validatedListExtension(_ ext: String) throws -> String {
        guard !ext.isEmpty, ext.utf8.count <= 32, ext.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
        }), ext != "aux" else { throw fail("Unsupported contents-list extension") }
        return ext
    }

    func listFilename(_ ext: String) -> String { String(io.auxPath.dropLast(3)) + ext }

    func captureContents(line: Bool, at source: SourcePoint) throws {
        // A package can switch to an immediate protected write after the
        // final page, or replace the contents writer itself. Let that writer
        // see the original arguments, before expansion or page selection.
        if try !hasKernelMeaning(controlToken("protected@write"), named: "protected@write")
            || (line && !hasKernelMeaning(controlToken("addtocontents"), named: "addtocontents")) {
            try forwardContents(line: line)
            return
        }
        let ext = try listExtension()
        let level = line ? try referenceKey(for: .contentsLevel) : nil
        let argument = try argument()
        if sameMeaning(controlToken("if@nobreak"), controlToken("iftrue")) {
            try push([controlToken("ifvmode"), controlToken("nobreak"), controlToken("fi")])
        }
        guard refs.writeEnabled else { return }
        let protect = TeXSymbol.control("protect"), page = TeXSymbol.control("thepage")
        let ignored: [TeXSymbol] = [.control("label"), .control("index"), .control("glossary")]
        let saved = ([protect, page] + ignored).map { ($0, state.definitions[$0]) }
        defer { for (symbol, value) in saved { state.definitions[symbol] = value } }
        state.definitions[protect] = state.definitions[.control("@unexpandable@protect")]
        state.definitions[page] = .alias(.control("relax"))
        let gobble = meaningForLet(controlToken("@gobble"))
        for symbol in ignored { state.definitions[symbol] = gobble }
        let tokens = try expandList(argument, use: .diagnostic)
        try fileOperation(.contents(ContentsRecord(stream: try auxiliaryStream(), ext: ext, level: level, tokens: tokens)), immediate: false, at: source)
    }

    // Calling protocol adapted from ltsect.dtx. LPPL-1.3c-or-later.
    // See Notices/LaTeX-command-format.md.
    private func forwardContents(line: Bool) throws {
        let ext = try argument(allowParagraph: !line)
        if line {
            let level = try argument(allowParagraph: false)
            let entry = try argument(allowParagraph: false)
            var payload = [controlToken("protect"), controlToken("contentsline")]
            payload += braceKeyArgument(level) + braceKeyArgument(entry)
            payload += braceKeyArgument([controlToken("thepage")]) + braceKeyArgument([])
            payload.append(controlToken("protected@file@percent"))
            try push([controlToken("addtocontents")] + braceKeyArgument(ext) + braceKeyArgument(payload))
        } else {
            // Retain the boundary for literal extensions. A callback may
            // consume a macro argument without expanding it. If the writer
            // forwards it, list routing validates the resulting name again.
            if refs.writeEnabled, ext.allSatisfy({ $0.symbol.literal != nil }) {
                guard ext.count <= 32 else { throw fail("Unsupported contents-list extension") }
                _ = try validatedListExtension(ext.compactMap { $0.symbol.literal }.joined())
            }
            let entry = try argument()
            let setup = ["label", "index", "glossary"].flatMap {
                [controlToken("let"), controlToken($0), controlToken("@gobble")]
            }
            var payload = [controlToken("string"), controlToken("@writefile")]
            payload += braceKeyArgument(ext) + braceKeyArgument(entry)
            try push([controlToken("protected@write"), controlToken("@auxout")]
                + braceKeyArgument(setup) + braceKeyArgument(payload))
        }
    }

    func writeContents(_ record: ContentsRecord) throws {
        let protect = TeXSymbol.control("protect")
        let oldProtect = state.definitions[protect]
        defer { state.definitions[protect] = oldProtect }
        state.definitions[protect] = .alias(.control("noexpand"))
        let payload = try diagnosticText(tokens: record.tokens, typeout: false)
        let auxLine: String
        if let level = record.level {
            let page = try diagnosticText(tokens: [controlToken("thepage")], typeout: false)
            let line = "\\contentsline {" + level + "}{" + payload + "}{" + page + "}{}"
            auxLine = line + "\\protected@file@percent "
        } else {
            auxLine = payload
        }
        try writeAuxRecord("\\@writefile{" + record.ext + "}{" + auxLine + "}", to: record.stream)
    }

    func startContents() throws {
        let name = listFilename(try listExtension())
        guard refs.initialLists[name] == nil else { throw fail("Contents list opened twice: " + name) }
        let input = try virtualInput(name)
        refs.initialLists[name] = input?.text ?? ""
        if input != nil { try readFile(name, makeAtLetter: true) }
    }

    func routeListRecord() throws {
        let name = listFilename(try listExtension())
        var body = try argument()
        guard refs.writeEnabled, refs.initialLists[name] != nil else { return }
        var suffix = "\n"
        var depth = 0
        if let mark = body.firstIndex(where: { token in
            if token.symbol.category == 1 { depth += 1 }
            if token.symbol.category == 2 { depth -= 1 }
            return depth == 0 && token.symbol == .control("protected@file@percent")
        }) {
            body.removeSubrange(mark...)
            suffix = "%\n"
        }
        // The LaTeX kernel inserts the argument with \the\toks. Existing
        // control tokens are printed and will expand when the list is read.
        try appendOutput(spellTokens(body) + suffix, to: name)
    }

    func finishContents(finalAuxiliary: Bool = false) throws {
        // A direct PDF can acquire immediate outlines during the final
        // read of the new aux, even when no contents list was opened.
        // A fallback list flush after early termination does not run
        // LaTeX's final auxiliary input or create new PDF objects.
        let direct = finalAuxiliary && engineProfile == .pdfTeX && refs.openedDocumentAuxiliary
        guard refs.writeEnabled, direct || !refs.initialLists.isEmpty else { return }
        for name in refs.initialLists.keys { try appendOutput("", to: name) }
        guard let aux = io.files[io.auxPath], !aux.isEmpty else { return }
        // The real end-of-document list pass executes the aux source, including
        // records written through a user-supplied output stream or macro.
        // Each auxiliary opens a new cursor in the same decoding session.
        // Copy the execution and input budgets back only after successful
        // replay, including any fonts first loaded by the child.
        let replay = EngineJob(project: project, fontProfile: fontProfile, engineProfile: engineProfile,
                               xeInput: xeInput)
        replay.inheritTeXState(from: self)
        if direct || xeInput != nil { replay.copyExecutionBudget(from: self) }
        if direct {
            // Retain the earlier outline tree, header and object reservations
            // until replay succeeds.
            replay.pdfResources = pdfResources
            replay.pdfCatalogView = pdfCatalogView
            replay.pdfPageLabels = pdfPageLabels
            replay.pdfImages = pdfImages
        }
        // pdfTeX's glyph table is global to the job, including the final aux
        // input. Start with the current table so an invalid registration keeps
        // its previous value. Commit the child only after a successful replay.
        replay.pdfGlyphToUnicodeMappings = pdfGlyphToUnicodeMappings
        replay.state.categories["@"] = 11
        replay.io.entry = io.entry
        replay.io.inherited = io.inherited.merging(io.files) { _, current in current }
        replay.io.transcriptBytes = io.transcriptBytes
        replay.refs.initialLists = refs.initialLists
        replay.refs.replayingAuxiliary = true
        if xeInput != nil {
            replay.io.inheritXeReplayInputs(from: io)
            try replay.readFile(io.auxPath)
        } else {
            try replay.checkInputSession()
            replay.frames = [TeXFrame(TeXReader(file: io.auxPath, text: aux), restoreAt: nil)]
        }
        if direct {
            // ltmiscen.dtx: compare late label records rather than calling
            // the preamble-only installer saved by a bibliography wrapper.
            // See Notices/LaTeX-command-format.md.
            try replay.push(["let", "@setckpt", "@gobbletwo", "let", "@newl@bel", "@testdef",
                             "@tempswafalse"].map(replay.controlToken))
        }
        while let token = try replay.raw() {
            if token.symbol.category == 10 { continue }
            if try replay.expandOne(token) { continue }
            if replay.primitiveName(token) == "newlabel" {
                _ = try replay.argument(); _ = try replay.argument()
            } else { try replay.execute(token) }
            guard !replay.done, replay.events.isEmpty, replay.pending.isEmpty, replay.io.pending.isEmpty else {
                throw replay.fail("Unsupported typesetting or deferred output during auxiliary replay")
            }
        }
        guard replay.saved.isEmpty, replay.conditions.isEmpty else { throw replay.fail("Unbalanced auxiliary replay") }
        // The remaining end hooks can still fill earlier reservations.
        // The main job checks pdfResources.resolved after those hooks.
        if direct && replay.pdfImages.count != pdfImages.count {
            throw replay.fail("Unsupported PDF image during auxiliary replay")
        }
        try adoptFontStateAndMatches(from: replay)
        for name in refs.initialLists.keys {
            if let text = replay.io.files[name] { try appendOutput(text, to: name) }
        }
        if xeInput != nil { try io.adoptXeReplayInputs(from: replay.io) }
        if direct || xeInput != nil { copyExecutionBudget(from: replay) }
        if direct {
            pdfResources = replay.pdfResources
            pdfCatalogView = replay.pdfCatalogView
            pdfPageLabels = replay.pdfPageLabels
        }
        pdfGlyphToUnicodeMappings = replay.pdfGlyphToUnicodeMappings
        state.pdfIntegerParameters.generateUnicode = replay.state.pdfIntegerParameters.generateUnicode
        messages += replay.messages
        io.logOnly += replay.io.logOnly
        io.transcriptBytes = replay.io.transcriptBytes
    }
}
