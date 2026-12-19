/// The four fields are selected together. A one-page plain style starts
/// with its own defaults and must not inherit a customized regular folio.
struct PlainFolioFields {
    var size: Int64?
    var font: BarenFontFace?
    var prefix: String?
    var error: String?

    var isDefault: Bool { size == nil && font == nil && prefix == nil && error == nil }
}

/// Only material consumed by a physical page belongs in this value.
/// A detached output frame hands back this value, not its regular style.
private struct SinglePageStyle {
    var style: PageStyle?
    var command: (style: PageStyle, command: String, resetsTopSkip: Bool)?
    var head: Int?
    var plain = PlainFolioFields()
}

struct RunningPageStyle {
    private var regular: PageStyle = .empty
    private var head: Int?
    private var next = SinglePageStyle()
    var headError: String?
    // An error is replaced by the next style selection, independently of
    // whether a detached frame consumed the pending page.
    var overrideError: String?
    private var regularPlain = PlainFolioFields()
    var normalFont: BarenFontFace = .regular
    var slantedFont: BarenFontFace = .slanted
    var slantedSize: Int64?
    var ink: RGBComponents?
    var format: PageNumberFormat? = .arabic

    var style: PageStyle { next.style ?? regular }
    var isRegularEmpty: Bool { next.style == nil && regular == .empty }
    var isRegularPlain: Bool { next.style == nil && regular == .plain }
    var selectedPlain: PlainFolioFields { next.style == .plain ? next.plain : regularPlain }
    var selectedHeadError: String? { next.style == nil ? headError : overrideError ?? headError }

    subscript(plainOnce once: Bool) -> PlainFolioFields {
        get { once ? next.plain : regularPlain }
        set { if once { next.plain = newValue } else { regularPlain = newValue } }
    }

    mutating func select(_ style: PageStyle, head: Int? = nil) {
        regular = style
        self.head = head
    }

    mutating func selectOnce(_ style: PageStyle, command: String? = nil,
                             resetsTopSkip: Bool = false, head: Int? = nil) {
        next.style = style
        next.command = command.map { (style, $0, resetsTopSkip) }
        next.head = head
        overrideError = nil
    }

    mutating func setClassHead(_ id: Int, once: Bool) {
        if once {
            next.style = .headings
            next.command = nil
            next.head = id
        } else {
            select(.headings, head: id)
        }
    }

    mutating func insertBlankVerso() {
        next.style = .empty
        next.command = nil
    }

    // An empty page can change column count before consuming an override.
    // Keep its command for validation in a compact two-column frame.
    private func overrideHead(twoColumns: Bool) -> Int? {
        if twoColumns && next.command?.style == .headings { return nil }
        return next.head
    }

    func program(twoColumns: Bool) -> Int? {
        guard style == .headings else { return nil }
        return next.style == nil ? head : overrideHead(twoColumns: twoColumns)
    }

    func hasLiveOverride(twoColumns: Bool) -> Bool {
        next.style == .headings && (overrideHead(twoColumns: twoColumns) ?? 0) < 0
    }

    var hasLiveFieldsInTwoColumns: Bool {
        (head ?? 0) < 0 || (overrideHead(twoColumns: true) ?? 0) < 0
    }

    mutating func consumePage() {
        next = SinglePageStyle()
    }

    // A one-page selection is global in LaTeX, even inside a box that
    // will be held or discarded. Other fields stay local to that box.
    mutating func adoptNestedSelection(from child: Self) {
        guard child.next.style != nil else { return }
        next = child.next
        overrideError = child.overrideError
    }

    mutating func adoptConsumedState(from detached: Self) {
        next = detached.next
    }

    /// Resolve callbacks only after the running fields have been packed.
    /// A regular plain page with live fields uses the headings protocol for
    /// replay, while a one-page override always keeps its own style.
    func apply(to transition: inout StandardOutputTransition, packed: RunningPageMaterial?, twoColumns: Bool) {
        let resolved = next.style ?? (packed == nil ? regular : .headings)
        let reset: PageStyle?
        switch resolved {
        case .empty: reset = .empty
        case .plain where format == .arabic && selectedPlain.isDefault: reset = .plain
        default: reset = nil
        }
        transition.standardParagraphResetStyle = reset
        transition.standardFontLocalHookStyle = ink == nil ? reset : nil
        transition.usesLiveEmptyFields = isRegularEmpty
        transition.headOnlyStyle = headOnlyStyle
        transition.runningFontPickup = packed?.fontPickup
        transition.runningFieldReset = resolved == .headings ? packed?.fieldReset : nil
        transition.runningParagraphTarget = resolved == .headings ? packed?.paragraphTarget : nil
        transition.styleOverride = overrideHead(twoColumns: twoColumns) == nil ? next.command : nil
        transition.overrideFolioSize = next.style == .plain && format == .arabic ? next.plain.size : nil
    }

    private var headOnlyStyle: StandardOutputTransition.HeadOnlyStyle? {
        guard next.style == nil, regular == .headings else { return nil }
        guard let head else { return .compact }
        return head >= 0 ? .program(head) : nil
    }
}
