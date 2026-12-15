// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3tl, l3prg and l3basics in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    // Keep the sentinel and break point on the TeX input stack. An expandable
    // callback can end this traversal without consuming a surrounding map.
    static let explTokenListMappingDefinitions = #"""
    \ExplSyntaxOn
    \long\def\tl_map_break:{\prg_map_break:Nn\tl_map_break:{}}
    \long\def\tl_map_break:n{\prg_map_break:Nn\tl_map_break:}
    \long\def\tl_map_function:nN#1#2{
      \__tl_map_function:Nnnnnnnnn#2#1
        \s__tl_stop\s__tl_stop\s__tl_stop\s__tl_stop
        \s__tl_stop\s__tl_stop\s__tl_stop\s__tl_stop
      \prg_break_point:Nn\tl_map_break:{}}
    \long\def\tl_map_function:NN{\exp_args:No\tl_map_function:nN}
    \cs_generate_variant:Nn\tl_map_function:NN{c}
    \long\def\__tl_map_function:Nnnnnnnnn#1#2#3#4#5#6#7#8#9{
      \__tl_use_none_delimit_by_s_stop:w#9\__tl_map_function_end:w\s__tl_stop
      #1{#2}#1{#3}#1{#4}#1{#5}#1{#6}#1{#7}#1{#8}#1{#9}
      \__tl_map_function:Nnnnnnnnn#1}
    \long\def\__tl_map_function_end:w\s__tl_stop#1#2{
      \__tl_use_none_delimit_by_s_stop:w#2\tl_map_break:\s__tl_stop
      #1{#2}\__tl_map_function_end:w\s__tl_stop}
    \long\def\__tl_use_none_delimit_by_s_stop:w#1\s__tl_stop{}

    \long\def\tl_count:n#1{\int_eval:n{0\tl_map_function:nN{#1}\__tl_count:n}}
    \long\def\tl_count:N#1{\int_eval:n{0\tl_map_function:NN#1\__tl_count:n}}
    \long\def\__tl_count:n#1{+1}
    \cs_generate_variant:Nn\tl_count:n{V,v,e,o}
    \cs_generate_variant:Nn\tl_count:N{c}

    \protected\def\cs_gset_protected:cpn{\exp_args:Nc\cs_gset_protected:Npn}
    \protected\long\def\tl_map_inline:nn#1#2{
      \int_gincr:N\g__kernel_prg_map_int
      \cs_gset_protected:cpn{__tl_map_\int_use:N\g__kernel_prg_map_int :w}##1{#2}
      \exp_args:Nc\__tl_map_function:Nnnnnnnnn
        {__tl_map_\int_use:N\g__kernel_prg_map_int :w}#1
        \s__tl_stop\s__tl_stop\s__tl_stop\s__tl_stop
        \s__tl_stop\s__tl_stop\s__tl_stop\s__tl_stop
      \prg_break_point:Nn\tl_map_break:{\int_gdecr:N\g__kernel_prg_map_int}}
    \protected\long\def\tl_map_inline:Nn{\exp_args:No\tl_map_inline:nn}
    \cs_generate_variant:Nn\tl_map_inline:Nn{c}

    % Protect the result against further expansion in an edef. The tail
    % definition captures the first expansion of the blank test at load time.
    \long\def\tl_head:n#1{
      \__kernel_exp_not:w\tex_expanded:D{{\if_false:{\fi:\__tl_head_aux:n#1{}}}}}
    \long\def\__tl_head_aux:n#1{
      \__kernel_exp_not:w{#1}
      \exp_after:wN\use_none:n\exp_after:wN{\if_false:}\fi:}
    \cs_generate_variant:Nn\tl_head:n{V,v,f}
    \long\def\tl_head:N{\exp_args:No\tl_head:n}
    \exp_args:Nno\use:n{\cs_new:Npn\tl_tail:n#1}{
      \exp_after:wN\__kernel_exp_not:w
        \tl_if_blank:nTF{#1}{{}}{\exp_after:wN{\use_none:n#1}}}
    \cs_generate_variant:Nn\tl_tail:n{V,v,f}
    \long\def\tl_tail:N{\exp_args:No\tl_tail:n}
    \ExplSyntaxOff
    """#

    // A file-hook observer may select a field of each saved four-tuple.
    // l3tl counts brace groups as one item and returns the item unexpanded.
    static let explTokenListItemDefinitions = #"""
    \ExplSyntaxOn
    % The public recursion tail can itself occur in the input list.
    \quark_new:N\q__tl_recursion_tail
    \long\def\__tl_quark_recursion_tail:w#1\q__tl_recursion_tail#2?#3?!{#1#2}
    \long\def\__tl_if_recursion_tail_break:nN#1#2{
      \tl_if_empty:oT{\__tl_quark_recursion_tail:w{}#1{}?!\q__tl_recursion_tail??!}{#2}}
    \long\def\tl_item:nn#1#2{
      \exp_args:Nf\__tl_item:nn
        {\exp_args:Nf\__tl_item_aux:nn{\int_eval:n{#2}}{#1}}
      #1\q__tl_recursion_tail\prg_break_point:}
    \long\def\__tl_item_aux:nn#1#2{
      \int_compare:nNnTF{#1}<0{\int_eval:n{\tl_count:n{#2}+1+#1}}{#1}}
    \long\def\__tl_item:nn#1#2{
      \__tl_if_recursion_tail_break:nN{#2}\prg_break:
      \int_compare:nNnTF{#1}=1
        {\prg_break:n{\exp_not:n{#2}}}
        {\exp_args:Nf\__tl_item:nn{\int_eval:n{#1-1}}}}
    \long\def\tl_item:Nn{\exp_args:No\tl_item:nn}
    \cs_generate_variant:Nn\tl_item:Nn{c}
    \ExplSyntaxOff
    """#
}
