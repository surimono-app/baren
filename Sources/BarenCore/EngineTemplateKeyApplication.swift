// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3keys.dtx in l3kernel 2025-01-18 and lttemplates.dtx in LaTeX 2024-11-01.
// See Notices/LaTeX-command-format.md for sources and maintenance.
extension EngineJob {
    // Parsing, unused-key collection, and context restoration remain ordinary
    // TeX operations. Key actions use the existing typed registry; default
    // metadata beyond the generated boolean value remains an explicit boundary.
    static let templateKeyApplicationDefinitions = #"""
    \ExplSyntaxOn
    \let\clist_set_eq:NN\tl_set_eq:NN
    \let\str_clear:N\tl_clear:N
    \let\l__keys_unused_clist\c_empty_clist
    \let\l__keys_selective_clist\c_empty_clist
    \let\l__keys_relative_tl\c_empty_tl
    \let\l__keys_inherit_str\c_empty_tl
    \let\l__keys_module_str\c_empty_tl
    \let\l__keys_only_known_bool\c_false_bool
    \let\l__keys_exclude_bool\c_false_bool
    \let\l__keys_selective_bool\c_false_bool
    \let\l__keys_no_value_bool\c_false_bool
    \quark_new:N\q__keys_no_value
    \cs_new_protected:Npn\__keys_cs_undefine:c#1{
     \if_cs_exist:w#1\cs_end:\else:\use_i:nnnn\fi:\cs_set_eq:cN{#1}\tex_undefined:D}
    \cs_gset_nopar:Npe\c__keys_default_root_str{\tl_to_str:n{key~default~>~}}
    \cs_gset_nopar:Npe\c__keys_inherit_root_str{\tl_to_str:n{key~inherit~>~}}
    \cs_generate_variant:Nn\cs_set_nopar:Npe{c}
    \cs_new_protected:Npn\__baren_keys_boolean_default:{
     \cs_set_nopar:cpe{\c__keys_default_root_str\l_keys_path_str}{\exp_not:n{true}}}
    \prg_new_conditional:Npnn\__keys_quark_if_no_value:N#1{TF}{
     \if_meaning:w\q__keys_no_value#1\prg_return_true:\else:\prg_return_false:\fi:}
    \cs_new_protected:Npn \__keys_set:nnnnNn #1#2#3#4#5#6
      {
        \use:e
          {
            \exp_not:n
              {
                \clist_clear:N \l__keys_unused_clist
                \clist_set:Ne \l__keys_selective_clist { \tl_to_str:n {#2} }
                \tl_set:Nn \l__keys_relative_tl {#4}
                #6
                \__keys_set:nn {#1} {#3}
                \clist_set_eq:NN #5 \l__keys_unused_clist
              }
            \__keys_reset_bool:N \l__keys_only_known_bool
            \__keys_reset_bool:N \l__keys_exclude_bool
            \__keys_reset_bool:N \l__keys_selective_bool
            \__keys_reset_var:N \l__keys_unused_clist
            \__keys_reset_var:N \l__keys_selective_clist
            \__keys_reset_var:N \l__keys_relative_tl
            \__keys_reset_var:N \l__keys_inherit_str
            \__keys_reset_var:N \l_keys_choice_tl
            \__keys_reset_var:N \l_keys_key_tl
            \__keys_reset_var:N \l_keys_key_str
            \__keys_reset_var:N \l_keys_path_tl
            \__keys_reset_var:N \l_keys_path_str
            \__keys_reset_var:N \l_keys_value_tl
            \int_set:Nn \l_keys_choice_int { \int_use:N \l_keys_choice_int }
          }
      }
    \cs_new:Npn \__keys_reset_bool:N #1
      {
        \exp_not:c
          { bool_set_ \bool_if:NTF #1 { true } { false } :N }
            \exp_not:N #1
      }
    \cs_new:Npn \__keys_reset_var:N #1
      {
        \exp_not:n
          { \__kernel_tl_set:Nx #1 }
            { \exp_not:N \exp_not:n { \exp_not:o { #1 } } }
      }
    \cs_new_protected:Npn \__keys_set:nn #1#2
      { \exp_args:No \__keys_set:nnn \l__keys_module_str {#1} {#2} }
    \cs_new_protected:Npn \__keys_set:nnn #1#2#3
      {
        \str_set:Ne \l__keys_module_str { \__keys_trim_spaces:n {#2} }
        \keyval_parse:NNn \__keys_set_keyval:n \__keys_set_keyval:nn {#3}
        \str_set:Nn \l__keys_module_str {#1}
      }
    \cs_new_protected:Npn \keys_set_known:nnnN #1#2#3#4
      {
        \__keys_set:nnnnNn
          {#1} { } {#2} {#3} #4
          {
            \bool_set_true:N \l__keys_only_known_bool
            \bool_set_false:N \l__keys_exclude_bool
            \bool_set_false:N \l__keys_selective_bool
          }
      }
    \cs_generate_variant:Nn \keys_set_known:nnnN { nV , nv , ne , no }
    \cs_new_protected:Npn \keys_set_known:nnN #1#2#3
      { \keys_set_known:nnnN {#1} {#2} { \q__keys_no_value } #3 }
    \cs_generate_variant:Nn \keys_set_known:nnN { nV , nv , ne , no }
    \cs_new_protected:Npn \__keys_set_keyval:n #1
      {
        \bool_set_true:N \l__keys_no_value_bool
        \__keys_set_keyval:onn \l__keys_module_str {#1} { }
      }
    \cs_new_protected:Npn \__keys_set_keyval:nn #1#2
      {
        \bool_set_false:N \l__keys_no_value_bool
        \__keys_set_keyval:onn \l__keys_module_str {#1} {#2}
      }
    \cs_new_protected:Npn \__keys_set_keyval:nnn #1#2#3
      {
        \__kernel_tl_set:Nx \l_keys_path_str
          {
            \tl_if_blank:nF {#1}
              { #1 / }
            \__keys_trim_spaces:n {#2}
          }
        \str_clear:N \l__keys_module_str
        \str_clear:N \l__keys_inherit_str
        \exp_after:wN \__keys_find_key_module:wNN \l_keys_path_str \s__keys_stop
          \l__keys_module_str \l_keys_key_str
        \tl_set_eq:NN \l_keys_key_tl \l_keys_key_str
        \__keys_value_or_default:n {#3}
        \baren@executepreparedknownkey
        \str_set:Nn \l__keys_module_str {#1}
      }
    \cs_generate_variant:Nn \__keys_set_keyval:nnn { o }
    \cs_new_protected:Npn \__keys_find_key_module:wNN #1 \s__keys_stop #2 #3
      {
        \__keys_find_key_module_auxi:Nw #2 #1 \s__keys_nil \__keys_find_key_module_auxii:Nw
          / \s__keys_nil \__keys_find_key_module_auxiv:Nw #3
      }
    \cs_new_protected:Npn \__keys_find_key_module_auxi:Nw #1 #2 / #3 \s__keys_nil #4
      {
        #4 #1 #2 \s__keys_mark #3 \s__keys_nil #4
      }
    \cs_new_protected:Npn \__keys_find_key_module_auxii:Nw
        #1 #2 \s__keys_mark #3 \s__keys_nil \__keys_find_key_module_auxii:Nw
      {
        \cs_set_nopar:Npe #1 { \tl_if_empty:NF #1 { #1 / } #2 }
        \__keys_find_key_module_auxi:Nw #1 #3 \s__keys_nil \__keys_find_key_module_auxiii:Nw
      }
    \cs_new_protected:Npn \__keys_find_key_module_auxiii:Nw #1 #2 \s__keys_mark
      {
        \cs_set_nopar:Npe #1 { \tl_if_empty:NF #1 { #1 / } #2 }
        \__keys_find_key_module_auxi:Nw #1
      }
    \cs_new_protected:Npn \__keys_find_key_module_auxiv:Nw
        #1 #2 \s__keys_nil #3 \s__keys_mark
        \s__keys_nil \__keys_find_key_module_auxiv:Nw #4
      {
        \cs_set_nopar:Npn #4 { #2 }
      }
    
    \cs_new_protected:Npn\__keys_value_or_default:n#1{
     \bool_if:NTF\l__keys_no_value_bool
      {\baren@knownkeydefault
       \cs_if_exist:cTF{\c__keys_default_root_str\l_keys_path_str}
        {\tl_set_eq:Nc\l_keys_value_tl{\c__keys_default_root_str\l_keys_path_str}}
        {\tl_clear:N\l_keys_value_tl
         \cs_if_exist:cT{\c__keys_inherit_root_str\__keys_parent:o\l_keys_path_str}{\__keys_default_inherit:}}}
      {\tl_set:Nn\l_keys_value_tl{#1}}}
    \cs_new_protected:Npn\__keys_default_inherit:{\errmessage{Inherited~key~defaults~are~unsupported}}
    \cs_new:Npn\__keys_parent:o#1{
     \exp_after:wN\__keys_parent_auxi:w#1\q_nil\__keys_parent_auxii:w/\q_nil\__keys_parent_auxiv:w}
    \cs_new:Npn\__keys_parent_auxi:w#1/#2\q_nil#3{#3{#1}#2\q_nil#3}
    \cs_new:Npn\__keys_parent_auxii:w#1#2\q_nil\__keys_parent_auxii:w{#1\__keys_parent_auxi:w#2\q_nil\__keys_parent_auxiii:n}
    \cs_new:Npn\__keys_parent_auxiii:n#1{/#1\__keys_parent_auxi:w}
    \cs_new:Npn\__keys_parent_auxiv:w#1\q_nil\__keys_parent_auxiv:w{}
    \cs_new_protected:Npn \__keys_store_unused:
      {
        \__keys_quark_if_no_value:NTF \l__keys_relative_tl
          {
            \clist_put_right:Ne \l__keys_unused_clist
              {
                \l_keys_key_str
                \bool_if:NF \l__keys_no_value_bool
                  { = { \exp_not:o \l_keys_value_tl } }
              }
          }
          {
            \tl_if_empty:NTF \l__keys_relative_tl
              {
                \clist_put_right:Ne \l__keys_unused_clist
                  {
                    \l_keys_path_str
                    \bool_if:NF \l__keys_no_value_bool
                      { = { \exp_not:o \l_keys_value_tl } }
                  }
              }
              { \__keys_store_unused_aux: }
          }
      }
    \cs_new_protected:Npn \__keys_store_unused_aux:
      {
        \__kernel_tl_set:Nx \l__keys_relative_tl
          { \exp_args:No \__keys_trim_spaces:n \l__keys_relative_tl }
        \use:e
          {
            \cs_set_protected:Npn \__keys_store_unused:w
              ##1 \l__keys_relative_tl /
              ##2 \l__keys_relative_tl /
              ##3 \s__keys_stop
          }
            {
              \tl_if_blank:nF {##1}
                {
                  \msg_error:nnee { keys } { bad-relative-key-path }
                    \l_keys_path_str
                    \l__keys_relative_tl
                }
              \clist_put_right:Ne \l__keys_unused_clist
                {
                  \exp_not:n {##2}
                  \bool_if:NF \l__keys_no_value_bool
                    { = { \exp_not:o \l_keys_value_tl } }
                }
            }
        \use:e
          {
            \__keys_store_unused:w \l_keys_path_str
              \l__keys_relative_tl / \l__keys_relative_tl /
              \s__keys_stop
          }
      }
    \cs_new_protected:Npn \__keys_store_unused:w { }
    \group_begin:
      \cs_set:Npn \__keys_tmp:w #1
        {
          \cs_new:Npn \__keys_trim_spaces:n ##1
            {
              \exp_after:wN \__keys_trim_spaces_auxi:w \tl_to_str:n { / ##1 } /
                \s__keys_nil  \__keys_trim_spaces_auxi:w
                \s__keys_mark \__keys_trim_spaces_auxii:w
                #1 / #1
                \s__keys_nil  \__keys_trim_spaces_auxii:w
                \s__keys_mark \__keys_trim_spaces_auxiii:w
            }
        }
      \__keys_tmp:w { ~ }
    \group_end:
    \cs_new:Npn \__keys_trim_spaces_auxi:w #1 ~ / #2 \s__keys_nil #3
      {
        #3 #1 / #2 \s__keys_nil #3
      }
    \cs_new:Npn \__keys_trim_spaces_auxii:w #1 / ~ #2 \s__keys_mark #3
      {
        #3 #1 / #2 \s__keys_mark #3
      }
    \cs_new:Npn \__keys_trim_spaces_auxiii:w
        / #1 /
        \s__keys_nil  \__keys_trim_spaces_auxi:w
        \s__keys_mark \__keys_trim_spaces_auxii:w
        /
        \s__keys_nil  \__keys_trim_spaces_auxii:w
        \s__keys_mark \__keys_trim_spaces_auxiii:w
      {
        #1
      }
    
    \msg_new:nnn{keys}{bad-relative-key-path}{The~key~path~'#1'~does~not~start~with~'#2'.}
    \cs_new_protected:Npn\SetTemplateKeys#1#2#3{
     \keys_set_known:nnN{template/#1/#2}{#3}\l__template_tmp_clist}
    \ExplSyntaxOff
    """#
}
