// LaTeX-derived shipout handling for the supported hdvips and hpdftex profiles.
// See Notices/LaTeX-command-format.md and Notices/Hyperref-driver.md.
struct HDvipsPagePatch {
    let declaration: DVIHyperrefSpecial
    let anchor: [PageRule]
}

struct HyperrefPageAnchor {
    let target: PageAnchor?
    /// Zero-based index of the shipout that ran the wrapper. The layout
    /// counts it, so one shipout that is applied twice repeats the index.
    let page: Int?
    /// The target has the name that hyperref built for this page. A page hook
    /// that writes any other name made a destination of the manuscript.
    let namesPage: Bool
}

extension EngineJob {
    var usesHDvipsPackage: Bool {
        (engineProfile == .dvi || engineProfile == .standard)
            && loader.loaded["hyperref.sty"] != nil && inputBudget.loadedTeXSources.contains("hdvips.def")
    }

    var usesHPDFTeXPackage: Bool {
        engineProfile == .pdfTeX && loader.loaded["hyperref.sty"] != nil
            && inputBudget.loadedTeXSources.contains("hpdftex.def")
    }

    var hyperrefPagePatchCount: Int {
        usesHPDFTeXPackage ? pdfResources.hyperrefPageAnchors.count : dviOutput.hdvipsPagePatches.count
    }

    // Standard selects DVI-mode packages. Only a loaded hdvips driver
    // enables their finite position protocol on this profile.
    var acceptsHDvipsPositions: Bool {
        engineProfile == .dvi || usesHDvipsPackage
    }

