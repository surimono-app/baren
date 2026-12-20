/// Serialize one painted path using the positive-down, device-pixel coordinates
/// of the dvips driver. Both the current point and the current ink belong to
/// the surrounding DVI stream. Save them for the whole operation, including
/// all clipping. Input specials and user-defined names never reach this code.
enum DVIPathEncoding {
    static func payload(for path: PagePath, color: RGBComponents) throws -> String {
        guard path.knockoutFill == nil, path.opacity == nil || path.opacity == 1 else {
            throw BarenError("Transparent vector paint cannot be exported to classic DVI")
        }
        // A physical inch is 72.27 * 65536 sp. The DVI pen starts at the
        // nearest integer sp to one inch on each axis. Use that same origin
        // for every path. The writer first positions the pen at DVI (0, 0).
        // Its device point includes the driver's offsets. DVImag accounts
        // for dvips magnification on both axes.
        let inch = PageCoordinateOrigin.physicalOneInchSP
        var code = "ps: gsave currentpoint translate Resolution 4736286.72 div VResolution 4736286.72 div scale DVImag dup scale"
        code += " -\(inch) -\(inch) translate newpath"
        guard path.clips.count <= 32, !path.segments.isEmpty else {
            throw BarenError("Classic DVI: invalid vector path or clipping depth")
        }
        for clip in path.clips {
            try append(clip.segments, to: &code)
            code += clip.evenOdd ? " eoclip newpath" : " clip newpath"
        }

        code += " " + color.values.map { String($0) }.joined(separator: " ") + " setrgbcolor"
        guard (0...2).contains(path.lineCap), (0...2).contains(path.lineJoin),
              path.miterLimit.isFinite, path.miterLimit >= 1, path.miterLimit <= Double(Float.greatestFiniteMagnitude) else {
            throw BarenError("Classic DVI: invalid vector line style")
        }
        if path.style == .stroke {
            guard path.widthSP > 0, Int32(exactly: path.widthSP) != nil,
                  path.dashSP.allSatisfy({ $0 >= 0 && Int32(exactly: $0) != nil }),
                  path.dashSP.isEmpty || path.dashSP.contains(where: { $0 > 0 }),
                  Int32(exactly: path.dashPhaseSP) != nil else {
                throw BarenError("Classic DVI: invalid vector stroke width or dash")
            }
            code += " \(path.widthSP) setlinewidth \(path.lineCap) setlinecap \(path.lineJoin) setlinejoin"
            code += " \(path.miterLimit) setmiterlimit ["
            for length in path.dashSP { code += " \(length)" }
            code += " ] \(path.dashPhaseSP) setdash"
        } else if path.widthSP != 0 || !path.dashSP.isEmpty || path.dashPhaseSP != 0 {
            throw BarenError("Classic DVI: stroke dimensions on a vector fill")
        }
        try append(path.segments, to: &code)
        switch path.style {
        case .stroke: code += " stroke"
        case .fill: code += " fill"
        case .evenOdd: code += " eofill"
        }
        code += " grestore"
        return code
    }

    private static func append(_ segments: [PagePath.Segment], to code: inout String) throws {
        var hasPoint = false
        for segment in segments {
            let count: Int, operation: String
            switch segment.kind {
            case .move: count = 2; operation = " moveto"; hasPoint = true
            case .line: count = 2; operation = " lineto"
            case .curve: count = 6; operation = " curveto"
            case .close: count = 0; operation = " closepath"
            }
            guard hasPoint, segment.pointsSP.count == count else {
                throw BarenError("Classic DVI: invalid vector segment")
            }
            for value in segment.pointsSP {
                guard Int32(exactly: value) != nil else {
                    throw BarenError("Classic DVI: vector coordinate out of range")
                }
                code += " \(value)"
            }
            code += operation
        }
    }
}
