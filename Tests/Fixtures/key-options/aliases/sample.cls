\ProvidesClass{sample}
\DeclareKeys{flag.if=good,inverted.ifnot=bad,word.store=\word}
\ProcessKeyOptions
\ifgood\typeout{CHECK:TRUE}\fi\ifbad\else\typeout{CHECK:INVERT}\fi
{\SetKeys{flag=false,inverted=false}\ifgood\else\typeout{CHECK:FALSE}\fi\ifbad\typeout{CHECK:INVFALSE}\fi}
\ifgood\typeout{CHECK:RESTORED}\fi
\LoadClass{article}
