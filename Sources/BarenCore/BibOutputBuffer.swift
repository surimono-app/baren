// BibTeX breaks an overlong line during write$, even if the style never
// executes newline$. A long unbreakable word can exceed the nominal width.
struct BibOutputBuffer {
    // upBibTeX keeps a space after a multibyte character on its line. pTeX and
    // upTeX ignore the end of a line there, so a break would lose the space.
    let japanese: Bool
    private var pending: [UInt8] = []
    private var indentation = 0
    private var searchedThrough = 0
    private var bytes: [UInt8] = []
    var text: String { String(decoding: bytes, as: UTF8.self) }

    mutating func write(_ value: String) throws {
        guard bytes.count + pending.count + value.utf8.count <= ProjectInputs.fileLimit else {
            throw BarenError("BST output limit exceeded")
        }
        pending.append(contentsOf: value.utf8)
        var start = 0
        while pending.count - start + indentation > 79 {
            let windowEnd = start + 79 - indentation
            let minimum = start + 3 - indentation
            let split = (minimum...windowEnd).last(where: breakable)
                ?? (max(windowEnd + 1, searchedThrough)..<pending.count).first(where: breakable)
            guard let split else { searchedThrough = pending.count; break }
            try emit(from: start, through: split)
            start = split + 1
            indentation = 2
            searchedThrough = start
        }
        if start > 0 {
            pending.removeFirst(start)
            searchedThrough = max(0, searchedThrough - start)
        }
    }

    mutating func newline() throws {
        try emit(from: 0, through: pending.count)
        pending.removeAll(keepingCapacity: true)
        indentation = 0
        searchedThrough = 0
    }

    init(japanese: Bool) { self.japanese = japanese }

    private func breakable(_ i: Int) -> Bool {
        Self.white(pending[i]) && !(japanese && i > 0 && pending[i - 1] >= 128)
    }

    private static func white(_ b: UInt8) -> Bool { b == 32 || b == 9 }

    private mutating func emit(from start: Int, through end: Int) throws {
        var last = end
        while last > start && Self.white(pending[last - 1]) { last -= 1 }
        if last == start && end - start + indentation != 0 { return }
        guard bytes.count + indentation + last - start + 1 <= ProjectInputs.fileLimit else { throw BarenError("BST output limit exceeded") }
        if indentation > 0 { bytes.append(contentsOf: [32,32]) }
        bytes.append(contentsOf: pending[start..<last])
        bytes.append(10)
    }
}
