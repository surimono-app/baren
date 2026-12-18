import BarenParagraph

/// Horizontal position within one selected line. TeX rounds the accumulated
/// stretch across text, glue and inline formulas. The page painter consumes
/// the resulting positions without keeping a second glue accumulator.
struct ParagraphLinePlacement {
    private(set) var x: Int64
    private var adjustment: LineGlueAdjustment?
    private let initial: LineGlueAdjustment?
    private let margins: RomanMarginPacking?
    private var linkBox: PDFLinkBox?
    private(set) var openLink: PDFLinkContinuation?

    init(line: ParagraphLinePlan.Line, origin: Int64, leftSkip: TeXGlue) throws {
        initial = line.adjustment
        margins = line.margins
        var live = line.margins?.adjustment ?? line.adjustment
        x = origin + (try live?.width(of: leftSkip) ?? 0) - (line.margins?.left ?? 0)
        adjustment = live
    }

    // A running link spans the whole line box before leftskip and after
    // rightskip. Bind fresh boundaries to the selected line, without
    // introducing nodes into the paragraph that participates in breaking.
    mutating func linkEdge(_ link: PDFLinkContinuation, start: Bool, line: ParagraphLineBox, size: Int64) -> Fragment {
        let point = link.source
        if start { openLink = PDFLinkContinuation(link.action, at: point) }
        if linkBox == nil { linkBox = PDFLinkBox() }
        let node = PDFLinkBoundary(start: start ? link.action : nil, source: point, box: linkBox,
                                   height: line.height, depth: line.depth, continuation: link)
        return Fragment(mark: .pdfLink(node), text: "", source: point, link: nil, size: size, width: 0)
    }

    mutating func center(naturalWidth: Int64, in measure: Int64) {
        x += (measure - naturalWidth + 1) / 2
    }

    /// Only the first glue at a separately rounded Japanese boundary uses a
    /// fresh copy. Additional spaces still share the running adjustment.
    mutating func addSpace(before word: ParagraphWord) throws {
        if word.independentlyRoundedJapaneseGlue {
            var single = initial
            x += try single?.width(of: word.leadingGlue) ?? word.gapBefore
        } else {
            x += try adjustment?.width(of: word.leadingGlue) ?? word.gapBefore
        }
        for glue in word.additionalLeading { x += try adjustment?.width(of: glue) ?? glue.widthSP }
    }

    mutating func place(_ original: Fragment, height: Int64, depth: Int64) throws
        -> (fragment: Fragment, x: Int64, width: Int64) {
        var fragment = original
        if fragment.verticalRule != nil {
            if case .pdfLink(let link) = fragment.mark, link.box == nil {
                openLink = link.start.map { PDFLinkContinuation($0, at: link.source) }
            }
            fragment.bindPDFLink(to: &linkBox)
        }
        fragment.resolveRule(height: height, depth: depth)
        if fragment.formula != nil, var live = adjustment {
            try fragment.packInlineMath(using: &live)
            adjustment = live
        }
        let width = try fragment.flexGlue.flatMap { try adjustment?.width(of: $0) } ?? fragment.width
        let start = x
        x += width
        return (fragment, start, width)
    }

    mutating func addHyphen(_ hyphen: Fragment) { x += hyphen.width }

    /// Ordinary lines stop before the right skip and final fill. Only
    /// protruding lines include the adjusted skips in the reported width.
    func endPosition(final: Bool, settings: LineBreakSettings) throws -> Int64 {
        guard let margins else { return x }
        var live = adjustment
        var end = x - margins.right
        if final { end += try live?.width(of: settings.lastLineFill) ?? 0 }
        end += try live?.width(of: settings.right) ?? 0
        return end
    }
}
