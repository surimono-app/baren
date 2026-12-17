// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3file.dtx, l3seq.dtx and l3prop.dtx in l3kernel 2025-01-18.
// These definitions are generated upstream as expl3-code.tex.
// See Notices/LaTeX-command-format.md for upstream sources and maintenance.
extension EngineJob {
    /// l3file expands names as a csname, so protected macros are expanded too.
    /// File access itself still goes through the existing virtual stream path.
    func expandExplFileName(deferBranchAt depth: Int?) throws {
        let operation = try spellTokens(argument())
        let tokens = try argument()
        if operation == "quote" {
            let needsQuotes = tokens.contains { $0.symbol == .character(" ", 10) }
            let quote = symbolList("\"", point)
            try push(needsQuotes ? quote + tokens + quote : tokens)
            return
        }
        guard operation == "sanitize" else { throw fail("Unknown expl3 filename operation") }
        let prefix = "__file_name="
        let key = try scanArgument(symbolList(prefix, point) + tokens + [controlToken("endcsname")]) {
            let value = try scanControlName(deferBranchAt: depth)
            guard try raw() == nil else { throw fail("Unexpected endcsname in expl3 filename") }
            return value
        }
        // The original csname leaves this otherwise unused control sequence
        // locally defined as relax, without applying globaldefs to that lookup.
        if !isDefined(key.symbol) {
            assign(key.symbol, .alias(.control("relax")), global: false, applyingGlobalDefinitions: false)
        }
        guard let name = key.symbol.name, name.hasPrefix(prefix) else { throw fail("Invalid expl3 filename") }
        let value = try sanitizedLaTeXFilename(String(name.dropFirst(prefix.count)), context: "expl3")
        guard value.utf8.count <= 1024 else { throw fail("Filename exceeds 1024 bytes") }
        try push(symbolList(value, point, rawUTF8: key.spelling == .utf8ControlName))
    }

    /// Only the spelling rules are shared. Each caller still owns expansion,
    /// path validation, and any effects of the filename scan.
    func sanitizedLaTeXFilename(_ name: String, context: String) throws -> String {
        let scalars = name.unicodeScalars
        guard scalars.first == " " || scalars.last == " " || scalars.contains("\"") else { return name }
        var value = name
        guard value.unicodeScalars.filter({ $0 == "\"" }).count.isMultiple(of: 2) else {
            throw fail("Unbalanced quotes in \(context) filename")
        }
        value = String(String.UnicodeScalarView(value.unicodeScalars.filter { $0 != "\"" }))
        value = String(String.UnicodeScalarView(value.unicodeScalars.drop(while: { $0 == " " })))
        // l3file preserves final spaces until the default extension is added
        // for a name without a dot. Names with a dot trim both ends.
        if value.unicodeScalars.contains(".") {
            value = String(String.UnicodeScalarView(value.unicodeScalars.reversed().drop(while: { $0 == " " }).reversed()))
        }
        return value
    }

