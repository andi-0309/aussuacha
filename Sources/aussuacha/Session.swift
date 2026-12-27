import AppKit
import SwiftUI

enum Ordering: String, CaseIterable {
    case date = "Capture time"
    case name = "File name"
    case camera = "Camera"
    case rating = "Rating"
    case label = "Color"
    case proposal = "AI pick"
    case rank = "Series favorite"
}
enum ColorFilter: Hashable {
    case unlabelled
    case slot(Int)
    case custom(String)
}

struct Query: Equatable {
    var camera = ""
    var stars = Set<Int>()
    var colors = Set<ColorFilter>()
    var review: ReviewScope = .all
    var sort = Ordering.date
    var reverse = false
    var active: Bool { review != .all || !camera.isEmpty || !stars.isEmpty || !colors.isEmpty }

    mutating func toggleStar(_ rating: Int) { stars.formSymmetricDifference([rating]) }
    mutating func toggleColor(_ color: ColorFilter) { colors.formSymmetricDifference([color]) }
}
struct FolderNotes: Codable {
    var seen = Set<String>()
    var skipped = Set<String>()
    var series = [String: String]()
    var ratings: [String: LocalRating]?
    var pending: [String: Int]?  // Manual ratings awaiting features in 1.2
    var lockedZero: Set<String>?
    var generation: String?
}
enum Panel: String, Identifiable {
    case clock, guide, model, batch, failure
    var id: String { rawValue }
}

final class Scan {
    let queue = OperationQueue()
    let analysis = OperationQueue()
    var jobs = [String: Operation]()
    init() {
        queue.maxConcurrentOperationCount = 1
        analysis.maxConcurrentOperationCount = 2
        analysis.qualityOfService = .utility
    }
    func stop() {
        queue.cancelAllOperations()
        analysis.cancelAllOperations()
        jobs.removeAll()
    }
}

@Observable final class Session {
    let paths: Paths
    let cache: PictureCache
    let learner: Learner
    let store: XMPStore
    let indexQueue = DispatchQueue(label: "de.aussuacha.gallery", qos: .utility)
    let io = DispatchQueue(label: "de.aussuacha.changes", qos: .userInitiated)
    let prefs: UserDefaults
    var recent: [String]
    var folder: URL?
    var shots = [Shot]()
    var visible = [Shot]()
    var groups = [String: [Shot]]()
    var groupKeys = [String]()
    var cameras = [String]()
    var selected: Shot?
    // Only the jump to the favorite needs a return address. From the other
    // photo B always resolves the current favorite afresh.
    @ObservationIgnored var comparisonReturn: Shot?
    var comparison: ComparisonPreview?
    @ObservationIgnored var comparisonKey: UInt16?
    var quality = QualityReview()
    var reviewViewsOpen = false
    var collapseSeries: Bool {
        didSet { prefs.set(collapseSeries, forKey: "collapseSeries") }
    }
    @ObservationIgnored var beforeCheck: (query: Query, photo: String?)?
    var photoOnly = false {
        didSet {
            endComparison()
            revealMarks()
        }
    }
    var fadeMarks: Bool {
        didSet {
            prefs.set(fadeMarks, forKey: "fadeFaceMarks")
            revealMarks()
        }
    }
    var marksHidden = false
    var showsFaceMarks: Bool { faceMarks && !marksHidden && !photoOnly }
    @ObservationIgnored var fadeTask: DispatchWorkItem?
    @ObservationIgnored var previousReviewKey: TimeInterval?
    var marked = Set<String>()
    // A changed star rating can leave the active filter. Keep only the
    // current shot in place until the next navigation or filter change.
    @ObservationIgnored var retainedRating: Shot?
    var query = Query() {
        didSet {
            if query != oldValue {
                endComparison()
                comparisonReturn = nil
                retainedRating = nil
            }
        }
    }
    var autoAdvance: Bool {
        didSet { prefs.set(autoAdvance, forKey: "autoAdvance") }
    }
    var film = true
    var keptCount = 0
    var suggestedCount = 0
    var inspector = true
    var boxes = false
    var faceMarks = true { didSet { revealMarks() } }
    var personalized: Bool {
        didSet {
            guard oldValue != personalized else { return }
            prefs.set(personalized, forKey: "personalized")
            comparisonReturn = nil
            // Only refresh proposals. Keep the current picture, filter, seen
            // markers and all XMP decisions exactly as they are.
            for items in groups.values { predict(items) }
            if !shots.isEmpty { updateList(prefer: selected) }
        }
    }
    var automaticExposure: Bool {
        didSet {
            prefs.set(automaticExposure, forKey: "automaticExposure")
            if automaticExposure != oldValue {
                endComparison()
                preload.update(self)
                if query.review.needsMeasurements { updateList() }
            }
        }
    }
    var showClipping = false {
        didSet {
            if showClipping != oldValue {
                endComparison()
                preload.update(self)
            }
        }
    }
    // A held key temporarily reveals the original on the main photo and in
    // the detail views. Never persist this or change the user's A/J choices.
    var originalKey: UInt16?
    var showOriginal: Bool { originalKey != nil }
    var immersive = false
    var hoveredRegion: Int?
    var detailWidth: CGFloat?
    @ObservationIgnored var effectiveWidth: CGFloat = 330
    var sideCenter: CGPoint?
    var sideZoom: CGFloat = 1
    var sideManual = false
    var preset: CGFloat = 1
    @ObservationIgnored var spaceDown: TimeInterval?
    @ObservationIgnored var momentary = false
    var busy = false
    var scanning = false
    var total = 0
    var analyzed = 0
    var failed = 0
    var filterCounts = FilterCounts()
    var skippedPaths = Set<String>()
    var restoredRecords = 0
    var indexUnavailable = false
    @ObservationIgnored var indexChanges = IndexChanges()
    @ObservationIgnored var indexWork: DispatchWorkItem?

