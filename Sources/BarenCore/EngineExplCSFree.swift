// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3basics and l3prg in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explCSFreeDefinitions: String = {
        var definitions = #"""
        \ExplSyntaxOn
        \let\if_cs_exist:N\tex_ifdefined:D
        \let\if_cs_exist:w\ifcsname
        \let\cs:w\csname
        \let\cs_end:\endcsname
        \let\if_true:\iftrue
        \long\def\__prg_p_true:w\fi:\c_false_bool{\fi:\c_true_bool}
        \long\def\__prg_T_true:w\fi:\use_none:n{\fi:\use:n}
        \long\def\__prg_F_true:w\fi:\use:n{\fi:\use_none:n}
        \long\def\__prg_TF_true:w\fi:\use_ii:nn{\fi:\use_i:nn}
        \long\def\__cs_if_free_c_aux:w\fi:\use_none:n#1\if_true:{
          \fi:\exp_after:wN\if_meaning:w\cs:w#1\cs_end:\scan_stop:}
        """#
        // The upstream generator optimizes these return sequences. The N
        // undefined path relies on the resulting delimiter structure.
        let prefixes = [
            ("N", #"\if_cs_exist:N#1\else:\use_none:nnnn\fi:\if_meaning:w#1\scan_stop:"#),
            ("c", #"\if_cs_exist:w#1\cs_end:\__cs_if_free_c_aux:w\fi:\use_none:n{#1}\if_true:"#)
        ]
        for (argument, prefix) in prefixes {
            for (form, alternative) in [("p", "c_false_bool"), ("T", "use_none:n"), ("F", "use:n"), ("TF", "use_ii:nn")] {
                let name = form == "p" ? "cs_if_free_p:" + argument : "cs_if_free:" + argument + form
                definitions += "\n\\long\\def\\" + name + "#1{" + prefix
                    + "\\__prg_" + form + "_true:w\\fi:\\" + alternative + "}"
            }
        }
        return definitions + "\n\\ExplSyntaxOff\n"
    }()
}