    // Read an Id record with ordinary spaces even under ExplSyntaxOn.
    // The catcode change ends before the caller's description is installed.
    static let explFileIDDefinitions = #"""
    \ExplSyntaxOn
    \protected\long\def\GetIdInfo{
      \tl_clear_new:N\ExplFileDescription
      \tl_clear_new:N\ExplFileDate
      \tl_clear_new:N\ExplFileName
      \tl_clear_new:N\ExplFileExtension
      \tl_clear_new:N\ExplFileVersion
      \begingroup\catcode32=10\relax
      \expandafter\endgroup\__baren_id_record:w}
    \protected\long\def\__baren_id_record:w$#1$#2{
      \tl_set:Nn\ExplFileDescription{#2}
      \str_if_eq:nnTF{#1}{Id}{
        \tl_set:Nn\ExplFileName{[unknown]}
        \tl_set:Nn\ExplFileExtension{[unknown~extension]}
        \tl_set:Nn\ExplFileVersion{-1}
        \tl_set:Nn\ExplFileDate{0000/00/00}
      }{\__baren_id_fields:w#1~\s__file_stop}}
    \protected\long\def\__baren_id_fields:w#1~#2.#3~#4~#5~#6\s__file_stop{
      \tl_set:Nn\ExplFileName{#2}
      \tl_set:Nn\ExplFileExtension{#3}
      \tl_set:Nn\ExplFileVersion{#4}
      \str_if_eq:nnTF{#4}{-1}
        {\tl_set:Nn\ExplFileDate{0000/00/00}}
        {\__baren_id_date:w#5-0-0-\s__file_stop}}
    \protected\long\def\__baren_id_date:w#1-#2-#3-#4\s__file_stop{
      \tl_set:Nn\ExplFileDate{#1/#2/#3}}
    \ExplSyntaxOff
    """#

    static let explIODefinitions = #"""
    \ExplSyntaxOn
    \let\tex_immediate:D\immediate
    \let\tex_write:D\write
    \let\tex_newlinechar:D\newlinechar
    \let\tex_openout:D\openout \let\tex_closeout:D\closeout
    \let\tex_global:D\global \let\tex_chardef:D\chardef
    \let\__kernel_tl_set:Nx\cs_set_nopar:Npe
    \let\cs_gset_nopar:Npe\tex_xdef:D
    \long\def\use_i:nnn#1#2#3{#1}
    \long\def\use_ii:nnn#1#2#3{#2}
    \long\def\int_eval:n#1{\int_use:N\tex_numexpr:D#1\scan_stop:}
    % The flat property-list removal path retains its definition and assignment
    % ordering, including the first assignment observed by afterassignment.
    \protected\long\def\__prop_chk:w{
      \errmessage{Expl3~property~list~used~as~executable~content}}
    \long\def\__prop_pair:wn#1\s__prop#2{}
    \protected\long\def\__prop_split:NnTFn#1#2{
      \exp_after:wN\__prop_split_aux:nNTFn
      \exp_after:wN{\tl_to_str:n{#2}}#1}
    \protected\long\def\__prop_split_aux:nNTFn#1#2#3{
      \cs_set:Npn\__prop_split_flat:w\__prop_split_linked:w##1
        \__prop_pair:wn#1\s__prop##2##3\s__prop_mark##4##5\s__prop_stop
        {##4{#3}}
      \exp_after:wN\__prop_split_test:wn#2\s__prop_mark\use_i:nnn
        \__prop_pair:wn#1\s__prop{?\fi:\__prop_split_wrong:Nw#2}
        \s__prop_mark\use_ii:nnn\s__prop_stop}
    \long\def\__prop_split_flat:w{}
    \protected\long\def\__prop_split_test:wn#1\s__prop#2{
      \if_meaning:w\__prop_chk:w#2\exp_after:wN\__prop_split_flat:w\fi:
      \__prop_split_linked:w}
    \protected\long\def\__prop_split_linked:w#1\s__prop_stop#2#3{#3}
    \protected\long\def\__prop_split_wrong:Nw#1#2\s__prop_stop#3#4{
      \errmessage{Malformed flat expl3 property list}}
    \protected\long\def\__prop_pop:NnNNnTF#1#2#3#4#5#6#7{
      \__prop_split:NnTFn#1{#2}
        {#4#1{\exp_not:n{\s__prop\__prop_chk:w##1##3}}#5{##2}#6}
        {#7}{\errmessage{Linked expl3 property lists are unsupported}}}
    \protected\long\def\prop_remove:Nn#1#2{
      \__prop_pop:NnNNnTF#1{#2}\cs_set_eq:NN\cs_set_nopar:Npe
        \use_none:n{}{}}
    \protected\long\def\prop_gremove:Nn#1#2{
      \__prop_pop:NnNNnTF#1{#2}\cs_gset_eq:NN\cs_gset_nopar:Npe
        \use_none:n{}{}}
    \cs_generate_variant:Nn\prop_remove:Nn{NV,Ne,c,cV,ce}
    \cs_generate_variant:Nn\prop_gremove:Nn{NV,Ne,c,cV,ce}
    \protected\long\def\prop_gput:Nnn{
      \__prop_put:nNNnn{}\cs_gset_nopar:Npe}
    \protected\long\def\__prop_put:nNNnn#1#2#3#4#5{
      \tl_set:Nn\l__prop_internal_tl{
        \exp_not:N\__prop_pair:wn\tl_to_str:n{#4}
        \s__prop{\exp_not:n{#5}}}
      \__prop_split:NnTFn#3{#4}
        {#1#2#3{\s__prop\__prop_chk:w\exp_not:n{##1}
          \l__prop_internal_tl\exp_not:n{##3}}}
        {#2#3{\exp_not:o{#3}\l__prop_internal_tl}}
        {\errmessage{Linked expl3 property lists are unsupported}}}
    \cs_generate_variant:Nn\prop_gput:Nnn{NVn}
    % Sequence membership follows l3seq's group and temporary assignments.
    \long\def\prg_break_point:{}
    \long\def\prg_break:n#1#2\prg_break_point:{#1}
    \prg_new_protected_conditional:Npnn\seq_if_in:Nn#1#2{T,F,TF}{
      \group_begin:
        \tl_set:Nn\l__seq_internal_a_tl{#2}
        \cs_set_protected:Npn\__seq_item:n##1{
          \tl_set:Nn\l__seq_internal_b_tl{##1}
          \if_meaning:w\l__seq_internal_a_tl\l__seq_internal_b_tl
            \exp_after:wN\__seq_if_in:
          \fi:}
        #1
      \group_end:
      \prg_return_false:\prg_break_point:}
    \long\def\__seq_if_in:{\prg_break:n{\group_end:\prg_return_true:}}
    \prg_generate_conditional_variant:Nnn\seq_if_in:Nn
      {NV,Nv,Ne,No,Nx,c,cV,cv,ce,co,cx}{T,F,TF}
    % File names use TeX's csname expansion before quote removal and trimming.
    \long\def\__kernel_file_name_sanitize:n#1{\baren@filename{sanitize}{#1}}
    \long\def\__kernel_file_name_quote:n#1{\baren@filename{quote}{#1}}
    % Preserve the pinned format's integer identities without allocating slots.
    \countdef\c_log_iow=34~\c_log_iow=-1~
    \mathchardef\c_term_iow=16~
    \seq_new:N\g__iow_streams_seq
    \tl_new:N\l__iow_stream_tl
    \tl_new:N\l__iow_file_name_tl
    \prop_new:N\g__iow_streams_prop
    % The pinned format loads l3file while only write stream zero is reserved.
    \prop_gput:Nnn\g__iow_streams_prop{0}{Reserved~by~format}
    \protected\long\def\iow_new:N#1{\cs_new_eq:NN#1\c_term_iow}
    \cs_generate_variant:Nn\iow_new:N{c}
    \iow_new:N\g_tmpa_iow \iow_new:N\g_tmpb_iow
    % Capture the format's newwrite replacement, independently of later changes
    % to newwrite. The shared e@alloc macro still performs the real assignments.
    \protected\long\def\__iow_new:N{\e@alloc\write\chardef{\count17}\m@ne\sixt@@n}
    \protected\long\def\iow_open:Nn#1#2{
      \__kernel_tl_set:Nx\l__iow_file_name_tl{\__kernel_file_name_sanitize:n{#2}}
      \__kernel_iow_open:No#1\l__iow_file_name_tl}
    \cs_generate_variant:Nn\iow_open:Nn{NV,c,cV}
    \protected\long\def\__kernel_iow_open:Nn#1#2{
      \iow_close:N#1
      \seq_gpop:NNTF\g__iow_streams_seq\l__iow_stream_tl
        {\__iow_open_stream:Nn#1{#2}}
        {\__iow_new:N#1
         \__kernel_tl_set:Nx\l__iow_stream_tl{\int_eval:n{#1}}
         \__iow_open_stream:Nn#1{#2}}}
    \cs_generate_variant:Nn\__kernel_iow_open:Nn{No}
    \protected\long\def\__iow_open_stream:Nn#1#2{
      \tex_global:D\tex_chardef:D#1=\l__iow_stream_tl\scan_stop:
      \prop_gput:NVn\g__iow_streams_prop#1{#2}
      \tex_immediate:D\tex_openout:D#1\__kernel_file_name_quote:n{#2}\scan_stop:}
    \cs_generate_variant:Nn\__iow_open_stream:Nn{NV}
    \protected\long\def\iow_close:N#1{
      \int_compare:nNnT{\c_log_iow}<{#1}{
        \int_compare:nNnT{#1}<{\c_term_iow}{
          \tex_immediate:D\tex_closeout:D#1
          \prop_gremove:NV\g__iow_streams_prop#1
          \seq_if_in:NVF\g__iow_streams_seq#1
            {\seq_gpush:NV\g__iow_streams_seq#1}
          \cs_gset_eq:NN#1\c_term_iow}}}
    \cs_generate_variant:Nn\iow_close:N{c}
    \protected\long\def\__kernel_iow_with:Nnn#1#2{
      \int_compare:nNnTF{#1}={#2}
        {\use:n}
        {\__iow_with:oNnn{\int_use:N#1}#1{#2}}}
    \protected\long\def\__iow_with:nNnn#1#2#3#4{
      \int_set:Nn#2{#3}
      #4
      \int_set:Nn#2{#1}}
    \cs_generate_variant:Nn\__iow_with:nNnn{o}
    \protected\long\def\iow_now:Nn#1#2{
      \__kernel_iow_with:Nnn\tex_newlinechar:D{`\^^J}
        {\tex_immediate:D\tex_write:D#1{\exp_not:n{#2}}}}
    \cs_generate_variant:Nn\iow_now:Nn{NV,Ne,Nx,c,cV,ce,cx}
    \protected\long\def\iow_log:n{\iow_now:Nn\c_log_iow}
    \protected\long\def\iow_log:e{\iow_now:Ne\c_log_iow}
    \cs_generate_variant:Nn\iow_log:n{x}
    \protected\long\def\iow_term:n{\iow_now:Nn\c_term_iow}
    \protected\long\def\iow_term:e{\iow_now:Ne\c_term_iow}
    \cs_generate_variant:Nn\iow_term:n{x}
    \def\iow_newline:{^^J}
    \ExplSyntaxOff
    """#
}
