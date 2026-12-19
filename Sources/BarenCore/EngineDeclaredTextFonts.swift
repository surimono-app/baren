// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    // LaTeX's public declaration and argument checks remain TeX macros so
    // declarations, protected writes and helper redefinitions keep their meaning.
    // Keep the kernel's helper chain as macros as well: character aliases,
    // helper redefinitions and the order of tail-node removal remain visible.
    static let declaredTextFontDefinitions = #"""
    \def\hmode@bgroup{\leavevmode\bgroup}
    \def \DeclareTextFontCommand #1#2{%
      \DeclareRobustCommand#1[1]{%
        \ifmmode
          \nfss@text{#2##1}%
        \else
          \hmode@bgroup
           \text@command{##1}%
           #2\check@icl ##1\check@icr
           \expandafter
          \egroup
        \fi
                           }%
    }
    \let \check@icl \@empty
    \let \check@icr \@empty
    \def \text@command #1{%
      \edef \reserved@a {\unexpanded{#1}}%
      \ifx \reserved@a \@empty
        \let \check@icl \@empty
        \let \check@icr \@empty
      \else
        \ifx \reserved@a \space
          \let \check@icl \@empty
          \let \check@icr \@empty
        \else
          \check@nocorr@ #1\nocorr\@nil
        \fi
      \fi
    }
    \def \check@nocorr@ #1#2\nocorr#3\@nil {%
      \let \check@icl \maybe@ic
      \def \check@icr {\ifvmode \else \aftergroup \maybe@ic \fi}%
      \def \reserved@a {\nocorr}%
      \def \reserved@b {#1}%
      \def \reserved@c {#3}%
      \ifx \reserved@a \reserved@b
        \ifx \reserved@c \@empty
          \let \check@icl \@empty
        \else
          \let \check@icl \@empty
          \let \check@icr \@empty
        \fi
      \else
        \ifx \reserved@c \@empty
        \else
          \let \check@icr \@empty
        \fi
      \fi
    }
    \newif\ifmaybe@ic
    \def \maybe@ic {\futurelet\@let@token\maybe@ic@}
    \def \maybe@ic@ {%
      \ifdim \fontdimen\@ne\font>\z@
      \else
        \maybe@ictrue
        \expandafter\@tfor\expandafter\reserved@a\expandafter:\expandafter=%
            \nocorrlist
        \do \t@st@ic
        \ifmaybe@ic \sw@slant \fi
      \fi
    }
    \def \t@st@ic {%
      \expandafter\let\expandafter\reserved@b\expandafter=\reserved@a\relax
      \ifx\reserved@b\@let@token
        \maybe@icfalse
        \@break@tfor
      \fi
    }
    \def \sw@slant {%
      \ifdim \lastskip=\z@
        \fix@penalty
      \else
        \skip@ \lastskip
        \unskip
        \fix@penalty
        \hskip \skip@
      \fi
    }
    \def \fix@penalty {%
      \ifnum \lastpenalty=\z@
        \@@italiccorr
      \else
        \count@ \lastpenalty
        \unpenalty
        \@@italiccorr
        \penalty \count@
      \fi
    }
    \DeclareTextFontCommand{\textsc}{\scshape}\@onlypreamble\DeclareTextFontCommand
    """#
}
