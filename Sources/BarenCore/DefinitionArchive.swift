#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Cache failures are separate from errors reading the current input.
/// A miss rebuilds from the supplied project, never from archived source.
package enum FormatMiss: String, Error, Sendable {
    case invalid, version, implementation, authority, engine, source, font
}

extension FormatProject {
    package enum Disposition: Equatable {
        case prepared, restored, rebuilt(FormatMiss)
    }

    /// The host owns the current authorization and the trusted cache index.
    /// implementation identifies the engine, kernel AND embedded resources,
    /// e.g. their source tree hash across builds for different architectures.
    package struct Identity {
        let implementation: String
        let authority: String
        private let versions: [String: String]

        package init(implementation: String, authority: String, versions: [String: String] = [:]) throws {
            guard (1...1024).contains(implementation.utf8.count),
                  (1...1024).contains(authority.utf8.count), versions.count <= ProjectInputs.fileCountLimit else {
                throw BarenError("Invalid definition format identity")
            }
            for (key, version) in versions {
                guard try ProjectInputs.relativePath(key).utf8.elementsEqual(key.utf8),
                      (1...1024).contains(version.utf8.count) else {
                    throw BarenError("Invalid definition format revision")
                }
            }
            self.implementation = implementation
            self.authority = authority
            self.versions = versions
        }

        func validate(in project: ProjectInputs) throws {
            // Check the host's path spellings even on a cold preparation.
            for path in versions.keys.sorted() { try project.checkPathSpelling(path) }
        }

        func version(_ path: String) -> String { versions[path] ?? "" }
    }

    /// Internal cache of precompiled definitions, not a TeX input format.
    /// Only the host may supply a digest from a previously successful save.
    /// A digest read from the same untrusted file would not establish trust.
    package struct Archive {
        package let contents: Data
        package let trustedSHA256: String

        package init(contents: Data, trustedSHA256: String) {
            self.contents = contents
            self.trustedSHA256 = trustedSHA256
        }
    }
}

extension FormatProject.Archive {
    private typealias Binding = DefinitionFormat.Binding

    static func save(_ format: DefinitionFormat, identity: FormatProject.Identity) throws -> Self {
        try JobDeadline.check()
        var w = FormatWire.Writer()
        w.bytes += FormatWire.magic
        try w.number(FormatWire.version)
        try w.string(identity.implementation)
        try w.string(identity.authority)
        try w.string(format.engine.rawValue)
        try w.string(format.fonts.rawValue)
        try w.number(format.sources.count)
        var indices: [String: Int] = [:]
        for (i, input) in format.sources.enumerated() {
            try JobDeadline.check()
            indices[input.path] = i
            try w.string(input.path)
            try w.string(identity.version(input.path))
            try w.string(DisplayCatalogDigest.sha256(Data(input.text.utf8)))
        }
        try w.number(format.bindings.count)
        var checked: Set<String> = []
        for item in format.bindings {
            try JobDeadline.check()
            try w.string(item.name)
            switch item.value {
            case .macro(let definition):
                w.bytes.append(0)
                try w.macro(definition, indices: indices)
            case .font(let font, let external):
                w.bytes.append(1)
                try w.string(font.name)
                try w.number(Int(font.size))
                if checked.insert(font.name).inserted {
                    // Multiple aliases can name a single physical font.
                    // Never copy its metric bytes into the archive.
                    try w.string(external.map(DisplayCatalogDigest.sha256) ?? "")
                    try w.string(external != nil ? identity.version(font.name + ".tfm") : "")
                }
            }
        }
        guard w.bytes.count <= FormatWire.byteLimit else { throw FormatMiss.invalid }
        let contents = Data(w.bytes)
        let digest = DisplayCatalogDigest.sha256(contents)
        try JobDeadline.check()
        return Self(contents: contents, trustedSHA256: digest)
    }

