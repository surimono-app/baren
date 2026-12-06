// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3basics and l3prg in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explExistenceDefinitions: String = {
        var definitions = #"""
        \ExplSyntaxOn
        \let\if_cs_exist:N\tex_ifdefined:D
        \let\if_cs_exist:w\ifcsname
        \let\cs:w\csname
        \let\cs_end:\endcsname
        \let\if_meaning:w\tex_ifx:D
        \let\if_false:\iffalse
        \let\else:\tex_else:D
        \let\fi:\tex_fi:D
        \long\def\use_i:nnnn#1#2#3#4{#1}
        \long\def\__prg_p_true:w\fi:\c_false_bool{\fi:\c_true_bool}
        \long\def\__prg_T_true:w\fi:\use_none:n{\fi:\use:n}
        \long\def\__prg_F_true:w\fi:\use:n{\fi:\use_none:n}
        \long\def\__prg_TF_true:w\fi:\use_ii:nn{\fi:\use_i:nn}
        \long\def\__cs_if_exist_c_aux:w\fi:\use_none:n#1\if_false:{
          \fi:\exp_after:wN\if_meaning:w\cs:w#1\cs_end:\scan_stop:\else:}
        """#
        // The original generated variants are independent macro meanings.
        // A saved c predicate must not call a subsequently replaced N predicate
        // or create an absent control sequence just to inspect it.
        let prefixes = [
            ("N", #"\if_meaning:w#1\scan_stop:\use_i:nnnn\else:\fi:\if_cs_exist:N#1"#),
            ("c", #"\if_cs_exist:w#1\cs_end:\__cs_if_exist_c_aux:w\fi:\use_none:n{#1}\if_false:"#)
        ]
        for (argument, prefix) in prefixes {
            for (form, alternative) in [("p", "c_false_bool"), ("T", "use_none:n"), ("F", "use:n"), ("TF", "use_ii:nn")] {
                let name = form == "p" ? "cs_if_exist_p:" + argument : "cs_if_exist:" + argument + form
                definitions += "\n\\long\\def\\" + name + "#1{" + prefix
                    + "\\__prg_" + form + "_true:w\\fi:\\" + alternative + "}"
            }
        }
        // These aliases were already introduced by the minimal syntax format.
        // Replace them together, before later variable modules capture them.
        definitions += #"""

        \let\tl_if_exist:NF\cs_if_exist:NF
        \let\clist_if_exist:NF\cs_if_exist:NF
        \let\str_if_exist_p:N\cs_if_exist_p:N
        \let\str_if_exist:NT\cs_if_exist:NT
        \let\str_if_exist:NF\cs_if_exist:NF
        \let\str_if_exist:NTF\cs_if_exist:NTF
        \let\str_if_exist_p:c\cs_if_exist_p:c
        \let\str_if_exist:cT\cs_if_exist:cT
        \let\str_if_exist:cF\cs_if_exist:cF
        \let\str_if_exist:cTF\cs_if_exist:cTF
        \ExplSyntaxOff
        """#
        return definitions
    }()
}
