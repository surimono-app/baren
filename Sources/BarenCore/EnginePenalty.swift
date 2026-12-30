// Values installed by the reference LaTeX2e format. A primitive parameter
// has its own identity; it does not consume an index in TeX's count register pool.
package struct PagePenalties: Equatable, Sendable {
    package var hyphen: Int64 = 50
    package var explicitHyphen: Int64 = 50
    package var interline: Int64 = 0
    package var club: Int64 = 150
    package var widow: Int64 = 150
    package var displayWidow: Int64 = 50
    package var floating: Int64 = 0
    package var broken: Int64 = 100
    package var beforeDisplay: Int64 = 10_000
    package var afterDisplay: Int64 = 0

    package init() {}

    static let parameters: [String: WritableKeyPath<PagePenalties, Int64>] = [
        "hyphenpenalty": \.hyphen, "exhyphenpenalty": \.explicitHyphen, "interlinepenalty": \.interline, "clubpenalty": \.club,
        "widowpenalty": \.widow, "displaywidowpenalty": \.displayWidow,
        "floatingpenalty": \.floating, "brokenpenalty": \.broken, "predisplaypenalty": \.beforeDisplay,
        "postdisplaypenalty": \.afterDisplay
    ]
}

extension EngineJob {
    func isIntegerParameter(_ name: String) -> Bool {
        if usesXeTokens, name == "XeTeXinputnormalization" || name == "XeTeXinterchartokenstate" { return true }
        if name == "pdfprotrudechars" || name == "pdfadjustspacing" { return supportsFontCharacterWidth }
        return Self.commonIntegerParameters.contains(name)
            || (engineProfile.usesPDFTeXPrimitives && (name == "pdfoutput" || PDFTeXIntegerParameters.parameters[name] != nil))
    }

    // Available in every profile. This is asked for most executed commands,
    // almost always about a name which is not a parameter at all.
    private static let commonIntegerParameters: Set<String> = Set([
        "globaldefs", "savingvdiscards", "holdinginserts", "outputpenalty", "maxdeadcycles", "deadcycles",
        "insertpenalties", "tracinglostchars", "delimiterfactor"
    ]).union(EngineClock.keys.keys).union(PagePenalties.parameters.keys).union(ParagraphParameters.integers.keys)

    func writeIntegerParameter(_ name: String, _ value: Int64, global: Bool) throws {
        guard (-2_147_483_647...2_147_483_647).contains(value) else { throw fail("Integer arithmetic overflow") }
        if usesXeTokens, name == "XeTeXinputnormalization" {
            state.xeInputNormalization = value
            if global { for i in saved.indices { saved[i].xeInputNormalization = value } }
            return
        }
        if usesXeTokens, name == "XeTeXinterchartokenstate" {
            state.xeInterTokenState = value
            if global { for i in saved.indices { saved[i].xeInterTokenState = value } }
            return
        }
        runningPagePacking?.recordValue(name, global: global)
        if name == "pdfadjustspacing" {
            if value > 0, !expansionFonts.isEmpty { try checkExpansionContext() }
            state.paragraph.expansionLevel = value
            if global { for i in saved.indices { saved[i].paragraph.expansionLevel = value } }
            emit(.paragraphParameters(state.paragraph))
            return
        }
        if name == "pdfprotrudechars" {
            // Score and pack edges in logical sp. Only direct PDF Reader
            // output has been checked for the final projection of these edges.
            guard value <= 0 || readerPageFrame == nil || engineProfile == .pdfTeX else {
                throw fail("Margin protrusion with Reader layout is unsupported")
            }
            guard value <= 0 || (!isPackingRunningHead && !isPackingRunningPageMaterial && !isPackingStandardOutputLayer &&
                                !isRunningNativeCustomOutput && !isMeasuringNativeColumn && io.shippingPage == nil) else {
                throw fail("Margin protrusion in running page material is unsupported")
            }
            state.paragraph.protrusionLevel = value
            if global { for i in saved.indices { saved[i].paragraph.protrusionLevel = value } }
            emit(.paragraphParameters(state.paragraph))
            return
        }
        if name == "pdfoutput" {
            if engineProfile == .pdfTeX {
                guard value == 1 else { throw fail("Changing the pdftex profile output mode is unsupported") }
            } else {
                guard value == 0 else { throw fail("Only DVI-mode TeX macro execution is supported") }
            }
            return
        }
        if let key = PDFTeXIntegerParameters.parameters[name] {
            state.pdfIntegerParameters[keyPath: key] = value
            if global { for i in saved.indices { saved[i].pdfIntegerParameters[keyPath: key] = value } }
        } else if name == "globaldefs" {
            state.globalDefinitions = value
            if global { for i in saved.indices { saved[i].globalDefinitions = value } }
        } else if let key = EngineClock.keys[name] {
            state.clock[keyPath: key.path] = value
            if global { for i in saved.indices { saved[i].clock[keyPath: key.path] = value } }
        } else if name == "insertpenalties" {
            throw fail("Changing insertpenalties is unsupported")
        } else if name == "deadcycles" {
            try synchronizeOutputParameters()
            // This is a page-builder counter, not an eqtb parameter: even an
            // unprefixed assignment survives an ordinary group.
            explicitOutput.deadCycles = value
        } else if name == "outputpenalty" {
            try synchronizeOutputParameters()
            state.outputPenalty = value
            if global { for i in saved.indices { saved[i].outputPenalty = value } }
        } else if name == "maxdeadcycles" {
            state.maxDeadCycles = value
            if global { for i in saved.indices { saved[i].maxDeadCycles = value } }
        } else if name == "savingvdiscards" {
            if document, min(value, state.savingVDiscards) <= 0 { changedDiscardSaving = true }
            state.savingVDiscards = value
            if global { for i in saved.indices { saved[i].savingVDiscards = value } }
        } else if name == "holdinginserts" {
            state.holdingInserts = value
            if global { for i in saved.indices { saved[i].holdingInserts = value } }
            emit(.outputParameter(.holdingInserts(value), global: global))
        } else if name == "tracinglostchars" {
            state.tracingLostChars = value
            if global { for i in saved.indices { saved[i].tracingLostChars = value } }
        } else if name == "delimiterfactor" {
            state.delimiterFactor = value
            if global { for i in saved.indices { saved[i].delimiterFactor = value } }
        } else if let key = PagePenalties.parameters[name] {
            state.pagePenalties[keyPath: key] = value
            if global { for i in saved.indices { saved[i].pagePenalties[keyPath: key] = value } }
            emit(.pagePenalties(state.pagePenalties))
        } else if let key = ParagraphParameters.integers[name] {
            state.paragraph[keyPath: key] = value
            let activates = ParagraphParameters.horizontalParameters.contains(name)
            if activates { state.paragraph.usesLineSettings = true }
            if global {
                for i in saved.indices {
                    saved[i].paragraph[keyPath: key] = value
                    if activates { saved[i].paragraph.usesLineSettings = true }
                }
            }
            emit(.paragraphParameters(state.paragraph))
        } else { throw fail("Unknown integer parameter " + name) }
    }
}
