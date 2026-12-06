\ProvidesClass{sample}\LoadClass{article}
\ExplSyntaxOn
\DeclareKeys[m]{sub/k.code={\typeout{CHECK:[\l_keys_key_str]/[\l_keys_path_str]=#1}}}
\DeclareUnknownKeyHandler[m/sub]{\typeout{CHECK:UNKNOWN=[#1]/[#2]}}
\SetKeys[m/sub]{k=A,missing=B}
\SetKeys[m]{sub/k=C,sub/other=D}
\ExplSyntaxOff
