// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

// A version owns a snapshot of the declared symbol fonts and independent
// alphabets. A copy made with \let must survive subsequent changes to the
// source version. Retain the same tokens that \meaning and \ifx can observe.
struct NFSSMathVersion {
    enum Selector: Equatable {
        case symbol(String, Int)
        case alphabet(String)
    }

    struct Entry {
        let selector: Selector
        let face: String
    }

    var entries: [Entry] = []

    var symbolCount: Int {
        entries.reduce(0) { total, entry in
            if case .symbol = entry.selector { return total + 1 }
            return total
        }
    }

    mutating func put(_ selector: Selector, face: String) {
        let entry = Entry(selector: selector, face: face)
        if let index = entries.firstIndex(where: { $0.selector == selector }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
    }
}

extension EngineJob {
    private func versionProgram(_ version: String) throws -> NFSSMathVersion {
        guard case .macro(let macro)? = getMeaning(controlToken("mv@" + version)),
              let program = macro.mathVersionProgram else {
            throw fail("Unsupported or undefined math version program: " + version)
        }
        return program
    }

    private func installVersion(_ version: String, program: NFSSMathVersion) throws {
        var body: [TeXToken] = []
        for entry in program.entries {
            switch entry.selector {
            case let .symbol(name, _):
                body += [controlToken("getanddefine@fonts"), controlToken("sym" + name), controlToken(entry.face)]
            case .alphabet(let name):
                let selector = controlToken(name + " ")
                let encoding = String(entry.face.prefix { $0 != "/" })
                body += [controlToken("install@mathalphabet"), selector,
                         TeXToken(symbol: .character("{", 1), point: point),
                         controlToken("select@group"), selector, controlToken("M@" + encoding), controlToken(entry.face),
                         TeXToken(symbol: .character("}", 2), point: point)]
            }
        }
        try spend(body.count)
        var macro = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
        macro.mathVersionProgram = program
        assign(.control("mv@" + version), .macro(macro), global: true)
        // A declaration after a preamble box schedules a fresh setup. The
        // packed box retains its old glyphs, even when a family is reused.
        if mathFonts.installed.program != nil, mathFonts.installed.name == version {
            setTokenMacro("glb@currsize", [], global: true)
        }
    }

    private func refreshVersionList() throws {
        try spend(2 * mathFonts.versionNames.count)
        setTokenMacro("version@list", mathFonts.versionNames.flatMap {
            [controlToken("version@elt"), controlToken("mv@" + $0)]
        }, global: true)
    }

    private func refreshMathGroups() {
        guard let defaults = mathFonts.defaults else { return }
        var groups: [TeXToken] = [], alphabets: [TeXToken] = []
        for entry in defaults.entries {
            switch entry.selector {
            case let .symbol(name, _):
                groups += [controlToken("group@elt"), controlToken("sym" + name), controlToken(entry.face)]
            case .alphabet(let name):
                let encoding = String(entry.face.prefix { $0 != "/" })
                alphabets += [controlToken("alpha@elt"), controlToken(name + " "),
                              controlToken("M@" + encoding), controlToken(entry.face)]
            }
        }
        setTokenMacro("group@list", groups, global: true)
        setTokenMacro("alpha@list", alphabets, global: true)
    }

    func initializeMathVersions() throws {
        let families = Self.mathFamilies.sorted { $0.value < $1.value }
        let independent = ["mathbf", "mathsf", "mathit", "mathtt"]
        guard state.counts[10, default: 0] >= 138, Set(independent) == Set(mathFonts.alphabets.faces.keys),
              Set(families.map(\.value)) == Set(mathFonts.symbolFaces.keys),
              Set(mathFonts.symbolFaces.keys) == Set(mathFonts.boldSymbolFaces.keys) else {
            throw fail("Inconsistent kernel math groups or count registers")
        }
        assign(.control("e@mathgroup@top"), .characterConstant(16), global: true)
        assign(.control("c@localmathalphabets"), .countRegister(136), global: true)
        try writeCount(136, value: 2, global: true)
        for (version, register) in [("normal", 137), ("bold", 138)] {
            let faces = version == "normal" ? mathFonts.symbolFaces : mathFonts.boldSymbolFaces
            var program = NFSSMathVersion()
            for (name, index) in families {
                guard let face = faces[index] else { throw fail("Incomplete initial symbol fonts") }
                program.put(.symbol(name, index), face: face)
            }
            for name in independent {
                guard let face = mathFonts.alphabets.faces[name]?[version] else {
                    throw fail("Incomplete initial math alphabet")
                }
                program.put(.alphabet(name), face: face)
            }
            setTokenMacro("mv@" + version + "@reset", [], global: true)
            setTokenMacro("g__nfss_frozen_mv_" + version + "_tl", [], global: true)
            assign(.control("c@mv@" + version), .countRegister(register), global: true)
            try writeCount(register, value: Int64(families.count), global: true)
            try installVersion(version, program: program)
            if version == "normal" { mathFonts.defaults = program }
        }
        refreshMathGroups()
        try refreshVersionList()
        preambleOnly.append(.control("DeclareMathVersion"))
    }

    private func versionCounter(_ version: String) throws -> Int {
        guard case .countRegister(let number)? = getMeaning(controlToken("c@mv@" + version)) else {
            throw fail("Missing math version count: " + version)
        }
        return number
    }

