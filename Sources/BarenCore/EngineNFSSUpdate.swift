// The reference size@update token sequence is adapted from LaTeX under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    // The public size@update macro stays ordinary TeX, including its meaning
    // and its saved aliases. Only the continuation after the selectfont hook
    // can lower this exact, side-effect-free format body to native operations.
    // A hook can replace any control below, install afterassignment/everyhbox,
    // or change globaldefs; all such cases take the ordinary interpreter path.
    private static let standardSizeUpdateBody: [TeXSymbol] = [
        .control("baselineskip"), .control("f@baselineskip"), .control("relax"),
        .control("baselineskip"), .control("f@linespread"), .control("baselineskip"),
        .control("normalbaselineskip"), .control("baselineskip"),
        .control("setbox"), .control("strutbox"), .control("hbox"), .character("{", 1),
        .control("vrule"), .control("@height"), .character(".", 12), .character("7", 12),
        .control("baselineskip"), .control("@depth"), .character(".", 12), .character("3", 12),
        .control("baselineskip"), .control("@width"), .control("z@"), .character("}", 2),
        .control("let"), .control("size@update"), .control("relax")
    ]

    private func simpleNFSSLiteral(_ name: String) -> String? {
        guard case .macro(let macro)? = getMeaning(controlToken(name)),
              macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
              macro.documentArguments == nil, !macro.isLong, !macro.isOuter, !macro.isProtected,
              macro.body.allSatisfy({ token in
                  guard !token.protected, !token.frozenRelax,
                        case .character(let scalar, let category) = token.symbol else { return false }
                  if "0123456789+-.,".unicodeScalars.contains(scalar) { return category == 12 }
                  if scalar == " " { return category == 10 }
                  // TeX's numeric scanner requires other-category digits,
                  // while its physical-unit keywords accept letters or others.
                  return ((65...90).contains(scalar.value) || (97...122).contains(scalar.value))
                      && (category == 11 || category == 12)
              }) else { return nil }
        return macro.body.compactMap { $0.symbol.literal }.joined()
    }

    func updateSelectedFontSize() throws {
        guard try lowerStandardSizeUpdate() else {
            try push([controlToken("size@update")])
            return
        }
    }

    private func lowerStandardSizeUpdate() throws -> Bool {
        let tail = standardOutputPageContext?.executingSizeUpdate
        guard assignmentPrefixes.isEmpty,
              (!engineProfile.isJapanese || tail != nil), state.globalDefinitions == 0, afterAssignmentToken == nil,
              tail == nil ? (state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true) : hasEmptyBoxHook(Self.everyHBoxRegister),
              saved.count < 512,
              case .macro(let update)? = getMeaning(controlToken("size@update")),
              update.prefix.isEmpty, update.delimiters.isEmpty, update.optionalFirst == nil,
              update.documentArguments == nil, !update.isLong, !update.isProtected, !update.isOuter,
              update.body.count == Self.standardSizeUpdateBody.count + (tail == nil ? 0 : 1),
              zip(update.body, Self.standardSizeUpdateBody).allSatisfy({ token, expected in
                  token.symbol == expected && !token.protected && !token.frozenRelax
              }),
              ["baselineskip", "setbox", "hbox", "vrule", "let", "relax"].allSatisfy({
                  isOriginalPrimitive(controlToken($0))
              }),
              case .skipRegister(12)? = getMeaning(controlToken("normalbaselineskip")),
              case .characterConstant(11)? = getMeaning(controlToken("strutbox")),
              case .dimensionRegister(12)? = getMeaning(controlToken("z@")), state.dimensions["z@"] == 0,
              try hasKernelMeaning(controlToken("@height"), named: "@height"),
              try hasKernelMeaning(controlToken("@depth"), named: "@depth"),
              try hasKernelMeaning(controlToken("@width"), named: "@width"),
              let baselineText = simpleNFSSLiteral("f@baselineskip"),
              let baseline = texDimension(baselineText), (0...1_073_741_823).contains(baseline),
              let spreadText = simpleNFSSLiteral("f@linespread"),
              let spread = texDimension((spreadText.isEmpty ? "1" : spreadText) + "pt"),
              (0...1_073_741_823).contains(spread) else { return false }

        if let tail {
            guard let token = update.body.last, token.symbol == tail, !token.protected, !token.frozenRelax, !token.alignmentEnd else { return false }
        }
        let scaled = baseline * spread / 65536
        guard scaled <= 1_073_741_823 else { return false }
        // Lower only the format prefix. During an isolated output reset the
        // checked spacing callback still runs, after the strut assignment.
        // The immutable zero-width rule material needs no new layout-probe
        // fragments, but each box assignment still gets a distinct identity.
        try spend(5)
        textGroupBoundary()
        storeGlue(.parameter("baselineskip"), .init(widthSP: baseline), global: false)
        storeGlue(.parameter("baselineskip"), .init(widthSP: scaled), global: false)
        storeGlue(.numbered(12), .init(widthSP: scaled), global: false)
        updateStrut(baseline: scaled)
        // size@update really packs a natural hbox. Preserve its order with
        // pending real box endings without forcing a new layout traversal.
        emit(.completedNaturalBoxPack)
        assign(.control("size@update"), .alias(.control("relax")), global: false)
        if tail != nil, let token = update.body.last { try push([token]) }
        return true
    }
}
