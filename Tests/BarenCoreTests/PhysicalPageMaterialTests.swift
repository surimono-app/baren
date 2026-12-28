import BarenParagraph
import XCTest
@testable import BarenCore

final class PhysicalPageMaterialTests: XCTestCase {
    private let source = SourcePoint(file: "columns.tex", line: 1, column: 1)

    private func tokens(_ name: String) -> [TeXToken] {
        name.isEmpty ? [] : [TeXToken(symbol: .control(name), point: source)]
    }

    private func mark(_ name: String, _ number: Int = 0) -> ColumnMark {
        .tex(TeXPageMark(number: number, tokens: tokens(name)))
    }

    private func page(_ x: Int64, _ y: Int64, id: Int? = nil) -> BarenPage {
        var page = BarenPage(widthSP: 200, heightSP: 300)
        page.rules = [PageRule(xSP: x, ySP: y, widthSP: 1, heightSP: 1)]
        if let id {
            page.rules.append(PageRule(xSP: x + 1, ySP: y + 2, widthSP: 0, heightSP: 0, deferredIO: id))
        }
        return page
    }

    private func frame(_ rule: Int64 = 2, height: Int64 = 150) -> TwoColumnPageFrame {
        TwoColumnPageFrame(paperWidth: 200, paperHeight: 300, left: 9, originY: 14,
                           textWidth: 107, columnWidth: 50, columnHeight: height, ruleWidth: rule)
    }

    func testHeadingPrecedesBothColumnsAndCoordinatesFollowEachCopyOfAWrite() throws {
        let left = PageOutputMaterial(writes: [7, 4], marks: [mark("L")], outputMarks: TeXMarkSnapshot())
        var first = HeldPageColumn(page: page(10, 19, id: 7), material: left, hasFloatingMaterial: false)
        var second = page(11, 20, id: 7)
        let top = FullWidthPageTop(page: page(2, 3, id: 7), height: 25, writes: [7], marks: [mark("H")])
        var output = PageOutputMaterial(writes: [7], marks: [mark("R")], outputMarks: TeXMarkSnapshot())
        first.complete(with: &second, output: &output, frame: frame(), top: top)
        XCTAssertEqual(output.writes, [7, 7, 4, 7])
        let markNames = output.marks.compactMap { item -> String? in
            guard case .tex(let mark) = item else { return nil }
            return mark.tokens.first?.symbol.name
        }
        XCTAssertEqual(markNames, ["H", "L", "R"])
        let operations = try second.takeShippedOperations(output.writes, pageNumber: 13, marks: output.outputMarks)
        XCTAssertEqual(operations.map(\.page), [13, 13, 13, 13])
        XCTAssertEqual(operations.map(\.id), output.writes)
        XCTAssertEqual(operations.map(\.xSP), [12, 11, nil, 69])
        XCTAssertEqual(operations.map(\.ySP), [19, 46, nil, 47])
        XCTAssertEqual(operations[0].marks.first[0]?.first?.symbol.name, "L")
        XCTAssertEqual(second.rules.map(\.xSP), [11, 10, 62, 68])
        XCTAssertEqual(second.rules.map(\.ySP), [17, 44, 39, 45])
        XCTAssertEqual(second.rules.map(\.heightSP), [1, 1, 150, 1])
        XCTAssertEqual(second.paintOrder, (0..<4).map { PaintStep(kind: "rule", index: $0) })
    }

    func testEmptyFirstClassZeroMarkSuppressesRestorationAndOtherClassesStayLocal() {
        let saved = TeXMarkSnapshot(top: [0: tokens("leftTop"), 3: tokens("old")])
        let live = TeXMarkSnapshot(top: [0: tokens("rightTop"), 3: tokens("new")],
                                   first: [0: tokens("rightFirst")], bottom: [0: tokens("rightBottom")])
        for name in ["", "leftFirst"] {
            let left = PageOutputMaterial(writes: [], marks: [mark("numbered", 3), mark(name), mark("later")],
                                          outputMarks: saved)
            var first = HeldPageColumn(page: page(10, 19), material: left, hasFloatingMaterial: true)
            var second = page(10, 20)
            var output = PageOutputMaterial(writes: [], marks: [], outputMarks: live)
            first.complete(with: &second, output: &output, frame: frame(10), top: nil)
            XCTAssertEqual(output.outputMarks.top[0]?.first?.symbol.name, name.isEmpty ? "rightTop" : "leftTop")
            XCTAssertEqual(output.outputMarks.first[0]?.first?.symbol.name, name.isEmpty ? "rightFirst" : name)
            XCTAssertEqual(output.outputMarks.bottom[0]?.first?.symbol.name, "rightBottom")
            XCTAssertEqual(output.outputMarks.top[3]?.first?.symbol.name, "new")
            XCTAssertEqual(second.rules.map(\.xSP), [10, 59, 70])
        }
    }

