\ProvidesClass{sample}
\DeclareKeys[m]{word.store=\word,step.code={\edef\track{\track/#1}\typeout{CHECK:S=#1:[\CurrentOption]}},flag.code={\typeout{CHECK:F}}}
\def\track{}\ProcessKeyOptions[m]\typeout{CHECK:END=[\CurrentOption];[\track];[\word]}
\LoadClass{article}
