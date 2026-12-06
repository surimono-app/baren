// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: lttemplates.dtx in LaTeX 2024-11-01 and l3prop/l3seq in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let templateDeclarationDefinitions = #"""
    
    \ExplSyntaxOn
    \protected\long\def\debug_suspend:{}
    \protected\long\def\debug_resume:{}
    \def\c__template_code_root_tl{template~code~>~}
    \def\c__template_defaults_root_tl{template~defaults~>~}
    \def\c__template_instances_root_tl{template~instance~>~}
    \def\c__template_keytypes_root_tl{template~key~types~>~}
    \def\c__template_key_order_root_tl{template~key~order~>~}
    \def\c__template_values_root_tl{template~values~>~}
    \def\c__template_vars_root_tl{template~vars~>~}
    \def\c__template_keytypes_arg_seq{\s__seq\__seq_item:n{choice}\__seq_item:n{function}\__seq_item:n{instance}}
    \let\g__template_type_prop\c_empty_prop
    \let\l__template_values_prop\c_empty_prop
    \let\l__template_keytypes_prop\c_empty_prop
    \let\l__template_key_order_seq\c_empty_seq
    \let\l__template_vars_prop\c_empty_prop
    \let\l__template_error_bool\c_false_bool
    \let\l__template_tmp_tl\c_empty_tl
    \let\l__template_key_name_tl\c_empty_tl
    \let\l__template_keytype_tl\c_empty_tl
    \let\l__template_keytype_arg_tl\c_empty_tl
    \countdef\l__template_tmp_int=130~
    % Flat property access retains the original first temporary assignment.
    \protected\long\def\prop_get:NnN#1#2#3{
      \__prop_get:NnnTF#1{#2}{\tl_set:Nn#3}{}{\tl_set:Nn#3{\q_no_value}}}
    \protected\long\def\__prop_get:NnnTF#1#2#3#4#5{
      \__prop_split:NnTFn#1{#2}{#3{##2}#4}{#5}
        {\errmessage{Linked~expl3~property~lists~are~unsupported}}}
    \cs_generate_variant:Nn\prop_get:NnN{NV,Nv,Ne,c,cV,cv,ce,No,Nx,co,cx,cnc}
    \let\prop_if_exist:NTF\cs_if_exist:NTF
    \let\prop_if_exist:cTF\cs_if_exist:cTF
    \let\seq_if_exist:NTF\cs_if_exist:NTF
    \protected\long\def\prop_gclear_new:N#1{
      \prop_if_exist:NTF#1{\prop_gclear:N#1}{\prop_new:N#1}}
    \cs_generate_variant:Nn\prop_gclear_new:N{c}
    \cs_generate_variant:Nn\prop_gclear:N{c}
    \protected\long\def\prop_gset_eq:NN#1#2{
      \cs_if_eq:NNF#1#2{\baren@templateflat#1\baren@templateflat#2\cs_gset_eq:NN#1#2}}
    \cs_generate_variant:Nn\prop_gset_eq:NN{cN,Nc,cc}
    \let\seq_gset_eq:NN\tl_gset_eq:NN
    \cs_generate_variant:Nn\seq_gset_eq:NN{cN,Nc,cc}
    \protected\long\def\seq_gclear_new:N#1{
      \seq_if_exist:NTF#1{\seq_gclear:N#1}{\seq_new:N#1}}
    \cs_generate_variant:Nn\seq_gclear_new:N{c}
    \cs_generate_variant:Nn\prop_gput:Nnn{NnV}
    \protected\long\def\prop_put:Nnn{\__prop_put:nNNnn{}\cs_set_nopar:Npe}
    \cs_generate_variant:Nn\prop_put:Nnn{NVV,NVn,Non}
    \cs_generate_variant:Nn\seq_put_right:Nn{NV}
    \cs_generate_variant:Nn\tl_trim_spaces:n{e}
    \long\def\use_i_ii:nnn#1#2#3{#1#2}
    \long\def\use_iii:nnn#1#2#3{#3}
    \let\prg_break_point:Nn\use_ii:nn
    \long\def\prg_map_break:Nn#1#2#3\prg_break_point:Nn#4#5{
      #5\if_meaning:w#1#4\exp_after:wN\use_iii:nnn\fi:\prg_map_break:Nn#1{#2}}
    \long\def\seq_map_break:{\prg_map_break:Nn\seq_map_break:{}}
    \long\def\seq_map_function:NN#1#2{
      \exp_after:wN\use_i_ii:nnn\exp_after:wN\__seq_map_function:Nw\exp_after:wN#2#1
      \prg_break:\__seq_item:n{}\__seq_item:n{}\__seq_item:n{}\__seq_item:n{}
      \prg_break_point:\prg_break_point:Nn\seq_map_break:{}}
    \long\def\__seq_map_function:Nw#1#2\__seq_item:n#3#4\__seq_item:n#5#6\__seq_item:n#7#8\__seq_item:n#9{
      #2#1{#3}#4#1{#5}#6#1{#7}#8#1{#9}\__seq_map_function:Nw#1}
    \cs_generate_variant:Nn\msg_error:nnn{nnV}
    \cs_generate_variant:Nn\msg_error:nnnn{nnnV}
    \cs_new_protected:Npe \__template_split_keytype:n #1
      {
        \exp_not:N \bool_set_false:N \exp_not:N \l__template_error_bool
        \tl_set:Nn \exp_not:N \l__template_tmp_tl {#1}
        \tl_replace_all:Nnn \exp_not:N \l__template_tmp_tl { : } { \token_to_str:N : }
        \tl_if_in:VnTF \exp_not:N \l__template_tmp_tl { \token_to_str:N : }
          {
            \exp_not:n
              {
                \tl_clear:N \l__template_key_name_tl
                \exp_after:wN \__template_split_keytype_aux:w
                  \l__template_tmp_tl \s__template_stop
              }
          }
          {
            \exp_not:N \bool_set_true:N \exp_not:N \l__template_error_bool
            \msg_error:nnn { template } { missing-keytype } {#1}
          }
      }
    \use:e
      {
        \cs_new_protected:Npn \exp_not:N \__template_split_keytype_aux:w
          #1 \token_to_str:N : #2 \s__template_stop
          {
            \tl_put_right:Ne \exp_not:N \l__template_key_name_tl
              {
                \exp_not:N \tl_trim_spaces:e
                  { \exp_not:N \tl_to_str:n {#1} }
              }
            \tl_if_in:nnTF {#2} { \token_to_str:N : }
              {
                \tl_put_right:Nn \exp_not:N \l__template_key_name_tl
                  { \token_to_str:N : }
                \exp_not:N \__template_split_keytype_aux:w #2 \s__template_stop
              }
              {
                \exp_not:N \tl_if_empty:NTF \exp_not:N \l__template_key_name_tl
                  {
                    \msg_error:nnn { template } { empty-key-name }
                      { \token_to_str:N : #2 }
                  }
                  { \exp_not:N \__template_split_keytype_arg:n {#2} }
              }
          }
      }
    \cs_new_protected:Npn \__template_split_keytype_arg:n #1
      {
        \tl_set:Ne \l__template_keytype_tl { \tl_trim_spaces:n {#1} }
        \tl_clear:N \l__template_keytype_arg_tl
        \cs_set_protected:Npn \__template_split_keytype_arg_aux:n ##1
          {
            \tl_if_in:nnT {#1} {##1}
              {
                \cs_set:Npn \__template_split_keytype_arg_aux:w
                  ####1 ##1 ####2 \s__template_stop
                  {
                    \tl_if_blank:nT {####1}
                      {
                        \tl_set:Ne \l__template_keytype_tl
                          { \tl_trim_spaces:n {##1} }
                        \tl_if_blank:nF {####2}
                          {
                            \tl_set:Ne \l__template_keytype_arg_tl
                              { \use:n ####2 }
                          }
                        \seq_map_break:
                      }
                  }
                \__template_split_keytype_arg_aux:w #1 \s__template_stop
              }
          }
        \seq_map_function:NN \c__template_keytypes_arg_seq
          \__template_split_keytype_arg_aux:n
      }
    \cs_generate_variant:Nn \__template_split_keytype_arg:n { V }
    \cs_new:Npn \__template_split_keytype_arg_aux:n #1 { }
    \cs_new:Npn \__template_split_keytype_arg_aux:w #1 \s__template_stop { }
    \protected\long\def\__template_parse_keys_elt:nn#1#2{
      \__template_parse_keys_elt:n{#1}
      \use:c{__template_store_value_\l__template_keytype_tl :n}{#2}}
    \protected\long\def \__template_execute_if_arg_agree:nnT #1#2#3
      {
        \prop_get:NnN \g__template_type_prop {#1} \l__template_tmp_tl
        \int_compare:nNnTF {#2} = \l__template_tmp_tl
           {#3}
           {
             \msg_error:nneee { template } { argument-number-mismatch }
               {#1} { \l__template_tmp_tl } {#2}
           }
      }
    \protected\long\def \__template_execute_if_keytype_exist:nT #1#2
      {
        \cs_if_exist:cTF { __template_store_value_ #1 :n }
          {#2}
          { \msg_error:nnn { template } { unknown-keytype } {#1} }
      }
    \protected\long\def \__template_execute_if_type_exist:nT #1#2
      {
        \prop_if_in:NnTF \g__template_type_prop {#1}
          {#2}
          { \msg_error:nnn { template } { unknown-type } {#1} }
      }
    \protected\long\def \__template_store_defaults:nn #1#2
      {
        \debug_suspend:
        \prop_gclear_new:c { \c__template_defaults_root_tl #1 / #2  }
        \prop_gset_eq:cN { \c__template_defaults_root_tl #1 / #2 }
          \l__template_values_prop
        \debug_resume:
      }
    \protected\long\def \__template_store_keytypes:nn #1#2
      {
        \debug_suspend:
        \prop_if_exist:cTF { \c__template_keytypes_root_tl #1 / #2 }
          {
        \msg_info:nnnn { template } { declare-template-interface } {#1} {#2}
            \prop_gclear:c { \c__template_keytypes_root_tl #1 / #2 }
          }
          { \prop_new:c { \c__template_keytypes_root_tl #1 / #2 } }
        \prop_gset_eq:cN { \c__template_keytypes_root_tl #1 / #2 }
          \l__template_keytypes_prop
        \seq_gclear_new:c { \c__template_key_order_root_tl #1 / #2 }
        \seq_gset_eq:cN { \c__template_key_order_root_tl #1 / #2 }
          \l__template_key_order_seq
        \debug_resume:
      }
    \protected\long\def \__template_define_type:nn #1#2
      {
        \prop_if_in:NnTF \g__template_type_prop {#1}
          { \msg_error:nnn { template } { type-already-defined } {#1} }
          { \__template_declare_type:nn {#1} {#2} }
      }
    \protected\long\def \__template_declare_type:nn #1#2
      {
        \int_set:Nn \l__template_tmp_int {#2}
        \int_compare:nTF { 0 <= \l__template_tmp_int <= 9 }
          {
        \msg_info:nnnV { template } { declare-type }
              {#1} \l__template_tmp_int
            \prop_gput:NnV \g__template_type_prop {#1}
              \l__template_tmp_int
          }
          {
            \msg_error:nnnV { template } { bad-number-of-arguments }
              {#1} \l__template_tmp_int
          }
      }
    \protected\long\def \__template_declare_template_keys:nnnn #1#2#3#4
      {
        \__template_execute_if_type_exist:nT {#1}
          {
            \__template_execute_if_arg_agree:nnT {#1} {#3}
              {
                \prop_clear:N \l__template_values_prop
                \prop_clear:N \l__template_keytypes_prop
                \seq_clear:N \l__template_key_order_seq
                \keyval_parse:NNn
                  \__template_parse_keys_elt:n \__template_parse_keys_elt:nn {#4}
                \__template_store_defaults:nn {#1} {#2}
                \__template_store_keytypes:nn {#1} {#2}
              }
          }
      }
    \protected\long\def \__template_parse_keys_elt:n #1
      {
        \__template_split_keytype:n {#1}
        \bool_if:NF \l__template_error_bool
          {
            \__template_execute_if_keytype_exist:VT \l__template_keytype_tl
              {
                \seq_map_function:NN \c__template_keytypes_arg_seq
                  \__template_parse_keys_elt_aux:n
                \bool_if:NF \l__template_error_bool
                  {
                    \seq_if_in:NoTF \l__template_key_order_seq
                      \l__template_key_name_tl
                      {
                        \msg_error:nnV { template } { duplicate-key-interface }
                          \l__template_key_name_tl
                      }
                      { \__template_parse_keys_elt_aux: }
                  }
              }
          }
      }
    \protected\long\def \__template_parse_keys_elt_aux:n #1
      {
        \str_if_eq:VnT \l__template_keytype_tl {#1}
          {
            \tl_if_empty:NT \l__template_keytype_arg_tl
              {
                \msg_error:nnn { template } { keytype-requires-argument } {#1}
                \bool_set_true:N \l__template_error_bool
                \seq_map_break:
              }
          }
      }
    \protected\long\def \__template_parse_keys_elt_aux:
      {
        \tl_set:Ne \l__template_tmp_tl
          {
            \l__template_keytype_tl
            \tl_if_empty:NF \l__template_keytype_arg_tl
              { { \l__template_keytype_arg_tl } }
          }
        \prop_put:NVV \l__template_keytypes_prop \l__template_key_name_tl
          \l__template_tmp_tl
        \seq_put_right:NV \l__template_key_order_seq \l__template_key_name_tl
        \str_if_eq:VnT \l__template_keytype_tl { choice }
          {
            \clist_if_in:NnT\l__template_keytype_arg_tl{unknown}
              { \msg_error:nn { template } { choice-unknown-reserved } }
          }
      }
    \protected\long\def \__template_store_value_boolean:n #1
      { \prop_put:Non \l__template_values_prop \l__template_key_name_tl {#1} }
    \protected\long\def \__template_store_value:n #1
      { \prop_put:Non \l__template_values_prop \l__template_key_name_tl {#1} }
    \protected\long\def \__template_store_value_aux:Nn #1#2
      { \prop_put:Non \l__template_values_prop \l__template_key_name_tl {#2} }
    \protected\long\def \__template_store_value_integer:n
      { \__template_store_value_aux:Nn \int_eval:n }
    \protected\long\def \__template_store_value_length:n
      { \__template_store_value_aux:Nn \dim_eval:n }
    \protected\long\def \__template_store_value_muskip:n
      { \__template_store_value_aux:Nn \muskip_eval:n }
    \protected\long\def \__template_store_value_real:n
      { \__template_store_value_aux:Nn \fp_eval:n }
    \protected\long\def \__template_store_value_skip:n
      { \__template_store_value_aux:Nn \skip_eval:n }
    \protected\long\def \__template_store_value_tokenlist:n
      { \__template_store_value_aux:Nn \use:n }
    \protected\long\def \NewTemplateType #1#2
      { \__template_define_type:nn {#1} {#2} }
    \protected\long\def \DeclareTemplateInterface #1#2#3#4
      { \__template_declare_template_keys:nnnn {#1} {#2} {#3} {#4} }
    \cs_generate_variant:Nn\__template_execute_if_keytype_exist:nT{V}
    \let\__template_store_value_choice:n\__template_store_value:n
    \let\__template_store_value_function:n\__template_store_value:n
    \let\__template_store_value_instance:n\__template_store_value:n
    \let\__template_store_value_commalist:n\__template_store_value_tokenlist:n
    \msg_new:nnn{template}{argument-number-mismatch}{Template~type~'#1'~takes~#2~argument(s).}
    \msg_new:nnn{template}{bad-number-of-arguments}{Bad~number~of~arguments~for~template~type~'#1'.}
    \msg_new:nnn{template}{type-already-defined}{Template~type~'#1'~already~defined.}
    \msg_new:nnn{template}{unknown-type}{The~template~type~'#1'~is~unknown.}
    \msg_new:nnn{template}{unknown-keytype}{The~key-type~'#1'~is~unknown.}
    \msg_new:nnn{template}{duplicate-key-interface}{Key~'#1'~appears~twice~in~interface~definition.}
    \msg_new:nnn{template}{keytype-requires-argument}{The~key~type~'#1'~requires~an~argument.}
    \msg_new:nnn{template}{missing-keytype}{The~key~'#1'~is~missing~a~key-type.}
    \msg_new:nnn{template}{declare-type}{Declaring~template~type~'#1'~taking~#2~argument(s).}
    \msg_new:nnn{template}{declare-template-interface}{Declaring~interface~for~template~'#2'~of~template~type~'#1'.}
    \protected\long\def\DeclareTemplateCode#1#2#3#4#5{
      \errmessage{Template~code~execution~is~unsupported:~DeclareTemplateCode}}
    \protected\long\def\UseTemplate#1#2#3{
      \errmessage{Template~code~execution~is~unsupported:~UseTemplate}}
    \protected\long\def\DeclareInstance#1#2#3#4{
      \errmessage{Template~instances~are~unsupported:~DeclareInstance}}
    \protected\long\def\UseInstance#1#2{
      \errmessage{Template~instances~are~unsupported:~UseInstance}}
    \ExplSyntaxOff
    """#
}
