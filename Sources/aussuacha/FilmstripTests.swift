import Foundation

func runFilmstripTests(_ directory: URL) throws {
    func check(_ condition: Bool, _ why: String) throws {
        if !condition { throw GalleryError.message("Filmstrip – " + why) }
    }
    func image(_ name: String, _ key: String) -> Shot {
        let url = directory.appending(path: name + ".jpg")
        let source = Source(root: directory, url: url, sidecar: url.appendingPathExtension("xmp"),
                            id: name, stamp: "", issue: nil)
        let info = CameraInfo(model: "Example", width: 120, height: 180, details: "")
        let shot = Shot(Record(source: source, info: info, xmp: XMPState(), analysis: nil, issue: nil))
        shot.series = key
        return shot
    }

    let a = image("A", "A"), b = image("B", "B"), c = image("C", "A"), d = image("D", "B")
    let e = image("E", "B"), f = image("F", "F")
    let store = XMPStore(directory: directory.appending(path: "Transactions"))
    _ = try store.apply([
        XMPEdit(url: b.source.sidecar, expected: b.xmp, rating: 1),
        XMPEdit(url: d.source.sidecar, expected: d.xmp, rating: 3),
    ])
    b.xmp = try XMPState.read(b.source.sidecar)
    d.xmp = try XMPState.read(d.source.sidecar)
    let shots = [a, b, c, d, e, f]
    func layout(_ list: [Shot], _ current: Shot, collapse: Bool = true, folded: Set<String> = []) -> [FilmRow] {
        FilmRow.rows(list, collapse: collapse, activeSeries: current.series,
                         pinned: folded.contains(current.series) ? current : nil, folded: folded)
    }
    let flat = layout(shots, a, collapse: false)
    try check(flat.map(\.id) == shots.map(\.id) && flat[0].ends && flat[2].starts
              && flat[1].number == flat[3].number && flat[3].position == 2 && !flat[3].ends,
              "Interleaved series lost their order or separators")
    let collapsed = layout(shots, c)
    try check(collapsed.map(\.id) == ["A", "B", "C", "F"] && collapsed[1].folded
              && collapsed[1].members.count == 3 && !collapsed[3].folded,
              "Stack count, singleton or current series")
    try check(collapsed[1].cover(selected: c, candidates: [e, b]) === d, "Saved stars must win")
    let entered = layout(shots, e)
    try check(entered.map(\.id) == ["A", "B", "D", "E", "F"] && !entered[2].folded
              && entered[0].cover(selected: e, candidates: [c]) === c, "Expand on selection")
    let manually = layout(shots, e, collapse: false, folded: ["B"])
    try check(manually[1].id == e.id && manually[1].cover(selected: e, candidates: [d]) === e,
              "Manual collapse changed the selected photo")
    let filtered = layout([e, b, c], c)
    try check(filtered[0].members.count == 2 && filtered[0].cover(selected: c, candidates: [e]) === b,
              "A hidden pick leaked through a filter")
    d.unreadable = true
    try check(collapsed[1].cover(selected: a, candidates: [e]) === b,
              "Unreadable photo preferred over a usable cover")
    let long = (0..<5).map { image(String($0), "Long") }
    for shot in long {
        shot.prediction = Prediction(stars: 0, best: false, keep: false, reason: "", generalStars: 0,
                                     generalBest: false, alternativeScore: 8)
    }
    let expanded = layout(long, long[0])
    let order = Array(long.reversed())
    try check(expanded.filter { $0.highlights(order) }.map(\.id) == ["2", "3", "4"],
              "Too many highlighted frames or order bias")
    long[3].prediction?.alternativeScore = 2
    try check(!expanded[3].highlights(order) && long.allSatisfy { !$0.seen && !$0.hasRating },
              "A weak alternative was highlighted or a preview counted as a review")
}
