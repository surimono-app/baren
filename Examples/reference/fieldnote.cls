\NeedsTeXFormat{LaTeX2e}
\ProvidesClass{fieldnote}[2026/12/02 Baren reference layout]
\LoadClass[10pt,oneside]{article}
\RequirePackage{fieldhead}
\setlength{\paperwidth}{360pt}
\setlength{\paperheight}{180pt}
\setlength{\textwidth}{300pt}
\setlength{\textheight}{112pt}
\setlength{\oddsidemargin}{\dimexpr26pt-1in\relax}
\setlength{\evensidemargin}{\oddsidemargin}
\setlength{\topmargin}{\dimexpr14pt-1in\relax}
\setlength{\headheight}{12pt}
\setlength{\headsep}{12pt}
\setlength{\parindent}{0pt}
\setlength{\baselineskip}{12pt}
\pagestyle{field}
\font\fieldbody=barenroman at 10pt
\AtBeginDocument{\fieldbody\hyphenpenalty=10000\exhyphenpenalty=10000}
\endinput
