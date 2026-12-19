// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

// Child jobs inherit the declarations and physical registers together. The
// local version request lives in TeXState, and a job owns its own undo points.
struct MathFontState {
    // A version request takes effect only when \glb@settings runs. Save and
    // restore its name and the executed program as a single installation.
    struct Installation {
        let name: String
        let program: NFSSMathVersion?
    }

    // The format preloads declarations only, without allocating live families.
    struct Alphabets {
        var faces: [String: [String: String]] = [:]
        var families: [String: Int] = [:]
    }

    var installed = Installation(name: "normal", program: nil)
    var defaults: NFSSMathVersion?
    var versionNames = ["normal", "bold"]
    var symbolFaces = EngineJob.defaultSymbolFaces
    var boldSymbolFaces = [0: "OT1/cmr/bx/n", 1: "OML/cmm/b/it", 2: "OMS/cmsy/b/n", 3: "OMX/cmex/m/n"]
    var alphabets = Alphabets()
    var allocations: [String: [String: Int]] = [:]
    var executingPickup = false
    var lastSizes: NFSSMathSizes?
    var lastSettings: (size: Int64, parameters: MathParameters)?

    // Symbol alphabets have a fixed family in every version. Independent
    // alphabets draw from the installed version's family counter on first use.
    func family(for name: String) -> Int? {
        alphabets.families[name] ?? allocations[installed.name]?[name]
    }
}
