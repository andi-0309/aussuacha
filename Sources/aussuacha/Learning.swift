import Foundation
import SQLite3

struct Sample: Codable, Equatable {
    var id, folder, series: String
    var features: [Double]
    var score: Double
    var bestFaceFocus: Double? = nil

    // A group can include deliberately defocused guests. Limit a proposal
    // only when even the sharpest face is soft. At 0.30 the limit reaches
    // the series threshold. No restriction for objects or legacy samples.
    func limitForFocus(_ quality: Double) -> Double {
        guard let focus = bestFaceFocus else { return quality }
        return min(quality, 0.10 + 1.30 * focus)
    }

    // Bias, technical characteristics, low-weight scene context, overall quality.
    fileprivate var vector: [Double] {
        var x = [Double](repeating: 0, count: dimensions)
        x[0] = 0.65
        for i in 0..<min(26, features.count) {
            x[i + 1] = (features[i] - 0.5) * (i < 10 ? 1.5 : 0.28)
        }
        x[27] = (score - 0.5) * 1.5
        return x
    }
}

struct Prediction: Codable {
    var stars: Int
    var best, keep: Bool
    var reason: String
    var generalStars: Int
    var generalBest: Bool
    var uncertain = false
    var seriesSize = 1
    var strength = 0.0
    var generalStrength = 0.0
    // Display only. It never becomes a training label or an XMP star.
    var alternativeScore: Int? = nil
    var selectionScore: Int? {
        if keep { return 10 }
        guard let alternativeScore, (0...9).contains(alternativeScore) else { return nil }
        return alternativeScore
    }
}

// Older decisions had a five-star forecast. Preserve their actual manual
// rating and rebuild training from it. Never synthesize a binary star label
// for an unreviewed picture.
extension Prediction {
    // Older training snapshots contain display text, including combined reasons.
    private static let legacyReasons = [
        "Serienfavorit": "Series favorite",
        "Serie schwach": "No strong pick in this series",
        "Weitere Variante": "Alternate pick",
        "Andere Aufnahme bevorzugt": "Another photo ranked higher",
        "Persönliche Auswahl": "Personal Selection",
        "Ähnlichen Vorschlag schon abgelehnt": "You rejected a similar AI pick",
        "Behalten": "Keep",
        "Zurückstellen": "No selection",
    ]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let oldStars = try c.decode(Int.self, forKey: .stars)
        let oldGeneral = try c.decode(Int.self, forKey: .generalStars)
        guard (0...5).contains(oldStars), (0...5).contains(oldGeneral) else {
            throw LearningFailure(details: "Invalid saved prediction.")
        }
        stars = oldStars > 0 ? 1 : 0
        generalStars = oldGeneral > 0 ? 1 : 0
        keep = stars == 1
        best = try c.decode(Bool.self, forKey: .best)
        generalBest = try c.decode(Bool.self, forKey: .generalBest)
        reason = try c.decode(String.self, forKey: .reason)
            .components(separatedBy: " · ")
            .map { Self.legacyReasons[$0] ?? $0 }
            .joined(separator: " · ")
        uncertain = try c.decode(Bool.self, forKey: .uncertain)
        seriesSize = try c.decode(Int.self, forKey: .seriesSize)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? Double(stars)
        generalStrength = try c.decodeIfPresent(Double.self, forKey: .generalStrength) ?? Double(generalStars)
        alternativeScore = try c.decodeIfPresent(Int.self, forKey: .alternativeScore)
    }
}

enum Verdict: String, Codable { case confirmed, manual, rejected, unselected }

struct Decision: Codable {
    var sample: Sample
    var prediction: Prediction
    var verdict: Verdict
    var stars: Int
    var historical: Bool? = nil

    // One, two and three stars all keep the photo. The extra distinction
    // provides a weak preference signal, not another requested star level.
    fileprivate var target: Double {
        guard stars > 0 else { return 0.42 }
        return 0.80 + 0.025 * Double(min(stars - 1, 2))
    }
}

private let dimensions = 28
private let zeroVector = [Double](repeating: 0, count: dimensions)

private func dot(_ x: [Double], _ y: [Double]) -> Double {
    var result = 0.0
    for i in 0..<dimensions { result += x[i] * y[i] }
    return result
}

// Sufficient statistics for ridge regression. Subtraction exactly removes the
// previous observation, even if a correction changes its series membership.
private struct Moments {
    var gram = [Double](repeating: 0, count: dimensions * dimensions)
    var rhs = zeroVector
    var mass = 0.0
    var positive = 0.0, negative = 0.0

    mutating func add(_ x: [Double], target: Double, weight: Double) {
        mass += weight
        positive += weight * max(0, target)
        negative += weight * max(0, -target)
        for i in 0..<dimensions {
            let v = weight * x[i]
            rhs[i] += v * target
            for j in 0..<dimensions { gram[i * dimensions + j] += v * x[j] }
        }
    }

