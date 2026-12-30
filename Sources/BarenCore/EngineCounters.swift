// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// LaTeX exposes each counter as a normal TeX count register. Macros can
// alias that register, substitute a formatter or iterate a parent's reset
// list with their own meaning for \@elt.
extension EngineJob {
    // Packages compare these helpers by their complete TeX meaning.
    // Keep the conditional, argument and replacement tokens observable
    // so saved aliases and locally substituted formatters work as well.
    static let alphabeticCounterDefinitions = #"""
    \def\alph#1{\expandafter\@alph\csname c@#1\endcsname}
    \def\Alph#1{\expandafter\@Alph\csname c@#1\endcsname}
    \def\@alph#1{%
      \ifcase#1\or a\or b\or c\or d\or e\or f\or g\or h\or i\or j\or
       k\or l\or m\or n\or o\or p\or q\or r\or s\or t\or u\or v\or w\or x\or
        y\or z\else\@ctrerr\fi}
    \def\@Alph#1{%
      \ifcase#1\or A\or B\or C\or D\or E\or F\or G\or H\or I\or J\or
       K\or L\or M\or N\or O\or P\or Q\or R\or S\or T\or U\or V\or W\or X\or
        Y\or Z\else\@ctrerr\fi}
    \def\@ctrerr{\@latex@error{Counter too large}\@ehb}
    """#

    func counterToken(_ name: String) throws -> TeXToken {
        let token = controlToken("c@" + name)
        guard case .countRegister? = getMeaning(token) else { throw fail("Undefined LaTeX counter: " + name) }
        return token
    }

    func counterArgument(_ name: String) -> [TeXToken] {
        [TeXToken(symbol: .character("{",1), point: point)] + symbolList(name,point)
            + [TeXToken(symbol: .character("}",2), point: point)]
    }

    // Register lookup needs text, but the argument in \cl@ and \theH
    // participates in \ifx. Converting it back from text would turn letters
    // into category-12 characters. Expand the argument only once.
    private struct CounterName {
        let text: String
        let argument: [TeXToken]
    }

    private func readCounterName() throws -> CounterName {
        let tokens = try expandList(argument())
        var text = ""
        try scanExpandedText(tokens) { character, _ in text += character }
        let open = TeXToken(symbol: .character("{", 1), point: point)
        let close = TeXToken(symbol: .character("}", 2), point: point)
        return CounterName(text: text, argument: [open] + tokens + [close])
    }

    private func appendReset(_ child: CounterName, to parent: String) throws {
        let name = "cl@" + parent
        let list = controlToken(name)
        let item = [controlToken("@elt")] + child.argument
        if afterAssignmentToken == nil, assignmentPrefixes.isEmpty, saved.count < 512,
           // Only the original zero-valued parameter permits this shortcut.
           state.globalDefinitions == 0, isOriginalPrimitive(controlToken("globaldefs")),
           ["begingroup", "let", "relax", "xdef", "endgroup"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
           case .macro(let macro)? = getMeaning(list),
           !macro.isProtected, !macro.isOuter, macro.prefix.isEmpty, macro.delimiters.isEmpty,
           macro.optionalFirst == nil, macro.documentArguments == nil,
           macro.body.count + item.count <= 250_000,
           isLiteralResetList(TeXMacroBody(item)), isLiteralResetList(macro.body) {
            // The common checkpoint list contains only literal @elt{name}
            // entries. Local let/xdef cannot have expansion side effects, so
            // avoid rescanning every old entry as TeX input on each newcount.
            textGroupBoundary()
            setTokenMacro(name, try macro.body.tokens(in: self) + item, global: true)
            return
        }
        // The outer \csname creates an absent list before \@cons opens its
        // group. That name survives in the global replacement, while names
        // created by expanding the old list belong to the temporary group.
        if !isDefined(list.symbol) { assign(list.symbol, .alias(.control("relax")), global: false, applyingGlobalDefinitions: false) }
        let opening = TeXToken(symbol: .character("{", 1), point: point)
        let closing = TeXToken(symbol: .character("}", 2), point: point)
        // Execute the original \@cons assignments. Their ordinary execution
        // runs \afterassignment after the let and xdef, and \aftergroup before
        // the caller continues with the counter's anchor definition.
        let program = [controlToken("begingroup"), controlToken("let"), controlToken("@elt"),
                       controlToken("relax"), controlToken("xdef"), list, opening,
                       list, controlToken("@elt")] + child.argument
            + [closing, controlToken("endgroup")]
        try scanArgument(program) {
            while let token = try nextExpanded(ordinaryExecution: true) { try execute(token) }
        }
    }

    private func isLiteralResetList(_ tokens: TeXMacroBody) -> Bool {
        var index = 0
        while index < tokens.count {
            let element = tokens[index]
            guard element.symbol == .control("@elt"), !element.protected, !element.frozenRelax else { return false }
            index += 1
            guard index < tokens.count, tokens[index].symbol.category == 1 else { return false }
            index += 1
            while index < tokens.count, tokens[index].symbol.category != 2 {
                let token = tokens[index]
                guard case .character(_, let category) = token.symbol,
                      [10, 11, 12].contains(category), !token.protected, !token.frozenRelax else { return false }
                index += 1
            }
            guard index < tokens.count else { return false }
            index += 1
        }
        return true
    }

    func addToReset() throws {
        try linkCounter(readCounterName(), parent: textArg())
    }

    private func linkCounter(_ counter: CounterName, parent: String) throws {
        let child = counter.text
        let childKey = generatedControl("c@" + child)
        let parentKey = generatedControl("c@" + parent)
        guard childKey != parentKey, !descendants(of: childKey).contains(parentKey) else {
            throw fail("Cycle in counter reset lists")
        }
        // The internal \@addtoreset accepts names before either count has
        // been allocated. Only \newcounter's optional parent must exist.
        let affectsPage = isPageCounterOrChild(parentKey)
        if affectsPage { try synchronizePageChildren() }
        try appendReset(counter, to:parent)
        counterChildren[parentKey, default: []].insert(childKey)
        if affectsPage { refreshPageCounterChildren() }
        let argument = counter.argument
        let parentAnchor = controlToken("theH" + parent)
        // The \csname inside the original xdef creates a local \relax
        // meaning even though \noexpand preserves its name in the child.
        if !isDefined(parentAnchor.symbol) { assign(parentAnchor.symbol, .alias(.control("relax")), global:false, applyingGlobalDefinitions: false) }
        let body = [parentAnchor] + symbolList(".",point)
            + [controlToken("the"),controlToken("value")] + argument
        setTokenMacro("theH" + child,body,global:true)
    }

    private func isPageCounterOrChild(_ key: TeXSymbol) -> Bool {
        let page = TeXSymbol.control("c@page")
        return key == page || descendants(of: page).contains(key)
    }

    private func descendants(of root: TeXSymbol) -> Set<TeXSymbol> {
        var pending = Array(counterChildren[root] ?? [])
        var seen: Set<TeXSymbol> = []
        while let name = pending.popLast() {
            if seen.insert(name).inserted { pending.append(contentsOf: counterChildren[name] ?? []) }
        }
        return seen
    }

    private func refreshPageCounterChildren() {
        pageChildRegisters = Set(descendants(of: .control("c@page")).compactMap { key in
            if case .countRegister(let index)? = getMeaning(TeXToken(symbol: key, point: point)) {
                return index
            }
            return nil
        })
    }

    // Standard output executes the actual reset macro at each physical
    // shipout. Register reads only catch the layout up; they must not erase
    // assignments performed by a package's appended reset action.
    func synchronizePageChildren() throws {
        if io.shippingPage == nil { try advancePageProbe() }
    }

    func newCounter(publicCommand: Bool) throws {
        let counter = try readCounterName()
        let name = counter.text
        let target = generatedControl("c@" + name)
        guard !publicCommand || availableForDefinition(target) else { throw fail("LaTeX counter already defined: " + name) }
        let affectsPage = isPageCounterOrChild(target)
        if affectsPage { try synchronizePageChildren() }
        try allocateRegister(target, counter:10, meaning:TeXMeaning.countRegister)
        guard case .countRegister(let index)? = getMeaning(controlToken("c@" + name)) else {
            throw fail("Counter allocation did not create a count register")
        }
        try writeCount(index, value:0, global:true)
        setTokenMacro("cl@" + name, [], global:true)
        counterChildren[target] = []
        if affectsPage { refreshPageCounterChildren() }
        setTokenMacro("p@" + name, [], global:true)
        try appendReset(counter, to:"@ckpt")
        let argument = counter.argument
        setTokenMacro("theH" + name,[controlToken("the"),controlToken("value")] + argument,global:true)
        if availableForDefinition(generatedControl("the" + name)) {
            setTokenMacro("the" + name, [controlToken("@arabic"),controlToken("c@" + name)], global:true)
        } else { messages.append("Counter formatter already defined: " + "the" + name) }
        if publicCommand, let parent = try option() {
            let parentName = try textValue(parent)
            _ = try counterToken(parentName)
            try linkCounter(counter, parent: parentName)
        }
    }

    func expandCounterRepresentation(_ name: String, at point: SourcePoint, depth: Int?) throws {
        let format: String
        let number: Int64
        if name.hasPrefix("@") {
            format = String(name.dropFirst())
            try push(argument())
            number = Int64(try integer(deferBranchAt: depth))
        } else {
            format = name
            let counter = try counterToken(textArg())
            guard case .countRegister(let index)? = getMeaning(counter) else { throw fail("Expected count register") }
            number = try value(of:.count(index))
        }
        let text = try PageNumberFormat(rawValue: format)!.label(number)
        if format == "Roman" {
            try push(text.unicodeScalars.map { TeXToken(symbol: .character($0,11), point: point) })
        } else { try push(symbolList(text,point)) }
    }

    func changeCounter(add: Bool) throws {
        let target = try counterToken(textArg())
        let amount = try argument()
        var assignment = [controlToken("global")]
        if add { assignment.append(controlToken("advance")) }
        assignment.append(target)
        assignment += amount
        assignment.append(controlToken("relax"))
        try push(assignment)
    }
}
