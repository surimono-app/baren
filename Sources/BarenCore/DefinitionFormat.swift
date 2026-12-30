#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// An experimental, package-only profile for loading a set of declarations
/// once and typesetting independent documents in the same virtual project.
/// Callers can cover both preparation and compilation with one Baren.withTimeLimit.
package struct FormatProject {
    private let project: ProjectInputs
    private let format: DefinitionFormat
    private let identity: Identity?
    package let disposition: Disposition

    package init(sources: [String], files: [String: String], byteFiles: [String: Data] = [:],
                 fontProfile: BarenFontProfile, engineProfile: BarenEngineProfile,
                 identity: Identity? = nil, restoring archive: Archive? = nil) throws {
        try JobDeadline.check()
        let project = try ProjectInputs(files: files, byteFiles: byteFiles)
        self.project = project
        self.identity = identity
        try identity?.validate(in: project)
        let inputs = try DefinitionFormat.inputs(sources, in: project, engine: engineProfile)
        if let archive {
            guard let identity else { throw BarenError("Missing definition format identity") }
            do {
                format = try archive.restore(inputs, in: project, fonts: fontProfile,
                                             engine: engineProfile, identity: identity)
                disposition = .restored
                return
            } catch let miss as FormatMiss {
                disposition = .rebuilt(miss)
            }
        } else {
            disposition = .prepared
        }
        format = try DefinitionFormat.read(inputs, in: project, fonts: fontProfile, engine: engineProfile)
    }

    package func archive() throws -> Archive {
        guard let identity else { throw BarenError("Missing definition format identity") }
        return try Archive.save(format, identity: identity)
    }

    package func compile(entry: String, maxPasses: Int = 5,
                         readerLayout: ReaderPageLayout? = nil) throws -> CompilationOutput {
        try Baren.compileProject(entry: entry, project: project, maxPasses: maxPasses,
                                 fontProfile: format.fonts, engineProfile: format.engine,
                                 readerLayout: readerLayout, definitionFormat: format).output
    }
}

/// A sparse overlay on the built-in format. Only new control words are
/// permitted. Never transplant a job, its readers, open streams or page state.
struct DefinitionFormat {
    struct Binding {
        let name: String
        let value: Value
        enum Value {
            case macro(TeXMacro)
            case font(FontInstance, external: Data?)
        }
    }
    let fonts: BarenFontProfile
    let engine: BarenEngineProfile
    struct Input {
        let path: String
        let text: String
    }
    let sources: [Input]
    let bindings: [Binding]

    static let maxBytes = 65_536
    static let maxBindings = 512

    static func inputs(_ paths: [String], in project: ProjectInputs, engine: BarenEngineProfile) throws -> [Input] {
        guard engine.usesPDFTeXPrimitives, (1...32).contains(paths.count) else {
            throw BarenError("Definition format requires 1 to 32 sources and a pdfTeX-compatible engine")
        }
        var sources: [Input] = []
        var bytes = 0
        for path in paths {
            try JobDeadline.check()
            guard try ProjectInputs.relativePath(path).utf8.elementsEqual(path.utf8),
                  !sources.contains(where: { $0.path == path }),
                  let input = try project.readIfPresent(path), case .text(let text) = input.file else {
                throw BarenError("Expected a unique, canonical text format source: " + path)
            }
            bytes += text.utf8.count
            guard bytes <= maxBytes else { throw BarenError("Definition format input exceeds 64 KiB") }
            sources.append(Input(path: path, text: text))
        }
        return sources
    }

    static func read(_ sources: [Input], in project: ProjectInputs, fonts: BarenFontProfile,
                     engine: BarenEngineProfile) throws -> Self {
        let job = EngineJob(project: project, fontProfile: fonts, engineProfile: engine)
        try job.installKernelConditionals()
        var bindings: [Binding] = []
        var ended = false
        for (index, source) in sources.enumerated() {
            try JobDeadline.check()
            let (path, text) = (source.path, source.text)
            try job.chargeInput(text.utf8.count, for: .source(path))
            let reader = TeXReader(file: path, text: text)
            job.frames.append(TeXFrame(reader, restoreAt: nil))
            while let token = try job.raw() {
                if token.symbol.category == 10 || token.symbol == .control("par") { continue }
                guard !ended else { throw job.fail("Material after format dump", at: token.point) }
                if token.symbol == .control("dump") {
                    guard index == sources.count - 1 else {
                        throw job.fail("Format dump must end the last source", at: token.point)
                    }
                    ended = true
                    continue
                }
                guard bindings.count < maxBindings else {
                    throw job.fail("Definition format binding limit exceeded", at: token.point)
                }
                try JobDeadline.check()
                bindings.append(try job.readFormatBinding(startingAt: token))
            }
        }
        guard ended else { throw job.fail("Missing format dump") }
        return Self(fonts: fonts, engine: engine, sources: sources, bindings: bindings)
    }

