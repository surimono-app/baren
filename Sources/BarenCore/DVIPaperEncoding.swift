/// Paper dimensions as emitted by the classic DVI writer. Keep the physical
/// frame, decimal payload and dvips' approximate dimensions distinct: they can
/// differ by several scaled points even when all three describe the same sheet.
struct DVIPaperEncoding: Equatable, Sendable {
    struct Dimension: Equatable, Sendable {
        let physicalSP: Int64
        let fractionalDigits: Int64

        init(_ physicalSP: Int64) throws {
            guard physicalSP > 0, Int32(exactly: physicalSP) != nil else {
                throw BarenError("Classic DVI: unsupported paper dimension")
            }
            self.physicalSP = physicalSP
            // Use the same decimal chosen by \the, including its early
            // stopping rule. For example, 32818364sp is 500.7685pt, not the
            // nearest five-place 500.76849pt. dvips distinguishes those two.
            let fraction = TeXDimensionFormat.decimal(physicalSP).split(separator: ".")[1]
            fractionalDigits = Int64(fraction)! * [1, 10, 100, 1_000, 10_000][5 - fraction.count]
        }

        var payload: String {
            let digits = String(fractionalDigits)
            return String(physicalSP / 65_536) + "."
                + String(repeating: "0", count: 5 - digits.count) + digits + "pt"
        }

        /// The pinned dvips papersiz.c keeps four decimal digits and one more
        /// half-step (1/20000 pt), then rounds to sp. This is not TeX's dimension
        /// scanner. Only our generated positive, five-place pt payload is used;
        /// accepting arbitrary driver syntax belongs to a separate parser.
        var dvipsSP: Int64 {
            let halfStep = fractionalDigits / 5
            return physicalSP / 65_536 * 65_536 + (halfStep * 65_536 + 10_000) / 20_000
        }
    }

    let width: Dimension
    let height: Dimension

    init(widthSP: Int64, heightSP: Int64) throws {
        width = try Dimension(widthSP)
        height = try Dimension(heightSP)
    }

    var payload: String { "papersize=" + width.payload + "," + height.payload }
}

/// The finite, unrotated tex.pro numerical path used by dvips at 600 dpi and
/// the pinned Ghostscript pdfwrite device at 720 dpi, with magnification 1000.
/// The writer selects either its explicit dimension payload or the driver's
/// named A4 paper. Neither path uses the rounded PDF MediaBox as input.
struct Dvips600PageGeometry: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        let x: Float
        let y: Float
    }

    let paper: DVIPaperEncoding
    let paperWidthBP: Float
    let paperHeightBP: Float
    let scale: Point
    let translation: Point

    init(paper: DVIPaperEncoding, namedA4: Bool = false) throws {
        // papersiz.c rejects parameters beyond this range. Preserve the
        // writer's own wider integer bound; the driver model is more limited.
        guard paper.width.dvipsSP > 0, paper.height.dvipsSP > 0,
              paper.width.dvipsSP <= 0x4000_0000, paper.height.dvipsSP <= 0x4000_0000 else {
            throw BarenError("dvips 600 dpi paper is outside the driver parameter range")
        }
        self.paper = paper
        // PostScript retains each integer until div. Converting the numerator
        // to Float first changes A5 and other observed sheets by one ULP.
        let divisor = Double(Float(65_781.76))
        // dvips reads its named 210mm x 297mm default from config-paper.ps.
        // These are the driver integers emitted at @start, not TeX's sp pair.
        paperWidthBP = Float(Double(namedA4 ? 39_158_280 : paper.width.dvipsSP) / divisor)
        paperHeightBP = Float(Double(namedA4 ? 55_380_996 : paper.height.dvipsSP) / divisor)
        let xScale = Float(10) * (Float(72) / 600)
        let yScale = Float(10) * (Float(-72) / 600)
        scale = Point(x: xScale, y: yScale)
        let yArgument = Float(600) * (paperHeightBP / -72 + 1)
        // tex.pro rounds the two device-space translations after composing
        // the matrix. PS round breaks a half tie toward positive infinity.
        func psRound(_ value: Float) -> Float {
            Float((Double(value) + 0.5).rounded(.down))
        }
        translation = Point(x: psRound(xScale * 600), y: psRound(yScale * yArgument))
    }

    /// Position already rounded by dvips to integral device units. The DVI
    /// movement/font state that produces these integers is not inferred here.
    /// Ghostscript stores the transformed point in binary32, inverse-transforms
    /// it in matrix precision, then exposes a binary32 PostScript currentpoint.
    func currentPoint(deviceX: Int32, deviceY: Int32) throws -> Point {
        guard (-16_777_216...16_777_216).contains(deviceX),
              (-16_777_216...16_777_216).contains(deviceY) else {
            throw BarenError("dvips 600 dpi integer device coordinate exceeds the exact binary32 range")
        }
        func coordinate(_ value: Int32, scale: Float, translation: Float) -> Float {
            let device = Float(value) * scale + translation
            return Float((Double(device) - Double(translation)) / Double(scale))
        }
        return Point(x: coordinate(deviceX, scale: scale.x, translation: translation.x),
                     y: coordinate(deviceY, scale: scale.y, translation: translation.y))
    }
}
