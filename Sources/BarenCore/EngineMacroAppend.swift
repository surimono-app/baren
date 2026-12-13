extension EngineJob {
    private static let unexpandedAppendBody: [TeXSymbol] = [
        .control("edef"), .character("#", 6), .character("1", 12), .character("{", 1),
        .control("unexpanded"), .control("expandafter"), .character("{", 1),
        .character("#", 6), .character("1", 12), .character("#", 6), .character("2", 12),
        .character("}", 2), .character("}", 2)
    ]

    // This is an execution optimization, not an expandable primitive. Only the
    // ordinary document loop enables it; expansion-only scanners leave it off.
    // Neither the macro name nor the source filename determines eligibility.
    func executeUnexpandedMacroAppend(_ token: TeXToken) throws -> Bool {
        guard case .macro(let macro)? = getMeaning(token) else { return false }
        return try executeUnexpandedMacroAppend(token, macro: macro)
    }

    // The document dispatcher has already resolved the meaning. Reuse that
    // value instead of looking up every non-character token a second time.
    func executeUnexpandedMacroAppend(_ token: TeXToken, macro: TeXMacro) throws -> Bool {
        guard !token.protected, !token.frozenRelax,
              !globalNext, !longNext, !protectedNext, !outerNext,
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              !hasDefinedOuterMacro, tabularCellDepth == nil, primitiveAlignmentEntry == nil,
              macro.body.count == Self.unexpandedAppendBody.count,
              macro.prefix.isEmpty, macro.delimiters.count == 2,
              macro.delimiters.allSatisfy(\.isEmpty), macro.optionalFirst == nil,
              macro.documentArguments == nil, !macro.isOuter, !macro.isProtected,
              zip(macro.body, Self.unexpandedAppendBody).allSatisfy({ actual, expected in
                  actual.symbol == expected && !actual.protected && !actual.frozenRelax
              }),
              ["edef", "unexpanded", "expandafter"].allSatisfy({
                  isOriginalPrimitive(controlToken($0))
              }) else { return false }

        let arguments: [[TeXToken]]
        let markerFree: Bool
        do {
            restrictedScanDepth += 1
            defer { restrictedScanDepth -= 1 }
            let name = try argument(allowParagraph: macro.isLong)
            let contents = try unexpandedPayload(allowParagraph: macro.isLong)
            markerFree = contents.markerFree
            arguments = [name, contents.tokens]
        } catch let error as InterruptedMacroArgument {
            try push([error.paragraph])
            try recover(error.diagnostic)
            return true
        }
        func interpretOriginalBody() throws -> Bool {
            try pushExpansion(replacingParameters(in: macro.body.tokens(in: self), arguments: arguments))
            return true
        }

        // Parameterized, undefined, primitive and non-single-token targets keep
        // their normal expansion/scanning behavior, including their diagnostics.
        guard arguments[0].count == 1, let target = arguments[0].first,
              // The ordinary macro replacement has seven preceding tokens
              // when #2 is inserted, even if the target's own body is empty.
              arguments[1].count <= 250_000 - 7,
              !target.protected, !target.frozenRelax,
              case .macro(let original)? = getMeaning(target),
              original.prefix.isEmpty, original.delimiters.isEmpty,
              original.optionalFirst == nil, original.documentArguments == nil,
              !original.isOuter else { return try interpretOriginalBody() }

        let payload = arguments[1]
        var ranges: [ArraySlice<TeXToken>] = []
        var body: [TeXToken]
        let oldCount: Int
        if let count = original.appendUnexpandedTokenCount {
            oldCount = count
            guard oldCount + payload.count < 250_000 else { return try interpretOriginalBody() }
            // Keep immutable prefixes in decreasing size order. Each retained
            // slice is at least twice the size of its successor, so a bounded
            // definition has at most 18 slices. Charge every copied token,
            // including the whole coalesced tail, even on a branch from a
            // saved meaning. No choice depends on Swift's buffer ownership.
            ranges = original.body.ranges
            var first = ranges.count
            var capacity = payload.count * 2
            while first > 0, !payload.isEmpty,
                  ranges[first - 1].count < max(32, 2 * capacity) {
                first -= 1
                capacity += ranges[first].count
            }
            body = []
            body.reserveCapacity(min(250_000, capacity))
            for slice in ranges[first...] {
                try JobDeadline.check()
                body.append(contentsOf: slice)
            }
            ranges.removeLast(ranges.count - first)
        } else {
            // A normal definition can use two different catcode-6 characters
            // for a literal parameter. Expansion keeps the second; unexpanded
            // then duplicates that token. Normalize once, never assume ##.
            body = []
            body.reserveCapacity(original.body.count)
            var index = 0, decodedCount = 0
            while index < original.body.count {
                if index.isMultiple(of: Self.cancellationInterval) { try JobDeadline.check() }
                let value = original.body[index]
                index += 1
                if value.symbol.category == 6 {
                    guard index < original.body.count,
                          original.body[index].symbol.category == 6 else {
                        return try interpretOriginalBody()
                    }
                    let literal = original.body[index]
                    index += 1
                    body.append(literal)
                    body.append(literal)
                } else {
                    body.append(value)
                }
                decodedCount += 1
            }
            try spend(original.body.count)
            oldCount = decodedCount
        }
        // generalText's balanced-group limit and edef's encoded-body limit
        // remain distinct when literal parameter characters are present.
        guard oldCount + payload.count < 250_000 else { return try interpretOriginalBody() }
        try JobDeadline.check()
        let prefixCount = ranges.reduce(0) { $0 + $1.count }
        // Only a certified payload can be copied without inspecting each
        // token again. Charge each bounded transfer and the assignment.
        // The proof can change execution cost: without it we must charge
        // the per-token encoding loop below, even if no marker is found.
        // Allocation still includes every copied token and coalesced slice.
        if markerFree {
            guard prefixCount + body.count + payload.count <= 250_000 else { return try interpretOriginalBody() }
            body.reserveCapacity(body.count + payload.count)
            var cursor = 0
            while cursor < payload.count {
                try JobDeadline.check()
                try spend()
                let end = min(cursor + Self.cancellationInterval, payload.count)
                body.append(contentsOf: payload[cursor..<end])
                cursor = end
            }
        } else {
            body.reserveCapacity(min(250_000, body.count + payload.count * 2))
            for (index, value) in payload.enumerated() {
                if index.isMultiple(of: Self.cancellationInterval) { try JobDeadline.check() }
                if value.symbol.category == 6 { body.append(value) }
                body.append(value)
                guard prefixCount + body.count <= 250_000 else { return try interpretOriginalBody() }
            }
        }
        allocated += body.count
        guard allocated <= 5_000_000 else { throw fail("TeX expansion limit exceeded") }
        try spend(markerFree ? 1 : payload.count + 1)
        try JobDeadline.check()

        textGroupBoundary()
        var result = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
        if !ranges.isEmpty {
            if body.isEmpty {
                result.body = original.body
            } else {
                ranges.append(body[...])
                result.body = TeXMacroBody(TeXTokenSegments(ranges))
            }
        }
        result.appendUnexpandedTokenCount = oldCount + payload.count
        assign(target.symbol, .macro(result), global: false)
        point = macro.body[macro.body.count - 1].point
        try finishAssignment()
        return true
    }

    // While scanning an expanded definition, the common sequence
    // \unexpanded\expandafter{\stored} copies one argument-free macro without
    // expanding its contents. Avoid putting that entire body back through raw;
    // subsequent tokens (the expanded tail) still use the normal edef scanner.
    // Only a complete, already-tokenized pattern is eligible. Real input,
    // aliases/redefinitions, argument-taking macros and observable scanners
    // keep their ordinary path, with no speculative input consumption.
    func transferUnexpandedMacroBody(to result: inout [TeXToken]) throws -> Bool {
        guard nfssBodyAcquisition == nil, !hasDefinedOuterMacro, tabularCellDepth == nil, primitiveAlignmentEntry == nil,
              expansionDepth < 62, frames.count < 510,
              let frame = frames.last, frame.reader == nil,
              frame.cursor <= frame.tokenCount - 4 else { return false }
        let start = frame.cursor
        let expandAfter = frame.token(at: start)
        let opening = frame.token(at: start + 1)
        let target = frame.token(at: start + 2)
        let closing = frame.token(at: start + 3)
        guard expandAfter.symbol == .control("expandafter"), isOriginalPrimitive(expandAfter),
              !expandAfter.protected, !expandAfter.frozenRelax,
              opening.symbol.category == 1, closing.symbol.category == 2,
              !opening.protected, !opening.frozenRelax, !closing.protected, !closing.frozenRelax,
              !target.protected, !target.frozenRelax,
              case .macro(let macro)? = getMeaning(target),
              macro.prefix.isEmpty, macro.delimiters.isEmpty,
              macro.optionalFirst == nil, macro.documentArguments == nil,
              !macro.isOuter else { return false }

        try JobDeadline.check()
        // Parameter pairs are decoded by macro expansion, then quoted by
        // unexpanded when inserted into a macro definition. Mixed catcode-6
        // spellings therefore retain the second marker, exactly as normal.
        var encoded: [TeXToken] = []
        encoded.reserveCapacity(macro.body.count)
        var index = 0, decodedCount = 0, balance = 0
        while index < macro.body.count {
            if index.isMultiple(of: Self.cancellationInterval) { try JobDeadline.check() }
            var token = macro.body[index]
            index += 1
            if token.symbol.category == 6 {
                guard index < macro.body.count, macro.body[index].symbol.category == 6 else { return false }
                token = macro.body[index]
                index += 1
                encoded.append(token)
            }
            if token.symbol.category == 1 { balance += 1 }
            if token.symbol.category == 2 { balance -= 1 }
            guard balance >= 0, token.symbol != .loaderBoundary else { return false }
            encoded.append(token)
            decodedCount += 1
        }
        // An unbalanced expansion may close the general text early. Leave that
        // grammar and both its limits/diagnostics to the existing scanner.
        guard balance == 0, decodedCount < 250_000 else { return false }
        point = target.point
        // The old path allocates the expanded macro body and a one-token input
        // containing the delayed opening brace. Keep that cumulative budget.
        allocated += decodedCount + 1
        guard allocated <= 5_000_000 else { throw fail("TeX expansion limit exceeded") }
        try spend(4)
        try JobDeadline.check()
        frame.cursor += 4
        point = closing.point
        guard result.count + encoded.count <= 250_000 else { throw fail("Expanded token list is too large") }
        result.append(contentsOf: encoded)
        return true
    }
}
