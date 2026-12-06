// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3basics.dtx, l3token.dtx, and l3msg.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explCSFreeCheckDefinitions = #"""
    \ExplSyntaxOn
    \let\token_to_str:N\string
    \let\token_to_meaning:N\meaning
    \protected\long\def\__kernel_chk_if_free_cs:N#1{
      \cs_if_free:NF#1{
        \msg_error:nnee{kernel}{command-already-defined}
          {\token_to_str:N#1}{\token_to_meaning:N#1}}}
    \protected\long\def\__kernel_chk_if_free_cs:c{
      \exp_args:Nc\__kernel_chk_if_free_cs:N}
    % Keep the established diagnostic wording while retaining the current
    % message definition and handler as the original extension points.
    \msg_new:nnn{kernel}{command-already-defined}
      {Control~sequence~already~defined:~#1}
    \ExplSyntaxOff
    """#
}
