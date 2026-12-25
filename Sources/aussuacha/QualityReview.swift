import Foundation
import Observation

struct ReviewFinding: Equatable {
    var missing = false
    var twin: String?
    var sharper: String?
    var blink = false
    var soft = false
    var noise = false
    var exposure = false
    var highlights = false

    var technical: Bool { soft || noise || exposure || highlights }
    func matches(_ scope: ReviewScope) -> Bool {
        switch scope {
        case .all: true
        case .missing: missing
        case .quality: missing || twin != nil || sharper != nil || blink || technical
        case .duplicates: twin != nil
        case .sharper: sharper != nil
        case .eyes: blink
        case .technical: technical
        }
    }

    var summary: String {
        var items = [String]()
        if missing { items.append("No pick in this series") }
        if sharper != nil { items.append("Sharper alternative") }
        if twin != nil { items.append("Similar picks") }
        if blink { items.append("Possible blink") }
        if soft { items.append("Soft focus") }
        if noise { items.append("High noise") }
        if exposure { items.append("Strong correction") }
        if highlights { items.append("Highlight risk") }
        return items.joined(separator: " · ")
    }

    // Large, recognizable faces only. A smile with a narrow but visible
    // opening, uncertain landmarks or a missing eye isn't a confirmed blink.
    static func possibleBlink(_ faces: [Region]) -> Bool {
        let largest = faces.map { $0.rect.width * $0.rect.height }.max() ?? 0
        return faces.contains { face in
            guard face.face, face.rect.width * face.rect.height >= largest * 0.24,
                face.eyeStatus == .closed || face.eyeStatus == .visibleClosed,
                let value = FaceRating.score([face]) else { return false }
            return value <= 2
        }
    }

    static func inspect(_ group: [Shot], scope: ReviewScope, visible: (Shot) -> Bool = { _ in true }) -> [String: ReviewFinding] {
        let picks = group.filter { ($0.xmp.rating ?? 0) > 0 }
        let usable = group.filter { !$0.unreadable && $0.xmp.rating != -1 && $0.analysis != nil }
        if picks.isEmpty {
            guard group.count > 1, !group.contains(where: { $0.issue != nil }),
                  scope == .missing || scope == .quality else { return [:] }
            // The all-issues pass needs only one representative per missed moment.
            let shown = scope == .missing ? usable : Array(Session.comparisonCandidates(in: usable.filter(visible)).prefix(1))
            return Dictionary(uniqueKeysWithValues: shown.map { ($0.id, ReviewFinding(missing: true)) })
        }
        guard scope != .missing else { return [:] }
        var result = [String: ReviewFinding]()
        for shot in picks where !shot.unreadable {
            guard let analysis = shot.analysis else { continue }
            let faces = shot.faceRegions
            var finding = ReviewFinding()
            finding.blink = possibleBlink(faces)
            let focus = analysis.features.first ?? .nan
            finding.soft = focus < 0.30
            var nearest = 0.055
            var bestFocus = max(0.58, focus + 0.22)
            for other in usable where other !== shot {
                guard let alt = other.analysis, alt.regions.filter(\.face).count == faces.count else { continue }
                let otherPicked = (other.xmp.rating ?? 0) > 0
                let sharpness = alt.features.first ?? 0
                guard otherPicked || (sharpness >= bestFocus && focus < 0.58) else { continue }
                let distance = analysis.distance(to: alt)
                guard distance < 0.14 else { continue }
                // A different expression can justify a second selection.
                if let a = FaceRating.score(faces), let b = FaceRating.score(alt.regions), abs(a - b) >= 2 { continue }
                if otherPicked, distance < nearest {
                    nearest = distance
                    finding.twin = other.id
                } else if !otherPicked, focus < 0.58, sharpness >= bestFocus,
                    !possibleBlink(other.faceRegions)
                {
                    bestFocus = sharpness
                    finding.sharper = other.id
                }
            }
            if finding.matches(.quality) { result[shot.id] = finding }
        }
        return result
    }
}

/// A measured native frame is independent of the highlight overlay. Never
/// substitute ISO or a scaled thumbnail for a missing noise measurement.
struct ReviewReading: Codable {
    let mode: DisplayMode
    let exposure: PreviewExposure
    let noise: NoiseMeasurement?
    let raw: Bool

    init(_ frame: DisplayFrame) {
        mode = frame.mode.markingHighlights(false)
        exposure = frame.exposure
        noise = frame.noise
        raw = frame.raw
    }

    func apply(to finding: inout ReviewFinding) {
        finding.noise = noise?.warning == true
        finding.exposure = exposure.strongCorrection
        finding.highlights = (exposure.highlightFraction(raw: raw) ?? 0) >= (raw ? 0.01 : 0.005)
    }

    var incomplete: Bool { noise == nil || (raw && exposure.recoveryRisk == nil) }
}

