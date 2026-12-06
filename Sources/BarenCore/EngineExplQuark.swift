// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3quark.dtx, l3basics.dtx, and l3tl.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md for upstream sources and maintenance.
extension EngineJob {
    static let explQuarkDefinitions: String = {
        var definitions = #"""
        \ExplSyntaxOn
        \let\if_meaning:w\ifx
        \let\if_false:\iffalse
        \let\else:\else
        \let\fi:\fi
        \let\__kernel_tl_to_str:w\detokenize
        \let\cs_gset_nopar:Npn\gdef
        \let\cs_set_nopar:Npn\def

        \cs_generate_variant:Nn\tl_if_empty:nTF{o}
        \cs_generate_variant:Nn\tl_if_empty:nT{o}
        % Keep the delimiter definition as a real local assignment. In
        % particular, afterassignment runs before scan_new:N registers its name.
        \prg_new_protected_conditional:Npnn\tl_if_in:nn#1#2{T,F,TF}{
          \scan_stop:
          \if_false:{\fi:
          \cs_set:Npn\__tl_tmp:w##1#2{}
          \tl_if_empty:oTF{\__tl_tmp:w#1{}{}#2}
            {\prg_return_false:}{\prg_return_true:}
          \if_false:}\fi:}
        \cs_new_protected:Npn\tl_if_in:NnT{\exp_args:No\tl_if_in:nnT}
        \cs_new_protected:Npn\tl_if_in:NnF{\exp_args:No\tl_if_in:nnF}
        \cs_new_protected:Npn\tl_if_in:NnTF{\exp_args:No\tl_if_in:nnTF}

        \cs_new_protected:Npn\quark_new:N#1{
          \__kernel_chk_if_free_cs:N#1
          \cs_gset_nopar:Npn#1{#1}}
        \quark_new:N\q_nil
        \quark_new:N\q_mark
        \quark_new:N\q_no_value
        \quark_new:N\q_stop
        \quark_new:N\q_recursion_tail
        \quark_new:N\q_recursion_stop
        \quark_new:N\q__quark_nil

        \cs_new:Npn\use_none_delimit_by_q_nil:w#1\q_nil{}
        \cs_new:Npn\use_none_delimit_by_q_stop:w#1\q_stop{}
        \cs_new:Npn\use_none_delimit_by_q_recursion_stop:w#1\q_recursion_stop{}
        \cs_new:Npn\use_i_delimit_by_q_nil:nw#1#2\q_nil{#1}
        \cs_new:Npn\use_i_delimit_by_q_stop:nw#1#2\q_stop{#1}
        \cs_new:Npn\use_i_delimit_by_q_recursion_stop:nw#1#2\q_recursion_stop{#1}

        \cs_new:Npn\quark_if_recursion_tail_stop:N#1{
          \if_meaning:w\q_recursion_tail#1
            \exp_after:wN\use_none_delimit_by_q_recursion_stop:w
          \fi:}
        \cs_new:Npn\quark_if_recursion_tail_stop_do:Nn#1{
          \if_meaning:w\q_recursion_tail#1
            \exp_after:wN\use_i_delimit_by_q_recursion_stop:nw
          \else:
            \exp_after:wN\use_none:n
          \fi:}
        \cs_new:Npn\quark_if_recursion_tail_stop:n#1{
          \tl_if_empty:oTF
            {\__quark_if_recursion_tail:w{}#1{}?!\q_recursion_tail??!}
            {\use_none_delimit_by_q_recursion_stop:w}{}}
        \cs_new:Npn\quark_if_recursion_tail_stop_do:nn#1{
          \tl_if_empty:oTF
            {\__quark_if_recursion_tail:w{}#1{}?!\q_recursion_tail??!}
            {\use_i_delimit_by_q_recursion_stop:nw}{\use_none:n}}
        \cs_new:Npn\__quark_if_recursion_tail:w#1\q_recursion_tail#2?#3?!{#1#2}
        \cs_generate_variant:Nn\quark_if_recursion_tail_stop:n{o}
        \cs_generate_variant:Nn\quark_if_recursion_tail_stop_do:nn{o}
        \cs_new:Npn\quark_if_recursion_tail_break:NN#1#2{
          \if_meaning:w\q_recursion_tail#1\exp_after:wN#2\fi:}
        \cs_new:Npn\quark_if_recursion_tail_break:nN#1#2{
          \tl_if_empty:oT
            {\__quark_if_recursion_tail:w{}#1{}?!\q_recursion_tail??!}{#2}}

        \prg_new_conditional:Npnn\quark_if_nil:N#1{p,T,F,TF}{
          \if_meaning:w\q_nil#1
            \prg_return_true:\else:\prg_return_false:\fi:}
        \prg_new_conditional:Npnn\quark_if_no_value:N#1{p,T,F,TF}{
          \if_meaning:w\q_no_value#1
            \prg_return_true:\else:\prg_return_false:\fi:}
        \prg_generate_conditional_variant:Nnn\quark_if_no_value:N{c}{p,T,F,TF}
        \prg_new_conditional:Npnn\quark_if_nil:n#1{p,T,F,TF}{
          \__quark_if_empty_if:o{\__quark_if_nil:w{}#1{}?!\q_nil??!}
            \prg_return_true:\else:\prg_return_false:\fi:}
        \cs_new:Npn\__quark_if_nil:w#1\q_nil#2?#3?!{#1#2}
        \prg_new_conditional:Npnn\quark_if_no_value:n#1{p,T,F,TF}{
          \__quark_if_empty_if:o{\__quark_if_no_value:w{}#1{}?!\q_no_value??!}
            \prg_return_true:\else:\prg_return_false:\fi:}
        \cs_new:Npn\__quark_if_no_value:w#1\q_no_value#2?#3?!{#1#2}
        \prg_generate_conditional_variant:Nnn\quark_if_nil:n{V,o}{p,TF,T,F}
        \cs_new:Npn\__quark_if_empty_if:o#1{
          \exp_after:wN\if_meaning:w\exp_after:wN\q_nil
            \__kernel_tl_to_str:w\exp_after:wN{#1}\q_nil}

        \cs_new_protected:Npn\scan_new:N#1{
          \tl_if_in:NnTF\g__scan_marks_tl{#1}
            {\errmessage{Scan~mark~\string#1~already~defined}}
            {\tl_gput_right:Nn\g__scan_marks_tl{#1}\cs_new_eq:NN#1\scan_stop:}}
        \cs_new:Npn\use_none_delimit_by_s_stop:w#1\s_stop{}
        """#

        // These are token identities from the pinned LaTeX format. Their
        // presence prevents reuse of a kernel marker, including markers whose
        // surrounding modules are not implemented by Baren.
        let scanMarks = [
            "s_stop", "s__quark", "s__cs_mark", "s__cs_stop", "s__tl_act_stop",
            "s__tl_nil", "s__tl_mark", "s__tl_stop", "s__str_mark", "s__str_stop",
            "s__seq", "s__seq_mark", "s__seq_stop", "s__int_mark", "s__int_stop",
            "s__bool_mark", "s__bool_stop", "s__clist_mark", "s__clist_stop", "s__char_stop",
            "s__token_mark", "s__token_stop", "s__peek_mark", "s__peek_stop",
            "s__prop_mark", "s__prop_stop", "s__prop", "s__msg_mark", "s__msg_stop",
            "s__iow_mark", "s__iow_stop", "s__file_stop", "s__dim_mark", "s__dim_stop",
            "s__skip_stop", "s__keyval_nil", "s__keyval_mark", "s__keyval_stop", "s__keyval_tail",
            "s__keys_nil", "s__keys_mark", "s__keys_stop", "s__fp", "s__fp_expr_mark",
            "s__fp_expr_stop", "s__fp_mark", "s__fp_stop", "s__fp_invalid", "s__fp_underflow",
            "s__fp_overflow", "s__fp_division", "s__fp_exact", "s__fp_tuple", "s__fp_symbolic",
            "s__sort_mark", "s__sort_stop", "s__str", "s__tl", "s__color_stop", "s__color_mark",
            "s__pdf_stop", "s__text_stop", "s__text_recursion_tail", "s__text_recursion_stop",
            "s__expl_stop", "s__hook_mark", "s__template_mark", "s__template_stop"
        ]
        for name in scanMarks { definitions += "\n\\let\\" + name + "\\scan_stop:" }
        definitions += "\n\\cs_gset_nopar:Npn\\g__scan_marks_tl{"
            + scanMarks.map { "\\" + $0 + " " }.joined() + "}\n\\ExplSyntaxOff\n"
        return definitions
    }()
}
