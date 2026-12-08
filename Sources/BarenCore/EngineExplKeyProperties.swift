// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3keys, l3prg and l3legacy in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md for original sources and maintenance.
extension EngineJob {
    static let explKeyPropertyDefinitions = #"""
    \ExplSyntaxOn
    \let\bool_if_exist_p:N\cs_if_exist_p:N
    \let\bool_if_exist:NT\cs_if_exist:NT
    \let\bool_if_exist:NF\cs_if_exist:NF
    \let\bool_if_exist:NTF\cs_if_exist:NTF
    \let\bool_if_exist_p:c\cs_if_exist_p:c
    \let\bool_if_exist:cT\cs_if_exist:cT
    \let\bool_if_exist:cF\cs_if_exist:cF
    \let\bool_if_exist:cTF\cs_if_exist:cTF
    \cs_generate_variant:Nn\cs_set_eq:NN{cN}
    \cs_generate_variant:Nn\cs_gset_eq:NN{cN}
    \protected\long\def\legacy_if_set_true:n#1{\cs_set_eq:cN{if#1}\if_true:}
    \protected\long\def\legacy_if_set_false:n#1{\cs_set_eq:cN{if#1}\if_false:}
    \protected\long\def\legacy_if_gset_true:n#1{\cs_gset_eq:cN{if#1}\if_true:}
    \protected\long\def\legacy_if_gset_false:n#1{\cs_gset_eq:cN{if#1}\if_false:}
    \cs_new_protected:Npn \__keys_cs_set:NNpn #1#2#3#
      {
        \cs_set_protected:cpe { \c__keys_code_root_str \l_keys_path_str } ##1
          {
            \__keys_precompile:n
              { #1 \exp_not:N #2 \exp_not:n {#3} {##1} }
          }
        \use_none:n
      }
    \cs_generate_variant:Nn \__keys_cs_set:NNpn { Nc }
    \ExplSyntaxOff
    """#
}