    func restore(_ inputs: [DefinitionFormat.Input], in project: ProjectInputs, fonts: BarenFontProfile,
                 engine: BarenEngineProfile, identity: FormatProject.Identity) throws -> DefinitionFormat {
        try JobDeadline.check()
        guard contents.count <= FormatWire.byteLimit, trustedSHA256.utf8.count == 64,
              DisplayCatalogDigest.sha256(contents) == trustedSHA256 else { throw FormatMiss.invalid }
        try JobDeadline.check()
        var r = try FormatWire.Reader(contents)
        for expected in FormatWire.magic {
            guard try r.byte() == expected else { throw FormatMiss.invalid }
        }
        guard try r.word() == FormatWire.version else { throw FormatMiss.version }
        guard try r.string(max: 1024).utf8.elementsEqual(identity.implementation.utf8) else {
            throw FormatMiss.implementation
        }
        guard try r.string(max: 1024).utf8.elementsEqual(identity.authority.utf8) else {
            throw FormatMiss.authority
        }
        guard try r.string(max: 32) == engine.rawValue else { throw FormatMiss.engine }
        guard let savedFonts = BarenFontProfile(rawValue: try r.string(max: 32)) else { throw FormatMiss.invalid }
        guard try r.number(max: 32) == inputs.count else { throw FormatMiss.source }
        for input in inputs {
            try JobDeadline.check()
            guard try r.string(max: 1024).utf8.elementsEqual(input.path.utf8),
                  try r.string(max: 1024).utf8.elementsEqual(identity.version(input.path).utf8),
                  try r.string(max: 64) == DisplayCatalogDigest.sha256(Data(input.text.utf8)) else {
                throw FormatMiss.source
            }
        }
        // Decode into a separate job. Never expose a partial restore to
        // the next pass, even on a late dependency change or cancellation.
        let job = EngineJob(project: project, fontProfile: fonts, engineProfile: engine)
        try job.installKernelConditionals()
        let paths = inputs.map(\.path)
        var bindings: [Binding] = []
        var names: Set<String> = []
        var checked: Set<String> = []
        for _ in 0..<(try r.number(max: DefinitionFormat.maxBindings)) {
            try JobDeadline.check()
            let name = try r.string()
            guard DefinitionFormat.isControlWord(name), names.insert(name).inserted,
                  !job.isDefined(.control(name)) else { throw FormatMiss.invalid }
            let value: Binding.Value
            switch try r.byte() {
            case 0:
                guard let macro = try JobDeadline.attempt({ try r.macro(in: paths, job: job) }) else {
                    throw FormatMiss.invalid
                }
                value = .macro(macro)
            case 1:
                guard savedFonts == fonts else { throw FormatMiss.font }
                let physical = try r.string()
                guard !physical.isEmpty, physical.unicodeScalars.allSatisfy({
                    DefinitionFormat.isFontByte($0.value)
                }) else { throw FormatMiss.invalid }
                let size = Int64(try r.number(max: (1 << 27) - 1))
                guard let metrics = try JobDeadline.attempt({ try job.definitionMetrics(physical) }),
                      metrics.designSizeSP == size else { throw FormatMiss.font }
                let external = job.nfssFonts.externalMetrics[physical]?.input.file.originalBytes
                if checked.insert(physical).inserted {
                    let fingerprint = external.map(DisplayCatalogDigest.sha256) ?? ""
                    let revision = external != nil ? identity.version(physical + ".tfm") : ""
                    guard try r.string(max: 64) == fingerprint,
                          try r.string(max: 1024).utf8.elementsEqual(revision.utf8) else { throw FormatMiss.font }
                }
                value = .font(FontInstance(name: physical, size: size), external: external)
            default: throw FormatMiss.invalid
            }
            bindings.append(.init(name: name, value: value))
        }
        guard r.atEnd else { throw FormatMiss.invalid }
        try JobDeadline.check()
        return DefinitionFormat(fonts: fonts, engine: engine, sources: inputs, bindings: bindings)
    }
}
