// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-float-format.md for original sources, changes, and maintenance.
import BarenParagraph

/// Placement tests for ordinary, non-spanning floats. No register,
/// queue or page changes occur until the caller commits a placement.
struct FloatAdmission {
    enum Margin: Equatable {
        case top(gap: Int64)
        case bottom(gap: Int64)
    }

    enum Destination: Equatable {
        case here
        case margin(Margin)
        case deferred
    }

    let placement: FloatPlacement
    let height: Int64
    let limits: FloatColumnLimits
    let available: Int64
    let minimumText: Int64
    let totalCount, topCount, bottomCount: Int
    let topReserve, bottomReserve: Int64
    // These three tests concern only this float's own class.
    let queued, inText, atBottom: Bool

    private var forced: Bool { placement.options.contains("!") }

    // @flsetnum lifts exactly zero, not a negative count. Limits change
    // on actual placement, never when considering a candidate.
    private func hasSlot(_ used: Int, limit: Int64) -> Bool {
        used < limit || (forced && used == limit)
    }

    private func eligible(used: Int64) -> Bool {
        // Both paths require enough room for the box alone before
        // testing separations, even when a separation is negative.
        !placement.spanning && !queued && used + height < available
            && hasSlot(totalCount, limit: limits.totalCount)
    }

    func incoming(natural: Int64, inTextHeight: Int64) -> Destination {
        var used = max(natural, inTextHeight + (forced ? 0 : minimumText))
        guard eligible(used: used) else { return .deferred }
        if placement.options.contains("h"), !atBottom {
            // A failed here attempt still charges the first separation
            // to the following margin tests. A skipped attempt does not.
            used += placement.inTextSep.widthSP
            if used + height < available { return .here }
        }
        if let found = margin(used: used, reconsidering: false) { return .margin(found) }
        return .deferred
    }

    // A waiting float has no line to follow. The kernel can now treat
    // an h-only specification as permitting the top of the new column.
    func waiting() -> Margin? {
        let used = forced ? 0 : minimumText
        guard eligible(used: used) else { return nil }
        return margin(used: used, reconsidering: true)
    }

    private func margin(used: Int64, reconsidering: Bool) -> Margin? {
        let options = placement.options
        let permitTop = options.contains("t") || (reconsidering && options.filter { $0 != "!" } == "h")
        // @addtocurcol goes straight to @addtobot for a class already
        // at the bottom. @addtonextcol still calls @addtotoporbot.
        let tryTop = permitTop && (reconsidering || !atBottom) && hasSlot(topCount, limit: limits.topCount)
        let topGap = (topCount == 0 ? placement.textSep : placement.floatSep).widthSP
        // A top probe charges its gap even when another float of the
        // same class prevents it from going above the text.
        let required = used + height + (tryTop ? topGap : 0)
        if tryTop, !inText, !atBottom, required < available,
           forced || topReserve + height < limits.topLimit {
            return .top(gap: topGap)
        }
        let bottomGap = (bottomCount == 0 ? placement.textSep : placement.floatSep).widthSP
        if options.contains("b"), required + bottomGap < available,
           hasSlot(bottomCount, limit: limits.bottomCount),
           forced || bottomReserve + height < limits.bottomLimit {
            return .bottom(gap: bottomGap)
        }
        return nil
    }
}
