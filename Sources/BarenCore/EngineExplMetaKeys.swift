// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3keys, l3basics, l3str, l3clist, l3int, and l3token in l3kernel 2025-01-18, expl3-code.tex SHA-256
// 7e765c50730451ddf9f1d4dec8a167ba6a3af567325caacb6a74cde3e1e1cab7.
// See Notices/LaTeX-command-format.md. The __baren bridges connect this original
// token execution to Baren's independently implemented typed-key registry.
extension EngineJob {
    static let explMetaKeyDefinitions = #"""
    \ExplSyntaxOn
    \protected\def\cs_set_protected:cpn{\exp_args:Nc\cs_set_protected:Npn}
    \let\str_if_empty:NTF\tl_if_empty:NTF
    \clist_new:N\l_tmpa_clist
    \cs_new_protected:Npn \int_zero:N #1 { #1 = \c_zero_int }
    \cs_new_protected:Npn \int_incr:N #1 { \tex_advance:D #1 \c_one_int }
    \cs_new_protected:Npn\char_set_catcode_active:N#1{\char_set_catcode:nn{`#1}{13}}
    \cs_gset_nopar:Npe\c__keys_code_root_str{\tl_to_str:n{key~code~>~}}
    \let\l__keys_precompile_bool\c_false_bool
    \let\l__keys_precompile_tl\c_empty_tl
    \let\l__keys_tmp_clist\c_empty_clist
    \cs_new_protected:Npn \__keys_precompile:n #1
      {
        \bool_if:NTF \l__keys_precompile_bool
          { \tl_put_right:Nn \l__keys_precompile_tl }
          { \use:n }
            {#1}
      }
    \cs_new_protected:Npn \__keys_cmd_set:nn #1#2
      { \__keys_cmd_set_direct:nn {#1} { \__keys_precompile:n {#2} } }
    \cs_generate_variant:Nn \__keys_cmd_set:nn { ne }
    \cs_new_protected:Npn \__keys_cmd_set_direct:nn #1#2
      { \cs_set_protected:cpn { \c__keys_code_root_str #1 } ##1 {#2} }
    \cs_new_protected:Npn \__baren_keys_choices_make:nn #1#2
      {
        \int_zero:N \l_keys_choice_int
        \clist_map_inline:nn {#1}
          {
            \int_incr:N \l_keys_choice_int
            \__keys_cmd_set:ne
              { \l_keys_path_str / \__keys_trim_spaces:n {##1} }
              {
                \tl_set:Nn \exp_not:N \l_keys_choice_tl {##1}
                \int_set:Nn \exp_not:N \l_keys_choice_int
                  { \int_use:N \l_keys_choice_int }
                \exp_not:n {#2}
              }
          }
      }
    \cs_new_protected:Npn \__keys_initialise:n #1
      {
        \cs_if_exist:cTF
          { \c__keys_inherit_root_str \__keys_parent:o \l_keys_path_str }
          { \errmessage{Inherited~key~initialization~is~unsupported} }
          {
            \str_clear:N \l__keys_inherit_str
            \cs_if_exist:cT { \c__keys_code_root_str \l_keys_path_str }
              {
                \exp_after:wN \__keys_find_key_module:wNN
                  \l_keys_path_str \s__keys_stop \l_keys_key_tl \l_keys_key_str
                \tl_set_eq:NN \l_keys_key_tl \l_keys_key_str
                \tl_set:Nn \l_keys_value_tl {#1}
                \__keys_execute:no \l_keys_path_str \l_keys_value_tl
              }
          }
      }
    \cs_new_protected:Npn \__keys_meta_make:n
      { \exp_args:NV \__keys_meta_make:nn \l__keys_module_str }
    \cs_new_protected:Npn \__keys_meta_make:nn #1#2
      {
        \exp_args:NV \__keys_cmd_set_direct:nn
          \l_keys_path_str { \__keys_set:nn {#1} {#2} }
      }
    \cs_new:Npn \__keys_choice_find:n #1
      {
        \str_if_empty:NTF \l__keys_inherit_str
          { \__keys_choice_find:nn \l_keys_path_str {#1} }
          { \__keys_choice_find:nn { \l__keys_inherit_str / \l_keys_key_str } {#1} }
      }
    \cs_new:Npn \__keys_choice_find:nn #1#2
      {
        \cs_if_exist:cTF { \c__keys_code_root_str #1 / \__keys_trim_spaces:n {#2} }
          { \__keys_execute:nn { #1 / \__keys_trim_spaces:n {#2} } {#2} }
          { \__keys_execute:nn { #1 / unknown } {#2} }
      }
    \cs_new:Npn \__keys_execute:nn #1#2
      { \__keys_execute:no {#1} { \prg_do_nothing: #2 } }
    \cs_new:Npn \__keys_execute:no #1#2
      {
        \exp_args:NNo \exp_args:No \use:n
          {
            \cs:w \c__keys_code_root_str #1 \exp_after:wN \cs_end:
            \exp_after:wN {#2}
          }
      }
    \cs_new_protected:Npn\__baren_keys_execute:{
      \cs_if_exist:cTF{\c__keys_code_root_str\l_keys_path_str}
        {\baren@executepresentkey}
        {\__baren_keys_execute_unknown:}}
    \cs_new_protected:Npn\__baren_keys_execute_unknown:{
      \bool_if:NTF\l__keys_only_known_bool{\__keys_store_unused:}{
        \cs_if_exist:cTF{\c__keys_code_root_str\l__keys_module_str/unknown}
          {\__baren_keys_unknown_default:}{\baren@executelegacyunknown}}}
    \cs_new_protected:Npn\__baren_keys_define:nn#1#2{
      \exp_args:No\__baren_keys_define:nnn\l__keys_module_str{#1}{#2}}
    \cs_new_protected:Npn\__baren_keys_define:nnn#1#2#3{
      \str_set:Ne\l__keys_module_str{\__keys_trim_spaces:n{#2}}
      \keyval_parse:NNn\__baren_keys_define_key:n\__baren_keys_define_key:nn{#3}
      \str_set:Nn\l__keys_module_str{#1}}
    \cs_new_protected:Npn\__baren_keys_define_key:n#1{
      \bool_set_true:N\l__keys_no_value_bool
      \baren@definekey{\l__keys_module_str}{#1}}
    \cs_new_protected:Npn\__baren_keys_define_key:nn#1#2{
      \bool_set_false:N\l__keys_no_value_bool
      \baren@definekey{\l__keys_module_str}{#1={#2}}}
    \cs_new_protected:Npn\__baren_keys_set_normal:nn#1#2{
      \__keys_set:nnnnNn{#1}{}{#2}{\q__keys_no_value}\l__keys_tmp_clist{
        \bool_set_false:N\l__keys_only_known_bool
        \bool_set_false:N\l__keys_exclude_bool
        \bool_set_false:N\l__keys_selective_bool}}
    \cs_new_protected:Npn\__baren_keys_default_set:n#1{
      \__baren_keys_default_set:nn{#1}{0}}
    \cs_new_protected:Npn\__baren_keys_default_set:nn#1#2{
      \tl_if_empty:nTF{#1}
        {\__keys_cs_undefine:c{\c__keys_default_root_str\l_keys_path_str}}
        {\cs_set_nopar:cpe{\c__keys_default_root_str\l_keys_path_str}{\exp_not:n{#1}}}
      \baren@finalizekeydefault{#1}{#2}}
    \cs_new_protected:Npn\__baren_keys_unknown_default:{
      \bool_if:NT\l__keys_no_value_bool{
        \cs_if_exist:cT{\c__keys_default_root_str\l__keys_module_str/unknown}{
          \tl_set_eq:Nc\l_keys_value_tl{\c__keys_default_root_str\l__keys_module_str/unknown}}}
      \baren@executeunknownkey}
    \msg_new:nnn{keys}{unknown}{Unknown~key:~#1}
    \msg_new:nnn{keys}{boolean-values-only}{Invalid~boolean~key~value~for~#1}
    \msg_new:nnn{keys}{choice-unknown}{Unsupported~choice~for~#1:~#2}
    \ExplSyntaxOff
    """#
}
