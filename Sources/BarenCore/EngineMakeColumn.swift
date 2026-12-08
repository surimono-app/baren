// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    // Keep a real, saveable meaning for the kernel column builder. A caller
    // supplies actual box registers; the ordinary box primitives preserve
    // child lists, delayed writes, callbacks and local/global assignments.
    // The native page builder still needs a separate material handoff before
    // it can invoke a changed @makecol on an automatically selected column.
    static let makeColumnDefinitions = #"""
    \def\@midlist{}
    \def\@combinefloats{%
      \ifx\@toplist\@empty\else
        \errmessage{Nonempty top floats in an explicit make-column call are unsupported}%
      \fi
      \ifx\@botlist\@empty\else
        \errmessage{Nonempty bottom floats in an explicit make-column call are unsupported}%
      \fi}
    \gdef\@makecol{%
      \ifvoid\footins\else
        \errmessage{Footnotes in an explicit make-column call are unsupported}%
      \fi
      \setbox\@outputbox\box\@cclv
      \let\@elt\relax
      \xdef\@freelist{\@freelist\@midlist}%
      \global\let\@midlist\@empty
      \@combinefloats
      \ifvbox\@kludgeins
        \errmessage{An enlarged-page insertion in an explicit make-column call is unsupported}%
      \fi
      \setbox\@outputbox\vbox to\@colht{%
        \@texttop
        \dimen@\dp\@outputbox
        \unvbox\@outputbox
        \vskip-\dimen@
        \@textbottom}%
      \global\maxdepth\@maxdepth}
    """#
}
