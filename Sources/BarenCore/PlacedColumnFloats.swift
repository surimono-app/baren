// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-float-format.md for original sources, changes, and maintenance.
import BarenParagraph

/// Floats already admitted to this column. Waiting and spanning floats
/// outlive it and belong to the page builder. In-text boxes are already
/// in the body, so retain only their classes, reserved registers and cost.
struct PlacedColumnFloats {
    private(set) var top: [TypesetFloat] = []
    private(set) var bottom: [TypesetFloat] = []
    private(set) var topReserve: Int64 = 0
    private(set) var bottomReserve: Int64 = 0
    private var inTextKinds: [Int64] = []
    private(set) var inTextRegisters: [NativeFloatRegister] = []
    private(set) var inTextHeight: Int64 = 0
    private(set) var limits: FloatColumnLimits?
    private var consumed = FloatQuotas()

    var hasInText: Bool { !inTextKinds.isEmpty }
    var hasMargins: Bool { !top.isEmpty || !bottom.isEmpty }
    var marginCount: Int { top.count + bottom.count }
    private var count: Int { marginCount + inTextKinds.count }

    var reservedHeight: Int64 { topReserve + bottomReserve }

    var maximumMarginWidth: Int64 {
        let above = top.reduce(Int64(0)) { max($0, $1.naturalWidth) }
        return bottom.reduce(above) { max($0, $1.naturalWidth) }
    }

    var registersForRelease: [NativeFloatRegister] {
        inTextRegisters + (top + bottom).compactMap(\.placement.register)
    }

    var initialQuotas: FloatQuotas? {
        guard let limits else { return nil }
        return FloatQuotas(top: limits.topCount, bottom: limits.bottomCount, total: limits.totalCount)
    }

    mutating func installIfNeeded(_ initial: FloatColumnLimits) {
        if limits == nil { limits = initial }
    }

    // Full-width material changes the available column height. Preserve
    // placed boxes and any quota changes still awaiting publication.
    mutating func updateAfterSpanning(_ next: FloatColumnLimits?, height: Int64) {
        limits = next?.forColumn(height: height)
    }

    mutating func setDefaultCounts(top: Int64, bottom: Int64, total: Int64) {
        limits?.topCount = top
        limits?.bottomCount = bottom
        limits?.totalCount = total
    }

    /// Group-local assignments change the remaining capacity, not the
    /// number already placed. A negative assignment must stay negative.
    mutating func setRemaining(_ quota: FloatQuota, to value: Int64) {
        switch quota {
        case .top: limits?.topCount = Int64(top.count) + value
        case .bottom: limits?.bottomCount = Int64(bottom.count) + value
        case .total:
            let placed = count
            limits?.totalCount = Int64(placed) + value
        }
    }

    // Only the registers actually decremented by a placement are globally
    // assigned. A forced (!) placement raises a spent quota to one first.
    private mutating func consume(_ margin: FloatQuota? = nil) {
        guard var limits else { return }
        if margin == .top {
            limits.topCount = max(limits.topCount, Int64(top.count))
            consumed.top = limits.topCount - Int64(top.count)
        }
        if margin == .bottom {
            limits.bottomCount = max(limits.bottomCount, Int64(bottom.count))
            consumed.bottom = limits.bottomCount - Int64(bottom.count)
        }
        limits.totalCount = max(limits.totalCount, Int64(count))
        consumed.total = limits.totalCount - Int64(count)
        self.limits = limits
    }

    mutating func takeConsumedQuotas() -> FloatQuotas {
        defer { consumed = FloatQuotas() }
        return consumed
    }

    func admission(for box: TypesetFloat, available: Int64, minimumText: Int64, queued: Bool) -> FloatAdmission {
        let p = box.placement
        return FloatAdmission(placement: p, height: box.height, limits: limits ?? p.nextColumn,
            available: available, minimumText: minimumText, totalCount: count,
            topCount: top.count, bottomCount: bottom.count, topReserve: topReserve, bottomReserve: bottomReserve,
            queued: queued, inText: inTextKinds.contains(where: p.blocked(by:)),
            atBottom: bottom.contains { p.blocked(by: $0.placement.type) })
    }

    mutating func reserve(_ box: TypesetFloat, at margin: FloatAdmission.Margin) {
        switch margin {
        case .top(let gap):
            top.append(box)
            consume(.top)
            topReserve += gap + box.height
        case .bottom(let gap):
            bottom.append(box)
            consume(.bottom)
            bottomReserve += gap + box.height
        }
    }

    mutating func placeInText(_ box: TypesetFloat) {
        let p = box.placement
        inTextKinds.append(p.type)
        consume()
        if let register = p.register { inTextRegisters.append(register) }
        // @textfloatsheight charges both skips even when topskip replaced the first.
        inTextHeight += box.height + 2 * p.inTextSep.widthSP
    }

    mutating func takeMargins() -> [TypesetFloat] {
        defer { clearMargins() }
        return top + bottom
    }

    private mutating func clearMargins() {
        top.removeAll(keepingCapacity: true)
        bottom.removeAll(keepingCapacity: true)
        topReserve = 0
        bottomReserve = 0
    }

    mutating func clearInText() {
        inTextKinds.removeAll(keepingCapacity: true)
        inTextRegisters.removeAll(keepingCapacity: true)
        inTextHeight = 0
    }

    mutating func reset(limits: FloatColumnLimits?) {
        self.limits = limits
        consumed = FloatQuotas()
        clearMargins()
        clearInText()
    }
}
