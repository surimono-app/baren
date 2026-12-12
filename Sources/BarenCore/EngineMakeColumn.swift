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
        \@cflt
      \fi
      \ifx\@botlist\@empty\else
        \@cflb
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

    // ltoutput.dtx. Accumulate the float list in its own vbox before
    // unboxing either side of the page. The final floatsep is cancelled,
    // not removed: an output wrapper can inspect the original glue nodes.
    static let marginFloatDefinitions = #"""
    \let\topfigrule\relax
    \let\botfigrule\relax
    \def\@comflelt#1{%
      \setbox\@tempboxa\vbox{\unvbox\@tempboxa\box#1\vskip\floatsep}}
    \def\@cflt{%
      \let\@elt\@comflelt
      \setbox\@tempboxa\vbox{}%
      \@toplist
      \setbox\@outputbox\vbox{%
        \boxmaxdepth\maxdepth
        \unvbox\@tempboxa\vskip-\floatsep
        \topfigrule\vskip\textfloatsep\unvbox\@outputbox}%
      \let\@elt\relax
      \xdef\@freelist{\@freelist\@toplist}%
      \global\let\@toplist\@empty}
    \def\@cflb{%
      \let\@elt\@comflelt
      \setbox\@tempboxa\vbox{}%
      \@botlist
      \setbox\@outputbox\vbox{%
        \unvbox\@outputbox\vskip\textfloatsep\botfigrule
        \unvbox\@tempboxa\vskip-\floatsep}%
      \let\@elt\relax
      \xdef\@freelist{\@freelist\@botlist}%
      \global\let\@botlist\@empty}
    """#
}