    func setConfirmedZero(_ shot: Shot, _ confirmed: Bool) {
        shot.confirmedZero = confirmed && shot.xmp.rating == 0
        if shot.confirmedZero {
            if notes.lockedZero == nil { notes.lockedZero = [] }
            notes.lockedZero?.insert(shot.id)
        } else {
            notes.lockedZero?.remove(shot.id)
        }
    }
    var reloading = false
    var needsReload = false
    @ObservationIgnored var writeVersion = 0
    @ObservationIgnored var polling: DispatchWorkItem?
    var panel: Panel? { didSet { if panel != nil { endComparison() } } }
    var error = ""
    var retry: (() -> Void)?
    var message = ""
    var zoom: CGFloat = 0
    var center = CGPoint(x: 0.5, y: 0.5)
    var regionIndex = 0
    var manual: CGPoint?
    var displayID: String?
    var displayToken = UUID()
    @ObservationIgnored var visibleTicket: UUID?
    @ObservationIgnored var learningTimer: DispatchWorkItem?
    @ObservationIgnored var importingLegacy = false
    var learningReport = ""
    var displayedStars: Int?
    var history = [ChangeSet]()
    var future = [ChangeSet]()
    var bulk: [Choice] = []
    var scope = ""
    var labelNames: [String] {
        didSet { prefs.set(labelNames, forKey: "labels") }
    }
    @ObservationIgnored var notes = FolderNotes()
    @ObservationIgnored var scan = Scan()
    @ObservationIgnored var notesWork: DispatchWorkItem?
    @ObservationIgnored var dirty = Set<String>()
    @ObservationIgnored var refresh: DispatchWorkItem?
    @ObservationIgnored weak var reviewWindow: NSWindow?
    @ObservationIgnored var monitor: Any?
    @ObservationIgnored let preload = NeighborPreload()
    @ObservationIgnored var anchor: String?
    @ObservationIgnored var restoringID: String?
    @ObservationIgnored var notesReady = false
    @ObservationIgnored var lastNotice = UUID()
    static let bridge = ["Select", "Second", "Approved", "Review", "To Do"]
    static let colors = ["Red", "Yellow", "Green", "Blue", "Purple"]
    // These are literal XMP values. Keep them available for existing Adobe workflows.
    static let germanBridge = ["Rot", "Gelb", "Genehmigt", "Blau", "In Arbeit"]
    static let germanColors = ["Rot", "Gelb", "Grün", "Blau", "Lila"]
    init(paths: Paths = .standard, prefs: UserDefaults = .standard) {
        self.paths = paths
        self.prefs = prefs
        autoAdvance = prefs.bool(forKey: "autoAdvance")
        collapseSeries = prefs.bool(forKey: "collapseSeries")
        fadeMarks = prefs.object(forKey: "fadeFaceMarks") as? Bool ?? true
        personalized = prefs.object(forKey: "personalized") as? Bool ?? true
        automaticExposure = prefs.object(forKey: "automaticExposure") as? Bool ?? true
        try? paths.ensure()
        cache = PictureCache(paths.cache)
        store = XMPStore(directory: paths.support.appending(path: "Transaktionen"))
        learner = Learner(directory: paths.support.appending(path: "Auswahl"))
        learningReport = learner.summary
        recent = prefs.stringArray(forKey: "recent") ?? []
        let names = prefs.stringArray(forKey: "labels") ?? []
        labelNames = names.count == 5 ? names : Session.bridge
    }

