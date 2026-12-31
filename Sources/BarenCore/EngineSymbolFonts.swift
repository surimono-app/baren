// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

extension EngineJob {
    static let defaultSymbolFaces = [0: "OT1/cmr/m/n", 1: "OML/cmm/m/it", 2: "OMS/cmsy/m/n", 3: "OMX/cmex/m/n"]

    func mathFamily(named name: String) throws -> Int {
        guard case .characterConstant(let index)? = state.definitions[.control("sym" + name)],
              mathFonts.symbolFaces[index] != nil else {
            throw fail("Unknown symbol font: " + name)
        }
        return index
    }

    private func readMathFace() throws -> String {
        let encoding = try textArg(), family = try textArg(), series = try textArg(), shape = try textArg()
        guard !availableForDefinition(.control("T@" + encoding)) else { throw fail("Unknown font encoding: " + encoding) }
        return [encoding, family, series, shape].joined(separator: "/")
    }

    private func allocateMathGroup() throws -> Int {
        let current = state.counts[18] ?? 3
        guard (-1..<15).contains(current) else { throw fail("No remaining eight-bit TeX math families") }
        let next = Int(current + 1)
        try writeCount(18, value: Int64(next), global: true)
        try writeCount(21, value: Int64(next), global: false)
        return next
    }

    private func hasCurrentMathAlphabetSelector(_ name: String) -> Bool {
        guard case .macro(let macro)? = getMeaning(controlToken(name + " ")) else { return false }
        return macro.body.contains { $0.symbol == .control("baren@mathalphabet") }
    }

    // Packages such as bm allocate a raw group first. Their subsequent
    // registration appends that same group to every existing version.
    func bindAllocatedSymbolFont() throws {
        guard canUsePreambleCommands, saved.isEmpty else {
            throw fail("Binding a symbol font requires the top-level preamble")
        }
        let target = try register(argument())
        guard target.hasPrefix("sym"), target.count > 3,
              case .characterConstant(let index)? = state.definitions[.control(target)],
              (0..<16).contains(index), index == mathFonts.symbolFaces.count,
              Int64(index) <= state.counts[18, default: 3],
              mathFonts.symbolFaces[index] == nil else {
            throw fail("Expected an unused, sequential four-bit symbol font group")
        }
        let name = String(target.dropFirst(3))
        guard let defaults = mathFonts.defaults else { throw fail("Uninitialized math versions") }
        guard !defaults.entries.contains(where: { entry in
            if case .symbol(let existing, _) = entry.selector { return existing == name }
            return false
        }) else { throw fail("Symbol font name is already registered: " + name) }
        let face = try readMathFace()
        mathFonts.symbolFaces[index] = face
        mathFonts.boldSymbolFaces[index] = face
        try updateMathVersions(.symbol(name, index), face: face)
    }

    func declareSymbolFont(_ setVersion: Bool) throws {
        guard !document else { throw fail("Symbol font declarations can be used only in the preamble") }
        let name = try textArg(), version = setVersion ? try textArg() : "normal"
        let face = try readMathFace()
        guard mathFonts.versionNames.contains(version) else { throw fail("Unknown math version: " + version) }
        let index: Int
        if !availableForDefinition(.control("sym" + name)) {
            // A raw chardef or a let alias has a number, but no entry
            // under this name in the kernel's symbol font list.
            index = try mathFamily(named: name)
            if let defaults = mathFonts.defaults,
               !defaults.entries.contains(where: { $0.selector == .symbol(name, index) }) {
                throw fail("Unknown symbol font: " + name)
            }
        } else {
            guard !setVersion else { throw fail("Unknown symbol font: " + name) }
            index = try allocateMathGroup()
            assign(.control("sym" + name), .characterConstant(index), global: true)
        }
        if version == "normal" { mathFonts.symbolFaces[index] = face }
        if !setVersion || version == "bold" { mathFonts.boldSymbolFaces[index] = face }
        try updateMathVersions(.symbol(name, index), face: face, only: setVersion ? version : nil)
    }

