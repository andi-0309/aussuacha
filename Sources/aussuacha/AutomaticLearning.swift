import Foundation

// Store intent separately from the training set. A digit can arrive before
// Vision finishes. No image content or model features go in the folder notes.
struct LocalRating: Codable {
    let verdict: Verdict
    let stars: Int
    var proposal: Int? = nil

    func matches(_ xmp: XMPState) -> Bool {
        verdict == .rejected ? (xmp.rating ?? 0) == 0 : stars == xmp.rating
    }
}

struct PreviousRating {
    let mark: LocalRating?
    let skipped: Bool
}

extension FolderNotes {
    mutating func resetLearning() {
        seen.removeAll()
        skipped.removeAll()
        ratings = [:]
        pending = nil
    }
}

extension Session {
    // Count distinct originals actually shown in the loupe. Thumbnails,
    // prefetch, repeated views, filters and bulk actions cannot advance this.
    static func nearEnd(seen: Int, readable: Int) -> Bool {
        readable > 0 && seen * 100 >= readable * 95
    }

    private var readyForLearning: Bool {
        notesReady && !busy && !scanning && !reloading && !needsReload && skippedPaths.isEmpty
            && analyzed == total && scan.jobs.isEmpty && dirty.isEmpty
            && Self.nearEnd(seen: notes.seen.count, readable: total - failed)
    }

    func scheduleLearning() {
        learningTimer?.cancel()
        learningTimer = nil
        guard readyForLearning else { return }
        let run = scan
        let job = DispatchWorkItem { [weak self, weak run] in
            guard let self, self.scan === run else { return }
            self.finishLearning()
        }
        learningTimer = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: job)
    }

    // Also called before switching folders or quitting. The serial I/O queue
    // completes the final snapshot before recovery/reading of the next folder.
    func finishLearning() {
        learningTimer?.cancel()
        learningTimer = nil
        guard readyForLearning, let folder else { return }
        let seen = shots.filter { $0.seen && !$0.unreadable }
        guard Self.nearEnd(seen: seen.count, readable: total - failed) else { return }
        let eligible = seen.filter { $0.issue == nil && $0.prediction != nil && $0.sample != nil }
        let considered = Set(eligible.map(\.id))
        let usable = eligible.filter { !$0.skipped }
        // A tour through an empty, unrated folder cannot imply thousands of
        // negative decisions. A finished selection supplies its own signal.
        let hasSelection = usable.contains { $0.decision != nil || ($0.xmp.rating ?? 0) > 0 }
        var rows = [String: Decision]()
        if hasSelection {
            for shot in usable {
                guard let sample = shot.sample, var prediction = shot.prediction else { continue }
                let mark = shot.decision
                let stars = max(0, shot.xmp.rating ?? 0)
                let verdict = mark?.verdict ?? (stars == 0 ? .unselected : .manual)
                // Grouping and analysis can change after Return. Preserve
                // the proposal actually confirmed or explicitly rejected.
                if verdict == .rejected || verdict == .confirmed, let value = mark?.proposal {
                    prediction.stars = value
                    prediction.keep = value > 0
                }
                rows[shot.id] = Decision(
                    sample: sample, prediction: prediction,
                    verdict: verdict, stars: verdict == .rejected ? -1 : stars)
            }
        }
        let decisions = rows
        let learner = learner
        io.async { [weak self] in
            do {
                try learner.applySelection(decisions, folder: folder.path, considered: considered)
                let summary = learner.summary
                DispatchQueue.main.async { self?.learningReport = summary }
            } catch {
                DispatchQueue.main.async {
                    self?.learningReport = error.localizedDescription
                    self?.notify("Lernen fehlgeschlagen · Gespeicherte Sterne bleiben erhalten")
                }
            }
        }
    }
}
