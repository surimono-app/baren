extension EngineJob {
    // Large replacements can retain the already scanned arguments and the
    // original definition instead of copying their tokens into a flat array.
    // A small, bounded slice table keeps metadata below the avoided payload;
    // other replacements use the ordinary materializing path.
    func segmentedMacroReplacement(_ body: [TeXToken], arguments: [[TeXToken]],
                                   balancedArguments: UInt16, paragraphFreeArguments: UInt16) throws -> TeXFrame? {
        // Each substitution consumes a pair of tokens. If even replacing
        // every pair with the largest argument cannot reach the slice
        // threshold, let the caller materialize and validate just once.
        if body.count < 32, arguments.count <= 16 {
            try JobDeadline.check()
            var width = 2
            for argument in arguments {
                width = max(width, min(32, argument.count))
            }
            if body.count + (body.count / 2) * (width - 2) < 32 { return nil }
        }
        var slices: [ArraySlice<TeXToken>] = []
        var proofs: [Int: BalancedMacroArgument] = [:]
        var cursor = 0, literalStart = 0, count = 0, nextDeadlineCheck = 0
        while cursor < body.count {
            if cursor >= nextDeadlineCheck {
                try JobDeadline.check()
                nextDeadlineCheck = cursor + 1024
            }
            guard body[cursor].symbol.category == 6 else { cursor += 1; continue }
            if literalStart < cursor {
                slices.append(body[literalStart..<cursor])
                count += cursor - literalStart
            }
            cursor += 1
            guard cursor < body.count else { throw fail("Trailing parameter marker") }
            let key = body[cursor]
            cursor += 1
            if key.symbol.category == 6 {
                // Decoding ## retains the second token, including its source
                // point, category spelling and all execution attributes.
                slices.append(body[(cursor - 1)..<cursor])
                count += 1
            } else {
                guard let literal = key.symbol.literal, let index = Int(literal),
                      index > 0, index <= arguments.count else {
                    throw fail("Invalid parameter in macro body")
                }
                let argument = arguments[index - 1]
                // Check every insertion, including an empty argument. Literal
                // suffixes retain the ordinary replacement's existing bound.
                guard count + argument.count <= 250_000 else { throw fail("Macro invocation is too large") }
                if !argument.isEmpty { slices.append(argument[...]) }
                if index <= 16, argument.count > 1,
                   balancedArguments & (UInt16(1) << (index - 1)) != 0 {
                    proofs[count] = BalancedMacroArgument(tokens: argument, parameter: UInt8(index),
                        paragraphFree: paragraphFreeArguments & (UInt16(1) << (index - 1)) != 0)
                }
                count += argument.count
            }
            literalStart = cursor
            // Do not allocate unbounded metadata for a highly fragmented
            // body. The fallback still validates the complete replacement.
            if slices.count > 64 { return nil }
        }
        if literalStart < body.count {
            slices.append(body[literalStart...])
            count += body.count - literalStart
        }
        // A slice and its starting offset replace a run of full tokens.
        // Borrow even short repeated arguments when we save at least two
        // token copies per index entry on average. Use the same structural
        // cutoff on both hosts so allocation charges cannot depend on ABI.
        guard count >= 32, slices.count <= 64, count >= slices.count * 2 else { return nil }
        // Below four tokens per slice we previously read from a flat
        // buffer. Keep those read boundaries and execution charges without
        // changing how existing segmented frames copy verified ranges.
        let frame = TeXFrame(TeXTokenSegments(slices,
            copiesVerifiedRunsAcrossSlices: count < slices.count * 4))
        frame.balancedArguments = proofs
        return frame
    }
}