    func declareMathAlphabet(_ command: String) throws {
        guard !document else { throw fail(command + " can be used only in the preamble") }
        let name = try register(argument()), target = TeXSymbol.control(name)
        if command == "DeclareSymbolFontAlphabet" {
            let family = try mathFamily(named: textArg())
            // The kernel tests the generated private name with two spaces,
            // rather than rejecting an ordinary public wrapper such as the
            // one installed by euscript's mathscr option. Keep the independent
            // math-alphabet registration and symbol-font binding distinct.
            let checked = TeXSymbol.control(name + "  ")
            if mathFonts.alphabets.faces[name] == nil {
                if !isDefined(checked) {
                    assign(checked, .alias(.control("relax")), global: false, applyingGlobalDefinitions: false)
                }
                guard availableForDefinition(checked) || hasCurrentMathAlphabetSelector(name) else {
                    throw fail("Math alphabet already defined: " + name)
                }
            }
            if mathFonts.alphabets.faces.removeValue(forKey: name) != nil {
                try updateMathVersions(.alphabet(name), face: nil)
                for version in mathFonts.versionNames { mathFonts.allocations[version]?.removeValue(forKey: name) }
            }
            mathFonts.alphabets.families[name] = family
        } else {
            let version = command == "SetMathAlphabet" ? try textArg() : "normal"
            let face = try readMathFace()
            guard mathFonts.versionNames.contains(version) else { throw fail("Unknown math version: " + version) }
            if command == "SetMathAlphabet" && mathFonts.alphabets.faces[name] == nil {
                if mathFonts.alphabets.families[name] != nil {
                    throw fail("SetMathAlphabet on a symbol-font alphabet is unsupported: " + name)
                }
                throw fail("Undefined math alphabet: " + name)
            }
            if command == "SetMathAlphabet" {
                mathFonts.alphabets.faces[name, default: [:]][version] = face
                try updateMathVersions(.alphabet(name), face: face, only: version)
                return
            }
            let wasAvailable = availableForDefinition(target)
            guard wasAvailable || hasCurrentMathAlphabetSelector(name) else {
                throw fail("Math alphabet already defined: " + name)
            }
            let preserveWrapper = !wasAvailable && mathFonts.alphabets.faces[name] != nil
            mathFonts.alphabets.families.removeValue(forKey: name)
            mathFonts.alphabets.faces[name] = ["normal": face, "bold": face]
            try updateMathVersions(.alphabet(name), face: face)
            // Redeclaring an independent alphabet changes its font versions.
            // The original format leaves a user-replaced public wrapper intact.
            if preserveWrapper { return }
        }
        let body = [controlToken("baren@mathalphabet")] + counterArgument(name)
        installRobust(target, meaning: .macro(TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)), global: true)
    }

    func selectMathAlphabet() throws {
        let name = try textArg()
        let index: Int
        var forwarded: [TeXToken] = []
        if let allocated = mathFonts.family(for: name) { index = allocated }
        else if mathFonts.alphabets.faces[name] != nil {
            // Installing an independent alphabet also picks three fonts,
            // even if the surrounding math size is already active.
            let pickup = try scopedFontPickup()
            try checkOmittedBodyFontHelpers(pickup == nil ? ["pickup@font", "define@newfont"] : ["define@newfont"])
            // select@group scans its fourth argument before pickup can
            // change category codes. Only the ordinary opener rebraces it.
            if document {
                let grouped = try hasKernelMeaning(controlToken("math@bgroup"), named: "math@bgroup")
                if pickup != nil || !grouped {
                    let tokens = try argument(allowParagraph: false)
                    forwarded = grouped ? braceKeyArgument(tokens) : tokens
                }
            }
            index = try allocateVersionAlphabet(name, pickup: pickup)
            // The first use can allocate a family after the size hook ran.
            // Install its three names immediately, before scanning the body.
            if engineProfile.usesPDFTeXPrimitives, fontProfile == .computerModern,
               let installed = mathFonts.lastSettings {
                let parameters = try currentMathFontParameters()
                let layout = MathLayout(baseSize: installed.size, metrics: try Self.fixedFontMetrics.get(),
                                        parameters: parameters)
                try registerMathFontIdentifiers(layout, parameters: parameters, only: index)
                mathFonts.lastSettings?.parameters = parameters
            }
        } else { throw fail("Undefined math alphabet: " + name) }
        // pLaTeX nests the Japanese and Latin alphabet commands. Each one
        // selects its own family register inside the argument group.
        let encoding = try versionFaces()[index]?.split(separator: "/").first
        let register = encoding.map { engineProfile.isKanjiEncoding(String($0)) } == true ? "jfam" : "fam"
        try push([controlToken("math@bgroup"), controlToken(register)] + symbolList(String(index), point)
                 + [controlToken("relax"), controlToken("math@egroup")] + forwarded)
    }

    func declareMathDelimiter() throws {
        guard !document else { throw fail("DeclareMathDelimiter can be used only in the preamble") }
        let target = try argument(), typeOrFamily = try argument()
        guard target.count == 1 else { throw fail("Expected a single math delimiter") }
        let symbol = target[0].symbol
        let cls: Int?, smallName: String
        if symbol.name != nil || (typeOrFamily.count == 1 && typeOrFamily[0].symbol.name.flatMap({ Self.mathClasses[$0] }) != nil) {
            cls = try declaredMathClass(typeOrFamily)
            smallName = try textArg()
        } else { cls = nil; smallName = try textValue(typeOrFamily) }
        let small = try mathFamily(named: smallName) * 256 + scanArgument(argument()) { try eightBitCharacterCode() }
        let large = try mathFamily(named: textArg()) * 256 + scanArgument(argument()) { try eightBitCharacterCode() }
        let code = small * 4096 + large
        if let name = symbol.name {
            guard let cls, try availableForDefinition(symbol) ||
                    JobDeadline.attempt({ try meaning(of: target[0]) })?.contains("\\delimiter") == true else {
                throw fail("Math delimiter is already defined: " + name)
            }
            let hex = String(cls * 0x1000000 + code, radix: 16, uppercase: true)
            let digits = String(repeating: "0", count: 7 - hex.count) + hex
            let body = [controlToken("delimiter")] + symbolList("\"" + digits + " ", point)
            assign(symbol, .macro(TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil, isProtected: true)), global: true)
        } else if let scalar = symbol.literal?.unicodeScalars.first, scalar.value <= 255 {
            let index = Int(scalar.value)
            if let cls { try assignMathCode(cls * 4096 + small, to: index, delimiter: false, global: true) }
            try assignMathCode(code, to: index, delimiter: true, global: true)
        } else { throw fail("Expected an eight-bit math delimiter") }
    }
}
