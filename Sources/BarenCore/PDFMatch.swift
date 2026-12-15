// Byte-oriented subset of pdfTeX's extended regular expressions. Keep the
// parser and the ordered NFA independent of host locales and regex libraries.
struct PDFMatch {
    enum Failure: Error { case malformed, unsupported, limit }

    private enum Step {
        case bytes([Bool], Int)
        case begin(Int), end(Int)
        case mark(Int, Int)
        case split(Int, Int)
        case accept
    }

    private var program: [Step] = [.accept]
    private let groups: Int
    private var entry = 0
    private var compilerSteps = 0
    private let firstUnstableCapture: Int

    init(pattern: [UInt8], ignoreCase: Bool, spend: (Int) throws -> Void = { _ in }) throws {
        guard pattern.count <= 1024 else { throw Failure.limit }
        var parser = Parser(pattern: pattern, ignoreCase: ignoreCase)
        let root = try parser.expression(depth: 0)
        guard !parser.unsupportedQuantifier else { throw Failure.unsupported }
        groups = parser.groups
        // Only extend the subset to interval patterns with reliable captures.
        // Keep interval-free * and + behavior, including the known differences
        // from libc for loops over nullable alternatives (e.g. (|a)*(.*)).
        firstUnstableCapture = parser.hasIntervals ? parser.firstUnstableCapture : .max
        entry = try compile(root, next: 0)
        if parser.hasIntervals { try spend(compilerSteps / 4 + 1) }
    }

    private struct Thread {
        var pc: Int
        let start: Int
        var marks: [Int]
    }

    // A regular expression without backreferences has identical remaining
    // work at a given instruction and input position. Keep the first thread
    // there (earliest start, then branch order), avoiding exponential retry.
    // Prefer the longest result for that start, including a possible empty one.
    func ranges(in bytes: [UInt8], count: Int, spend: (Int) throws -> Void) throws -> [Range<Int>?]? {
        guard bytes.count <= 65_536 else { throw Failure.limit }
        let slots = min(count < 0 ? 10 : count, groups + 1)
        let blank = [Int](repeating: -1, count: 2 * slots)
        var stack: [Thread] = [], next: [Thread] = []
        var visited = [Int](repeating: -1, count: program.count)
        var best: (thread: Thread, end: Int)?
        var steps = 0
        for position in 0...bytes.count {
            if best == nil { next.append(Thread(pc: entry, start: position, marks: blank)) }
            if next.isEmpty { break }
            swap(&stack, &next)
            stack.reverse()
            while var thread = stack.popLast() {
                if visited[thread.pc] == position { continue }
                if let best, thread.start > best.thread.start { continue }
                visited[thread.pc] = position
                steps += 1
                if steps == 1024 {
                    try spend(256)
                    steps = 0
                }
                switch program[thread.pc] {
                case .bytes(let set, let target):
                    guard position < bytes.count, set[Int(bytes[position])] else { continue }
                    thread.pc = target
                    next.append(thread)
                    continue
                case .begin(let target):
                    guard position == 0 else { continue }
                    thread.pc = target
                case .end(let target):
                    guard position == bytes.count else { continue }
                    thread.pc = target
                case .mark(let index, let target):
                    if index < thread.marks.count { thread.marks[index] = position }
                    thread.pc = target
                case .split(let first, let second):
                    thread.pc = second
                    stack.append(thread)
                    thread.pc = first
                case .accept:
                    // Only one thread may reach accept at this position.
                    best = (thread, position)
                    continue
                }
                stack.append(thread)
            }
        }
        try spend(steps / 4 + 1)
        guard let best else { return nil }
        // subcount excludes captures at or above slots. The overall match
        // remains usable even when the group boundaries are not portable.
        guard slots <= firstUnstableCapture else { throw Failure.unsupported }
        return (0..<slots).map { group in
            if group == 0 { return best.thread.start..<best.end }
            let lower = best.thread.marks[group * 2], upper = best.thread.marks[group * 2 + 1]
            return lower < 0 || upper < lower ? nil : lower..<upper
        }
    }

