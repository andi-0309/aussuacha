import AppKit
import SwiftUI

struct Choice {
    let shot: Shot
    let edit: XMPEdit?
    let decision: LocalRating?
    init(_ shot: Shot, stars: Int? = nil, verdict: Verdict? = nil, label: String? = nil, date: Date? = nil) {
        self.shot = shot
        decision = verdict.map { LocalRating(verdict: $0, stars: stars ?? -1, proposal: shot.prediction?.stars) }
        edit =
            verdict == .rejected
            ? nil : XMPEdit(url: shot.source.sidecar, expected: shot.xmp, rating: stars, label: label, date: date)
    }
}
struct ChangeSet {
    var batch: XMPBatch?
    var choices: [Choice]
    var previous: [String: PreviousRating]
    var previousZeros: Set<String>
    var title: String
    var focus: Shot?
    var time: Bool { choices.first?.edit?.date != nil }
}

extension Session {
    func select(_ shot: Shot, extend: Bool = false, range: Bool = false) {
        endComparison()
        comparisonReturn = nil
        if extend && range {
            marked.formUnion((groups[shot.series] ?? [shot]).map(\.id))
        } else if range {
            let arranged = visible
            if let a = arranged.firstIndex(where: { $0.id == anchor }),
                let b = arranged.firstIndex(where: { $0 === shot })
            {
                marked.formUnion(arranged[min(a, b)...max(a, b)].map(\.id))
            }
        } else {
            anchor = shot.id
            if extend { toggleMark(shot) }
        }
        guard selected !== shot else { return }
        if selected != nil { restoringID = nil }
        displayID = nil
        displayedStars = nil
        displayToken = UUID()
        selected = shot
        if let held = retainedRating, held !== shot {
            retainedRating = nil
            setVisibleList(visible.filter { $0 !== held })
        }
        focusAfterSelection(shot)
        preload.update(self)
    }
    func didDisplay(_ s: Shot, ticket: UUID? = nil) {
        guard selected === s else { return }
        if displayID != s.id { revealMarks() }
        visibleTicket = ticket
        displayID = s.id
        if !s.seen {
            s.seen = true
            notes.seen.insert(s.id)
            persist()
        }
        scheduleLearning()
    }
    func toggleMark(_ s: Shot) {
        if !marked.insert(s.id).inserted { marked.remove(s.id) }
    }
    func neighbor(_ distance: Int) -> Shot? {
        let sequence = visible
        guard let i = sequence.firstIndex(where: { $0 === selected }), sequence.indices.contains(i + distance)
        else { return nil }
        return sequence[i + distance]
    }
    func move(_ step: Int, series: Bool = false, within: Bool = false) {
        guard !busy, let s = selected else { return }
        comparisonReturn = nil
        if series {
            guard let i = groupKeys.firstIndex(of: s.series), groupKeys.indices.contains(i + step) else { return }
            if let next = visible.first(where: { $0.series == groupKeys[i + step] }) { select(next) }
        } else if within {
            let group = visible.filter { $0.series == s.series }
            if let i = group.firstIndex(where: { $0 === s }) {
                select(group[(i + step + group.count) % group.count])
            }
        } else if let next = neighbor(step) {
            select(next)
        } else {
            notify(step == 1 ? "Last photo in view" : "First photo in view")
        }
    }
    func compareFavorite() {
        guard comparison == nil, !busy, panel == nil, let current = selected else { return }
        let back = comparisonReturn
        comparisonReturn = nil
        let group = visible.filter { $0.series == current.series && !$0.unreadable && matches($0) }
        guard group.count > 1, let index = group.firstIndex(where: { $0 === current }) else {
            notify("No other photos in this series are visible")
            return
        }
        guard let favorite = group.first(where: { $0.prediction?.best == true }) else {
            notify("Series favorite is out of view")
            return
        }
        // Route both directions through select so the previous display and
        // proposal cannot be confirmed while the other frame is loading.
        if current !== favorite {
            select(favorite)
            comparisonReturn = current
        } else if let back, group.contains(where: { $0 === back }) {
            select(back)
        } else if let second = group.first(where: { $0 !== current && $0.prediction?.keep == true }) {
            select(second)
        } else {
            select(group[index + 1 < group.count ? index + 1 : index - 1])
        }
    }
    func skip() {
        guard comparison == nil, !busy, let s = selected else { return }
        if !s.hasRating {
            s.skipped = true
            notes.skipped.insert(s.id)
            persist()
            scheduleLearning()
        }
        move(1)
    }
    func rate(_ stars: Int? = nil, reject: Bool = false) {
        guard comparison == nil, !busy, let s = selected, panel == nil else { return }
        guard displayID == s.id else {
            notify("Loading photo…")
            return
        }
        // Return is an explicit single-photo decision, including for a
        // previously rated frame. Batch operations still skip reviewed shots.
        if reject && s.hasRating {
            notify("Already rated · Press Return or a number to change it")
            return
        }
        if stars == nil {
            guard let p = s.prediction, p.stars == displayedStars else {
                notify("No AI pick shown yet")
                return
            }
        }
        let verdict: Verdict = reject ? .rejected : stars == nil ? .confirmed : .manual
        let value = reject ? nil : (stars ?? s.prediction?.stars)
        write(
            [Choice(s, stars: value, verdict: verdict)],
            title: reject ? "AI pick rejected" : "\(value ?? 0) ★ saved", advance: autoAdvance)
    }
    func color(_ n: Int?) {
        guard comparison == nil, !busy, let s = selected, displayID == s.id else { return }
        var name = n.map { labelNames[$0] } ?? ""
        if let n, let current = s.xmp.label, filterCounts.index(of: current) == n { name = "" }
        write([Choice(s, label: name)], title: name.isEmpty ? "Color removed" : name)
    }
    func prepare(_ list: [Shot], title: String) {
        guard comparison == nil, !busy else { return }
        bulk = list.compactMap { s in
            guard let p = s.prediction, s.issue == nil, !s.hasRating else { return nil }
            return Choice(s, stars: p.stars, verdict: .confirmed)
        }
        scope = title + (list.count == 1 ? " · 1 photo" : " · \(list.count) photos")
        panel = .batch
    }
    func synchronize(_ list: [Shot], by offset: Int) {
        let choices = list.compactMap { s -> Choice? in
            guard let d = s.info.date else { return nil }
            return Choice(s, date: d.addingTimeInterval(Double(offset)))
        }
        guard !choices.isEmpty else { return }
        panel = nil
        if let previous = history.last, previous.time, choices.count == previous.choices.count,
            choices.allSatisfy({ choice in
                let url = choice.shot.source.sidecar
                return previous.batch?.states[url]?.date == choice.edit?.date
                    && choice.shot.xmp.date == choice.edit?.date
            })
        {
            notify("Time adjustment already applied")
            return
        }
        let title = choices.count == 1 ? "Capture time adjusted" : "Capture time adjusted for \(choices.count) photos"
        write(choices, title: title)
    }

