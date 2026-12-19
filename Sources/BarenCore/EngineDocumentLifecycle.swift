// Public document/enddocument are ordinary macros so classes may retain a
// snapshot or add code around the lifecycle. Internal initialization still
// runs exactly once, with the current environment hooks outside those macros.
extension EngineJob {
    func beginDocumentEnvironment() throws {
        guard !document else { throw fail("Nested document environment") }
        guard !beginningDocument else { throw fail("Recursive document entry") }
        beginningDocument = true
        // The before hook may define the entry macro. Resolve its meaning
        // only after this hook, as the original begin macro does.
        try push([controlToken("baren@opendocument")])
        try useNamedHook("env/document/before")
    }

    func openDocumentEnvironment() throws {
        guard !availableForDefinition(.control("document")) else {
            throw fail("Undefined document entry macro")
        }
        // The original initializes hook bodies after env/document/before
        // and before env/document/begin. Compare the restored current meaning.
        try checkHookCompilationValueProtection()
        // Do not append a validation token: document's trailing ignorespaces
        // and a replacement macro's arguments must see the caller's input.
        // The existing preamble/end-of-job checks reject a missing entry.
        try push([controlToken("document")])
        try useNamedHook("env/document/begin")
    }

    func enterDocumentFromMacro() throws {
        guard !document, !documentInitializationStarted else {
            throw fail("Document entry can run only once")
        }
        // Direct calls to the public document macro also use this adapter.
        try checkHookCompilationValueProtection()
        documentInitializationStarted = true
        beginningDocument = true
        // External LaTeX classes reset the active face after the before hook
        // and before backend loading. The compact built-in Baren class keeps
        // the preamble's physical font as part of its separate input contract.
        let backend = controlToken("@expl@sys@load@backend@@")
        // ltfiles.dtx records the actual class penalty here. A later
        // heading temporarily sets \clubpenalty to 10000 and restores
        // this register on the second paragraph.
        var initialization = [backend, controlToken("@clubpenalty"), controlToken("clubpenalty"),
                              controlToken("baren@begindocument")]
        // The real backend contributes the dvips header to shipout/firstpage.
        if usesHDvipsPackage { pageProbe?.startDVIBoxTracking() }
        // Wrapping either kernel filename macro also makes the automatic
        // backend file load observable during document initialization.
        let observesFilenames = try !hasKernelMeaning(controlToken("@pushfilename"), named: "@pushfilename")
            || !hasKernelMeaning(controlToken("@popfilename"), named: "@popfilename")
        if usesHDvipsPackage || observesFilenames,
           try hasKernelMeaning(backend, named: "@expl@sys@load@backend@@") {
            initialization[0] = controlToken("sys_ensure_backend:")
        }
        if loader.loaded["baren.cls"] == nil {
            initialization.insert(controlToken("reset@font"), at: 0)
            initialization.insert(controlToken("baren@init@family@series"), at: 0)
        }
        try push(initialization)
        try useNamedHookOnce("begindocument/before")
    }

    func endDocumentFromMacro() throws {
        guard document else { throw fail("Document end before begin of document") }
        guard environmentStack.isEmpty else {
            throw fail("Unclosed environment: " + environmentStack.last!.name)
        }
        try startDocumentHook(.end)
    }
}
