/// The material and position saved across an output routine. The next
/// column may have a different top, left margin and topskip. Its geometry
/// is only available after the page builder has admitted carried notes.
struct ColumnContinuation {
    /// Shipout may update insertion registers. Resume with those values
    /// only after the output routine has restored its local bindings.
    struct AfterOutput {
        let continuation: ColumnContinuation
        let carry: StockFootnoteCarry?
        let registers: FootnoteRegisters?
        let returned: NativeOutputReturn
    }

    let remainder: ColumnRemainder
    let notes: [ColumnFootnote]
    let enlargements: [ColumnEnlargement.Request]
    let position: ColumnBodyPosition
    let previousDepth: Int64
    let left: Int64
    let top: Int64

    init(_ remainder: ColumnRemainder, notes: [ColumnFootnote], position: ColumnBodyPosition,
         depthOverride: Int64?, left: Int64, top: Int64, enlargements: [ColumnEnlargement.Request] = []) {
        self.remainder = remainder
        self.notes = notes
        self.enlargements = enlargements
        self.position = position
        previousDepth = position.previousDepth(override: depthOverride)
        self.left = left
        self.top = top
    }

    /// A note that moves with its caller is admitted again after output.
    /// The independent stock packing record has no line in the remainder.
    func movedFootnoteRegister(standardOutput: Bool) throws -> Int? {
        guard let caller = notes.first(where: { $0.reservation.callerBox != nil }) else { return nil }
        // A cut can leave all of the insertions behind even when no
        // further body box arrived. Only a single whole stock insertion
        // with no earlier note has an independent packing path.
        if remainder.boxes.isEmpty, remainder.cut.footnotes == 0, notes.count == 1,
           caller.wholeStockInsertion != nil { return nil }
        guard standardOutput, let register = caller.insertion?.register,
              notes.allSatisfy({ $0.insertion?.register == register }) else {
            throw EngineDiagnostic(point: caller.source,
                reason: "Readmitting moved footnotes requires standard output and one insertion class")
        }
        return register
    }

    func placement(left newLeft: Int64, top newTop: Int64, originY: Int64,
                   firstBaseline: (Int64) -> Int64, topFlex: @autoclosure () throws -> PageFlex)
        rethrows -> CarriedColumnPlacement {
        // Before the first box, preserve even non-discardable leading
        // material. After a box, start over with the new column's topskip.
        let dy: Int64
        if remainder.cut.boxes == 0 {
            dy = newTop - top
        } else if let first = remainder.boxes.first {
            dy = firstBaseline(first.height) - first.baseline
        } else {
            dy = 0
        }
        return try CarriedColumnPlacement(remainder, dx: newLeft - left, dy: dy,
                                          originY: originY, topFlex: topFlex())
    }
}
