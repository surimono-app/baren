/// Bytes read by one interpreter and the extra work allowed for distinct
/// TeX sources. Dependencies (including metadata and streams) are recorded
/// separately. Neither a dependency nor a repeated read buys more steps.
struct TeXInputBudget {
    enum Use {
        case source(String)
        case data
        case pngMetadata
        case pngImage
        case rescan
        case eps
        case gnuplot
        case recovery

        var failure: String {
            switch self {
            case .eps: return "EPS input limit exceeded"
            case .gnuplot: return "Gnuplot EPS input limit exceeded"
            case .pngMetadata: return "PNG metadata input limit exceeded"
            case .pngImage: return "PNG image input limit exceeded"
            case .rescan: return "Job input limit exceeded in token-list rescan"
            default: return "Job input limit exceeded"
            }
        }
    }

    static let baseStepLimit = 4_000_000
    static let maximumStepLimit = 8_000_000
    private(set) var bytesRead = 0
    private(set) var plotBytes = 0
    private(set) var pngMetadataBytes = 0
    private(set) var pngImageBytes = 0
    private(set) var stepLimit = baseStepLimit
    // Driver detection uses these successful source opens. Inspecting a
    // file's metadata or reading it as data must not activate a driver.
    private(set) var loadedTeXSources: Set<String> = []
    private var uniqueSourceBytes = 0

    mutating func charge(_ count: Int, for use: Use) -> Bool {
        // EPS decoding and recovery insertion preflight capacity. Ordinary
        // reads count bytes already consumed, including a failed attempt.
        switch use {
        // A driver can query a PNG's size before placing it. Count each
        // operation, including repeats, against its own bounded allowance.
        // Neither operation loads TeX source or earns execution steps.
        case .pngMetadata:
            guard count <= ProjectInputs.rasterLimit - pngMetadataBytes else { return false }
            pngMetadataBytes += count
            return true
        case .pngImage:
            guard count <= ProjectInputs.rasterLimit - pngImageBytes else { return false }
            pngImageBytes += count
            return true
        case .gnuplot:
            guard count >= 0, count <= GnuplotEPS.byteLimit, count <= ProjectInputs.jobLimit - plotBytes else { return false }
            plotBytes += count
            return true
        case .eps:
            guard count <= 65_536, count <= ProjectInputs.jobLimit - bytesRead else { return false }
        case .recovery:
            guard count <= ProjectInputs.jobLimit - bytesRead else { return false }
        default: break
        }
        bytesRead += count
        guard bytesRead <= ProjectInputs.jobLimit else { return false }
        if case .source(let path) = use, loadedTeXSources.insert(path).inserted {
            uniqueSourceBytes += count
            stepLimit = Self.baseStepLimit + min(Self.maximumStepLimit - Self.baseStepLimit,
                                                 max(0, uniqueSourceBytes - 262_144) * 4)
        }
        return true
    }
}
