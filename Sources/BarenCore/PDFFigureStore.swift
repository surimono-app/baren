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
        let minorVersion: Int
        let commands: [PDFDrawing]
        let objects, streams, decodedBytes: Int
        // Even a stream that inflates to zero bytes needs room to start
        // decoding after its color profile (see PDFVectorPage).
        let minimumStreamBudget: Int

        func fits(remainingBytes: Int, remainingCommands: Int) -> Bool {
            minimumStreamBudget <= remainingBytes && commands.count <= remainingCommands
        }
    }
    private var figures: [Data: Figure] = [:]
    private var previous: [Data: Figure] = [:]
    private(set) var reusedFigures = 0

    // Carry only successful parses into the next pass of this compilation.
    // A PDFDrawing contains geometry and paints. Diagnostic locations,
    // imported object IDs and the surrounding graphics state are not cached.
    func nextPass() -> Self {
        var next = Self()
        next.previous = figures
        return next
    }

    private(set) var decodedBytes = 0
    private(set) var commandCount = 0

    mutating func resolve(_ bytes: Data, at point: SourcePoint) throws -> Figure {
        if let cached = figures[bytes] { return cached }
        // The normal input lookup has already checked access and charged
        // the source bytes. Match the full data and charge the same decoded
        // streams and commands once per distinct figure in this pass.
        if !previous.isEmpty {
            try JobDeadline.check()
            if let saved = previous.removeValue(forKey: bytes),
               saved.fits(remainingBytes: ProjectInputs.jobLimit - decodedBytes,
                          remainingCommands: PDFVectorProgram.commandLimit - commandCount) {
                reusedFigures += 1
                return record(saved, for: bytes)
            }
            // Bound retained work to one pass even if the input set changes.
            // Let the parser diagnose any exhausted budget at the current source.
            previous = [:]
        }
        let page = try PDFVectorPage(Array(bytes), remaining: ProjectInputs.jobLimit - decodedBytes)
        var program = PDFVectorProgram(page: page, at: point,
                                       remaining: PDFVectorProgram.commandLimit - commandCount)
        let commands = try program.read()
        func dimension(_ bp: Int) -> Int64 {
            // MediaBox coordinates are integral bp in this subset.
            (Int64(bp) * 7227 * 65536 + 3600) / 7200
        }
        let figure = Figure(width: dimension(page.widthBP), height: dimension(page.heightBP),
                            minorVersion: page.minorVersion, commands: commands,
                            objects: page.importedObjectCount, streams: page.importedStreamCount,
                            decodedBytes: page.decodedBytes,
                            minimumStreamBudget: page.decodedBytes + (page.content.isEmpty ? 1 : 0))
        return record(figure, for: bytes)
    }

    private mutating func record(_ figure: Figure, for bytes: Data) -> Figure {
        decodedBytes += figure.decodedBytes
        commandCount += figure.commands.count
        figures[bytes] = figure
        return figure
    }
}
