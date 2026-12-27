// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: lttemplates.dtx in LaTeX 2024-11-01; l3kernel helpers from 2025-01-18.
// See Notices/LaTeX-command-format.md for sources and maintenance.
extension EngineJob {
    func matchTemplateAssignmentToken() throws {
        let pattern = try argument(), input = try argument()
        let significant = pattern.filter { $0.symbol.category != 10 }
        let name = "AssignTemplateKeys"
        let expected: [TeXSymbol] = [.control("c"), .character("{", 1)]
            + name.unicodeScalars.map { .character($0, 11) } + [.character("}", 2)]
        guard significant.map(\.symbol) == expected else {
            throw fail("Regular expressions are unsupported outside template assignment-token detection")
        }
        guard afterAssignmentToken == nil else {
            throw fail("Template assignment-token detection with a pending assignment hook is unsupported")
        }
        // Regex \c{AssignTemplateKeys} tests the unexpanded control-sequence
        // token, including tokens inside groups. A saved meaning or an
        // expandable spelling of the name is not this token.
        let matches = input.contains { $0.symbol == .control(name) }
        try push([controlToken(matches ? "use_i:nn" : "use_ii:nn")])
    }

    static let templateRuntimeSupportDefinitions = #"""
    \ExplSyntaxOn
    \msg_new:nnn {kernel}{bad-number-of-arguments} {Function~'#1'~cannot~be~defined~with~#2~arguments.}
    \let\l__template_assignments_tl\c_empty_tl
    \let\l__template_value_tl\c_empty_tl
    \let\l__template_var_tl\c_empty_tl
    \let\l__template_tmp_clist\c_empty_clist
    \let\l__template_global_bool\c_false_bool
    \quark_new:N\q__template_nil
    \prg_new_conditional:Npnn\__template_quark_if_nil:N#1{F}{
      \if_meaning:w\q__template_nil#1\prg_return_true:\else:\prg_return_false:\fi:}
    \let\if_case:w\ifcase
    \let\if:w\if
    \let\or:\or
    \long\def\use:nnn#1#2#3{#1#2#3}
    \long\def\tl_head:w#1#2\q_stop{#1}
    \let\seq_if_exist:cTF\cs_if_exist:cTF
    \let\int_if_exist:NF\cs_if_exist:NF
    \let\dim_if_exist:NF\cs_if_exist:NF
    \let\skip_if_exist:NF\cs_if_exist:NF
    \protected\long\def\int_new:N#1{\__kernel_chk_if_free_cs:N#1\cs:w newcount\cs_end:#1}
    \protected\long\def\dim_new:N#1{\__kernel_chk_if_free_cs:N#1\cs:w newdimen\cs_end:#1}
    \protected\long\def\skip_new:N#1{\__kernel_chk_if_free_cs:N#1\cs:w newskip\cs_end:#1}
    \cs_generate_variant:Nn\int_new:N{c}
    \cs_generate_variant:Nn\dim_new:N{c}
    \cs_generate_variant:Nn\skip_new:N{c}
    % Reserved identities from the pinned LaTeX format; allocation stays at
    % the format's existing high-water mark rather than reallocating these.
    \skipdef\c_zero_skip=14\relax\c_zero_skip=0sp\relax
    \skipdef\c_max_skip=15\relax\c_max_skip=1073741823sp\relax
    \skipdef\l_tmpa_skip=16\relax\skipdef\l_tmpb_skip=17\relax
    \skipdef\g_tmpa_skip=18\relax\skipdef\g_tmpb_skip=19\relax
    \protected\long\def\dim_zero:N#1{#1=\c_zero_skip}
    \protected\long\def\dim_gzero:N#1{\tex_global:D#1=\c_zero_skip}
    \cs_generate_variant:Nn\dim_zero:N{c}
    \cs_generate_variant:Nn\dim_gzero:N{c}
    \let\skip_zero:N\dim_zero:N
    \let\skip_gzero:N\dim_gzero:N
    \cs_generate_variant:Nn\skip_zero:N{c}
    \cs_generate_variant:Nn\skip_gzero:N{c}
    \protected\long\def\skip_zero_new:N#1{
      \skip_if_exist:NTF#1{\skip_zero:N#1}{\skip_new:N#1}}
    \protected\long\def\skip_gzero_new:N#1{
      \skip_if_exist:NTF#1{\skip_gzero:N#1}{\skip_new:N#1}}
    \cs_generate_variant:Nn\skip_zero_new:N{c}
    \cs_generate_variant:Nn\skip_gzero_new:N{c}
    \let\skip_if_exist_p:N\cs_if_exist_p:N
    \let\skip_if_exist:NT\cs_if_exist:NT
    \let\skip_if_exist:NF\cs_if_exist:NF
    \let\skip_if_exist:NTF\cs_if_exist:NTF
    \let\skip_if_exist_p:c\cs_if_exist_p:c
    \let\skip_if_exist:cT\cs_if_exist:cT
    \let\skip_if_exist:cF\cs_if_exist:cF
    \let\skip_if_exist:cTF\cs_if_exist:cTF
    \let\tex_glueexpr:D\glueexpr
    \protected\long\def\skip_set:Nn#1#2{#1=\tex_glueexpr:D#2\scan_stop:}
    \cs_generate_variant:Nn\skip_set:Nn{NV,c,cV}
    \let\bool_set_eq:NN\tl_set_eq:NN
    \let\bool_gset_eq:NN\tl_gset_eq:NN
    \let\seq_set_eq:NN\tl_set_eq:NN
    \cs_generate_variant:Nn\seq_set_eq:NN{Nc,cN,cc}
    \protected\long\def\prop_set_eq:NN#1#2{
      \cs_if_eq:NNF#1#2{\baren@templateflat#1\baren@templateflat#2\cs_set_eq:NN#1#2}}
    \cs_generate_variant:Nn\prop_set_eq:NN{Nc,cN,cc}
    \protected\long\def\prop_clear_new:N#1{
      \prop_if_exist:NTF#1{\prop_clear:N#1}{\prop_new:N#1}}
    \cs_generate_variant:Nn\prop_clear_new:N{c}
    \prg_set_protected_conditional:Npnn\prop_get:NnN#1#2#3{T,F,TF}{
      \__prop_get:NnnTF#1{#2}{\tl_set:Nn#3}\prg_return_true:\prg_return_false:}
    \prg_generate_conditional_variant:Nnn\prop_get:NnN{NV,Nv,Ne,c,cV,cv,ce,No,Nx,co,cx,cnc}{T,F,TF}
    \cs_generate_variant:Nn\prop_if_in:NnF{NV}
    \cs_generate_variant:Nn\keys_define:nn{ne}
    \cs_generate_variant:Nn\str_case:nn{Vn}
    \cs_generate_variant:Nn\str_case:nnF{Vn}
    \cs_generate_variant:Nn\str_if_eq:nnTF{no}
    \cs_generate_variant:Nn\tl_if_in:nnT{on}
    \cs_generate_variant:Nn\tl_put_right:Nn{NV}
    \cs_generate_variant:Nn\int_set:Nn{NV}
    \cs_generate_variant:Nn\int_gset:Nn{NV}
    \cs_generate_variant:Nn\dim_set:Nn{NV}
    \cs_generate_variant:Nn\dim_gset:Nn{NV}
    \cs_generate_variant:Nn\skip_set:Nn{NV}
    \cs_generate_variant:Nn\skip_gset:Nn{NV}
    \cs_generate_variant:Nn\msg_error:nnnn{nnVV,nnVn}
    \protected\long\def\regex_match:nnTF#1#2{\baren@templateregex{#1}{#2}}
    \cs_new_protected:Npn \__kernel_cs_parm_from_arg_count:nnF #1#2
      {
        \exp_args:Ne \__cs_parm_from_arg_count_test:nnF
          {
            \exp_after:wN \exp_not:n
            \if_case:w \int_eval:n {#2}
                 { }
            \or: { ##1 }
            \or: { ##1##2 }
            \or: { ##1##2##3 }
            \or: { ##1##2##3##4 }
            \or: { ##1##2##3##4##5 }
            \or: { ##1##2##3##4##5##6 }
            \or: { ##1##2##3##4##5##6##7 }
            \or: { ##1##2##3##4##5##6##7##8 }
            \or: { ##1##2##3##4##5##6##7##8##9 }
            \else: { \c_false_bool }
            \fi:
          }
          {#1}
      }
    \cs_new_protected:Npn \__cs_parm_from_arg_count_test:nnF #1#2
      {
        \if_meaning:w \c_false_bool #1
          \exp_after:wN \use_ii:nn
        \else:
          \exp_after:wN \use_i:nn
        \fi:
        { #2 {#1} }
      }
    \cs_new_protected:Npn \cs_generate_from_arg_count:NNnn #1#2#3#4
      {
        \__kernel_cs_parm_from_arg_count:nnF { \use:nnn #2 #1 } {#3}
          {
            \msg_error:nnee { kernel } { bad-number-of-arguments }
              { \token_to_str:N #1 } { \int_eval:n {#3} }
            \use_none:n
          }
          {#4}
      }
    \cs_new_protected:Npn \cs_generate_from_arg_count:cNnn
      { \exp_args:Nc \cs_generate_from_arg_count:NNnn }
    \cs_new_protected:Npn \cs_generate_from_arg_count:Ncnn
      { \exp_args:NNc \cs_generate_from_arg_count:NNnn }
    \prg_new_conditional:Npnn \tl_if_single:n #1 { p , T , F , TF }
      {
        \if:w \scan_stop: \exp_after:wN \__tl_if_single:nnw
            \__kernel_tl_to_str:w
              \exp_after:wN { \use_none:nn #1 ?? } \scan_stop: ? \s__tl_stop
          \prg_return_true:
        \else:
          \prg_return_false:
        \fi:
      }
    \cs_new:Npn \__tl_if_single:nnw #1#2#3 \s__tl_stop {#2}
    
    \cs_new:Npn\cs_if_exist_use:cTF#1{
      \if_cs_exist:w#1\cs_end:\__cs_if_exist_use_aux:w\fi:\use_iii:nnn{#1}}
    \cs_new:Npn\__cs_if_exist_use_aux:w\fi:\use_iii:nnn#1{
      \fi:\exp_after:wN\__cs_if_exist_use_aux:Nnn\cs:w#1\cs_end:}
    \cs_new:Npn\__cs_if_exist_use_aux:Nnn#1#2{
      \if_meaning:w#1\scan_stop:\exp_after:wN\use_iii:nnn\fi:\use_i:nn{#1#2}}
    \cs_new:Npn\cs_if_exist_use:cF#1{\cs_if_exist_use:cTF{#1}{}}
    \cs_new:Npn\cs_if_exist_use:cT#1#2{\cs_if_exist_use:cTF{#1}{#2}{}}
    \cs_new:Npn\cs_if_exist_use:c#1{\cs_if_exist_use:cTF{#1}{}{}}
    
    \let\clist_if_exist:NTF\cs_if_exist:NTF
    \cs_new:Npn\exp_args:Nf#1#2{\exp_after:wN#1\exp_after:wN{\exp:w\exp_end_continue_f:w#2}}
    \cs_new:Npn \int_case:nnTF #1
      {
        \exp:w
        \exp_args:Nf \__int_case:nnTF { \int_eval:n {#1} }
      }
    \cs_new:Npn \int_case:nnT #1#2#3
      {
        \exp:w
        \exp_args:Nf \__int_case:nnTF { \int_eval:n {#1} } {#2} {#3} { }
      }
    \cs_new:Npn \int_case:nnF #1#2
      {
        \exp:w
        \exp_args:Nf \__int_case:nnTF { \int_eval:n {#1} } {#2} { }
      }
    \cs_new:Npn \int_case:nn #1#2
      {
        \exp:w
        \exp_args:Nf \__int_case:nnTF { \int_eval:n {#1} } {#2} { } { }
      }
    \cs_new:Npn \__int_case:nnTF #1#2#3#4
      { \__int_case:nw {#1} #2 {#1} { } \s__int_mark {#3} \s__int_mark {#4} \s__int_stop }
    \cs_new:Npn \__int_case:nw #1#2#3
      {
        \int_compare:nNnTF {#1} = {#2}
          { \__int_case_end:nw {#3} }
          { \__int_case:nw {#1} }
      }
    \cs_new:Npn \__int_case_end:nw #1#2#3 \s__int_mark #4#5 \s__int_stop
      { \exp_end: #1 #4 }
    \cs_new:Npn \clist_count:N #1
      {
        \int_eval:n
          {
            0
            \clist_map_function:NN #1 \__clist_count:n
          }
      }
    \cs_generate_variant:Nn \clist_count:N { c }
    \cs_new:Npn \__clist_count:n #1 { + 1 }
    \cs_new:Npn \clist_use:Nnnn #1#2#3#4
      {
        \clist_if_exist:NTF #1
          {
            \int_case:nnF { \clist_count:N #1 }
              {
                { 0 } { }
                { 1 } { \exp_after:wN \__clist_use:wwn #1 , , { } }
                { 2 } { \exp_after:wN \__clist_use:wwn #1 , {#2} }
              }
              {
                \exp_after:wN \__clist_use:nwwwwnwn
                \exp_after:wN { \exp_after:wN } #1 ,
                \s__clist_mark , { \__clist_use:nwwwwnwn {#3} }
                \s__clist_mark , { \__clist_use:nwwn {#4} }
                \s__clist_stop { }
              }
          }
          {
            \msg_expandable_error:nnn
              { kernel } { bad-variable } {#1}
          }
      }
    \cs_generate_variant:Nn \clist_use:Nnnn { c }
    \cs_new:Npn \__clist_use:wwn #1 , #2 , #3 { \exp_not:n { #1 #3 #2 } }
    \cs_new:Npn \__clist_use:nwwwwnwn
        #1#2 , #3 , #4 , #5 \s__clist_mark , #6#7 \s__clist_stop #8
      { #6 {#3} , {#4} , #5 \s__clist_mark , {#6} #7 \s__clist_stop { #8 #1 #2 } }
    \cs_new:Npn \__clist_use:nwwn #1#2 , #3 \s__clist_stop #4
      { \exp_not:n { #4 #1 #2 } }
    \cs_new:Npn \clist_use:Nn #1#2
      { \clist_use:Nnnn #1 {#2} {#2} {#2} }
    \cs_generate_variant:Nn \clist_use:Nn { c }
    \cs_new_eq:NN \clist_use:N \tl_use:N
    \cs_generate_variant:Nn \clist_use:N { c }
    
    \let\tex_catcode:D\catcode
    \let\tex_globaldefs:D\globaldefs
    \let\tex_afterassignment:D\afterassignment
    \cs_new_protected:Npn\char_set_catcode:nn#1#2{\tex_catcode:D\int_eval:n{#1}=\int_eval:n{#2}\exp_stop_f:}
    \cs_new_protected:Npn\char_set_catcode_active:n#1{\char_set_catcode:nn{#1}{13}}
    \cs_new_protected:Npn\char_set_catcode_letter:N#1{\char_set_catcode:nn{`#1}{11}}
    \cs_new_protected:Npn\char_set_catcode_math_superscript:N#1{\char_set_catcode:nn{`#1}{7}}
    \cs_new_protected:Npn\char_set_catcode_other:N#1{\char_set_catcode:nn{`#1}{12}}
    \cs_new_protected:Npn\char_set_catcode_space:N#1{\char_set_catcode:nn{`#1}{10}}
    \cs_new:Npn\char_value_catcode:n#1{\tex_the:D\tex_catcode:D\int_eval:n{#1}\exp_stop_f:}
    \ExplSyntaxOff
    """#
}
