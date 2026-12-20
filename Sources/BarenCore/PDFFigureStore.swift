#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Parse each distinct input once per job. Object numbers and the ink
/// at the point of use remain properties of individual scans and placements.
struct PDFFigureStore {
    struct Figure {
        let width, height: Int64
        let commands: [PDFDrawing]
        let objects, streams: Int
    }
    private var figures: [Data: Figure] = [:]
    private(set) var decodedBytes = 0
    private(set) var commandCount = 0

    mutating func resolve(_ bytes: Data, at point: SourcePoint) throws -> Figure {
        if let cached = figures[bytes] { return cached }
        let page = try PDFVectorPage(Array(bytes), remaining: ProjectInputs.jobLimit - decodedBytes)
        var program = PDFVectorProgram(page: page, at: point,
                                       remaining: PDFVectorProgram.commandLimit - commandCount)
        let commands = try program.read()
        func dimension(_ bp: Int) -> Int64 {
            // MediaBox coordinates are integral bp in this subset.
            (Int64(bp) * 7227 * 65536 + 3600) / 7200
        }
        let figure = Figure(width: dimension(page.widthBP), height: dimension(page.heightBP), commands: commands,
                            objects: page.importedObjectCount, streams: page.importedStreamCount)
        decodedBytes += page.decodedBytes
        commandCount += commands.count
        figures[bytes] = figure
        return figure
    }
}
