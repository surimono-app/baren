// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
struct FloatQueueOccupancy: Equatable {
    var top = false
    var bottom = false
    var spanningTop = false
}

// The e-TeX branch of LaTeX's register allocation macros (ltalloc.dtx),
// adapted for Baren. See Notices/LaTeX-command-format.md and Notices/LPPL-1.3c.tex.
extension EngineJob {
    func unexposedFloatList(_ name: String) -> [TeXToken] {
        [controlToken("baren@unexposedfloatlist")] + braceKeyArgument(symbolList(name, point))
    }

    // The stock placer owns the material directly. An empty list has its exact
    // LaTeX meaning. Expanding a nonempty one requires box-register identities.
    func updateFloatQueueMacros(_ current: FloatQueueOccupancy) {
        guard current != lastFloatQueues else { return }
        func changed(_ name: String, _ old: Bool, _ new: Bool) {
            guard old != new else { return }
            setTokenMacro(name, new ? unexposedFloatList(name) : [], global: true)
        }
        changed("@toplist", lastFloatQueues.top, current.top)
        changed("@botlist", lastFloatQueues.bottom, current.bottom)
        changed("@dbltoplist", lastFloatQueues.spanningTop, current.spanningTop)
        lastFloatQueues = current
    }

    // fancyhdr saves the kernel builder and prepends three local observations.
    // Match the complete program and its live dependencies, independent of
    // package name. A different branch or extra tokens require a real box.
    private static let pairedColumnObserver = [
        "ifvoid", "footins", "f@nch@footnotefalse", "else", "f@nch@footnotetrue", "fi",
        "let", "f@nch@topfloat", "@toplist", "let", "f@nch@botfloat", "@botlist", "latex@makecol"
    ].map(TeXSymbol.control)

    private func hasColumnObserver() throws -> Bool {
        guard case .macro(let program)? = getMeaning(controlToken("@makecol")),
              program.body.count == Self.pairedColumnObserver.count,
              standardOutputMacroSymbols(.macro(program)) == Self.pairedColumnObserver,
              ["ifvoid", "iffalse", "iftrue", "else", "fi", "let"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
              try hasKernelMeaning(controlToken("footins"), named: "footins") else { return false }
        for value in ["false", "true"] {
            let setter = controlToken("f@nch@footnote" + value)
            guard standardOutputMacroSymbols(getMeaning(setter)) ==
                [.control("let"), .control("iff@nch@footnote"), .control("if" + value)] else { return false }
        }
        return true
    }

    struct WrappedColumnBuilder {
        let observes: Bool
        let series: PlainFootnoteSeries?
    }

    /// Peel the outer observer first. Its void test sees only the primary
    /// insertion, before any additional series are joined. Each saved
    /// delegate must lead to the original kernel builder.
    func pairedColumnBuilder() throws -> WrappedColumnBuilder? {
        guard inTwoColumns else { return nil }
        return try wrappedColumnBuilder()
    }

    func isLiveSingleColumnSeries(_ register: Int) throws -> Bool {
        guard !inTwoColumns, let series = try wrappedColumnBuilder()?.series else { return false }
        return series.entries.contains { $0.register == register }
    }

    func wrappedColumnBuilder() throws -> WrappedColumnBuilder? {
        guard !usesBuiltinDocumentClass, !engineProfile.isJapanese,
              state.customOutputAt == nil else { return nil }
        let observes = try hasColumnObserver()
        let delegate = observes ? "latex@makecol" : "@makecol"
        if observes, try hasKernelMeaning(controlToken(delegate), named: "@makecol") {
            return WrappedColumnBuilder(observes: true, series: nil)
        }
        guard try delegatesFootnoteSeries(delegate, to: "@makecol"),
              let series = try plainFootnoteSeries() else { return nil }
        return WrappedColumnBuilder(observes: observes, series: series)
    }

    // The first column closes its own output group. Only the second one's
    // assignments survive until the running fields of the physical page.
    func observePairedColumn(_ queues: FloatQueueOccupancy, hasFootnotes: Bool) throws {
        guard groups.last?.kind == .output, state.globalDefinitions == 0, afterAssignmentToken == nil,
              case .characterConstant(let insertion)? = getMeaning(controlToken("footins")),
              state.boxes[insertion] == nil,
              primitiveName(controlToken("baren@unexposedfloatlist")) == "baren@unexposedfloatlist" else {
            throw fail("Unsupported footnote register or scope for paired column observations")
        }
        assign(.control("iff@nch@footnote"), .alias(.control(hasFootnotes ? "iftrue" : "iffalse")), global: false)
        for (name, target, published, selected) in [
            ("@toplist", "f@nch@topfloat", lastFloatQueues.top, queues.top),
            ("@botlist", "f@nch@botfloat", lastFloatQueues.bottom, queues.bottom)
        ] {
            // One layout event can admit a float and close the column. Check
            // the last published list, then capture the actual selection.
            let expected = published ? unexposedFloatList(name) : []
            let token = controlToken(name)
            let definition = TeXMacro(prefix: [], delimiters: [], body: expected, optionalFirst: nil)
            guard sameMeaning(getMeaning(token), .macro(definition), leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                throw fail("A changed " + name + " cannot be observed in a paired column")
            }
            setTokenMacro(target, selected ? unexposedFloatList(name) : [])
        }
    }

    static let floatAllocationDefinitions = #"""
    \def\@toplist{}
    \def\@botlist{}
    \def\@dbltoplist{}
    \let\@elt\relax
    \def\@cons#1#2{\begingroup\let\@elt\relax\xdef#1{#1\@elt #2}\endgroup}
    \def\ch@ck#1#2#3{\ifnum\count1#1<#2\else\errmessage{No room for a new #3}\fi}
    \def\extrafloats#1{%
      \ifnum#1>\z@
        \count@\numexpr\float@count-1\relax
        \ifnum\count@<266 \ch@ck0\m@ne\insert\fi
        \ch@ck0\count@\count \ch@ck1\count@\dimen
        \ch@ck2\count@\skip  \ch@ck4\count@\box
        \global\mathchardef\float@count\count@
        \global\expandafter\mathchardef\csname bx@\the\float@count\endcsname\float@count
        \@cons\@freelist{\csname bx@\the\float@count\endcsname}%
        \expandafter\extrafloats\expandafter{\the\numexpr#1-1\expandafter}%
      \fi}
    """#
}