    func fit(confirmed: Moments, prior: Double, unselected: Moments? = nil, single: Bool = false) -> [Double] {
        // Cap passive confirmations globally. The 10,000th Return cannot
        // drown out a handful of deliberate corrections.
        let w = min(0.06, (0.6 + 0.05 * mass) / max(1, confirmed.mass))
        let n = dimensions
        var a = gram
        var b = rhs
        for i in a.indices { a[i] += confirmed.gram[i] * w }
        for i in 0..<n {
            b[i] += confirmed.rhs[i] * w
            a[i * n + i] += prior
        }
        if let unselected, unselected.mass > 0 {
            // Bound the summed negative residual by half the effective positive
            // evidence. This includes the discount on confirmed suggestions.
            let budget = 0.5 * max(0, positive + w * confirmed.positive)
            // Single images have no neighbouring alternatives. Learn their
            // keep/discard boundary from actual singletons, limiting the combined
            // weight of implicit negatives to twice that of explicit ratings.
            let weight =
                single
                ? min(0.25, 2 * mass / max(1, unselected.mass))
                : min(0.15, budget / max(0.001, unselected.negative))
            for i in a.indices { a[i] += unselected.gram[i] * weight }
            for i in 0..<n { b[i] += unselected.rhs[i] * weight }
        }
        // Positive definite thanks to the diagonal prior.
        for i in 0..<n {
            for j in (i + 1)..<n {
                let f = a[j * n + i] / a[i * n + i]
                for k in i..<n { a[j * n + k] -= f * a[i * n + k] }
                b[j] -= f * b[i]
            }
        }
        for i in (0..<n).reversed() {
            for j in (i + 1)..<n { b[i] -= a[i * n + j] * b[j] }
            b[i] /= a[i * n + i]
        }
        return b
    }
}

// Declining a suggestion alone does not count as a zero-star verdict.
// Keep six slots for compatibility with the earlier saved snapshots.
private struct Rejections: Codable {
    var sums = [[Double]](repeating: zeroVector, count: 6)
    var counts = [Int](repeating: 0, count: 6)

    mutating func add(_ x: [Double], stars: Int, sign: Int) {
        counts[stars] += sign
        for i in 0..<dimensions { sums[stars][i] += x[i] * Double(sign) }
    }

    func matches(_ x: [Double], stars: Int) -> Bool {
        guard counts[stars] > 0 else { return false }
        let count = Double(counts[stars])
        var distance = 0.0
        for i in 1..<dimensions {
            let d = x[i] - sums[stars][i] / count
            distance += d * d
        }
        return distance < 0.36
    }
}

/// Learn differences inside an actual burst. The same photograph can be
/// comparatively sharp in one group and comparatively soft in another.
/// Only image measurements enter the fit, independent of capture or UI order.
private struct BurstStyle: Codable {
    let weights: [Double]
    let influence: Double
    let multiple: [Double]
    // Frozen pre-review snapshots use the original basis. Never interpret
    // old, retired capture-order coefficients as visual interactions.
    var contextual: Bool? = nil

    static func bin(_ count: Int) -> Int {
        switch count {
        case ...3: return 0
        case ...5: return 1
        case ...8: return 2
        default: return 3
        }
    }

    static func contrasts(_ samples: [Sample], contextual: Bool) -> [[Double]]? {
        let n = samples.count
        guard n > 1, samples.allSatisfy({ $0.features.count >= 10 }) else { return nil }
        let score = samples.reduce(0.0) { $0 + $1.score } / Double(n)
        var visual = [Double](repeating: 0, count: 26)
        for sample in samples {
            for j in 0..<min(26, sample.features.count) {
                visual[j] += sample.features[j] / Double(n)
            }
        }
        var rows = [[Double]]()
        var mean = zeroVector
        for s in samples {
            var x = zeroVector
            x[0] = s.score
            for j in 0..<10 { x[j + 1] = s.features[j] }
            // Continuous confidence ramps avoid a step in the preference
            // when two nearly identical eye readings straddle a threshold.
            x[11] = min(1, max(0, (0.35 - s.features[1]) / 0.30))
            x[12] = min(1, max(0, (s.features[1] - 0.65) / 0.30))
            if contextual {
                // Learn combinations rather than assuming that a blink, smile,
                // softer subject or unusual framing has the same value in
                // every setting. Missing eye or smile evidence is neutral.
                let f = s.features
                let gaze = f[8] * (f[1] - 0.5)
                let expression = f[8] * (f[2] - 0.5)
                let softness = 1 - f[0]
                let framing = f[4] - 0.5
                let scale = f[9] - 0.3
                // Rescale products to the approximate range of individual
                // features so the shared ridge penalty still works for them.
                x[13] = gaze * expression * 3
                x[14] = gaze * scale * 3
                x[15] = softness * f[8]
                x[16] = softness * (f[7] - 0.5) * 2
                x[17] = framing * scale * 3
                x[18] = framing * (f[5] - 0.5) * 2
                x[26] = expression * scale * 3
                x[27] = softness * expression * 2
            }
            // Learn whether the photographer likes a particular expression,
            // framing or detail that stands out from this set of photographs.
            x[19] = abs(s.features[1] - visual[1])
            x[20] = abs(s.score - score)
            for j in 10..<min(26, s.features.count) {
                x[21] += abs(s.features[j] - visual[j]) * 3 / 16
            }
            x[22] = abs(s.features[4] - visual[4])
            x[23] = abs(s.features[9] - visual[9])
            x[24] = abs(s.features[2] - visual[2])
            x[25] = abs(s.features[0] - visual[0])
            for j in x.indices { mean[j] += x[j] / Double(n) }
            rows.append(x)
        }
        for i in rows.indices {
            for j in mean.indices { rows[i][j] -= mean[j] }
        }
        return rows
    }

