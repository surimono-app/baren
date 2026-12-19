extension EngineJob {
    enum LaTeXWarningRoute { case direct, amsText }

    // amstext suppresses repeated warnings in later math-choice branches.
    // Verify its live dispatch before executing it. A wrapper with a
    // different worker, condition or argument count is not interchangeable.
    func latexWarningRoute() throws -> LaTeXWarningRoute? {
        if try hasKernelMeaning(controlToken("GenericWarning"), named: "GenericWarning") {
            return try hasKernelMeaning(controlToken("GenericWarning "), named: "GenericWarning ") ? .direct : nil
        }
        return try hasAMSTextWarningWrapper() ? .amsText : nil
    }

    private func hasAMSTextWarningWrapper() throws -> Bool {
        guard let choice = primitiveName(controlToken("iffirstchoice@")),
              choice == "iftrue" || choice == "iffalse",
              primitiveName(controlToken("csname")) == "csname",
              primitiveName(controlToken("endcsname")) == "endcsname",
              primitiveName(controlToken("else")) == "else",
              primitiveName(controlToken("fi")) == "fi" else { return false }
        if choice == "iftrue" {
            guard try hasKernelMeaning(controlToken("m@gobble"), named: "@empty"),
                  try hasKernelMeaning(controlToken("protect"), named: "protect"),
                  try hasKernelMeaning(controlToken("GenericWarning "), named: "GenericWarning ") else { return false }
        } else {
            guard try hasKernelMeaning(controlToken("m@gobble4"), named: "@gobblefour") else { return false }
        }
        let command = controlToken("GenericWarning")
        var body = [controlToken("csname")]
        body += "m@gobble".unicodeScalars.map { TeXToken(symbol: .character($0, 11), point: point) }
        body += [controlToken("iffirstchoice@"), controlToken("else"),
                 TeXToken(symbol: .character("4", 12), point: point), controlToken("fi"),
                 controlToken("endcsname"), controlToken("protect"), controlToken("GenericWarning ")]
        let expected = TeXMeaning.macro(TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil))
        return sameMeaning(getMeaning(command), expected, leftSymbol: command.symbol, rightSymbol: command.symbol)
    }
}
