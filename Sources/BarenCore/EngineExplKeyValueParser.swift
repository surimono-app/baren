// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: the l3keyval portion of l3keys.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    func expandExplKeyValueError() throws {
        let module = try spellTokens(argument()), name = try spellTokens(argument())
        if module == "keyval" && name == "misplaced-equals-sign" {
            throw fail("Misplaced equals sign in key-value input")
        }
        if module == "keyval" && name == "blank-key-name" {
            throw fail("Blank key name in key-value input")
        }
        throw fail("Expandable message error is unsupported: " + module + "/" + name)
    }

    static let explKeyValueParserDefinitions = #"""
    \ExplSyntaxOn
    \let\tex_inputlineno:D\inputlineno
    \long\def\msg_line_context:{on~line~\tex_the:D\tex_inputlineno:D}
    \long\def\msg_expandable_error:nn#1#2{\baren@keyvalerror{#1}{#2}}
    \bool_new:N \l__kernel_keyval_allow_blank_keys_bool
    \group_begin:
      \cs_set_protected:Npn \__keyval_tmp:w #1#2
        {
          \cs_new:Npn \keyval_parse:nnn ##1 ##2 ##3
            {
              \__kernel_exp_not:w \tex_expanded:D
                {
                  {
                    \__keyval_loop_active:nnw {##1} {##2}
                      \s__keyval_mark ##3 #1 \s__keyval_tail #1
                  }
                }
            }
          \cs_new_eq:NN \keyval_parse:NNn \keyval_parse:nnn
          \cs_new:Npn \__keyval_loop_active:nnw ##1 ##2 ##3 #1
            {
              \__keyval_if_recursion_tail:w ##3
                \__keyval_end_loop_active:w \s__keyval_tail
              \__keyval_loop_other:nnw {##1} {##2} ##3 , \s__keyval_tail ,
            }
          \cs_new:Npn \__keyval_split_other:w ##1 = ##2 \s__keyval_mark ##3
            { ##3 ##1 \s__keyval_stop \s__keyval_mark ##2 }
          \cs_new:Npn \__keyval_split_active:w ##1 #2 ##2 \s__keyval_mark ##3
            { ##3 ##1 \s__keyval_stop \s__keyval_mark ##2 }
          \cs_new:Npn \__keyval_loop_other:nnw ##1 ##2 ##3 ,
            {
              \__keyval_if_recursion_tail:w ##3
                \__keyval_end_loop_other:w \s__keyval_tail
              \__keyval_split_active:w ##3 \s__keyval_nil
                \s__keyval_mark \__keyval_split_active_auxi:w
                #2 \s__keyval_mark \__keyval_clean_up_active:w
              {##1} {##2}
              \s__keyval_mark
            }
          \cs_new:Npn \__keyval_split_active_auxi:w ##1 \s__keyval_stop
            {
              \__keyval_split_other:w ##1 \s__keyval_nil
                \s__keyval_mark \__keyval_misplaced_equal_after_active_error:w
                = \s__keyval_mark \__keyval_split_active_auxii:w
            }
          \cs_new:Npn \__keyval_split_active_auxii:w
              ##1 \s__keyval_nil \s__keyval_mark \__keyval_misplaced_equal_after_active_error:w
              \s__keyval_stop \s__keyval_mark
              ##2 \s__keyval_nil #2 \s__keyval_mark \__keyval_clean_up_active:w
            { \__keyval_trim:nN {##1} \__keyval_split_active_auxiii:w ##2 \s__keyval_nil }
          \cs_new:Npn \__keyval_split_active_auxiii:w ##1 ##2 \s__keyval_nil
            {
              \__keyval_split_active:w ##2 \s__keyval_nil
                \s__keyval_mark \__keyval_misplaced_equal_in_split_error:w
                #2 \s__keyval_mark \__keyval_split_active_auxiv:w
                {##1}
            }
          \cs_new:Npn \__keyval_split_active_auxiv:w
              ##1 \s__keyval_nil \s__keyval_mark \__keyval_misplaced_equal_in_split_error:w
              \s__keyval_stop \s__keyval_mark
            {
              \__keyval_split_other:w ##1 \s__keyval_nil
                \s__keyval_mark \__keyval_misplaced_equal_in_split_error:w
                = \s__keyval_mark \__keyval_split_active_auxv:w
            }
          \cs_new:Npn \__keyval_split_active_auxv:w
              ##1 \s__keyval_nil \s__keyval_mark \__keyval_misplaced_equal_in_split_error:w
              \s__keyval_stop \s__keyval_mark
            { \__keyval_trim:nN { ##1 } \__keyval_pair:nnnn }
          \cs_new:Npn \__keyval_clean_up_active:w
              ##1 \s__keyval_nil \s__keyval_mark \__keyval_split_active_auxi:w \s__keyval_stop \s__keyval_mark
            {
              \__keyval_split_other:w ##1 \s__keyval_nil
                \s__keyval_mark \__keyval_split_other_auxi:w
                = \s__keyval_mark \__keyval_clean_up_other:w
            }
          \cs_new:Npn \__keyval_split_other_auxi:w ##1 \s__keyval_stop
            { \__keyval_trim:nN { ##1 } \__keyval_split_other_auxii:w }
          \cs_new:Npn \__keyval_split_other_auxii:w
              ##1 ##2 \s__keyval_nil = \s__keyval_mark \__keyval_clean_up_other:w
            {
              \__keyval_split_other:w ##2 \s__keyval_nil
                \s__keyval_mark \__keyval_misplaced_equal_in_split_error:w
                = \s__keyval_mark \__keyval_split_other_auxiii:w
                { ##1 }
            }
          \cs_new:Npn \__keyval_split_other_auxiii:w
              ##1 \s__keyval_nil \s__keyval_mark \__keyval_misplaced_equal_in_split_error:w
              \s__keyval_stop \s__keyval_mark
            { \__keyval_trim:nN { ##1 } \__keyval_pair:nnnn }
          \cs_new:Npn \__keyval_clean_up_other:w
              ##1 \s__keyval_nil \s__keyval_mark \__keyval_split_other_auxi:w \s__keyval_stop \s__keyval_mark
            {
              \__keyval_if_blank:w ##1 \s__keyval_nil \s__keyval_stop \__keyval_blank_true:w
                \s__keyval_mark \s__keyval_stop
                \__keyval_trim:nN { ##1 } \__keyval_key:nn
            }
          \cs_new:Npn \__keyval_misplaced_equal_after_active_error:w
              \s__keyval_mark ##1 \s__keyval_stop \s__keyval_mark ##2 \s__keyval_nil
              = \s__keyval_mark \__keyval_split_active_auxii:w
              \s__keyval_mark ##3 \s__keyval_nil
              #2 \s__keyval_mark \__keyval_clean_up_active:w
            {
              \msg_expandable_error:nn
                { keyval } { misplaced-equals-sign }
              \__keyval_loop_other:nnw
            }
          \cs_new:Npn \__keyval_misplaced_equal_in_split_error:w
              \s__keyval_mark ##1 \s__keyval_stop \s__keyval_mark ##2 \s__keyval_nil
              ##3 \s__keyval_mark ##4 ##5
            {
              \msg_expandable_error:nn
                { keyval } { misplaced-equals-sign }
              \__keyval_loop_other:nnw
            }
          \cs_new:Npn \__keyval_end_loop_other:w
              \s__keyval_tail
              \__keyval_split_active:w
              \s__keyval_mark \s__keyval_tail
              \s__keyval_nil \s__keyval_mark
              \__keyval_split_active_auxi:w
              #2 \s__keyval_mark \__keyval_clean_up_active:w
            { \__keyval_loop_active:nnw }
          \cs_new:Npn \__keyval_end_loop_active:w
              \s__keyval_tail
              \__keyval_loop_other:nnw ##1 \s__keyval_mark \s__keyval_tail , \s__keyval_tail ,
            { }
        }
      \catcode44=13\relax
      \catcode61=13\relax
      \__keyval_tmp:w , =
    \group_end:
    \cs_generate_variant:Nn \keyval_parse:NNn { NNV , NNv }
    \cs_generate_variant:Nn \keyval_parse:nnn { nnV , nnv }
    \group_begin:
      \cs_set_protected:Npn \__keyval_tmp:w #1#2
        {
          \cs_new:Npn \__keyval_pair:nnnn ##1 ##2 ##3 ##4
            {
              \__keyval_if_blank:w \s__keyval_mark ##2 \s__keyval_nil \s__keyval_stop \__keyval_blank_key_error:w
                \s__keyval_mark \s__keyval_stop
              #1
              \exp_not:n { ##4 {##2} {##1} }
              #2
              \__keyval_loop_other:nnw {##3} {##4}
            }
          \cs_new:Npn \__keyval_key:nn ##1 ##2
            {
              \__keyval_if_blank:w \s__keyval_mark ##1 \s__keyval_nil \s__keyval_stop \__keyval_blank_key_error:w
                \s__keyval_mark \s__keyval_stop
              #1
              \exp_not:n { ##2 {##1} }
              #2
              \__keyval_loop_other:nnw {##2}
            }
        }
      \__keyval_tmp:w { } { }
    \group_end:
    \cs_new:Npn \__keyval_if_empty:w #1 \s__keyval_mark \s__keyval_stop { }
    \cs_new:Npn \__keyval_if_blank:w \s__keyval_mark #1 { \__keyval_if_empty:w \s__keyval_mark }
    \cs_new:Npn \__keyval_if_recursion_tail:w \s__keyval_mark #1 \s__keyval_tail { }
    \cs_new:Npn \__keyval_blank_true:w \s__keyval_mark \s__keyval_stop \__keyval_trim:nN #1 \__keyval_key:nn
      { \__keyval_loop_other:nnw }
    \cs_new:Npn \__keyval_blank_key_error:w \s__keyval_mark \s__keyval_stop #1 \__keyval_loop_other:nnw
      {
        \bool_if:NTF \l__kernel_keyval_allow_blank_keys_bool
          { #1 }
          { \msg_expandable_error:nn { keyval } { blank-key-name } }
        \__keyval_loop_other:nnw
      }
    \msg_new:nnn { keyval } { misplaced-equals-sign }
      { Misplaced~'='~in~key-value~input~\msg_line_context: }
    \msg_new:nnn { keyval } { blank-key-name }
      { Blank~key~name~in~key-value~input~\msg_line_context: }
    \group_begin:
      \cs_set_protected:Npn \__keyval_tmp:w #1
        {
          \cs_new:Npn \__keyval_trim:nN ##1
            {
              \__keyval_trim_auxi:w
                ##1
                \s__keyval_nil
                \s__keyval_mark #1 { }
                \s__keyval_mark \__keyval_trim_auxii:w
                \__keyval_trim_auxiii:w
                #1 \s__keyval_nil
                \__keyval_trim_auxiv:w
            }
          \cs_new:Npn \__keyval_trim_auxi:w ##1 \s__keyval_mark #1 ##2 \s__keyval_mark ##3
            {
              ##3
              \__keyval_trim_auxi:w
              \s__keyval_mark
              ##2
              \s__keyval_mark #1 {##1}
            }
          \cs_new:Npn \__keyval_trim_auxii:w \__keyval_trim_auxi:w \s__keyval_mark \s__keyval_mark ##1
            {
              \__keyval_trim_auxiii:w
              ##1
            }
          \cs_new:Npn \__keyval_trim_auxiii:w ##1 #1 \s__keyval_nil ##2
            {
              ##2
              ##1 \s__keyval_nil
              \__keyval_trim_auxiii:w
            }
          \cs_new:Npn \__keyval_trim_auxiv:w
              \s__keyval_mark ##1 \s__keyval_nil
              \__keyval_trim_auxiii:w \s__keyval_nil \__keyval_trim_auxiii:w
              ##2
            { ##2 { ##1 } }
        }
      \__keyval_tmp:w { ~ }
    \group_end:
    \ExplSyntaxOff
    """#
}