    func ranking(_ samples: [Sample], original: [Double]) -> [Double]? {
        let useContext = contextual == true
        guard influence > 0, let contrasts = Self.contrasts(samples, contextual: useContext) else { return nil }
        return samples.indices.map { i in
            // The regression predicts a difference from the series mean.
            // Correct only the residual, so the existing technical difference
            // is not counted twice. Limit the shift to ±0.09, before the
            // independent face-focus limit is applied.
            let technical = useContext ? contrasts[i][0] : 0
            let preference = 0.09 * tanh((dot(weights, contrasts[i]) - technical) / 0.09)
            let personal = samples[i].score + preference
            return original[i] + influence * (personal - original[i])
        }
    }
}

private struct BurstTraining {
    var manual = Moments(), confirmed = Moments()
    var picked = [Double](repeating: 0, count: 4)
    var multiple = [Double](repeating: 0, count: 4)
    var examples = 0

    mutating func include(_ rows: [Decision], sign: Int) {
        guard rows.count > 1,
            rows.allSatisfy({
                $0.prediction.seriesSize == rows.count && $0.verdict != .rejected
            })
        else { return }
        let kept = rows.filter { $0.stars > 0 }
        guard !kept.isEmpty, let x = BurstStyle.contrasts(rows.map(\.sample), contextual: true) else { return }
        let direct = rows.contains { $0.verdict == .manual }
        let bin = BurstStyle.bin(rows.count)
        if direct {
            picked[bin] += Double(sign)
            if kept.count > 1 { multiple[bin] += Double(sign) }
        }
        let target = rows.map { $0.stars > 0 ? 1 + 0.12 * Double(min($0.stars - 1, 2)) : 0 }
        let mean = target.reduce(0, +) / Double(rows.count)
        if direct && kept.count < rows.count { examples += sign }
        // Unmarked alternatives are weaker evidence than actual ratings.
        // Bound each burst's total weight, even for an extended sequence.
        let implicit = rows.contains { $0.verdict == .unselected }
        let weight = Double(sign) * (implicit ? 0.25 : 1) * min(1, 12 / Double(rows.count))
        for i in rows.indices {
            if direct {
                manual.add(x[i], target: target[i] - mean, weight: weight)
            } else {
                confirmed.add(x[i], target: target[i] - mean, weight: weight)
            }
        }
    }

    var style: BurstStyle? {
        guard examples > 40 else { return nil }
        // Shrink the estimate towards a neutral prior in sparsely seen lengths.
        let rates = picked.indices.map { (multiple[$0] + 3) / (picked[$0] + 15) }
        return BurstStyle(
            weights: manual.fit(confirmed: confirmed, prior: 5),
            influence: min(1, Double(examples - 40) / 160), multiple: rates, contextual: true)
    }
}

private struct Training {
    var bursts = BurstTraining()
    var singles = Moments(), singleConfirmations = Moments(), singleUnselected = Moments()
    var singlePicks = 0
    var explicit = Moments(), passive = Moments(), unselected = Moments()
    var preferences = Moments(), agreements = Moments()
    var rejected = Rejections()
    var manual = 0, confirmed = 0, declined = 0
    var historical = 0, historicalPicks = 0

