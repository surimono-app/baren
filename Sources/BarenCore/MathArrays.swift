// TeX's array template inserts horizontal space on both sides of each
// column. The @ form replaces that space at one boundary. Dimensions use
// the surrounding text font even when the array is embedded in a formula.
struct MathArrayBoundary: Sendable, Equatable {
    var width: Int64 = 0
    var breakAt: Int64? = nil
    var rules: [Int64] = []
}

struct MathArrayFormat: Sendable, Equatable {
    var columns: [Character] = []
    var cellTracingLostChars: [Int64] = []
    var boundaries: [MathArrayBoundary] = [.init()]
    var lastClass = 6
    var ruleCount = 0
    var ruleWidth: Int64 = 0
    var doubleRuleSep: Int64 = 0
    var colSep: Int64 = 0
    var strutHeight: Int64 = 0
    var strutDepth: Int64 = 0
    var verticalAlignment: Character = "c"
}

extension EngineJob {
    func checkArrayRowHook() throws {
        if let tokens = state.tokenLists[Self.everyCRRegister], !tokens.isEmpty {
            throw fail("A nonempty row hook installed inside tabular/array is unsupported")
        }
    }

    func readMathArrayFormat(columnSeparationParameter: String = "arraycolsep") throws -> MathArrayFormat {
        // Both kernel environments make a strut hbox and a vertical box.
        // Tabular opens inline math around the alignment; array opens it in
        // each cell. An active hook can add ink or change these box metrics.
        for (register, name) in [(Self.everyHBoxRegister, "everyhbox"),
                                 (Self.everyVBoxRegister, "everyvbox"), (13, "everymath")] {
            if let hook = state.tokenLists[register], !hook.isEmpty {
                throw fail("Nonempty \\" + name + " in the implicit boxes of tabular/array is unsupported")
            }
        }
        let align = try option().map { try textValue($0) } ?? "c"
        guard align.count == 1, let vertical = align.first, "tcb".contains(vertical) else { throw fail("Unknown array vertical alignment") }
        let spec = try argument()
        var format = MathArrayFormat()
        format.verticalAlignment = vertical
        format.colSep = state.dimensions[columnSeparationParameter] ?? 5 * 65536
        format.ruleWidth = state.dimensions["arrayrulewidth"] ?? 26214
        format.doubleRuleSep = state.dimensions["doublerulesep"] ?? 2 * 65536
        let strut = state.boxes[11]
        let stretch = try textValue([controlToken("arraystretch")])
        guard let factor = texDimension(stretch + "pt"), (0...64 * 65536).contains(factor) else { throw fail("Invalid array stretch") }
        format.strutHeight = (strut?.height ?? 0) * factor / 65536
        format.strutDepth = (strut?.depth ?? 0) * factor / 65536
        try readArrayColumns(spec, into: &format, nesting: 0)
        guard !format.columns.isEmpty else { throw fail("Empty array column specification") }
        if format.lastClass == 0 { format.boundaries[format.columns.count].width += format.colSep }
        return format
    }

    private func readArrayColumns(_ tokens: [TeXToken], into format: inout MathArrayFormat, nesting: Int) throws {
        guard nesting < 16 else { throw fail("Array column specification nesting limit") }
        try scanArgument(tokens) {
            while let token = try nextExpanded() {
                if token.symbol.category == 10 { continue }
                if let text = token.symbol.literal, let column = text.first, "lcr".contains(column) {
                    guard format.columns.count < 128 else { throw fail("Array exceeds 128 columns") }
                    let boundary = format.columns.count
                    if format.lastClass == 0 { format.boundaries[boundary].width += format.colSep }
                    if boundary > 0 { format.boundaries[boundary].breakAt = format.boundaries[boundary].width }
                    if [0, 1, 6].contains(format.lastClass) { format.boundaries[boundary].width += format.colSep }
                    format.columns.append(column)
                    format.boundaries.append(.init())
                    format.lastClass = 0
                } else if token.symbol.literal == "*" {
                    let count = try scanArgument(argument()) { try integer() }
                    let columns = try argument()
                    guard (0...128).contains(count) else { throw fail("Invalid array column repetition") }
                    for _ in 0..<count { try readArrayColumns(columns, into: &format, nesting: nesting + 1) }
                } else if token.symbol.literal == "|" {
                    guard format.ruleCount < 4096 else { throw fail("Array exceeds 4096 preamble rules") }
                    format.ruleCount += 1
                    let boundary = format.columns.count
                    if format.lastClass == 0 { format.boundaries[boundary].width += format.colSep }
                    else if format.lastClass == 1 { format.boundaries[boundary].width += format.doubleRuleSep }
                    let half = format.ruleWidth / 2
                    format.boundaries[boundary].rules.append(format.boundaries[boundary].width - half)
                    format.boundaries[boundary].width += format.ruleWidth - 2 * half
                    format.lastClass = 1
                } else if token.symbol.literal == "@" {
                    let items = try argument().filter { $0.symbol.category != 10 }
                    let width: Int64
                    if items.isEmpty { width = 0 }
                    else if items.count == 1, let name = primitiveName(items[0]), ["quad","qquad"].contains(name) {
                        let face = try selectedTextFont()
                        guard let quad = face.metrics.quad(at: face.size) else { throw fail("Cannot measure array intercolumn material") }
                        width = (name == "quad" ? 1 : 2) * quad
                    } else { throw fail("Unsupported array intercolumn material") }
                    let boundary = format.columns.count
                    if format.lastClass == 1 {
                        format.boundaries[boundary].width += format.ruleWidth / 2
                    }
                    format.boundaries[boundary].width += width
                    format.lastClass = 4
                } else { throw fail("Unsupported array column specification: " + token.symbol.notation) }
            }
        }
    }
}

