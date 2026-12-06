// Standard and Japanese book/report classes retain their chapter macros.
extension EngineJob {
    func chapterDispatch() throws {
        let numbered = try argument()
        let plain = try argument()
        let starred = try takeStar()
        let open = TeXToken(symbol: .character("{", 1), point: point)
        let close = TeXToken(symbol: .character("}", 2), point: point)
        let branch = starred ? plain : numbered
        // Class authors can use \secdef with arbitrary replacement text. Only
        // the kernel's chapter/part convention has a known final title argument.
        guard ["@chapter", "@part"].contains(numbered.last?.symbol.name ?? "") else {
            try push(starred ? branch : [controlToken("@dblarg"), open] + branch + [close])
            return
        }
        let short = starred ? nil : try option()
        let title = try argument()
        emit(.chapterHeading(true))
        var tokens = branch
        if !starred {
            tokens.append(TeXToken(symbol: .character("[", 12), point: point))
            tokens += short ?? ([open] + title + [close])
            tokens.append(TeXToken(symbol: .character("]", 12), point: point))
        }
        tokens += [open] + title + [close, controlToken("baren@endchapter")]
        try push(tokens)
    }
}