    mutating func include(_ input: [Decision], sign: Int) {
        // Canonical summation order for reproducible training after a rescan.
        let rows = input.sorted { $0.sample.id < $1.sample.id }
        bursts.include(rows, sign: sign)
        let w = Double(sign)
        for row in rows {
            if row.historical == true {
                historical += sign
                if row.stars > 0 { historicalPicks += sign }
            }
            let x = row.sample.vector
            // A keep must never penalize a very good photo and a discard
            // must never boost a poor one, even beyond the nominal targets.
            let residual =
                row.stars > 0
                ? row.target - min(0.79, row.sample.score)
                : row.target - max(0.43, row.sample.score)
            if rows.count == 1, row.prediction.seriesSize == 1 {
                switch row.verdict {
                case .manual:
                    singles.add(x, target: residual, weight: w)
                    if row.stars > 0 { singlePicks += sign }
                case .confirmed: singleConfirmations.add(x, target: residual, weight: w)
                case .unselected: singleUnselected.add(x, target: residual, weight: w)
                case .rejected: break
                }
            }
            switch row.verdict {
            case .rejected:
                declined += sign
                rejected.add(x, stars: row.prediction.stars > 0 ? 1 : 0, sign: sign)
            case .manual:
                manual += sign
                explicit.add(x, target: residual, weight: w)
            case .confirmed:
                confirmed += sign
                passive.add(x, target: residual, weight: w)
            case .unselected:
                unselected.add(x, target: residual, weight: w)
            }
        }

        // Fit a within-series preference independently of overall taste.
        // Compare mean winners with mean alternatives. A 100-shot burst
        // supplies one ranking example, avoiding quadratic pair inflation.
        guard rows.count > 1 else { return }
        let rated = rows.filter { $0.verdict != .rejected }
        guard let top = rated.map(\.stars).max() else { return }
        let high = rated.filter { $0.stars == top }
        let low = rated.filter { $0.stars < top }
        guard !low.isEmpty else { return }
        // A long burst of unrated alternatives must not drown out an
        // explicitly rated runner-up in the within-series comparison.
        let inferred = Double(low.filter { $0.verdict == .unselected }.count)
        let direct = Double(low.count) - inferred
        let discount = direct == 0 ? 1 : min(0.25, 0.25 * direct / max(1, inferred))
        let totalLow = direct + inferred * discount
        var delta = zeroVector
        var gap = 0.0
        var difference = 0.0
        for row in rated {
            let factor =
                row.stars == top
                ? 1.0 / Double(high.count)
                : -(row.verdict == .unselected ? discount : 1) / totalLow
            let x = row.sample.vector
            for i in 0..<dimensions { delta[i] += factor * x[i] }
            gap += factor * row.target
            difference += factor * row.sample.score
        }
        let target = 0.068 + 0.45 * gap - difference
        // A series won only against implicitly unselected alternatives
        // provides less evidence than a comparison of explicit ratings.
        let weight = direct == 0 ? w * 0.25 : w
        if rated.contains(where: { $0.verdict == .manual }) {
            preferences.add(delta, target: target, weight: weight)
        } else {
            agreements.add(delta, target: target, weight: weight)
        }
    }

    var model: Model {
        Model(
            rating: explicit.fit(confirmed: passive, prior: 3.2, unselected: unselected),
            rank: preferences.fit(confirmed: agreements, prior: 1.6),
            rejected: rejected, trained: manual + confirmed > 0, style: bursts.style,
            solo: singlePicks >= 10 && singles.mass + singleUnselected.mass >= 40
                ? singles.fit(
                    confirmed: singleConfirmations, prior: 3.2, unselected: singleUnselected, single: true)
                : nil)
    }
}

private struct Model: Codable {
    var rating = zeroVector, rank = zeroVector
    var rejected = Rejections()
    var trained = false
    var generation: Int? = 2
    var style: BurstStyle? = nil
    var solo: [Double]? = nil

