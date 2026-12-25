import Foundation

/// Main-thread scheduling only. Decoding, exposure and noise measurement run on
/// PictureCache's queues. A speculative read never calls Session.didDisplay.
final class NeighborPreload {
    private struct Window: Equatable {
        let current: String
        let neighbors: [String]
        let modes: [String: DisplayMode]
    }

    private var window: Window?
    private var direction = 1
    private var previews = [String: Operation]()
    private var stored = [String: Operation]()
    private var details = [String: Operation]()
    private var previewStart: DispatchWorkItem?
    private var detailStart: DispatchWorkItem?

    func stop() {
        previewStart?.cancel()
        detailStart?.cancel()
        previewStart = nil
        detailStart = nil
        previews.values.forEach { $0.cancel() }
        details.values.forEach { $0.cancel() }
        stored.values.forEach { $0.cancel() }
        stored.removeAll()
        previews.removeAll()
        details.removeAll()
        window = nil
        direction = 1
    }

    func update(_ session: Session) {
        guard let current = session.selected, let index = session.index else {
            resetPriorities(session.scan)
            stop()
            return
        }
        let visible = session.visible
        if let old = window?.current, old != current.id {
            if index > 0, visible[index - 1].id == old { direction = 1 }
            if index + 1 < visible.count, visible[index + 1].id == old { direction = -1 }
        }
        var nearby = [1, -1, 2, -2, 3, -3].compactMap { offset -> Shot? in
            let i = index + offset * direction
            return visible.indices.contains(i) && !visible[i].unreadable ? visible[i] : nil
        }
        // Warm one extra fitted comparison without displacing either immediate
        // neighbor from the native-resolution budget.
        let immediate = Array(nearby.prefix(2))
        if let candidate = session.comparisonAlternative(for: current),
            candidate !== current, !nearby.contains(where: { $0 === candidate })
        {
            nearby.append(candidate)
        }
        let mode = DisplayMode(automatic: session.automaticExposure, warnings: session.showClipping)
        // A newly analyzed neighbor needs its own metered preview even when
        // the selection and the global exposure switch haven't changed.
        let modes = Dictionary(uniqueKeysWithValues: ([current] + nearby).map { ($0.id, mode.metering($0)) })
        let next = Window(current: current.id, neighbors: nearby.map(\.id), modes: modes)
        guard next != window else { return }
        resetPriorities(session.scan)
        session.scan.jobs[current.id]?.queuePriority = .veryHigh
        for neighbor in nearby { session.scan.jobs[neighbor.id]?.queuePriority = .high }

        // Retain overlapping work while moving through a burst. Promote an
        // in-flight neighbor as soon as the photographer navigates to it.
        previewStart?.cancel()
        detailStart?.cancel()
        let lastModes = window?.modes
        func unchanged(_ id: String) -> Bool { modes[id] == lastModes?[id] }
        window = next
        let cache = session.cache
        let sources = nearby.map(\.source)
        let native = nativeSources(immediate, current: current, mode: mode, budget: cache.detailFrames.totalCostLimit)
        func retained(_ jobs: [String: Operation], _ keep: [Source]) -> [String: Operation] {
            jobs.filter { id, op in
                guard !op.isFinished, !op.isCancelled else { return false }
                guard unchanged(id) && (id == current.id || keep.contains(where: { $0.id == id })) else {
                    op.cancel()
                    return false
                }
                if id == current.id { op.queuePriority = .veryHigh }
                return true
            }
        }
        let fits = sources.filter { source in
            !Imaging.isRAW(source.url) || !native.contains(where: { $0.id == source.id })
        }
        // An in-flight reduction may move into the full-size window while
        // decoding. Promote it instead of cancelling and reopening the RAW.
        for source in native where unchanged(source.id) && Imaging.isRAW(source.url) {
            if let op = previews[source.id], op.isExecuting && !op.isCancelled {
                op.queuePriority = .low
            }
        }
        previews = retained(previews, sources)
        details = retained(details, native)
        stored = retained(stored, sources)
        guard !nearby.isEmpty else { return }

        // Start with full-resolution neighbors. Fit-only RAW requests run
        // on the same serial queue, behind the current picture and these two.
        let full = DispatchWorkItem { [weak self] in
            guard let self, self.window == next else { return }
            for source in native where self.details[source.id] == nil {
                guard let mode = modes[source.id] else { continue }
                self.details[source.id] = cache.fetchDisplay(
                    source, size: 0, mode: mode, priority: .low
                ) { _ in }
            }
        }
        detailStart = full
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(45), execute: full)
        let small = DispatchWorkItem { [weak self] in
            guard let self, self.window == next else { return }
            // Disk reads must not wait behind any native RAW work.
            for source in sources where Imaging.isRAW(source.url) && self.stored[source.id] == nil {
                guard let mode = modes[source.id] else { continue }
                self.stored[source.id] = cache.fetchStoredFit(source, mode: mode, priority: .low) { _ in }
            }
            for source in fits where self.previews[source.id] == nil {
                guard let mode = modes[source.id] else { continue }
                let raw = Imaging.isRAW(source.url)
                self.previews[source.id] = cache.fetchDisplay(
                    source, size: raw ? 0 : 1600, mode: mode, priority: .veryLow, fitOnly: raw
                ) { _ in }
            }
        }
        previewStart = small
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(75), execute: small)
    }

    private func resetPriorities(_ scan: Scan) {
        guard let window else { return }
        for id in window.neighbors + [window.current] { scan.jobs[id]?.queuePriority = .normal }
    }

    // Budget the original, its developed pixels and any highlight mask.
    // Always leave room for the visible shot before speculating on neighbors.
    private func nativeSources(_ nearby: [Shot], current: Shot, mode: DisplayMode, budget: Int) -> [Source] {
        func bytes(_ shot: Shot) -> Double {
            let pixels = Double(shot.info.width) * Double(shot.info.height)
            let planes = 1 + (mode.automatic ? 1 : 0) + (mode.warnings ? 1 : 0)
            return (pixels > 0 ? pixels : 24_000_000) * 4 * Double(planes)
        }
        var available = Double(budget) - bytes(current)
        var result = [Source]()
        for shot in nearby {
            let cost = bytes(shot)
            if cost <= available {
                available -= cost
                result.append(shot.source)
            }
        }
        return result
    }
}
