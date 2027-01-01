import BarenCore
import BarenLua
import BarenLuaBridge
import XCTest

final class InputCallbackTests: XCTestCase {
    private func files(_ body: String, child: String = "") -> [String: String] {
        ["main.tex": "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}\n",
         "probe.cls": "", "nested.tex": child, "empty.tex": ""]
    }

    private func evaluate(_ body: String, child: String = "", enabled: Bool = true) throws -> EngineResult {
        try LuaTeXRegisters.evaluate(entry: "main.tex", files: files(body, child: child), generation: 515,
                                    nodeMetadata: true, inputBufferCallback: enabled, checkpoint: {})
    }

    private func withTokenRuns(_ body: String, filters: Bool = false) throws -> EngineResult {
        try LuaTeXRegisters.evaluate(entry: "main.tex", files: files(body), generation: 516,
                                    inputBufferCallback: filters, tokenRuns: true, checkpoint: {})
    }

    func testRunsKeepSpaceTokensInParagraphsAndMeasuredBoxes() throws {
        for (list, spaces) in [(#"\directlua{x=1}\count500=1\relax"#, 0),
                               (#"\directlua{x=1} \count500=1\relax"#, 1),
                               (#"\directlua{x=1} \directlua{x=2} "#, 2)] {
            let doc = try withTokenRuns(#"""
            \toks600={\#(list)}
            \setbox0=\hbox{AB}\setbox1=\hbox{A B}
            \setbox2=\hbox{A\directlua{tex.runtoks(600)}B}
            \message{\number\wd0}\message{\number\wd1}\message{\number\wd2}
            \noindent A\directlua{tex.runtoks(600)}B\par
            """#)
            let widths = doc.messages.compactMap { Int($0) }
            guard widths.count == 3 else { return XCTFail("Missing measured widths") }
            XCTAssertGreaterThan(widths[1], widths[0])
            XCTAssertEqual(widths[2], widths[0] + spaces * (widths[1] - widths[0]))
            let text = doc.events.compactMap { event -> String? in
                if case .text(let value, _) = event { return value }
                return nil
            }.joined()
            XCTAssertTrue(text.contains("A" + String(repeating: " ", count: spaces) + "B"))
        }
    }

    func testRunsDoNotEnterOutputOrDelayedWrites() {
        let run = #"\directlua{tex.runtoks(600)}"#
        let cases = [
            #"\makeatletter\let\SavedOut\@opcol\def\@opcol{\SavedOut\#(run)}A\newpage\let\@opcol\SavedOut B"#,
            #"\AddToHook{shipout/before}{\#(run)}A\newpage B"#,
            #"\def\Late{\#(run)}\AddToHook{shipout/after}{\aftergroup\Late}A\newpage B"#,
            #"\vsize=40pt\output{\#(run)\shipout\box255}\hbox{A}\penalty-10000"#,
            #"A\write16{\#(run)}\newpage B"#
        ]
        for body in cases {
            XCTAssertThrowsError(try withTokenRuns(#"\toks600={\count182=0\relax}"# + body)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported experimental token run context"))
            }
        }
    }

    func testNumericRunReturnsNoValuesAndSharesTheTeXSaveStack() throws {
        _ = try withTokenRuns(#"""
        \count500=10\relax \dimen501=3sp\relax
        \toks600={\count500=21\relax \directlua{inner=tex.getcount(500)}
          \dimen501=4pt\relax \count500=25\relax}
        \begingroup
        \directlua{
          local before=tex.getcount(500)
          local function zero(...) return not (...) end
          if not zero(tex.runtoks(600)) then bad() end
          if not (before==10 and inner==21 and tex.getcount(500)==25 and tex.getdimen(501)==262144) then bad() end
        }
        \directlua{if not (tex.getcount(500)==25) then bad() end}
        \endgroup
        \directlua{if not (tex.getcount(500)==10 and tex.getdimen(501)==3) then bad() end}
        """#)
    }

    func testRunCallsTheSameClosureAgainWithoutReadingAnotherLine() throws {
        _ = try withTokenRuns(#"""
        \toks600={\directlua{if not (callback.find(key)("inner")=="ok") then bad() end}}
        \directlua{
          key="process_input_buffer"
          local events=""
          local function line(text)
            if text=="outer" then
              events=events.."A"
              tex.runtoks(600)
              events=events.."C"
            elseif text=="inner" then events=events.."B"
            else return text end
            return "ok"
          end
          callback.register(key,line)
          if not (callback.find(key)("outer")=="ok" and events=="ABC") then bad() end
          callback.register(key,nil)
        }
        """#, filters: true)
    }

    func testRunDispatchAndSubsequentReadsUseTheCurrentRegister() throws {
        _ = try withTokenRuns(#"""
        \toks600={\directlua{a=tex.getcount(501)}\count501=11\relax\directlua{b=tex.getcount(501)}}
        \count501=7\relax
        \directlua{run=tex.runtoks run(600)}
        \toks600={\count501=12\relax}
        \directlua{run(600) if not (a==7 and b==11 and tex.getcount(501)==12) then bad() end}
        \toks600={}
        \directlua{run(600) if not (tex.getcount(501)==12) then bad() end}
        """#)
    }

    func testTokenRunsRequireExplicitConsentAndDoNotNest() throws {
        _ = try evaluate(#"\directlua{if tex.runtoks then bad() end}"#)
        for body in [
            #"\toks600={\directlua{tex.runtoks(601)}}\directlua{tex.runtoks(600)}"#,
            #"\toks600={\input{nested.tex}}\directlua{tex.runtoks(600)}"#,
            #"\toks600={\count500=3}\directlua{tex.runtoks(600)}"#,
            #"\toks600={\directlua{\input{nested.tex}}}\directlua{tex.runtoks(600)}"#,
            #"\def\foo{\count500=3\relax}\toks600={\foo}\directlua{tex.runtoks(600)}"#,
            #"\directlua{tex.runtoks(600,601)}"#,
            #"\directlua{tex.runtoks(-1)}"#,
            #"\directlua{tex.runtoks(32768)}"#,
            #"\directlua{tex.runtoks(1.5)}"#,
            #"\edef\result{\directlua{tex.runtoks(600)}}"#,
            #"\expandafter\relax\directlua{tex.runtoks(600)}"#,
            #"\afterassignment\relax\directlua{tex.runtoks(600)}"#,
            #"\count500=1\directlua{tex.runtoks(600)}\relax"#,
            #"\global\directlua{tex.runtoks(600)}\count500=1\relax"#
        ] {
            XCTAssertThrowsError(try withTokenRuns(body), body)
        }
        XCTAssertThrowsError(try withTokenRuns(#"""
        \directlua{callback.register("process_input_buffer",function(l) tex.runtoks(600) return l end)}
        A
        """#, filters: true)) { XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .permission) }
    }

    func testTokenRunLengthAndDispatchLimitsIncludeTheNestedChunk() throws {
        let source = #"\toks600={"# + String(repeating: #"\relax"#, count: 4096)
        _ = try withTokenRuns(source + #"}\let\run=\directlua\run{tex.runtoks(600)}"#)
        XCTAssertThrowsError(try withTokenRuns(source + #"\relax}\directlua{tex.runtoks(600)}"#)) {
            XCTAssertTrue(String(describing: $0).contains("exceeds 4096 tokens"), String(describing: $0))
        }
        XCTAssertThrowsError(try withTokenRuns(#"""
        \toks600={\directlua{tex.getcount(500)}}
        \directlua{
          for i=1,4095 do tex.getcount(500) end
          tex.runtoks(600)
        }
        """#)) { XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .dispatchLimit) }
    }

    func testTokenRunNestedAccessExpiresAtTheEndOfItsChunk() throws {
        var expired: ExperimentalTeXRegisters?
        var outer: ExperimentalTeXRegisters?
        _ = try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: files(#"""
        \toks600={\directlua{inner}}
        \directlua{outer}
        """#)) { bytes, access in
            outer = access
            XCTAssertEqual(bytes, Array("outer".utf8))
            try access.runTokenList(600) { chunk, inner in
                expired = inner
                XCTAssertEqual(chunk, Array("inner".utf8))
                XCTAssertThrowsError(try inner.runTokenList(600) { _, _ in XCTFail() })
                XCTAssertThrowsError(try access.runTokenList(600) { _, _ in XCTFail() })
                try inner.write(.count, at: 500, value: 13, explicitlyGlobal: false)
            }
            let prior = try XCTUnwrap(expired)
            XCTAssertThrowsError(try prior.read(.count, at: 500))
            XCTAssertEqual(try access.read(.count, at: 500), 13)
        }
        let prior = try XCTUnwrap(outer)
        XCTAssertThrowsError(try prior.runTokenList(600) { _, _ in XCTFail() })
    }

    func testRegistrationAndReplacementBeforeTokenization() throws {
        let result = try evaluate(#"""
        \def\expect#1.{\message{observed #1}}
        \directlua{
          key="process_input_buffer"
          calls=0
          local function change(line)
            calls=calls+1
            if line=="CHANGE" then return "new." end
            return line
          end
          if not (callback.find(key)==nil and callback.register(key,change)==28
            and callback.find(key)==change) then bad() end
        }
        \expect%
        CHANGE
        \directlua{if not (calls==3 and callback.register(key,nil)==28) then bad() end}
        \expect%
        CHANGE.
        \directlua{if not (calls==3 and callback.find(key)==nil) then bad() end}
        """#)
        XCTAssertTrue(result.messages.contains("observed new"))
        XCTAssertTrue(result.messages.contains("observed CHANGE"))
    }

    func testLineReadsUseLiveRegistersAndCurrentRegistration() throws {
        _ = try evaluate(#"""
        \count500=1\relax
        \directlua{
          key="process_input_buffer"
          local get=tex.getcount
          local set=tex.setcount
          callback.register(key,function(line)
            if line=="ONE" then
              if not (get(500)==1) then bad() end
              set(500,2)
              callback.register(key,function(next)
                if next=="TWO" then
                  if not (get(500)==3 and token.get_macro("Found")=="ok"
                      and node.type(node.id("glyph"))=="glyph") then bad() end
                  set(500,4)
                  callback.register(key,false)
                  return ""
                end
                return next
              end)
              return ""
            end
            return line
          end)
        }
        ONE
        \ifnum\count500=2\relax\else\errmessage{missed first write}\fi
        \def\Found{ok}\count500=3\relax
        TWO
        \ifnum\count500=4\relax\else\errmessage{missed second write}\fi
        \directlua{if not (callback.find(key)==false) then bad() end}
        % 日本語
        """#)
    }

    func testPhysicalReadsNestedFilesAndEndInput() throws {
        let source = files("\\directlua{on}\n%before   \n%tail\t  \n%space \t \n\\input nested.tex\n" +
                           "\\input empty.tex\n\\message{last}\n\\directlua{off}\n%after",
                           child: "\\message{first}\r\nREPLACE  \r\n\n%afterblank \r\\endinput\nIGNORED\n")
        var active = false
        var lines: [String] = []
        let result = try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: source, filterInputLine: { bytes, _ in
            let line = String(decoding: bytes, as: UTF8.self)
            guard active else { return bytes }
            lines.append(line)
            return line == "REPLACE" ? Array(#"\message{replacement}"#.utf8) : bytes
        }) { bytes, _ in
            active = bytes == Array("on".utf8)
        }
        XCTAssertFalse(active)
        XCTAssertEqual(lines, ["%before", "%tail\t", "%space \t", "\\input nested.tex", "\\message{first}",
                               "REPLACE", "", "%afterblank", "\\endinput", "\\input empty.tex",
                               "\\message{last}", "\\directlua{off}"])
        XCTAssertEqual(result.messages.filter { ["first", "replacement", "last"].contains($0) },
                       ["first", "replacement", "last"])
    }

    func testReaderPreservesLocationsAndExpiresHandles() throws {
        var previous: ExperimentalTeXRegisters?
        var lineCount = 0
        let source = files(#"\input nested.tex"#, child: "%one\n%two\nCHANGE\n%unused")
        XCTAssertThrowsError(try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: source, filterInputLine: {
            bytes, registers in
            if let previous { XCTAssertThrowsError(try previous.read(.count, at: 500)) }
            previous = registers
            lineCount += 1
            return bytes == Array("CHANGE".utf8) ? Array(#"\NoSuchCommandXYZ"#.utf8) : bytes
        }) { _, _ in XCTFail("Unexpected chunk") }) {
            let error = $0 as? EngineDiagnostic
            XCTAssertEqual(error?.point.file, "nested.tex")
            XCTAssertEqual(error?.point.line, 3)
        }
        XCTAssertEqual(lineCount, 6)
        let expired = try XCTUnwrap(previous)
        XCTAssertThrowsError(try expired.read(.count, at: 500))
    }

    func testFailedReadCannotLeakRegisterAccessOrReadAhead() throws {
        enum Stop: Error { case now }
        var expired: ExperimentalTeXRegisters?
        XCTAssertThrowsError(try TeXEngine.evaluateWithLuaChunks(entry: "main.tex",
            files: files("STOP\nUNUSED"), filterInputLine: { bytes, registers in
                XCTAssertNil(expired)
                if bytes == Array("STOP".utf8) {
                    expired = registers
                    throw Stop.now
                }
                return bytes
            }) { _, _ in XCTFail("Unexpected chunk") }) { XCTAssertTrue($0 is Stop) }
        let old = try XCTUnwrap(expired)
        XCTAssertThrowsError(try old.read(.count, at: 500))
        for invalid: [UInt8] in [[13], [10], [255]] {
            XCTAssertThrowsError(try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: files(""),
                filterInputLine: { _, _ in invalid }) { _, _ in }) { XCTAssertTrue($0 is EngineDiagnostic) }
        }
    }

    func testDisabledRegistrationAndActiveByteRestrictions() throws {
        let setup = #"\directlua{callback.register('process_input_buffer',function(line) return line end)}"#
        XCTAssertThrowsError(try evaluate(setup, enabled: false))
        _ = try evaluate("% 日本語\n" + setup + "\n% comment")
        XCTAssertThrowsError(try evaluate(setup + "\n% 日本語")) {
            XCTAssertEqual(($0 as? LuaError)?.stage, .runtime)
        }
        _ = try evaluate(#"\directlua{if not (callback.find('process_input_buffer')==nil) then bad() end}"#)
    }

    func testChunksAndLineCallbacksShareOneDispatchLimit() throws {
        XCTAssertThrowsError(try evaluate(#"""
        \directlua{
          for i=1,4095 do tex.getcount(500) end
          callback.register("process_input_buffer",function(line) tex.getcount(500) return line end)
        }
        % one
        % two
        """#)) {
            XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .dispatchLimit)
        }
    }
}