    // The pinned wrapper rebuilds the vbox around its original, unmodified
    // contents. Execute the prefix in a real local group. No callback may
    // replace the physical page, access it as a void register or add ink.
    func runHyperrefBoxPrefix(at source: SourcePoint) throws {
        let direct = usesHPDFTeXPackage
        let failure = "Unsupported " + (direct ? "hpdftex" : "hdvips") + " shipout box wrapper"
        guard assignmentPrefixes.isEmpty, afterAssignmentToken == nil,
              state.globalDefinitions == 0, state.boxes[44] == nil, saved.count < 510,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty != false else { throw fail(failure, at: source) }
        try scanOptionalEquals()
        guard primitiveName(try nonspace("shipout vbox")) == "vbox",
              try nonspace("shipout vbox").symbol.category == 1 else { throw fail(failure, at: source) }
        let body = try groupBody()
        guard body.count == 4, try hasKernelMeaning(body[0], named: "offinterlineskip"),
              body[1].symbol == .control("Hy@EveryPageBoxHook"), primitiveName(body[2]) == "box",
              try hasKernelMeaning(body[3], named: "ShipoutBox") else { throw fail(failure, at: source) }
        let depth = saved.count, conditionDepth = conditions.count, mark = events.count
        let x = state.dimensions["hoffset", default: 0], y = state.dimensions["voffset", default: 0]
        let offset = x == 0 && y == 0 ? nil : HDvipsPageOffset(xSP: x, ySP: y, percent: readerPageFrame?.percent ?? 100)
        beginGroup(.vbox, semi: false)
        try scanArgument([body[0]]) { try drainStandardOutputActions(allowParagraphReset: true) }
        var patch: DVIHyperrefSpecial?
        var anchor: [PageRule] = []
        var destination: PageAnchor?, builtName: String?
        try scanArgument([body[1]]) {
            try scanStandardOutputActions { token in
                switch primitiveName(token) {
                case "special" where !direct:
                    guard assignmentPrefixes.isEmpty,
                          afterAssignmentToken == nil else { throw fail(failure, at: token.point) }
                    let text = try spellTokens(expandList(argument()))
                    guard patch == nil, text.utf8.elementsEqual(DVIHyperrefSpecial.distiller.utf8) else {
                        throw fail("Unsupported hdvips page declaration", at: token.point)
                    }
                    patch = DVIHyperrefSpecial(pagePrefix: false, offset: offset, at: token.point)
                case "vbox" where (direct || patch != nil) && anchor.isEmpty && destination == nil:
                    let page = try packHyperrefPageAnchor(at: token.point)
                    if direct {
                        guard page.anchors.count == 1, let target = page.anchors.first,
                              page.rules.count == 1, let node = page.rules.first,
                              node.rotationAnchorID == target.id, node.xSP == target.xSP, node.ySP == target.ySP,
                              node.widthSP == 0, node.heightSP == 0 else {
                            throw fail("Unsupported hpdftex page anchor", at: token.point)
                        }
                        let kinds = (page.paintOrder ?? []).map(\.kind)
                        guard kinds == ["rule"] || kinds == ["colorPush", "rule", "colorPop"] else {
                            throw fail("Unbalanced hpdftex page anchor color", at: token.point)
                        }
                        destination = target.offset(byX: PageCoordinateOrigin.physicalOneInchSP + x,
                                                    y: PageCoordinateOrigin.physicalOneInchSP + y)
                    } else { anchor = try hdvipsPageAnchorRules(page, at: token.point) }
                case "xdef" where direct:
                    // hyperref stores the finished name of the page in this
                    // macro, in every branch, before it makes the anchor. The
                    // value counts only after an assignment in this hook: one
                    // of an earlier page can be equal. Look at the target
                    // without reading it, so the definition costs the same.
                    let name = TeXSymbol.control("@currentHpage"), target = definitionHead
                    try execute(token)
                    if builtName != nil || target == name { builtName = storedCharacters(of: name) }
                case "advance", "begingroup", "def", "edef", "escapechar", "fontencoding",
                     "futurelet", "global", "let", "long", "relax", "xdef":
                    try execute(token)
                case "endgroup" where saved.count > depth + 1: try execute(token)
                default:
                    guard token.symbol.category == 1 || (token.symbol.category == 2 && saved.count > depth + 1) else {
                        throw fail(failure, at: token.point)
                    }
                    try execute(token)
                }
            }
        }
        guard direct || patch != nil, primitiveName(body[2]) == "box", try hasKernelMeaning(body[3], named: "ShipoutBox"),
              saved.count == depth + 1, groups.last?.kind == .vbox, conditions.count == conditionDepth,
              afterGroupTokens[saved.count]?.isEmpty != false, afterAssignmentToken == nil,
              assignmentPrefixes.isEmpty, state.globalDefinitions == 0,
              hyperrefPagePatchCount < 4096 else { throw fail(failure, at: source) }
        try endGroup(semi: false)
        // The reset and its restoration are private to this wrapper.
        events.removeSubrange(mark...)
        if let patch {
            dviOutput.hdvipsPagePatches.append(HDvipsPagePatch(declaration: patch, anchor: anchor))
        } else {
            pdfResources.hyperrefPageAnchors.append(HyperrefPageAnchor(target: destination,
                page: standardOutputPageContext?.transition.physicalPageIndex,
                namesPage: destination.map { $0.id.utf8.elementsEqual((builtName ?? "").utf8) } ?? false))
        }
    }

    // Read a stored name without running any macro of the manuscript.
    private func storedCharacters(of name: TeXSymbol) -> String? {
        guard case .macro(let macro)? = getMeaning(TeXToken(symbol: name, point: point)),
              macro.prefix.isEmpty, macro.delimiters.isEmpty,
              // PDFLinkAnnotation.validName accepts no destination above 256 bytes.
              macro.body.count <= 256 else { return nil }
        var text = ""
        for token in macro.body {
            guard case .character(let character, _) = token.symbol else { return nil }
            text.unicodeScalars.append(character)
        }
        return text
    }

