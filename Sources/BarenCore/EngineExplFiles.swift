// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3file.dtx and expl3.dtx in l3kernel 2025-01-18 (expl3-code.tex and expl3.ltx).
// See Notices/LaTeX-command-format.md for sources and maintenance.
extension EngineJob {
    /// Kpathsea's TeX suffix list controls whether the default .tex suffix is
    /// tried first. Every candidate still goes through the virtual input tree.
    func defaultPrimitiveInputPath(_ name: String) -> String {
        let suffixes = [".tex", ".sty", ".cls", ".fd", ".aux", ".bbl", ".def", ".clo", ".ldf"]
        return suffixes.contains(where: { name.hasSuffix($0) }) ? name : name + ".tex"
    }

    func primitiveInputPath(_ name: String) throws -> String? {
        try primitiveInputCandidate(name)?.candidate
    }

    func primitiveInputCandidate(
        _ name: String, conditional: Bool = false
    ) throws -> (candidate: String, input: ResolvedInput)? {
        let first = defaultPrimitiveInputPath(name)
        // A valid raw name can exhaust the virtual path budget before
        // the default suffix is appended. Still try the original name.
        let candidates = first == name || first.utf8.count > 1024 ? [name] : [first, name]
        for candidate in candidates {
            do {
                if let input = try virtualSource(candidate, conditional: conditional) { return (candidate, input) }
            } catch let error as BarenError { throw fail(error) }
        }
        return nil
    }

    func explFileParts(_ name: String) -> (String, String, String) {
        let scalars = name.unicodeScalars
        let slash = scalars.lastIndex(of: "/")
        let directory = slash.map { $0 == scalars.startIndex ? "/" : String(scalars[..<$0]) } ?? ""
        let filename = slash.map { String(scalars[scalars.index(after: $0)...]) } ?? name
        let chars = filename.unicodeScalars
        if let dot = chars.lastIndex(of: ".") {
            return (directory, String(chars[..<dot]), String(chars[dot...]))
        }
        return (directory, filename, "")
    }

    // The same printable file name can have different token boundaries.
    // A XeTeX macro argument consumes one Unicode scalar, while pdfTeX
    // can consume one byte from a compact UTF-8 spelling.
    func fileNameTokens(_ name: String, at source: SourcePoint) -> [TeXToken] {
        symbolList(name, source, rawUTF8: !usesXeTokens && engineProfile.usesPDFTeXPrimitives)
    }

    func setExplCurrentInputName(_ name: String) {
        let (directory, stem, ext) = explFileParts(name)
        for (key, value) in [("g_file_curr_dir_str", directory), ("g_file_curr_name_str", stem), ("g_file_curr_ext_str", ext)] {
            setTokenMacro(key, fileNameTokens(value, at: point))
        }
    }

    func expandExplFileLookup() throws {
        let operation = try spellTokens(argument())
        let name = try spellDiagnosticTokens(argument())
        if operation == "parse" {
            let (directory, stem, ext) = explFileParts(name)
            try push([directory, stem, ext].flatMap {
                braceKeyArgument(fileNameTokens($0, at: point))
            })
            return
        }
        guard operation == "full" else { throw fail("Unknown expl3 file lookup operation") }
        guard !name.isEmpty else { return }
        // A directory is not a match for an expl3 name probe. Keep primitive
        // reads and PDF metadata strict, even after a successful lookup.
        let conditional = engineProfile.usesExplicitFileDriver
        func lookup(_ candidate: String) throws -> String? {
            guard let resolved = try primitiveInputCandidate(candidate, conditional: conditional)?.candidate else { return nil }
            let last = candidate.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
            return last.unicodeScalars.contains(".") ? candidate : resolved
        }
        let found = try lookup(name) ?? searchLaTeXInputPaths(name, lookup: lookup)
        if let found {
            try push(fileNameTokens(found, at: point))
        }
    }

    /// Search the two LaTeX path lists used by file_full_name:n and
    /// IfFileExists. The caller owns direct lookup and candidate suffixes.
    /// Expand entries only as reached: later entries can have side effects
    /// or contain undefined controls. All probes stay in the virtual tree.
    func searchLaTeXInputPaths<Hit>(_ name: String, lookup: (String) throws -> Hit?) throws -> Hit? {
        func lookupPath(_ tokens: [TeXToken]) throws -> Hit? {
            // l3file appends the slash before expanding the path. A macro
            // containing a final slash therefore intentionally produces //.
            let suffixed = tokens.last?.symbol == .character("/", 12) ? tokens : tokens + symbolList("/", point)
            let prefix = try spellDiagnosticTokens(expandList(suffixed))
            return try lookup(prefix + name)
        }
        for tokens in try sequenceItems(controlToken("l_file_search_path_seq")) {
            if let found = try lookupPath(tokens) { return found }
        }
        guard isDefined(.control("input@path")),
              !sameMeaning(controlToken("input@path"), controlToken("relax")) else { return nil }
        let tokens = try explVariableValue(controlToken("input@path"))
        return try scanArgument(tokens) { () throws -> Hit? in
            while let token = try raw() {
                if token.symbol.category == 10 { continue }
                let path = token.symbol.category == 1 ? try groupBody() : [token]
                if let found = try lookupPath(path) {
                    // Discard the unused tail without expanding its tokens.
                    while try raw() != nil {}
                    return found
                }
            }
            return nil
        }
    }

