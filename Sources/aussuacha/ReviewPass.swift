import Foundation

/// Rating presets are ordinary editable star filters. Review scopes add a
/// folder-wide condition, so hiding a pick with a camera filter cannot create a gap.
enum ReviewScope: Hashable {
    case all, missing, quality, duplicates, sharper, eyes, technical

    var isCheck: Bool { self != .all && self != .missing }
    var needsMeasurements: Bool { self == .quality || self == .technical }
}

enum ReviewPass: String, CaseIterable {
    case first = "First pass"
    case refine = "Refine selection"
    case mono = "Black and white"
    case highlights = "Highlights"
    case missing = "Series without a pick"
    case quality = "Quality check"

    case duplicates = "Similar picks"
    case sharper = "Sharper alternatives"
    case eyes = "Possible blinks"
    case technical = "Technical warnings"

    static let presets: [Self] = [.first, .refine, .mono, .highlights, .missing, .quality]
    static let issues: [Self] = [.duplicates, .sharper, .eyes, .technical]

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
        case .duplicates: "square.on.square"
        case .sharper: "scope"
        case .eyes: "eye.slash"
        case .technical: "exclamationmark.triangle"
        }
    }

    var scope: ReviewScope {
        switch self {
        case .first, .refine, .mono, .highlights: .all
        case .missing: .missing
        case .quality: .quality
        case .duplicates: .duplicates
        case .sharper: .sharper
        case .eyes: .eyes
        case .technical: .technical
        }
    }

    var purpose: String {
        switch self {
        case .first: "Browse all photos, including subfolders."
        case .refine: "Review your 1-, 2- and 3-star picks together."
        case .mono: "Find 2-star picks for a monochrome edit."
        case .highlights: "Gather 3-star picks for an early preview."
        case .missing: "Browse frames from series with no starred photo."
        case .quality: "See flagged picks and one frame per missed series."
        case .duplicates: "Compare similar picks in the same series."
        case .sharper: "Find picks with a sharper unstarred alternative."
        case .eyes: "Look for closed eyes on prominent faces."
        case .technical: "Check focus, exposure, noise and highlight detail."
        }
    }

    func toolbarTitle(wide: Bool) -> String {
        switch self {
        case .first, .highlights: rawValue
        case .refine: wide ? "Refine selection" : "Refine"
        case .mono: wide ? "Black and white" : "B&W"
        case .missing: wide ? "Missing picks" : "No pick"
        case .quality: wide ? rawValue : "Quality"
        case .duplicates: wide ? rawValue : "Similar"
        case .sharper: "Sharper"
        case .eyes: wide ? rawValue : "Blinks"
        case .technical: "Technical"
        }
    }
}

extension Query {
    var pass: ReviewPass? {
        guard camera.isEmpty, colors.isEmpty else { return nil }
        return ReviewPass.allCases.first { $0.scope == review && $0.ratings == stars }
    }

    // A subview stays active when a camera or label narrows its results.
    // Arbitrary star combinations remain custom filters.
    var activePass: ReviewPass? {
        if review != .all { return ReviewPass.allCases.first { $0.scope == review } }
        if stars.isEmpty { return pass }
        return ReviewPass.presets.first { $0.ratings == stars }
    }

    var isCheck: Bool { review.isCheck }
    var viewName: String { activePass?.rawValue ?? "Custom filters" }
    var viewHelp: String {
        let detail = activePass?.purpose ?? "Showing the photos that match your current filters."
        let action = isCheck ? "Q returns to your previous view." : "Press Q for a quality check."
        let extra = activePass != nil && pass == nil ? " Additional filters apply." : ""
        return "Review views · " + viewName + "\n" + detail + extra + "\n" + action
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
