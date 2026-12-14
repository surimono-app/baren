/// A Reader glyph origin on or beyond a sheet's exclusive right or bottom
/// edge, or before its left or top edge. One record per page, role and edge.
/// This is a placement check. It does not measure the outline of a glyph.
public struct ReaderPaperWarning: Codable, Equatable, Sendable {
    public enum Edge: String, Codable, Sendable { case top, right, bottom, left }

    /// One-based physical page number. The run and origin indices are zero-based.
    public let page: Int
    public let role: String
    public let edge: Edge
    /// Number of origins crossing this edge. A corner contributes to both edges.
    public fileprivate(set) var count: Int
    /// The most distant origin for this page, role and edge (first on ties).
    /// Positions include explicit glyph offsets, VF movement and quarter turns.
    public let runIndex, originIndex: Int
    public let xSP, ySP: Int64
}

extension PageDocument {
    /// Called once after the final Reader scaling and physical page resolution.
    /// Keep diagnostics separate from TeX messages and never rewrite the page.
    mutating func checkReaderPaper() throws {
        var warnings: [ReaderPaperWarning] = []
        for (number, page) in pages.enumerated() {
            try JobDeadline.check()
            let width = page.mediaWidthSP ?? page.widthSP
            let height = page.mediaHeightSP ?? page.heightSP
            let start = warnings.count
            for (index, run) in page.runs.enumerated() {
                if index.isMultiple(of: 1024) { try JobDeadline.check() }
                func check(_ origin: Int, _ offset: Int64) {
                    let movement = (run.quarterTurns ?? .zero).vector(offset, 0)
                    let x = run.xSP + movement.x, y = run.ySP + movement.y

                    func record(_ edge: ReaderPaperWarning.Edge) {
                        // Only the compiler's finite set of roles occurs here.
                        // Retain first-encounter order on Native and Wasm.
                        let i = warnings[start...].firstIndex { $0.edge == edge && $0.role == run.role }
                        if let i {
                            warnings[i].count += 1
                            let prior = warnings[i]
                            switch edge {
                            case .top where prior.ySP <= y, .right where prior.xSP >= x,
                                 .bottom where prior.ySP >= y, .left where prior.xSP <= x:
                                return
                            default: break
                            }
                        }
                        let warning = ReaderPaperWarning(
                            page: number + 1, role: run.role, edge: edge, count: i.map { warnings[$0].count } ?? 1,
                            runIndex: index, originIndex: origin, xSP: x, ySP: y)
                        if let i { warnings[i] = warning } else { warnings.append(warning) }
                    }

                    if y < 0 { record(.top) }
                    if x >= width { record(.right) }
                    if y >= height { record(.bottom) }
                    if x < 0 { record(.left) }
                }

                if let offsets = run.glyphOffsetsSP {
                    for (origin, offset) in offsets.enumerated() {
                        if origin > 0 && origin.isMultiple(of: 4096) { try JobDeadline.check() }
                        check(origin, offset)
                    }
                } else {
                    // One physical glyph can stand for a ligature or an
                    // extensible delimiter part with no corresponding text.
                    check(0, run.inkOffsetSP ?? 0)
                }
            }
        }
        readerPaperWarnings = warnings.isEmpty ? nil : warnings
    }
}