    func predict(_ input: [Sample]) -> [String: Prediction] {
        guard !input.isEmpty else { return [:] }
        // Keep floating-point means independent of the order the caller
        // supplies. Neither file names nor identifiers enter a feature vector.
        let samples = input.sorted { $0.id < $1.id }
        let vectors = samples.map(\.vector)
        let isSeries = samples.count > 1
        let offsets = vectors.map { v -> Double in
            if !isSeries {
                if let solo { return 0.10 * tanh(dot(v, solo) / 0.20) }
                if style != nil { return 0 }
            }
            return 0.30 * tanh(dot(v, rating) / 0.30)
        }
        let ranks = vectors.map { 0.24 * tanh(dot($0, rank) / 0.24) }
        let center = ranks.reduce(0, +) / Double(samples.count)
        let general = samples.map(\.score)
        // Scale the whole burst together to preserve a learned preference
        // between two positive choices while limiting its maximum effect.
        let shifts = samples.indices.map { offsets[$0] + (ranks[$0] - center) * 0.65 }
        let peak = shifts.map { abs($0) }.max() ?? 0
        let scale = isSeries && peak > 0.10 ? 0.10 / peak : 1
        let initial = samples.indices.map { general[$0] + shifts[$0] * scale }
        let ranked = style?.ranking(samples, original: initial)
        let uncapped = ranked ?? initial
        let values = samples.indices.map { samples[$0].limitForFocus(uncapped[$0]) }
        let baselineValues = samples.indices.map { samples[$0].limitForFocus(general[$0]) }
        let singleMinimum = 0.64
        let seriesMinimum = 0.49
        func lower(_ i: Int, _ j: Int, scores: [Double]) -> Bool {
            if scores[i] != scores[j] { return scores[i] < scores[j] }
            // In a tie prefer detail first, then the remaining image evidence.
            // Only indistinguishable feature vectors need a stable duplicate
            // identifier to avoid recommending multiple copies.
            let a = samples[i], b = samples[j]
            if a.features.first != b.features.first { return (a.features.first ?? -1) < (b.features.first ?? -1) }
            if a.score != b.score { return a.score < b.score }
            if a.features != b.features {
                // In the context grid a brighter cell is not inherently better.
                func deviation(_ s: Sample) -> Double {
                    s.features.dropFirst(10).reduce(0.0) { $0 + abs($1 - 0.5) }
                }
                let da = deviation(a), db = deviation(b)
                if da != db { return da > db }
                return a.features.lexicographicallyPrecedes(b.features)
            }
            return a.id > b.id
        }
        let best = isSeries ? values.indices.max { lower($0, $1, scores: values) } : nil
        let baseBest = isSeries ? baselineValues.indices.max { lower($0, $1, scores: baselineValues) } : nil
        // A second frame has to contribute a distinct variant. Use relative
        // changes in the face landmarks, framing and coarse light layout.
        // Subtract mean brightness so exposure bracketing alone does not count.
        func variant(_ i: Int, of j: Int) -> Bool {
            let a = samples[i].features
            let b = samples[j].features
            guard a.count >= 3, b.count >= 3 else { return false }
            let bothPortraits = a.count < 9 || b.count < 9 || (a[8] > 0.5 && b[8] > 0.5)
            if bothPortraits {
                guard a[1] > 0.20 else { return false }
                if abs(a[2] - b[2]) >= 0.24 || abs(a[1] - b[1]) >= 0.36 { return true }
            }
            guard a.count >= 10, b.count >= 10 else { return false }
            if abs(a[8] - b[8]) >= 0.5 { return true }
            guard a.count >= 26, b.count >= 26 else { return false }
            let shifts = (10..<26).map { a[$0] - b[$0] }
            let mean = shifts.reduce(0, +) / 16
            let layout = shifts.reduce(0) { $0 + abs($1 - mean) } / 16
            let reframed = abs(a[4] - b[4]) > 0.20 || abs(a[9] - b[9]) > 0.15
            return layout > 0.105 || (layout > 0.045 && reframed)
        }
        // Each group stands on its own. A weak burst may yield no keep,
        // but the best frame still has a relative rank for comparison.
        func choose(_ scores: [Double], best: Int?, style: BurstStyle? = nil) -> Set<Int> {
            guard let best else { return scores[0] >= singleMinimum ? [0] : [] }
            guard scores[best] >= seriesMinimum else { return [] }
            var choice: Set<Int> = [best]
            if let style {
                let rate = style.multiple[BurstStyle.bin(samples.count)]
                if rate < 0.10 * style.influence { return choice }
            }
            let candidates = scores.indices.filter { i in
                i != best && scores[i] >= 0.70 && scores[best] - scores[i] <= 0.17 && variant(i, of: best)
            }
            if let second = candidates.max(by: { lower($0, $1, scores: scores) }) {
                choice.insert(second)
            }
            return choice
        }
        let keeps = choose(values, best: best, style: ranked != nil ? style : nil)
        let baseline = choose(baselineValues, best: baseBest)
        func strength(_ value: Double) -> Double {
            0.5 + 0.5 * tanh(2.2 * (value - 0.5))
        }
        // A second selected expression or composition is also a valid
        // reference for similar frames. Only actual keeps earn a check.
        let reference = best.map { max(seriesMinimum, values[$0]) } ?? singleMinimum
        func alternative(_ i: Int) -> Int? {
            guard values[i].isFinite, reference.isFinite, samples[i].score.isFinite else { return nil }
            var gap = max(0, reference - values[i])
            for j in keeps where j != best {
                let a = samples[i].features, b = samples[j].features
                guard a.count >= 10, a.count == b.count else { continue }
                // Fade the second reference out continuously with distance.
                // A dissimilar runner-up cannot promote an unrelated frame.
                let distance = zip(a, b).reduce(0.0) { max($0, abs($1.0 - $1.1)) }
                let penalty = max(0, distance - 0.08) * 0.70
                gap = min(gap, max(0, values[j] - values[i]) + penalty)
            }
            let points = 9 - Int(min(9, gap / 0.04 + 1e-9))
            // A strong alternative should never turn red just because
            // another frame was excellent or matched personal taste better.
            return samples[i].score < 0.30 ? points : max(3, points)
        }
        var result: [String: Prediction] = [:]
        for i in samples.indices {
            let keep = keeps.contains(i)
            let normal = baseline.contains(i)
            let stars = keep ? 1 : 0
            let uncertain = rejected.matches(vectors[i], stars: stars)
            var reasons = [String]()
            if isSeries {
                if i == best {
                    reasons.append(keep ? "Series favorite" : "No strong pick in this series")
                } else {
                    reasons.append(keep ? "Alternate pick" : "Another photo ranked higher")
                }
            }
            if keep != normal || (i == best) != (i == baseBest) { reasons.append("Personal Selection") }
            if uncertain { reasons.append("You rejected a similar AI pick") }
            if reasons.isEmpty { reasons.append(keep ? "Keep" : "No selection") }
            result[samples[i].id] = Prediction(
                stars: stars, best: i == best, keep: keep,
                reason: reasons.joined(separator: " · "), generalStars: normal ? 1 : 0,
                generalBest: i == baseBest, uncertain: uncertain, seriesSize: samples.count,
                strength: strength(values[i]),
                generalStrength: strength(baselineValues[i]),
                alternativeScore: keep ? nil : alternative(i))
        }
        return result
    }
}

