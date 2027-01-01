#if !os(WASI)
import Foundation

/// Experimental native-only article profile for the command-line tool.
/// All document data is in memory. Only the host supplies font paths.
package enum NativeArticle {
    package struct Output {
        package let data: Data
        package let messages: [String]
        package let pages, paragraphs, lines, runs, glyphs: Int
    }

    package static func typeset(
        source: Data, paths: [[UInt8]: String],
        measure: (NativeArticleRequest) throws -> [NativeArticleMetrics]
    ) throws -> Output {
        try JobDeadline.check()
        let input = try NativeArticleInput.read(source)
        let shaper = NativeArticleShaper(paths: paths)
        var paragraphs = try input.paragraphs.map { try NativeArticleParagraph($0, shaper: shaper) }
        try shaper.measurePending(measure)
        for i in paragraphs.indices {
            try JobDeadline.check()
            try paragraphs[i].prepare()
        }
        try shaper.measurePending(measure)
        var layout = ArticlePages(sheet: input.sheet, shaper: shaper)
        for paragraph in paragraphs {
            try JobDeadline.check()
            try layout.append(paragraph)
        }
        let result = try layout.document().encodedXDV()
        return Output(data: result, messages: input.messages, pages: layout.pages.count,
                      paragraphs: paragraphs.count, lines: layout.lines, runs: layout.runs, glyphs: layout.glyphs)
    }
}

private struct ArticlePages {
    struct Page {
        let counters: [Int64]
        let specials: [XDVInspection.Special]
        var runs: [XDVInspection.Run] = []

        var record: XDVInspection.Page {
            let order = [XDVInspection.Operation](repeating: .special, count: specials.count) +
                Array(repeating: .run, count: runs.count)
            return .init(counters: counters, order: order, runs: runs, specials: specials)
        }
    }
    let sheet: NativeArticleInput.Sheet
    let shaper: NativeArticleShaper
    var pages: [Page] = []
    var lines = 0, runs = 0, glyphs = 0
    var specialCount = 0
    var used: Set<Int64> = []
    var previousBaseline: Int64?
    var previousDepth: Int64 = 0

    private var top: Int64 {
        sheet["voffset"] + sheet["topmargin"] + sheet["headheight"] + sheet["headsep"]
    }

    private mutating func startPage() {
        var specials = [XDVInspection.Special(xSP: 0, ySP: 0, payload: Data("pdf:pagesize default".utf8))]
        if let background = sheet.background {
            let inch: Int64 = 4_736_286
            specials.append(.init(xSP: sheet["hoffset"] - inch, ySP: sheet["voffset"] - inch,
                                  payload: Data(background.utf8)))
        }
        let counts = [Int64(pages.count + 1)] + [Int64](repeating: 0, count: 9)
        specialCount += specials.count
        pages.append(Page(counters: counts, specials: specials))
        previousBaseline = nil
        previousDepth = 0
    }

    private func step(_ baseline: Int64, _ depth: Int64, _ height: Int64) -> Int64 {
        let occupied = height + depth
        return baseline >= occupied ? baseline : occupied + 65536
    }

    mutating func append(_ paragraph: NativeArticleParagraph) throws {
        let source = paragraph.source
        if source.startsPage || pages.isEmpty { startPage() }
        let page = pages.count - 1
        let x = sheet["hoffset"] + sheet["oddsidemargin"] + (source.outerBaseline == nil ? 0 : source.indent)
        var first: Int64?
        var y: Int64 = 0, depth: Int64 = 0
        for line in try paragraph.lines() {
            if first != nil {
                y += step(source.baseline, depth, line.height)
            } else {
                if let previousBaseline {
                    let skip = step(source.outerBaseline ?? source.baseline, previousDepth, line.height)
                    y = previousBaseline + source.topSpacing + skip
                } else {
                    y = top + max(sheet["topskip"], line.height)
                }
                first = y
            }
            depth = line.depth
            lines += 1
            for position in line.runs {
                let token = position.token
                glyphs += shaper[token.index].glyphs.count
                // XDV counts each run, glyph and special across the whole document.
                guard glyphs + runs + 1 + specialCount <= 150_000 else {
                    throw BarenError("Native article exceeds 150,000 XDV records")
                }
                let run = shaper.run(token.index, actual: token.actual, x: x + position.x, y: y)
                used.insert(run.fontID)
                pages[page].runs.append(run)
                runs += 1
            }
        }
        guard let first else { throw BarenError("Empty native paragraph") }
        // The reference point of a top-aligned box is its first baseline.
        // The rest of the material contributes to the depth of that box.
        let baseline = source.outerBaseline == nil ? y : first
        let boxDepth = depth + (y - baseline)
        // The 10pt article class permits 5pt of depth below the page.
        // Count a top-aligned minipage as one box, never as its inner
        // lines. Keep the full depth for the next baseline calculation.
        let maxDepth: Int64 = 5 * 65_536
        guard baseline - top + max(0, boxDepth - maxDepth) <= sheet["textheight"] else {
            throw BarenError("Article text exceeds the page height. Insert an explicit page break.")
        }
        previousBaseline = baseline
        previousDepth = boxDepth
    }

    func document() -> XDVInspection {
        let height = top + sheet["textheight"] + sheet["footskip"]
        let width = sheet["hoffset"] + max(0, sheet["oddsidemargin"] + sheet["textwidth"])
        return XDVInspection(maximumHeightSP: max(0, height), maximumWidthSP: max(0, width),
                             version: 7, fonts: shaper.declarations(for: used), pages: pages.map(\.record))
    }
}
#endif