    private indirect enum Node {
        case bytes([Bool]), begin, end
        case sequence([Node]), choice([Node]), group(Int, Node)
        case optional(Node), many(Node, atLeastOne: Bool)
        case interval(Node, minimum: Int, maximum: Int?)

        // An empty arm or nested empty capture can change which marks libc
        // keeps across a loop, including * or + around a counted interval.
        var nullable: Bool {
            switch self {
            case .begin, .end, .optional: return true
            case .bytes: return false
            case .group(_, let item): return item.nullable
            case .sequence(let items): return items.allSatisfy(\.nullable)
            case .choice(let branches): return branches.contains(where: \.nullable)
            case .many(let item, let required): return !required || item.nullable
            case .interval(let item, let minimum, _): return minimum == 0 || item.nullable
            }
        }

        var hasNullableChoiceOrCapture: Bool {
            switch self {
            case .begin, .end, .bytes: return false
            case .group(_, let item): return item.nullable || item.hasNullableChoiceOrCapture
            case .sequence(let items): return items.contains(where: \.hasNullableChoiceOrCapture)
            case .choice(let branches):
                return (branches.count > 1 && branches.contains(where: \.nullable))
                    || branches.contains(where: \.hasNullableChoiceOrCapture)
            case .optional(let item), .many(let item, _), .interval(let item, _, _):
                return item.hasNullableChoiceOrCapture
            }
        }

        // Equal-sized alternatives may be repeated without leaving the
        // final capture's start dependent on how the subject was split.
        var fixedWidth: Int? {
            switch self {
            case .begin, .end: return 0
            case .bytes: return 1
            case .group(_, let item): return item.fixedWidth
            case .sequence(let items):
                var sum = 0
                for item in items {
                    guard let width = item.fixedWidth, width <= Int.max - sum else { return nil }
                    sum += width
                }
                return sum
            case .choice(let branches):
                guard let width = branches.first?.fixedWidth,
                      branches.dropFirst().allSatisfy({ $0.fixedWidth == width }) else { return nil }
                return width
            case .interval(let item, let minimum, let maximum):
                if maximum == 0 { return 0 }
                guard minimum == maximum, let width = item.fixedWidth else { return nil }
                let (size, overflow) = width.multipliedReportingOverflow(by: minimum)
                return overflow ? nil : size
            case .optional, .many: return nil
            }
        }
    }

    private mutating func emit(_ step: Step) -> Int {
        program.append(step)
        return program.count - 1
    }

    // Compile backwards so that branches share their continuation.
    private mutating func compile(_ node: Node, next: Int) throws -> Int {
        // Bound the expansion itself, not just the resulting program. Even
        // subexpressions that emit no instructions (e.g. x{0}) cost a visit.
        guard compilerSteps < 4096 else { throw Failure.limit }
        compilerSteps += 1
        switch node {
        case .begin: return emit(.begin(next))
        case .end: return emit(.end(next))
        case .bytes(let set): return emit(.bytes(set, next))
        case .sequence(let list):
            var entry = next
            for item in list.reversed() { entry = try compile(item, next: entry) }
            return entry
        case .choice(let list):
            var entry: Int?
            for item in list.reversed() {
                let branch = try compile(item, next: next)
                if let other = entry { entry = emit(.split(branch, other)) }
                else { entry = branch }
            }
            return entry ?? next
        case .group(let index, let item):
            let end = emit(.mark(index * 2 + 1, next))
            let start = try compile(item, next: end)
            return emit(.mark(index * 2, start))
        case .optional(let item):
            let entry = try compile(item, next: next)
            return emit(.split(entry, next))
        case .many(let item, let required):
            let loop = emit(.accept)
            let entry = try compile(item, next: loop)
            program[loop] = .split(entry, next)
            return required ? entry : emit(.split(entry, next))
        case .interval(let item, let minimum, let maximum):
            // Each copy reuses the original group indices. Optional copies
            // try the next repetition first but may exit to the continuation.
            var entry = next
            var required = minimum
            if let maximum {
                for _ in minimum..<maximum {
                    let branch = try compile(item, next: entry)
                    entry = emit(.split(branch, next))
                }
            } else {
                // Use the existing + or * loop for the unbounded tail.
                entry = try compile(.many(item, atLeastOne: minimum > 0), next: next)
                required = max(0, minimum - 1)
            }
            for _ in 0..<required { entry = try compile(item, next: entry) }
            return entry
        }
    }

