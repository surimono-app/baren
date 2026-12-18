// Older output wrappers assign the kernel page vbox to a register,
// run state-only hooks after the vbox closes, then pass it to the saved
// shipout. The native page stays opaque throughout this handoff.
extension EngineJob {
    private func shipoutBody(_ token: TeXToken, limit: Int) -> [TeXToken]? {
        guard case .macro(let macro)? = getMeaning(token),
              macro.prefix.isEmpty, macro.delimiters.isEmpty,
              macro.optionalFirst == nil, macro.documentArguments == nil,
              !macro.isOuter, macro.body.count <= limit,
              macro.body.allSatisfy({ !$0.protected && !$0.frozenRelax }) else { return nil }
        return Array(macro.body)
    }

    func isLegacyPageRegister(_ token: TeXToken) -> Bool {
        if case .characterConstant(255)? = getMeaning(token) { return true }
        return false
    }

    // Check both stages before transferring control. TeX places the
    // afterassignment token just inside the new vbox, when the register
    // is still void. Its aftergroup action precedes the kernel endgroup.
    func legacyShipoutAction() throws -> TeXToken? {
        let token = controlToken("shipout")
        if primitiveName(token) == "shipout" { return nil }
        guard let body = shipoutBody(token, limit: 7), body.count >= 6,
              primitiveName(body[0]) == "afterassignment", primitiveName(body[2]) == "global",
              primitiveName(body[3]) == "setbox", isLegacyPageRegister(body[4]),
              body[5].symbol == .character("=", 12), body.dropFirst(6).allSatisfy(isScannedSpace),
              let test = shipoutBody(body[1], limit: 8), test.count == 8,
              primitiveName(test[0]) == "ifvoid", isLegacyPageRegister(test[1]),
              primitiveName(test[2]) == "relax", primitiveName(test[3]) == "aftergroup",
              primitiveName(test[5]) == "else", test[4].symbol == test[6].symbol,
              primitiveName(test[7]) == "fi", state.boxes[255] == nil,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty != false else {
            throw fail("An explicit shipout definition during standard page output is unsupported")
        }
        return test[4]
    }

    func executeLegacyShipout(_ action: TeXToken, context: StandardOutputPageContext) throws {
        let depth = saved.count
        guard !context.holdsLegacyPage, state.boxes[255] == nil, state.globalDefinitions == 0,
              afterAssignmentToken == nil else { throw fail("Unavailable legacy shipout register") }
        context.holdsLegacyPage = true
        defer { context.holdsLegacyPage = false }
        var delivered = false
        try scanArgument([action]) {
            try scanStandardOutputActions { token in
                guard !delivered else { throw fail("Unexpected material after the legacy shipout") }
                switch primitiveName(token) {
                case "shipout":
                    guard saved.count == depth, state.globalDefinitions == 0, afterAssignmentToken == nil,
                          try primitiveName(nonspace("shipout box")) == "box",
                          try isLegacyPageRegister(nonspace("shipout register")) else {
                        throw fail("A legacy shipout must return the original box exactly once")
                    }
                    delivered = true
                case "global":
                    let next = try nonspace("global assignment")
                    if primitiveName(next) == "setbox" {
                        try captureLegacyShipoutPrefix()
                    } else {
                        try push([next])
                        try execute(token)
                    }
                default: try execute(token)
                }
            }
        }
        guard delivered else { throw fail("A legacy shipout must return the original box exactly once") }
        // The global vbox assignment followed by a destructive box read
        // leaves the register void at every save level.
        storeBox(nil, in: 255, global: true)
    }

    // A legacy picture hook may wrap the page in a vbox. Isolate and
    // actually pack its prefix, accepting only a zero-height, ink-free
    // overlay with no interline glue before the original page.
    private func captureLegacyShipoutPrefix() throws {
        guard state.globalDefinitions == 0, afterAssignmentToken == nil,
              try isLegacyPageRegister(nonspace("legacy shipout register")) else {
            throw fail("Only a legacy page wrapper may replace the shipout register")
        }
        var command = try nonspace("legacy shipout vbox")
        if command.symbol == .character("=", 12) { command = try nonspace("legacy shipout vbox") }
        guard primitiveName(command) == "vbox" else {
            throw fail("Expected a natural vbox around the original page")
        }
        let page = try captureStandardOutputLayer {
            let box = try packVerticalBox(.vbox, returningLegacyPage: true)
            guard box.height == 0, box.depth == 0, box.width <= state.dimensions["textwidth", default: 0] else {
                throw fail("A legacy shipout wrapper must preserve the original page dimensions")
            }
            return box
        }
        guard page.runs.isEmpty, page.rules.isEmpty, page.paintOrder?.isEmpty != false else {
            throw fail("Painted material in a legacy shipout wrapper is unsupported")
        }
    }
}
