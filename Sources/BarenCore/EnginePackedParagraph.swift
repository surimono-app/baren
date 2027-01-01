// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

// The same delimiter ends a packed paragraph and its containing list.
// Only the vertical interpreter consumes it. Nested groups close normally.
extension InternalVerticalMode {
    func closes(at depth: Int, category: Int?, name: String?) -> Bool {
        depth == group && (category == 2 || name == "egroup")
    }

    static func startsParagraph(name: String) -> Bool {
        switch name {
        // A control space starts a paragraph even at the top of a vbox.
        // Ordinary category-10 spaces are still discarded in vertical mode.
        case "noindent", "indent", "leavevmode", "baren@textfont", "char", "hskip", "vrule", " ",
             "rule", "unhbox", "unhcopy", "tabular", "baren@begintabular":
            return true
        default: return FixedGlue(name, along: .horizontal) != nil
        }
    }

    // These commands insert the current \par in front of themselves.
    // It can consume the backed-up token or change its meaning.
    static func endsParagraph(before name: String?) -> Bool {
        switch name {
        case "hrule", "vskip", "unvbox", "unvcopy", "pagediscards", "splitdiscards", "addpenalty":
            return true
        default: return FixedGlue(name, along: .vertical) != nil
        }
    }
}

extension EngineJob {
    // The format wrapper can remove trailing glue. The saved primitive
    // still resolves to "par", even after redefining the public command.
    static let formatParagraphName = "baren@formatpar"

    // The raw form bypasses para/begin but still uses the public
    // everypar. Keep the saved primitive distinct at paragraph entry.
    static let rawParagraphDefinitions = #"""
    \ExplSyntaxOn
    \let\tex_noindent:D\noindent
    \let\baren@raw@noindent\tex_noindent:D
    \msg_new:nnn{latex2e}{raw-para}{RawNoindent~requires~vertical~mode}
    \long\def\para_raw_noindent:{
      \mode_if_vertical:TF{\baren@raw@noindent}
        {\msg_error:nn{latex2e}{raw-para}\tex_noindent:D}}
    \let\RawNoindent\para_raw_noindent:
    \ExplSyntaxOff
    """#

    func appendPackedParagraph(_ first: TeXToken, level: Int) throws {
        if !verticalBoxLevels[level].nodes.isEmpty {
            let skip = glue(.parameter("parskip"))
            verticalBoxLevels[level].nodes.append(.glue(skip))
        }
        let lines = try packedParagraph(first, level: level)
        let insertions = pageProbe?.measuredParagraphInsertions ?? [:]
        for index in 0...lines.count {
            for node in insertions[index] ?? [] {
                verticalBoxLevels[level].contribute(node, interline: interlineGlue)
            }
            guard index < lines.count else { break }
            let line = lines[index]
            if line.precedingPenalty != 0 {
                verticalBoxLevels[level].nodes.append(.penalty(line.precedingPenalty))
            }
            verticalBoxLevels[level].contribute(.box(line), interline: interlineGlue)
            // TeX appends adjustment lists without changing the
            // previous depth of the paragraph line itself.
            for id in line.trailingAdjustments {
                guard let nodes = packedVerticalAdjustments.removeValue(forKey: id) else {
                    throw fail("Missing packed vertical adjustment")
                }
                verticalBoxLevels[level].nodes += nodes
            }
        }
    }

    private func canInsertParBeforeAlignment(at level: Int) -> Bool {
        // Invalid prefixes and restricted lists still go through execute.
        guard assignmentPrefixes.isEmpty, !inRestrictedHorizontalBox,
              (tabularCellDepth ?? 0) <= verticalBoxLevels[level].group else { return false }
        // Both tabular implementations can suppress \par, even in a vbox
        // inside a cell. Inserting an empty, parameterless macro would
        // reread the same token forever. A macro taking an argument can
        // still consume it, even if the replacement text is empty.
        if case .macro(let macro)? = getMeaning(controlToken("par")),
           macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
           macro.documentArguments == nil, macro.body.isEmpty { return false }
        return true
    }

    private func packedParagraph(_ first: TeXToken, level: Int) throws -> [StoredHorizontalBox] {
        let outerHBoxes = horizontalBoxGroups.count
        verticalBoxLevels[level].previousParagraphLines = 0
        verticalBoxLevels[level].paragraph = true
        defer { verticalBoxLevels[level].paragraph = false }
        emit(.beginPackedParagraph(first.point))
        try push([first])
        let end: ParagraphEnd
        while true {
            let token = try take("paragraph in a vertical box", ordinaryExecution: true)
            if try expandOne(token) { continue }
            let name = primitiveName(token)
            if verticalBoxLevels[level].closes(at: saved.count, category: token.symbol.category, name: name) {
                if state.xeInterTokenState > 0, try finishXeRun(before: token) { continue }
                end = .delimiter
                try push([token])
                break
            }
            if horizontalBoxGroups.count == outerHBoxes {
                let insertsPar = name == "halign" ? canInsertParBeforeAlignment(at: level)
                    : InternalVerticalMode.endsParagraph(before: name)
                if state.xeInterTokenState > 0,
                   name == "center" || name == "endcenter" || name == "par" ||
                   name == Self.formatParagraphName || name == "vspace" || insertsPar,
                   try finishXeRun(before: token) { continue }
                if let name, name == "center" || name == "endcenter" {
                    try expandCenterList(name)
                    continue
                }
                if name == "par" || name == Self.formatParagraphName {
                    end = name == "par" ? .primitive : .command
                    break
                }
                if name == "vspace" {
                    try pushParagraphSpace(starred: takeStar(), amount: argument())
                    continue
                }
                if insertsPar {
                    // TeX's head_for_vmode reads the current \par before
                    // rereading the vertical command. A local definition
                    // may contribute material or consume that command.
                    try push([controlToken("par"), token])
                    continue
                }
            }
            if hookRegistry.startsParagraph || afterAssignmentToken != nil || state.tokenLists[12]?.isEmpty == false ||
                state.xeInterTokenState > 0,
               try startEveryPar(before: token, hook: state.tokenLists[12] ?? []) { continue }
            try execute(token)
        }
        let firstID = nextStoredBoxID
        emit(.storePackedParagraph(firstID: firstID, end: end))
        try advanceLayoutProbe()
        guard let layout = pageProbe else { throw fail("Missing packed paragraph") }
        let lines = layout.measuredParagraphLines
        verticalBoxLevels[level].previousParagraphLines = layout.measuredParagraphLineCount
        nextStoredBoxID += lines.count
        try resetParagraphShape()
        guard innerMathList != nil else { return lines }
        return lines.map { original in
            var line = original
            line.mathDirection = true
            return line
        }
    }
}
