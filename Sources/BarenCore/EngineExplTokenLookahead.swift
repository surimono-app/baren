// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3token and l3names in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    // Use the real futurelet and assignment path. A successful removal
    // consumes just the matching token and leaves any arguments unread.
    // The l3peek scan marks are already installed with the other scan marks.
    static let explTokenLookaheadDefinitions = #"""
    \ExplSyntaxOn
    \cs_new_eq:NN \tex_futurelet:D \futurelet
    \cs_new_eq:NN \tex_if:D \if
    \cs_new_eq:NN \if_charcode:w \tex_if:D
    \cs_new_protected:Npn \char_set_catcode_math_toggle:N #1
      { \char_set_catcode:nn { `#1 } { 3 } }
    \cs_new_protected:Npn \char_set_catcode_alignment:N #1
      { \char_set_catcode:nn { `#1 } { 4 } }
    \cs_new_protected:Npn \char_set_catcode_math_subscript:N #1
      { \char_set_catcode:nn { `#1 } { 8 } }
    \group_begin:
      \__kernel_chk_if_free_cs:N \c_group_begin_token
      \tex_global:D \tex_let:D \c_group_begin_token {
      \__kernel_chk_if_free_cs:N \c_group_end_token
      \tex_global:D \tex_let:D \c_group_end_token }
      \char_set_catcode_math_toggle:N \*
      \cs_new_eq:NN \c_math_toggle_token *
      \char_set_catcode_alignment:N \*
      \cs_new_eq:NN \c_alignment_token *
      \cs_new_eq:NN \c_parameter_token #
      \cs_new_eq:NN \c_math_superscript_token ^
      \char_set_catcode_math_subscript:N \*
      \cs_new_eq:NN \c_math_subscript_token *
      \__kernel_chk_if_free_cs:N \c_space_token
      \use:n { \tex_global:D \tex_let:D \c_space_token = ~ } ~
    \group_end:
    \cs_new_eq:NN \l_peek_token ?
    \cs_new_eq:NN \g_peek_token ?
    \cs_new_eq:NN \l__peek_search_token ?
    \tl_new:N \l__peek_search_tl
    \cs_new:Npn \__peek_true:w  { }
    \cs_new:Npn \__peek_true_aux:w  { }
    \cs_new:Npn \__peek_false:w { }
    \cs_new:Npn \__peek_tmp:w { }
    \cs_new:Npn \__peek_use_none_delimit_by_s_stop:w #1 \s__peek_stop { }
    \cs_new_protected:Npn \peek_after:Nw
      { \tex_futurelet:D \l_peek_token }
    \cs_new_protected:Npn \peek_gafter:Nw
      { \tex_global:D \tex_futurelet:D \g_peek_token }
    \cs_new_protected:Npn \__peek_true_remove:w
      {
        \tex_afterassignment:D \__peek_true_aux:w
        \cs_set_eq:NN \__peek_tmp:w
      }
    \cs_new_protected:Npn \peek_remove_spaces:n #1
      {
        \cs_set:Npe \__peek_false:w { \exp_not:n {#1} }
        \group_align_safe_begin:
        \cs_set:Npn \__peek_true_aux:w { \peek_after:Nw \__peek_remove_spaces: }
        \__peek_true_aux:w
      }
    \cs_new_protected:Npn \__peek_remove_spaces:
      {
        \if_meaning:w \l_peek_token \c_space_token
          \exp_after:wN \__peek_true_remove:w
        \else:
          \group_align_safe_end:
          \exp_after:wN \__peek_false:w
        \fi:
      }
    \cs_new_protected:Npn \peek_remove_filler:n #1
      {
        \cs_set:Npn \__peek_true_aux:w { \__peek_remove_filler:w }
        \cs_set:Npe \__peek_false:w
          {
            \exp_not:N \group_align_safe_end:
            \exp_not:n {#1}
          }
        \group_align_safe_begin:
        \__peek_remove_filler:w
      }
    \cs_new_protected:Npn \__peek_remove_filler:w
      {
        \exp_after:wN \peek_after:Nw \exp_after:wN \__peek_remove_filler:
        \exp:w \exp_end_continue_f:w
      }
    \cs_new_protected:Npn \__peek_remove_filler:
      {
        \if_catcode:w \exp_not:N \l_peek_token \c_space_token
          \exp_after:wN \__peek_true_remove:w
        \else:
          \if_meaning:w \l_peek_token \scan_stop:
            \exp_after:wN \exp_after:wN \exp_after:wN
              \__peek_true_remove:w
          \else:
            \exp_after:wN \exp_after:wN \exp_after:wN
              \__peek_remove_filler_expand:w
          \fi:
        \fi:
      }
    \cs_new_protected:Npn \__peek_remove_filler_expand:w
      {
        \exp_after:wN \if_meaning:w \exp_not:N \l_peek_token \l_peek_token
          \exp_after:wN \__peek_false:w
        \else:
          \exp_after:wN \__peek_remove_filler:w
        \fi:
      }
    \cs_new_protected:Npn \__peek_token_generic_aux:NNNTF #1#2#3#4#5
      {
        \group_align_safe_begin:
        \cs_set_eq:NN \l__peek_search_token #3
        \tl_set:Nn \l__peek_search_tl {#3}
        \cs_set:Npe \__peek_true_aux:w
          {
            \exp_not:N \group_align_safe_end:
            \exp_not:n {#4}
          }
        \cs_set_eq:NN \__peek_true:w #1
        \cs_set:Npe \__peek_false:w
          {
            \exp_not:N \group_align_safe_end:
            \exp_not:n {#5}
          }
        \peek_after:Nw #2
      }
    \cs_new_protected:Npn \__peek_token_generic:NNTF
      { \__peek_token_generic_aux:NNNTF \__peek_true_aux:w }
    \cs_new_protected:Npn \__peek_token_generic:NNT #1#2#3
      { \__peek_token_generic:NNTF #1 #2 {#3} { } }
    \cs_new_protected:Npn \__peek_token_generic:NNF #1#2#3
      { \__peek_token_generic:NNTF #1 #2 { } {#3} }
    \cs_new_protected:Npn \__peek_token_remove_generic:NNTF
      { \__peek_token_generic_aux:NNNTF \__peek_true_remove:w }
    \cs_new_protected:Npn \__peek_token_remove_generic:NNT #1#2#3
      { \__peek_token_remove_generic:NNTF #1 #2 {#3} { } }
    \cs_new_protected:Npn \__peek_token_remove_generic:NNF #1#2#3
      { \__peek_token_remove_generic:NNTF #1 #2 { } {#3} }
    \cs_new:Npn \__peek_execute_branches_meaning:
      {
        \if_meaning:w \l_peek_token \l__peek_search_token
          \exp_after:wN \__peek_true:w
        \else:
          \exp_after:wN \__peek_false:w
        \fi:
      }
    \cs_new:Npn \__peek_execute_branches_catcode:
      { \if_catcode:w \__peek_execute_branches_catcode_aux: }
    \cs_new:Npn \__peek_execute_branches_charcode:
      { \if_charcode:w \__peek_execute_branches_catcode_aux: }
    \cs_new:Npn \__peek_execute_branches_catcode_aux:
      {
            \if_catcode:w \exp_not:N \l_peek_token \scan_stop:
              \exp_after:wN \exp_after:wN
              \exp_after:wN \__peek_execute_branches_catcode_auxii:N
              \exp_after:wN \exp_not:N
            \else:
              \exp_after:wN \__peek_execute_branches_catcode_auxiii:
            \fi:
      }
    \cs_new:Npn \__peek_execute_branches_catcode_auxii:N #1
      {
            \exp_not:N #1
            \exp_after:wN \exp_not:N \l__peek_search_tl
          \exp_after:wN \__peek_true:w
        \else:
          \exp_after:wN \__peek_false:w
        \fi:
        #1
      }
    \cs_new:Npn \__peek_execute_branches_catcode_auxiii:
      {
            \exp_not:N \l_peek_token
            \exp_after:wN \exp_not:N \l__peek_search_tl
          \exp_after:wN \__peek_true:w
        \else:
          \exp_after:wN \__peek_false:w
        \fi:
      }
    \tl_map_inline:nn { { catcode } { charcode } { meaning } }
      {
        \tl_map_inline:nn { { } { _remove } }
          {
            \tl_map_inline:nn { { TF } { T } { F } }
              {
                \cs_new_protected:cpe { peek_ #1 ##1 :N ####1 }
                  {
                    \exp_not:c { __peek_token ##1 _generic:NN ####1 }
                    \exp_not:c { __peek_execute_branches_ #1 : }
                  }
              }
          }
      }
    \cs_new_eq:NN \if_int_odd:w \ifodd
    \group_begin:
      \cs_set_protected:Npn \__peek_tmp:w #1 \s__peek_stop
        {
          \cs_new_protected:Npn \__peek_execute_branches_N_type:
            {
              \if_int_odd:w
                  \if_catcode:w \exp_not:N \l_peek_token {   \c_zero_int \fi:
                  \if_catcode:w \exp_not:N \l_peek_token }   \c_zero_int \fi:
                  \if_meaning:w \l_peek_token \c_space_token \c_zero_int \fi:
                  \c_one_int
                \exp_after:wN \__peek_N_type:w
                  \token_to_meaning:N \l_peek_token
                  \s__peek_mark \__peek_N_type_aux:nnw
                  #1 \s__peek_mark \__peek_use_none_delimit_by_s_stop:w
                  \s__peek_stop
                \exp_after:wN \__peek_true:w
              \else:
                \exp_after:wN \__peek_false:w
              \fi:
            }
          \cs_new_protected:Npn \__peek_N_type:w ##1 #1 ##2 \s__peek_mark ##3
            { ##3 {##1} {##2} }
        }
      \exp_after:wN \__peek_tmp:w \tl_to_str:n { outer } \s__peek_stop
    \group_end:
    \cs_new_protected:Npn \__peek_N_type_aux:nnw #1 #2 #3 \fi:
      {
        \fi:
        \tl_if_in:noTF {#1} { \tl_to_str:n {ma} }
          { \__peek_true:w }
          { \tl_if_empty:nTF {#2} { \__peek_true:w } { \__peek_false:w } }
      }
    \cs_new_protected:Npn \peek_N_type:TF
      {
        \__peek_token_generic:NNTF
          \__peek_execute_branches_N_type: \scan_stop:
      }
    \cs_new_protected:Npn \peek_N_type:T
      { \__peek_token_generic:NNT \__peek_execute_branches_N_type: \scan_stop: }
    \cs_new_protected:Npn \peek_N_type:F
      { \__peek_token_generic:NNF \__peek_execute_branches_N_type: \scan_stop: }
    \ExplSyntaxOff
    """#
}