private struct Group: Hashable {
    let folder, series: String
    init(_ sample: Sample) {
        folder = sample.folder
        series = sample.series
    }
    init(_ row: Decision) { self.init(row.sample) }
}

// Never evaluate with weights fitted on the test folder. Recompute only fully
// reviewed series, using the snapshot taken BEFORE its folder's first verdict.
private struct Comparison {
    var images = 0, baseErrors = 0, personalErrors = 0
    var series = 0, baseMatches = 0, personalMatches = 0
    var folders: [String: Int] = [:]

    mutating func include(_ rows: [Decision], model: Model, sign: Int) {
        guard model.trained, model.generation == 2, let first = rows.first,
            rows.allSatisfy({
                $0.historical != true && $0.verdict != .rejected && $0.prediction.seriesSize == rows.count
            })
        else { return }
        let predictions = model.predict(rows.map(\.sample))
        let top = rows.map(\.stars).max() ?? 0
        let distinct = top > 0 && rows.count > 1 && rows.filter({ $0.stars == top }).count == 1
        folders[first.sample.folder, default: 0] += rows.count * sign
        if folders[first.sample.folder] == 0 { folders[first.sample.folder] = nil }
        if distinct { series += sign }
        for row in rows {
            guard let p = predictions[row.sample.id] else { continue }
            images += sign
            let keep = row.stars > 0
            if keep != p.keep { personalErrors += sign }
            if keep != (p.generalStars == 1) { baseErrors += sign }
            if distinct && row.stars == top {
                if p.best { personalMatches += sign }
                if p.generalBest { baseMatches += sign }
            }
        }
    }

    func summary(_ training: Training) -> String {
        var lines = [String]()
        let historicZeros = training.historical - training.historicalPicks
        let localManual = training.manual - training.historicalPicks
        let localUnselected = Int(training.unselected.mass) - historicZeros
        let local = localManual + localUnselected + training.confirmed + training.declined
        if training.historical > 0 {
            let numbers = IntegerFormatStyle<Int>.number.locale(Locale(identifier: "en_US"))
            let total = training.historical.formatted(numbers)
            let selected = training.historicalPicks.formatted(numbers)
            lines.append("Past selections · \(total) photos · \(selected) starred")
            if local == 0 {
                lines.append(
                    "Your model is trained. Finish reviewing more folders to compare the default and personalized picks."
                )
                return lines.joined(separator: "\n")
            }
        }
        lines.append("\(localManual) manual · \(training.confirmed) confirmed · \(training.declined) rejected")
        lines.append("\(localUnselected) viewed but not selected (low weight)")
        if images > 0 {
            lines.append(
                "Tested on \(images) \(images == 1 ? "photo" : "photos") in \(folders.count) \(folders.count == 1 ? "folder" : "folders"). Each test uses the model from before the first rating in that folder."
            )
            lines.append("Selection errors · default \(baseErrors), personalized \(personalErrors)")
            if series > 0 {
                lines.append(
                    "Series matches · default \(baseMatches) of \(series), personalized \(personalMatches) of \(series)"
                )
            }
        }
        if folders.count < 2 || series < 20 || images < 100 {
            lines.append("Too few new selections for a reliable comparison.")
        }
        if images > 0 {
            lines.append(
                "Only series with a clear favorite count. Seeing AI picks may influence your choices."
            )
        }
        return lines.joined(separator: "\n")
    }
}

private struct LearningFailure: LocalizedError {
    let details: String
    var errorDescription: String? { "Learning database unavailable. " + details }
}

// One transaction for a whole action, including snapshots. No original files,
// pixel data, facial geometry or embeddings are stored here.
private final class LearningDB {
    private var db: OpaquePointer?
    private var failure: LearningFailure {
        LearningFailure(details: String(cString: sqlite3_errmsg(db)))
    }

