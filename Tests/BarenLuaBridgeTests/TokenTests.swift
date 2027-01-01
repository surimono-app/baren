import BarenCore
import BarenLua
@testable import BarenLuaBridge
import XCTest

final class TokenTests: XCTestCase {
    private func files(_ body: String) -> [String: String] {
        ["probe.cls": "", "main.tex": "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}\n"]
    }

    private func evaluate(_ body: String) throws -> EngineResult {
        try LuaTeXRegisters.evaluate(entry: "main.tex", files: files(body), generation: 29, checkpoint: {})
    }

    func testDefaultLuaDocumentHasNoTokenLibrary() throws {
        let document = LuaDocument(generation: 29, work: 10_000, bytes: 100_000, checkpoint: {})
        XCTAssertEqual(try document.evaluate(Array("return token".utf8), generation: 29), [.none])
    }

    func testCurrentMeaningAndSavedOperationAcrossChunks() throws {
        _ = try evaluate(#"""
        \def\Probe{initial}
        \let\ProbeCopy=\Probe
        \let\ProbeUndefined=\ProbeMissing
        \let\ProbeCharacter=A
        \countdef\ProbeCount=500
        \expandafter\def\csname 42\endcsname{numeric}
        \directlua{
          query, defined = token.get_macro, token.is_defined
          if not (defined("relax") and defined("count") and defined("directlua")) then bad() end
          if not (defined("ProbeCharacter") and defined("ProbeCount")) then bad() end
          if defined("ProbeUndefined") or defined("probe") or defined("ProbeMissing") then bad() end
          if not (query("42") == "numeric" and query("ProbeCopy") == "initial") then bad() end
        }
        \begingroup
          \def\Probe{outer}
          \def\ProbeLocal{}
          \begingroup
            \def\Probe{inner}
            \directlua{if not (query("Probe") == "inner") then bad() end}
          \endgroup
          \directlua{
            if not (query("Probe") == "outer" and query("ProbeLocal") == "") then bad() end
          }
          \begingroup
            \gdef\Probe{global}
            \def\Probe{after global}
            \directlua{if not (query("Probe") == "after global") then bad() end}
          \endgroup
          \directlua{if not (query("Probe") == "global") then bad() end}
        \endgroup
        \directlua{
          if not (query("Probe") == "global" and query("ProbeCopy") == "initial") then bad() end
          if defined("ProbeLocal") then bad() end
        }
        \let\Probe=\relax
        \directlua{if not (defined("Probe") and query("Probe") == nil) then bad() end}
        \let\Probe=\ProbeMissing
        \directlua{if defined("Probe") then bad() end}
        """#)
    }

    func testLuaResultsAndArgumentPositions() throws {
        let operation = LuaOperation(library: "token", member: "get_macro")
        let definition = LuaOperation(library: "token", member: "is_defined")
        _ = try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: files(#"""
        \def\ProbeEmpty{}
        \def\ProbeText{value}
        \directlua{query}
        """#)) { _, access in
            let empty = LuaScalar.bytes(Array("ProbeEmpty".utf8))
            let text = LuaScalar.bytes(Array("ProbeText".utf8))
            for name: LuaScalar in [.bytes(Array("missing".utf8)), .bytes(Array("relax".utf8)),
                                    .bytes([]), .bytes([255]), .bytes([0]), .integer(42), .float(42.0), .none, .boolean(false)] {
                XCTAssertEqual(try LuaTeXRegisters.queryToken(operation, [name], access, checkpoint: {}), [])
            }
            XCTAssertEqual(try LuaTeXRegisters.queryToken(operation, [], access, checkpoint: {}), [])
            XCTAssertEqual(try LuaTeXRegisters.queryToken(operation, [empty], access, checkpoint: {}), [.bytes([])])
            XCTAssertEqual(try LuaTeXRegisters.queryToken(operation, [text, .none], access, checkpoint: {}),
                           [.bytes(Array("value".utf8))])
            XCTAssertEqual(try LuaTeXRegisters.queryToken(definition, [.none, text], access, checkpoint: {}),
                           [.boolean(false)])
            XCTAssertEqual(try LuaTeXRegisters.queryToken(definition, [text, .none], access, checkpoint: {}),
                           [.boolean(true)])
        }
        _ = try evaluate(#"""
        \def\Probe{value}
        \directlua{
          slash = "\detokenize{\092}"
          if token.is_defined(slash .. "Probe") or token.is_defined("Probe\detokenize{\000}suffix") then bad() end
          if token.is_defined(42.0) or token.is_defined() or token.is_defined(false) then bad() end
          if not (token.get_macro("Probe", "Missing") == "value") then bad() end
          if token.create or token.set_macro or node then bad() end
        }
        """#)
        XCTAssertThrowsError(try evaluate(#"\directlua{token.is_defined({})}"#)) {
            XCTAssertTrue(String(describing: $0).contains("reference cannot leave the Lua job"))
        }
    }

    func testActiveTildeAndControlAccentHaveSeparateMeanings() throws {
        // In the LaTeX format the accent already exists before the active
        // character is redefined. INITEX starts without that control symbol.
        _ = try evaluate(#"""
        \directlua{
          key = "\detokenize{\126}"
          if not token.is_defined(key) then bad() end
        }
        \def~{active}
        \directlua{if not token.is_defined(key) then bad() end}
        \let\~\ProbeMissingControl
        \ifdefined~\else\errmessage{active tilde lost}\fi
        \directlua{if token.is_defined(key) or token.get_macro(key) then bad() end}
        \def\~{explicit}
        \directlua{if not (token.is_defined(key) and token.get_macro(key) == "explicit") then bad() end}
        """#)
    }

    func testReducedCharacterCodesAreScalarsAndPhysicalUTF8IsNotReencoded() throws {
        var observed = false
        _ = try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: files(#"""
        \def\Probe{^^e9}
        \def\Two{^^c3^^a9}
        \def\Physical{é}
        \def\Limits{^^80^^ff}
        \def\Mixed{^^e9éα}
        \edef\Copy{\Probe}
        \directlua{sample}
        """#)) { _, access in
            func bytes(_ name: String) throws -> [UInt8]? {
                try access.tokenMacro(Array(name.utf8), checkpoint: {})
            }
            XCTAssertFalse(observed)
            observed = true
            XCTAssertEqual(try bytes("Probe"), [195, 169])
            XCTAssertEqual(try bytes("Two"), [195, 131, 194, 169])
            XCTAssertEqual(try bytes("Physical"), [195, 169])
            XCTAssertEqual(try bytes("Limits"), [194, 128, 195, 191])
            XCTAssertEqual(try bytes("Mixed"), Array("ééα".utf8))
            XCTAssertEqual(try bytes("Copy"), [195, 169])
        }
        XCTAssertTrue(observed)
    }

    func testWideEscapeCharacterInStringDetokenizeAndMessages() throws {
        let result = try evaluate(#"""
        \escapechar=9731\relax
        \message{\string\Q}\message{\detokenize{\AB!}}\message{\relax!}
        \escapechar=128578\relax
        \message{\string\Q}\message{\detokenize{\AB!}}\message{\relax!}
        """#)
        XCTAssertEqual(result.messages, ["☃Q", "☃AB !", "☃relax !", "🙂Q", "🙂AB !", "🙂relax !"])
    }

    func testReadlinePreservesSingleScalarsAndControlStringsUseUTF8() throws {
        var inputs = files(#"""
        \endlinechar=-1\relax
        \openin1=child.tex \readline1 to \Pair \closein1
        \def\Expected{É»}\ifx\Pair\Expected\message{same}\else\message{different}\fi
        \catcode201=12\relax
        \def\Expected{É»}\ifx\Pair\Expected\message{same}\else\message{different}\fi
        \def\first#1#2\stop{\message{first [#1] next [#2]}}%
        \expandafter\first\Pair\stop
        \message{\pdfstrcmp{É»}{ɻ}|\pdfstrcmp{É»}{^^c9^^bb}}
        \message{\pdfescapehex{É»}}
        \message{\pdffilesize{cafÃ©.tex}|\pdffilesize{café.tex}}
        """#)
        inputs["child.tex"] = "É»\n"
        inputs["cafÃ©.tex"] = "first"
        inputs["café.tex"] = "second"
        let result = try LuaTeXRegisters.evaluate(entry: "main.tex", files: inputs, generation: 31, checkpoint: {})
        XCTAssertEqual(result.messages, ["different", "same", "first [É] next [»]", "-1|0", "C389C2BB", "5|6"])
    }

    func testPDFStringResultsUseScalarsAndRetainByteOffsets() throws {
        let result = try evaluate(#"""
        \message{\pdfunescapehex{\pdfescapehex{É»}}}
        \message{\pdfunescapehex{CEB12041F09F9982CC81}}
        \edef\T{\pdfunescapehex{C38920C2BB}}\def\E{É »}%
        \ifx\T\E\message{same}\else\message{different}\fi
        \catcode201=12\relax
        \def\E{É »}\ifx\T\E\message{same}\else\message{different}\fi
        \message{\number\pdfmatch{É»}{XéÉ»}:\pdflastmatch0}
        """#)
        XCTAssertEqual(result.messages, ["É»", "α A🙂\u{301}", "different", "same", "1:3->É»"])
        for body in [#"\message{\pdfunescapehex{C3FF}}"#,
                     #"\message{\number\pdfmatch{.}{É}:\pdflastmatch0}"#] {
            XCTAssertThrowsError(try evaluate(body)) {
                XCTAssertTrue(String(describing: $0).contains("Invalid UTF-8 in PDF string result"))
            }
        }
    }

    func testClosedChildKnowsDirectLuaWithoutExecutingIt() throws {
        _ = try evaluate(#"""
        \makeatletter
        \def\@texttop{\ifdefined\directlua\vskip1pt\else\missing\fi}
        \makeatother A
        """#)
        for call in [#"\directlua"#, #"\call"#] {
            let inputs = files(#"""
            \makeatletter
            \let\call\directlua
            \def\@texttop{\#(call){bad()}}
            \makeatother A
            """#)
            XCTAssertThrowsError(try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: inputs) { _, _ in
                XCTFail("Child executed the parent callback")
            }) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported directlua execution context"))
            }
        }
        _ = try evaluate(#"""
        \makeatletter
        \def\directlua#1{\vskip1pt}\def\@texttop{\directlua{bad()}}
        \makeatother A
        """#)
    }

    func testActiveCharactersDoNotInheritOctetDecoders() throws {
        let result = try evaluate(#"""
        \catcode201=13 \catcode1=13
        \ifdefined É\message{defined}\else\message{undefined}\fi
        \ifdefined ^^01\message{defined}\else\message{undefined}\fi
        \begingroup\def É{local}\message{É»}\endgroup
        \ifdefined É\message{leaked}\else\message{restored}\fi
        \ifdefined\newXeTeXintercharclass\message{allocator}\fi
        \makeatletter
        \ifdefined\UTFviii@two@octets\message{decoder}\fi
        \makeatother
        """#)
        XCTAssertEqual(result.messages, ["undefined", "undefined", "local»", "restored"])
        XCTAssertThrowsError(try evaluate(#"\catcode201=13 É»"#)) {
            XCTAssertTrue(String(describing: $0).contains("Undefined active character É"))
        }
    }

    func testFileNameArgumentsConsumeOneScalar() throws {
        var project = files(#"""
        \def\fourth#1#2#3#4#5\stop{\message{[#4][#5]}}
        \message{\jobname}\expandafter\fourth\jobname\stop
        """#)
        let entry = "CafÉ».tex"
        project[entry] = project.removeValue(forKey: "main.tex")
        let result = try LuaTeXRegisters.evaluate(entry: entry, files: project, generation: 49, checkpoint: {})
        XCTAssertEqual(result.messages, ["CafÉ»", "[É][»]"])
    }

    func testUnicodeCaseAndSpaceFactorTables() throws {
        let result = try evaluate(#"""
        \message{\the\lccode201,\the\uccode255,\the\uccode187,\the\uccode66600}
        \message{\the\sfcode201,\the\sfcode187,\the\sfcode304}
        \uppercase{\message{àâçßéòåüÉ»}}
        \lowercase{\message{ÄÉÞÇÑÜÉ»}}
        \uppercase{\def\probe{é»σ}}
        \message{\probe}
        """#)
        XCTAssertEqual(result.messages, ["233,376,0,66560", "999,0,999", "ÀÂÇßÉÒÅÜÉ»", "äéþçñüé»", "É»Σ"])
    }

    func testInitialSpaceFactorCodesReachTheParagraph() throws {
        // The initial code for character 125 is zero. The character
        // must leave the factor from the preceding period unchanged.
        let result = try evaluate(#"""
        \message{code:\the\sfcode125}
        a.\char125 \message{initial:\the\spacefactor}\par
        \sfcode125=0\relax a.\char125 \message{explicit:\the\spacefactor}\par
        \begingroup\sfcode125=1000\relax a.\char125 \message{local:\the\spacefactor}\par\endgroup
        a.\char125 \message{restored:\the\spacefactor}\par
        """#)
        XCTAssertEqual(result.messages, ["code:0", "initial:3000", "explicit:3000", "local:1000", "restored:3000"])
    }

    func testScopedWideCaseCodeAssignments() throws {
        let result = try evaluate(#"""
        \lccode931=97\relax
        \begingroup
          \lccode931=98 \global\uccode963=256\relax
          \lowercase{\message{Σ}}
        \endgroup
        \lowercase{\message{Σ}}\uppercase{\message{σ}}
        \message{\the\lccode931,\the\uccode963}
        """#)
        XCTAssertEqual(result.messages, ["b", "a", "Ā", "97,256"])
        for value in [55296, 1114112] {
            XCTAssertThrowsError(try evaluate("\\uccode931=\(value)\\relax"))
            XCTAssertThrowsError(try evaluate("\\lccode\(value)=65\\relax"))
        }
    }

    func testNewlineCharacterIsASCIIOrDisabled() throws {
        let result = try evaluate(#"""
        \newlinechar=-257\relax\message{\the\newlinechar}
        \newlinechar=127\relax\message{\the\newlinechar}
        \newlinechar=65\relax\message{XAY}
        """#)
        XCTAssertEqual(result.messages, ["-257", "127", "X\nY"])
        for code in [128, 201, 27700] {
            XCTAssertThrowsError(try evaluate("\\newlinechar=\(code)\\relax")) {
                XCTAssertTrue(String(describing: $0).contains("Invalid \\newlinechar"))
            }
        }
    }

    func testEndLineCharacterIsASCIIOrDisabled() throws {
        for code in [-1, 10, 127] {
            let result = try evaluate("\\begingroup\\endlinechar=\(code)\\relax\\message{\\the\\endlinechar}\\endgroup")
            XCTAssertEqual(result.messages, [String(code)])
        }
        for code in [128, 201, 255, 256, 27700] {
            XCTAssertThrowsError(try evaluate("\\endlinechar=\(code)\\relax")) {
                XCTAssertTrue(String(describing: $0).contains("Invalid \\endlinechar"))
            }
        }
    }

    func testDefinedActiveCharactersInByteRange() throws {
        // LuaTeX and LuaHBTeX 1.18.0 with a LaTeX format. A zero lccode
        // leaves the original character intact, so test NUL separately.
        let nul = #"\begingroup\catcode0=13\relax\ifdefined^^@\message{0}\fi\endgroup"#
        let probes = (1...255).map { code in
            #"\begingroup\lccode126=\#(code)\relax\lowercase{\endgroup\ifdefined~}\message{\#(code)}\fi"#
        }
        let result = try evaluate(([nul] + probes).joined(separator: "\n"))
        XCTAssertEqual(result.messages, ["0", "9", "12", "13", "32", "39", "95", "126", "173"])
    }

    func testUnicodeClassCategoriesAndActiveFormFeed() throws {
        let result = try evaluate(#"""
        \message{\the\catcode0,\the\catcode9,\the\catcode10,\the\catcode11,\the\catcode12,\the\catcode13,\the\catcode31,\the\catcode127}
        \message{\the\catcode128,\the\catcode173,\the\catcode201,\the\catcode215}
        \begingroup
        \def\par{\message{paragraph}}\def\-{\message{soft}}
        ^^L
        \#("\u{c}")
        ^^ad
        \endgroup
        """#)
        XCTAssertEqual(result.messages, ["15,10,12,15,13,5,15,15", "12,13,11,12",
                                         "paragraph", "paragraph", "soft"])
        var inputs = files(#"\message{\the\catcode12}"#)
        inputs["main.tex"] = "\\catcode12=12\\relax\n" + (inputs["main.tex"] ?? "")
        let custom = try LuaTeXRegisters.evaluate(entry: "main.tex", files: inputs, generation: 33, checkpoint: {})
        XCTAssertEqual(custom.messages, ["12"])
        for source in [#"\def\sample{A^^00B}"#, #"\def\sample{^^E9}"#] {
            XCTAssertThrowsError(try evaluate(source)) {
                XCTAssertTrue(String(describing: $0).contains("Invalid input character"))
            }
        }
    }

    func testAdjacentLatinScalarsInDiagnosticsAndUnbracedFileNames() throws {
        var inputs = files(#"""
        \message{CAFÉ»}\message{^^c9^^bb}\typeout{CAFÉ»}
        \input CAFÉ».tex \relax
        \input CAF^^c9^^bb.tex \relax
        \input{CAFÉ».tex}
        \input CAFɻ.tex \relax
        """#)
        // C9 BB would decode to a single U+027B if treated as UTF-8 bytes.
        inputs["CAFÉ».tex"] = #"\message{two scalars}"#
        inputs["CAFɻ.tex"] = #"\message{one scalar}"#
        let result = try LuaTeXRegisters.evaluate(entry: "main.tex", files: inputs, generation: 30, checkpoint: {})
        XCTAssertEqual(result.messages, ["CAFÉ»", "É»", "CAFÉ»", "two scalars",
                                         "two scalars", "two scalars", "one scalar"])
        XCTAssertThrowsError(try evaluate(#"\errmessage{CAFÉ»}"#)) {
            XCTAssertTrue(String(describing: $0).hasSuffix("CAFÉ»"), String(describing: $0))
        }
    }

    func testAdjacentLatinScalarsSurviveAllThreeEscapeWidths() throws {
        let result = try evaluate(#"""
        \message{^^c3^^a9}
        \message{^^^^00c3^^^^00a9}
        \message{^^^^^^0000c3^^^^^^0000a9}
        """#)
        XCTAssertEqual(result.messages, ["Ã©", "Ã©", "Ã©"])
    }

    func testReplacementSpellingAndLiveParameters() throws {
        _ = try evaluate(##"""
        \def\Q{q}
        \def\!{bang}
        \def\ {control space}
        \let\~\ProbeMissingControl
        \def~{active}
        \def\ProbeActive{X~Y}
        \def\ProbeSpaces{ A \Q B\!C\ D\ProbeUnseen}
        \def\ProbeHash#1/#2\relax{[#2]{#1}##\#}
        \def\ProbeNinth#1#2#3#4#5#6#7#8#9{#9:#1:#9}
        \protected\long\def\ProbeLong#1{\par P#1\par {\par}\par}
        \let\ProbeParAlias=\par
        \long\def\ProbeParAliasBody{\ProbeParAlias\par x}
        \def\ProbeUTF{日本語é é 🙂}
        \directlua{
          query = token.get_macro
          slash, hash, tilde = "\detokenize{\092}", "\detokenize{\035}", "\detokenize{\126}"
          if not (query("ProbeSpaces") == " A " .. slash .. "Q B" .. slash .. "!C" .. slash .. " D" .. slash .. "ProbeUnseen ") then bad() end
          if not (query("ProbeHash") == "[" .. hash .. "2]{" .. hash .. "1}" .. hash .. hash .. slash .. hash) then bad() end
          if not (query("ProbeNinth") == hash .. "9:" .. hash .. "1:" .. hash .. "9") then bad() end
          if not (query("ProbeLong") == "P" .. hash .. "1{}") then bad() end
          if not (query("ProbeParAliasBody") == slash .. "ProbeParAlias x") then bad() end
          if not (query("!") == "bang" and query(" ") == "control space") then bad() end
          if token.is_defined(tilde) or not (query("ProbeActive") == "X" .. tilde .. "Y") then bad() end
          if not (query("ProbeUTF") == "\detokenize{\230\151\165\230\156\172\232\170\158\195\169} e\detokenize{\204\129} \detokenize{\240\159\153\130}") then bad() end
          snow = "\detokenize{\226\152\131}"
        }
        \def\~{control tilde}
        \directlua{if not (query(tilde) == "control tilde") then bad() end}
        \begingroup
          \catcode81=12 \catcode33=11
          \directlua{
            if not (query("ProbeSpaces") == " A " .. slash .. "QB" .. slash .. "! C" .. slash .. " D" .. slash .. "ProbeUnseen ") then bad() end
          }
        \endgroup
        \begingroup
          \catcode33=6
          \gdef\ProbeAlternate!1{!1!!}
        \endgroup
        \directlua{if not (query("ProbeAlternate") == "!1!!") then bad() end}
        \begingroup
          \escapechar=33
          \directlua{if not (query("ProbeSpaces") == " A !Q B!!C! D!ProbeUnseen ") then bad() end}
          \escapechar=9731
          \directlua{if not (query("ProbeSpaces") == " A " .. snow .. "Q B" .. snow .. "!C" .. snow .. " D" .. snow .. "ProbeUnseen ") then bad() end}
          \escapechar=0
          \directlua{if not (query("ProbeSpaces") == " A ") then bad() end}
          \escapechar=-1
          \directlua{if not (query("ProbeSpaces") == " A Q B!C DProbeUnseen ") then bad() end}
        \endgroup
        \directlua{
          if not (query("ProbeSpaces") == " A " .. slash .. "Q B" .. slash .. "!C" .. slash .. " D" .. slash .. "ProbeUnseen ") then bad() end
        }
        """##)
    }

    func testQueriesDoNotInternExpandOrChangeMeaning() throws {
        _ = try evaluate(#"""
        \count500=7\relax
        \def\ProbeAssignment{\advance\count500 by 5\relax}
        \let\ProbeSaved=\ProbeAssignment
        \ifcsname ProbeUnseen\endcsname\errmessage{unexpected name}\fi
        \directlua{
          for i=1,2 do
            if token.is_defined("ProbeUnseen") or token.get_macro("ProbeUnseen") then bad() end
            if not (token.get_macro("ProbeAssignment") and tex.getcount(500) == 7) then bad() end
          end
        }
        \ifcsname ProbeUnseen\endcsname\errmessage{lookup created name}\fi
        \ifx\ProbeSaved\ProbeAssignment\else\errmessage{lookup changed meaning}\fi
        \begingroup
          \expandafter\relax\csname ProbeCreated\endcsname
          \directlua{
            if not (token.is_defined("ProbeCreated") and token.get_macro("ProbeCreated") == nil) then bad() end
          }
        \endgroup
        \directlua{if token.is_defined("ProbeCreated") then bad() end}
        \ProbeAssignment
        \ifnum\count500=12\relax\else\errmessage{assignment was changed}\fi
        """#)
    }

    func testExpandableChunkMayRunWhileScanningAnAssignment() throws {
        _ = try evaluate(#"""
        \def\Probe{A\relax B}
        \escapechar=33\relax
        \escapechar=1114112\directlua{seen=token.get_macro("Probe")}
        \directlua{if not (seen=="A!relax B") then bad() end}
        """#)
    }

    func testWideScalarsAndTokenIdentityAreLocalToTheBridge() throws {
        let source = #"""
        \def\A{^^e9}\def\B{é}\def\C{^^c3^^a9}
        \ifx\A\B\else\errmessage{one scalar}\fi
        \ifx\A\C\errmessage{two scalars}\fi
        \def\D{^^^^00e9^^^^0100^^^^^^01f642}
        \def\E{éĀ🙂}
        \ifx\D\E\else\errmessage{wide scalars}\fi
        \catcode0=12\relax
        \def\Middle{A^^00B}\def\First{^^00B}
        \lccode63=233\relax \lowercase{\def\Lower{?}}
        \directlua{
          local q=token.get_macro
          if not (q("D")==q("E") and q("Lower")==q("A")) then bad() end
          if not (q("Middle")=="A" and q("First")=="") then bad() end
        }
        """#
        _ = try evaluate(source)
        for invalid in ["^^^^d800", "^^^^dfff", "^^^^^^110000", "^^^^12"] {
            XCTAssertThrowsError(try evaluate("\\def\\Bad{" + invalid + "}")) {
                XCTAssertTrue(($0 as? EngineDiagnostic)?.reason.contains("hexadecimal escape") == true)
            }
        }
    }

    func testReservedNamesAndUnsupportedBodiesProduceDiagnostics() throws {
        for (source, reason) in [
            (#"\directlua{token.is_defined("baren@formatpar")}"#, "Reserved control sequence name"),
            (#"\directlua{token.get_macro("g__baren_probe")}"#, "Reserved control sequence name"),
            (#"\makeatletter\let\Probe=\baren@formatpar\makeatother\directlua{token.is_defined("Probe")}"#,
             "Reserved control sequence meaning"),
            (#"\catcode233=6 \def\P é1{é1}\directlua{token.get_macro("P")}"#, "Unsupported token"),
            (#"\makeatletter\def\Probe{\baren@formatpar}\makeatother\directlua{token.get_macro("Probe")}"#,
             "Unsupported token"),
            (#"\directlua{token.get_macro("\detokenize{\195\169}")}"#, "Non-ASCII control sequence name"),
            (#"\def\Probe{\relax}\escapechar=1114112\relax\directlua{token.get_macro("Probe")}"#,
             "Invalid escape character"),
        ] {
            XCTAssertThrowsError(try evaluate(source)) {
                let diagnostic = $0 as? EngineDiagnostic
                XCTAssertTrue(diagnostic?.reason.contains(reason) == true, String(describing: $0))
                XCTAssertFalse(diagnostic?.reason.contains("baren@formatpar") == true)
            }
        }
    }

    func testTokenAccessExpiresAndChecksCancellationDuringSerialization() throws {
        enum Interrupted: Error { case now }
        var retained: ExperimentalTeXRegisters?
        let manyTokens = String(repeating: "A", count: 2048)
        let project = files("\\def\\Probe{" + manyTokens + "}\n\\directlua{first}\n\\directlua{second}")
        XCTAssertThrowsError(try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: project) { source, access in
            let name = Array("Probe".utf8)
            if String(decoding: source, as: UTF8.self) == "first" {
                XCTAssertTrue(try access.tokenIsDefined(name))
                retained = access
            } else {
                XCTAssertThrowsError(try XCTUnwrap(retained).tokenIsDefined(name))
                retained = access
                _ = try access.tokenMacro(name, checkpoint: { throw Interrupted.now })
            }
        }) { XCTAssertTrue($0 is Interrupted) }
        XCTAssertThrowsError(try XCTUnwrap(retained).tokenMacro(Array("Probe".utf8), checkpoint: {}))
    }

    func testRegistersAndQueriesShareDispatchLimit() throws {
        XCTAssertThrowsError(try evaluate(#"""
        \directlua{for i=1,4096 do token.is_defined("relax") end; tex.getcount(500)}
        """#)) { XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .dispatchLimit) }
    }
}
