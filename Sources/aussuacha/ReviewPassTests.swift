import Foundation

func runReviewPassTests(_ directory: URL) throws {
    func check(_ condition: Bool, _ why: String) throws {
        if !condition { throw GalleryError.message("Review passes – " + why) }
    }
    let presets: [(ReviewPass, Set<Int>, ReviewScope)] = [
        (.first, [], .all), (.refine, [1, 2, 3], .all), (.mono, [2], .all),
        (.highlights, [3], .all), (.missing, [], .missing), (.quality, [], .quality),
    ]
    for (pass, stars, scope) in presets {
        var query = Query(camera: "A", stars: [5], colors: [.slot(0)], review: .eyes, sort: .name, reverse: true)
        query.use(pass)
        try check(query.pass == pass && query == Query(stars: stars, review: scope, sort: .name, reverse: true),
                  "Pass did not reset the filters or changed the sort order")
        query.toggleColor(.unlabelled)
        try check(query.pass == nil, "A custom filter was mistaken for a preset")
    }

    try check(ReviewPass.presets + ReviewPass.issues == ReviewPass.allCases, "An unexplained review view")
    for item in ReviewPass.allCases {
        var query = Query()
        query.use(item)
        try check(query.activePass == item && query.viewHelp.contains(item.purpose), "Incorrect view help")
        query.camera = "A"
        query.colors = [.slot(0)]
        if item == .first {
            try check(query.activePass == nil && query.viewName == "Custom filters", "Custom filter shown as all photos")
        } else {
            if item.scope != .all { query.toggleStar(2) }
            try check(query.activePass == item && query.viewHelp.contains("Additional filters"),
                      "Narrowing results lost the menu checkmark")
        }
    }

    let suite = "de.aussuacha.review." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let session = Session(paths: Paths(support: directory.appending(path: "Support"),
                                       cache: directory.appending(path: "Cache")), prefs: prefs)
    defer {
        session.stop()
        session.cache.detailQueue.waitUntilAllOperationsAreFinished()
        prefs.removePersistentDomain(forName: suite)
    }
    func face(_ eyes: EyeStatus, size: CGFloat = 0.2) -> Region {
        Region(rect: CGRect(x: 0.3, y: 0.4, width: size, height: size), face: true,
               sharpness: 0.8, eyes: eyes.rawValue, hint: "")
    }
    func photo(_ name: String, _ focus: Double, stars: Int? = nil, camera: String = "A",
               eyes: EyeStatus = .open, descriptor: Double = 0.5) throws -> Shot {
        let url = directory.appending(path: name + ".jpg")
        let source = Source(root: directory, url: url, sidecar: url.appendingPathExtension("xmp"),
                            id: name, stamp: "", issue: nil)
        let info = CameraInfo(model: camera, width: 240, height: 160, details: "")
        var xmp = XMPState()
        if let stars {
            _ = try session.store.apply([XMPEdit(url: source.sidecar, expected: xmp, rating: stars)])
            xmp = try XMPState.read(source.sidecar)
        }
        let analysis = Analysis(regions: [face(eyes)], score: focus, features: [focus], hints: [],
                                uncertain: false, descriptor: [descriptor])
        let shot = Shot(Record(source: source, info: info, xmp: xmp, analysis: analysis, issue: nil))
        shot.series = "example"
        return shot
    }

    let soft = try photo("soft", 0.29, stars: 1)
    let pick = try photo("pick", 0.8, stars: 2)
    let blink = try photo("blink", 0.9, stars: 3, eyes: .closed)
    let different = try photo("different", 0.8, stars: 1, descriptor: 0.75)
    let sharp = try photo("sharp", 0.9, camera: "B")
    let peer = try photo("peer", 0.5)
    let missed = [peer, sharp]
    try check(ReviewFinding.inspect([peer], scope: .missing).isEmpty &&
              ReviewFinding.inspect(missed, scope: .missing).count == 2, "Missing series vs. singleton")
    let gap = ReviewFinding.inspect(missed, scope: .quality)
    let filtered = ReviewFinding.inspect(missed, scope: .quality) { $0 === peer }
    try check(gap.count == 1 && gap[sharp.id]?.missing == true && filtered[peer.id]?.missing == true,
              "Quality check must show one visible representative of a missed series")
    let pairs = ReviewFinding.inspect([soft, pick, blink, different], scope: .duplicates)
    try check(pairs[soft.id]?.twin == pick.id && pairs[pick.id]?.twin == soft.id &&
              pairs[blink.id]?.twin == nil && pairs[different.id]?.twin == nil,
              "Similar picks must have comparable subject and expression")
    try check(pairs[blink.id]?.matches(.eyes) == true &&
              !ReviewFinding.possibleBlink([face(.mixed), face(.uncertain), face(.closed, size: 0.05)]) &&
              ReviewFinding.possibleBlink([face(.visibleClosed)]), "Blink confidence and face size")

    session.shots = [soft, sharp, peer]
    session.groups = [soft.series: session.shots]
    session.query = Query(review: .sharper)
    session.quality.refresh(session)
    try check(session.quality.findings[soft.id]?.soft == true && session.matches(soft) &&
              !session.matches(sharp) && session.comparisonAlternative(for: soft) === sharp,
              "Sharper comparison should include the unmarked target")
    session.query.camera = soft.camera
    try check(session.comparisonAlternative(for: soft) == nil, "Hidden target replaced by an unrelated photo")
    session.query = Query(stars: [0], review: .missing)
    session.quality.refresh(session)
    try check(!session.matches(peer) && !session.matches(sharp), "Filtering out a pick created a false gap")
    try check(ReviewFinding.inspect([soft, peer], scope: .sharper)[soft.id]?.sharper == nil,
              "A marginal alternative triggered a warning")

    session.query = Query(camera: "A", stars: [1, 2], colors: [.unlabelled], sort: .rating, reverse: true)
    session.selected = soft
    let previous = session.query
    session.toggleCheck()
    try check(session.query.review == .quality && session.query.stars.isEmpty, "Check only looked at filtered picks")
    for issue in ReviewPass.issues {
        session.show(issue)
        try check(session.query.activePass == issue && session.query.isCheck, "Wrong issue checkmark")
    }
    session.selected = nil
    session.toggleCheck()
    try check(session.query == previous && session.selected === soft, "Leaving the check lost the starting view")

    let mode = DisplayMode(automatic: true, warnings: false).metering(pick)
    func reading(_ ev: Double, _ noise: Double, _ remaining: Double?, raw: Bool = true) -> ReviewReading {
        let exposure = PreviewExposure(ev: ev, clippedFraction: raw ? 0.4 : 0.005, recoveryRisk: remaining)
        return ReviewReading(mode: mode, exposure: exposure,
                             noise: NoiseMeasurement(luma: 1, chroma: noise, patches: 20), raw: raw)
    }
    var item = ReviewFinding()
    reading(1.99, 4.99, 0.0099).apply(to: &item)
    try check(!item.technical, "Measurements below the RAW thresholds")
    reading(-2, 5, 0.01).apply(to: &item)
    try check(item.exposure && item.noise && item.highlights, "RAW warning boundaries")
    let unavailable = reading(0, 1, nil)
    unavailable.apply(to: &item)
    try check(!item.highlights && unavailable.incomplete, "No RAW risk from an embedded preview")
    reading(2, 1, nil, raw: false).apply(to: &item)
    try check(item.exposure && !item.noise && item.highlights, "Source JPEG warning boundaries")

    // Make the first job finish off-thread, then leave before its main-queue callback.
    session.shots = [pick]
    session.groups = [pick.series: [pick]]
    session.cache.save(reading(0, 5, 0), pick.id + ".quality2")
    session.query = Query(review: .technical)
    session.quality.refresh(session)
    session.cache.detailQueue.waitUntilAllOperationsAreFinished()
    try check(session.quality.remaining == 1, "Missing queued measurement")
    session.query.use(.first)
    session.quality.refresh(session)
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    try check(session.quality.remaining == 0 && session.quality.findings.isEmpty, "Late result after cancellation")
    session.query = Query(review: .technical)
    session.quality.refresh(session)
    let deadline = Date().addingTimeInterval(3)
    while session.quality.remaining > 0 && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    try check(session.quality.findings[pick.id]?.noise == true && session.quality.incomplete == 0 &&
              session.matches(pick) && !pick.seen && pick.xmp.rating == 2, "Cached check changed a decision or failed")
}