    func testNoRuleWhenBodyHeightIsExhaustedAndUnclaimedPositionsAreRemoved() throws {
        let left = PageOutputMaterial(writes: [], marks: [], outputMarks: TeXMarkSnapshot())
        var first = HeldPageColumn(page: page(1, 2, id: 18), material: left, hasFloatingMaterial: false)
        var output = left
        var second = page(3, 4)
        first.complete(with: &second, output: &output, frame: frame(height: 0), top: nil)
        let operations = try second.takeShippedOperations([], pageNumber: 1, marks: output.outputMarks)
        XCTAssertTrue(operations.isEmpty)
        XCTAssertEqual(second.rules.map(\.xSP), [1, 60])
    }

    func testSpanningFloatsPackTheirIdentifyingDepthAndUseDifferentLastGlue() throws {
        let quota = FloatColumnLimits(topCount: 2, bottomCount: 1, totalCount: 3,
                                      topLimit: 0, bottomLimit: 0, floatPageMinimum: 0)
        let placement = FloatPlacement(type: 1, spanning: true, options: "t", boxWidth: nil, register: nil,
                                       pageSkips: .init(),
                                       floatSep: TeXGlue(), textSep: TeXGlue(), inTextSep: TeXGlue(),
                                       nextColumn: quota, minimumText: 0, minimumTextRatio: 0)
        let boxes = [1, 2].map { id in
            TypesetFloat(material: page(0, 0), height: 10, placement: placement, noBreak: false,
                         writes: [id], source: source, naturalWidth: 107)
        }
        let gaps = [41: TeXGlue(widthSP: 6, shrink: .init(amountSP: 3)),
                    42: TeXGlue(widthSP: 8, shrink: .init(amountSP: 1))]
        let top = try FullWidthPageTop.spanning(boxes, reserve: 32, glues: gaps, frame: frame())
        // Natural height 36, shrink the first gap by 3 and the last by 1.
        XCTAssertEqual(top.height, 32)
        XCTAssertEqual(top.page.rules.map(\.ySP), [0, 14])
        XCTAssertEqual(top.writes, [1, 2])
        XCTAssertTrue(top.marks.isEmpty)
    }

