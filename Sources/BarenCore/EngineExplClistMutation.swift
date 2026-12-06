// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3clist and l3tl in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    private func clistItemNeedsBraces(_ item: [TeXToken]) -> Bool {
        if item.isEmpty || item.first?.symbol.category == 10 || item.last?.symbol.category == 10 { return true }
        if keyValue(item).count != item.count { return true }
        return splitKeys(item, on: ",", trim: false).count > 1
    }

    func expandExplClistSanitize() throws {
        let input = try argument()
        var result: [TeXToken] = []
        for field in splitKeys(input, on: ",") where !field.isEmpty {
            let item = keyValue(field)
            if !result.isEmpty { result.append(TeXToken(symbol: .character(",", 12), point: point)) }
            let protectedItem = clistItemNeedsBraces(item) ? braceKeyArgument(item) : item
            result += [controlToken("exp_not:n")] + braceKeyArgument(protectedItem)
            guard result.count <= 250_000 else { throw fail("Comma-list normalization exceeds token limit") }
        }
        try push(result)
    }

    func expandExplClistWrap() throws {
        let item = try argument()
        try push([controlToken(clistItemNeedsBraces(item) ? "use_i:nn" : "use_ii:nn")])
    }

    static let explClistMutationDefinitions = #"""
    \ExplSyntaxOn
    \let\c_empty_clist\c_empty_tl
    \let\l__clist_internal_clist\c_empty_tl
    \let\__clist_sanitize:n\baren@clistsanitize
    \let\__clist_if_wrap:nTF\baren@clistwrap
    % The clist spellings retain the original token-list conditional aliases.
    \prg_set_conditional:Npnn\tl_if_empty:N#1{p,T,F,TF}{
      \if_meaning:w#1\c_empty_tl\prg_return_true:\else:\prg_return_false:\fi:}
    \cs_generate_variant:Nn\tl_if_empty_p:N{c}
    \cs_generate_variant:Nn\tl_if_empty:NT{c}
    \cs_generate_variant:Nn\tl_if_empty:NF{c}
    \cs_generate_variant:Nn\tl_if_empty:NTF{c}
    \let\clist_if_empty_p:N\tl_if_empty_p:N
    \let\clist_if_empty:NT\tl_if_empty:NT
    \let\clist_if_empty:NF\tl_if_empty:NF
    \let\clist_if_empty:NTF\tl_if_empty:NTF
    \let\clist_if_empty_p:c\tl_if_empty_p:c
    \let\clist_if_empty:cT\tl_if_empty:cT
    \let\clist_if_empty:cF\tl_if_empty:cF
    \let\clist_if_empty:cTF\tl_if_empty:cTF
    \protected\long\def\clist_set:Nn#1#2{\__kernel_tl_set:Nx#1{\__clist_sanitize:n{#2}}}
    \protected\long\def\clist_gset:Nn#1#2{\__kernel_tl_gset:Nx#1{\__clist_sanitize:n{#2}}}
    \cs_generate_variant:Nn\clist_set:Nn{NV,Ne,c,cV,ce,No,Nx,co,cx}
    \cs_generate_variant:Nn\clist_gset:Nn{NV,Ne,c,cV,ce,No,Nx,co,cx}
    \protected\long\def\clist_concat:NNN{\__clist_concat:NNNN\__kernel_tl_set:Nx}
    \protected\long\def\clist_gconcat:NNN{\__clist_concat:NNNN\__kernel_tl_gset:Nx}
    \protected\long\def\__clist_concat:NNNN#1#2#3#4{
      #1#2{\exp_not:o#3\clist_if_empty:NF#3{\clist_if_empty:NF#4{,}}\exp_not:o#4}}
    \cs_generate_variant:Nn\clist_concat:NNN{ccc}
    \cs_generate_variant:Nn\clist_gconcat:NNN{ccc}
    \protected\long\def\clist_put_right:Nn{\__clist_put_right:NNNn\clist_concat:NNN\clist_set:Nn}
    \protected\long\def\clist_gput_right:Nn{\__clist_put_right:NNNn\clist_gconcat:NNN\clist_set:Nn}
    \protected\long\def\__clist_put_right:NNNn#1#2#3#4{#2\l__clist_internal_clist{#4}#1#3#3\l__clist_internal_clist}
    \protected\long\def\clist_put_left:Nn{\__clist_put_left:NNNn\clist_concat:NNN\clist_set:Nn}
    \protected\long\def\clist_gput_left:Nn{\__clist_put_left:NNNn\clist_gconcat:NNN\clist_set:Nn}
    \protected\long\def\__clist_put_left:NNNn#1#2#3#4{#2\l__clist_internal_clist{#4}#1#3\l__clist_internal_clist#3}
    \cs_generate_variant:Nn\clist_put_right:Nn{NV,Nv,Ne,c,cV,cv,ce,No,Nx,co,cx}
    \cs_generate_variant:Nn\clist_gput_right:Nn{NV,Nv,Ne,c,cV,cv,ce,No,Nx,co,cx}
    \cs_generate_variant:Nn\clist_put_left:Nn{NV,Nv,Ne,c,cV,cv,ce,No,Nx,co,cx}
    \cs_generate_variant:Nn\clist_gput_left:Nn{NV,Nv,Ne,c,cV,cv,ce,No,Nx,co,cx}
    \protected\long\def\__clist_tmp:w{}
    \long\def\__clist_use_none_delimit_by_s_stop:w#1\s__clist_stop{}
    \protected\long\def\clist_remove_all:Nn{\__clist_remove_all:NNNn\clist_set_from_seq:NN\__kernel_tl_set:Nx}
    \protected\long\def\clist_gremove_all:Nn{\__clist_remove_all:NNNn\clist_gset_from_seq:NN\__kernel_tl_gset:Nx}
    \protected\long\def\__clist_remove_all:NNNn#1#2#3#4{
      \__clist_if_wrap:nTF{#4}{\errmessage{Complex~comma-list~removal~is~unsupported}}{
        \cs_set:Npn\__clist_tmp:w##1,#4,{##1,\s__clist_mark,\__clist_use_none_delimit_by_s_stop:w,\__clist_remove_all:}
        #2#3{\exp_after:wN\__clist_remove_all:#3,\s__clist_mark,#4,\s__clist_stop}
        \clist_if_empty:NF#3{#2#3{\exp_args:No\exp_not:o{\exp_after:wN\use_none:n#3}}}}}
    \long\def\__clist_remove_all:{\exp_after:wN\__clist_remove_all:w\__clist_tmp:w,}
    \long\def\__clist_remove_all:w#1,\s__clist_mark,#2,{\exp_not:n{#1}}
    \cs_generate_variant:Nn\clist_remove_all:Nn{c,NV,cV,Ne,ce}
    \cs_generate_variant:Nn\clist_gremove_all:Nn{c,NV,cV,Ne,ce}
    \ExplSyntaxOff
    """#
}
