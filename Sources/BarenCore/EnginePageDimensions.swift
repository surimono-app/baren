extension EngineJob {
    // Page-builder dimensions are not eqtb registers: assignments survive
    // groups and globaldefs, and arithmetic primitives cannot target them.
    // Output observes the state at fire_up, not the selected box's contents.
    func readPageDimension(_ name: String) throws -> Int64 {
        let values: StandardOutputDimensions
        if let active = standardOutputDimensions { values = active }
        else if let active = explicitOutput.activeDimensions { values = active }
        else if explicitOutput.hasBox {
            values = StandardOutputDimensions(goal: explicitOutput.goal,
                total: explicitOutput.total, flex: explicitOutput.flex)
        } else {
            try advanceLayoutProbe()
            if name == "pagetotal", let boundary = pageProbe?.nativeSourcePageTotalBoundary {
                throw fail(boundary)
            }
            guard let current = pageProbe?.currentPageDimensions else {
                throw fail("Missing outer page builder")
            }
            values = current
        }
        switch name {
        case "pagegoal": return values.goal
        case "pagestretch": return values.flex.stretch
        case "pagefilstretch": return values.flex.fil
        case "pagefillstretch": return values.flex.fill
        case "pagefilllstretch": return values.flex.filll
        case "pageshrink": return values.shrink
        default: return values.total
        }
    }

    func assignPageDimension(_ name: String, value: Int64) throws {
        if standardOutputDimensions != nil {
            if name == "pagegoal" { standardOutputDimensions?.goal = value }
            else { standardOutputDimensions?.shrink = value }
            return
        }
        if explicitOutput.activeDimensions != nil {
            if name == "pagegoal" { explicitOutput.activeDimensions?.goal = value }
            else { explicitOutput.activeDimensions?.shrink = value }
            return
        }
        try advanceLayoutProbe()
        if explicitOutput.hasBox {
            if name == "pagegoal" {
                if value != explicitOutput.goal, explicitOutput.bestBreak != nil {
                    explicitOutput.hasUnreplayableBreak = true
                }
                explicitOutput.goal = value
            } else {
                if value != explicitOutput.flex.shrink { explicitOutput.shrinkOverridden = true }
                explicitOutput.flex.shrink = value
            }
            return
        }
        if name == "pagegoal", let boundary = pageProbe?.pageGoalAssignmentBoundary {
            throw fail(boundary)
        }
        // The layout retains actual node glue separately. An assigned total
        // affects page selection, but must not change vpack's glue setting.
        emit(.outputParameter(name == "pagegoal" ? .currentPageGoal(value)
            : .currentPageShrink(value, includingContributions: false), global: true))
    }
}