    private func checkColumnMarkNames(_ left: String, _ right: String,
                                      output: String, primitive: String,
                                      file: StaticString = #filePath, line: UInt = #line) throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}\twocolumn
        \let\savedtop\topmark \let\savedfirst\firstmark
        \def\showmarks#1{\write16{COL:#1/\topmark/\firstmark/\botmark/\savedtop/\savedfirst/\topmarks0/\firstmarks0/\botmarks0/\firstmarks3}}
        \#(left)\hbox{A}\showmarks{l}\newpage
        \#(right)\hbox{B}\showmarks{r}\newpage
        \immediate\showmarks{a}\hbox{C}\end{document}
        """#
        let files = ["main.tex": source]
        let live = try Baren.compile(entry: "main.tex", files: files)
        XCTAssertEqual(live.pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"], file: file, line: line)
        XCTAssertEqual(live.messages.filter { $0.hasPrefix("COL:") },
                       ["COL:l/" + output, "COL:r/" + output, "COL:a/" + primitive], file: file, line: line)
    }

    func testColumnHeadCommandsLeaveSavedAndNumberedPrimitivesAlone() throws {
        try checkColumnMarkNames(#"\mark{L}\mark{M}\marks3{N}"#, #"\mark{R}\mark{S}\marks3{T}\marks3{U}"#,
                                 output: "/L/S/M/R/M/R/S/T", primitive: "M/R/S/M/R/M/R/S/T")
        try checkColumnMarkNames(#"\mark{L}"#, "",
                                 output: "/L/L/L/L/L/L/L/", primitive: "L/L/L/L/L/L/L/L/")
    }

    func testEmptyLeftMarkDoesNotRebindTheHeadCommands() throws {
        let value = "Z/R/S/Z/R/Z/R/S/T"
        try checkColumnMarkNames(#"\mark{}\mark{Z}"#, #"\mark{R}\mark{S}\marks3{T}"#,
                                 output: value, primitive: value)
    }

    func testColumnHeadMarkReplacementKeepsLiteralParameterTokens() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}\twocolumn
        \def\literal{a##b}\def\pair{####}
        \hbox{X}\newpage\mark{##}\hbox{Y}\newpage
        \mark{a#b}\hbox{A}\write16{F:\firstmark/\ifx\firstmark\literal Y\else N\fi/\meaning\firstmark}
        \newpage\mark{R}\hbox{B}\write16{T:\topmark/\ifx\topmark\pair Y\else N\fi/\meaning\topmark}
        \newpage\immediate\write16{N:\firstmark/\topmark}
        \hbox{C}\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F:") || $0.hasPrefix("T:") || $0.hasPrefix("N:") },
                       ["F:a##b/Y/macro:->a##b", "T:####/Y/macro:->####", "N:R/a##b"])
    }

    func testColumnHeadRebindsRestoredNamesAndRespectsShipoutHook() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}\twocolumn
        \let\F\firstmark\let\T\topmark
        \def\firstmark{X}\let\firstmark\F \def\topmark{Y}\let\topmark\T
        \def\report#1{\write16{M:#1/\firstmark/\topmark/\F/\T}}
        \mark{L}\hbox{A}\report{a}\newpage \mark{R}\hbox{B}\newpage
        \AddToHook{shipout/before}{\let\firstmark\F\def\topmark{Z}}
        \mark{M}\hbox{C}\report{b}\newpage \mark{S}\hbox{D}\newpage
        \immediate\report{c}\hbox{E}\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("M:") }, ["M:a/L//R/L", "M:b/S/Z/S/M", "M:c/S/M/S/M"])
    }

    func testClassHeadReadsColumnMacrosAndPrimitivesIndependently() throws {
        let source = #"""
        \documentclass{baren}
        \makeatletter
        \def\ps@journal{\ps@empty\def\@oddhead{\hbox{}\normalfont\leftmark\hfil\thepage}}
        \def\leftmark{\firstmark\F\firstmarks0\relax}
        \makeatother
        \begin{document}\twocolumn\pagestyle{journal}\let\F\firstmark
        \mark{L}\hbox{A}\newpage \mark{R}\hbox{B}
        \end{document}
        """#
        let files = ["main.tex": source]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() }, ["LRR1"])
        let events = try EngineJob(project: ProjectInputs(files: files), fontProfile: .computerModern).run("main.tex")
        var replay = try ParagraphLayout.start(profile: .computerModern)
        let pages = try replay.build(events).pages
        XCTAssertEqual(pages.map { $0.runs.map(\.text) }, doc.pages.map { $0.runs.map(\.text) })
    }

    func testColumnTopMarkExpandsOnceWhenTheLeftColumnCloses() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}\twocolumn
        \let\F\firstmark \let\T\topmark
        \def\report{\write16{C:\firstmark/\topmark/\F/\T}}
        \def\word{before}\def\topmark{\word}
        \mark{L}\hbox{A}\report\newpage
        \def\word{later}\def\topmark{right}
        \mark{R}\hbox{B}\newpage
        \immediate\report
        \let\topmark\F \mark{X}\mark{Y}\hbox{C}\newpage
        \let\topmark\T \mark{Z}\hbox{D}\report\newpage
        \immediate\report\hbox{E}\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("C:") },
                       ["C:L/later/R/L", "C:R/right/R/L", "C:X/X/Z/Y", "C:Z/Y/Z/Y"])
    }
}
