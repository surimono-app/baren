// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: lttemplates.dtx in LaTeX 2024-11-01; l3kernel helpers from 2025-01-18.
// See Notices/LaTeX-command-format.md for sources and maintenance.
extension EngineJob {
    // Instance records snapshot unexpanded values and keep the code name.
    // Applying an instance performs the saved assignments in interface order;
    // the assignment token list is local state, not a destructive stack.
    static let templateInstanceDefinitions = #"""
    \ExplSyntaxOn
    \cs_new_protected:Npn\__template_if_keys_exist:nnT#1#2#3{
      \cs_if_exist:cTF{\c__template_keytypes_root_tl#1/#2}
        {#3}{\msg_error:nnnn{template}{unknown-template}{#1}{#2}}}
    \cs_new_protected:Npn \__template_execute_if_code_exist:nnT #1#2#3
      {
        \cs_if_exist:cTF { \c__template_code_root_tl #1 / #2 }
          {#3}
          { \msg_error:nnnn { template } { no-template-code } {#1} {#2} }
      }
    \prg_new_conditional:Npnn \__template_if_key_value:n #1 { T , F , TF }
      {
        \str_if_eq:noTF { \KeyValue } { \tl_head:w #1 \q_nil \q_stop }
          \prg_return_true:
          \prg_return_false:
      }
    \prg_generate_conditional_variant:Nnn \__template_if_key_value:n { V } { T , F , TF }
    \prg_new_conditional:Npnn \__template_if_instance_exist:nn #1#2 { T, F, TF }
      {
        \cs_if_exist:cTF { \c__template_instances_root_tl #1 / #2 }
          \prg_return_true:
          \prg_return_false:
     }
    \prg_new_conditional:Npnn \__template_if_use_template:n #1 { TF }
      {
        \str_if_eq:noTF { \UseTemplate } { \tl_head:w #1 \q_nil \q_stop }
          \prg_return_true:
          \prg_return_false:
    }
    \cs_new_protected:Npn \__template_store_values:nn #1#2
      {
        \debug_suspend:
        \prop_clear_new:c { \c__template_values_root_tl #1 / #2 }
        \prop_set_eq:cN { \c__template_values_root_tl #1 / #2 }
          \l__template_values_prop
        \debug_resume:
      }
    \cs_new_protected:Npn \__template_store_vars:nn #1#2
      {
       \debug_suspend:
        \prop_gclear_new:c { \c__template_vars_root_tl #1 / #2 }
        \prop_gset_eq:cN { \c__template_vars_root_tl #1 / #2 }
          \l__template_vars_prop
        \debug_resume:
      }
    \cs_new_protected:Npn \__template_recover_defaults:nn #1#2
      {
        \prop_if_exist:cTF
          { \c__template_defaults_root_tl #1 / #2 }
          {
            \prop_set_eq:Nc \l__template_values_prop
              { \c__template_defaults_root_tl #1 / #2 }
          }
          { \prop_clear:N \l__template_values_prop }
      }
    \cs_new_protected:Npn \__template_recover_keytypes:nn #1#2
      {
        \prop_if_exist:cTF
          { \c__template_keytypes_root_tl #1 / #2 }
          {
            \prop_set_eq:Nc \l__template_keytypes_prop
              { \c__template_keytypes_root_tl #1 / #2 }
          }
          { \prop_clear:N \l__template_keytypes_prop }
        \seq_if_exist:cTF { \c__template_key_order_root_tl #1 / #2 }
          {
            \seq_set_eq:Nc \l__template_key_order_seq
              { \c__template_key_order_root_tl #1 / #2 }
          }
          { \seq_clear:N \l__template_key_order_seq }
      }
    \cs_new_protected:Npn \__template_recover_values:nn #1#2
      {
        \prop_if_exist:cTF
          { \c__template_values_root_tl #1 / #2 }
          {
            \prop_set_eq:Nc \l__template_values_prop
              { \c__template_values_root_tl #1 / #2 }
          }
          { \prop_clear:N \l__template_values_prop }
      }
    \cs_new_protected:Npn \__template_recover_vars:nn #1#2
      {
        \prop_if_exist:cTF
          { \c__template_vars_root_tl #1 / #2 }
          {
            \prop_set_eq:Nc \l__template_vars_prop
              { \c__template_vars_root_tl #1 / #2 }
          }
          { \prop_clear:N \l__template_vars_prop }
      }
    \cs_new_protected:Npn \__template_declare_instance:nnnn #1#2#3#4
      {
        \__template_execute_if_code_exist:nnT {#1} {#2}
          {
            \__template_recover_defaults:nn {#1} {#2}
            \__template_recover_vars:nn {#1} {#2}
            \__template_declare_instance_aux:nnnn {#1} {#2} {#3} {#4}
          }
      }
    \cs_new_protected:Npn \__template_declare_instance_aux:nnnn #1#2#3#4
      {
        \bool_set_false:N \l__template_error_bool
        \__template_parse_values:nnn {#1} {#2} {#4}
        \bool_if:NF \l__template_error_bool
          {
            \prop_put:Nnn \l__template_values_prop { from~template } {#2}
            \__template_store_values:nn {#1} {#3}
            \__template_convert_to_assignments:
            \cs_if_exist:cT { \c__template_instances_root_tl #1 / #3 }
              { \msg_info:nnnn { template } { declare-instance } {#3} {#1} }
            \cs_set_protected:cpe { \c__template_instances_root_tl #1 / #3 }
              {
                \exp_not:N \__template_assignments_push:n
                  { \exp_not:V \l__template_assignments_tl }
                \exp_not:c { \c__template_code_root_tl #1 / #2 }
              }
          }
      }
    \cs_new_protected:Npn \__template_instance_set_eq:nnn #1#2#3
      {
        \__template_if_instance_exist:nnTF {#1} {#3}
          {
            \__template_recover_values:nn {#1} {#3}
            \__template_store_values:nn {#1} {#2}
            \cs_if_exist:cT { \c__template_instances_root_tl #1 / #2 }
              { \msg_info:nnnn { template } { declare-instance } {#2} {#1} }
            \cs_set_eq:cc { \c__template_instances_root_tl #1 / #2 }
              { \c__template_instances_root_tl #1 / #3 }
          }
          { \msg_error:nnnn { template } { unknown-instance } {#1} {#3} }
      }
    \cs_new_protected:Npn \__template_edit_instance:nnn #1#2#3
      {
        \__template_if_instance_exist:nnTF {#1} {#2}
          {
            \__template_recover_values:nn {#1}  {#2}
            \prop_get:NnN \l__template_values_prop { from~template }
              \l__template_tmp_tl
            \__template_edit_instance_aux:nVnn
              {#1} \l__template_tmp_tl {#2} {#3}
          }
          { \msg_error:nnnn { template } { unknown-instance } {#1} {#2} }
      }
    \cs_new_protected:Npn \__template_edit_instance_aux:nnnn #1#2#3#4
      {
        \__template_recover_vars:nn {#1} {#2}
        \__template_declare_instance_aux:nnnn {#1} {#2} {#3} {#4}
      }
    \cs_generate_variant:Nn \__template_edit_instance_aux:nnnn { nV }
    \cs_new_protected:Npn \__template_convert_to_assignments:
      {
        \tl_clear:N \l__template_assignments_tl
        \seq_map_function:NN \l__template_key_order_seq
          \__template_convert_to_assignments_aux:n
      }
    \cs_new_protected:Npn \__template_convert_to_assignments_aux:n #1
      {
        \prop_get:NnN \l__template_keytypes_prop {#1} \l__template_tmp_tl
        \__template_convert_to_assignments_aux:nV {#1} \l__template_tmp_tl
      }
    \cs_new_protected:Npn \__template_convert_to_assignments_aux:nn #1#2
      {
        \prop_get:NnNT \l__template_values_prop {#1} \l__template_value_tl
          {
            \prop_get:NnNTF \l__template_vars_prop {#1} \l__template_var_tl
              {
                \__template_split_keytype_arg:n {#2}
                \str_if_eq:VnF \l__template_keytype_tl { choice }
                  {
                    \str_if_eq:VnF \l__template_keytype_tl { code }
                      { \__template_find_global: }
                  }
                \tl_set:Nn \l__template_key_name_tl {#1}
                \cs_if_exist_use:cF { __template_assign_ \l__template_keytype_tl : }
                  { \__template_assign_variable: }
              }
              { \msg_error:nnn { template } { unknown-attribute } {#1} }
          }
      }
    \cs_generate_variant:Nn \__template_convert_to_assignments_aux:nn { nV }
    \cs_new_protected:Npn \__template_find_global:
      {
        \bool_set_false:N \l__template_global_bool
        \tl_if_in:onT \l__template_var_tl { global }
          {
            \exp_after:wN \__template_find_global_aux:w \l__template_var_tl \s__template_stop
          }
      }
    \cs_new_protected:Npn \__template_find_global_aux:w  #1 global #2 \s__template_stop
      {
        \tl_set:Nn \l__template_var_tl {#2}
        \bool_set_true:N \l__template_global_bool
      }
    \cs_new_protected:Npn \__template_use_template:nnn #1#2#3
      {
        \__template_execute_if_code_exist:nnT {#1} {#2}
          {
            \__template_recover_defaults:nn {#1} {#2}
            \__template_recover_vars:nn {#1} {#2}
            \__template_parse_values:nnn {#1} {#2} {#3}
            \__template_convert_to_assignments:
            \use:c { \c__template_code_root_tl #1 / #2  }
          }
      }
    \cs_new_protected:Npn \__template_assign_boolean:
      {
        \bool_if:NTF \l__template_global_bool
          { \__template_assign_boolean_aux:n { bool_gset } }
          { \__template_assign_boolean_aux:n { bool_set } }
      }
    \cs_new_protected:Npn \__template_assign_boolean_aux:n #1
      {
        \__template_if_key_value:VTF \l__template_value_tl
          {
            \__template_key_to_value:
            \tl_put_right:Ne \l__template_assignments_tl
              {
                \exp_not:c { #1 _eq:NN }
                \exp_not:V \l__template_var_tl
                \exp_not:V \l__template_value_tl
              }
          }
          {
            \tl_put_right:Ne \l__template_assignments_tl
              {
                \exp_not:c { #1 _ \l__template_value_tl :N }
                \exp_not:V \l__template_var_tl
              }
          }
      }
    \cs_new_protected:Npn \__template_assign_choice:
      {
        \__template_assign_choice_aux:eF
          { \l__template_key_name_tl \c_space_tl \l__template_value_tl }
          {
            \__template_assign_choice_aux:eF
              { \l__template_key_name_tl \c_space_tl unknown }
              {
                \prop_get:NVN \l__template_keytypes_prop \l__template_key_name_tl
                  \l__template_tmp_tl
                \__template_split_keytype_arg:V \l__template_tmp_tl
                \msg_error:nnVV { template } { unknown-choice }
                  \l__template_key_name_tl
                  \l__template_value_tl
              }
          }
      }
    \cs_new_protected:Npn \__template_assign_choice_aux:nF #1
      {
        \prop_get:NnNTF \l__template_vars_prop {#1} \l__template_tmp_tl
          { \tl_put_right:NV \l__template_assignments_tl \l__template_tmp_tl }
      }
    \cs_generate_variant:Nn \__template_assign_choice_aux:nF { e }
    \cs_new_protected:Npn \__template_assign_function:
      {
        \bool_if:NTF \l__template_global_bool
          { \__template_assign_function_aux:N \cs_gset:Npn }
          { \__template_assign_function_aux:N \cs_set:Npn  }
      }
    \cs_new_protected:Npn \__template_assign_function_aux:N #1
      {
        \tl_put_right:Ne \l__template_assignments_tl
          {
            \cs_generate_from_arg_count:NNnn
              \exp_not:V \l__template_var_tl
              \exp_not:N #1
              { \exp_not:V \l__template_keytype_arg_tl }
              { \exp_not:V \l__template_value_tl }
          }
      }
    \cs_new_protected:Npn \__template_assign_instance:
      {
        \bool_if:NTF \l__template_global_bool
          { \__template_assign_instance_aux:N \cs_gset_protected:Npn }
          { \__template_assign_instance_aux:N \cs_set_protected:Npn  }
      }
    \cs_new_protected:Npn \__template_assign_instance_aux:N #1
      {
        \tl_put_right:Ne \l__template_assignments_tl
          {
            \exp_not:N #1 \exp_not:V \l__template_var_tl
              {
                \__template_use_instance:nn
                  { \exp_not:V \l__template_keytype_arg_tl }
                  { \exp_not:V \l__template_value_tl }
              }
          }
      }
    \cs_new_protected:Npn \__template_assign_variable:
      {
        \exp_args:Ne \__template_assign_variable:n
          {
            \__template_map_var_type:
            _
            \bool_if:NT \l__template_global_bool { g }
            set:N
          }
      }
    \cs_new_protected:Npn \__template_assign_variable:n #1
      {
        \__template_if_key_value:VTF \l__template_value_tl
          {
            \__template_key_to_value:
            \tl_put_right:Ne \l__template_assignments_tl
              {
                \exp_not:c { #1 V } \exp_not:V \l__template_var_tl
                 \exp_not:V \l__template_value_tl
              }
          }
          {
            \tl_put_right:Ne \l__template_assignments_tl
              {
                \exp_not:c { #1 n } \exp_not:V \l__template_var_tl
                 { \exp_not:V \l__template_value_tl }
              }
          }
      }
    \cs_new_protected:Npn \__template_key_to_value:
      { \exp_after:wN \__template_key_to_value_auxi:w \l__template_value_tl }
    \cs_new_protected:Npn \__template_key_to_value_auxi:w \KeyValue #1
      {
        \tl_set:Ne \l__template_tmp_tl { \tl_trim_spaces:e { \tl_to_str:n {#1} } }
        \prop_get:NVNTF \l__template_vars_prop \l__template_tmp_tl
          \l__template_value_tl
          {
            \exp_after:wN \__template_key_to_value_auxii:w \l__template_value_tl
              \s__template_mark global \q__template_nil \s__template_stop
          }
          { \msg_error:nnV { template } { unknown-attribute } \l__template_tmp_tl }
      }
    \cs_new_protected:Npn \__template_key_to_value_auxii:w #1 global #2#3 \s__template_stop
      {
        \__template_quark_if_nil:NF #2
          { \tl_set:Nn \l__template_value_tl {#2} }
      }
    \cs_new_protected:Npn \__template_use_instance:nn #1#2
      {
        \__template_if_use_template:nTF {#2}
          { \__template_use_instance_aux:nNnnn {#1} #2 }
          { \__template_use_instance_aux:nn {#1} {#2} }
      }
    \cs_new_protected:Npn \__template_use_instance_aux:nNnnn #1#2#3#4#5
      {
        \str_if_eq:nnTF {#1} {#3}
          { \__template_use_template:nnn {#3} {#4} {#5} }
          { \msg_error:nnnn { template } { type-mismatch } {#1} {#3} }
    }
    \cs_new_protected:Npn \__template_use_instance_aux:nn #1#2
      {
        \__template_if_instance_exist:nnTF {#1} {#2}
          { \use:c { \c__template_instances_root_tl #1 / #2 } }
          { \msg_error:nnnn { template } { unknown-instance } {#1} {#2} }
      }
    \cs_new:Npn \__template_assignments_pop: { \l__template_assignments_tl }
    \cs_new_protected:Npn \__template_assignments_push:n #1
      { \tl_set:Nn \l__template_assignments_tl {#1} }
    \cs_new_protected:Npn \UseTemplate #1#2#3
      { \__template_use_template:nnn {#1} {#2} {#3} }
    \cs_new_protected:Npn \DeclareInstance #1#2#3#4
      { \__template_declare_instance:nnnn {#1} {#3} {#2} {#4} }
    \cs_new_protected:Npn \DeclareInstanceCopy #1#2#3
      { \__template_instance_set_eq:nnn {#1} {#2} {#3} }
    \cs_new_protected:Npn \EditInstance #1#2#3
      { \__template_edit_instance:nnn {#1} {#2} {#3} }
    \cs_new_protected:Npn \UseInstance #1#2
      { \__template_use_instance:nn {#1} {#2} }
    \cs_new:Npn \IfInstanceExistsTF #1#2
      { \__template_if_instance_exist:nnTF {#1} {#2} }
    \cs_new:Npn \IfInstanceExistsT #1#2
      { \__template_if_instance_exist:nnT {#1} {#2} }
    \cs_new:Npn \IfInstanceExistsF #1#2
      { \__template_if_instance_exist:nnF {#1} {#2} }
    \cs_new_protected:Npn \KeyValue #1 {#1}
    \cs_new_protected:Npn \AssignTemplateKeys { \__template_assignments_pop: }
    
    
    \msg_new:nnn{template}{bad-variable}{Incorrect~variable~description~'#1'.}
    \msg_new:nnn{template}{choice-not-implemented}{The~choice~'#1'~has~no~implementation.}
    \msg_new:nnn{template}{choice-no-code}{The~choice~'#1'~requires~implementation~details.}
    \msg_new:nnn{template}{choice-requires-code}{The~choice~'#2'~for~key~'#1'~requires~an~implementation.}
    \msg_new:nnn{template}{key-no-value}{The~key~'#1'~has~no~value.}
    \msg_new:nnn{template}{key-no-variable}{The~key~'#1'~requires~implementation~details.}
    \msg_new:nnn{template}{key-not-implemented}{Key~'#1'~has~no~implementation.}
    \msg_new:nnn{template}{no-template-code}{The~template~'#2'~of~type~'#1'~is~unknown~or~has~no~implementation.}
    \msg_new:nnn{template}{type-mismatch}{Template~types~'#1'~and~'#2'~do~not~agree.}
    \msg_new:nnn{template}{unknown-attribute}{The~template~attribute~'#1'~is~unknown.}
    \msg_new:nnn{template}{unknown-choice}{The~choice~'#2'~was~not~declared~for~key~'#1'.}
    \msg_new:nnn{template}{unknown-default-choice}{The~default~choice~'#2'~was~not~declared~for~key~'#1'.}
    \msg_new:nnn{template}{unknown-instance}{The~instance~'#2'~of~type~'#1'~is~unknown.}
    \msg_new:nnn{template}{unknown-key}{Unknown~template~key~'#1'.}
    \msg_new:nnn{template}{unknown-template}{The~template~'#2'~of~type~'#1'~is~unknown.}
    \msg_new:nnn{template}{declare-instance}{Declaring~instance~~'#1'~of~type~#2.}
    \msg_new:nnn{template}{declare-template-code}{Declaring~code~for~template~'#2'~of~template~type~'#1'.}
    \ExplSyntaxOff
    """#
}
