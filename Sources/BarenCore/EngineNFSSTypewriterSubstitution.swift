// LaTeX-derived definitions are adapted for Baren under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for source and maintenance details.
extension EngineJob {
    func typewriterSubstitutionTarget(_ request: NFSSBodyFontRequest) -> NFSSBodyFontRequest {
        let fields = ["OT1", "cmtt", "m", request.fields[3]]
        return NFSSBodyFontRequest(key: fields.joined(separator: "/") + "/" + request.sizeText,
            fields: fields, sizeText: request.sizeText, sizeSP: request.sizeSP)
    }

    private func checkTypewriterSubstitutionProgram(_ request: NFSSBodyFontRequest) throws {
        let descriptor = request.fields.joined(separator: "/"), specification = "<->ssub*cmtt/m/" + request.fields[3]
        guard request.fields[0] == "OT1", request.fields[1] == "cmtt", request.fields[2] == "bx",
              ["n", "it"].contains(request.fields[3]),
              textShapeSpecification(descriptor) == specification,
              !latinFontAdjustments.contains(descriptor) else {
            throw fail("This typewriter body substitution is unsupported")
        }
        for (name, body) in [(descriptor, [controlToken(specification)]), (specification, [TeXToken]())] {
            let token = controlToken(name)
            let expected = TeXMeaning.macro(TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil))
            guard sameMeaning(getMeaning(token), expected, leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                throw fail("An altered typewriter body substitution declaration is unsupported")
            }
        }
        let target = typewriterSubstitutionTarget(request)
        guard let spec = textShapeSpecification(target.fields.joined(separator: "/")) else {
            throw fail("Missing typewriter body substitution target")
        }
        let (expression, size) = try nfssSizeRule(spec, at: target.sizeSP,
                                                descriptor: target.fields.joined(separator: "/"))
        guard !expression.contains("*"), !expression.isEmpty, size == request.sizeSP,
              !latinFontAdjustments.contains(target.fields.joined(separator: "/")),
              try hasFiniteBodyFontSetup(family: "cmtt") else {
            throw fail("A nested or size-changing typewriter body substitution is unsupported")
        }
        try checkBodyAcquisitionPrimitives()
        try checkBodyFontExtractionHelpers()
        try checkOmittedBodyFontHelpers(["s@fct@ssub", "sub@sfcnt", "do@subst@correction",
            "split@name", "tryif@simple", "@font@info", "@font@warning", "fontsubfuzz",
            "GenericInfo", "GenericWarning", "on@line", "MessageBreak"])
    }

    func beginTypewriterBodySubstitution(_ acquisition: NFSSBodyAcquisition) throws {
        try checkTypewriterSubstitutionProgram(acquisition.request)
        let keys = Set([acquisition.request.key, typewriterSubstitutionTarget(acquisition.request).key])
        guard acquiredBodyFonts.count + keys.filter({ acquiredBodyFonts[$0] == nil }).count <= 4096 else {
            throw fail("NFSS body font instance limit exceeded")
        }
        var acquisition = acquisition
        let target = typewriterSubstitutionTarget(acquisition.request)
        let specification = textShapeSpecification(target.fields.joined(separator: "/"))!
        let (name, size) = try nfssSizeRule(specification, at: target.sizeSP,
                                          descriptor: target.fields.joined(separator: "/"))
        let instance = FontInstance(name: String(name), size: size)
        if !knownNFSSPhysicalFonts.contains(instance) { acquisition.newSubstitutionFont = instance }
        acquisition.stage = .typewriterSubstitution
        nfssBodyAcquisition = acquisition
        // The source program owns both the nested loader group and its
        // aftergroup cache correction. Do not resolve bx to m in Swift.
        try push([controlToken("extract@font"), controlToken("baren@nfssbodyloaded")])
    }

    func completeTypewriterBodySubstitution() throws {
        guard var acquisition = nfssBodyAcquisition, acquisition.stage == .typewriterSubstitution,
              acquisition.font == nil, saved.count == acquisition.outerDepth + 1,
              groups.last?.semi == true, afterAssignmentToken == nil else {
            throw fail("An altered typewriter body substitution continuation is unsupported")
        }
        try checkGlobalDefinitionsSupport(for: "selectfont")
        try checkTypewriterSubstitutionProgram(acquisition.request)
        try checkBodyAcquisitionConditions(acquisition)
        let target = typewriterSubstitutionTarget(acquisition.request)
        guard try ["encoding", "family", "series", "shape"].map({ try textField($0) }) == target.fields,
              try textField("size") == target.sizeText,
              sameMeaning(getMeaning(controlToken("font@name")), acquisition.fontNameMeaning,
                          leftSymbol: .control("font@name"), rightSymbol: .control("font@name")),
              case .textFont(let font)? = getMeaning(controlToken(acquisition.request.key)) else {
            throw fail("Changing the typewriter substitution request is unsupported")
        }
        let physical = try directBodyPhysicalFont(target)
        guard font == FontInstance(name: physical.name, size: physical.sizeSP) else {
            throw fail("Changing the typewriter substitution result is unsupported")
        }
        knownNFSSPhysicalFonts.insert(font)
        bodyAcquisitionHyphenPolicies[font.name] = (0...255).contains(fontHyphenCharacters[font, default: 45])
        try rememberExecutedBodyFontCache(acquisition.request.key, font: font)
        acquisition.font = font
        nfssBodyAcquisition = acquisition
        try push([controlToken("baren@nfssbodyselected")])
        try endGroup(semi: true)
    }

    func assignBodyFontHyphenCharacter() throws {
        let token = try expandedOperand("font for hyphenchar assignment")
        let font: FontInstance
        if case .textFont(let selected)? = getMeaning(token) { font = selected }
        else if primitiveName(token) == "font" {
            let selected = try selectedTextFont()
            font = FontInstance(name: selected.name, size: selected.size)
        } else { throw fail("Hyphenchar assignment requires a selected text font") }
        try scanOptionalEquals()
        let value = try integer()
        guard let acquisition = nfssBodyAcquisition, acquisition.stage == .typewriterSubstitution else {
            // The original OT1+cmr family program retains the existing
            // hyphen slot on explicit pickup as well as implicit selection.
            // Do not allow any actual change to a shared physical font.
            guard fontProfile == .computerModern, !engineProfile.isJapanese,
                  font.name.hasPrefix("cmr") || font.name.hasPrefix("cmbx"),
                  value == 45, fontHyphenCharacters[font, default: 45] == value else {
                throw fail("Hyphenchar assignment outside bounded body font extraction is unsupported")
            }
            try checkBodyPhysicalFontPolicy(font, newHyphen: value)
            return
        }
        guard value == 45 || !(0...255).contains(value) else {
            throw fail("Unsupported NFSS hyphen slot: " + String(value))
        }
        try checkBodyPhysicalFontPolicy(font, newHyphen: value,
                                       initiallyAbsent: acquisition.newSubstitutionFont == font)
        guard fontHyphenCharacters[font] != nil || fontHyphenCharacters.count < 4096 else {
            throw fail("Too many modified font instances")
        }
        fontHyphenCharacters[font] = value
    }

    func checkPhysicalFontPolicyDuringSubstitution(_ font: FontInstance) throws {
        if let acquisition = nfssBodyAcquisition, acquisition.stage == .typewriterSubstitution,
           acquisition.newSubstitutionFont == font, fontHyphenCharacters[font] == nil {
            // The original font primitive creates this fresh instance before
            // executing the fixed cmtt family setup. Keep the transient 45
            // value observable, but check that the coming -1 setup cannot
            // disagree with any previously loaded instance of this face.
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment before typewriter family setup is unsupported")
            }
            try checkBodyPhysicalFontPolicy(font, newHyphen: -1, initiallyAbsent: true)
        } else { try checkRetainedBodyFontPolicy(font) }
    }

    // Keep extraction and substitution on the ordinary token stack. A silent
    // typewriter substitution still runs a nested shape loader, size parser,
    // font family setup and the aftergroup cache correction in that order.
    static let bodyFontExtractionDefinitions = #"""
    \def\curr@fontshape{\f@encoding/\f@family/\f@series/\f@shape}
    \def\split@name#1/#2/#3/#4/#5\@nil{\def\f@encoding{#1}%
      \def\f@family{#2}\def\f@series{#3}\def\f@shape{#4}\def\f@size{#5}}
    \def\@font@info#1{%
             \GenericInfo{(Font)\@spaces\@spaces\@spaces\space\space}%
                         {LaTeX Font Info: \space\space\space#1}}%
    \def\@font@warning#1{%
             \GenericWarning{(Font)\@spaces\@spaces\@spaces\space\space}%
                            {LaTeX Font Warning: #1}}%
    \def\extract@font{%
       \get@external@font
       \global\expandafter\font\font@name\external@font\relax
        \font@name \relax
        \csname \f@encoding+\f@family\endcsname
        \csname\curr@fontshape\endcsname
        \relax
           }
    \def\get@external@font{%
       \let\external@font\@empty
       \edef\font@info{\expandafter\expandafter\expandafter\string
            \csname \curr@fontshape \endcsname}%
       \try@size@range
       \ifx\external@font\@empty
          \try@size@substitution
          \ifx\external@font\@empty
             \@latex@error{Font \expandafter \string\font@name\space
                         not found}\@eha
             \error@fontshape
             \get@external@font
       \fi\fi
    }
    
    \def\ifnot@nil#1{\def\reserved@a{#1}%
      \ifx\reserved@a\@nnil \expandafter\@gobble
      \else \expandafter\@firstofone\fi}
    \def\remove@to@nnil#1\@nnil{}
    \def\remove@angles#1>{\set@simple@size@args}
    \def\remove@star#1*{#1}
    \def\extract@sizefn#1*#2\@nil{%
      \if>#2>\set@size@funct@args#1\@nil
             \let\sizefn@info\@empty
      \else\expandafter\set@size@funct@args\remove@star#2\@nil
           \def\sizefn@info{#1}\fi
      }
    \def\try@simple@size{%
        \def\reserved@a{\def\extract@fontinfo####1}%
        \expandafter\reserved@a\expandafter<\f@size>##2<##3\@nnil{%
              \ifnot@nil{##2}%
                {\set@simple@size@args##2<##3\@nnil
                 \execute@size@function\sizefn@info
                }}%
        \expandafter\expandafter
        \expandafter\extract@fontinfo\expandafter\font@info
        \expandafter<\f@size>\@nil<\@nnil
    }
    \def\set@simple@size@args#1<{%
              \if<#1<%
                \expandafter\remove@angles
              \else
                \extract@sizefn#1*\@nil
                \expandafter\remove@to@nnil
              \fi}
    \def\extract@rangefontinfo#1<#2>{%
           \is@range#2->\@nil#2>}
    \def\is@range#1-#2\@nil{%
       \if>#2\expandafter\check@single\else
          \expandafter\check@range\fi}
    \def\check@range#1-#2>#3<#4\@nnil{%
      \ifnot@nil{#3}{%
         \def\reserved@f{\extract@rangefontinfo<#4\@nnil}%
         \upper@bound0#2\p@
         \ifdim\upper@bound=\z@ \upper@bound\maxdimen\fi
         \ifdim \f@size \p@<\upper@bound
           \lower@bound0#1\p@
           \ifdim \f@size \p@<\lower@bound
            \else
              \set@simple@size@args#3<#4\@nnil
              \execute@size@function\sizefn@info
             \ifx\external@font\@empty
             \else
               \let\reserved@f\@empty
             \fi
           \fi
         \fi
         \reserved@f}}
    \dimendef\lower@bound=51
    \dimendef\upper@bound=52
    \def\check@single#1>#2<#3\@nnil{%
         \def\reserved@f{\extract@rangefontinfo<#3\@nnil}%
         \ifdim \f@size \p@=#1\p@
            \set@simple@size@args#2<#3\@nnil
            \execute@size@function\sizefn@info
            \ifx\external@font\@empty
            \else
              \let\reserved@f\@empty
            \fi
         \fi
         \reserved@f}
    \def\set@size@funct@args{\@ifnextchar[%
      \set@size@funct@args@{\set@size@funct@args@[]}}
    \def\set@size@funct@args@[#1]#2\@nil{%
      \def\mandatory@arg{#2}%
      \def\optional@arg{#1}}
    \def\DeclareSizeFunction#1#2{\@namedef{s@fct@#1}{#2}}
    \@onlypreamble\DeclareSizeFunction
    \def\execute@size@function#1{%
          \csname s@fct@#1\endcsname
    }
    \def\try@size@range{%
        \expandafter\extract@rangefontinfo\font@info <-*>\@nil<\@nnil
    }
    \gdef\try@size@substitution{%
      \@tempdimb \maxdimen
      \let \best@size \@empty
      \expandafter \try@simples \font@info <\number\@M>\@nil<\@nnil
    }
    \def\font@submax{0pt}
    \def\fontsubfuzz{.4pt}
    \gdef\try@simples#1<#2>{%
      \tryif@simple#2->\tryif@simple}
    \gdef\tryif@simple#1-#2\tryif@simple{%
      \let \reserved@f \try@simples
      \if>#2%
        \dimen@ #1\p@
        \ifdim \dimen@<\@M\p@
          \ifdim \f@size\p@<\dimen@
            \@tempdimc \dimen@
            \advance\@tempdimc -\f@size\p@
          \else
            \@tempdimc \f@size\p@
            \advance\@tempdimc -\dimen@
          \fi
          \ifdim \@tempdimc<\@tempdimb
            \@tempdimb \@tempdimc
            \def \best@size{#1}%
          \fi
        \else
      \ifx \external@font\@empty
        \ifx \best@size\@empty
        \else
          \ifdim \@tempdimb>\font@submax \relax
            \xdef \font@submax {\the\@tempdimb}%
          \fi
          \let \f@user@size \f@size
          \let \f@size \best@size
          \ifdim \@tempdimb>\fontsubfuzz\relax
            \@font@warning{Font\space shape\space
                `\curr@fontshape'\space in\space size\space
                 <\f@user@size>\space not\space available\MessageBreak
                 size\space <\f@size>\space substituted}%
          \fi
          \try@simple@size
          \do@subst@correction
        \fi
     \fi
          \let \reserved@f \remove@to@nnil
        \fi
      \fi
      \reserved@f}
    \DeclareSizeFunction{}{\empty@sfcnt\@font@warning}
    \DeclareSizeFunction{s}{\empty@sfcnt\@font@info}
    \def\empty@sfcnt#1{%
          \@tempdimb \f@size\p@
          \ifx\optional@arg\@empty
          \else
            \@tempdimb \optional@arg\@tempdimb
            #1{Font\space shape\space `\curr@fontshape'\space
               will\space be\MessageBreak
               scaled\space to\space size\space \the\@tempdimb}%
          \fi
          \edef\external@font{\mandatory@arg\space at\the\@tempdimb}}
    \DeclareSizeFunction{gen}{\gen@sfcnt\@font@warning}
    \DeclareSizeFunction{sgen}{\gen@sfcnt\@font@info}
    \def\gen@sfcnt{%
          \edef\mandatory@arg{\mandatory@arg\f@size}%
          \empty@sfcnt}
    \DeclareSizeFunction{genb}{\genb@sfcnt\@font@warning}
    \DeclareSizeFunction{sgenb}{\genb@sfcnt\@font@info}
    \def\genb@sfcnt{%
        \edef\mandatory@arg{\mandatory@arg\expandafter\genb@x\f@size..\@@}%
        \empty@sfcnt}
    \def\genb@x#1.#2.#3\@@{\two@digits{#1}\genb@y#200\@@}
    \def\genb@y#1#2#3\@@{#1#2}
    \DeclareSizeFunction{sub}{\sub@sfcnt\@font@warning}
    \DeclareSizeFunction{ssub}{\sub@sfcnt\@font@info}
    \def\sub@sfcnt#1{%
        \edef\mandatory@arg{\f@encoding/\mandatory@arg}%
        \begingroup
         \expandafter\split@name\mandatory@arg/\@nil
         \try@load@fontshape
        \endgroup
        \let\f@user@size\f@size
        \expandafter
        \ifx\csname\mandatory@arg\endcsname\relax
          \errmessage{No\space declaration\space for\space
                      shape\space \mandatory@arg}%
          \error@fontshape
        \else
          #1{Font\space shape\space `\curr@fontshape'\space in\space
             size\space <\f@size>\space not\space available\MessageBreak
             Font\space shape\space `\mandatory@arg'\space tried\space
             instead}%
          \expandafter\split@name\mandatory@arg/\@nil
        \fi
        \edef\f@size{\f@user@size}%
        \get@external@font
        \do@subst@correction
    }
    \def\do@subst@correction{%
           \xdef\subst@correction{%
              \font@name
              \global\expandafter\font
                \csname \curr@fontshape/\f@size\endcsname
                \noexpand\fontname\font
               \relax}%
           \aftergroup\subst@correction
    }
    """#
}