    var currentGroup: [Shot] {
        guard let s = selected else { return [] }
        return groups[s.series] ?? [s]
    }
    var index: Int? {
        guard let s = selected else { return nil }
        return visible.firstIndex { $0 === s }
    }
    var notesURL: URL? { folder.map { paths.support.appending(path: Paths.key($0.path) + ".plist") } }

    func persist(now: Bool = false) {
        guard notesReady, let url = notesURL else { return }
        notesWork?.cancel()
        let value = notes
        let job = DispatchWorkItem { [weak self] in
            do { try PropertyListEncoder().encode(value).write(to: url, options: .atomic) } catch {
                DispatchQueue.main.async { self?.notify("Could not save your selection locally.") }
            }
        }
        notesWork = job
        if now {
            io.async(execute: job)
            notesWork = nil
        } else {
            io.asyncAfter(deadline: .now() + 0.55, execute: job)
        }
    }
    func notify(_ text: String) {
        let n = UUID()
        lastNotice = n
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if self.lastNotice == n { self.message = "" } }
    }
    func problem(_ text: String, retry: (() -> Void)? = nil) {
        self.error = text
        self.retry = retry
        panel = .failure
    }
    func choose() {
        guard !busy else { return }
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.prompt = "Open Photo Folder"
        dialog.message = "Includes subfolders and skips Lightroom previews."
        dialog.allowsMultipleSelection = false
        if dialog.runModal() == .OK, let url = dialog.url { open(url) }
    }
    func stop() {
        guard !busy else { return }
        finishLearning()
        finishIndex()
        restoredRecords = 0
        indexUnavailable = false
        persist(now: true)
        notesReady = false
        endComparison()
        beforeCheck = nil
        reviewViewsOpen = false
        quality.stop()
        photoOnly = false
        endKeyboardReview()
        polling?.cancel()
        polling = nil
        needsReload = false
        reloading = false
        filterCounts = FilterCounts()
        skippedPaths = []
        scan.stop()
        scan = Scan()
        refresh?.cancel()
        refresh = nil
        dirty.removeAll()
        preload.stop()
        selected = nil
        comparisonReturn = nil
        displayID = nil
        displayedStars = nil
        shots = []
        visible = []
        groups = [:]
        groupKeys = []
        cameras = []
        total = 0
        analyzed = 0
        failed = 0
        notes = FolderNotes()
        suggestedCount = 0
        keptCount = 0
        marked = []
        query = Query()
        anchor = nil
        history = []
        future = []
        bulk = []
        retry = nil
        folder = nil
        scanning = false
        zoom = 0
        manual = nil
        sideCenter = nil
        sideManual = false
        hoveredRegion = nil
        originalKey = nil
        spaceDown = nil
        momentary = false
        message = ""
    }
    func open(_ input: URL, restoring id: String? = nil, selecting picture: URL? = nil, rebuildIndex: Bool = false) {
        guard !busy else { return }
        stop()
        let url = input.standardizedFileURL.resolvingSymlinksInPath()
        folder = url
        restoringID = id
        scanning = true
        let run = scan
        let file = notesURL!
        let op = BlockOperation()
        op.addExecutionBlock { [weak self, weak op] in
            guard let self, let op else { return }
            do {
                try self.paths.ensure()
                try self.io.sync { try self.store.recover() }
                let notes =
                    (try? PropertyListDecoder().decode(FolderNotes.self, from: Data(contentsOf: file)))
                    ?? FolderNotes()
                var skipped = Set<String>()
                let sources = try Source.list(
                    url, skipped: { skipped.insert($0.path) }, cancelled: { op.isCancelled })
                let unreadable = skipped
                if op.isCancelled { return }
                // Validate the actual folder first. Cached paths never determine
                // which photos exist or which sidecars are safe to edit.
                GalleryDatabase.migrateLegacyIndex(in: url)
                var rows = (try? GalleryDatabase(GalleryDatabase.location(url), create: false)
                    .payloads(cancelled: { op.isCancelled })) ?? [:]
                if op.isCancelled { return }
                let warm = !rebuildIndex && !rows.isEmpty
                let emptyRemovals = sources.isEmpty && unreadable.isEmpty ? Set(rows.keys) : []
                // Only select a file returned by this scan. This also handles
                // duplicate filenames in separate camera subfolders.
                let requestedID = picture.flatMap { target -> String? in
                    let path = target.standardizedFileURL.resolvingSymlinksInPath().path
                    return sources.first { $0.url.path == path }?.id
                }
                DispatchQueue.main.async {
                    guard run === self.scan else { return }
                    self.restoringID = id ?? requestedID
                    self.notes = notes
                    if notes.generation != self.prefs.string(forKey: "generation") {
                        self.notes.resetLearning()
                        self.notes.generation = self.prefs.string(forKey: "generation")
                    }
                    self.importingLegacy = self.notes.ratings == nil
                    self.skippedPaths = unreadable
                    self.total = sources.count
                    self.notesReady = true
                    self.recent = Array(([url.path] + self.recent.filter { $0 != url.path }).prefix(10))
                    self.prefs.set(self.recent, forKey: "recent")
                    if sources.isEmpty {
                        self.forget(emptyRemovals)
                        self.flushIndex()
                        self.scanning = false
                        self.scheduleCheck()
                    }
                }
                let firstCount = warm && sources.count > 256 ? 32 : 0
                var decoded = ArraySlice<GalleryRow?>()
                var buffer = [Record]()
                var start = Date()
                for (i, s) in sources.enumerated() {
                    if op.isCancelled { return }
                    if warm && decoded.isEmpty {
                        let count = i == 0 && firstCount > 0 ? firstCount : 512
                        let payloads = sources[i...].prefix(count).map { rows.removeValue(forKey: $0.relativeName) }
                        decoded = GalleryRow.decodeBatch(payloads, cancelled: { op.isCancelled })[...]
                        if op.isCancelled { return }
                    }
                    if rebuildIndex { rows.removeValue(forKey: s.relativeName) }
                    let saved = warm ? decoded.removeFirst() : nil
                    buffer.append(autoreleasepool { self.cache.record(s, indexed: saved) })
                    // Make the first filmstrip available while we decode the
                    // remaining index rows, without regrouping every few shots.
                    let firstWindow = i + 1 == firstCount
                    let last = i + 1 == sources.count
                    if firstWindow || last || Date().timeIntervalSince(start) >= 0.2 || (!warm && buffer.count >= 512) {
                        let batch = buffer
                        let removed = last && unreadable.isEmpty ? Set(rows.keys) : []
                        buffer.removeAll(keepingCapacity: true)
                        start = Date()
                        DispatchQueue.main.async {
                            guard run === self.scan else { return }
                            self.forget(removed)
                            self.add(batch, last: last)
                        }
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard run === self.scan else { return }
                    self.scanning = false
                    self.problem(error.localizedDescription) { self.open(url) }
                }
            }
        }
        run.queue.addOperation(op)
    }

    func makeShot(_ record: Record) -> Shot {
        let item = Shot(record)
        item.skipped = notes.skipped.contains(item.id)
        item.seen = notes.seen.contains(item.id)
        if let mark = notes.ratings?[item.id], mark.matches(item.xmp) {
            item.decision = mark
        } else if importingLegacy {
            if let n = notes.pending?[item.id], n == item.xmp.rating {
                item.decision = LocalRating(verdict: .manual, stars: n)
            } else if let old = learner.decision(item.id), old.verdict != .unselected,
                old.verdict == .rejected || old.stars == item.xmp.rating
            {
                item.decision = LocalRating(
                    verdict: old.verdict, stars: old.stars, proposal: old.prediction.stars)
            }
        }
        if item.xmp.rating == 0 {
            setConfirmedZero(
                item,
                item.decision?.stars == 0
                    || notes.lockedZero?.contains(item.id) == true)
        }
        return item
    }
    func appendRecords(_ records: [Record]) {
        for record in records {
            let item = makeShot(record)
            if !record.indexHit { index(item) }
            shots.append(item)
            if item.analysis == nil {
                schedule(item)
            } else {
                analyzed += 1
                dirty.insert(item.id)
            }
        }
    }

    func add(_ records: [Record], last: Bool) {
        restoredRecords += records.lazy.filter(\.indexHit).count
        appendRecords(records)
        if last { flushIndex() } else { scheduleIndexWrite() }
        if last {
            if importingLegacy {
                importingLegacy = false
                notes.ratings = Dictionary(
                    uniqueKeysWithValues: shots.compactMap { item in
                        item.decision.map { (item.id, $0) }
                    })
                notes.pending = nil
                persist()
            }
            scanning = false
            scheduleCheck()
        }
        cameras = Set(shots.map(\.camera)).sorted()
        regroup()
        if let target = restoringID, let shot = shots.first(where: { $0.id == target }) {
            restoringID = nil
            select(shot)
        }
    }
    func schedule(_ s: Shot) {
        let run = scan
        let op = BlockOperation()
        let source = s.source
        op.addExecutionBlock { [weak op, weak self, weak run, weak s] in
            guard let self, op?.isCancelled == false else { return }
            let a = autoreleasepool { self.cache.analyze(source) }
            if op?.isCancelled != false { return }
            DispatchQueue.main.async {
                guard let run, run === self.scan, let s, let op, run.jobs[s.id] === op else { return }
                run.jobs.removeValue(forKey: s.id)
                s.analysis = a
                if a != nil {
                    self.index(s)
                    if run.jobs.isEmpty { self.flushIndex() } else { self.scheduleIndexWrite() }
                }
                if s === self.selected { self.focusAfterAnalysis(s) }
                s.unreadable = a == nil
                self.analyzed += 1
                if a == nil { self.failed += 1 }
                self.dirty.insert(s.id)
                self.debounce(immediate: s === self.selected || run.jobs.isEmpty)
            }
        }
        scan.jobs[s.id] = op
        run.analysis.addOperation(op)
    }
    func debounce(immediate: Bool) {
        if refresh != nil && !immediate { return }
        refresh?.cancel()
        let run = scan
        let job = DispatchWorkItem { [weak self] in
            guard let self, run === self.scan else { return }
            self.refresh = nil
            if !self.dirty.isEmpty { self.regroup() }
        }
        refresh = job
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediate ? 0.015 : 0.42), execute: job)
    }

    static func chronological(_ a: Shot, _ b: Shot) -> Bool {
        let t1 = a.date ?? .distantFuture
        let t2 = b.date ?? .distantFuture
        return t1 == t2 ? a.name < b.name : t1 < t2
    }
    static func similar(_ a: Shot, _ b: Shot) -> Bool {
        guard let x = a.analysis, let y = b.analysis else { return false }
        let dt: Double
        if let d = a.date, let e = b.date { dt = abs(d.timeIntervalSince(e)) } else { dt = 15 }
        guard dt <= 90 else { return false }
        let delta: Double
        if let d = b.distances[a.id] {
            delta = d
        } else {
            delta = x.distance(to: y)
            if b.distances.count > 16 { b.distances.removeAll(keepingCapacity: true) }
            b.distances[a.id] = delta
        }
        return delta <= (dt <= 2 ? 0.25 : dt <= 12 ? 0.16 : 0.095)
    }
    func regroup(force: Bool = false, prefer: Shot? = nil) {
        var next = [String: [Shot]]()
        var recentShots: [Shot] = []
        var changes = Set<String>()
        shots.sort(by: Self.chronological)
        for item in shots {
            var key = item.id
            if let custom = notes.series[item.id] {
                key = custom
            } else if item.analysis != nil {
                // A second photographer can interleave another view of the
                // same moment. Consider nearby shots across camera bodies.
                var tried = Set<String>()
                for p in recentShots.reversed() where tried.insert(p.series).inserted {
                    guard Self.similar(p, item), let segment = next[p.series],
                        segment.count < 90, segment.count < 3 || Self.similar(segment[0], item)
                    else { continue }
                    key = p.series
                    break
                }
                recentShots.append(item)
                if recentShots.count > 6 { recentShots.removeFirst() }
            }
            if key != item.series || dirty.contains(item.id)
                || item.prediction == nil
            {
                changes.insert(item.series)
                changes.insert(key)
                if item.series != key { item.series = key }
            }
            next[key, default: []].append(item)
        }
        dirty.removeAll()
        for (key, items) in next where force || changes.contains(key) || groups[key]?.count != items.count {
            predict(items)
        }
        groups = next
        updateList(prefer: prefer)
        scheduleLearning()
    }
    func predict(_ items: [Shot]) {
        let values = learner.predict(items.compactMap(\.sample), personalized: personalized)
        for item in items {
            guard let value = values[item.id] else { continue }
            let old = item.prediction
            if old?.strength != value.strength || old?.generalStrength != value.generalStrength
                || old?.stars != value.stars || old?.best != value.best || old?.reason != value.reason
                || old?.seriesSize != value.seriesSize || old?.uncertain != value.uncertain
                || old?.generalBest != value.generalBest || old?.selectionScore != value.selectionScore
            {
                item.prediction = value
                if item === selected && old?.stars != value.stars { displayedStars = nil }
            }
        }
    }
    func assignGroup(_ items: [Shot], together: Bool) {
        comparisonReturn = nil
        let key = UUID().uuidString
        for s in items { notes.series[s.id] = together ? key : UUID().uuidString }
        persist()
        regroup(force: true)
    }
    func matchesFilters(_ s: Shot, ignoringStars: Bool = false) -> Bool {
        if !query.camera.isEmpty && s.camera != query.camera { return false }
        if !query.colors.isEmpty && !query.colors.contains(filterCounts.color(for: s.xmp.label)) { return false }
        return ignoringStars || query.stars.isEmpty || query.stars.contains(s.xmp.rating ?? 0)
    }
    func matches(_ s: Shot, ignoringStars: Bool = false) -> Bool {
        matchesFilters(s, ignoringStars: ignoringStars) &&
            (ignoringStars || query.review == .all || quality.includes(s, scope: query.review))
    }
    func setVisibleList(_ list: [Shot]) {
        if !list.elementsEqual(visible, by: { $0 === $1 }) { visible = list }
        var keys = Set<String>()
        let order = list.compactMap { keys.insert($0.series).inserted ? $0.series : nil }
        if groupKeys != order { groupKeys = order }
    }

    func updateList(prefer: Shot? = nil, recheck: Bool = true) {
        let suggested = shots.reduce(0) { $0 + ($1.prediction?.keep == true ? 1 : 0) }
        if suggestedCount != suggested { suggestedCount = suggested }
        let keep = shots.reduce(0) { $0 + (($1.xmp.rating ?? 0) > 0 ? 1 : 0) }
        if keep != keptCount { keptCount = keep }
        let tally = FilterCounts(shots, labelNames: labelNames)
        if filterCounts != tally { filterCounts = tally }
        let filter = query
        if recheck { quality.refresh(self) }
        if let held = retainedRating,
            held !== (prefer ?? selected) || matches(held) || !matches(held, ignoringStars: true)
        {
            retainedRating = nil
        }
        let held = retainedRating
        var list = filter.active ? shots.filter { $0 === held || matches($0) } : shots
        switch filter.sort {
        case .date: break
        case .name: list.sort { Source.filenameOrder($0.source, $1.source) }
        case .camera: list.sort { $0.camera < $1.camera }
        case .label: list.sort { ($0.xmp.label ?? "") < ($1.xmp.label ?? "") }
        case .rating: list.sort { ($0.xmp.rating ?? 0) > ($1.xmp.rating ?? 0) }
        case .proposal: list.sort { ($0.prediction?.stars ?? -1) > ($1.prediction?.stars ?? -1) }
        case .rank: list.sort { ($0.prediction?.best == true) && ($1.prediction?.best != true) }
        }
        if filter.reverse { list.reverse() }
        // A new rating outside the filter must not reorder the other rating
        // groups or move the current photo away from its previous neighbors.
        if filter.sort == .rating, let held, let previous = visible.firstIndex(where: { $0 === held }),
            let current = list.firstIndex(where: { $0 === held }), current != previous
        {
            list.remove(at: current)
            list.insert(held, at: min(previous, list.count))
        }
        setVisibleList(list)
        if let comparison, comparisonAlternative(for: selected) !== comparison.shot { endComparison() }
        let target = prefer ?? selected
        if let s = target, list.contains(where: { $0 === s }) {
            if s !== selected { select(s) } else { preload.update(self) }
        } else if let s = list.first {
            select(s)
        } else {
            endComparison()
            photoOnly = false
            retainedRating = nil
            selected = nil
            preload.update(self)
            displayID = nil
        }
        if let back = comparisonReturn,
            selected?.prediction?.best != true || back.series != selected?.series
                || back.unreadable || !list.contains(where: { $0 === back })
        {
            comparisonReturn = nil
        }
    }
}
