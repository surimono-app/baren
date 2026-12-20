#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

extension EngineJob {
    // Exact, bounded token check for the long output helpers in sttools.
    // Definition locations do not participate in TeX macro equality.
    private func flushDigest(_ name: String) -> String? {
        guard case .macro(let macro)? = getMeaning(controlToken(name)),
              !macro.isLong, !macro.isOuter, !macro.isProtected, macro.optionalFirst == nil,
              macro.documentArguments == nil, macro.prefix.isEmpty, macro.parameterMarkers.isEmpty,
              macro.delimiters.count <= 3, macro.delimiters.allSatisfy(\.isEmpty),
              macro.body.count <= 4096 else { return nil }
        var bytes = Data([UInt8(macro.delimiters.count)])
        for token in macro.body {
            guard !token.protected, !token.frozenRelax, !token.alignmentEnd else { return nil }
            switch token.symbol {
            case .control(let control):
                guard control.utf8.count <= 127 else { return nil }
                bytes.append(UInt8(control.utf8.count))
                bytes.append(contentsOf: control.utf8)
            case .character(let c, let category):
                guard c.isASCII, (0..<16).contains(category) else { return nil }
                bytes.append(128 + UInt8(category))
                bytes.append(UInt8(c.value))
            default: return nil
            }
        }
        return DisplayCatalogDigest.sha256(bytes)
    }

    private static let finalPair = "98b4b747d237d3c4d1b8a6959cb739e79644960e6908eb33951d27a2bf8a3fc4"
    private static let flushHelpers = [
        "set@outputbox@with@footnote@and@float": "728ebc4d01c8cbf791a47293e03d70c24cc798abade9a9a16f48471951a0cb4a",
        "combine@columns@for@balance": "0499a394615e7964c62ffb857f3608322c7ea980ce3f8d61ed7ef87f18be2046",
        "set@split@topskip@to": "f2705ceab5adc3bccee9b91a637c0500528670e733d3293a0a2e5d1e2d49e2ae",
        "remove@empty@lastbox@at@balancing": "95acdd993a47f16e53fee5833d9c04b56bdeb0d9afd6b76a25037ab818e45e13",
        "unskip@three@kern@penalty": "a03828e3775a12caf124ab08c8f36aa7ff54471a94cc9e20943e6fccb164ae9f",
        "analyze@leftcolumn@box": "a1088bef1fb8c49ce4f90dd126b313273ebbb481100bf4c17d7c60349933805c",
        "get@@footnoterule@@box": "2cb46520426494fa682c7598b76fab7e24c36c069f45529b4e908fe175a0babf",
        "check@@footnoterule@@box": "d22d03058f56b729937e2eb526ec34603855080e231e1dcde013a9000599c337",
        "fmt@box@adds": "e13908e4559668e3edea23880acf146458f34306d5f256335251ae33d4a77f55",
        "flushend@@column@badness": "5be62a45e355160cc01974cfd52b8e0917da73f8a150e8a33a017737941b8701",
        "wlog@balance@debug": "97da13a016cf95489bd7dcb1237a0a217cbfa275c3e95d2fbbd01d3b07754b66",
        "log@box@info": "cb42b1478acf7c2483e7e86b78fcdc7dfb02aea62cd888d15de4ee9e24f1fa2d",
    ]

    var mayFlushColumns: Bool {
        state.savingVDiscards == 1 && getMeaning(controlToken("saved@orig@@outputdblcol")) != nil
    }

    var runsFlushPair: Bool {
        guard case .macro(let live)? = getMeaning(controlToken("@outputdblcol")),
              live.body.count == 316 else { return false }
        return flushDigest("@outputdblcol") == Self.finalPair
    }

    func savedFlushPairMatches() throws -> Bool {
        let saved = getMeaning(controlToken("saved@orig@@outputdblcol"))
        if usesStripOutput { return try standardOutputMacroSymbols(saved) == StripColumnOutput.columns.get() }
        if case .undefined? = saved { return true }
        return false
    }

