// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3basics.dtx and l3msg.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explNonLongFunctionDefinitions: String = {
        // Split the string form of the name at a category-12 colon. Keep the
        // builder local so the scratch command regains its previous meaning.
        var definitions = #"""
        \ExplSyntaxOn
        \begingroup
        \cs_set_protected:Npn \__cs_tmp:w #1 {
          \cs_gset:Npn \cs_split_function:N ##1 {
            \exp_after:wN \exp_after:wN \exp_after:wN
            \__cs_split_function_auxi:w \cs_to_str:N ##1 \s__cs_mark \c_true_bool
              #1 \s__cs_mark \c_false_bool \s__cs_stop }
          \cs_gset:Npn \__cs_split_function_auxi:w ##1 #1 ##2 \s__cs_mark ##3##4 \s__cs_stop
            { \__cs_split_function_auxii:w ##1 \s__cs_mark \s__cs_stop {##2} ##3 }
          \cs_gset:Npn \__cs_split_function_auxii:w ##1 \s__cs_mark ##2 \s__cs_stop { {##1} } }
        \exp_after:wN \__cs_tmp:w \token_to_str:N :
        \endgroup
        \cs_new_protected:Npn \__cs_generate_from_signature:NNn #1#2 {
          \use:e { \__cs_generate_from_signature:nnNNNn \cs_split_function:N #2 } #1 #2 }
        \cs_new_protected:Npn \__cs_generate_from_signature:nnNNNn #1#2#3#4#5#6 {
          \bool_if:NTF #3 {
            \cs_set_nopar:Npx \__cs_tmp:w
              { \tl_map_function:nN {#2} \__cs_generate_from_signature:n }
            \tl_if_empty:oF \__cs_tmp:w {
              \msg_error:nneee {kernel}{non-base-function}
                { \token_to_str:N #5 } {#2} { \__cs_tmp:w } }
            \cs_generate_from_arg_count:NNnn #5 #4 { \tl_count:n {#2} } {#6}
          }{ \msg_error:nne {kernel}{missing-colon}{ \token_to_str:N #5 } } }
        \cs_new:Npn \__cs_generate_from_signature:n #1
          { \if:w n #1 \else: \if:w N #1 \else:
            \if:w T #1 \else: \if:w F #1 \else: #1 \fi: \fi: \fi: \fi: }
        \msg_new:nnn {kernel}{non-base-function} {Function~'#1'~is~not~a~base~function}
        \msg_new:nnn {kernel}{missing-colon} {Function~'#1'~contains~no~':'.}
        \let\tex_gdef:D\gdef
        \let\cs_gset_nopar:Npx\tex_xdef:D
        \cs_new_protected:Npn \cs_set_protected_nopar:Npn { \tex_protected:D \tex_def:D }
        \cs_new_protected:Npn \cs_gset_protected_nopar:Npn { \tex_protected:D \tex_gdef:D }
        \cs_new_protected:Npn \cs_set_protected_nopar:Npe { \tex_protected:D \tex_edef:D }
        \cs_new_protected:Npn \cs_gset_protected_nopar:Npe { \tex_protected:D \tex_xdef:D }
        \let\cs_set_protected_nopar:Npx\cs_set_protected_nopar:Npe
        \let\cs_gset_protected_nopar:Npx\cs_gset_protected_nopar:Npe
        """#
        // Only the resulting function rejects paragraph arguments. The
        // signature helper must accept a paragraph in its replacement text.
        // Its scratch assignment precedes the target assignment, so a pending
        // afterassignment hook can still change the setter or error handler.
        for kind in ["nopar", "protected_nopar"] {
            for mode in ["n", "e", "x"] {
                definitions += "\n" + #"\protected\long\def\cs_new_\#(kind):Np\#(mode)#1{\__kernel_chk_if_free_cs:N#1\cs_gset_\#(kind):Np\#(mode)#1}"#
                for operation in ["set", "gset", "new"] {
                    let name = "cs_\(operation)_\(kind)"
                    // Template keys already install the cpe variant of this setter.
                    if name != "cs_set_nopar" || mode != "e" {
                        definitions += "\n" + #"\protected\def\\#(name):cp\#(mode){\exp_args:Nc\\#(name):Np\#(mode)}"#
                    }
                    definitions += "\n" + #"\protected\long\def\\#(name):N\#(mode){\__cs_generate_from_signature:NNn\\#(name):Np\#(mode)}"#
                    definitions += "\n" + #"\protected\long\def\\#(name):c\#(mode){\exp_args:Nc\\#(name):N\#(mode)}"#
                }
            }
        }
        return definitions + "\n\\ExplSyntaxOff"
    }()
}