    private struct Parser {
        let pattern: [UInt8]
        let ignoreCase: Bool
        var offset = 0
        var groups = 0
        var anchors = 0
        var hasIntervals = false
        var unsupportedQuantifier = false
        var firstUnstableCapture = Int.max
        private var quantifier: Bool { at("?") || at("*") || at("+") || at("{") }
        private var more: Bool { offset < pattern.count }
        private func at(_ value: Unicode.Scalar) -> Bool {
            more && pattern[offset] == value.value
        }
        private mutating func take(_ value: Unicode.Scalar) -> Bool {
            guard at(value) else { return false }
            offset += 1
            return true
        }

        mutating func expression(depth: Int, outerGroup: Int? = nil) throws -> Node {
            guard depth <= 16 else { throw Failure.limit }
            let anchorsAtEntry = anchors
            var choices: [Node] = []
            repeat {
                var items: [Node] = []
                while more && !at("|") && (depth == 0 || !at(")")) {
                    var value = try atom(depth: depth, outerGroup: outerGroup)
                    if quantifier {
                        switch value {
                        case .begin, .end: throw Failure.malformed
                        default: break
                        }
                        if take("{") { value = try interval(value, outerGroup: outerGroup) }
                        else if take("?") { value = .optional(value) }
                        else {
                            let plus = take("+")
                            if !plus { while take("*") {} }
                            checkLoopCaptures(value, outerGroup: outerGroup)
                            value = .many(value, atLeastOne: plus)
                        }
                        // libc accepts stacked quantifiers, but the subset
                        // does not. Validate the rest before rejecting them.
                        while quantifier {
                            unsupportedQuantifier = true
                            if take("{") { _ = try intervalBounds() }
                            else { offset += 1 }
                        }
                    }
                    items.append(value)
                }
                choices.append(.sequence(items))
            } while take("|")
            if depth != 0 && !take(")") { throw Failure.malformed }
            if choices.count > 1 {
                // libc can choose a different capture for an empty arm, even
                // without a loop: (a{0}|a)(.*) on "a". With anchors inside
                // a choice it can even change the result when subcount > 1.
                if anchors != anchorsAtEntry {
                    firstUnstableCapture = 1
                } else if choices.contains(where: { $0.fixedWidth == 0 }) {
                    firstUnstableCapture = min(firstUnstableCapture, outerGroup ?? 1)
                }
            }
            return .choice(choices)
        }

        private mutating func intervalBounds() throws -> (Int, Int?) {
            let minimum: Int
            if at(",") {
                // An omitted lower bound is a libc extension. Defer rejection
                // so malformed bounds or a broken suffix still return -1.
                unsupportedQuantifier = true
                minimum = 0
            } else {
                minimum = try repetitionCount()
            }
            var maximum: Int? = minimum
            if take(",") { maximum = at("}") ? nil : try repetitionCount() }
            guard take("}"), (maximum ?? minimum) >= minimum else { throw Failure.malformed }
            return (minimum, maximum)
        }

        private mutating func checkLoopCaptures(_ item: Node, outerGroup: Int?) {
            if case .group(let index, let body) = item, body.hasNullableChoiceOrCapture {
                firstUnstableCapture = min(firstUnstableCapture, outerGroup ?? index)
            }
        }

        private mutating func interval(_ item: Node, outerGroup: Int?) throws -> Node {
            hasIntervals = true
            let (minimum, maximum) = try intervalBounds()
            // Every open interval has a loop, including the tail of {n,}
            // after the first n-1 copies. {0,} and {1,} need only the loop.
            if maximum == nil {
                checkLoopCaptures(item, outerGroup: outerGroup)
                if minimum <= 1 { return .many(item, atLeastOne: minimum == 1) }
            }
            // Ambiguous splits can change the enclosing capture too, even
            // if subcount excludes the repeated group itself.
            if maximum != 0, maximum != 1, case .group(let index, _) = item, item.fixedWidth == nil {
                firstUnstableCapture = min(firstUnstableCapture, outerGroup ?? index)
            }
            return .interval(item, minimum: minimum, maximum: maximum)
        }

