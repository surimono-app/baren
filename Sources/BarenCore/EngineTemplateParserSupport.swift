// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original membership and map definitions: l3clist.dtx in l3kernel 2025-01-18.
// The token replacement adapter intentionally supports only template colon
// normalization; other patterns and pending assignment hooks are diagnosed.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    func normalizeTemplateColons() throws {
        let target = try nonspace("token-list replacement destination")
        let search = try argument(), replacement = try argument()
        guard search.map(\.symbol) == [.character(":", 11)],
              replacement.map(\.symbol) == [.character(":", 12)] else {
            throw fail("Token-list replacement is unsupported outside template colon normalization")
        }
        guard afterAssignmentToken == nil else {
            throw fail("Template colon replacement with a pending assignment hook is unsupported")
        }
        var level = 0
        let contents = try explVariableValue(target).map { token -> TeXToken in
            if token.symbol.category == 1 { level += 1 }
            if token.symbol.category == 2 { level -= 1 }
            if level == 0 && token.symbol == .character(":", 11) {
                return TeXToken(symbol: .character(":", 12), point: token.point)
            }
            return token
        }
        try push([controlToken("__kernel_tl_set:Nx"), target]
            + braceKeyArgument([controlToken("exp_not:n")] + braceKeyArgument(contents)))
    }

    static let templateParserSupportDefinitions = #"""
    \ExplSyntaxOn
    \prg_generate_conditional_variant:Nnn\tl_if_in:nn{V,VV,o,oo,nV,no}{T,F,TF}
    \protected\long\def\tl_replace_all:Nnn#1#2#3{\baren@templatecolon#1{#2}{#3}}
    \long\def\clist_map_break:{\prg_map_break:Nn\clist_map_break:{}}
    \long\def\clist_map_break:n{\prg_map_break:Nn\clist_map_break:}
    \prg_new_protected_conditional:Npnn \clist_if_in:Nn #1#2 { T  , F , TF }
      {
        \exp_args:No \__clist_if_in_return:nnN #1 {#2} #1
      }
    \prg_new_protected_conditional:Npnn \clist_if_in:nn #1#2 { T  , F , TF }
      {
        \clist_set:Nn \l__clist_internal_clist {#1}
        \exp_args:No \__clist_if_in_return:nnN \l__clist_internal_clist {#2}
          \l__clist_internal_clist
      }
    \cs_new_protected:Npn \__clist_if_in_return:nnN #1#2#3
      {
        \__clist_if_wrap:nTF {#2}
          {
            \cs_set:Npe \__clist_tmp:w ##1
              {
                \exp_not:N \tl_if_eq:nnT {##1}
                \exp_not:n
                  {
                    {#2}
                    { \clist_map_break:n { \prg_return_true: \use_none:n } }
                  }
              }
            \clist_map_function:NN #3 \__clist_tmp:w
            \prg_return_false:
          }
          {
            \cs_set:Npn \__clist_tmp:w ##1 ,#2, { }
            \tl_if_empty:oTF
              { \__clist_tmp:w ,#1, {} {} ,#2, }
              { \prg_return_false: } { \prg_return_true: }
          }
      }
    \prg_generate_conditional_variant:Nnn \clist_if_in:Nn
      { NV , No , c , cV , co } { T , F , TF }
    \prg_generate_conditional_variant:Nnn \clist_if_in:nn
      { nV , no } { T , F , TF }
    \cs_new:Npn \clist_map_function:NN #1#2
      {
        \clist_if_empty:NF #1
          {
            \exp_after:wN \__clist_map_function:Nw \exp_after:wN #2 #1 ,
              \s__clist_stop , \s__clist_stop , \s__clist_stop , \s__clist_stop ,
              \s__clist_stop , \s__clist_stop , \s__clist_stop , \s__clist_stop ,
            \prg_break_point:Nn \clist_map_break: { }
          }
      }
    \cs_new:Npn \__clist_map_function:Nw #1 #2, #3, #4, #5, #6, #7, #8, #9,
      {
        \__clist_use_none_delimit_by_s_stop:w
          #9 \__clist_map_function_end:w \s__clist_stop
        #1 {#2} #1 {#3} #1 {#4} #1 {#5} #1 {#6} #1 {#7} #1 {#8} #1 {#9}
        \__clist_map_function:Nw #1
      }
    \cs_new:Npn \__clist_map_function_end:w \s__clist_stop #1#2
      {
        \__clist_use_none_delimit_by_s_stop:w #2 \clist_map_break: \s__clist_stop
        #1 {#2}
        \__clist_map_function_end:w \s__clist_stop
      }
    \cs_generate_variant:Nn \clist_map_function:NN { c }
    \ExplSyntaxOff
    """#
}
