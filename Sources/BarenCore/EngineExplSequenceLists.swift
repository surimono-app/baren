// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3tl, l3clist and l3seq in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    // Trim before unbracing so that protected spaces and empty items survive.
    static let explSequenceListDefinitions = #"""
    \ExplSyntaxOn
    \cs_new:Npn \tl_trim_spaces_apply:nN #1#2
      { \exp_args:Ne #2 { \tl_trim_spaces:n {#1} } }
    \cs_generate_variant:Nn \tl_trim_spaces_apply:nN { o }
    \cs_new_protected:Npn \seq_set_from_clist:NN #1#2
      {
        \__kernel_tl_set:Nx #1
          { \s__seq \clist_map_function:NN #2 \__seq_wrap_item:n }
      }
    \cs_new_protected:Npn \seq_set_from_clist:Nn #1#2
      {
        \__kernel_tl_set:Nx #1
          { \s__seq \clist_map_function:nN {#2} \__seq_wrap_item:n }
      }
    \cs_new_protected:Npn \seq_gset_from_clist:NN #1#2
      {
        \__kernel_tl_gset:Nx #1
          { \s__seq \clist_map_function:NN #2 \__seq_wrap_item:n }
      }
    \cs_new_protected:Npn \seq_gset_from_clist:Nn #1#2
      {
        \__kernel_tl_gset:Nx #1
          { \s__seq \clist_map_function:nN {#2} \__seq_wrap_item:n }
      }
    \cs_generate_variant:Nn \seq_set_from_clist:NN  {     Nc }
    \cs_generate_variant:Nn \seq_set_from_clist:NN  { c , cc }
    \cs_generate_variant:Nn \seq_set_from_clist:Nn  { c      }
    \cs_generate_variant:Nn \seq_gset_from_clist:NN {     Nc }
    \cs_generate_variant:Nn \seq_gset_from_clist:NN { c , cc }
    \cs_generate_variant:Nn \seq_gset_from_clist:Nn { c      }
    \cs_new:Npn \__seq_wrap_item:n #1 { \exp_not:n { \__seq_item:n {#1} } }
    \cs_new:Npn \__clist_trim_next:w #1 ,
      {
        \tl_if_empty:oTF { \use_none:nn #1 ? }
          { \__clist_trim_next:w \prg_do_nothing: }
          { \tl_trim_spaces_apply:oN {#1} \exp_end: }
      }
    \cs_new:Npn \clist_map_function:nN #1#2
      {
        \exp_after:wN \__clist_map_function_n:Nn \exp_after:wN #2
        \exp:w \__clist_trim_next:w \prg_do_nothing: #1 ,
          \s__clist_stop \clist_map_break: ,
        \prg_break_point:Nn \clist_map_break: { }
      }
    \cs_generate_variant:Nn \clist_map_function:nN { e }
    \cs_new:Npn \__clist_map_function_n:Nn #1 #2
      {
        \__clist_use_none_delimit_by_s_stop:w #2 \s__clist_stop
        \__clist_map_unbrace:wn #2 , #1
        \exp_after:wN \__clist_map_function_n:Nn \exp_after:wN #1
        \exp:w \__clist_trim_next:w \prg_do_nothing:
      }
    \cs_new:Npn \__clist_map_unbrace:wn #1, #2 { #2 {#1} }
    \ExplSyntaxOff
    """#
}
