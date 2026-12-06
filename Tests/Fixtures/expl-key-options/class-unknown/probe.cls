\RequirePackage{l3keys2e}
\ProvidesExplClass{probe}{2026-12-06}{1}{Option order probe}
\keys_define:nn { probe }
  {
    scale.code:n = { \typeout{NEXT-OPTIONS:scale=#1} },
    flag.code:n = { \typeout{NEXT-OPTIONS:flag=#1} },
    flag.default:n = enabled,
  }
\keys_define:nn{probe}{unknown.code:n={\typeout{NEXT-OPTIONS:unknown=\l_keys_key_str/#1}}}
\ProcessKeysOptions{probe}
\typeout{NEXT-OPTIONS:processed}
\LoadClass{article}
