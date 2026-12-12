% Test counterpart for indexed output sizes in amsclass.dtx. Modified for
% Baren. LPPL-1.3c-or-later. See Notices/LaTeX-command-format.md.
\NeedsTeXFormat{LaTeX2e}
\ProvidesClass{indexed}
\let\@nx\noexpand \let\@xp\expandafter
\def\@typesizes{%
  \or{5}{6}\or{6}{7}\or{7}{8}\or{8}{10}\or{9}{11}%
  \or{10}{12}\or{\@xipt}{13}\or{\@xiipt}{14}%
  \or{\@xivpt}{17}\or{\@xviipt}{20}\or{\@xxpt}{24}}
\renewcommand\normalsize{\@xsetfontsize\normalsize 6\@adjustvertspacing\let\@listi\@listI}
\def\@xsetfontsize#1#2{%
  \chardef\@currsizeindex#2\relax
  \edef\@tempa{\@nx\@setfontsize\@nx#1%
    \@xp\ifcase\@xp\@currsizeindex\@typesizes\else{99}{99}\fi}%
  \@tempa}
\def\@adjustvertspacing{%
  \bigskipamount.7\baselineskip plus.7\baselineskip
  \medskipamount\bigskipamount\divide\medskipamount\tw@
  \smallskipamount\medskipamount\divide\smallskipamount\tw@
  \abovedisplayskip\medskipamount
  \belowdisplayskip\abovedisplayskip
  \abovedisplayshortskip\abovedisplayskip
  \advance\abovedisplayshortskip-1\abovedisplayskip
  \belowdisplayshortskip\abovedisplayshortskip
  \advance\belowdisplayshortskip 1\smallskipamount
  \jot\baselineskip\divide\jot 4 \relax}
\normalsize
\paperwidth=8.5in \paperheight=11in
\textwidth=345pt \textheight=550pt
\oddsidemargin=62pt \evensidemargin=62pt
\topmargin=16pt \headheight=12pt \headsep=25pt \footskip=30pt
\parskip=0pt plus1pt \parindent=15pt \maxdepth=5pt
\pagenumbering{arabic}
\onecolumn\pagestyle{plain}
\endinput
