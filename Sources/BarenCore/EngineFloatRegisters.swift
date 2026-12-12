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
