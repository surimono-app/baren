#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// A Gnuplot terminal emits a fixed prolog followed by data. Match the
/// *whole* prolog, including its flags, before interpreting any data. Never
/// invoke the definitions, even for files that identify themselves as plots.
struct GnuplotEPS: Sendable, Equatable {
    static let signature = "%!PS-Adobe-2.0 EPSF-2.0"
    static let byteLimit = 262_144

    struct PlacementBudget {
        private var dataBytes = 0
        private var work = 0

        mutating func place(_ count: Int) -> Bool {
            guard count > 0, count <= ProjectInputs.jobLimit - dataBytes else { return false }
            dataBytes += count
            return true
        }

        mutating func charge(_ count: Int) -> Bool {
            guard count >= 0, count <= 1_500_000 - work else { return false }
            work += count
            return true
        }
    }

    enum Version: Sendable {
        case v46, v52
        case plot50, plot52

        var graphicsOnly: Bool { self == .plot50 || self == .plot52 }
        var metadataCount: Int { self == .v46 || self == .plot50 ? 4 : 3 }

        var prologLines: Int {
            switch self {
            case .v46: return 462
            case .v52: return 508
            case .plot50: return 471
            case .plot52: return 468
            }
        }

        var digest: String {
            switch self {
            case .plot50: return "166b359ec01d5de0cdd5bed6a53378dd98e17801acf005df3077c59139240abb"
            case .plot52: return "2137fc41d1703eb13e15432b9cb76c2413117af59725030b9611c3e4b727df83"
            case .v46: return "43fdcd205179e2bc1f46a2d99d3db85a99ed24e9575bc73ffdd6b0220fd0e38c"
            case .v52: return "a47959c3e87df0263a9bf7db63db0141f1511d73778bcbaeb7155dd0a3a8fa9d"
            }
        }
    }

    struct Profile: Equatable, Sendable {
        let version: Version
        let lineWidth: Double
        let dashLength: Double
    }

    let boundingBox: [Double]
    let profile: Profile
    let data: [UInt8]

    init(_ text: String, at source: SourcePoint) throws {
        func error(_ message: String) -> EngineDiagnostic { EngineDiagnostic(point: source, reason: message) }
        guard text.utf8.count <= Self.byteLimit,
              text.utf8.allSatisfy({ $0 == 9 || $0 == 10 || (32...126).contains($0) }) else {
            throw error("Expected bounded ASCII Gnuplot EPS")
        }
        var input = text[...]
        func line() throws -> Substring {
            guard let end = input.utf8.prefix(1024).firstIndex(of: 10) else {
                throw error("Invalid Gnuplot EPS header line")
            }
            defer { input = input[input.index(after: end)...] }
            return input[..<end]
        }
        guard try line() == Self.signature, try line().hasPrefix("%%Title: ") else {
            throw error("Missing Gnuplot EPS header")
        }
        let version: Version
        switch try line() {
        case "%%Creator: gnuplot 4.6 patchlevel 2", "%%Creator: gnuplot 4.6 patchlevel 6": version = .v46
        case "%%Creator: gnuplot 5.2 patchlevel 2": version = .v52
        case "%%Creator: gnuplot 5.0 patchlevel 3": version = .plot50
        case "%%Creator: gnuplot 5.2 patchlevel 6": version = .plot52
        default: throw error("Unsupported Gnuplot EPS creator")
        }
        let fonts = version.graphicsOnly ? "%%DocumentFonts: " : "%%DocumentFonts: (atend)"
        guard try line().hasPrefix("%%CreationDate: "), try line() == fonts else {
            throw error("Unexpected Gnuplot EPS metadata")
        }
        let fields = try line().split(separator: " ")
        let box = fields.dropFirst().compactMap { Int($0) }
        guard fields.first == "%%BoundingBox:", fields.count == 5, box.count == 4,
              box.allSatisfy({ (-16_384...16_384).contains($0) }), box[2] > box[0], box[3] > box[1],
              try line() == "%%EndComments" else { throw error("Invalid Gnuplot EPS bounding box") }
        boundingBox = box.map(Double.init)
        let clip = "    newpath \(box[0]) \(box[1]) moveto \(box[2]) \(box[1]) lineto \(box[2]) \(box[3]) lineto \(box[0]) \(box[3]) lineto closepath"
        var prolog = [String]()
        var matchedClip = false
        var metadata = Set<String>()
        var parameters = [Substring: Double]()
        for _ in 0..<version.prologLines {
            let raw = try line()
            if raw == clip {
                matchedClip = true
                prolog.append("    newpath bbox")
            } else if let key = raw.split(separator: " ", maxSplits: 1).first,
                      ["/Dashlength", "/gnulinewidth", "/vshift"].contains(key) {
                let parts = raw.split(separator: " ")
                guard parts.count == 3, parts[2] == "def",
                      let value = PDFDrawing.decimal(String(parts[1])),
                      key == "/vshift" ? (-1000...0).contains(value) : value > 0 && value <= 100
                else { throw error("Invalid Gnuplot EPS parameter") }
                parameters[key] = value
                prolog.append(String(key))
            } else if let name = ["  /Title", "  /Creator", "  /Author", "  /CreationDate"].first(where: { raw.hasPrefix($0 + " (") }) {
                // Only an inert, complete literal may vary. In particular a
                // closing parenthesis cannot be escaped or followed by code.
                guard raw.last == ")", !raw.dropFirst(name.count + 2).dropLast().contains(where: { "()\\".contains($0) })
                else { throw error("Invalid Gnuplot EPS metadata literal") }
                metadata.insert(name)
                prolog.append(name)
            } else { prolog.append(String(raw)) }
        }
        guard matchedClip, metadata.count == version.metadataCount,
              parameters.count == 3, let width = parameters["/gnulinewidth"], let dash = parameters["/Dashlength"],
              DisplayCatalogDigest.sha256(Data(prolog.joined(separator: "\n").utf8)) == version.digest else {
            throw error("Unsupported Gnuplot EPS prolog")
        }
        profile = Profile(version: version, lineWidth: width, dashLength: dash)

        for expected in ["%%Page: 1 1", "gnudict begin", "gsave", "doclip",
                         "\(box[0]) \(box[1]) translate", "0.050 0.050 scale", "0 setgray", "newpath"] {
            guard try line() == expected else { throw error("Unsupported Gnuplot EPS page setup") }
        }
        let trailer = "\ngrestore\nend\nshowpage\n%%Trailer\n"
        let suffixes: [String]
        if version.graphicsOnly {
            suffixes = [trailer]
        } else {
            // The checked background is disabled. Enhanced labels supply their
            // own fonts, sizes and baseline offsets, independently of vshift.
            let font = try line().split(separator: " ")
            let w = (box[2] - box[0]) * 20, h = (box[3] - box[1]) * 20
            guard font.count == 5, let size = Int(font[2]), (1...1000).contains(size),
                  font == ["(Helvetica)", "findfont", font[2], "scalefont", "setfont"],
                  try line() == "BackgroundColor 0 lt 3 1 roll 0 lt exch 0 lt or or not {BackgroundColor C 1.000 0 0 \(w).00 \(h).00 BoxColFill} if"
            else { throw error("Unsupported Gnuplot EPS background or font") }
            suffixes = ["Helvetica\n", "Arial Helvetica\n"].map { trailer + "%%DocumentFonts: " + $0 }
        }
        guard let suffix = suffixes.first(where: { input.hasSuffix($0) })
        else { throw error("Unexpected Gnuplot EPS trailer") }
        data = Array(input.utf8.dropLast(suffix.utf8.count - 1))
    }
}
