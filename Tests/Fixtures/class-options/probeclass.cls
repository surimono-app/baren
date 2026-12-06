\NeedsTeXFormat{LaTeX2e}[1995/12/01]
\ProvidesClass{probeclass}[2024/01/01 Option-order probe]
\DeclareOption{first}{\typeout{BAREN:CLASS-\CurrentOption}}
\DeclareOption{second}{\typeout{BAREN:CLASS-\CurrentOption}}
\DeclareOption*{\typeout{BAREN:CLASS-OTHER-\CurrentOption}}
\ExecuteOptions{second,absent}
\ProcessOptions\relax
\typeout{BAREN:CLASS-END[\CurrentOption]}
\def\normalsize{}
