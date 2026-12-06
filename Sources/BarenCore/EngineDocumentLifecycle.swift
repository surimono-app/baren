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
        documentInitializationStarted = true
        beginningDocument = true
        try push([controlToken("@expl@sys@load@backend@@"), controlToken("baren@begindocument")])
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
