\ProvidesClass{specimen}
\LoadClass{baren}
\setlength{\paperwidth}{350pt}
\setlength{\paperheight}{320pt}
\setlength{\textwidth}{260pt}
\setlength{\textheight}{215pt}
\setlength{\parindent}{0pt}
\setlength{\parskip}{4pt}
\newcounter{specimen}
\newcommand\contentspage{\@starttoc{toc}}
\def\l@specimen#1#2{\noindent\hbox to \textwidth{#1\kern 6pt\leaders\hbox to 5pt{\hfil.\hfil}\hfill\kern 5pt#2}\par}
\newcommand\entry[1]{\refstepcounter{specimen}\addcontentsline{toc}{specimen}{#1}\noindent{\fontsize{15}{19}\selectfont #1}\par}
