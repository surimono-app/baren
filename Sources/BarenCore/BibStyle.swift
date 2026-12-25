// A BST program is parsed before execution. Commands keep their source line
// so a failed operation identifies the style the document actually selected.
indirect enum BibInstruction {
    case integer(Int), text(String), name(String), quoted(String), function([BibInstruction])
}

struct BibStyleCommand {
    let name: String
    let arguments: [[BibInstruction]]
    let line: Int
}

struct BibStyleParser {
    var cursor: BibCursor
    private var instructions = 0

    init(source: String, filename: String) throws { cursor = try BibCursor(source, filename: filename) }

    mutating func parse() throws -> [BibStyleCommand] {
        let arities = ["entry":3, "integers":1, "strings":1, "function":2, "macro":2, "read":0,
                       "execute":1, "iterate":1, "reverse":1, "sort":0]
        var commands: [BibStyleCommand] = []
        skip()
        while cursor.peek != nil {
            let line = cursor.line
            let cmd = try word()
            guard let arity = arities[cmd] else { throw cursor.error("Unknown BST command " + cmd) }
            var args: [[BibInstruction]] = []
            for _ in 0..<arity { args.append(try block(0)) }
            commands.append(.init(name: cmd, arguments: args, line: line))
            guard commands.count <= 16_384 else { throw cursor.error("Too many BST commands") }
            skip()
        }
        return commands
    }

    private mutating func skip() {
        cursor.space()
        while cursor.consume(37) {
            _ = cursor.seek(10)
            cursor.space()
        }
    }

    private mutating func word() throws -> String {
        let start = cursor.index
        while let byte = cursor.peek, byte > 32, ![34,35,37,39,123,125].contains(byte) { cursor.take() }
        guard cursor.index > start else { throw cursor.error("Expected BST identifier") }
        return BibCharacters.lower(String(decoding: cursor.bytes[start..<cursor.index], as: UTF8.self))
    }

    private mutating func block(_ depth: Int) throws -> [BibInstruction] {
        skip()
        guard depth < 64, cursor.consume(123) else { throw cursor.error("Expected BST group or nesting limit exceeded") }
        var result: [BibInstruction] = []
        skip()
        while !cursor.consume(125) {
            instructions += 1
            guard instructions < 150_000, let byte = cursor.peek else { throw cursor.error("Unterminated or oversized BST program") }
            switch byte {
            case 123: result.append(.function(try block(depth + 1)))
            case 39:
                cursor.take()
                result.append(.quoted(try word()))
            case 35:
                cursor.take()
                guard let value = Int32(try word()) else { throw cursor.error("Invalid BST integer") }
                result.append(.integer(Int(value)))
            case 34:
                let start = cursor.index + 1
                cursor.take()
                while let c = cursor.peek, c != 34, c != 10, c != 13 { cursor.take() }
                let value = String(decoding: cursor.bytes[start..<cursor.index], as: UTF8.self)
                guard cursor.consume(34) else { throw cursor.error("Unclosed BST string") }
                result.append(.text(value))
            default: result.append(.name(try word()))
            }
            skip()
        }
        return result
    }
}