    // The mode belongs to the logical filename stack, not the physical
    // input stream. Save it before calling the current \ExplSyntaxOff,
    // and run the live switch after the filename has been restored.
    // Append these commands after the existing format, preserving source
    // positions recorded in previously generated page documents.
    static let filenameDefinitions = #"""
    \ExplSyntaxOn
    \def\l__expl_status_stack_tl{0}
    \def\baren@popfilesyntax#1#2\@nil{\def\l__expl_status_stack_tl{#2}\ifx1#1\expandafter\ExplSyntaxOn\else\expandafter\ExplSyntaxOff\fi}
    \def\baren@filebefore{\UseHook{file/before}\UseHook{file/\CurrentFile/before}}
    \def\baren@fileafter{\baren@restoreinput\UseHook{file/\CurrentFile/after}\UseHook{file/after}\baren@endfound}
    \def\@pushfilename{\baren@checkpreamble
      \exp_args:Ne\__kernel_file_input_push:n{\tl_to_str:N\@currname.\tl_to_str:N\@currext}
      \tl_put_left:Ne\l__expl_status_stack_tl{\bool_if:NTF\l__kernel_expl_bool{1}{0}}\ExplSyntaxOff
      \xdef\@currnamestack{{\@currname}{\@currext}{\the\catcode64}\@currnamestack}
      \xdef\@kernel@currpathstack{{\@currpath}\@kernel@currpathstack}
      \baren@pushfilename}
    \def\@popfilename{\baren@checkpreamble\baren@popfilename
      \expandafter\@p@pfilename\@currnamestack\@nil
      \expandafter\@p@pfilepath\@kernel@currpathstack\@nil
      \__kernel_file_input_pop:
      \tl_if_empty:NTF\l__expl_status_stack_tl{\ExplSyntaxOff}{\expandafter\baren@popfilesyntax\l__expl_status_stack_tl\@nil}}
    \def\@p@pfilename#1#2#3#4\@nil{
      \gdef\@currname{#1}\gdef\@currext{#2}\catcode64=#3\relax\gdef\@currnamestack{#4}}
    \def\@p@pfilepath#1{\gdef\@currpath{#1}\@p@pfilepath@aux\@empty}
    \def\@p@pfilepath@aux#1\@nil{\xdef\@kernel@currpathstack{#1}}
    % Physical input snapshots (latex.ltx, ltfilehook). Their fields are
    % independent of the logical expl3 filename and the option stack.
    \tl_new:N\CurrentFile \tl_new:N\CurrentFilePath
    \tl_new:N\CurrentFileUsed \tl_new:N\CurrentFilePathUsed
    \seq_new:N\g__filehook_input_file_seq
    \tl_new:N\l__filehook_internal_tl
    % lthooks compiles this reversed hook at each preamble invocation.
    % Its first assignments are observable between the file-specific after
    % hook and the generic code, even for an empty generic hook.
    \cs_new:cpn{__hook~file/after}{}
    \protected\long\def\__hook_tl_gput_left:Nn#1#2{
      \tex_xdef:D#1{\exp_not:n{#2}\__kernel_exp_not:w\exp_after:wN{#1}}}
    \protected\def\baren@reversefilehook{
      \cs_set_eq:NN\__hook_tl_gput:Nn\__hook_tl_gput_left:Nn
      \cs_set_eq:NN\__hook_clist_gput:NV\clist_gput_left:NV}
    \protected\long\def\baren@compilefileafter#1#2{
      \if_cs_exist:w __hook~file/after\cs_end:
        #1\cs_gset:cpe{__hook~file/after}{\exp_not:n{#2}}
      \fi:
      \use:c{__hook~file/after}}
    \protected\long\def\@expl@@@filehook@file@pop@assign@@nnnn#1#2#3#4{
      \tl_set:Nn\CurrentFilePathUsed{#1}\tl_set:Nn\CurrentFileUsed{#2}
      \tl_set:Nn\CurrentFilePath{#3}\tl_set:Nn\CurrentFile{#4}}
    \protected\def\@expl@@@filehook@file@pop@@{
      \seq_gpop:NNTF\g__filehook_input_file_seq\l__filehook_internal_tl
        {\exp_after:wN\@expl@@@filehook@file@pop@assign@@nnnn\l__filehook_internal_tl}
        {\errmessage{Empty~LaTeX~file~hook~stack}}}
    \ExplSyntaxOff
    """#

    static let explFileDefinitions = #"""
    \ExplSyntaxOn
    \let\tex_input:D\input \let\tex_jobname:D\jobname
    \def\g_file_curr_dir_str{} \def\g_file_curr_ext_str{}
    \let\g_file_curr_name_str\tex_jobname:D
    \seq_new:N\g__file_stack_seq \seq_new:N\g__file_record_seq
    \seq_new:N\l_file_search_path_seq
    \tl_new:N\l__file_full_name_tl \tl_new:N\l__file_internal_tl
    \str_new:N\l__file_dir_str \str_new:N\l__file_name_str \str_new:N\l__file_ext_str
    \long\def\file_full_name:n#1{
      \exp_args:Ne\__baren_file_full_name:n{\__kernel_file_name_sanitize:n{#1}}}
    \long\def\__baren_file_full_name:n#1{\baren@filelookup{full}{#1}}
    \cs_generate_variant:Nn\file_full_name:n{V}
    \protected\long\def\file_get_full_name:nNTF#1#2{
      \__kernel_tl_set:Nx#2{\file_full_name:n{#1}}
      \tl_if_empty:NTF#2\use_ii:nn\use_i:nn}
    \protected\long\def\file_get_full_name:nNT#1#2#3{\file_get_full_name:nNTF{#1}#2{#3}{}}
    \protected\long\def\file_get_full_name:nNF#1#2{\file_get_full_name:nNTF{#1}#2{}}
    \protected\long\def\file_get_full_name:nN#1#2{
      \file_get_full_name:nNF{#1}#2{\tl_set:Nn#2{\q_no_value}}}
    \cs_generate_variant:Nn\file_get_full_name:nN{V}
    \cs_generate_variant:Nn\file_get_full_name:nNTF{V}
    \cs_generate_variant:Nn\file_get_full_name:nNT{V}
    \cs_generate_variant:Nn\file_get_full_name:nNF{V}
    \long\def\file_if_exist:nTF#1{
      \exp_args:Ne\tl_if_empty:nTF{\file_full_name:n{#1}}\use_ii:nn\use_i:nn}
    \long\def\file_if_exist:nT#1#2{\file_if_exist:nTF{#1}{#2}{}}
    \long\def\file_if_exist:nF#1{\file_if_exist:nTF{#1}{}}
    \cs_generate_variant:Nn\file_if_exist:nTF{V}
    \cs_generate_variant:Nn\file_if_exist:nT{V}
    \cs_generate_variant:Nn\file_if_exist:nF{V}
    \protected\long\def\file_input:n#1{
      \file_get_full_name:nNTF{#1}\l__file_full_name_tl
        {\__file_input:V\l__file_full_name_tl}
        {\errmessage{File~not~found:~#1}}}
    \cs_generate_variant:Nn\file_input:n{V}
    \protected\long\def\__file_input:n#1{
      \cs_if_exist:NTF\@filelist{\@addtofilelist{#1}}
        {\seq_gput_right:Nn\g__file_record_seq{#1}}
      \__file_input_push:n{#1}
      \tex_input:D\__kernel_file_name_quote:n{#1}\scan_stop:
      \__file_input_pop:}
    \cs_generate_variant:Nn\__file_input:n{V}
    \protected\long\def\__file_input_push:n#1{
      \seq_gpush:Ne\g__file_stack_seq
        {{\g_file_curr_dir_str}{\g_file_curr_name_str}{\g_file_curr_ext_str}}
      \file_parse_full_name:nNNN{#1}\l__file_dir_str\l__file_name_str\l__file_ext_str
      \cs_gset_eq:NN\g_file_curr_dir_str\l__file_dir_str
      \cs_gset_eq:NN\g_file_curr_name_str\l__file_name_str
      \cs_gset_eq:NN\g_file_curr_ext_str\l__file_ext_str}
    \let\__kernel_file_input_push:n\__file_input_push:n
    \protected\def\__file_input_pop:{
      \seq_gpop:NN\g__file_stack_seq\l__file_internal_tl
      \exp_after:wN\__file_input_pop:nnn\l__file_internal_tl}
    \let\__kernel_file_input_pop:\__file_input_pop:
    \protected\long\def\__file_input_pop:nnn#1#2#3{
      \str_gset:Nn\g_file_curr_dir_str{#1}
      \str_gset:Nn\g_file_curr_name_str{#2}
      \str_gset:Nn\g_file_curr_ext_str{#3}}
    \long\def\file_parse_full_name:n#1{
      \exp_args:Ne\__baren_file_parse:n{\__kernel_file_name_sanitize:n{#1}}}
    \long\def\__baren_file_parse:n#1{\baren@filelookup{parse}{#1}}
    \cs_generate_variant:Nn\file_parse_full_name:n{V}
    \protected\long\def\file_parse_full_name:nNNN#1{
      \exp_after:wN\__file_full_name_assign:nnnNNN\tex_expanded:D{\file_parse_full_name:n{#1}}}
    \protected\long\def\__file_full_name_assign:nnnNNN#1#2#3#4#5#6{
      \str_set:Nn#4{#1}\str_set:Nn#5{#2}\str_set:Nn#6{#3}}
    \cs_generate_variant:Nn\file_parse_full_name:nNNN{V}
    \ExplSyntaxOff
    """#
}