    // The live zero-sized vbox determines the offsets and odd/even margins.
    // Each driver checks its own navigation nodes after packing.
    private func packHyperrefPageAnchor(at source: SourcePoint) throws -> BarenPage {
        let error = "Unsupported " + (usesHPDFTeXPackage ? "hpdftex" : "hdvips") + " page anchor"
        guard state.tokenLists[Self.everyHBoxRegister]?.isEmpty != false,
              assignmentPrefixes.isEmpty,
              afterAssignmentToken == nil else { throw fail(error, at: source) }
        return try captureStandardOutputLayer(pageAnchor: true) {
            let box = try packVerticalBox(.vbox)
            guard box.width == 0, box.height == 0, box.depth == 0, box.horizontalShift == 0,
                  let nodes = box.verticalList, nodes.count == 5,
                  case .kern = nodes[0], case .kern = nodes[1], case .kern = nodes[2],
                  case .box(let line) = nodes[3], line.width == 0, line.height == 0, line.depth == 0,
                  line.horizontalShift == 0, line.verticalList == nil,
                  case .glue(let skip, nil) = nodes[4], skip.widthSP == 0,
                  skip.stretch.order == 1, skip.stretch.amountSP == 65_536, skip.shrink == skip.stretch
            else { throw fail(error, at: source) }
            return box
        }
    }

    private func hdvipsPageAnchorRules(_ page: BarenPage, at source: SourcePoint) throws -> [PageRule] {
        let error = "Unsupported hdvips page anchor"
        var order = page.paintOrder ?? []
        // color.sty may wrap the nonpainting triple in a local color
        // push/pop pair. No persistent color or other ink can escape.
        if order.count == 5, order.first?.kind == "colorPush", order.last?.kind == "colorPop" {
            order = Array(order.dropFirst().dropLast())
        }
        let expected: [DVIHyperrefSpecial.Kind] = [.start, .rectangle, .destination]
        guard page.rules.count == 3, order.count == 3 else { throw fail(error, at: source) }
        var result: [PageRule] = []
        for (step, kind) in zip(order, expected) {
            guard step.kind == "rule", page.rules.indices.contains(step.index) else { throw fail(error, at: source) }
            let item = page.rules[step.index]
            guard item.dviHyperref?.kind == kind, item.xSP == page.rules[0].xSP,
                  item.ySP == page.rules[0].ySP, item.widthSP == 0, item.heightSP == 0 else {
                throw fail(error, at: source)
            }
            result.append(item)
        }
        return result
    }

