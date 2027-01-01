import BarenLua

enum LuaTeXNodeMetadata {
    static let operations = [
        LuaOperation(library: "node", member: "id"),
        LuaOperation(library: "node", member: "type"),
    ]

    // The index is the LuaTeX/LuaHBTeX 1.18.0 ID from the synthetic scan.
    // These are Lua byte strings, independent of Baren's internal node types.
    private static let names = [
        "hlist", "vlist", "rule", "ins", "mark", "adjust", "boundary", "disc",
        "whatsit", "local_par", "dir", "math", "glue", "kern", "penalty", "unset",
        "style", "choice", "noad", "radical", "fraction", "accent", "fence",
        "math_char", "sub_box", "sub_mlist", "math_text_char", "delim",
        "margin_kern", "glyph", "align_record", "pseudo_file", "pseudo_line",
        "page_insert", "split_insert", "expr_stack", "nested_list", "span",
        "attribute", "glue_spec", "attribute_list", "temp", "align_stack",
        "movement_stack", "if_stack", "unhyphenated", "hyphenated", "delta",
        "passive", "shape",
    ].map { Array($0.utf8) }

    static func evaluate(_ member: String, _ arguments: [LuaScalar]) throws -> [LuaScalar] {
        switch member {
        case "id":
            guard case .bytes(let name)? = arguments.first,
                  let index = names.firstIndex(where: { $0.count == name.count && $0 == name }) else {
                return [.none]
            }
            return [.integer(Int64(index))]
        case "type":
            let id: Int32?
            switch arguments.first {
            case .integer(let number)?: id = Int32(exactly: number)
            case .float(let number)?: id = Int32(exactly: number)
            default: return [.none]
            }
            guard let id else { throw LuaTeXRegisters.Failure.unsupportedNodeTypeNumber }
            let index = Int(id)
            guard names.indices.contains(index) else { return [.none] }
            return [.bytes(names[index])]
        default:
            throw LuaTeXRegisters.Failure.permission
        }
    }
}
