// A plain format starts with several large CJK ranges. XeLaTeX starts
// with zeroes and can build comparable ranges one character at a time.
// Keep only explicit assignments, including overrides back to zero.
struct XeCharacterClasses {
    struct Run {
        let start: UInt32
        let end: UInt32
        let value: Int
    }

    // Plan before mutating the live or saved scopes. A single assignment
    // can split a run into three parts, or join two neighboring runs.
    struct Edit {
        let removed: Range<Int>
        let replacement: [Run]
        let cost: Int
    }

    private var runs: [Run] = []
    private var inherited = false
    mutating func beginScope() { inherited = !runs.isEmpty }

    private func firstAfter(_ code: UInt32) -> Int {
        guard let last = runs.last, last.start > code else { return runs.count }
        var low = 0, high = runs.count
        while low < high {
            let mid = (low + high) / 2
            if runs[mid].start <= code { low = mid + 1 }
            else { high = mid }
        }
        return low
    }

    func value(_ code: UInt32, format: XeCharacterFormat?) -> Int {
        let end = firstAfter(code)
        if end > 0, code <= runs[end - 1].end { return runs[end - 1].value }
        guard format == .plain else { return 0 }
        let table = XeCharacterTables.plainClasses
        var low = 0, high = table.count
        while high - low > 1 {
            let mid = (low + high) / 2
            if table[mid] >> 9 <= code { low = mid }
            else { high = mid }
        }
        return Int(table[low] & 511)
    }

    func edit(_ code: UInt32, value: Int) -> Edit? {
        var right = firstAfter(code)
        var left = right
        var first = code, last = code
        var before: Run?, after: Run?
        if left > 0, runs[left - 1].end >= code {
            left -= 1
            let old = runs[left]
            if old.value == value { return nil }
            if old.start < code { before = Run(start: old.start, end: code - 1, value: old.value) }
            if code < old.end { after = Run(start: code + 1, end: old.end, value: old.value) }
        }
        if left > 0, runs[left - 1].end + 1 == code, runs[left - 1].value == value {
            left -= 1
            first = runs[left].start
        }
        if right < runs.count, runs[right].start == code + 1, runs[right].value == value {
            last = runs[right].end
            right += 1
        }
        var replacement: [Run] = []
        if let before { replacement.append(before) }
        replacement.append(Run(start: first, end: last, value: value))
        if let after { replacement.append(after) }
        let removed = left..<right
        let moved = removed.count == replacement.count ? 0 : runs.count - right
        return Edit(removed: removed, replacement: replacement,
                    cost: 1 + moved + (inherited ? runs.count : 0))
    }

    func fits(_ edit: Edit) -> Bool {
        runs.count - edit.removed.count + edit.replacement.count <= 4096
    }

    mutating func apply(_ edit: Edit) {
        runs.replaceSubrange(edit.removed, with: edit.replacement)
        inherited = false
    }
}

extension EngineJob {
    func xeCharacterClass(_ code: UInt32) -> Int {
        state.xeClasses.value(code, format: xeCharacterFormat)
    }

    private func checkedClassEdit(_ table: XeCharacterClasses, _ code: UInt32,
                                  _ value: Int) throws -> XeCharacterClasses.Edit? {
        guard let edit = table.edit(code, value: value) else { return nil }
        guard table.fits(edit) else { throw fail("Too many XeTeX character class ranges") }
        try spend(edit.cost)
        return edit
    }

    // XeTeX stores the space factor and class in one word. A global
    // assignment to either field retains the current value of both.
    // Only space factors need to be copied into layout events.
    func assignXeCharacterClass(global: Bool) throws {
        let code = try categoryOperand().value
        let factor = state.spaceFactorCodes[code]
        try scanOptionalEquals()
        let value = try integer()
        guard (0...4096).contains(value) else { throw fail("XeTeX character class outside 0...4096") }
        let edit = try checkedClassEdit(state.xeClasses, code, value)
        if global {
            for i in saved.indices where saved[i].spaceFactorCodes[code] != factor {
                try spend(saved[i].spaceFactorCodes.copyCost)
            }
            try persistXeCharacterClass(value, for: code)
            runningPagePacking?.recordSpaceFactor(code, global: true)
            for i in saved.indices where saved[i].spaceFactorCodes[code] != factor {
                saved[i].spaceFactorCodes[code] = factor
            }
        }
        if let edit { state.xeClasses.apply(edit) }
    }

    func persistXeCharacterClass(_ value: Int, for code: UInt32) throws {
        var edits: [(Int, XeCharacterClasses.Edit)] = []
        for i in saved.indices where saved[i].xeClasses.value(code, format: xeCharacterFormat) != value {
            if let edit = try checkedClassEdit(saved[i].xeClasses, code, value) {
                edits.append((i, edit))
            }
        }
        for (i, edit) in edits { saved[i].xeClasses.apply(edit) }
    }
}