        private mutating func repetitionCount() throws -> Int {
            let start = offset
            var count = 0
            while more && (48...57).contains(pattern[offset]) {
                count = count * 10 + Int(pattern[offset] - 48)
                // The pinned Linux ERE library's RE_DUP_MAX. Checking each
                // digit also prevents overflow on the 32-bit Wasm target.
                guard count <= 32_767 else { throw Failure.malformed }
                offset += 1
            }
            guard offset > start else { throw Failure.malformed }
            return count
        }

        private mutating func atom(depth: Int, outerGroup: Int?) throws -> Node {
            if take("^") { anchors += 1; return .begin }
            if take("$") { anchors += 1; return .end }
            if take("(") {
                groups += 1
                guard groups <= 32 else { throw Failure.limit }
                let index = groups
                return .group(index, try expression(depth: depth + 1, outerGroup: outerGroup ?? index))
            }
            if take(".") { return .bytes([Bool](repeating: true, count: 256)) }
            if take("[") { return .bytes(try bracket()) }
            if quantifier { throw Failure.malformed }
            if take("\\") {
                guard more else { throw Failure.malformed }
                guard #".[]\*^$()+?{}|-"#.utf8.contains(pattern[offset]) else { throw Failure.unsupported }
            }
            var mask = [Bool](repeating: false, count: 256)
            include(pattern[offset], in: &mask)
            offset += 1
            return .bytes(mask)
        }

        private func include(_ byte: UInt8, in mask: inout [Bool]) {
            mask[Int(byte)] = true
            if ignoreCase && (97...122).contains(byte | 32) {
                mask[Int(byte ^ 32)] = true
            }
        }

        private mutating func bracket() throws -> [Bool] {
            let negative = take("^")
            var mask = [Bool](repeating: false, count: 256)
            let first = offset
            while more {
                if offset != first && take("]") { return negative ? mask.map { !$0 } : mask }
                if at("["), offset + 1 < pattern.count {
                    let marker = pattern[offset + 1]
                    if marker == 58 { // [:name:]
                        offset += 2
                        let start = offset
                        while more && !at(":") { offset += 1 }
                        let name = String(decoding: pattern[start..<offset], as: UTF8.self)
                        guard take(":"), take("]") else { throw Failure.malformed }
                        for c in UInt8(0)...127 where try member(c, of: name) { include(c, in: &mask) }
                        if at("-"), offset + 1 < pattern.count, pattern[offset + 1] != 93 { throw Failure.malformed }
                        continue
                    }
                    if marker == 46 || marker == 61 { throw Failure.unsupported } // collating symbols, equivalence
                }
                let lower = pattern[offset]
                offset += 1
                var upper = lower
                if at("-"), offset + 1 < pattern.count, pattern[offset + 1] != 93 {
                    offset += 1
                    if at("[") { throw Failure.unsupported }
                    upper = pattern[offset]
                    guard upper >= lower else { throw Failure.malformed }
                    offset += 1
                    if at("-"), offset + 1 < pattern.count, pattern[offset + 1] != 93 { throw Failure.malformed }
                }
                for byte in lower...upper { include(byte, in: &mask) }
            }
            throw Failure.malformed
        }

        private func member(_ value: UInt8, of name: String) throws -> Bool {
            let alpha = (97...122).contains(value | 32), digit = (48...57).contains(value)
            switch name {
            case "alpha": return alpha
            case "digit": return digit
            case "alnum": return alpha || digit
            case "space": return value == 32 || (9...13).contains(value)
            case "blank": return value == 32 || value == 9
            case "lower": return (97...122).contains(value)
            case "upper": return (65...90).contains(value)
            case "xdigit": return digit || (97...102).contains(value | 32)
            case "cntrl": return value <= 31 || value == 127
            case "print": return (32...126).contains(value)
            case "graph": return (33...126).contains(value)
            case "punct": return (33...126).contains(value) && !alpha && !digit
            default: throw Failure.malformed
            }
        }
    }
}
