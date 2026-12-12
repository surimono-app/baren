// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    // Keep a real, saveable meaning for the kernel column builder. A caller
    // supplies actual box registers; the ordinary box primitives preserve
    // child lists, delayed writes, callbacks and local/global assignments.
    // A nonvoid footins is an actual vertical register. Run the current
    // separator under the color group when unboxing it, after box 255.
    // Keep the line count stable for later sources in the composite kernel.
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
      \ifvoid\footins \setbox\@outputbox\box\@cclv
      \else \setbox\@outputbox\vbox{\boxmaxdepth\@maxdepth
        \unvbox\@cclv\vskip\skip\footins
        \color@begingroup\normalcolor\footnoterule\unvbox\footins\color@endgroup}\fi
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
