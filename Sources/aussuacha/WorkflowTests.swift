import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Exercise the real asynchronous session and sidecars. Display callbacks stand
/// in for SwiftUI. The tests never synthesize keystrokes or open a user folder.
func runWorkflowTests(_ directory: URL) throws {
    func failure(_ text: String) -> GalleryError { .message("Review test – " + text) }
    func check(_ condition: Bool, _ text: String) throws {
        if !condition { throw failure(text) }
    }
    try check(Thread.isMainThread, "Main thread required")
    let token = UUID().uuidString
    let suite = "de.aussuacha.test." + token
    guard let prefs = UserDefaults(suiteName: suite) else { throw failure("Test preferences") }
    defer { prefs.removePersistentDomain(forName: suite) }
    let base = directory.appendingPathComponent(token, isDirectory: true)
    let folder = base.appending(path: "Shots")
    let paths = Paths(support: base.appending(path: "Data"), cache: base.appending(path: "Cache"))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    let fixture = [
        ("N-Sync", "N1", "14:30:42"), ("N-Capture", "N1", "15:00:00"), ("N-Late", "N1", "23:59:50"),
        ("F-Sync", "F1", "14:35:10"), ("F-Capture", "F1", "15:00:00"), ("F-Early", "F1", "00:00:30"),
        ("A", "N2", "16:00:00"), ("B", "N2", "16:10:00"),
        ("C1", "N2", "16:20:00"), ("C2", "N2", "16:20:01"), ("C3", "N2", "16:20:02"),
        ("D", "N2", "16:30:00"), ("E", "N2", "16:40:00"),
    ]
    var originals: [URL: Data] = [:]
    for (name, serial, clock) in fixture {
        let url = folder.appending(path: name + ".jpg")
        guard
            let ctx = CGContext(
                data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw failure("Create test image") }
        ctx.setFillColor(gray: 0.3, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        if name != "N-Sync" {
            for i in 0..<20 {
                ctx.setFillColor(gray: i.isMultiple(of: 2) ? 0.95 : 0.05, alpha: 1)
                ctx.fill(CGRect(x: 355 + 10 * i, y: 224, width: 10, height: 180))
            }
        }
        let props: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: serial == "F1" ? "X100F" : "NIKON Z 6"],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifBodySerialNumber: serial,
                kCGImagePropertyExifDateTimeOriginal: "2026:03:29 " + clock,
            ],
        ]
        guard let image = ctx.makeImage() else { throw failure("Render test image") }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        try check(CGImageDestinationFinalize(dest), "Write JPEG")
        originals[url] = try Data(contentsOf: url)
    }

    var session = Session(paths: paths, prefs: prefs)
    defer {
        session.stop()
        session.io.sync {}
    }
    func wait(_ text: String, _ done: () -> Bool) throws {
        let end = Date().addingTimeInterval(60)
        while !done() {
            if session.panel == .failure { throw failure(text + " – " + session.error) }
            try check(Date() < end, "Timed out during " + text)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }
    func loaded() throws {
        try wait("folder analysis") {
            !session.scanning && session.shots.count == fixture.count && session.analyzed == fixture.count
                && session.dirty.isEmpty && session.refresh == nil
        }
        try check(
            session.failed == 0 && session.shots.allSatisfy { $0.prediction != nil },
            "Missing initial suggestions")
    }
    func finish() throws {
        try wait("save") { !session.busy }
        try check(session.panel != .failure, session.error)
    }
    func photo(_ name: String) throws -> Shot {
        guard let s = session.shots.first(where: { $0.name == name + ".jpg" }) else {
            throw failure(name + " is missing")
        }
        return s
    }
    func display(_ item: Shot) {
        session.select(item)
        session.didDisplay(item)
        session.displayedStars = item.prediction?.stars
    }
    func stamp(_ s: Shot) -> String { s.date.map(WallTime.stamp.string) ?? "–" }
    func disk(_ s: Shot) throws -> XMPState { try XMPState.read(s.source.sidecar) }
    func sync(_ ref: Shot, _ time: String, _ seconds: Int) throws {
        guard let original = ref.info.date,
            let delta = WallTime.offset(original: original, day: "2026-03-29", time: time)
        else { throw failure("Parse reference time") }
        try check(delta == seconds, "Incorrect time offset")
        let sameCamera = session.shots.filter { $0.camera == ref.camera }
        try check(sameCamera.count == 3, "Mixed up cameras of the same model")
        session.synchronize(sameCamera, by: delta)
        try finish()
        for shot in sameCamera { try check(try disk(shot).date == shot.date, "Time missing from XMP") }
    }
    session.open(folder)
    try loaded()
    try check(session.cameras.count == 3, "Missing camera serial numbers")
    let shown = session.selected
    let originalCount = session.suggestedCount
    let seenBefore = session.notes.seen
    session.personalized = false
    try check(
        session.selected === shown && session.notes.seen == seenBefore
            && session.shots.allSatisfy { $0.prediction?.stars == $0.prediction?.generalStars }
            && prefs.object(forKey: "personalized") as? Bool == false, "Switch to general suggestions")
    session.personalized = true
    try check(
        session.suggestedCount == originalCount && session.selected === shown,
        "Restore Personal Selection")
    try check(
        session.shots.allSatisfy { !FileManager.default.fileExists(atPath: $0.source.sidecar.path) },
        "Analysis created sidecars")
    let n = try photo("N-Sync")
    let f = try photo("F-Sync")
    let n2 = try photo("N-Capture")
    let f2 = try photo("F-Capture")
    let late = try photo("N-Late")
    let early = try photo("F-Early")
    try sync(n, "14:32:15", 93)
    try check(
        stamp(n2) == "2026-03-29 15:01:33" && stamp(late) == "2026-03-30 00:01:23",
        "Nikon clock adjustment across midnight")
    try check(f.xmp.date == nil && f2.xmp.date == nil, "Adjusted the wrong camera")
    let depth = session.history.count
    try sync(n, "143215", 93)
    try check(session.history.count == depth, "Repeated sync added an undo step")
    try check(stamp(n2) == "2026-03-29 15:01:33", "Offset applied twice")
    try sync(f, "14:33:00", -130)
    try check(
        stamp(f2) == "2026-03-29 14:57:50" && stamp(early) == "2026-03-28 23:58:20",
        "Fuji clock adjustment across midnight")
    try check(
        session.visible.prefix(5).map(\.id) == [early, n, f, f2, n2].map(\.id), "Order after camera sync")
    session.undo()
    try finish()
    try check(f.xmp.date == nil && f2.xmp.date == nil && early.xmp.date == nil, "Incomplete undo")
    try check(try disk(f).date == nil && stamp(n2) == "2026-03-29 15:01:33", "Reset the wrong camera")
    session.undo(redo: true)
    try finish()
    try check(try disk(f2).date == f2.date && stamp(f2) == "2026-03-29 14:57:50", "Redo camera sync")
    if let original = late.info.date {
        try check(
            WallTime.offset(original: original, day: "2026-03-30", time: "00:01:23") == 93, "Explicit next day")
    }

    // Staying on a rating must also work if the new value would hide
    // this shot. Keep the position, update counts and drop it on navigation.
    try check(!session.autoAdvance, "Auto-advance must be off by default")
    session.query = Query(camera: n.camera, stars: [0], sort: .rating, reverse: true)
    session.updateList()
    display(n2)
    let tokenBeforeRating = session.displayToken
    let filtered = session.visible.map(\.id)
    try check(filtered == [late, n2, n].map(\.id), "Order before single rating")
    session.rate(3)
    try finish()
    session.regroup()
    try check(
        try disk(n2).rating == 3 && session.selected === n2 && session.displayID == n2.id
            && session.displayToken == tokenBeforeRating && session.visible.map(\.id) == filtered
            && session.filterCounts.stars[3] == 1 && session.filterCounts.stars[0] == fixture.count - 1,
        "Rating key advanced or changed the filter count incorrectly")
    session.move(1)
    try check(
        session.selected === n && session.visible.map(\.id) == [late, n].map(\.id)
            && session.query.stars == [0] && session.retainedRating == nil,
        "Rated photo stayed in the filtered view after navigating away")
    session.undo()
    try finish()
    try check(session.selected === n2 && session.visible.map(\.id) == filtered, "Undo in filtered view")
    session.undo(redo: true)
    try finish()
    try check(session.selected === n2 && session.query.stars == [0], "Redo cleared the filter")
    session.query.camera = f.camera
    session.updateList()
    try check(
        !session.visible.contains { $0 === n2 } && session.retainedRating == nil,
        "Changing filters kept an excluded photo")
    session.query = Query()
    session.updateList()
    session.undo()
    try finish()
    display(n)
    session.rate()
    try finish()
    try check(
        try disk(n).rating == 0 && session.selected === n && session.displayID == n.id,
        "Enter advanced with auto-advance off")
    session.undo()
    try finish()
    session.autoAdvance = true
    display(late)
    session.rate(1)
    try finish()
    try check(
        session.selected === late && session.message.contains("End of view"),
        "Auto-advance at the end of the folder")
    session.undo()
    try finish()

    display(n)
    let proposal = n.prediction
    n.prediction = nil
    session.rate()
    try check(!session.busy && session.selected === n && n.xmp.rating == nil, "Confirmation without a suggestion")
    n.prediction = proposal
    try check(proposal?.stars == 0, "Expected zero stars for the flat test image")
    session.displayedStars = 5
    session.rate()
    try check(!session.busy && session.selected === n, "Accepted an outdated value from the display")
    display(n)
    session.rate()
    session.rate()
    try finish()
    try check(
        try disk(n).rating == 0 && n.decision?.verdict == .confirmed && session.selected === f,
        "Confirm zero stars and advance")
    session.rate()
    try check(!session.busy && f.xmp.rating == nil, "Return accepted before the photo appeared")
    display(f)
    session.rate(2)
    try finish()
    try check(
        try disk(f).rating == 2 && f.decision?.verdict == .manual && session.selected === f2, "Manual rating")
    session.undo()
    try finish()
    try check(
        try disk(f).rating == nil && session.selected === f && session.learner.decision(f.id) == nil,
        "Undo after moving to another photo")
    session.undo(redo: true)
    try finish()
    display(f)
    let savedRating = try Data(contentsOf: f.source.sidecar)
    session.move(1)
    session.move(-1)
    try check(
        try Data(contentsOf: f.source.sidecar) == savedRating && f.decision?.verdict == .manual
            && session.selected === f, "Browsing changed the rating")
    display(f)
    let replacement = session.displayedStars
    session.rate()
    try finish()
    try check(
        try disk(f).rating == replacement && f.decision?.verdict == .confirmed && session.selected === f2,
        "Enter failed to replace the rating with the visible suggestion")
    session.undo()
    try finish()
    try check(
        try Data(contentsOf: f.source.sidecar) == savedRating && f.decision?.verdict == .manual
            && f.xmp.rating == 2, "Previous rating missing after undoing Enter")
    display(f)
    session.color(0)
    try finish()
    try check(try disk(f).label == session.labelNames[0] && f.xmp.rating == 2, "Color label")

    // The existing two-star red frame and the one-star blue frame should
    // both survive the combined filters. Each extra frame misses one group.
    do {
        session.write([
            Choice(f2, stars: 1, verdict: .manual, label: "Blue"),
            Choice(early, stars: 3, verdict: .manual, label: "Red"),
            Choice(n2, stars: 2, verdict: .manual, label: session.labelNames[3]),
            Choice(late, stars: 1, verdict: .manual),
        ], title: "Filter fixtures")
        try finish()
        let counts = session.filterCounts
        session.query.sort = .rating
        session.query.toggleStar(1)
        session.updateList()
        try check(session.visible.map(\.id) == [f2, late].map(\.id), "One-star filter")
        session.query.toggleStar(2)
        session.updateList()
        try check(
            session.visible.map(\.id) == [f, n2, f2, late].map(\.id) && session.selected === f2,
            "Adding a second star filter replaced the first or moved the selection")
        session.query.toggleColor(.slot(0))
        session.updateList()
        try check(session.visible.map(\.id) == [f.id], "Red must also match the selected ratings")
        session.query.toggleColor(.slot(3))
        session.autoAdvance = false
        for reverse in [false, true] {
            session.query.reverse = reverse
            session.updateList()
            let order = reverse ? [f2, n2, f] : [f, n2, f2]
            try check(
                session.visible.map(\.id) == order.map(\.id) && session.filterCounts == counts,
                "Red and blue filters missed an alias or changed the folder counts")
            display(f)
            session.rate(3)
            try finish()
            try check(
                session.retainedRating === f && session.visible.map(\.id) == order.map(\.id),
                "Rating outside a multi-select filter changed the sorted order")
            session.move(reverse ? -1 : 1)
            try check(
                session.selected === n2 && session.visible.count == 2 && session.retainedRating == nil,
                "Navigation lost the next visible photo after a rating change")
            session.undo()
            try finish()
        }
        session.query.camera = f.camera
        session.updateList()
        try check(session.visible.map(\.id) == [f2, f].map(\.id), "Camera ignored the combined filters")
        session.query.toggleColor(.slot(0))
        session.updateList()
        try check(session.visible.map(\.id) == [f2.id], "Removing red also removed blue")
        session.query.toggleStar(1)
        session.updateList()
        try check(session.visible.isEmpty && session.selected == nil, "Removing one star also removed two")
        session.query.toggleColor(.slot(3))
        session.updateList()
        try check(session.visible.map(\.id) == [f.id], "Clearing colors lost the star filter")
        session.query.toggleStar(2)
        session.updateList()
        try check(session.visible.count == 3 && session.filterCounts == counts, "Camera filter lost")
        session.query = Query()
        session.updateList()
        try check(session.visible.count == fixture.count && !session.query.active, "Reset filters")
        session.undo()
        try finish()
        session.autoAdvance = true
    }

    let a = try photo("A")
    let b = try photo("B")
    display(a)
    session.skip()
    try check(a.skipped && a.decision == nil && session.selected === b, "Skip")
    display(b)
    session.autoAdvance = false
    session.rate(reject: true)
    try finish()
    try check(
        b.decision?.verdict == .rejected && b.xmp.rating == nil && session.selected === b,
        "Rejection changed the photo or wrote a rating")
    session.autoAdvance = true
    for item in [a, b] {
        try check(!FileManager.default.fileExists(atPath: item.source.sidecar.path), "Unexpected sidecar")
    }
    // A visible image can be rated before Vision has returned. No generated
    // target may stand in for the actual digit, and repeated key presses must be safe.
    display(a)
    let oldAnalysis = a.analysis
    a.prediction = nil
    a.analysis = nil
    try check(session.displayID == a.id, "Selection blocked rating")
    session.rate(3)
    try finish()
    try check(try disk(a).rating == 3 && a.decision?.stars == 3, "Early rating was not saved immediately")
    a.analysis = oldAnalysis
    session.dirty.insert(a.id)
    session.regroup()
    session.finishLearning()
    session.io.sync {}
    try check(session.learner.decision(a.id) == nil, "Learning started too early during review")
    session.undo()
    try finish()
    try check(try disk(a).rating == nil && session.learner.decision(a.id) == nil, "Undo failed for early rating")
    display(a)
    session.skip()
    try check(
        session.shots.allSatisfy { [0, 1].contains($0.prediction?.stars ?? -1) },
        "Initial suggestion exceeded one star")

    let series = try ["C1", "C2", "C3"].map(photo)
    try check(
        Set(series.map(\.series)).count == 1 && series.filter { $0.prediction?.best == true }.count == 1,
        "Automatic series lacks a unique favorite")
    // Force a second pick distinct from the favorite's immediate neighbor.
    // The test must not depend on tie-breaking in the trained ranking.
    do {
        let favorite = series[0]
        let start = series[1]
        let second = series[2]
        for item in series {
            item.prediction?.best = item === favorite
            item.prediction?.keep = item !== start
            item.prediction?.stars = item === start ? 0 : 1
        }
        session.marked = [start.id, second.id]
        let history = session.history.count
        display(start)
        session.compareFavorite()
        try check(
            session.selected === favorite && session.displayID == nil && session.displayedStars == nil,
            "Comparison reused the previous display state")
        session.didDisplay(start)
        session.rate()
        try check(!session.busy && session.displayID == nil, "Enter accepted in the middle of switching photos")
        session.didDisplay(favorite)
        session.displayedStars = 0
        session.rate()
        try check(!session.busy, "Comparison accepted a stale suggestion")
        session.compareFavorite()
        try check(session.selected === start, "Comparison jumped to the second pick instead of returning")
        session.compareFavorite()
        session.move(1)
        session.move(-1)
        session.compareFavorite()
        try check(session.selected === second, "Second pick missing after navigation")
        session.compareFavorite()
        second.prediction?.keep = false
        second.prediction?.stars = 0
        session.query.reverse = true
        session.updateList()
        session.compareFavorite()
        try check(
            session.selected === start && session.query.reverse && session.marked == [start.id, second.id]
                && session.history.count == history && series.allSatisfy { !$0.hasRating },
            "Comparison failed after sorting or changed a rating")
        session.query = Query()
        session.updateList()
        session.compareFavorite()
        session.didDisplay(favorite)
        session.displayedStars = 1
        session.rate()
        try finish()
        try check(
            try disk(favorite).rating == 1 && disk(start).rating == nil && disk(second).rating == nil
                && session.selected === start && session.comparisonReturn == nil,
            "Enter should rate only the displayed series favorite")
        session.query.stars = [0]
        session.updateList()
        session.compareFavorite()
        try check(
            session.selected === start && session.query.stars == [0]
                && !session.visible.contains { $0 === favorite },
            "Comparison escaped the active filter")
        session.query = Query()
        session.updateList()
        session.undo()
        try finish()
        session.marked.removeAll()
        session.predict(series)
    }
    display(series[0])
    let oldStars = session.displayedStars
    series[0].prediction?.reason = "An updated explanation"
    session.predict(series)
    try check(session.displayedStars == oldStars, "New explanation blocked an unchanged star suggestion")
    session.assignGroup(series, together: false)
    try check(Set(series.map(\.series)).count == 3, "Ungroup series")
    session.assignGroup(series, together: true)
    let arranged = session.visible.filter { $0.series == series[0].series }
    session.select(arranged[0])
    try check(session.neighbor(1) === arranged[1], "Enter ignored the visible series order")
    session.select(arranged[1], range: true)
    try check(session.marked == Set(arranged.prefix(2).map(\.id)), "Incorrect filmstrip range")
    session.select(arranged[1], extend: true)
    try check(
        session.marked == [arranged[0].id] && session.selected === arranged[1]
            && session.visible.count == fixture.count, "Marking altered the visible selection")
    session.query = Query(camera: f.camera, sort: .name, reverse: true)
    session.updateList()
    try check(
        session.visible.map(\.id) == [f, early, f2].map(\.id) && session.neighbor(1) === early,
        "Camera filter, reverse file name order, or navigation")
    session.query.colors = [.slot(0)]
    session.updateList()
    try check(session.visible.map(\.id) == [f.id], "Red filter missed the color label")
    session.query.stars = [0]
    session.updateList()
    try check(session.visible.isEmpty && session.selected == nil, "Star filter ignored the color selection")
    session.query.stars = [2]
    session.updateList()
    try check(
        session.selected === f && session.visible.count == 1 && session.marked == [arranged[0].id],
        "Combined filters or hidden mark lost")
    session.query = Query()
    session.updateList(prefer: arranged[1])
    try check(
        session.visible.count == fixture.count && session.visible.first === early
            && session.selected === arranged[1], "Chronological order after clearing filters")
    session.marked.removeAll()
    session.prepare(series + [f, b], title: "Test selection")
    try check(session.bulk.count == 3, "Batch contains protected photos")
    let expected = session.bulk.map { $0.decision?.stars }
    session.panel = nil
    session.write(session.bulk, title: "Confirm series")
    try finish()
    for (s, stars) in zip(series, expected) {
        try check(try disk(s).rating == stars && s.decision?.verdict == .confirmed, "Batch confirmation")
    }
    session.undo()
    try finish()
    try check(
        series.allSatisfy { !$0.hasRating && session.learner.decision($0.id) == nil }, "Undo batch"
    )
    session.undo(redo: true)
    try finish()
    session.select(try photo("D"))
    for name in ["D", "E"] {
        let shot = try photo(name)
        try check(session.selected === shot, "Lost the Enter sequence")
        display(shot)
        let stars = shot.prediction?.stars
        session.rate()
        try finish()
        try check(
            try disk(shot).rating == stars && shot.decision?.verdict == .confirmed,
            "Saved the Enter sequence incorrectly")
    }

    // Simulate an external metadata writer after the image has loaded. Only
    // the expendable test sidecar is changed, then restored before retrying.
    display(f2)
    let saved = try Data(contentsOf: f2.source.sidecar)
    let modified = saved + Data("\n".utf8)
    try modified.write(to: f2.source.sidecar, options: .atomic)
    session.rate(3)
    try wait("external conflict") { !session.busy }
    try check(
        session.panel == .failure && session.selected === f2 && session.retry != nil, "Unreported conflict")
    try check(
        try Data(contentsOf: f2.source.sidecar) == modified && session.learner.decision(f2.id) == nil,
        "Accepted a failed rating")
    try saved.write(to: f2.source.sidecar, options: .atomic)
    session.panel = nil
    session.retry?()
    try finish()
    try check(try disk(f2).rating == 3 && session.selected === n2, "Retry after write conflict")

    session.stop()
    session.io.sync {}
    session = Session(paths: paths, prefs: prefs)
    try check(session.autoAdvance, "Auto-advance was off after restart")
    session.autoAdvance = false
    try check(
        session.recent.first == folder.standardizedFileURL.resolvingSymlinksInPath().path, "Recent folders")
    session.open(folder, selecting: folder.appending(path: "C2.jpg"))
    try loaded()
    try check(session.selected?.source.name == "C2.jpg", "Selected photo in reopened folder")
    try check(try photo("A").skipped && photo("B").decision?.verdict == .rejected, "Review state after restart")
    try check(
        try photo("N-Sync").decision?.stars == 0 && photo("F-Sync").xmp.rating == 2, "Ratings after restart")
    try check(
        try stamp(photo("F-Capture")) == "2026-03-29 14:57:50"
            && stamp(photo("N-Capture")) == "2026-03-29 15:01:33",
        "Time after restart")
    // A catalog zero is open immediately, in the same queue as a
    // missing rating. Reviewed photos still get a proposal of their own.
    let prior = try photo("A")
    _ = try session.store.apply([XMPEdit(url: prior.source.sidecar, expected: prior.xmp, rating: 0)])
    let priorBytes = try Data(contentsOf: prior.source.sidecar)
    let adobeRejected = try photo("N-Late")
    let rejectPacket = String(decoding: priorBytes, as: UTF8.self)
        .replacingOccurrences(of: #"Rating="0""#, with: #"Rating="-1""#)
    try Data(rejectPacket.utf8).write(to: adobeRejected.source.sidecar, options: .atomic)
    session.open(folder)
    try loaded()
    let external = try photo("A")
    let confirmed = try photo("N-Sync")
    let rated = try photo("F-Sync")
    let rejected = try photo("N-Late")
    try check(
        !external.hasRating && confirmed.hasRating && rated.hasRating && rejected.hasRating
            && rejected.xmp.rating == -1,
        "Mixed up imported zero and protected decisions")
    try check(
        try Data(contentsOf: external.source.sidecar) == priorBytes && external.decision == nil,
        "Scan changed an imported zero")
    session.prepare([external, confirmed, rated, rejected], title: "Review state")
    try check(session.bulk.map(\.shot.id) == [external.id], "Incorrect photos in batch")
    session.panel = nil
    session.bulk = []
    display(external)
    session.rate()
    try finish()
    try check(external.hasRating && external.decision?.verdict == .confirmed, "Failed to confirm zero")
    session.undo()
    try finish()
    try check(try disk(external).rating == 0 && !external.hasRating, "Imported zero after undo")
    session.open(folder)
    try loaded()
    let openZero = try photo("A")
    try check(!openZero.hasRating, "Undo left a local rating lock")
    display(openZero)
    session.rate(0)
    try finish()
    try check(openZero.hasRating && openZero.confirmedZero, "Zero-to-zero confirmation not saved")
    session.undo()
    try finish()
    try check(!openZero.hasRating && !openZero.confirmedZero, "Undo failed for zero-to-zero confirmation")
    session.undo(redo: true)
    try finish()
    try check(openZero.hasRating && openZero.confirmedZero, "Redo failed for zero-to-zero confirmation")
    session.resetModel()
    try finish()
    session.open(folder)
    try loaded()
    try check(
        try photo("A").hasRating && photo("N-Sync").hasRating, "Model reset unlocked confirmed zero ratings")
    let locked = try photo("A")
    display(locked)
    session.rate(3)
    try finish()
    session.undo()
    try finish()
    try check(locked.hasRating && locked.confirmedZero, "Undo after model reset lost the review state")
    // A rescan during review must leave the visible photo in place and
    // preserve undo for unchanged files. Only disposable copies are used.
    func waitForRescan(_ count: Int) throws {
        try wait("rescan") {
            !session.reloading && !session.scanning && session.dirty.isEmpty && session.refresh == nil
                && session.analyzed == session.total
        }
        try check(
            session.total == count && session.shots.count == count && session.failed == 0
                && session.shots.allSatisfy { $0.prediction != nil },
            "Missing photo or AI suggestion after rescan")
    }
    let cameraFolder = folder.appending(path: "Camera/Later")
    let lr = folder.appending(path: "Camera/Previews.lrdata")
    for path in [cameraFolder, lr] {
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
    }
    let extra = cameraFolder.appending(path: "New.jpg")
    let extraXMP = extra.appendingPathExtension("xmp")
    try FileManager.default.copyItem(at: locked.source.url, to: extra)
    try FileManager.default.copyItem(at: locked.source.url, to: lr.appending(path: "Preview.jpg"))
    _ = try session.store.apply([XMPEdit(url: extraXMP, expected: XMPState(), rating: 0)])
    let initialExtra = try Data(contentsOf: extraXMP)
    session.query.sort = .name
    session.query.reverse = true
    session.updateList()
    display(locked)
    session.toggleMark(locked)
    session.zoom = 1
    let tokenBefore = session.displayToken
    let filterBefore = session.query
    session.needsReload = true
    session.rescan()
    try check(
        !session.canRescan && session.selected === locked, "Rescan cleared the selection or allowed a second scan"
    )
    try waitForRescan(fixture.count + 1)
    try check(
        !session.needsReload && session.marked.contains(locked.id) && session.query == filterBefore
            && session.selected === locked && session.displayToken == tokenBefore && session.zoom == 1
            && session.message == "1 new photo" && !session.future.isEmpty,
        "Rescan lost the review state")
    let arrival = try photo("Camera/Later/New")
    try check(
        try !arrival.hasRating && Data(contentsOf: extraXMP) == initialExtra,
        "Scan incorrectly confirmed an imported zero")
    session.rescan()
    try waitForRescan(fixture.count + 1)
    try check(session.message == "Folder is up to date", "Failed to detect unchanged folder")
    display(arrival)
    session.rescan()
    session.rate(3)
    try finish()
    try waitForRescan(fixture.count + 1)
    try check(
        try photo("Camera/Later/New") === arrival && disk(arrival).rating == 3 && arrival.xmp.rating == 3,
        "Lost a save during rescan")
    session.undo()
    try finish()
    try check(try Data(contentsOf: extraXMP) == initialExtra && !arrival.hasRating, "Undo after rescan")
    _ = try session.store.apply([XMPEdit(url: extraXMP, expected: arrival.xmp, rating: 2)])
    session.rescan()
    try waitForRescan(fixture.count + 1)
    let changed = try photo("Camera/Later/New")
    try check(
        session.selected === changed && changed.hasRating && changed.xmp.rating == 2 && session.future.isEmpty,
        "External XMP change missed or stale undo after rescan")
    try FileManager.default.removeItem(at: extra)
    session.rescan()
    try waitForRescan(fixture.count)
    try check(
        try XMPState.read(extraXMP).rating == 2 && session.selected !== changed, "Removed photo still active")
    let jpeg = try photo("N-Sync")
    let laterRaw = folder.appending(path: "N-Sync.NEF")
    try Data("Test".utf8).write(to: laterRaw)
    let rescanned = try Source.list(folder)
    try check(
        rescanned.first { $0.url.lastPathComponent == "N-Sync.jpg" }?.sidecar == jpeg.source.sidecar
            && rescanned.first { $0.url.lastPathComponent == "N-Sync.NEF" }?.sidecar != jpeg.source.sidecar,
        "New RAW inherited the JPEG rating")
    for (url, bytes) in originals { try check(try Data(contentsOf: url) == bytes, "Original image changed") }

    // Fresh twenty-image folder. 18 is insufficient, 19 triggers learning.
    let ready = base.appending(path: "Final selection")
    try FileManager.default.createDirectory(at: ready, withIntermediateDirectories: true)
    for n in 1...20 {
        try FileManager.default.copyItem(at: jpeg.source.url, to: ready.appending(path: "Photo-\(n).jpg"))
    }
    session.open(ready)
    try waitForRescan(20)
    let start = session.shots
    display(start[0])
    session.rate(3)
    try finish()
    try check(
        try disk(start[0]).rating == 3 && session.learner.decision(start[0].id) == nil,
        "Save the first rating immediately without changing the model")
    display(start[1])
    session.skip()
    display(start[2])
    session.rate()
    try finish()
    for shot in start[3..<18] { display(shot) }
    session.query.stars = [3]
    session.updateList()
    try check(session.visible.count == 1 && session.filterCounts.stars[3] == 1, "Star filter or folder count")
    session.finishLearning()
    session.io.sync {}
    try check(session.learner.decision(start[0].id) == nil, "Filter changed the learning threshold")
    session.stop()
    session.io.sync {}
    session = Session(paths: paths, prefs: prefs)
    try check(!session.autoAdvance, "Auto-advance was on after restart")
    session.open(ready)
    try waitForRescan(20)
    let round = session.shots
    try check(
        round.filter(\.seen).count == 18 && round[1].skipped && round[0].decision?.stars == 3,
        "Selection missing after restart")
    // Simulated preloading, opening a second time and selecting a thumbnail
    // are not equivalent to a visible image in the loupe.
    session.select(round[19])
    display(round[0])
    session.finishLearning()
    session.io.sync {}
    try check(session.learner.decision(round[0].id) == nil, "Learning started too early after reopening")
    let accepted = round[2].decision?.proposal
    round[2].prediction?.stars = accepted == 0 ? 1 : 0
    round[2].prediction?.keep = accepted == 0
    display(round[18])
    try wait("automatic learning after review") { session.learner.decision(round[0].id)?.stars == 3 }
    try check(
        session.learner.decision(round[1].id) == nil && session.learner.decision(round[19].id) == nil,
        "Model learned from a skipped or unseen photo")
    try check(
        session.learner.decision(round[2].id)?.verdict == .confirmed
            && accepted != nil && session.learner.decision(round[2].id)?.prediction.stars == accepted
            && session.learner.decision(round[3].id)?.verdict == .unselected,
        "Mixed up confirmed and unselected photos")
    for item in round where item !== round[0] && item !== round[2] {
        try check(
            !FileManager.default.fileExists(atPath: item.source.sidecar.path), "Automatic learning wrote XMP"
        )
    }
    display(round[3])
    session.rate(2)
    try finish()
    session.finishLearning()
    session.io.sync {}
    try check(session.learner.decision(round[3].id)?.stars == 2, "Later correction was ignored")
    session.undo()
    try finish()
    session.stop()
    session.io.sync {}
    let reopened = Learner(directory: paths.support.appending(path: "Auswahl"))
    try check(
        reopened.decision(round[3].id)?.verdict == .unselected
            && reopened.decision(round[2].id)?.verdict == .confirmed, "Learning state after undo and close")
    try check(
        !Session.nearEnd(seen: 950, readable: 1001) && Session.nearEnd(seen: 951, readable: 1001)
            && !Session.nearEnd(seen: 1, readable: 0), "95% threshold")
    print("✓ Automatic learning · 18/20, restart, 19/20, correction and undo")
}
