import Foundation

/// Rating presets are ordinary editable star filters. Review scopes add a
/// folder-wide condition, so hiding a pick with a camera filter cannot create a gap.
enum ReviewScope: String, CaseIterable {
    case all = "All photos"
    case missing = "Series without a pick"
    case quality = "Quality check"
    case duplicates = "Similar picks"
    case sharper = "Sharper alternatives"
    case eyes = "Possible blinks"
    case technical = "Technical warnings"

    var needsMeasurements: Bool { self == .quality || self == .technical }
}

enum ReviewPass: String, CaseIterable {
    case first = "First pass"
    case refine = "Refine selection"
    case mono = "Black and white"
    case highlights = "Highlights"
    case missing = "Series without a pick"
    case quality = "Quality check"

    var ratings: Set<Int> {
        switch self {
        case .refine: [1, 2, 3]
        case .mono: [2]
        case .highlights: [3]
        default: []
        }
    }

    var symbol: String {
        switch self {
        case .first: "photo.on.rectangle"
        case .refine: "star"
        case .mono: "circle.lefthalf.filled"
        case .highlights: "sparkles"
        case .missing: "rectangle.stack.badge.minus"
        case .quality: "checklist"
        }
    }

    var scope: ReviewScope {
        self == .missing ? .missing : self == .quality ? .quality : .all
    }
}

extension Query {
    var pass: ReviewPass? {
        guard camera.isEmpty, colors.isEmpty else { return nil }
        return ReviewPass.allCases.first { $0.scope == review && $0.ratings == stars }
    }

    mutating func use(_ pass: ReviewPass) {
        // Start a pass across the folder. Preserve the user's ordering.
        self = Query(stars: pass.ratings, review: pass.scope, sort: sort, reverse: reverse)
    }
}

extension Session {
    static func comparisonCandidates(in group: [Shot]) -> [Shot] {
        let eligible = group.filter { !$0.unreadable && $0.analysis != nil && $0.xmp.rating != -1 }
        return Array(eligible.sorted { a, b in
            let lhs = a.prediction, rhs = b.prediction
            if (lhs?.best == true) != (rhs?.best == true) { return lhs?.best == true }
            let l = lhs?.strength ?? a.analysis?.score ?? 0
            let r = rhs?.strength ?? b.analysis?.score ?? 0
            if l != r { return l > r }
            let f = a.analysis?.features.first ?? 0, g = b.analysis?.features.first ?? 0
            if f != g { return f > g }
            return a.id < b.id
        }.prefix(3))
    }

    func comparisonCandidates(for shot: Shot) -> [Shot] {
        let group = (groups[shot.series] ?? []).filter { matches($0) }
        return Self.comparisonCandidates(in: group)
    }

    func comparisonAlternative(for shot: Shot?) -> Shot? {
        guard let shot, matches(shot) else { return nil }
        // Diagnostic comparisons can point to an unflagged image. Respect the
        // photographer's explicit rating, camera and color choices throughout.
        if query.review != .all, let group = groups[shot.series] {
            let peers = group.filter { $0 !== shot && matchesFilters($0) && !$0.unreadable && $0.xmp.rating != -1 }
            if let finding = quality.findings[shot.id] {
                let target = query.review == .duplicates ? finding.twin : finding.sharper ?? finding.twin
                if let target { return peers.first { $0.id == target } }
            }
            return Self.comparisonCandidates(in: peers).first
        }
        return comparisonCandidates(for: shot).first { $0 !== shot }
    }
}
