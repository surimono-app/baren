enum HatchReference: Sendable {
    case dvips(Int)
    case pdf(Int)
}

/// Uncolored, axis-aligned tiling cells with a bounded set of straight
/// strokes. No driver program or resource name reaches an output format.
struct HatchPattern: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        let x, y, endX, endY: Double
    }
    let left, bottom, right, top, xStep, yStep, width: Double
    let lines: [Line]

    static func number(_ name: String) -> Int? {
        guard name.hasPrefix("pgfpat"), let id = Int(name.dropFirst(6)),
              (1...65535).contains(id), name == "pgfpat\(id)" else { return nil }
        return id
    }

    /// Parse the common header and the line-only drawing vocabulary emitted
    /// by PGF. A colored tile, a non-identity matrix or clipped cell ink
    /// needs a different representation. Never substitute a solid fill.
    init?(fields: ArraySlice<String>, paint: ArraySlice<String>, pdf: Bool) {
        var words = fields
        func take(_ expected: [String]) -> Bool {
            guard words.starts(with: expected) else { return false }
            words = words.dropFirst(expected.count)
            return true
        }
        func value() -> Double? {
            guard let word = words.popFirst(), let n = PDFDrawing.decimal(word), abs(n) <= 4096 else { return nil }
            return n
        }
        guard take(["<<", "/Type", "/Pattern", "/PatternType", "1", "/PaintType", "2",
                    "/TilingType", "1", "/BBox", "["]),
              let left = value(), let bottom = value(), let right = value(), let top = value(),
              left < right, bottom < top, take(["]", "/XStep"]), let xStep = value(),
              take(["/YStep"]), let yStep = value(), xStep >= 0.001, yStep >= 0.001,
              take(["/Matrix", "["]), value() == 1, value() == 0, value() == 0,
              value() == 1, value() == 0, value() == 0, take(["]"]),
              words.isEmpty else { return nil }
        words = paint
        guard take([pdf ? "q" : "save"]), let width = value(), width > 0,
              (width * PGFDriver.spPerBP).rounded() > 0, take([pdf ? "w" : "pgfw"]) else { return nil }
        var lines: [Line] = []
        while words.count > 2 {
            guard lines.count < 16, let x = value(), let y = value(), take([pdf ? "m" : "moveto"]),
                  let endX = value(), let endY = value(), take([pdf ? "l" : "lineto"]) else { return nil }
            let dx = endX - x, dy = endY - y
            let length = (dx*dx + dy*dy).squareRoot()
            guard length * PGFDriver.spPerBP >= 2 else { return nil }
            // Butt caps extend only along the normal to the line.
            let padX = width * abs(dy) / (2 * length), padY = width * abs(dx) / (2 * length)
            guard min(x, endX) - padX >= left, max(x, endX) + padX <= right,
                  min(y, endY) - padY >= bottom, max(y, endY) + padY <= top else { return nil }
            lines.append(Line(x: x, y: y, endX: endX, endY: endY))
        }
        guard !lines.isEmpty, take(pdf ? ["S", "Q"] : ["pgfstr", "restore"]), words.isEmpty else { return nil }
        self.left = left; self.bottom = bottom; self.right = right; self.top = top
        self.xStep = xStep; self.yStep = yStep; self.width = width; self.lines = lines
    }

    static func pdf(attributes: String, stream: String) -> Self? {
        let suffix = ["/Resources", "<<", "/Pattern", "<<", ">>", ">>"]
        guard let fields = PDFWords.read(attributes), let paint = PDFWords.read(stream),
              fields.suffix(suffix.count).elementsEqual(suffix) else { return nil }
        return Self(fields: (["<<"] + fields.dropLast(suffix.count))[...], paint: paint[...], pdf: true)
    }

    static func postScript(_ words: [String]) -> (Int, Self)? {
        let prefix = ["save", "true", "setglobal", "globaldict", "begin"]
        let start = ["{", "[", "/Pattern", "/DeviceRGB", "]", "setcolorspace", "gsave", "initgraphics"]
        let begin = ["/PaintProc", "{", "begin", "2", "dict", "begin"]
        let end = ["end", "end", "}", "bind", ">>", "matrix", "makepattern", "grestore",
                   "setcolor", "}", "bind", "def", "end", "restore"]
        guard words.starts(with: prefix), let name = words.dropFirst(prefix.count).first,
              name.first == "/", let id = number(String(name.dropFirst())),
              words.dropFirst(prefix.count + 1).starts(with: start),
              let index = words.firstIndex(of: "/PaintProc"), words[index...].starts(with: begin),
              words.suffix(end.count).elementsEqual(end),
              let cell = Self(fields: words[..<index].dropFirst(prefix.count + 1 + start.count),
                              paint: words[index...].dropFirst(begin.count).dropLast(end.count), pdf: false)
        else { return nil }
        return (id, cell)
    }

    /// The pattern origin is the bottom left of the output sheet, independent
    /// of the picture's translation. Use the transformed fill as one more clip.
    /// Round each absolute endpoint once, never a cumulative step in sp.
    func strokes(in region: PagePath, heightSP: Int64, remaining: inout Int) throws -> PagePath {
        let sp = PGFDriver.spPerBP
        var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
        for segment in region.segments {
            let v = segment.pointsSP
            for i in stride(from: 0, to: v.count, by: 2) {
                let x = Double(v[i]) / sp, y = Double(heightSP - v[i+1]) / sp
                x0 = min(x0,x); x1 = max(x1,x); y0 = min(y0,y); y1 = max(y1,y)
            }
        }
        guard x0 <= x1, y0 <= y1, region.style != .stroke, region.clips.count < 32 else {
            throw BarenError("Invalid or excessively clipped hatch fill")
        }
        // Curve extrema lie inside the convex hull of the control points.
        // Include the cells straddling either bound, even for negative indices.
        func indices(_ lo: Double, _ hi: Double, step: Double) throws -> ClosedRange<Int> {
            let first = (lo / step).rounded(.down), last = (hi / step).rounded(.up)
            guard last - first < 4096, let i = Int(exactly: first), let j = Int(exactly: last) else {
                throw BarenError("Hatch pattern extent limit exceeded")
            }
            return i...j
        }
        let columns = try indices(x0 - right, x1 - left, step: xStep)
        let rows = try indices(y0 - top, y1 - bottom, step: yStep)
        let total = columns.count * rows.count * lines.count * 2
        guard total <= 8192, total <= remaining else { throw BarenError("Hatch pattern work limit exceeded") }
        remaining -= total
        var segments: [PagePath.Segment] = []
        segments.reserveCapacity(total)
        func point(_ x: Double, _ y: Double) throws -> [Int64] {
            let px = Int64((x * sp).rounded()), py = heightSP - Int64((y * sp).rounded())
            guard abs(px) <= 1_073_741_823, abs(py) <= 1_073_741_823 else {
                throw BarenError("Hatch coordinate outside TeX range")
            }
            return [px, py]
        }
        for j in rows {
            try JobDeadline.check()
            for i in columns {
                let u = Double(i) * xStep, v = Double(j) * yStep
                for line in lines {
                    segments.append(.init(kind: .move, pointsSP: try point(u + line.x, v + line.y)))
                    segments.append(.init(kind: .line, pointsSP: try point(u + line.endX, v + line.endY)))
                }
            }
        }
        let boundary = PagePath.Clip(evenOdd: region.style == .evenOdd, segments: region.segments)
        return PagePath(style: .stroke, segments: segments, rgb: region.rgb, rgbComponents: region.rgbComponents,
                        widthSP: Int64((width * sp).rounded()), lineCap: 0, lineJoin: 0, miterLimit: 10,
                        dashSP: [], dashPhaseSP: 0, clips: region.clips + [boundary])
    }
}
