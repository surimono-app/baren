import Foundation
import XCTest
@testable import BarenCore

final class TypesettingRequirementTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source])
    }

    func testOnlyAnExecutedPrimitiveIdentifiesAProfileRequirement() throws {
        for (input, expected, reason) in [
            (#"\jfont\textface=upjisr-h at 10pt"#, TypesettingRequirement.japaneseFontDefinition, "Unsupported font definition"),
            (#"\tfont\textface=upjisr-v at 10pt"#, .japaneseFontDefinition, "Unsupported font definition"),
            (#"\def\useimage{\pdfximage}\useimage{one.png}"#, .directPDFImage, #"Unsupported control sequence \pdfximage"#),
            (#"\pdfstartlink goto name{a}"#, .directPDFNavigation, "PDF links require direct PDF output"),
            (#"\pdfdest name{a}xyz"#, .directPDFNavigation, #"Unsupported control sequence \pdfdest"#),
            (#"\pdfoutline goto name{a}{A}"#, .directPDFNavigation, #"Unsupported control sequence \pdfoutline"#)
        ] {
            XCTAssertThrowsError(try compile(input)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.requirement, expected)
                XCTAssertEqual(d.reason, reason)
                do {
                    let data = try JSONEncoder().encode(d)
                    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    XCTAssertEqual(Set(fields.keys), ["point", "reason", "inputStack"])
                } catch { XCTFail(String(describing: error)) }
            }
        }
        _ = try compile(#"\def\pdfximage{A}\def\jfont{B}\pdfximage\jfont"#)
        _ = try compile(#"\def\pdfdest{A}\pdfdest\iffalse\pdfstartlink\fi"#)
        for input in [#"\errmessage{Unsupported font definition}"#, #"\undefinedmacro"#] {
            XCTAssertThrowsError(try compile(input)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertNil(d.requirement)
            }
        }
    }

    func testFormatOriginRequiresAnOptionlessTopLevelClass() throws {
        let required = #"\NeedsTeXFormat{pLaTeX2e}"#
        let root = #"\documentclass{port}"#
        let expected: [(String, String, String, BarenEngineProfile, Bool)] = [
            (root, required, "", .standard, true),
            (#"\documentclass[platex]{port}"#, required, "", .standard, false),
            (#"\documentclass[platex,uplatex]{port}"#, required, "", .standard, false),
            (#"\PassOptionsToClass{a4paper}{port}"# + root, required, "", .standard, false),
            (#"\AddToHook{class/before}{\PassOptionsToClass{a4paper}{port}}"# + root, required, "", .standard, false),
            (#"\makeatletter\let\pushfile\@pushfilename"# +
             #"\def\@pushfilename{\PassOptionsToClass{platex,uplatex}{port}\pushfile}\makeatother"# + root,
             required, "", .standard, false),
            (root + "[2020/01/01]", required, "", .standard, false),
            (root, required, "", .pdfTeX, false),
            (root, required, "", .dvi, false),
            (root, #"\NeedsTeXFormat{Other}"#, "", .standard, false),
            (root, #"\errmessage{Unsupported format name}"#, "", .standard, false),
            (root, #"\RequirePackage{harbor}"#, required, .standard, false),
            (root, #"\LoadClass{harbor}"#, required, .standard, false),
            (#"\PassOptionsToClass{platex,uplatex}{harbor}"# + root,
             #"\LoadClass{harbor}\relax"# + required, "", .standard, false),
            (root, #"\input{harbor.tex}"#, required, .standard, false),
            (#"\input{harbor.tex}"#, required, root, .standard, false),
            (#"\def\issue{"# + root + #"}\issue"#, required, "", .standard, false),
            (#"\documentclass{port}"#, #"\input{harbor.tex}"#, required + " Z", .standard, false),
            (#"\AddToHook{class/port/before}{"# + required + "}" + root, "", "", .standard, false),
            (root, #"\def\probe{"# + required + #"}\probe"#, "", .standard, false),
            (required + root, "", "", .standard, false)
        ]
        for (start, body, inner, profile, unqualified) in expected {
            let files = ["main.tex": start + #"\begin{document}A\end{document}"#,
                         "port.cls": body, "harbor.sty": inner, "harbor.cls": inner, "harbor.tex": inner]
            do {
                let project = try ProjectInputs(files: files, distributionFiles: ["port.cls"])
                let job = EngineJob(project: project, engineProfile: profile, outputProduct: .events)
                _ = try job.run("main.tex")
                XCTFail("Expected a format failure for " + start + body)
            } catch let d as EngineDiagnostic {
                XCTAssertEqual(d.unqualifiedClassFormat, unqualified ? "pLaTeX2e" : nil, start + body)
                XCTAssertTrue(d.reason.contains("Unsupported format name"), start + body + ": " + d.reason)
                if unqualified {
                    XCTAssertEqual(d.point.file, "port.cls")
                    XCTAssertEqual(d.operation, .formatRequest)
                    XCTAssertNil(d.requirement)
                    let data = try JSONEncoder().encode(d)
                    let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    XCTAssertEqual(Set(wire.keys), ["point", "reason", "inputStack"])
                }
            }
        }
    }

    func testClassFormatRequiresTheDistributionReaderActuallyOpened() throws {
        let cls = #"\NeedsTeXFormat{pLaTeX2e}"#
        let start = #"\documentclass{port}\begin{document}A\end{document}"#
        let generate = #"""
        \IfFileExists{port.cls}{}{\errmessage{Missing class}}
        \immediate\openout15=port.cls\relax
        \immediate\write15{\string\NeedsTeXFormat{pLaTeX2e}}
        \immediate\closeout15\relax
        """#
        for (prefix, distribution) in [("", [String]()), (generate, ["port.cls"])] {
            let original = prefix.isEmpty ? cls : #"\errmessage{Read the original class}"#
            let project = try ProjectInputs(files: ["main.tex": prefix + start, "port.cls": original],
                                            distributionFiles: distribution)
            let job = EngineJob(project: project, engineProfile: .standard, outputProduct: .events)
            XCTAssertThrowsError(try job.run("main.tex")) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.point.file, "port.cls")
                XCTAssertEqual(d.operation, .formatRequest)
                XCTAssertNil(d.unqualifiedClassFormat, prefix.isEmpty ? "project" : "generated")
            }
        }
    }

    func testJapaneseFormatReportsOnlyAnExecutedClassChoice() throws {
        let required = #"\NeedsTeXFormat{pLaTeX2e}"#
        func run(_ option: String, _ body: String, _ profile: BarenEngineProfile = .standard) throws -> EngineResult {
            let source = #"\def\engine{uplatex}\documentclass["# + option + #"]{sample}\begin{document}A\end{document}"#
            return try TeXEngine.evaluate(
                entry: "main.tex", files: ["main.tex": source, "sample.cls": body], engineProfile: profile)
        }
        for (options, engine) in [("a4paper,platex", LaTeXEngine.pLaTeX), (#"\engine,11pt"#, .upLaTeX),
                                 (" uplatex , uplatex ", .upLaTeX)] {
            XCTAssertThrowsError(try run(options, required)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.requirement, .japaneseClass(engine))
                XCTAssertEqual(d.reason, "Unsupported format name")
                XCTAssertEqual(d.point.file, "sample.cls")
                do {
                    let encoded = try JSONEncoder().encode(d)
                    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
                    XCTAssertEqual(Set(fields.keys), ["point", "reason", "inputStack"])
                    XCTAssertEqual(fields["reason"] as? String, d.reason)
                } catch { XCTFail(String(describing: error)) }
            }
            _ = try run(options, required, try XCTUnwrap(engine.engineProfile))
        }
        for option in ["", "paper=uplatex", "uplatex=false", "platex,uplatex", "uplatex,lualatex", "xplatex", "autodetect-engine"] {
            XCTAssertThrowsError(try run(option, required)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.reason, "Unsupported format name")
                XCTAssertNil(d.requirement)
            }
        }
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertThrowsError(try run("uplatex", required, profile)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertNil(d.requirement)
            }
        }
        for body in [#"\NeedsTeXFormat{Other}"#, #"\errmessage{Unsupported format name}"#] {
            XCTAssertThrowsError(try run("uplatex", body)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertNil(d.requirement)
            }
        }
        _ = try run("uplatex", #"\iffalse\NeedsTeXFormat{pLaTeX2e}\fi\NeedsTeXFormat{LaTeX2e}"#)
    }

    func testEarlyJapaneseFontsRespectTheEntireClassOption() throws {
        for (option, requirement) in [
            ("platex", TypesettingRequirement.japaneseClass(.pLaTeX) as TypesettingRequirement?),
            (#"\chosen"#, .japaneseClass(.upLaTeX)),
            ("platex,uplatex", nil), ("uplatex,pdflatex", nil), ("pdflatex", nil),
            ("uplatex=false", .japaneseFontDefinition), ("a4paper", .japaneseFontDefinition)
        ] {
            for command in [#"\jfont"#, #"\tfont"#] {
                let main = #"\def\chosen{uplatex}\documentclass["# + option + #"]{port}\begin{document}A\end{document}"#
                let cls = command + #"\kana=upjisr-h at 10pt \NeedsTeXFormat{pLaTeX2e}"#
                XCTAssertThrowsError(try TeXEngine.evaluate(
                    entry: "main.tex", files: ["main.tex": main, "port.cls": cls])) { error in
                    guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                    XCTAssertEqual(d.reason, "Unsupported font definition")
                    XCTAssertEqual(d.operation, .japaneseFontDefinition)
                    XCTAssertEqual(d.requirement, requirement)
                }
            }
        }
    }

    func testJapaneseEngineSelectionFollowsClassOptionsOnlyWhenLoaded() throws {
        for (declaration, wrapper, choice) in [
            (#"\PassOptionsToClass{platex}{port}\documentclass{port}"#, "", LaTeXEngine.pLaTeX as LaTeXEngine?),
            (#"\documentclass{cover}"#, #"\LoadClass[uplatex]{port}"#, .upLaTeX),
            (#"\documentclass{cover}"#, #"\LoadClass[platex]{port}"#, .pLaTeX),
            (#"\documentclass[platex]{cover}"#, #"\LoadClass[uplatex]{port}"#, nil),
            (#"\PassOptionsToClass{platex}{other}\documentclass[uplatex]{port}"#, "", .upLaTeX)
        ] {
            for first in [#"\NeedsTeXFormat{pLaTeX2e}"#, #"\jfont\kana=upjisr-h at 10pt"#] {
                let files = ["main.tex": declaration + #"\begin{document}A\end{document}"#,
                             "cover.cls": wrapper, "port.cls": first]
                XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: files)) { error in
                    guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                    XCTAssertEqual(d.point.file, "port.cls")
                    XCTAssertEqual(d.requirement, choice.map(TypesettingRequirement.japaneseClass))
                }
            }
        }
    }

    func testLateClassOptionChecksOnlyAnInferredProfile() throws {
        for (before, load, conflicts) in [
            (#"\PassOptionsToClass{platex}{port}"#, #"\LoadClass{port}"#, true),
            ("", #"\LoadClass[platex]{port}"#, true),
            ("", #"\LoadClass{port}\PassOptionsToClass{platex}{port}"#, true),
            ("", #"\LoadClass[uplatex]{port}"#, false),
            ("", #"\makeatletter\@namedef{ver@port.cls}{2024/01/01}\PassOptionsToClass{platex}{port}\LoadClass{port}"#, false),
            (#"\PassOptionsToClass{platex}{other}"#, #"\LoadClass{port}"#, false)
        ] {
            let main = before + #"\documentclass{cover}\begin{document}A\end{document}"#
            let files = ["cover.cls": #"\jfont\kana=upjisr-h at 10pt "# + load,
                         "port.cls": #"\NeedsTeXFormat{pLaTeX2e}"#]
            func render(inferred: Bool) throws {
                let inputs = try HostInputs(entry: "main.tex", source: .text(main),
                                            dependencyLimit: 4, probeLimit: 32) { name, _ in
                    files[name].map { (Data($0.utf8), false) }
                }
                inputs.validatesInferredJapaneseEngine = inferred
                let project = ProjectInputs.recording(.host(inputs), InputDependencies())
                _ = try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5,
                                             fontProfile: .computerModern, engineProfile: .upTeX)
            }
            if conflicts {
                XCTAssertThrowsError(try render(inferred: true)) { error in
                    let d = error as? EngineDiagnostic
                    XCTAssertEqual(d?.operation, .classEngineConflict)
                    XCTAssertTrue(d?.reason.contains("platex") == true)
                    XCTAssertNil(d?.requirement)
                }
            } else {
                try render(inferred: true)
            }
            try render(inferred: false)
        }
    }

    func testReportedClassAndPackageNamesCannotSelectACompatibilityRetry() throws {
        for (source, reason) in [
            (#"\ClassError{unsupported-layout}{Stop}{}"#, "Class unsupported-layout error: Stop"),
            (#"\PackageError{not supported}{Stop}{}"#, "Package not supported error: Stop"),
            (#"\def\report{\ClassError{harbor}{Unsupported layout}{}}\report"#, "Class harbor error: Unsupported layout")
        ] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.operation, .errorMessage)
                XCTAssertNil(d.requirement)
                XCTAssertEqual(d.reason, reason)
            }
        }
    }

    func testMessagesDoNotIdentifyAFormatFailure() throws {
        for (source, origin) in [
            (#"\errmessage{Unsupported format name}"#, EngineDiagnostic.Operation.errorMessage),
            (#"\NeedsTeXFormat{pLaTeX2e}"#, .formatRequest),
            (#"\NeedsTeXFormat{Other}"#, .formatRequest)
        ] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertNil(d.requirement)
                XCTAssertEqual(d.operation, origin)
                XCTAssertEqual(d.reason, "Unsupported format name")
                do {
                    let encoded = try JSONEncoder().encode(d)
                    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
                    XCTAssertEqual(Set(fields.keys), ["point", "reason", "inputStack"])
                } catch { XCTFail(String(describing: error)) }
            }
        }
    }

    func testJapaneseFormatUsesOnlyTheDocumentOptionsAlreadyInEffect() throws {
        let declaration = #"\documentclass[uplatex]{host}"#
        let requirement = #"\NeedsTeXFormat{pLaTeX2e}"#
        let document = #"\begin{document}A\end{document}"#
        let package = #"\usepackage{feature}"#
        for (source, file, expected) in [
            (requirement + declaration + document, "main.tex", nil as TypesettingRequirement?),
            (declaration + package + document, "feature.sty", .japaneseClass(.upLaTeX)),
            (#"\documentclass{host}\usepackage[uplatex]{feature}"# + document, "feature.sty", nil)
        ] {
            let files = ["main.tex": source, "host.cls": #"\NeedsTeXFormat{LaTeX2e}"#, "feature.sty": requirement]
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: files)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.point.file, file)
                XCTAssertEqual(d.reason, "Unsupported format name")
                XCTAssertEqual(d.requirement, expected)
            }
        }
    }

    func testStockMetricsAreRequestedOnlyByAnExecutedSupportedSelector() throws {
        let physical = #"\font\demo=cmr10 \demo A"#
        let nfss = #"\fontfamily{ptm}\selectfont A"#
        for (body, reason) in [
            (physical, "Unavailable physical text font: cmr10"),
            (nfss, "Font family ptm requires a supported stock text encoding")
        ] {
            XCTAssertThrowsError(try compile(body)) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.reason, reason)
                XCTAssertEqual(d.requirement, .stockTextFont)
                do {
                    let data = try JSONEncoder().encode(d)
                    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    XCTAssertEqual(Set(fields.keys), ["point", "reason", "inputStack"])
                } catch { XCTFail(String(describing: error)) }
            }
        }
        let source = #"\documentclass{baren}\begin{document}"# + physical + #"\end{document}"#
        _ = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        _ = try compile(#"\iffalse\font\demo=cmr10 \fi\font\local=barenroman \local A"#)
    }

    func testExecutedCMSelectorsRequestTheProfileWithoutReplacingMissingFaces() throws {
        let definition = #"""
        \DeclareFontFamily{T1}{cmr}{}
        \DeclareFontShape{T1}{cmr}{m}{n}{<->ecrm1000}{}
        \endinput
        """#
        for (encoding, family, physical) in [("OT1", "cmss", "cmss10"), ("T1", "cmr", "ecrm1000")] {
            let select = #"\usefont{"# + encoding + "}{" + family + "}{m}{n}A"
            let source = #"\documentclass{baren}\begin{document}"# + select + #"\end{document}"#
            let files = ["main.tex": source, "t1cmr.fd": definition]
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: files)) { error in
                guard let diagnostic = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(diagnostic.requirement, .stockTextFont)
                XCTAssertEqual(diagnostic.reason, "Rendering this NFSS face requires an unavailable font: "
                               + encoding + "/" + family + "/m/n")
            }
            let result = try Baren.compileProject(entry: "main.tex", files: files, fontProfile: .computerModern)
            XCTAssertTrue(result.document.pages.flatMap(\.runs).contains { $0.texFont == physical })
            _ = try compile(#"\iffalse "# + select + #"\fi A"#)
            if encoding == "T1" {
                for shapeFile in ["", definition.replacingOccurrences(of: "ecrm1000", with: "not-a-cm-font")] {
                    var incomplete = files
                    incomplete["t1cmr.fd"] = shapeFile
                    XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: incomplete,
                                                                 fontProfile: .computerModern)) { error in
                        XCTAssertNil((error as? EngineDiagnostic)?.requirement)
                    }
                }
            }
        }
        for input in [#"\usefont{OT1}{cmss}{m}{it}A"#, #"\usefont{OT1}{cmss}{q}{n}A"#,
                      #"\usefont{T1}{unknown}{m}{n}A"#, #"\usefont{T1}{cmr}{missing}{n}A"#,
                      #"\errmessage{Rendering this NFSS face requires an unavailable font: OT1/cmss/m/n}"#] {
            XCTAssertThrowsError(try compile(input), input) { error in
                guard let diagnostic = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertNil(diagnostic.requirement, input)
            }
        }
    }

    func testTheStockProfileLoadsTheDeclaredFamilyAndStillRequiresTheShape() throws {
        let source = #"\documentclass{baren}\begin{document}\fontfamily{ptm}\selectfont A\end{document}"#
        let definition = #"""
        \DeclareFontFamily{OT1}{ptm}{}
        \DeclareFontShape{OT1}{ptm}{m}{n}{<->ptmr7t}{}
        \endinput
        """#
        let input = ["main.tex": source, "ot1ptm.fd": definition]
        let output = try Baren.compileProject(entry: "main.tex", files: input, fontProfile: .computerModern)
        XCTAssertTrue(output.document.pages.flatMap(\.runs).contains { $0.texFont == "ptmr7t" })
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                     fontProfile: .computerModern)) { error in
            XCTAssertTrue(String(describing: error).contains("ot1ptm.fd"))
            XCTAssertNil((error as? EngineDiagnostic)?.requirement)
        }
    }

    func testUnknownStockNamesUnsupportedEncodingsAndErrorTextDoNotRequestAProfile() throws {
        for input in [
            #"\font\demo=missing \demo A"#,
            #"\font\demo=rm-lmunknown \demo A"#,
            #"\font\demo=regular \demo A"#,
            #"\fontencoding{OT1}\fontfamily{ppl}\selectfont A"#,
            #"\errmessage{Unavailable physical text font: cmr10}"#,
            #"\errmessage{Font family ptm requires a supported stock text encoding}"#
        ] {
            XCTAssertThrowsError(try compile(input), input) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertNil(d.requirement, input)
            }
        }
    }

    func testOnlyAMissingRequiredImageHasAnInputRequirement() throws {
        func run(_ body: String) throws {
            let source = #"\documentclass{baren}\begin{document}"# + "\n" + body + "\n" + #"\end{document}"#
            _ = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                         engineProfile: .pdfTeX)
        }
        try run(#"X\pdffilesize{absent.png}Y"#)
        for (body, missing) in [
            (#"\pdfximage{absent.png}"#, true),
            (#"\def\part{plot}\immediate\pdfximage{\part.png}"#, true),
            (#"\pdfximage{}"#, false),
            (#"\pdfximage{^^ff.png}"#, false),
            (#"\pdfximage{../outside.png}"#, false),
            (#"\pdfximage width 12pt {absent.png}"#, false),
            (#"\errmessage{Missing PDF image input}"#, false)
        ] {
            XCTAssertThrowsError(try run(body), body) { error in
                guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
                XCTAssertEqual(d.requirement, missing ? .missingImageInput : nil, body)
                if missing {
                    XCTAssertEqual(d.reason, "Missing PDF image input")
                    XCTAssertEqual(d.point.line, 2)
                    XCTAssertEqual(d.point.file, "main.tex")
                }
            }
        }
    }

    func testAQueuedCommandKeepsItsRequirementWithoutAFileFrame() throws {
        let job = EngineJob(project: try ProjectInputs(files: [:]))
        let origin = SourcePoint(file: "queued.tex", line: 17, column: 3)
        try job.push([TeXToken(symbol: .control("pdfstartlink"), point: origin)])
        XCTAssertThrowsError(try job.run("queued.tex", resumingPreamble: true)) { error in
            guard let d = error as? EngineDiagnostic else { return XCTFail(String(describing: error)) }
            XCTAssertEqual(d.point, origin)
            XCTAssertTrue(d.inputStack.isEmpty)
            XCTAssertEqual(d.requirement, .directPDFNavigation)
        }
    }

    func testMissingPhysicalDVIEncodingIsSeparateFromTheDiagnosticText() throws {
        let pages = try compile("Hello")
        XCTAssertThrowsError(try pages.classicDVI()) { error in
            guard let d = error as? BarenError else { return XCTFail(String(describing: error)) }
            XCTAssertEqual(d.requirement, .encodedDVIGlyph)
            XCTAssertNil(BarenError(d.description).requirement)
        }
    }
}
