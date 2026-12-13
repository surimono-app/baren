// Device motion for the specific DVI operations emitted by ClassicDVI.
// dvips 600 dpi, 1000 magnification, resident fonts, horizontal writing.
// Keep DVI units independent of the device cursor: a long sequence of
// set_char operations can drift even when the final sp coordinate matches
// that of a single right command.
struct Dvips600Motion: Equatable, Sendable {
    private static let pixelsPerSP = 600.0 / (72.27 * 65_536)
    private static let smallSpace = Int64(15.0 / pixelsPerSP)
    private static let maximumDrift: Int64 = 6
    private(set) var horizontal: Int64 = 0
    private(set) var vertical: Int64 = 0
    private(set) var deviceX: Int64 = 0
    private(set) var deviceY: Int64 = 0
    private(set) var thinSpace = smallSpace

    mutating func selectFont(sizeSP: Int64) {
        thinSpace = sizeSP / 6
    }

    private static func rounded(_ value: Int64) -> Int64 {
        Int64((Double(value) * pixelsPerSP + 0.5).rounded(.down))
    }

    private static func limited(_ value: Int64, at coordinate: Int64) -> Int64 {
        let goal = rounded(coordinate)
        return min(goal + maximumDrift, max(goal - maximumDrift, value))
    }

    // Select the same absolute or relative rounding branch as dvips.
    // 'right' and 'down' receive the actual signed DVI operands.
    mutating func right(_ delta: Int64) {
        horizontal += delta
        if delta >= thinSpace || delta <= -6 * thinSpace {
            deviceX = Self.rounded(horizontal)
        } else {
            deviceX = Self.limited(deviceX + Self.rounded(delta), at: horizontal)
        }
    }

    mutating func down(_ delta: Int64) {
        vertical += delta
        if delta >= Self.smallSpace || delta <= -Self.smallSpace {
            deviceY = Self.rounded(vertical)
        } else {
            deviceY = Self.limited(deviceY + Self.rounded(delta), at: vertical)
        }
    }

    mutating func advanceGlyph(widthSP: Int64) {
        horizontal += widthSP
        let pixels = widthSP < 0 ? -Self.rounded(-widthSP) : Self.rounded(widthSP)
        deviceX = Self.limited(deviceX + pixels, at: horizontal)
    }

    // DVI POP restores the coordinates but not the current font.
    mutating func restorePosition(_ saved: Self) {
        horizontal = saved.horizontal
        vertical = saved.vertical
        deviceX = saved.deviceX
        deviceY = saved.deviceY
    }

    func currentPoint(on page: Dvips600PageGeometry) throws -> Dvips600PageGeometry.Point {
        guard let x = Int32(exactly: deviceX), let y = Int32(exactly: deviceY) else {
            throw BarenError("dvips position is outside the device range")
        }
        return try page.currentPoint(deviceX: x, deviceY: y)
    }
}
