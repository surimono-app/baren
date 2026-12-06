\ProvidesClass{sample}\LoadClass{article}\ExplSyntaxOn
\DeclareKeys[m]{a.choices:nn={red,blue}{
 \typeout{CHECK:IN=[\l_keys_key_str]/[\l_keys_path_str]/[\l_keys_choice_tl]/[\int_use:N\l_keys_choice_int]}
}}
\SetKeys[m]{a=blue}
\typeout{CHECK:OUT=[\l_keys_choice_tl]/[\int_use:N\l_keys_choice_int]}
\ExplSyntaxOff