// TeX builds every cell, including in unselected mathchoice branches.
// An array is packed before a surrounding choice is made. Remember
// its first rendering limitation, but still check every later noad in
// the same cell. A failed array never supplies boxes to the output.
typealias MathArrayCells = Result<[[MathBox]], BarenError>

// Each array is checked as the parser finishes it. Keep its result
// where possible. Only the parser can discard paint. Layout can
// recover a discarded result from the original lists.
final class MathArrayContents {
    private(set) var cells: MathArrayCells?
    let rows: [[[MathItem]]]

    private init(_ cells: MathArrayCells?, rows: [[[MathItem]]] = []) {
        self.cells = cells
        self.rows = rows
    }

    struct Cache {
        private(set) var completed = 0
        private var remaining = 32768
        private var entries: [(contents: MathArrayContents, paint: Int, credit: Int, end: Int)] = []

        mutating func store(_ result: MathArrayCells, rows: [[[MathItem]]], since start: Int) -> MathArrayContents {
            // The caller has just packed the parent. Its children no
            // longer need separate cache entries. Counting all of them
            // would protect the same subtree once per enclosing array.
            if completed > start {
                var released = 0
                entries.removeAll { child in
                    guard child.end > start else { return false }
                    child.contents.cells = nil
                    released += child.paint
                    return true
                }
                remaining += released
            }
            completed += 1
            // A failed array has no paint. Keep the error even if it is
            // not selected until much later.
            guard case .success(let packed) = result else { return MathArrayContents(result) }
            let paint = packed.reduce(0) { total, line in
                total + line.reduce(0) { $0 + $1.paintOrder.count }
            }
            guard paint > 0 else { return MathArrayContents(result) }

            // Estimate rebuild cost by the number of arrays in a subtree.
            // Spend that credit when keeping it forces another subtree
            // to go uncached. A lone leaf cannot displace an entire nest
            // at each level, nor can an old nest monopolize the cache
            // while later arrays are repeatedly rebuilt.
            let arrays = completed - start
            while paint > remaining, let old = entries.first {
                if old.credit > arrays {
                    // Reducing only the smallest credit preserves order.
                    entries[0].credit -= arrays
                    return MathArrayContents(nil, rows: rows)
                }
                old.contents.cells = nil
                remaining += old.paint
                entries.removeFirst()
            }
            guard paint <= remaining else { return MathArrayContents(nil, rows: rows) }
            let entry = MathArrayContents(result, rows: rows)
            let position = entries.firstIndex { $0.credit > arrays } ?? entries.endIndex
            entries.insert((entry, paint, arrays, completed), at: position)
            remaining -= paint
            return entry
        }
    }
}

struct MathRendering {
    final class PendingArray {
        var failure: BarenError?
    }

    var array: PendingArray?

    func unavailable(_ error: BarenError) throws {
        guard let array else { throw error }
        if array.failure == nil { array.failure = error }
    }
}