    func install(in job: EngineJob) throws {
        guard job.fontProfile == fonts, job.engineProfile == engine, job.frames.isEmpty else {
            throw job.fail("Incompatible definition format")
        }
        for source in sources { try job.chargeInput(source.text.utf8.count, for: .source(source.path)) }
        for binding in bindings {
            try JobDeadline.check()
            let symbol = TeXSymbol.control(binding.name)
            guard !job.isDefined(symbol) else { throw job.fail("Definition format name conflict: " + binding.name) }
            switch binding.value {
            case .macro(let macro):
                job.assign(symbol, .macro(macro), global: true)
            case .font(let font, let external):
                // No input frames are open. The primitive therefore installs
                // the design size, with its usual NFSS and identifier effects.
                try job.definePhysicalFont(font.name, selector: symbol, global: true)
                guard case .textFont(let actual)? = job.state.definitions[symbol], actual == font,
                      job.nfssFonts.externalMetrics[font.name]?.input.file.originalBytes == external else {
                    throw job.fail("Changed format font: " + font.name)
                }
            }
        }
    }
}

extension DefinitionFormat {
    static func isControlWord(_ key: String) -> Bool {
        !key.isEmpty && key != "dump" && key.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) }
    }

    static func isFontByte(_ c: UInt32) -> Bool {
        (65...90).contains(c) || (97...122).contains(c) || (48...57).contains(c) || c == 45
    }
}

extension EngineJob {
    fileprivate func readFormatBinding(startingAt first: TeXToken) throws -> DefinitionFormat.Binding {
        var command = first
        var prefixes: AssignmentPrefixes = []
        while case .control(let name) = command.symbol, let bit = AssignmentPrefixes.named(name) {
            prefixes.insert(bit)
            command = try nonspace("format declaration")
        }
        guard case .control(let name) = command.symbol, ["def", "gdef", "font"].contains(name) else {
            throw fail("Unsupported declaration in definition format", at: command.point)
        }
        let target = try nonspace("format control word")
        guard case .control(let key) = target.symbol, DefinitionFormat.isControlWord(key),
              !isDefined(target.symbol) else {
            throw fail("Expected a new control word in definition format", at: target.point)
        }
        if name == "font" {
            guard !prefixes.hasMacroOnlyPrefix else { throw fail("Invalid format font prefix") }
            let physical = try readFormatFontName()
            let size = try definitionMetrics(physical).designSizeSP
            let font = FontInstance(name: physical, size: size)
            assign(target.symbol, .textFont(font), global: true)
            return .init(name: key, value: .font(font, external: nfssFonts.externalMetrics[physical]?.input.file.originalBytes))
        }
        try push([target])
        try define(name, global: true, prefixes: prefixes)
        guard case .macro(let macro)? = state.definitions[target.symbol] else {
            throw fail("Expected a macro in definition format", at: target.point)
        }
        return .init(name: key, value: .macro(macro))
    }

    /// Literal "font control-word = tfm-name relax" only. The usual filename
    /// and dimension scanners can execute code outside the declaration set.
    private func readFormatFontName() throws -> String {
        guard try nonspace("format font equals").symbol == .character("=", 12) else {
            throw fail("Expected = before format font name")
        }
        var name = ""
        var item = try nonspace("format font name")
        while case .character(let scalar, _) = item.symbol, DefinitionFormat.isFontByte(scalar.value) {
            name.unicodeScalars.append(scalar)
            item = try take("format font terminator")
        }
        if item.symbol.category == 10 { item = try nonspace("format font terminator") }
        guard !name.isEmpty, item.symbol == .control("relax") else {
            throw fail("Expected a literal format font name followed by relax", at: item.point)
        }
        return name
    }
}
