// The standard LaTeX output routine advances c@page after shipout, then
// executes cl@page inside stepcounter's local group. Packages may append
// executable tokens there; a static list of child register IDs is insufficient.
extension EngineJob {
    var hasPageCounterActions: Bool {
        guard pageProfileActive else { return false }
        let token = controlToken("cl@page")
        guard let meaning = getMeaning(token), primitiveName(token) != "relax" else { return false }
        if case .macro(let macro) = meaning, macro.body.isEmpty, macro.prefix.isEmpty,
           macro.delimiters.isEmpty, macro.optionalFirst == nil, macro.documentArguments == nil {
            return false
        }
        return true
    }

    func applyPageCounterActions(after page: Int64, marks: TeXMarkSnapshot, withinOutputGroup: Bool = false) throws {
        guard hasPageCounterActions else { return }
        guard state.globalDefinitions == 0 else {
            throw fail("Page-counter output actions with nonzero globaldefs are unsupported")
        }
        guard !isApplyingPageCounterActions, saved.count < 512 else {
            throw fail("Recursive or over-nested page-counter output actions are unsupported")
        }
        let eventStart = events.count
        let depth = saved.count
        isApplyingPageCounterActions = true
        let oldPage = io.shippingPage
        let oldMarks = activeOutputMarks
        io.shippingPage = page + 1
        activeOutputMarks = marks
        defer {
            io.shippingPage = oldPage
            activeOutputMarks = oldMarks
            isApplyingPageCounterActions = false
            // A failed action aborts this job, but do not leave an output
            // scope behind while the diagnostic unwinds through the caller.
            while saved.count > depth {
                state = saved.removeLast()
                _ = groups.popLast()
                afterGroupTokens.removeValue(forKey: saved.count + 1)
            }
            // These groups belong to the output routine, not the paragraph
            // being resumed. Their text-boundary events must not split it.
            events.removeSubrange(eventStart..<events.count)
        }
        // The output group contains stepcounter's inner group. Its
        // aftergroup tokens run before the output group closes. Local
        // changes disappear before the document resumes; global changes
        // survive both scopes. A typeout adds its own observation group.
        if !withinOutputGroup { beginGroup(.output, semi: false) }
        var program = [controlToken("begingroup"), controlToken("let"),
                       controlToken("@elt"), controlToken("@stpelt"),
                       controlToken("cl@page"), controlToken("endgroup")]
        if !withinOutputGroup { program.append(TeXToken(symbol: .character("}", 2), point: point)) }
        var checkedEvents = eventStart
        try scanArgument(program) {
            while let token = try nextExpanded() {
                try execute(token)
                // Page-counter hooks currently admit state changes and
                // immediate messages, not additional page material, page
                // assignments or delayed I/O. Reject those effects explicitly.
                for event in events[checkedEvents...] {
                    if case .textBoundary = event { continue }
                    throw fail("Layout or delayed I/O in page-counter output actions is unsupported")
                }
                checkedEvents = events.count
                if !pending.isEmpty {
                    throw fail("Text in page-counter output actions is unsupported")
                }
            }
        }
        guard saved.count == depth else { throw fail("Unbalanced page-counter output action group") }
    }
}