    // LaTeX builds the first-page special list inside an hbox. Run the
    // actual package macros and check every expanded declaration, in order.
    func runHyperrefFirstPage(_ contributions: [DocumentHook.Contribution]) throws -> [String] {
        let direct = usesHPDFTeXPackage
        let failure = "Unsupported " + (direct ? "hpdftex" : "hdvips") + " first-page material"
        guard standardOutputPageContext?.phase == .shipping, saved.count < 510,
              state.tokenLists[Self.everyHBoxRegister]?.isEmpty != false,
              hyperrefPagePatchCount == 1, dviOutput.hdvipsFirstPage == nil else { throw fail(failure) }
        let required = direct ? [] : [DVIHyperrefSpecial.setup, DVIHyperrefSpecial.defaultInfo, DVIHyperrefSpecial.prolog]
        var info: HDvipsDocumentInfo?
        var omitsInfo = false
        var step = 0, headers: [String] = []
        let depth = saved.count, conditionDepth = conditions.count
        beginGroup(.hbox, semi: false)
        for contribution in contributions where !contribution.tokens.isEmpty {
            guard !contribution.usesArguments else { throw fail(failure) }
            try scanArgument(contribution.tokens) {
                try scanStandardOutputActions { token in
                    switch primitiveName(token) {
                    case "pdfinfo" where direct: try execute(token)
                    case "special" where !direct:
                        guard assignmentPrefixes.isEmpty else { throw fail(failure) }
                        let text = try spellTokens(expandList(argument()))
                        // Some metadata packages leave the two driver setup
                        // specials adjacent. A missing DOCINFO is distinct from
                        // the usual empty-title/default-creator declaration.
                        if step == 1 && text.utf8.elementsEqual(DVIHyperrefSpecial.prolog.utf8) {
                            omitsInfo = true
                            step += 1
                        }
                        if step == 1 && !text.utf8.elementsEqual(DVIHyperrefSpecial.defaultInfo.utf8) {
                            do { info = try HDvipsDocumentInfo.parse(text) }
                            catch { throw fail("Unsupported hdvips first-page declaration", at: token.point) }
                            step += 1
                        } else if step < required.count, text.utf8.elementsEqual(required[step].utf8) {
                            step += 1
                            if step == required.count {
                                dviOutput.hdvipsFirstPage = DVIHyperrefSpecial(pagePrefix: true,
                                    offset: dviOutput.hdvipsPagePatches[0].declaration.pageOffset, info: info,
                                    omitsInfo: omitsInfo, leadingHeaders: headers.count, at: token.point)
                            }
                        } else if step == required.count, let stock = try dviPaperSpecial(text, at: token.point) {
                            let size = PDFMediaRegisters(width: stock.widthSP, height: stock.heightSP)
                            guard dviOutput.hdvipsPaper == nil else { throw fail(failure, at: token.point) }
                            dviOutput.hdvipsPaper = size
                        } else if (step == 0 || step == required.count), isStandardDVIHeader(text),
                                  headers.count < 1024 {
                            headers.append("l3backend-dvips.pro")
                        } else {
                            throw fail("Unsupported hdvips first-page declaration", at: token.point)
                        }
                    case "begingroup", "def", "edef", "xdef", "futurelet", "global", "let", "long", "relax":
                        try execute(token)
                    case "endgroup" where saved.count > depth + 1:
                        try execute(token)
                    default:
                        guard case .tokenRegister? = getMeaning(token) else { throw fail(failure, at: token.point) }
                        try execute(token)
                    }
                }
            }
            guard conditions.count == conditionDepth, assignmentPrefixes.isEmpty,
                  state.globalDefinitions == 0, afterAssignmentToken == nil else { throw fail(failure) }
        }
        guard step == required.count, saved.count == depth + 1, groups.last?.kind == .hbox,
              afterGroupTokens[saved.count]?.isEmpty != false else { throw fail(failure) }
        try endGroup(semi: false)
        return headers
    }

    func attachHDvipsPrefix(to page: inout BarenPage, at index: Int, count: Int) throws {
        guard usesHDvipsPackage || dviOutput.hdvipsFirstPage != nil || !dviOutput.hdvipsPagePatches.isEmpty else { return }
        guard let first = dviOutput.hdvipsFirstPage, dviOutput.hdvipsPagePatches.count == count else {
            throw fail("Missing hdvips declarations at physical shipout")
        }
        let offset = dviOutput.hdvipsPagePatches[index].declaration.pageOffset
        let originX = PageCoordinateOrigin.physicalOneInchSP + (offset?.xSP ?? 0)
        let originY = PageCoordinateOrigin.physicalOneInchSP + (offset?.ySP ?? 0)
        page.trackPaintOrder()
        var prefix: [PaintStep] = []
        let patch = dviOutput.hdvipsPagePatches[index]
        for item in index == 0 ? [first, patch.declaration] : [patch.declaration] {
            prefix.append(PaintStep(kind: "rule", index: page.rules.count))
            page.rules.append(PageRule(xSP: originX, ySP: originY, widthSP: 0, heightSP: 0, dviHyperref: item))
        }
        if !patch.anchor.isEmpty {
            let box = DVIBoxIdentity()
            for rule in patch.anchor {
                prefix.append(PaintStep(kind: "rule", index: page.rules.count))
                page.rules.append(PageRule(xSP: originX + rule.xSP, ySP: originY + rule.ySP,
                    widthSP: 0, heightSP: 0, dviHyperref: rule.dviHyperref, dviBox: box))
            }
        }
        page.paintOrder = prefix + (page.paintOrder ?? [])
    }
}
