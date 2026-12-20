extension GnuplotDrawing {
    /// Gnuplot's opaque legend first fills white, clips, then draws a
    /// diagonal grid centered in the legend's own coordinate system.
    mutating func legend(_ v: [Double]) throws {
        let x = v[0], y = v[1], w = v[2], h = v[3], step = v[4]
        guard path.isEmpty, let stroke, w > 0, h > 0, step >= 1, v[5] == 45, v[6] != 0 else {
            throw cursor.error("Unsupported Gnuplot pattern rectangle")
        }
        let length = (w * w + h * h).squareRoot()
        let count = Int(length / step + 1)
        guard count < 512 else { throw cursor.error("Gnuplot legend line limit exceeded") }
        beginHatch([.geometry(.rectangle([h, w, x, y]))], style: stroke, width: stroke.width / 2)
        let centerX = x + w / 2, centerY = y + h / 2, c = 0.5.squareRoot()
        func point(_ a: Double, _ b: Double) -> [Double] {
            [centerX + (a - b) * c, centerY + (a + b - length) * c]
        }
        for i in 0...count {
            let d = Double(i) * step
            commands += [.geometry(.move(point(d, 0))), .geometry(.line(point(d, length))),
                         .geometry(.move(point(0, d))), .geometry(.line(point(length, d)))]
        }
        commands += [.paint(.stroke, thenStroke: false), .restore]
    }

    /// Pattern2 contains the two diagonals and the central diamond of
    /// each 8 bp square. This is a pair of 4 bp intercept lattices. Its
    /// matrix is defined before the page's translate and 1/20 scale.
    mutating func patternFill() throws {
        guard let stroke, stroke.dash.isEmpty, let first = path.first, case .geometry(.move(let p)) = first else {
            throw cursor.error("Invalid Gnuplot pattern polygon")
        }
        var x0 = p[0], x1 = p[0], y0 = p[1], y1 = p[1]
        for step in path {
            switch step {
            case .geometry(.move(let q)), .geometry(.line(let q)):
                x0 = min(x0, q[0]); x1 = max(x1, q[0])
                y0 = min(y0, q[1]); y1 = max(y1, q[1])
            case .geometry(.closePath): break
            default: throw cursor.error("Invalid Gnuplot hatch edge")
            }
        }
        guard x1 > x0, y1 > y0, x1 - x0 + y1 - y0 <= 32_768 else {
            throw cursor.error("Invalid Gnuplot pattern bounds")
        }
        beginHatch(path, style: stroke, width: 10)
        for sign in [-1.0, 1.0] {
            let shift = 20 * (corner.y - sign * corner.x)
            let low = y0 - max(sign * x0, sign * x1) + shift - 10
            let high = y1 - min(sign * x0, sign * x1) + shift + 10
            for index in Int((low / 80).rounded(.down))...Int((high / 80).rounded(.up)) {
                let b = Double(index * 80) - shift
                commands += [.geometry(.move([x0 - 10, sign * (x0 - 10) + b])),
                             .geometry(.line([x1 + 10, sign * (x1 + 10) + b]))]
            }
        }
        commands += [.paint(.stroke, thenStroke: false), .restore]
    }

    private mutating func beginHatch(_ region: [PDFDrawing], style: GnuplotEPS.Profile.Stroke, width: Double) {
        commands += [.save, .color(RGBComponents(packed: 0xffffff), stroke: false)]
        commands += region
        commands.append(.paint(.fill, thenStroke: false))
        commands += region
        commands += [.clip(evenOdd: false), .geometry(.newPath), .color(style.ink, stroke: true),
                     .geometry(.width(width)), .geometry(.dash(style.dash, 0))]
    }
}
