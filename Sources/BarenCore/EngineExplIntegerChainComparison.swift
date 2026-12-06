// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: chained comparisons in l3int.dtx, l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explIntegerChainComparisonDefinitions = #"""
    \ExplSyntaxOn
    \let\__int_to_roman:w\romannumeral
    \let\reverse_if:N\unless
    \long\def\__int_use_none_delimit_by_s_stop:w#1\s__int_stop{}
    \cs_new_protected:Npn \__int_compare_error:
      {
        \if_int_compare:w \c_zero_int \c_zero_int \fi:
        =
        \__int_compare_error:
      }
    \cs_new:Npn \__int_compare_error:Nw
        #1#2 \s__int_stop
      {
        { }
        \c_zero_int \fi:
        \msg_expandable_error:nnn
          { kernel } { unknown-comparison } {#1}
        \prg_return_false:
      }
    \prg_new_conditional:Npnn \int_compare:n #1 { p , T , F , TF }
      {
        \exp_after:wN \__int_compare:w
        \int_value:w \__int_eval:w #1 \__int_compare_error:
      }
    \cs_new:Npn \__int_compare:w #1 \__int_compare_error:
      {
        \exp_after:wN \if_false: \int_value:w
          \__int_compare:Nw #1 e { = nd_ } \s__int_stop
      }
    \cs_new:Npn \__int_compare:Nw #1#2 \s__int_stop
      {
        \exp_after:wN \__int_compare:NNw
          \__int_to_roman:w - 0 #2 \s__int_mark
        #1#2 \s__int_stop
      }
    \cs_new:Npn \__int_compare:NNw #1#2#3 \s__int_mark
      {
        \__kernel_exp_not:w
        \use:c
          {
            __int_compare_ \token_to_str:N #1
            \if_meaning:w = #2 =  \fi:
            :NNw
          }
          \__int_compare_error:Nw #1
      }
    \cs_new:cpn { __int_compare_end_=:NNw } #1#2#3 e #4 \s__int_stop
      {
        {#3} \exp_stop_f:
        \prg_return_false: \else: \prg_return_true: \fi:
      }
    \cs_new:Npn \__int_compare:nnN #1#2#3
      {
            {#2} \exp_stop_f:
          \prg_return_false: \exp_after:wN \__int_use_none_delimit_by_s_stop:w
        \fi:
        #1 #2 #3 \exp_after:wN \__int_compare:Nw \int_value:w \__int_eval:w
      }
    \cs_new:cpn { __int_compare_=:NNw } #1#2#3 =
      { \__int_compare:nnN { \reverse_if:N \if_int_compare:w } {#3} = }
    \cs_new:cpn { __int_compare_<:NNw } #1#2#3 <
      { \__int_compare:nnN { \reverse_if:N \if_int_compare:w } {#3} < }
    \cs_new:cpn { __int_compare_>:NNw } #1#2#3 >
      { \__int_compare:nnN { \reverse_if:N \if_int_compare:w } {#3} > }
    \cs_new:cpn { __int_compare_==:NNw } #1#2#3 ==
      { \__int_compare:nnN { \reverse_if:N \if_int_compare:w } {#3} = }
    \cs_new:cpn { __int_compare_!=:NNw } #1#2#3 !=
      { \__int_compare:nnN { \if_int_compare:w } {#3} = }
    \cs_new:cpn { __int_compare_<=:NNw } #1#2#3 <=
      { \__int_compare:nnN { \if_int_compare:w } {#3} > }
    \cs_new:cpn { __int_compare_>=:NNw } #1#2#3 >=
      { \__int_compare:nnN { \if_int_compare:w } {#3} < }
    \ExplSyntaxOff
    """#
}
