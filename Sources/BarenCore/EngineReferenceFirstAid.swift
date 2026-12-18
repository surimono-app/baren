// Adapted from the LaTeX Project's First Aid bundle v1.1j (2024-11-24).
// Copyright (C) 2020-2024 The LaTeX Project and individual authors.
// LPPL-1.3c-or-later. Original distribution and changes are documented in
// Notices/LaTeX-command-format.md and Notices/LaTeX-base/README.md.
extension EngineJob {
    // Install the contribution in the format, before user packages add
    // their own code. The label can still be removed or reordered. Testing
    // the full version string avoids patching a different cleveref release.
    static let referenceFirstAid = #"""
    \AddToHook{package/cleveref/after}[firstaid]{%
      \begingroup
        \expandafter\let\expandafter\@tempa\csname ver@cleveref.sty\endcsname
        \edef\@tempa{\expandafter\detokenize\expandafter{\@tempa}}%
        \edef\@tempb{\detokenize{2018/03/27 v0.21.4 Intelligent cross-referencing}}%
        \ifx\@tempa\@tempb
          \aftergroup\@firstofone
        \else
          \typeout{==> First Aid for cleveref.sty no longer applied!}%
          \aftergroup\@gobble
        \fi
      \endgroup
      {%
        \def\baren@cref@read#1#2#3{%
          \expandafter\let\expandafter#2\csname r@#1@cref\endcsname
          \expandafter\expandafter\expandafter\def\expandafter\expandafter\expandafter#2%
            \expandafter\expandafter\expandafter{%
              \expandafter#3#2}}%
        \def\cref@getref#1#2{\baren@cref@read{#1}#2\@firstoffive}%
        \def\cpageref@getref#1#2{\baren@cref@read{#1}#2\@secondoffive}%
        \AddToHook{begindocument}[cleveref]{%
          \def\label@noarg#1{\baren@cref@write{#1}{}}%
          \def\label@optarg[#1]#2{%
            \baren@cref@write{#2}{%
              \protected@edef\cref@currentlabel{%
                \expandafter\cref@override@label@type\cref@currentlabel\@nil{#1}}}}%
          \def\baren@cref@write#1#2{%
            \cref@old@label{#1}\@bsphack
            \edef\@tempa{{page}{\the\c@page}}%
            \setcounter{page}{1}\edef\@tempb{\thepage}%
            \expandafter\setcounter\@tempa
            \cref@constructprefix{page}{\cref@result}%
            #2%
            \protected@write\@auxout{}{%
              \string\newlabel{#1@cref}{{\cref@currentlabel}%
                {[\@tempb][\arabic{page}][\cref@result]\thepage}{}{}{}}}%
            \@esphack}}%
        \newcommand\firstaid@cref@smugglelabel{%
          \let\cref@currentlabel\cref@gcurrentlabel@temp}%
        \newcommand\firstaid@cref@updatelabeldata[1]{%
          \cref@constructprefix{#1}{\cref@result}%
          \@ifundefined{cref@#1@alias}%
            {\def\@tempa{#1}}%
            {\def\@tempa{\csname cref@#1@alias\endcsname}}%
          \protected@xdef\cref@gcurrentlabel@temp{%
            [\@tempa][\arabic{#1}][\cref@result]%
            \csname p@#1\endcsname\csname the#1\endcsname}%
          \aftergroup\firstaid@cref@smugglelabel}%
        \newif\iftag@
        \AddToHook{label}[firstaid/cleveref]{%
          \ifx\@currentcounter\@empty\else
            \iftag@\else
              \firstaid@cref@updatelabeldata{\@currentcounter}%
            \fi
          \fi}%
      }}
    """#
}
