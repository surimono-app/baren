// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    // The format enumerates encoding defaults in declaration order. Packages
    // can inspect or replace these macros before any physical font is loaded.
    static let fontSubstitutionDefinitions = #"""
    \def\@fontenc@load@list{\@elt{T1,OT1}}
    \def\default@family{cmr}\def\default@series{m}\def\default@shape{n}
    \let\cdp@elt\relax
    \def\cdp@list{\cdp@elt{OML}{cmm}{m}{it}\cdp@elt{OMS}{cmsy}{m}{n}%
      \cdp@elt{OT1}{cmr}{m}{n}\cdp@elt{T1}{cmr}{m}{n}\cdp@elt{TS1}{cmr}{m}{n}%
      \cdp@elt{OMX}{cmex}{m}{n}\cdp@elt{U}{cmr}{m}{n}}
    \def\baren@addencoding#1{\def\cdp@elt{\noexpand\cdp@elt}%
      \xdef\cdp@list{\cdp@list\cdp@elt{#1}{\default@family}{\default@series}{\default@shape}}}
    \def\baren@substitution#1#2#3#4{\global\@namedef{D@#1}{%
      \def\default@family{#2}\def\default@series{#3}\def\default@shape{#4}}}
    \baren@substitution{OML}{cmm}{m}{it}\baren@substitution{OMS}{cmsy}{m}{n}
    \baren@substitution{TS1}{cmr}{m}{n}\baren@substitution{OMX}{cmex}{m}{n}\baren@substitution{U}{cmr}{m}{n}
    \def\DeclareFontSubstitution#1#2#3#4{\baren@checkpreamble
      \expandafter\ifx\csname T@#1\endcsname\relax
        \errmessage{Unknown font encoding: #1}%
      \else
        \begingroup
          \edef\reserved@a{#1}\toks@{}%
          \def\cdp@elt##1##2##3##4{\def\reserved@b{##1}%
            \ifx\reserved@a\reserved@b\addto@hook\toks@{\cdp@elt{##1}{#2}{#3}{#4}}%
            \else\addto@hook\toks@{\cdp@elt{##1}{##2}{##3}{##4}}\fi}%
          \cdp@list\xdef\cdp@list{\the\toks@}%
        \endgroup
        \baren@substitution{#1}{#2}{#3}{#4}%
      \fi}
    """#

    // Keep the original OT1 accent as the non-composite fallback. Install
    // its encoding dispatcher when a class actually declares a composite.
    static let textCompositeDefinitions = #"""
        \def\DeclareTextAccent#1#2#3{\DeclareTextCommand#1{#2}{\add@accent{#3}}}
        \def\add@accent#1{\baren@declaredaccent{#1}}
        \def\@tabacckludge#1{%
          \@ifundefined{\f@encoding\@backslashchar#1}{%
            \@ifundefined{baren@stock@\f@encoding\@backslashchar#1}{%
              \@ifundefined{?\@backslashchar#1}{\errmessage{Text accent unavailable in the selected encoding}}%
                {\csname ?\@backslashchar#1\endcsname}}%
              {\csname baren@stock@\f@encoding\@backslashchar#1\endcsname}}%
            {\csname\f@encoding\@backslashchar#1\endcsname}}
        \let\a\@tabacckludge
        \def\@latex@info#1{\GenericInfo{\@spaces\@spaces\@spaces}{LaTeX Info: #1}}
        \def\DeclareTextCompositeCommand#1#2#3#4{%
          \baren@checkpreamble
          \@ifundefined{#2\string#1}{%
            \@ifundefined{baren@stock@#2\string#1}{}{%
              \DeclareTextCommand#1{#2}[1]{\csname baren@stock@#2\string#1\endcsname{##1}}}}{}%
          \expandafter\let\expandafter\reserved@a\csname#2\string#1\endcsname
          \ifx\reserved@a\relax
           \DeclareTextCommand#1{#2}{%
             \@latex@error{\string#1 undeclared in encoding #2}\@eha}%
           \@latex@info{Composite with undeclared \string#1 in encoding #2}%
           \expandafter\let\expandafter\reserved@a\csname#2\string#1\endcsname
          \fi
          \expandafter\expandafter\expandafter\ifx
          \expandafter\@car\reserved@a\relax\relax\@nil \@text@composite \else
              \edef\reserved@b##1{%
                 \def\expandafter\noexpand
                    \csname#2\string#1\endcsname####1{%
                    \noexpand\@text@composite
                       \expandafter\noexpand\csname#2\string#1\endcsname
                       ####1\noexpand\@empty\noexpand\@text@composite
                       {##1}}}%
              \expandafter\reserved@b\expandafter{\reserved@a{##1}}%
           \fi
           \expandafter\def\csname\expandafter\string\csname
              #2\endcsname\string#1-\string#3\@empty\endcsname{#4}%
          }
        \def\@text@composite#1#2#3\@text@composite{%
           \expandafter\@text@composite@x
              \csname\string#1-\string#2\endcsname}
        \def\@text@composite@x#1{%
           \ifx#1\relax
              \expandafter\@secondoftwo
           \else
              \expandafter\@firstoftwo
           \fi
           #1}
        \catcode\z@=11\relax
        \def\DeclareTextComposite#1#2#3#4{%
           \def\reserved@a{\DeclareTextCompositeCommand#1{#2}{#3}}%
           \bgroup
              \lccode\z@#4%
              \lowercase{%
           \egroup
              \reserved@a ^^@}}
        \catcode\z@=15\relax
        """#
}
