/// Only one consumer can retain a line. Packed paragraphs store local
/// fragments instead of painting. Native output keeps a second, line-local
/// representation of what is painted, excluding marks migrated to the page.
struct ParagraphLineCapture {
    enum Destination: Equatable {
        case packed
        case native(origin: Int64)
    }

    let destination: Destination
    private(set) var word = ParagraphWord()

    init(_ destination: Destination) {
        self.destination = destination
    }

    mutating func retainAdjustment(_ id: Int) -> Bool {
        guard destination == .packed else { return false }
        word.verticalAdjustments.append(id)
        return true
    }

    mutating func append(_ fragment: Fragment, at x: Int64, gapSize: Int64) {
        let localX: Int64
        switch destination {
        case .packed:
            localX = x
        case .native(let origin):
            switch fragment.mark {
            case .enlargement?, .footnote?, .float?, .pageMark?:
                // placeMark handles these once outside the line box.
                return
            default:
                localX = x - origin
            }
        }
        word.appendFixed(fragment, at: localX, gapSize: gapSize)
    }
}