    func declareMathVersion() throws {
        // Preamble commands are still active during the begin-document
        // hook, where fontaxes copies normal and bold with \let.
        guard (!document || hookRegistry.documentHook(.begin)?.phase == .running),
              let defaults = mathFonts.defaults else {
            throw fail("DeclareMathVersion can be used only in the preamble")
        }
        let name = try textArg()
        guard !name.isEmpty else { throw fail("Expected a math version name") }
        if !mathFonts.versionNames.contains(name) {
            let counter = TeXSymbol.control("c@mv@" + name)
            guard availableForDefinition(counter), try hasKernelMeaning(controlToken("newcount"), named: "newcount") else {
                throw fail("Unsupported math version counter allocation: " + name)
            }
            try allocateRegister(counter, counter: 10, meaning: TeXMeaning.countRegister)
            mathFonts.versionNames.append(name)
            try refreshVersionList()
            setTokenMacro("mv@" + name + "@reset", [])
        }
        setTokenMacro("g__nfss_frozen_mv_" + name + "_tl", [])
        try writeCount(versionCounter(name), value: Int64(defaults.symbolCount), global: true)
        try installVersion(name, program: defaults)
        mathFonts.allocations.removeValue(forKey: name)
    }

    // A declaration updates the defaults and all existing versions. A
    // Set... command edits only its named version, even after a \let copy.
    func updateMathVersions(_ selector: NFSSMathVersion.Selector, face: String?, only: String? = nil) throws {
        guard var defaults = mathFonts.defaults else { return }
        let newSymbol: Bool
        if case .symbol = selector {
            newSymbol = !defaults.entries.contains { $0.selector == selector }
        } else { newSymbol = false }
        func edit(_ program: inout NFSSMathVersion) {
            if let face { program.put(selector, face: face) }
            else { program.entries.removeAll { $0.selector == selector } }
        }
        if only == nil {
            edit(&defaults)
            mathFonts.defaults = defaults
            refreshMathGroups()
        }
        for version in only.map({ [$0] }) ?? mathFonts.versionNames {
            var program = try versionProgram(version)
            edit(&program)
            try installVersion(version, program: program)
            if newSymbol {
                let register = try versionCounter(version)
                try writeCount(register, value: state.counts[register, default: 0] + 1, global: true)
            }
        }
    }

    // Only \glb@settings executes the current meaning of \mv@... .
    // A later \let does not replace the installed fonts or selectors until
    // the next size/version setup, including a surrounding group's restore.
    func activateMathVersion() throws {
        let version = state.mathVersion
        if mathFonts.defaults != nil, !isDefined(.control("mv@" + version + "@reset")) {
            throw fail("Missing math version reset: " + version)
        }
        let program = mathFonts.defaults == nil ? nil : try versionProgram(version)
        mathFonts.installed = .init(name: version, program: program)
    }

    func versionFaces() throws -> [Int: String] {
        let installed = mathFonts.installed
        guard mathFonts.defaults != nil else {
            return installed.name == "normal" ? mathFonts.symbolFaces : mathFonts.boldSymbolFaces
        }
        let program = try installed.program ?? versionProgram(installed.name)
        var faces: [Int: String] = [:]
        for entry in program.entries {
            switch entry.selector {
            case let .symbol(_, index): faces[index] = entry.face
            case .alphabet(let name):
                if let index = mathFonts.allocations[installed.name]?[name], mathFonts.alphabets.faces[name] != nil {
                    faces[index] = entry.face
                }
            }
        }
        return faces
    }

    func allocateVersionAlphabet(_ name: String, pickup: [TeXSymbol]?) throws -> Int {
        let version = mathFonts.installed.name
        guard version == state.mathVersion else {
            throw fail("Cannot allocate a math alphabet during a deferred version switch")
        }
        let register = try versionCounter(version)
        let next = Int(state.counts[register, default: 0])
        guard (0..<16).contains(next), try versionFaces()[next] == nil else {
            throw fail("No available four-bit math family in version " + version)
        }
        guard case .countRegister(let local)? = getMeaning(controlToken("c@localmathalphabets")) else {
            throw fail("Missing local math alphabet count")
        }
        let limit: Int64 = engineProfile.isJapanese ? 256 : 16
        let temporary = !document || Int64(next) >= limit - state.counts[local, default: 0]
        if let pickup {
            guard !temporary, version == "normal", let face = Self.normalPickupAlphabets[name],
                  mathFonts.alphabets.faces[name]?[version] == face,
                  mathFonts.installed.program?.entries.contains(where: { entry in
                      if case .alphabet(let value) = entry.selector {
                          return value == name && entry.face == face
                      }
                      return false
                  }) == true else { throw fail("Unsupported alphabet during NFSS pickup: " + name) }
            try executeAlphabetPickup(pickup, family: next, face: face)
            guard state.counts[register, default: 0] == Int64(next), mathFonts.installed.name == version,
                  state.mathVersion == version, try versionCounter(version) == register else {
                throw fail("Changed math alphabet allocation during NFSS pickup")
            }
        }
        if temporary, temporaryAlphabetStarts[version] == nil {
            temporaryAlphabetStarts[version] = next
        }
        try writeCount(register, value: Int64(next + 1), global: true)
        mathFonts.allocations[version, default: [:]][name] = next
        return next
    }

    // Preamble allocations are temporary. In a document NFSS keeps the
    // last localmathalphabets slots for reuse after the formula is packed.
    func releaseTemporaryAlphabets() throws {
        guard !temporaryAlphabetStarts.isEmpty else { return }
        if !document, groups.contains(where: { $0.kind == .mathShift }) { return }
        for version in temporaryAlphabetStarts.keys.sorted() {
            guard let start = temporaryAlphabetStarts[version] else { continue }
            mathFonts.allocations[version] = mathFonts.allocations[version]?.filter { $0.value < start }
            try writeCount(versionCounter(version), value: Int64(start), global: true)
        }
        temporaryAlphabetStarts.removeAll()
    }
}
