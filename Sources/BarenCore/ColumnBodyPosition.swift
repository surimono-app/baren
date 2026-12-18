/// The vertical cursor y also serves as the baseline while drawing a line
/// or a shifted fragment. A page break that moves boxes translates both y
/// and the previous baseline. Pending spaces are relative distances.
///
/// The outer vertical list owns an explicit prevdepth assignment. It can
/// survive even a break that leaves no boxes, so it stays outside this value.
struct ColumnBodyPosition {
    var y: Int64 = 0
    var previousLine: (baseline: Int64, depth: Int64, paragraphSkip: Int64)?
    var spacing = PendingVerticalSpacing()
    var processedNativeSourceSpacing = false

    func previousDepth(override: Int64?) -> Int64 {
        override ?? previousLine?.depth ?? (-1000 * scaledPointsPerPoint)
    }

    func translated(by offset: Int64) -> Self {
        var moved = self
        moved.previousLine?.baseline += offset
        moved.y += offset
        return moved
    }

    mutating func clearSpacing() {
        spacing = PendingVerticalSpacing()
        processedNativeSourceSpacing = false
    }
}
