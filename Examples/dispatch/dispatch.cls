\NeedsTeXFormat{LaTeX2e}[2020/10/01]
\ProvidesClass{dispatch}[2024/01/01 Dispatch option specimen]
\DeclareOption{wide}{\def\editionname{WIDE}\def\editionmeasure{300pt}}
\DeclareOption{compact}{\def\editionname{COMPACT}\def\editionmeasure{180pt}}
\ExecuteOptions{wide}
\ProcessOptions\relax
\LoadClass{dispatchbase}
\setlength{\textwidth}{\editionmeasure}
