import Foundation

/// A display-only projection. Keyboard navigation, range selection, preloading,
/// and bulk operations still use Session.visible with its full filtered order.
struct FilmRow: Identifiable {
    let shot: Shot
    let members: [Shot]
    let number: Int
    let position: Int
    let folded: Bool
    var starts = false
    var ends = false
    var id: String { shot.id }

    static func rows(
        _ visible: [Shot], collapse: Bool, activeSeries: String?, pinned: Shot?, folded: Set<String>
    ) -> [FilmRow] {
        let groups = Dictionary(grouping: visible, by: \.series)
        var numbers = [String: Int]()
        var positions = [String: Int]()
        var result = [FilmRow]()
        result.reserveCapacity(collapse ? groups.count : visible.count)
        for shot in visible {
            let key = shot.series
            guard let members = groups[key] else { continue }
            let closed = members.count > 1 && (folded.contains(key) || (collapse && key != activeSeries))
            if closed && numbers[key] != nil { continue }
            let number = numbers[key] ?? numbers.count + 1
            numbers[key] = number
            // A manually folded current series keeps the active photo and its
            // scroll anchor. Other covers are chosen lazily by the cell.
            let anchor: Shot
            if closed, let pinned, pinned.series == key, members.contains(where: { $0 === pinned }) {
                anchor = pinned
            } else {
                anchor = shot
            }
            positions[key, default: 0] += 1
            let starts = result.last?.shot.series != key
            if starts, !result.isEmpty { result[result.count - 1].ends = true }
            result.append(FilmRow(
                shot: anchor, members: members, number: number, position: positions[key] ?? 1,
                folded: closed, starts: starts))
        }
        if !result.isEmpty { result[result.count - 1].ends = true }
        return result
    }

    /// The photographer's rating wins over a suggestion. The cover must
    /// belong to this filtered series, even when its overall favorite is hidden.
    func cover(selected: Shot?, candidates: [Shot]) -> Shot {
        guard folded, shot !== selected else { return shot }
        let readable = members.filter { !$0.unreadable }
        guard !readable.isEmpty else { return shot }
        let highest = readable.map { $0.xmp.rating ?? 0 }.max() ?? 0
        if highest > 0 {
            return candidates.first(where: { !$0.unreadable && $0.xmp.rating == highest })
                ?? readable.first(where: { $0.xmp.rating == highest }) ?? shot
        }
        func available(_ item: Shot) -> Bool {
            !item.unreadable && item.xmp.rating != -1 && item.decision?.verdict != .rejected
        }
        return candidates.first(where: available) ?? readable.first(where: available) ?? readable[0]
    }

    func highlights(_ candidates: [Shot]) -> Bool {
        guard !folded, members.count > 3, shot.decision?.verdict != .rejected,
            (shot.prediction?.selectionScore ?? 0) >= 7 else { return false }
        return candidates.prefix(3).contains { $0 === shot }
    }
}
