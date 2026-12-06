\ProvidesClass{sample}\LoadClass{article}
\DeclareKeys[m]{first.code={\def\mykey{new}},new.code={\typeout{CHECK:NEW=#1}},old.code={\typeout{CHECK:OLD=#1}}}
\DeclareUnknownKeyHandler[m]{\typeout{CHECK:UNKNOWN=[#1]/[#2]}}
\def\mykey{old}\SetKeys[m]{first,\mykey=X}