    init(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("Auswahl-v1.sqlite").path
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw failure }
        sqlite3_busy_timeout(db, 1000)
        try sql("PRAGMA secure_delete=ON")
        try sql("CREATE TABLE IF NOT EXISTS rows_v1 (id TEXT PRIMARY KEY, payload BLOB NOT NULL)")
        try sql("CREATE TABLE IF NOT EXISTS models_v1 (id TEXT PRIMARY KEY, payload BLOB NOT NULL)")
    }

    deinit { sqlite3_close(db) }

    func sql(_ text: String) throws {
        guard sqlite3_exec(db, text, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    func transaction(_ work: () throws -> Void) throws {
        try sql("BEGIN IMMEDIATE")
        do {
            try work()
            try sql("COMMIT")
        } catch {
            try? sql("ROLLBACK")
            throw error
        }
    }

    func read<T: Decodable>(_ table: String) throws -> [String: T] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT id, payload FROM \(table)", -1, &stmt, nil) == SQLITE_OK else {
            throw failure
        }
        let decoder = JSONDecoder()
        var values: [String: T] = [:]
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { return values }
            guard code == SQLITE_ROW, let id = sqlite3_column_text(stmt, 0),
                let bytes = sqlite3_column_blob(stmt, 1)
            else { throw failure }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 1)))
            values[String(cString: id)] = try decoder.decode(T.self, from: data)
        }
    }

    func write<T: Encodable>(_ table: String, _ changes: [String: T?], insertOnly: Bool = false) throws {
        var save: OpaquePointer?
        var remove: OpaquePointer?
        defer {
            sqlite3_finalize(save)
            sqlite3_finalize(remove)
        }
        let command = insertOnly ? "INSERT" : "INSERT OR REPLACE"
        guard
            sqlite3_prepare_v2(db, "\(command) INTO \(table) VALUES (?, ?)", -1, &save, nil) == SQLITE_OK,
            sqlite3_prepare_v2(db, "DELETE FROM \(table) WHERE id = ?", -1, &remove, nil) == SQLITE_OK
        else { throw failure }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let encoder = JSONEncoder()
        for (id, value) in changes {
            let stmt = value == nil ? remove : save
            sqlite3_reset(stmt)
            guard sqlite3_bind_text(stmt, 1, id, -1, transient) == SQLITE_OK else { throw failure }
            if let value {
                let data = try encoder.encode(value)
                let bound = data.withUnsafeBytes {
                    sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), transient)
                }
                guard bound == SQLITE_OK else { throw failure }
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
        }
    }
}

final class Learner {
    // Writers serialize disk and training work. Readers take the second lock
    // only to copy a small immutable snapshot, never to wait on disk.
    private let writer = NSLock()
    private let published = NSLock()
    private var rows: [String: Decision] = [:]
    private var live = Model()
    private var report = ""

    private var db: LearningDB?
    private var failure: Error?
    private var folders: [String: Model] = [:]
    private var groups: [Group: Set<String>] = [:]
    private var training = Training()
    private var comparison = Comparison()

    init(directory: URL) {
        do {
            let database = try LearningDB(directory)
            let saved: [String: Decision] = try database.read("rows_v1")
            let snapshots: [String: Model] = try database.read("models_v1")
            for (id, row) in saved { try validate(id, row) }
            for snapshot in snapshots.values {
                if let solo = snapshot.solo, solo.count != dimensions || !solo.allSatisfy(\.isFinite) {
                    throw LearningFailure(details: "Incomplete preferences for individual photos.")
                }
                if let style = snapshot.style {
                    guard style.weights.count == dimensions, style.weights.allSatisfy(\.isFinite),
                        style.multiple.count == 4, style.multiple.allSatisfy({ (0...1).contains($0) }),
                        (0...1).contains(style.influence)
                    else {
                        throw LearningFailure(details: "Incomplete series preferences.")
                    }
                }
                guard snapshot.rating.count == dimensions, snapshot.rank.count == dimensions,
                    snapshot.rejected.sums.count == 6, snapshot.rejected.counts.count == 6,
                    snapshot.rejected.sums.allSatisfy({ $0.count == dimensions })
                else {
                    throw LearningFailure(details: "Incomplete model.")
                }
            }
            rows = saved
            folders = snapshots
            db = database
            for (id, row) in rows { groups[Group(row), default: []].insert(id) }
            for (key, ids) in groups {
                include(ids.compactMap { rows[$0] }, in: key, sign: 1)
            }
            live = training.model
            report = comparison.summary(training)
        } catch {
            failure = error
            report = error.localizedDescription
        }
    }

    private func validate(_ id: String, _ row: Decision) throws {
        let sample = row.sample
        guard id == sample.id, !id.isEmpty, !id.utf8.contains(0), !sample.folder.utf8.contains(0),
            (0...1).contains(sample.bestFaceFocus ?? 0),
            (0...1).contains(sample.score), sample.features.allSatisfy({ $0.isFinite && abs($0) <= 10 }),
            (0...1).contains(row.prediction.stars),
            row.verdict != .unselected || row.stars == 0,
            row.verdict == .rejected || (0...5).contains(row.stars)
        else {
            throw LearningFailure(details: "Invalid rating or image features.")
        }
    }

    private func include(_ records: [Decision], in key: Group, sign: Int) {
        training.include(records, sign: sign)
        if let snapshot = folders[key.folder] {
            comparison.include(records, model: snapshot, sign: sign)
        }
    }

    var summary: String { published.withLock { report } }

    func decision(_ id: String) -> Decision? { published.withLock { rows[id] } }