    // Only the main thread touches Shot objects. The worker receives immutable
    // sidecar expectations, source versions and the exact displayed decisions.
    func write(_ choices: [Choice], title: String, advance: Bool = false, undoing: Bool? = nil) {
        guard comparison == nil, !busy, !choices.isEmpty else { return }
        let prior = undoing.flatMap { $0 ? history.last : future.last }
        guard undoing == nil || prior != nil else { return }
        if let problemShot = choices.first(where: { $0.shot.issue != nil })?.shot {
            problem("\(problemShot.name) · \(problemShot.issue ?? "")")
            return
        }
        let current = selected
        let next = advance ? neighbor(1) : nil
        let start = prior?.focus ?? current
        let source = choices.map(\.shot.source)
        let edits = choices.compactMap(\.edit)
        var previous = [String: PreviousRating]()
        for choice in choices where choice.decision != nil {
            let item = choice.shot
            previous[item.id] = PreviousRating(mark: item.decision, skipped: item.skipped)
        }
        let oldRatings = previous
        let previousZeros = Set(choices.lazy.filter { $0.shot.confirmedZero }.map(\.shot.id))
        comparisonReturn = nil
        busy = true
        io.async {
            do {
                for s in source { try s.validate() }
                let batch: XMPBatch?
                if let prior {
                    batch = try prior.batch.map(self.store.undo)
                } else {
                    batch = edits.isEmpty ? nil : try self.store.apply(edits)
                }
                var stamps = [URL: String]()
                if let batch {
                    for (url, state) in batch.states { stamps[url] = state.verifiedRevision(url) }
                }
                let revisions = stamps
                DispatchQueue.main.async {
                    self.writeVersion &+= 1
                    let change = ChangeSet(
                        batch: batch, choices: choices, previous: oldRatings, previousZeros: previousZeros,
                        title: title, focus: start)
                    if undoing == true {
                        self.history.removeLast()
                        self.future.append(change)
                    } else {
                        if undoing == false { self.future.removeLast() } else { self.future.removeAll() }
                        self.history.append(change)
                        if self.history.count > 150 { self.history.removeFirst() }
                    }
                    for c in choices {
                        let s = c.shot
                        if let updated = batch?.states[s.source.sidecar] {
                            s.xmp = updated
                            s.sidecarRevision = revisions[s.source.sidecar]
                            self.index(s)
                        }
                        if c.decision != nil {
                            if let before = prior?.previous[s.id] {
                                s.decision = before.mark
                                s.skipped = before.skipped
                            } else {
                                s.decision = c.decision
                                s.skipped = false
                            }
                            if self.notes.ratings == nil { self.notes.ratings = [:] }
                            self.notes.ratings?[s.id] = s.decision
                            if s.skipped {
                                self.notes.skipped.insert(s.id)
                            } else {
                                self.notes.skipped.remove(s.id)
                            }
                            self.setConfirmedZero(s, prior?.previousZeros.contains(s.id) ?? (c.edit?.rating == 0))
                        }
                    }
                    self.scheduleIndexWrite()
                    self.persist(now: true)
                    self.busy = false
                    self.scheduleLearning()
                    if change.time {
                        self.query.sort = .date
                        self.query.reverse = false
                        self.regroup(force: true)
                    }
                    if self.query.review != .all { self.quality.refresh(self) }
                    if let start, next == nil, choices.count == 1, choices[0].shot === start,
                        choices[0].decision != nil, !self.matches(start), self.matches(start, ignoringStars: true)
                    {
                        self.retainedRating = start
                    }
                    if let undoing {
                        if let start, !self.matches(start), self.retainedRating !== start { self.query = Query() }
                        self.updateList(prefer: start)
                        self.notify((undoing ? "Undo · " : "Redo · ") + title)
                    } else {
                        self.updateList(prefer: next, recheck: false)
                        self.notify(advance && next == nil ? "\(title) · End of view" : title)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    self.problem("\(title) – Operation failed.\n\(error.localizedDescription)") {
                        self.write(choices, title: title, advance: advance, undoing: undoing)
                    }
                }
            }
        }
    }
    func undo(redo: Bool = false) {
        guard !busy, let change = redo ? future.last : history.last else { return }
        write(change.choices, title: change.title, undoing: !redo)
    }
    func resetModel() {
        guard !busy else { return }
        busy = true
        io.async {
            do {
                try self.learner.reset()
                DispatchQueue.main.async {
                    self.busy = false
                    self.history = []
                    self.future = []
                    for shot in self.shots {
                        shot.decision = nil
                        shot.seen = false
                        shot.skipped = false
                    }
                    self.learningReport = self.learner.summary
                    let generation = UUID().uuidString
                    self.prefs.set(generation, forKey: "generation")
                    self.notes.generation = generation
                    self.importingLegacy = false
                    self.notes.resetLearning()
                    self.persist(now: true)
                    self.regroup(force: true)
                    self.notify("Personal Selection reset")
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    self.problem(error.localizedDescription)
                }
            }
        }
    }
    func clearCache() {
        guard !busy else { return }
        let old = folder
        let id = selected?.id
        stop()
        busy = true
        cache.memory.removeAllObjects()
        cache.displayFrames.removeAllObjects()
        cache.detailFrames.removeAllObjects()
        io.async {
            do {
                if FileManager.default.fileExists(atPath: self.paths.cache.path) {
                    try FileManager.default.removeItem(at: self.paths.cache)
                }
                try self.paths.ensure()
                DispatchQueue.main.async {
                    self.busy = false
                    if let old { self.open(old, restoring: id, rebuildIndex: true) }
                    self.notify("Cache cleared · Learned preferences kept")
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    self.problem(error.localizedDescription)
                }
            }
        }
    }
}
