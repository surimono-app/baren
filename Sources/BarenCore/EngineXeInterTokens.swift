// A pair of class numbers addresses a token register, independent of
// numbered registers. Class 4095 marks a run boundary. Class 4096 is
// ignored by transitions and cannot be one of the two operands.
struct XeClassPair: Hashable {
    let left: Int
    let right: Int
}

struct XeInterCharacterTokens {
    private var lists: [XeClassPair: [TeXToken]] = [:]
    private var inherited = false

    mutating func beginScope() { inherited = !lists.isEmpty }

    subscript(_ pair: XeClassPair) -> [TeXToken] {
        get { lists[pair] ?? [] }
        set {
            if newValue.isEmpty { lists.removeValue(forKey: pair) }
            else { lists[pair] = newValue }
            inherited = false
        }
    }

    func writeCost(_ pair: XeClassPair, clearing: Bool) -> Int? {
        guard clearing || lists.count < 4096 || lists[pair] != nil else { return nil }
        return inherited ? lists.count + 1 : 1
    }
}

extension EngineJob {
    func installPlainInterTokens() {
        // TeX Live's plain format has fifteen predefined pairs for
        // ordinary characters, ideographs, openers and closers.
        for left in 0...3 {
            for right in 0...3 where left != 0 || right != 0 {
                let glue = left == 0 || right == 0 ? "xtxHanSpace" : "xtxHanGlue"
                let noBreak = (left == 2) != (right == 3)
                var list: [TeXToken] = []
                if noBreak { list.append(controlToken("nobreak")) }
                list.append(controlToken(glue))
                state.xeInterTokens[XeClassPair(left: left, right: right)] = list
            }
        }
        state.xeInterTokens.beginScope()
    }

    func xeClassPair(deferBranchAt depth: Int? = nil) throws -> XeClassPair {
        func operand() throws -> Int {
            let code = try integer(deferBranchAt: depth)
            guard (0...4095).contains(code) else { throw fail("XeTeX class pair operand outside 0...4095") }
            return code
        }
        return try XeClassPair(left: operand(), right: operand())
    }

    func assignXeInterTokens(global: Bool) throws {
        let pair = try xeClassPair()
        try scanOptionalEquals()
        try returnEmptyTokenFrames()
        let (_, value) = try tokenListValue(wrapOutput: false)
        func check(_ table: XeInterCharacterTokens) throws {
            guard let cost = table.writeCost(pair, clearing: value.isEmpty) else {
                throw fail("Too many XeTeX inter-character token lists")
            }
            try spend(cost)
        }
        try check(state.xeInterTokens)
        if global {
            for i in saved.indices { try check(saved[i].xeInterTokens) }
            for i in saved.indices { saved[i].xeInterTokens[pair] = value }
        }
        state.xeInterTokens[pair] = value
    }
}
