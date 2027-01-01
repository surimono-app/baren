// Prefixes accumulate across expansion, spaces and relax. The explicit
// global bit is independent of the scope selected by globaldefs, gdef or xdef.
struct AssignmentPrefixes: OptionSet {
    let rawValue: UInt8
    static let global = Self(rawValue: 1 << 0)
    static let long = Self(rawValue: 1 << 1)
    static let protected = Self(rawValue: 1 << 2)
    static let outer = Self(rawValue: 1 << 3)

    var hasMacroOnlyPrefix: Bool { !isEmpty && self != .global }

    static func named(_ name: String) -> Self? {
        switch name {
        case "global": return .global
        case "long": return .long
        case "protected": return .protected
        case "outer": return .outer
        default: return nil
        }
    }
}

// Classification is for resolved primitive names. A register or font selector
// stored as a TeXMeaning has already been handled before this point.
enum AssignmentCommand {
    case other
    case prefix
    case macroDefinition
    case primitive
    case unprefixedPrimitive
    case textGlue
    case setBox
    case lengthWrapper
    case commandDefinition
    case formatCommand

    var acceptsGlobalPrefix: Bool { self != .other && self != .unprefixedPrimitive }
    var acceptsMacroPrefix: Bool { self == .prefix || self == .macroDefinition }

    // setbox inserts the saved token inside a new box (or at the time of
    // copying). Format commands can insert their own tokens or lower to
    // another assignment. Neither should consume a pending token on return.
    var completesAfterExecution: Bool {
        switch self {
        case .primitive, .unprefixedPrimitive, .macroDefinition, .textGlue: return true
        case .other, .prefix, .setBox, .lengthWrapper, .commandDefinition, .formatCommand: return false
        }
    }

    enum Context { case math, verticalBox, betweenRows }

    // These restricted scanners use the ordinary dispatcher for only part
    // of its vocabulary. Box assignment has a separate nested-group path.
    func usesDispatcher(in context: Context) -> Bool {
        switch self {
        case .primitive, .unprefixedPrimitive, .macroDefinition, .prefix, .lengthWrapper: return true
        case .textGlue: return context != .math
        case .commandDefinition: return context == .verticalBox
        case .other, .setBox, .formatCommand: return false
        }
    }
}

extension EngineJob {
    func assignmentCommand(_ name: String) -> AssignmentCommand {
        // Keep recognizing a primitive in the restricted scanners so its
        // handler can diagnose an unsupported profile. A parameter in the
        // job still has its own prefix rights, independent of that spelling.
        func profilePrimitive(_ supported: Bool) -> AssignmentCommand {
            if supported || isIntegerParameter(name) || state.dimensions[name] != nil { return .primitive }
            return .unprefixedPrimitive
        }

        switch name {
        case _ where AssignmentPrefixes.named(name) != nil: return .prefix
        case "def", "edef", "gdef", "xdef": return .macroDefinition
        case "setbox": return .setBox
        case "setlength", "addtolength": return .lengthWrapper
        case "newcommand", "providecommand", "renewcommand", "DeclareRobustCommand": return .commandDefinition
        case "makeatletter", "makeatother", "newdimen", "newlength", "newskip", "newtoks":
            return .formatCommand

        case "wd", "ht", "dp", "pagegoal", "pageshrink", "prevdepth", "prevgraf", "parshape", "spacefactor",
             "everyeof", "everyhbox", "everyvbox", "everycr", "output",
             "nullfont", "fontdimen", "hyphenchar", "hyphenation", "font", "fam",
             "mag", "read", "readline", "endlinechar", "newlinechar", "escapechar",
             "let", "futurelet", "catcode", "sfcode", "uccode", "lccode", "mathcode", "delcode",
             "mathchardef", "chardef", "advance", "multiply", "divide",
             "dimen", "dimendef", "count", "countdef", "toks", "toksdef",
             "skip", "skipdef", "muskip", "muskipdef":
            return .primitive
        case "XeTeXcharclass" where usesXeTokens, "XeTeXinterchartoks" where usesXeTokens:
            return .primitive
        case "kchardef":
            return profilePrimitive(engineProfile == .pTeX)
        case "jfam", "jfont", "tfont", "kcatcode", "kansujichar",
             "prebreakpenalty", "postbreakpenalty", "jcharwidowpenalty",
             "kanjiskip", "xkanjiskip", "xspcode", "inhibitxspcode",
             "autoxspacing", "noautoxspacing", "autospacing", "noautospacing":
            return profilePrimitive(engineProfile.isJapanese)
        case "pdfpageresources":
            // The token-list command accepts the prefix. Its handler
            // requires the direct pdfTeX profile and validates the contents.
            return .primitive
        case _ where name == "efcode" || FontProtrusionCode.primitives.contains(name):
            return profilePrimitive(supportsFontCharacterWidth)
        default:
            // Layout glues such as baselineskip also have a dimension
            // entry. Preserve that route into the math scanner before
            // restricting glue names that have no other assignment role.
            if Self.interactionModePrimitives.contains(name) || Self.muParameters.contains(name)
                || Self.glueParametersInMath.contains(name) || isIntegerParameter(name)
                || state.dimensions[name] != nil {
                return .primitive
            }
            return Self.glueParameterNames.contains(name) ? .textGlue : .other
        }
    }

    func finishAssignment() throws {
        guard let token = afterAssignmentToken else { return }
        afterAssignmentToken = nil
        try push([token])
    }
}
