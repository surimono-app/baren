/// A single, bounded PDF page derived only from the checked EPS vocabulary.
/// The virtual file and the page painter use the same parsed drawing. No EPS
/// text, filenames or comments are embedded in the PDF content stream.
struct ConvertedEPS {
    let widthSP: Int64
    let heightSP: Int64
    let commands: [PDFDrawing]
    let pdf: String

    init(_ artwork: EPSArtwork, at source: SourcePoint) throws {
        let viewport = artwork.boundingBox
        let width = viewport[2] - viewport[0], height = viewport[3] - viewport[1]
        guard viewport.allSatisfy({ $0.rounded() == $0 }) else {
            throw EngineDiagnostic(point: source, reason: "EPS conversion requires an integer bounding box")
        }
        func size(_ bp: Double) throws -> Int64 {
            // pdfTeX rounds the PDF box to sp before graphicx sets its own
            // requested size. The latter may differ by several sp.
            guard let whole = Int64(exactly: bp), (1...16_384).contains(whole) else {
                throw EngineDiagnostic(point: source, reason: "EPS dimension exceeds TeX range")
            }
            let value = (whole * 7227 * 65536 + 3600) / 7200
            guard (1...1_073_741_823).contains(value) else {
                throw EngineDiagnostic(point: source, reason: "EPS dimension exceeds TeX range")
            }
            return value
        }
        widthSP = try size(width)
        heightSP = try size(height)
        commands = try artwork.placed(viewport, width: width, height: height, clip: true, at: source)
        let content = try Self.stream(commands, at: source)
        let media = "[0 0 \(Int(width)) \(Int(height))]"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox \(media) /Resources << >> /Contents 4 0 R >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        ]
        var data = "%PDF-1.4\n"
        var xref = "xref\n0 5\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            let offset = String(data.utf8.count)
            xref += String(repeating: "0", count: 10 - offset.count) + offset + " 00000 n \n"
            data += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        pdf = data + xref + "trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n\(data.utf8.count)\n%%EOF\n"
        guard pdf.utf8.count <= ProjectInputs.fileLimit else {
            throw EngineDiagnostic(point: source, reason: "Converted EPS exceeds the virtual file limit")
        }
    }

    private static func stream(_ commands: [PDFDrawing], at source: SourcePoint) throws -> String {
        var result = ""
        for op in commands {
            let operands: [Double]
            let name: String
            switch op {
            case .save: operands = []; name = "q"
            case .restore: operands = []; name = "Q"
            case .geometry(.transform(let matrix)): operands = matrix; name = "cm"
            case .geometry(.rectangle(let box)):
                operands = [box[2], box[3], box[1], box[0]]; name = "re"
            case .geometry(.width(let width)): operands = [width]; name = "w"
            case .geometry(.newPath): operands = []; name = "n"
            case .clip(evenOdd: false): operands = []; name = "W"
            case .color(let rgb, let stroke): operands = rgb.values; name = stroke ? "RG" : "rg"
            case .paint(.stroke, thenStroke: false): operands = []; name = "S"
            case .paint(.fill, thenStroke: false): operands = []; name = "f"
            default:
                throw EngineDiagnostic(point: source, reason: "Unsupported drawing in converted EPS")
            }
            for number in operands {
                guard number.isFinite, abs(number) <= 65_536 else {
                    throw EngineDiagnostic(point: source, reason: "EPS operand outside supported range")
                }
                result += DocumentView.dviDecimal(number) + " "
            }
            result += name + "\n"
        }
        return result
    }
}