extension MathLayout {
    // Each cell ends an inline formula before TeX chooses a mathchoice
    // branch. Pack now and let the parser decide whether it can keep
    // the result or needs to rebuild a selected array at layout.
    func arrayCells(_ format: MathArrayFormat, rows: [[[MathItem]]]) throws -> MathArrayCells {
        let count = rows.map(\.count).max() ?? 0
        guard count <= format.columns.count else { throw BarenError("Extra alignment tab in math array") }
        guard count != 0 else { return .success([]) }
        let rulePaints = rows.reduce(0) { count, line in
            count + format.boundaries.prefix(line.count + 1).reduce(0) { $0 + $1.rules.count }
        }
        var trace = format.cellTracingLostChars.makeIterator()
        var layout = self
        let pending = MathRendering.PendingArray()
        // The rules are painted only by array(), after the choice.
        // Still process the cells for missing glyphs and hard errors.
        if rulePaints > 32768 { pending.failure = BarenError("Array exceeds 32768 painted rules") }
        // A cell can contain a large copied box. Bound the total paint
        // retained for this array before the surrounding choice is made.
        // Reserve rules only if every row is certain to paint them.
        // The finished row still checks the actual combined count.
        let paintsRules = format.ruleWidth > 0 && format.strutHeight + format.strutDepth > 0
        var remaining = 32768 - (paintsRules ? rulePaints : 0)
        layout.rendering.array = pending
        var cells: [[MathBox]] = []
        for line in rows {
            var boxes: [MathBox] = []
            for items in line {
                layout.parameters.tracingLostChars = trace.next() ?? parameters.tracingLostChars
                let box = try layout.row(items, style: .text)
                guard pending.failure == nil else { continue }
                guard box.paintOrder.count <= remaining else {
                    pending.failure = BarenError("Formula exceeds 32768 painted glyphs and rules")
                    boxes.removeAll()
                    cells.removeAll()
                    continue
                }
                remaining -= box.paintOrder.count
                boxes.append(box)
            }
            if pending.failure == nil { cells.append(boxes) }
            else { cells.removeAll() }
        }
        if let failure = pending.failure { return .failure(failure) }
        return .success(cells)
    }

    func array(_ format: MathArrayFormat, cells: [[MathBox]], extras: [Int64], style: MathStyle) throws -> MathBox {
        let count = cells.map(\.count).max() ?? 0
        guard count != 0 else { return MathBox() }
        var widths = Array(repeating: Int64(0), count: count)
        var heights: [Int64] = [], depths: [Int64] = []
        for (i, line) in cells.enumerated() {
            var height = format.strutHeight, depth = format.strutDepth + max(0, extras[i])
            for (j, cell) in line.enumerated() {
                widths[j] = max(widths[j], cell.widthSP)
                height = max(height, cell.ascentSP)
                depth = max(depth, cell.descentSP)
            }
            heights.append(height)
            depths.append(depth)
        }
        var positions: [Int64] = [], top: Int64 = 0
        for i in cells.indices {
            positions.append(top + heights[i])
            top += heights[i] + depths[i] + min(0, extras[i])
        }
        let reference: Int64
        switch format.verticalAlignment {
        case "t": reference = heights[0]
        case "b": reference = top - depths[depths.count - 1]
        default: reference = half(top) + symbolParameter(.axis, style)
        }
        var total = format.boundaries[0].width
        var starts: [Int64] = []
        for i in 0..<count {
            starts.append(total)
            let boundary = format.boundaries[i + 1]
            total += widths[i] + (i + 1 < count ? boundary.width : (boundary.breakAt ?? boundary.width))
        }
        var result = MathBox(widthSP: total, ascentSP: reference, descentSP: top - reference)
        for (i, line) in cells.enumerated() {
            func paintRules(_ boundary: Int, at x: Int64) {
                guard format.ruleWidth > 0, heights[i] + depths[i] > 0 else { return }
                for offset in format.boundaries[boundary].rules {
                    result.addRule(MathRule(xSP: x + offset,
                        ySP: positions[i] - reference - heights[i],
                        widthSP: format.ruleWidth, heightSP: heights[i] + depths[i]))
                }
            }
            paintRules(0, at: 0)
            for (j, cell) in line.enumerated() {
                let extra = widths[j] - cell.widthSP
                let offset: Int64 = format.columns[j] == "l" ? 0 : (format.columns[j] == "r" ? extra : half(extra))
                result.place(cell, x: starts[j] + offset, y: positions[i] - reference)
                paintRules(j + 1, at: starts[j] + widths[j])
            }
        }
        result.widthSP = total
        return result
    }
}