    func predict(_ series: [Sample], personalized: Bool = true) -> [String: Prediction] {
        if !personalized { return Model().predict(series) }
        let model = published.withLock { live }
        return model.predict(series)
    }

    func update(_ changes: [String: Decision?]) throws {
        writer.lock()
        defer { writer.unlock() }
        try commit(changes)
    }

    /// One batch per completed shoot. Omit unknown ratings from the dictionary.
    /// Never learn a partial series or mix imported labels with local decisions.
    /// Returns the number of newly imported photographs.
    func importHistorical(_ series: [[Sample]], ratings: [String: Int]) throws -> Int {
        writer.lock()
        defer { writer.unlock() }
        var changes = [String: Decision?]()
        var imported = Set<Group>()
        for samples in series {
            guard let first = samples.first, !first.folder.isEmpty, !first.series.isEmpty else { continue }
            let key = Group(first)
            guard groups[key] == nil, !imported.contains(key),
                Set(samples.map(\.id)).count == samples.count,
                samples.allSatisfy({ sample in
                    Group(sample) == key && !sample.features.isEmpty && rows[sample.id] == nil
                        && changes[sample.id] == nil && (0...5).contains(ratings[sample.id] ?? -1)
                })
            else { continue }

            let predictions = (folders[first.folder] ?? live).predict(samples)
            for sample in samples {
                guard let stars = ratings[sample.id], let prediction = predictions[sample.id] else {
                    throw LearningFailure(details: "Incomplete series in past selections.")
                }
                changes[sample.id] = Decision(
                    sample: sample, prediction: prediction, verdict: stars > 0 ? .manual : .unselected,
                    stars: stars, historical: true)
            }
            imported.insert(key)
        }
        // Even a concurrent writer in another process must not lose a local
        // decision or folder snapshot. A key collision rolls back this batch.
        try commit(changes, insertOnly: true)
        return changes.count
    }

    // Reconcile exactly the reviewed part of a folder. A new prediction
    // alone must not replace the record of what the photographer saw.
    func applySelection(_ decisions: [String: Decision], folder: String, considered: Set<String>) throws {
        writer.lock()
        defer { writer.unlock() }
        var changes = [String: Decision?]()
        for id in considered {
            let old = rows[id]
            guard let next = decisions[id] else {
                if old?.sample.folder == folder { changes.updateValue(nil, forKey: id) }
                continue
            }
            guard next.sample.folder == folder else {
                throw LearningFailure(details: "This rating belongs to another folder.")
            }
            if let old, old.historical == next.historical, old.sample == next.sample, old.verdict == next.verdict,
                old.stars == next.stars,
                old.prediction.seriesSize == next.prediction.seriesSize,
                next.verdict != .rejected || old.prediction.stars == next.prediction.stars
            {
                continue
            }
            changes[id] = next
        }
        try commit(changes)
    }

    // The writer lock spans both the comparison and its SQLite transaction.
    private func commit(_ changes: [String: Decision?], insertOnly: Bool = false) throws {
        if let failure { throw failure }
        guard !changes.isEmpty else { return }
        guard let db else { throw LearningFailure(details: "Database is closed.") }
        var snapshots: [String: Model?] = [:]
        var touched = Set<Group>()
        for (id, row) in changes {
            if let old = rows[id] { touched.insert(Group(old)) }
            if let row {
                try validate(id, row)
                touched.insert(Group(row))
                if folders[row.sample.folder] == nil { snapshots[row.sample.folder] = live }
            }
        }
        try db.transaction {
            try db.write("models_v1", snapshots, insertOnly: insertOnly)
            try db.write("rows_v1", changes, insertOnly: insertOnly)
        }
        for (folder, snapshot) in snapshots { folders[folder] = snapshot }
        for key in touched {
            if let ids = groups[key] { include(ids.compactMap { rows[$0] }, in: key, sign: -1) }
        }
        for (id, row) in changes {
            if let old = rows[id] { groups[Group(old)]?.remove(id) }
            if let row { groups[Group(row), default: []].insert(id) }
        }
        for key in touched {
            guard let ids = groups[key], !ids.isEmpty else {
                groups[key] = nil
                continue
            }
            let records = ids.compactMap { id -> Decision? in
                if let change = changes[id] { return change }
                return rows[id]
            }
            include(records, in: key, sign: 1)
        }
        let model = training.model
        let text = comparison.summary(training)
        published.withLock {
            for (id, row) in changes { rows[id] = row }
            live = model
            report = text
        }
    }

    func reset() throws {
        writer.lock()
        defer { writer.unlock() }
        if let failure { throw failure }
        guard let db else { throw LearningFailure(details: "Database is closed.") }
        try db.transaction {
            try db.sql("DELETE FROM rows_v1")
            try db.sql("DELETE FROM models_v1")
        }
        folders.removeAll()
        groups.removeAll()
        training = Training()
        comparison = Comparison()
        published.withLock {
            rows.removeAll()
            live = Model()
            report = comparison.summary(training)
        }
    }
}
