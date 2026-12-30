import BarenCore

struct Entry {
    let id: String
    let reading: String
    let title: String
}

let entries = [
    Entry(id: "coast", reading: "やまだ", title: "海辺の植生"),
    Entry(id: "lake", reading: "あべ", title: "みずうみの鳥"),
    Entry(id: "forest", reading: "あべ", title: "あきの森"),
    Entry(id: "forest-2", reading: "あへ\u{3099}", title: "あきの森"),
]

let order = try BibliographyOrder.sortedIndices(
    of: entries.map { [$0.reading, $0.title] },
    language: .japanese
)
for index in order {
    let entry = entries[index]
    print("\(entry.id)  \(entry.title)")
}
