// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3tl, l3msg and l3quark in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    // Use the TeX delimiter scanner for top-level matches. The temporary
    // macros and their assignments remain observable by the document.
    static let explTokenListReplacementDefinitions = #"""
    \ExplSyntaxOn
    \msg_new:nnn{kernel}{empty-search-pattern}{Empty~search~pattern.}
    \quark_new:N\q__tl_nil
    \quark_new:N\q__tl_mark
    \quark_new:N\q__tl_stop
    \prg_new_conditional:Npnn\__tl_quark_if_nil:n#1{TF}{
      \__quark_if_empty_if:o{\__tl_quark_if_nil:w{}#1{}?!\q__tl_nil??!}
        \prg_return_true:\else:\prg_return_false:\fi:}
    \cs_new:Npn\__tl_quark_if_nil:w#1\q__tl_nil#2?#3?!{#1#2}

    \cs_new_protected:Npn \tl_replace_once:Nnn
      { \__tl_replace:NnNNNnn \q__tl_mark ? \__tl_replace_wrap:w \__kernel_tl_set:Nx  }
    \cs_new_protected:Npn \tl_greplace_once:Nnn
      { \__tl_replace:NnNNNnn \q__tl_mark ? \__tl_replace_wrap:w \__kernel_tl_gset:Nx }
    \cs_new_protected:Npn \tl_replace_all:Nnn
      { \__tl_replace:NnNNNnn \q__tl_mark ? \__tl_replace_next:w \__kernel_tl_set:Nx  }
    \cs_new_protected:Npn \tl_greplace_all:Nnn
      { \__tl_replace:NnNNNnn \q__tl_mark ? \__tl_replace_next:w \__kernel_tl_gset:Nx }
    \cs_generate_variant:Nn \tl_replace_once:Nnn
      { NnV , Nne , NV , Ne , Nee , c , cnV , cne , cV , ce , cee }
    \cs_generate_variant:Nn \tl_replace_once:Nnn
      { Nx , Nnx , Nxx , cxn , cnx , cxx }
    \cs_generate_variant:Nn \tl_greplace_once:Nnn
      { NnV , Nne , NV , Ne , Nee , c , cnV , cne , cV , ce , cee }
    \cs_generate_variant:Nn \tl_greplace_once:Nnn
      { Nx , Nnx , Nxx , cxn , cnx , cxx }
    \cs_generate_variant:Nn \tl_replace_all:Nnn
      { NnV , Nne , NV , Ne , Nee , c , cnV , cne , cV , ce , cee }
    \cs_generate_variant:Nn \tl_replace_all:Nnn
      { Nx , Nnx , Nxx , cxn , cnx , cxx }
    \cs_generate_variant:Nn \tl_greplace_all:Nnn
      { NnV , Nne , NV , Ne , Nee , c , cnV , cne , cV , ce , cee }
    \cs_generate_variant:Nn \tl_greplace_all:Nnn
      { Nx , Nnx , Nxx , cxn , cnx , cxx }
    \cs_new_protected:Npn \__tl_replace:NnNNNnn #1#2#3#4#5#6#7
      {
        \tl_if_empty:nTF {#6}
          {
            \msg_error:nne { kernel } { empty-search-pattern }
              { \tl_to_str:n {#7} }
          }
          {
            \tl_if_in:onTF { #5 #6 } {#1}
              {
                \tl_if_in:nnTF {#6} {#1}
                  { \exp_args:Nc \__tl_replace:NnNNNnn {#2} {#2?} }
                  {
                    \__tl_quark_if_nil:nTF {#6}
                      { \__tl_replace_auxi:NnnNNNnn #5 {#1} { #1 \q__tl_stop } }
                      { \__tl_replace_auxi:NnnNNNnn #5 {#1} { #1 \q__tl_nil  } }
                  }
              }
              { \__tl_replace_auxii:nNNNnn {#1} }
              #3#4#5 {#6} {#7}
          }
      }
    \cs_new_protected:Npn \__tl_replace_auxi:NnnNNNnn #1#2#3
      {
        \tl_if_in:NnTF #1 { #2 #3 #3 }
          { \__tl_replace_auxi:NnnNNNnn #1 { #2 #3 } {#2} }
          { \__tl_replace_auxii:nNNNnn { #2 #3 #3 } }
      }
    \cs_new_protected:Npn \__tl_replace_auxii:nNNNnn #1#2#3#4#5#6
      {
        \group_align_safe_begin:
        \cs_set:Npn \__tl_replace_wrap:w ##1 #1 ##2
          { \__kernel_exp_not:w \exp_after:wN { \use_none:nn ##1 } ##2 }
        \cs_set:Npe \__tl_replace_next:w ##1 #5
          {
            \exp_not:N \__tl_replace_wrap:w ##1
            \exp_not:n { #1 }
            \exp_not:n { \exp_not:n {#6} }
            \exp_not:n { #2 { } { } }
          }
        #3 #4
          {
            \exp_after:wN \__tl_replace_next_aux:w
            #4
            #1
            {
              \if_false: { \fi: }
              \exp_after:wN \use_none:n \exp_after:wN { \if_false: } \fi:
            }
            #5
          }
        \group_align_safe_end:
      }
    \cs_new:Npn \__tl_replace_next_aux:w { \__tl_replace_next:w { } { } }
    \cs_new_eq:NN \__tl_replace_wrap:w ?
    \cs_new_eq:NN \__tl_replace_next:w ?

    \cs_new_protected:Npn \tl_remove_once:Nn #1#2
      { \tl_replace_once:Nnn #1 {#2} { } }
    \cs_new_protected:Npn \tl_gremove_once:Nn #1#2
      { \tl_greplace_once:Nnn #1 {#2} { } }
    \cs_generate_variant:Nn \tl_remove_once:Nn  { NV , Ne , c , cV , ce }
    \cs_generate_variant:Nn \tl_gremove_once:Nn { NV , Ne , c , cV , ce }
    \cs_new_protected:Npn \tl_remove_all:Nn #1#2
      { \tl_replace_all:Nnn #1 {#2} { } }
    \cs_new_protected:Npn \tl_gremove_all:Nn #1#2
      { \tl_greplace_all:Nnn #1 {#2} { } }
    \cs_generate_variant:Nn \tl_remove_all:Nn  { NV , Ne , c , cV , ce }
    \cs_generate_variant:Nn \tl_remove_all:Nn  { Nx , cx }
    \cs_generate_variant:Nn \tl_gremove_all:Nn { NV , Ne , c , cV , ce }
    \cs_generate_variant:Nn \tl_gremove_all:Nn { Nx , cx }
    \ExplSyntaxOff
    """#
}
