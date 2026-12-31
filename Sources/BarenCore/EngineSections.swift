// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

// The class supplies the counter, level, margins, vertical glue and font
// commands. Title tokens execute with the requested font and normal TeX
// grouping, so user macros, links and labels keep their ordinary meanings.
package struct SectionLayout: Sendable {
    package let indent: Int64
    package let before: TeXGlue
    package let after: TeXGlue
    package let penalty: Int64
    package let indentNext: Bool
    package let point: SourcePoint
}

extension EngineJob {
    // Adapted from ltsect.dtx. Packages save the original controls with \let
    // and invoke those copies from wrappers after inspecting the title.
    static let sectionCompositorDefinitions = #"""
    \def\@sect#1#2#3#4#5#6[#7]#8{%
      \ifnum #2>\c@secnumdepth
        \let\@svsec\@empty
      \else
        \refstepcounter{#1}%
        \protected@edef\@svsec{\@seccntformat{#1}\relax}%
      \fi
      \@tempskipa #5\relax
      \ifdim \@tempskipa>\z@
        \begingroup
          #6{%
            \@hangfrom{\hskip #3\relax\@svsec}%
              \interlinepenalty \@M #8\@@par}%
        \endgroup
        \csname #1mark\endcsname{#7}%
        \addcontentsline{toc}{#1}{%
          \ifnum #2>\c@secnumdepth \else
            \protect\numberline{\csname the#1\endcsname}%
          \fi
          #7}%
      \else
        \def\@svsechd{%
          #6{\hskip #3\relax
          \@svsec #8}%
          \csname #1mark\endcsname{#7}%
          \addcontentsline{toc}{#1}{%
            \ifnum #2>\c@secnumdepth \else
              \protect\numberline{\csname the#1\endcsname}%
            \fi
            #7}}%
      \fi
      \@xsect{#5}}
    \def\@ssect#1#2#3#4#5{%
      \@tempskipa #3\relax
      \ifdim \@tempskipa>\z@
        \begingroup
          #4{%
            \@hangfrom{\hskip #1}%
              \interlinepenalty \@M #5\@@par}%
        \endgroup
      \else
        \def\@svsechd{#4{\hskip #1\relax #5}}%
      \fi
      \@xsect{#3}}
    """#

    // The kernel first enables indentation and then, for a negative skip,
    // calls the false setter. Packages may alias the latter to the former
    // or wrap either one. Preserve the fast path for an unmodified kernel.
    private func sectionSpacing(_ before: TeXGlue) throws -> (spacing: TeXGlue, indent: Bool) {
        let negative = before.widthSP < 0
        let enable = controlToken("@afterindenttrue")
        let disable = controlToken("@afterindentfalse")
        if afterAssignmentToken == nil, state.globalDefinitions == 0,
           try hasKernelMeaning(enable, named: "@afterindenttrue"),
           try !negative || hasKernelMeaning(disable, named: "@afterindentfalse") {
            state.indentAfterHeading = !negative
            assign(.control("if@afterindent"), .alias(.control(negative ? "iffalse" : "iftrue")), global: false)
            return (negative ? before.negated : before, !negative)
        }
        flushText()
        let depth = saved.count, branches = conditions.count, first = events.count
        guard inputContext.streamDepth < 16 else { throw fail("Section indentation actions nested too deeply") }
        guard case .skipRegister(let index)? = getMeaning(controlToken("@tempskipa")) else {
            throw fail("Redefined section spacing register")
        }
        let skip = GlueRegister.numbered(index)
        // The first assignment precedes the setter and owns a pending
        // afterassignment token. Its result is tested *after* the setter.
        func run(_ commands: [TeXToken], assigning value: TeXGlue) throws {
            try assignGlue(skip, value, global: assignmentIsGlobal(false))
            try scanArgument(commands) {
                try finishAssignment()
                while let token = try nextExpanded(ordinaryExecution: true) {
                    if token.symbol.category == 10 { continue }
                    switch primitiveName(token) {
                    case "shipout", "@startsection", "baren@startsection", "end", "baren@enddocument":
                        throw fail("Unsupported command in a section indentation action")
                    case "endgroup" where saved.count <= depth:
                        throw fail("Unbalanced section indentation action")
                    default: break
                    }
                    try execute(token)
                    guard pending.isEmpty, events.count >= first, saved.count >= depth, conditions.count >= branches else {
                        throw fail("Unbalanced section indentation action")
                    }
                }
            }
            guard case .skipRegister(index)? = getMeaning(controlToken("@tempskipa")) else {
                throw fail("Redefined section spacing register")
            }
        }
        try run([controlToken("relax"), enable], assigning: before)
        let tested = glue(skip)
        if tested.widthSP < 0 { try run([disable], assigning: tested.negated) }
        guard events.count >= first, saved.count == depth, conditions.count == branches,
              assignmentPrefixes.isEmpty else {
            throw fail("Incomplete section indentation action")
        }
        for event in events[first...] {
            switch event {
            case .changeFollowingIndent, .textBoundary: break
            default: throw fail("Material in a section indentation action is unsupported")
            }
        }
        // These assignments prepare the new heading. Do not forward them
        // to a preceding heading that is still waiting for its paragraph.
        events.removeSubrange(first...)
        let flag = controlToken("if@afterindent")
        let indent = sameMeaning(flag, controlToken("iftrue"))
        guard indent || sameMeaning(flag, controlToken("iffalse")) else {
            throw fail("Unsupported section indentation conditional")
        }
        state.indentAfterHeading = indent
        return (glue(skip), indent)
    }

    func startSection(at source: SourcePoint, finishPending: Bool = true) throws {
        guard document else { throw fail("Section before document body") }
        // A second heading starts a paragraph to typeset the pending run-in
        // heading before it assigns a new counter, mark, or everypar hook.
        if finishPending && hasPendingRunIn {
            try push([controlToken("leavevmode"), controlToken("par"),
                      TeXToken(symbol: .control("baren@startsection"), point: source)])
            return
        }
        // The kernel discards the preceding heading’s everypar before another
        // heading starts. Likewise, installing the new hook must follow the
        // class-provided mark and contents writes, so they see the old state.
        if sameMeaning(controlToken("if@nobreak"), controlToken("iftrue")) {
            state.tokenLists[12] = []
        }
        let nameTokens = try argument()
        let levelTokens = try argument()
        let indentTokens = try argument()
        let beforeTokens = try argument()
        let before = try scanArgument(beforeTokens) { try readGlue() }
        let afterTokens = try argument()
        let after = try scanArgument(afterTokens) { try readGlue() }
        let style = try argument()
        let (spacing, followingIndent) = try sectionSpacing(before)
        let starred = try takeStar()
        let short = starred ? nil : try option()
        let title = try argument()
        let penalty = try scanArgument([controlToken("@secpenalty")]) { Int64(try integer()) }
        let open = TeXToken(symbol: .character("{",1), point: source)
        let close = TeXToken(symbol: .character("}",2), point: source)
        if after.widthSP > 0 {
            let indent = try plainDimension(indentTokens)
            emit(.beginSection(SectionLayout(indent: indent, before: spacing, after: after,
                 penalty: penalty, indentNext: followingIndent, point: source)))
        } else {
            emit(.paragraph)
            if !sameMeaning(controlToken("if@nobreak"), controlToken("iftrue")) {
                emit(.addParagraphPenalty(penalty))
                emit(.coalescingVerticalGlue(spacing))
            }
        }
        // A class may replace the stock section compositor, including its
        // punctuation, mark and contents writes. Preserve its original arguments.
        let compositorName = starred ? "@ssect" : "@sect"
        let compositor = controlToken(compositorName)
        if try !hasKernelMeaning(compositor, named: compositorName) {
            let args = (starred ? [] : [nameTokens, levelTokens]) + [indentTokens, beforeTokens, afterTokens, style]
            var call = [compositor] + args.flatMap { [open] + $0 + [close] }
            if !starred {
                call += symbolList("[", source) + (short ?? ([open] + title + [close])) + symbolList("]", source)
            }
            call += [open] + title + [close]
            if after.widthSP > 0 { call.append(controlToken("baren@endsection")) }
            try push(call)
            return
        }
        let name = try textValue(nameTokens)
        let level = try scanArgument(levelTokens) { try integer() }
        let depth = try scanArgument([try counterToken("secnumdepth")]) { try integer() }
        let numbered = !starred && level <= depth
        // As in \@sect, forward #1 unchanged. Only control-sequence
        // lookup needs the expanded spelling. A package may use \ifx to
        // compare the argument with an entry in a counter's reset list.
        let counter = [open] + nameTokens + [close]
        var actions = numbered ? [controlToken("refstepcounter")] + counter : []
        if numbered {
            // Freeze the displayed counter before the title, mark or contents
            // command has a chance to change it. Its font is selected at use.
            actions += [controlToken("protected@edef"), controlToken("@svsec"), open,
                        controlToken("@seccntformat")] + counter + [controlToken("relax"), close]
        }
        var heading: [TeXToken] = []
        if after.widthSP > 0 {
            heading = [controlToken("begingroup")] + style
                + [open, controlToken("@hangfrom"), open, controlToken("hskip")]
                + indentTokens + [controlToken("relax")]
            if numbered { heading.append(controlToken("@svsec")) }
            heading += [close, controlToken("interlinepenalty"), controlToken("@M")]
            // The stock compositor closes the paragraph inside the style
            // group. Packages can wrap @@par to inspect or mark its last line.
            heading += title + [controlToken("@@par"), controlToken("baren@endsection"), close, controlToken("endgroup")]
        } else {
            // Capture the section number at the declaration. The title, mark
            // and contents write execute when the next outer paragraph starts.
            heading = style
                + [open, controlToken("hskip")] + indentTokens + [controlToken("relax")]
            if numbered { heading.append(controlToken("@svsec")) }
            heading += title + [close]
        }
        if !starred {
            let entry = short ?? title
            let mark = controlToken(name + "mark")
            if isDefined(mark.symbol) { heading += [mark, open] + entry + [close] }
            heading += [controlToken("addcontentsline")] + counterArgument("toc") + counter + [open]
            let numberLine = [controlToken("protect"), controlToken("numberline"), open, controlToken("the" + name), close]
            if after.widthSP <= 0 {
                // The kernel tests secnumdepth again when writing a run-in
                // entry. It may have changed since the title was declared.
                heading += [controlToken("ifnum")] + symbolList(String(level) + ">", source)
                heading += [try counterToken("secnumdepth"), controlToken("else")] + numberLine + [controlToken("fi")]
            } else if numbered {
                heading += numberLine
            }
            heading += entry + [close]
        }
        if after.widthSP > 0 {
            // The class writes its heading mark and contents entry before @xsect
            // adds the no-break penalty and the glue above the following body.
            actions += heading + [controlToken("@xsect"), open] + afterTokens + [close]
        } else {
            setTokenMacro("@svsechd", heading)
            actions += [controlToken("@xsect"), open] + afterTokens + [close]
        }
        try push(actions)
    }
}
