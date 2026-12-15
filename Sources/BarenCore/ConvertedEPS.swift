/// A single, bounded PDF page derived only from the checked EPS vocabulary.
/// The virtual file and the page painter use the same parsed drawing. No EPS
/// text, filenames or comments are embedded in the PDF content stream.
struct ConvertedEPS {
    let widthSP: Int64
    let heightSP: Int64
    let commands: [PDFDrawing]
    let pdf: String

    // Imported by pdfTeX once per source PDF, even when the same page is
    // referenced several times. Neither the page tree nor the content stream
    // is copied verbatim: the content becomes the image XObject itself.
    let importedObjectCount: Int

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
        let stroked = commands.contains(.paint(.stroke, thenStroke: false))
        // Match the converter's stroke adjustment policy. Keep the resource
        // and producer record indirect, so the virtual PDF and the writer
        // agree on the objects imported when a page is actually painted.
        let settings = stroked ? "/Stroke gs\n" : ""
        let resources = stroked ? "/ExtGState << /Stroke 6 0 R >>" : ""
        let content = try settings + Self.stream(commands, at: source)
        let media = "[0 0 \(Int(width)) \(Int(height))]"
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox \(media) /Resources << \(resources) >> /Contents 4 0 R >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            "<< /Producer (Baren) >>"
        ]
        if stroked { objects.append("<< /Type /ExtGState /SA false >>") }
        importedObjectCount = stroked ? 2 : 1
        let size = objects.count + 1
        var data = "%PDF-1.4\n"
        var xref = "xref\n0 \(size)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            let offset = String(data.utf8.count)
            xref += String(repeating: "0", count: 10 - offset.count) + offset + " 00000 n \n"
            data += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        pdf = data + xref + "trailer\n<< /Size \(size) /Root 1 0 R /Info 5 0 R >>\nstartxref\n\(data.utf8.count)\n%%EOF\n"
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

extension EngineJob {
    /// Decode only the default epstopdf package request. Stream 18 never
    /// launches a program. Paths are data in the job's own virtual tree.
    func convertEPSRequest(_ text: String, at point: SourcePoint) throws {
        guard text.utf8.count <= 2048 else { throw fail("Shell write stream is unavailable", at: point) }
        let words = text.split(separator: " ")
        guard words.count == 3,
              words[0] == "repstopdf" || words[0] == "epstopdf",
              words[2].hasSuffix(".eps"), words[2].count > 4,
              words[2].utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                  || (97...122).contains($0) || [45, 46, 47, 95].contains($0) }),
              words[2].first != "-", words[1] == "--outfile=" + words[2].dropLast(4) + "-eps-converted-to.pdf" else {
            throw fail("Shell write stream is unavailable", at: point)
        }
        let source = String(words[2])
        let destination = try ProjectInputs.relativePath(String(words[1].dropFirst(10)))
        try checkVirtualPathSpelling(destination)
        if io.convertedEPS[destination] != nil { return }
        guard try virtualSource(destination) == nil, io.files.count + io.convertedEPS.count < 256 else {
            throw fail("Cannot create virtual EPS conversion: " + destination, at: point)
        }
        let (artwork, input) = try readProjectEPS(source, at: point)
        let image = try ConvertedEPS(artwork, at: point)
        let size = image.pdf.utf8.count
        guard io.byteCount <= ProjectInputs.jobLimit - size else {
            throw fail("Virtual output limit exceeded: " + destination, at: point)
        }
        try spend(size)
        io.byteCount += size
        io.epsPaths.insert(destination)
        io.pathSpellings[destination] = destination
        // A derived file has the same logical timestamp as its source.
        // This makes the update check stable across passes and hosts.
        io.convertedEPS[destination] = (image, input.modificationTime, input.path)
    }
}
