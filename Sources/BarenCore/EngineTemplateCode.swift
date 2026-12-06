// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: lttemplates.dtx in LaTeX 2024-11-01; l3kernel helpers from 2025-01-18.
// See Notices/LaTeX-command-format.md for sources and maintenance.
extension EngineJob {
    // Binding and default-value records use the original macro path.
    // Constructors, key properties, regex detection, and code generators are
    // looked up at the same phase as the original declarations.
    static let templateCodeDefinitions = #"""
    \ExplSyntaxOn
    \cs_new_protected:Npn \__template_declare_template_code:nnnnn #1#2#3#4#5
      {
        \__template_execute_if_type_exist:nT {#1}
          {
            \__template_execute_if_arg_agree:nnT {#1} {#3}
              {
                \__template_if_keys_exist:nnT {#1} {#2}
                  {
                    \__template_store_key_implementation:nnn {#1} {#2} {#4}
                    \regex_match:nnTF { \c { AssignTemplateKeys } } {#5}
                      { \__template_declare_template_code:nnnn {#1} {#2} {#3} {#5} }
                      {
                        \__template_declare_template_code:nnnn
                          {#1} {#2} {#3} { \AssignTemplateKeys #5 }
                      }
                  }
               }
          }
       }
    \cs_new_protected:Npn \__template_declare_template_code:nnnn #1#2#3#4
      {
        \cs_if_exist:cT { \c__template_code_root_tl #1 / #2 }
          { \msg_info:nnnn { template } { declare-template-code } {#1} {#2} }
        \cs_generate_from_arg_count:cNnn
          { \c__template_code_root_tl #1 / #2 }
          \cs_gset_protected:Npn {#3} {#4}
      }
    \cs_new_protected:Npn \__template_store_key_implementation:nnn #1#2#3
      {
        \__template_recover_defaults:nn {#1} {#2}
        \__template_recover_keytypes:nn {#1} {#2}
        \prop_clear:N \l__template_vars_prop
        \keyval_parse:nnn
          { \__template_parse_vars_elt:n } { \__template_parse_vars_elt:nnn { #1 / #2 } } {#3}
        \__template_store_vars:nn {#1} {#2}
        \prop_map_inline:Nn \l__template_keytypes_prop
          { \msg_error:nnnnn { template } { key-not-implemented } {##1} {#2} {#1} }
      }
    \cs_new_protected:Npn \__template_parse_vars_elt:n #1
      { \msg_error:nnn { template } { key-no-variable } {#1} }
    \cs_new_protected:Npn \__template_parse_vars_elt:nnn #1#2#3
     {
        \tl_set:Ne \l__template_key_name_tl
          { \tl_trim_spaces:e { \tl_to_str:n {#2} } }
        \prop_get:NVNTF \l__template_keytypes_prop
          \l__template_key_name_tl
          \l__template_keytype_tl
          {
            \__template_split_keytype_arg:V \l__template_keytype_tl
            \__template_parse_vars_elt_aux:nn {#1} {#3}
            \prop_remove:NV \l__template_keytypes_prop \l__template_key_name_tl
          }
          { \msg_error:nnn { template } { unknown-key } {#2} }
      }
    \cs_new_protected:Npn \__template_parse_vars_elt_aux:nn #1#2
      {
        \__template_parse_vars_elt_aux:nw {#1} #2 global global \s__template_stop
      }
    \cs_new_protected:Npn \__template_parse_vars_elt_aux:nw
      #1#2 global #3 global #4 \s__template_stop
      {
        \tl_if_blank:nTF {#4}
          { \__template_parse_vars_elt_aux:nnn {#1} { } {#2} }
          {
            \tl_if_blank:nTF {#2}
              {
                \__template_parse_vars_elt_aux:nne
                  {#1} { global } { \tl_trim_spaces:n {#3} }
              }
              { \msg_error:nnn { template } { bad-variable } { #2 global #3 } }
          }
      }
    \cs_new_protected:Npn \__template_parse_vars_elt_aux:nnn #1#2#3
      {
        \str_case:VnF \l__template_keytype_tl
          {
            { choice } { \__template_implement_choices:nn {#1} {#3} }
            { function }
              {
                \cs_if_exist:NF #3
                  { \cs_new:Npn #3 { } }
                \__template_parse_vars_elt_key:nn {#1}
                  {
                    .code:n =
                      {
                        \cs_generate_from_arg_count:NNnn
                          \exp_not:N #3
                          \exp_not:c
                            { cs_ \str_if_eq:nnT {#1} { global } { g } set:Npn }
                          { \exp_not:V \l__template_keytype_arg_tl }
                          {##1}
                      }
                  }
                \prop_put:NVn \l__template_vars_prop
                  \l__template_key_name_tl {#2#3}
              }
            { instance }
              {
                \__template_parse_vars_elt_key:nn {#1}
                  {
                    .code:n =
                      {
                        \exp_not:c
                          { cs_ \str_if_eq:nnT {#1} { global } { g } set:Npn }
                          \exp_not:N #3 { \UseInstance {##1} }
                      }
                  }
                \prop_put:NVn \l__template_vars_prop
                  \l__template_key_name_tl {#2#3}
              }
          }
          {
            \tl_if_single:nTF {#3}
              {
                \cs_if_exist:NF #3
                  { \use:c { \__template_map_var_type: _new:N } #3 }
                \__template_parse_vars_elt_key:nn {#1}
                  {
                    . \__template_map_var_type:
                      _ \str_if_eq:nnT {#1} { global } { g } set:N
                        = \exp_not:N #3
                  }
                \prop_put:NVn \l__template_vars_prop
                  \l__template_key_name_tl {#2#3}
              }
              { \msg_error:nnn { template } { bad-variable } {#2#3} }
          }
      }
    \cs_generate_variant:Nn \__template_parse_vars_elt_aux:nnn { nne }
    \cs_new_protected:Npn \__template_parse_vars_elt_key:nn #1#2
      {
        \keys_define:ne { template / #1 }
          { \l__template_key_name_tl #2 }
      }
    \cs_new:Npn \__template_map_var_type:
      {
        \str_case:Vn \l__template_keytype_tl
          {
            { boolean }   { bool }
            { commalist } { clist }
            { integer }   { int }
            { length }    { dim }
            { muskip }    { muskip }
            { real }      { fp }
            { skip }      { skip }
            { tokenlist } { tl }
          }
      }
    \cs_new_protected:Npn \__template_implement_choices:nn #1#2
      {
        \clist_set:NV \l__template_tmp_clist \l__template_keytype_arg_tl
        \prop_put:NVn \l__template_vars_prop \l__template_key_name_tl { }
        \keys_define:ne { template / #1 } { \l__template_key_name_tl .choice: }
        \keyval_parse:nnn
          { \__template_implement_choice_elt:n }
          { \__template_implement_choice_elt:nnn {#1} }
          {#2}
        \prop_get:NVNT \l__template_values_prop \l__template_key_name_tl
          \l__template_tmp_tl
          { \__template_implement_choices_default: }
        \clist_if_empty:NF \l__template_tmp_clist
          {
            \clist_map_inline:Nn \l__template_tmp_clist
              { \msg_error:nnn { template } { choice-not-implemented } {##1} }
          }
      }
    \cs_new_protected:Npn \__template_implement_choices_default:
      {
        \tl_set:Ne \l__template_tmp_tl
          { \l__template_key_name_tl \c_space_tl \l__template_tmp_tl }
        \prop_if_in:NVF \l__template_vars_prop \l__template_tmp_tl
          {
            \tl_set:Ne \l__template_tmp_tl
              { \l__template_key_name_tl \c_space_tl \l__template_tmp_tl }
            \prop_if_in:NVF \l__template_vars_prop \l__template_tmp_tl
              {
                \prop_get:NVN \l__template_keytypes_prop \l__template_key_name_tl
                  \l__template_tmp_tl
                \__template_split_keytype_arg:V \l__template_tmp_tl
                \prop_get:NVN \l__template_values_prop \l__template_key_name_tl
                  \l__template_tmp_tl
                \msg_error:nnVV { template } { unknown-default-choice }
                  \l__template_key_name_tl
                  \l__template_key_name_tl
              }
          }
      }
    \cs_new_protected:Npn \__template_implement_choice_elt:nnn #1#2#3
      {
        \clist_if_empty:NTF \l__template_tmp_clist
          {
            \str_if_eq:nnTF {#2} { unknown }
              { \__template_implement_choice_elt_aux:nnn {#1} {#2} {#3} }
              { \__template_implement_choice_elt_aux:n {#2} }
          }
          {
            \clist_if_in:NnTF \l__template_tmp_clist {#2}
              {
                \clist_remove_all:Nn \l__template_tmp_clist {#2}
                \__template_implement_choice_elt_aux:nnn {#1} {#2} {#3}
              }
              { \__template_implement_choice_elt_aux:n {#2} }
          }
      }
    \cs_new_protected:Npn \__template_implement_choice_elt_aux:n #1
      {
        \prop_get:NVN \l__template_keytypes_prop \l__template_key_name_tl
          \l__template_tmp_tl
        \__template_split_keytype_arg:V \l__template_tmp_tl
        \msg_error:nnVn { template } { unknown-choice } \l__template_key_name_tl {#1}
      }
    \cs_new_protected:Npn \__template_implement_choice_elt_aux:nnn #1#2#3
      {
        \keys_define:ne { template / #1 }
          { \l__template_key_name_tl / #2 .code:n = { \exp_not:n {#3} } }
        \tl_set:Ne \l__template_tmp_tl
          { \l__template_key_name_tl \c_space_tl #2 }
        \prop_put:NVn \l__template_vars_prop \l__template_tmp_tl {#3}
      }
    \cs_new_protected:Npn \__template_implement_choice_elt:n #1
      {
        \msg_error:nnVn { template } { choice-requires-code }
          \l__template_key_name_tl {#1}
      }
    \cs_new_protected:Npn \__template_edit_defaults:nnn #1#2#3
      {
        \__template_if_keys_exist:nnT {#1} {#2}
          {
            \__template_recover_defaults:nn {#1} {#2}
            \__template_parse_values:nnn {#1} {#2} {#3}
            \__template_store_defaults:nn {#1} {#2}
          }
      }
    \cs_new_protected:Npn \__template_parse_values:nnn #1#2#3
      {
        \__template_recover_keytypes:nn {#1} {#2}
        \keyval_parse:NNn
          \__template_parse_values_elt:n \__template_parse_values_elt:nn {#3}
      }
    \cs_new_protected:Npn \__template_parse_values_elt:n #1
      {
        \bool_set_true:N \l__template_error_bool
        \msg_error:nnn { template } { key-no-value } {#1}
      }
    \cs_new_protected:Npn \__template_parse_values_elt:nn #1#2
      {
        \tl_set:Ne \l__template_key_name_tl
          { \tl_trim_spaces:e { \tl_to_str:n {#1} } }
        \prop_get:NVNTF \l__template_keytypes_prop \l__template_key_name_tl
          \l__template_tmp_tl
          { \__template_parse_values_elt_aux:n {#2} }
          { \msg_error:nnV { template } { unknown-key } \l__template_key_name_tl }
      }
    \cs_new_protected:Npn \__template_parse_values_elt_aux:n #1
      {
        \__template_split_keytype_arg:V \l__template_tmp_tl
        \use:c { __template_store_value_ \l__template_keytype_tl :n } {#1}
      }
    \cs_new_protected:Npn \__template_template_set_eq:nnn #1#2#3
      {
        \__template_recover_defaults:nn {#1} {#3}
        \__template_store_defaults:nn {#1} {#2}
        \__template_recover_keytypes:nn {#1} {#3}
        \__template_store_keytypes:nn {#1} {#2}
        \__template_recover_vars:nn {#1} {#3}
        \__template_store_vars:nn {#1} {#2}
        \cs_if_exist:cT { \c__template_code_root_tl #1 / #2 }
          { \msg_info:nnnn { template } { declare-template-code } {#1} {#2} }
        \cs_gset_eq:cc { \c__template_code_root_tl #1 / #2 }
          { \c__template_code_root_tl #1 / #3 }
      }
    \cs_new_protected:Npn \DeclareTemplateCode #1#2#3#4#5
      { \__template_declare_template_code:nnnnn {#1} {#2} {#3} {#4} {#5} }
    \cs_new_protected:Npn \DeclareTemplateCopy #1#2#3
      { \__template_template_set_eq:nnn {#1} {#2} {#3} }
    \cs_new_protected:Npn \EditTemplateDefaults #1#2#3
      { \__template_edit_defaults:nnn {#1} {#2} {#3} }
    \ExplSyntaxOff
    """#
}