/// Only the optional quality pass checks native pixels. Run one low-priority
/// job at a time behind navigation, cancel on exit and retain no image buffers.
@Observable final class QualityReview {
    private(set) var findings = [String: ReviewFinding]()
    private(set) var remaining = 0
    private(set) var incomplete = 0
    @ObservationIgnored private var readings = [String: ReviewReading]()
    @ObservationIgnored private var failed = [String: DisplayMode]()
    @ObservationIgnored private var ticket = UUID()
    @ObservationIgnored private var job: Operation?
    @ObservationIgnored private var refreshJob: DispatchWorkItem?
    @ObservationIgnored private var pending = [(Source, DisplayMode)]()
    @ObservationIgnored private var targets = [String: DisplayMode]()

    func includes(_ shot: Shot, scope: ReviewScope) -> Bool {
        findings[shot.id]?.matches(scope) == true
    }

    func stop() {
        cancel()
        readings.removeAll()
        failed.removeAll()
        findings.removeAll()
    }

    private func cancel() {
        ticket = UUID()
        job?.cancel()
        job = nil
        refreshJob?.cancel()
        refreshJob = nil
        pending.removeAll()
        targets.removeAll()
        remaining = 0
        incomplete = 0
    }

    func refresh(_ session: Session) {
        let scope = session.query.review
        if scope == .all {
            if !targets.isEmpty { cancel() }
            if !findings.isEmpty { findings.removeAll() }
            return
        }
        var result = [String: ReviewFinding]()
        for group in session.groups.values {
            result.merge(ReviewFinding.inspect(group, scope: scope, visible: { session.matchesFilters($0) })) { a, _ in a }
        }
        let mode = DisplayMode(automatic: session.automaticExposure, warnings: false)
        let selected = scope.needsMeasurements ? session.shots.filter {
            ($0.xmp.rating ?? 0) > 0 && !$0.unreadable && $0.analysis != nil
        } : []
        var requested = [String: DisplayMode]()
        for shot in selected {
            let expected = mode.metering(shot)
            requested[shot.id] = expected
            if let reading = readings[shot.id], reading.mode == expected {
                var item = result[shot.id] ?? ReviewFinding()
                reading.apply(to: &item)
                if item.matches(.quality) { result[shot.id] = item }
            }
        }
        if result != findings { findings = result }
        guard requested != targets else { return }
        cancel()
        targets = requested
        for shot in selected.reversed() {
            guard let expected = requested[shot.id] else { continue }
            if let reading = readings[shot.id], reading.mode == expected {
                if reading.incomplete { incomplete += 1 }
                continue
            }
            if failed[shot.id] == expected { incomplete += 1 }
            else { pending.append((shot.source, expected)) }
        }
        remaining = pending.count
        if remaining > 0 { next(session, ticket) }
    }

    private func next(_ session: Session, _ generation: UUID) {
        guard generation == ticket, let (source, mode) = pending.popLast() else { return }
        let cache = session.cache
        // Previous RAW previews include native measurements. Reading their
        // metadata alone avoids developing every selected RAW a second time.
        let op = BlockOperation()
        op.queuePriority = .veryLow
        op.addExecutionBlock { [weak self, weak session, weak op] in
            guard op?.isCancelled == false else { return }
            let reading: ReviewReading? = autoreleasepool {
                let key = source.id + ".quality2"
                if let saved: ReviewReading = cache.read(key), saved.mode == mode,
                   !saved.raw || saved.exposure.recoveryRisk != nil { return saved }
                if let frame = cache.cachedDisplay(source, size: 0, mode: mode)
                    ?? cache.cachedFit(source, mode: mode), !frame.raw || frame.exposure.recoveryRisk != nil {
                    return ReviewReading(frame)
                }
                if Imaging.isRAW(source.url), let entry: RAWPreview = cache.read(source.id + ".rawfit1"),
                   entry.isCurrent, entry.exposure.recoveryRisk != nil,
                   entry.mode.markingHighlights(false) == mode {
                    let value = ReviewReading(mode: mode, exposure: entry.exposure, noise: entry.noise, raw: true)
                    cache.save(value, key)
                    return value
                }
                guard op?.isCancelled == false, let image = cache.load(source, 0), op?.isCancelled == false else { return nil }
                return ReviewReading(cache.frame(image, source: source, mode: mode, fullSize: true))
            }
            DispatchQueue.main.async {
                guard let self, let session, self.ticket == generation else { return }
                self.accept(reading, source: source, mode: mode, session: session)
                self.next(session, generation)
            }
        }
        job = op
        cache.detailQueue.addOperation(op)
    }

    private func accept(_ reading: ReviewReading?, source: Source, mode: DisplayMode, session: Session) {
        remaining -= 1
        if let reading {
            readings[source.id] = reading
            if reading.incomplete { incomplete += 1 }
            var item = findings[source.id] ?? ReviewFinding()
            reading.apply(to: &item)
            if item.matches(.quality), findings[source.id] != item {
                findings[source.id] = item
                if refreshJob == nil {
                    let change = DispatchWorkItem { [weak self, weak session] in
                        self?.refreshJob = nil
                        session?.updateList(recheck: false)
                    }
                    refreshJob = change
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: change)
                }
            }
        } else {
            failed[source.id] = mode
            incomplete += 1
        }
    }
}

extension ReviewReading {
    init(mode: DisplayMode, exposure: PreviewExposure, noise: NoiseMeasurement?, raw: Bool) {
        self.mode = mode
        self.exposure = exposure
        self.noise = noise
        self.raw = raw
    }
}
