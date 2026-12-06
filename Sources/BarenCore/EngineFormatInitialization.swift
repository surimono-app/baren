// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-format-initialization.md for original sources, changes, and maintenance.
// Ordinary kernel definitions copied from the pinned LaTeX format. Keeping
// these as macros lets packages save, replace, and restore their error path.
// See Notices/LaTeX-format-initialization.md for provenance and LPPL terms.
extension EngineJob {
    static let formatInitializationDefinitions = #"""
    \edef\@qend{\expandafter\@cdr\string\end\@nil}
    \edef\@qrelax{\expandafter\@cdr\string\relax\@nil}
    \long\def\@ifdefinable #1#2{%
          \edef\reserved@a{\expandafter\@gobble\string #1}%
         \@ifundefined\reserved@a
             {\edef\reserved@b{\expandafter\@carcube \reserved@a xxx\@nil}%
              \ifx \reserved@b\@qend \@notdefinable\else
                \ifx \reserved@a\@qrelax \@notdefinable\else
                  #2%
                \fi
              \fi}%
             \@notdefinable}
    \let\@@ifdefinable\@ifdefinable
    \long\def\@rc@ifdefinable#1#2{%
      \let\@ifdefinable\@@ifdefinable
      #2}
    \gdef\@eha{%
      Your command was ignored.\MessageBreak
      Type \space I <command> <return> \space to replace it %
      with another command,\MessageBreak
      or \space <return> \space to continue without it.}
    \gdef\@notdefinable{%
     \@latex@error{%
       Command \@backslashchar\reserved@a\space
       already defined.\MessageBreak
       Or name \@backslashchar\@qend... illegal,
       see p.192 of the manual}\@eha}
    \gdef\restorecr{\catcode`\^^M5 }
    \let\normalsfcodes\@empty
    % Baren lifecycle adapters expose ordinary, replaceable public macros.
    % Their bodies are not the upstream kernel's internal implementation.
    \def\document{\baren@documententry\ignorespaces}
    \@onlypreamble\document
    \def\enddocument{\baren@enddocument}
    """#
}