    /// Only the stock end-of-document dispatch is recognized. The source
    /// package may be present without being active (e.g. \raggedend).
    func flushColumnSettings() throws -> FlushColumnSettings? {
        guard runsFlushPair else { return nil }
        guard inTwoColumns, mayFlushColumns, !engineProfile.isJapanese, stripHandoff == nil,
              state.lineNumberOutputAt == nil, state.customOutputAt == nil,
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true,
              try savedFlushPairMatches(),
              case .tokenRegister(let atBreak)? = getMeaning(controlToken("atColsBreak")),
              case .tokenRegister(let atEnd)? = getMeaning(controlToken("atColsEnd")),
              atEnd != atBreak, state.tokenLists[atBreak]?.isEmpty ?? true,
              state.tokenLists[atEnd]?.isEmpty ?? true,
              case .dimensionRegister(let rule)? = getMeaning(controlToken("flushend@@page@rule")),
              try isAllocatedOutputDimension(rule), state.numberedDimensions[rule, default: 0] == 0,
              case .characterConstant(let strut)? = getMeaning(controlToken("strutbox")),
              let strutDepth = state.boxes[strut]?.depth, strutDepth >= 0,
              case .characterConstant(let held)? = getMeaning(controlToken("hold@viper")),
              case .characterConstant(let next)? = getMeaning(controlToken("@viper")),
              held != next, state.boxes[held] == nil, state.boxes[next] == nil,
              case .alias(.control("iffalse"))? = getMeaning(controlToken("if@balance@debug")),
              case .dimensionRegister(let limit)? = getMeaning(controlToken("top@@floatbox@min")),
              try value(of: .dimension(.numbered(limit))) == 1_073_741_823 else {
            throw fail("Changed or unsupported final column balancing protocol")
        }
        for name in ["if@left@column@spread", "if@left@column@shrink",
                     "if@right@column@spread", "if@right@column@shrink"] {
            guard case .alias(.control("iftrue"))? = getMeaning(controlToken(name)) else {
                throw fail("Unsupported final column adjustment option: " + name)
            }
        }
        switch getMeaning(controlToken("if@footnote@check")) {
        case .alias(.control("iftrue")):
            // Measuring a separator can itself have side effects. Accept
            // only the inert rules with the package's terminal zero skip.
            let rule = flushDigest("footnoterule")
            guard rule == "fd2e0ba4ca2a51f9cc14f981a6e4a798c56acf5ffca62ae7f96b7bd37f832f5b"
                    || rule == "73ce26d397e8a06c60919282773800b76ad75ea85e65c11a3969f8c07291673b" else {
                throw fail("Changed footnote rule during final column balancing")
            }
        case .alias(.control("iffalse")): break
        default: throw fail("Changed footnote check during final column balancing")
        }
        for (name, expected) in Self.flushHelpers where flushDigest(name) != expected {
            throw fail("Changed final column balancing helper: " + name)
        }
        for name in ["@opcol", "@firstcolumntrue", "@firstcolumnfalse", "@outputpage", "@colht",
                     "@tempdima", "@tempdimb", "@leftcolumn", "@outputbox", "@combinedblfloats",
                     "@dblfloatplacement", "@startdblcolumn", "@whilesw", "loop", "repeat",
                     "unvbox", "unvcopy", "setbox", "vbox", "vsplit", "copy", "vskip", "kern", "penalty",
                     "advance", "global", "let", "ifdim", "ifnum", "ifvoid", "iftrue", "iffalse",
                     "else", "fi", "topskip", "splittopskip", "dimen", "ht", "dp", "wd", "vbadness",
                     "hbox", "box", "hss", "hfil", "vrule", "hrule", "columnseprule", "columnwidth",
                     "textwidth", "begingroup", "endgroup", "unskip", "unkern", "unpenalty",
                     "lastbox", "pagediscards", "strut", "strutbox", "maxdimen", "z@", "p@"] {
            let symbol = TeXSymbol.control(name)
            guard try sameMeaning(getMeaning(controlToken(name)), Self.kernelControlMeaning(name),
                                  leftSymbol: symbol, rightSymbol: symbol) else {
                throw fail("Changed helper in final column output: " + name)
            }
        }
        return FlushColumnSettings(topSkip: glue(.parameter("topskip")),
            splitMaxDepth: state.dimensions["splitmaxdepth", default: 1_073_741_823], strutDepth: strutDepth)
    }

    func finishFlushColumns() throws {
        guard let saved = getMeaning(controlToken("saved@orig@@outputdblcol")) else {
            throw fail("Missing original final column dispatch")
        }
        assign(.control("@outputdblcol"), saved, global: true)
        balancedColumnActive = true
    }
}
