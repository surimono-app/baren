// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// An included part starts on a fresh page, writes its own .aux, then records
// counters after its final page ships. An excluded part replays that checkpoint
// when one is available, even though its .tex source is never opened.
extension EngineJob {
    static let includeDefinitions = #"""
    \newif\if@partsw
    \let\@partlist\@empty
    \def\includeonly#1{\baren@checkpreamble\@partswtrue\baren@setpartlist{#1}}
    \def\include#1{\baren@include{#1}}
    \def\@setckpt#1{\global\@namedef{cp@#1}}
    \def\@wckptelt#1{\immediate\write\@partaux{\string\setcounter{#1}{\the\csname c@#1\endcsname}}}
    \def\@writeckpt#1{\if@filesw
      \immediate\write\@partaux{\string\@setckpt{#1}\@charlb}%
      {\let\@elt\@wckptelt\cl@@ckpt}%
      \immediate\write\@partaux{\@charrb}\fi}
    \def\baren@parthead#1{\clearpage\if@filesw
      \immediate\write\@mainaux{\string\@input{#1.aux}}\fi}
    \def\baren@readpart#1{\baren@parthead{#1}\let\@auxout\@partaux
      \if@filesw\immediate\openout\@partaux{#1.aux}%
        \immediate\write\@partaux{\relax}\fi
      \baren@partcurrent{#1.tex}\UseHook{include/before}\UseOneTimeHook{include/#1/before}%
      \@input@{#1.tex}%
      \UseOneTimeHook{include/#1/end}\UseHook{include/end}%
      \clearpage\UseOneTimeHook{include/#1/after}\UseHook{include/after}%
      \clearpage\@writeckpt{#1}%
      \if@filesw\immediate\closeout\@partaux\fi\let\@auxout\@mainaux}
    \def\baren@skippart#1{\baren@parthead{#1}\csname cp@#1\endcsname
      \UseHook{include/excluded}\UseOneTimeHook{include/#1/excluded}}
    """#

    private func partName(_ text: Substring) throws -> String {
        let name = trimTeXWhitespace(text, includeNewlines: true)
        let stem = name.hasSuffix(".tex") ? String(name.dropLast(4)) : name
        let relative = try ProjectInputs.relativePath(stem)
        return stem.hasPrefix("./") ? "./" + relative : relative
    }

    func setCurrentInputName(_ path: String) {
        let split = path.lastIndex(of: "/")
        let directory = split.map { String(path[..<$0]) } ?? ""
        let filename = split.map { String(path[path.index(after: $0)...]) } ?? path
        for name in ["CurrentFile", "CurrentFileUsed"] {
            setTokenMacro(name, symbolList(filename, point))
        }
        for name in ["CurrentFilePath", "CurrentFilePathUsed"] {
            setTokenMacro(name, symbolList(directory, point))
        }
    }

    func setPartList() throws {
        let entries = try textArg().split(separator: ",").map { trimTeXWhitespace($0, includeNewlines: true) }
        let parts = try entries.filter { !$0.isEmpty }.map { try partName($0[...]) }
        setTokenMacro("@partlist", symbolList(parts.joined(separator: ","), point))
    }

    func includePart() throws {
        let text = try textArg()
        guard !sameMeaning(controlToken("@auxout"), controlToken("@partaux")) else {
            throw fail("LaTeX Error: \\include cannot be nested")
        }
        let name = try partName(text[...])
        guard document else {
            messages.append("\\include should only be used after \\begin{document}")
            try push([controlToken("@input@")] + counterArgument(name + ".tex"))
            return
        }
        let selected: Bool
        if sameMeaning(controlToken("if@partsw"), controlToken("iftrue")) {
            let list = try textValue([controlToken("@partlist")])
            selected = list.split(separator: ",").contains(Substring(name))
        } else { selected = true }
        if selected, refs.writeEnabled {
            let query = name + ".aux"
            let aux = try ProjectInputs.relativePath(query)
            if refs.initialPartAux[aux] == nil {
                refs.initialPartAux[aux] = try virtualInput(query)?.text ?? ""
            }
        }
        try push([controlToken(selected ? "baren@readpart" : "baren@skippart")] + counterArgument(name))
    }

    func auxiliaryStream() throws -> Int {
        try scanArgument([controlToken("@auxout")]) { try integer() }
    }

    func writeAuxRecord(_ record: String, to stream: Int) throws {
        if let path = io.writers[stream] { try appendOutput(record + "\n", to: path) }
        else { try recordTranscript(record, logOnly: stream < 0) }
    }
}
