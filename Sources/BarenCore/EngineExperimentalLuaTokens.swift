extension EngineJob {
    private static let experimentalLuaTokenByteLimit = 1_048_576

    func experimentalTokenIsDefined(_ bytes: [UInt8]?) throws -> Bool {
        guard let symbol = try experimentalLuaControl(bytes) else { return false }
        switch try experimentalLuaMeaning(symbol) {
        case .undefined?: return false
        case nil: return isImplicitlyDefined(symbol)
        default: return true
        }
    }

    func experimentalTokenMacro(_ bytes: [UInt8]?, checkpoint: () throws -> Void) throws -> [UInt8]? {
        guard let symbol = try experimentalLuaControl(bytes),
              case .macro(let macro)? = try experimentalLuaMeaning(symbol) else { return nil }
        return try experimentalLuaReplacement(macro, checkpoint: checkpoint)
    }

    private func experimentalLuaControl(_ input: [UInt8]?) throws -> TeXSymbol? {
        try spend()
        guard let input, !input.isEmpty else { return nil }
        guard input.count <= Self.experimentalLuaTokenByteLimit else {
            throw fail("Experimental Lua control sequence name is too long")
        }
        try spend(input.count)
        guard !input.contains(0), let name = String(validating: input, as: UTF8.self) else { return nil }
        guard input.allSatisfy({ $0 < 128 }) else {
            throw fail("Non-ASCII control sequence name in experimental Lua token query")
        }
        guard !Self.experimentalLuaPrivateControl(name) else {
            throw fail("Reserved control sequence name in experimental Lua token query")
        }
        return .control(name)
    }

    private func experimentalLuaMeaning(_ symbol: TeXSymbol) throws -> TeXMeaning? {
        // getMeaning records a last-page dependency and definition lookup can
        // notify the math pickup probe. Neither is part of a Lua token query.
        let meaning = state.definitions.peek(symbol)
        if case .alias(let original)? = meaning,
           let name = original.name, Self.experimentalLuaPrivateControl(name) {
            throw fail("Reserved control sequence meaning in experimental Lua token query")
        }
        return meaning
    }

    private static func experimentalLuaPrivateControl(_ name: String) -> Bool {
        name.hasPrefix("baren@") || name.hasPrefix("baren:") || name.contains("__baren_")
    }

    private func experimentalLuaReplacement(_ macro: TeXMacro, checkpoint: () throws -> Void) throws -> [UInt8] {
        let body = macro.body
        let escapeCode = state.escapeCharacter
        let escape = Unicode.Scalar(escapeCode)
        let parameterMarker = macro.parameterMarkers.last ?? .character("#", 6)
        var output: [UInt8] = []
        var terminated = false

        func append<Bytes: Collection>(_ bytes: Bytes) throws where Bytes.Element == UInt8 {
            guard !terminated else { return }
            guard bytes.count <= Self.experimentalLuaTokenByteLimit - output.count else {
                throw fail("Experimental Lua macro replacement is too long")
            }
            try spend(bytes.count)
            output.append(contentsOf: bytes)
        }

        func appendCharacter(_ scalar: Unicode.Scalar) throws {
            // The token API returns the prefix before the first NUL.
            // Keep checking the rest of the replacement for unsupported tokens.
            if scalar.value == 0 {
                terminated = true
            } else {
                try append(scalar.utf8)
            }
        }

        func unsupportedToken() -> EngineDiagnostic {
            fail("Unsupported token in experimental Lua macro replacement")
        }

        var index = 0
        var nextCheckpoint = Self.cancellationInterval
        while index < body.count {
            if index >= nextCheckpoint {
                try checkpoint()
                nextCheckpoint += Self.cancellationInterval
            }
            try spend()
            let token = body[index]
            index += 1
            guard !token.protected, !token.frozenRelax, !token.alignmentEnd else { throw unsupportedToken() }
            switch token.symbol {
            case .control("par"):
                // LuaTeX omits this exact token, including in a nested group.
                continue
            case .control(let name):
                let spelling = name.utf8
                guard !spelling.isEmpty, spelling.count <= Self.experimentalLuaTokenByteLimit else {
                    throw unsupportedToken()
                }
                if spelling.count >= Self.cancellationInterval { try checkpoint() }
                try spend(spelling.count)
                guard spelling.allSatisfy({ (1...127).contains($0) }),
                      !Self.experimentalLuaPrivateControl(name) else { throw unsupportedToken() }
                guard escapeCode < 0 || escape != nil else {
                    throw fail("Invalid escape character in experimental Lua macro replacement")
                }
                // LuaTeX's conversion stops at the first NUL escape. Still
                // validate later tokens before returning the supported prefix.
                if escapeCode == 0 { terminated = true }
                if let escape { try append(escape.utf8) }
                try append(spelling)
                if spelling.count > 1 || name.unicodeScalars.first.map({ state.categories[$0] == 11 }) == true {
                    try append(CollectionOfOne(UInt8(32)))
                }
            case .active(let scalar):
                try appendCharacter(scalar)
            case .character(_, 6):
                guard index < body.count else { throw unsupportedToken() }
                let next = body[index]
                index += 1
                guard !next.protected, !next.frozenRelax, !next.alignmentEnd else { throw unsupportedToken() }
                switch next.symbol {
                case .character(let scalar, 6):
                    try appendCharacter(scalar)
                    try appendCharacter(scalar)
                case .character(let digit, 12) where digit.value >= 49 && digit.value <= 57 &&
                    Int(digit.value) - 48 <= macro.delimiters.count:
                    guard case .character(let marker, 6) = parameterMarker,
                          marker.value < 128 else { throw unsupportedToken() }
                    try appendCharacter(marker)
                    try appendCharacter(digit)
                default:
                    throw unsupportedToken()
                }
            case .character(let scalar, let category) where (1...4).contains(category) ||
                (7...8).contains(category) || (10...12).contains(category):
                try appendCharacter(scalar)
            default:
                throw unsupportedToken()
            }
        }
        return output
    }
}
