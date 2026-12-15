/// The corners of the complete bitmap in physical page coordinates. The
/// fourth is implied by the affine transform. A form's clip stays in its
/// original local coordinates, so scaling the page cannot shift the crop.
public struct PageImage: Codable, Sendable {
    public struct Point: Codable, Sendable {
        public let xSP, ySP: Int64

        func map(_ fn: (Int64) -> Int64) -> Self { Point(xSP: fn(xSP), ySP: fn(ySP)) }
    }

    public struct Clip: Codable, Sendable {
        public let xSP, ySP, widthSP, heightSP: Int64
        public let sourceWidthSP, sourceHeightSP: Int64
    }

    public let asset: String
    public let topLeft, topRight, bottomLeft: Point
    public let clip: Clip?

    func mapDimensions(_ fn: (Int64) -> Int64) -> Self {
        PageImage(asset: asset, topLeft: topLeft.map(fn), topRight: topRight.map(fn),
                  bottomLeft: bottomLeft.map(fn), clip: clip)
    }
}

// Only image placement accepts a non-quarter rotation or axis-aligned stretch/reflection.
// PDF has an upward y axis. Convert the linear coefficients exactly once.
struct PDFRasterMatrix: Equatable, Sendable {
    private var a: Double, b: Double, c: Double, d: Double
    private var tx: Double = 0, ty: Double = 0

    private init(_ a: Double, _ b: Double, _ c: Double, _ d: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d
    }

    init?(_ text: String) {
        let values = text.utf8.split { [9, 10, 12, 13, 32].contains($0) }
        guard values.count == 4 else { return nil }
        func number(_ word: String.UTF8View.SubSequence) -> Double? {
            var digits = word
            if digits.first == 43 || digits.first == 45 { digits = digits.dropFirst() }
            guard !digits.isEmpty, digits.count <= 16,
                  digits.allSatisfy({ $0 == 46 || (48...57).contains($0) }),
                  let value = Double(String(decoding: word, as: UTF8.self)),
                  value.isFinite, abs(value) <= 32_768 else { return nil }
            return value
        }
        guard let a = number(values[0]), let b = number(values[1]),
              let c = number(values[2]), let d = number(values[3]) else { return nil }
        let diagonal = b == 0 && c == 0 && a != 0 && d != 0
        let rotation = a == d && b == -c && b != 0
        guard diagonal || rotation else { return nil }
        self.init(a, -b, -c, d)
    }

    static func scale(_ scale: GraphicsScale) -> Self {
        let ratio = Double(scale.numerator) / Double(scale.denominator)
        return Self(ratio, 0, 0, ratio)
    }

    static func rotate(_ turn: QuarterTurn) -> Self {
        let x = turn.vector(1, 0), y = turn.vector(0, 1)
        return Self(Double(x.x), Double(x.y), Double(y.x), Double(y.y))
    }

    /// The page exporter keeps a single stroke width. Only similarities
    /// (including reflections) can preserve it under an image matrix.
    func strokeWidth(_ width: Int64, outer: PageGraphicsTransform) throws -> Int64 {
        guard (a == d && b == -c) || (a == -d && b == c) else {
            throw BarenError("Non-uniform scaling of a stroked EPS image is unsupported")
        }
        let scale = (a * a + b * b).squareRoot()
        return try outer.imageLength(Double(width) * scale)
    }

    static let identity = PDFRasterMatrix(1, 0, 0, 1)

    func followed(by inner: Self, about u: Int64, _ v: Int64) throws -> Self {
        let x = Double(u), y = Double(v)
        var result = Self(a * inner.a + c * inner.b, b * inner.a + d * inner.b,
                          a * inner.c + c * inner.d, b * inner.c + d * inner.d)
        result.tx = tx + (a - result.a) * x + (c - result.c) * y
        result.ty = ty + (b - result.b) * x + (d - result.d) * y
        guard [result.a, result.b, result.c, result.d].allSatisfy({ abs($0) <= 65_536 }),
              abs(result.tx) < 1e15, abs(result.ty) < 1e15 else {
            throw BarenError("PDF image transform exceeds coordinate limit")
        }
        return result
    }

    func point(_ x: Double, _ y: Double) -> (Double, Double) {
        (a * x + c * y + tx, b * x + d * y + ty)
    }
}

extension PDFImageBox {
    func placed(x: Int64, y: Int64, transform: PageGraphicsTransform, inner: PDFRasterMatrix?) throws -> PageImage {
        let x0 = x + left, y0 = y + baseline - pixelBoxHeight
        func point(_ x: Int64, _ y: Int64) throws -> PageImage.Point {
            if let inner { return try transform.imagePoint(inner.point(Double(x), Double(y))) }
            let p = try transform.point(x, y)
            return PageImage.Point(xSP: p.x, ySP: p.y)
        }
        let p = try point(x0, y0)
        let q = try point(x0 + pixelBoxWidth, y0)
        let r = try point(x0, y0 + pixelBoxHeight)
        guard (Double(q.xSP - p.xSP) * Double(r.ySP - p.ySP)
               - Double(q.ySP - p.ySP) * Double(r.xSP - p.xSP)) != 0 else {
            throw BarenError("Collapsed PDF image")
        }
        return PageImage(asset: "png" + String(asset), topLeft: p, topRight: q, bottomLeft: r,
                         clip: clips ? PageImage.Clip(xSP: -left, ySP: pixelBoxHeight - baseline - height,
                                                      widthSP: width, heightSP: height,
                                                      sourceWidthSP: pixelBoxWidth, sourceHeightSP: pixelBoxHeight) : nil)
    }
}
