import CoreGraphics
import Foundation

func runPreloadTests(_ directory: URL) throws {
    func check(_ ok: Bool, _ why: String) throws {
        if !ok { throw GalleryError.message("Preloading – " + why) }
    }
    func wait(_ ready: () -> Bool) throws {
        let until = Date().addingTimeInterval(6)
        while !ready() {
            try check(Date() < until, "Missing previews or originals")
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }
    let suite = "de.aussuacha.test." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let session = Session(
        paths: Paths(support: directory.appending(path: "Data"), cache: directory.appending(path: "Cache")),
        prefs: prefs)
    let cache = session.cache
    defer {
        session.stop()
        cache.previewQueue.waitUntilAllOperationsAreFinished()
        cache.detailQueue.waitUntilAllOperationsAreFinished()
        prefs.removePersistentDomain(forName: suite)
    }
    var info = CameraInfo(model: "Test", width: 240, height: 160, details: "")
    let ctx = CGContext(data: nil, width: 240, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    for i in 0..<12 {
        let url = directory.appending(path: "\(i).jpg")
        let s = Source(root: directory, url: url, sidecar: url.appendingPathExtension("xmp"),
                       id: "Test-\(i)", stamp: "", issue: nil)
        ctx.setFillColor(gray: 0.06 + Double(i) * 0.035, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 160))
        if i == 7 {
            ctx.setFillColor(gray: 0.93, alpha: 1)
            ctx.fill(CGRect(x: 96, y: 60, width: 48, height: 40))
        }
        let image = ctx.makeImage()!
        for size in [0, 1600] {
            cache.memory.setObject(image, forKey: "\(s.id)-\(size)" as NSString)
        }
        info.model = i.isMultiple(of: 2) ? "A" : "B"
        let shot = Shot(Record(source: s, info: info, xmp: XMPState(), analysis: nil, issue: nil))
        session.shots.append(shot)
        session.scan.jobs[s.id] = BlockOperation()
    }
    let all = session.shots
    session.visible = all
    let auto = DisplayMode(automatic: true, warnings: false)
    func hit(_ i: Int, _ size: Int, _ mode: DisplayMode) -> DisplayFrame? {
        cache.cachedDisplay(all[i].source, size: size, mode: mode)
    }
    session.select(all[0])
    session.select(all[6])
    try check(session.scan.jobs[all[6].id]?.queuePriority == .veryHigh
              && session.scan.jobs[all[5].id]?.queuePriority == .high
              && session.scan.jobs[all[0].id]?.queuePriority == .normal, "Face analysis priority")
    try wait {
        [5, 7].allSatisfy { hit($0, 0, auto) != nil }
            && [3, 4, 5, 7, 8, 9].allSatisfy { hit($0, 1600, auto) != nil }
    }
    try check(hit(1, 0, auto) == nil && hit(1, 1600, auto) == nil, "Stale request after jump")
    var ready: DisplayFrame?
    let op = cache.fetchDisplay(all[7].source, size: 0, mode: auto, priority: .veryHigh) { ready = $0 }
    try check(op == nil && ready != nil && ready === hit(7, 0, auto)
              && ready?.mode == auto && ready?.exposure.ev != 0, "Developed preview not immediately available")
    // The scan discovers a bright face on a dark background *after* warming
    // the neighbor. The next display must use its new geometry in both sizes.
    let subject = CGRect(x: 0.4, y: 0.375, width: 0.2, height: 0.25)
    let face = Region(rect: subject, face: true, sharpness: 0.8, eyes: "", hint: "")
    all[7].analysis = Analysis(regions: [face], score: 0, features: [], hints: [], uncertain: false)
    let portrait = auto.metering(all[7])
    try check(portrait.regions == [MeteringSubject(face)] && hit(7, 0, portrait) == nil,
              "Provisional scene exposure reused for a portrait")
    session.updateList()
    try wait { hit(7, 0, portrait) != nil && hit(7, 1600, portrait) != nil }
    guard let native = hit(7, 0, portrait), let preview = hit(7, 1600, portrait) else {
        throw GalleryError.message("Missing subject-aware preview")
    }
    try check(native.exposure.ev < 0 && ready!.exposure.ev > 0 && preview.exposure == native.exposure
              && native.image !== native.original && native.noise == NoiseMeasurement.measure(native.image)
              && native.noise != nil && preview.noise == nil, "Subject and noise settings did not reach the decoder")
    let notice = ExposureNotice(exposure: native.exposure, mode: native.mode, iso: nil, noise: native.noise)
    try check(notice.exposureHelp.contains("Face metering") && notice.noiseHelp.contains("After exposure correction"),
              "Metering and noise source are unclear")
    let overlay = DisplayFrame(native.original, mode: portrait.markingHighlights(true), fullSize: true)
    try check(overlay.exposure == native.exposure && overlay.noise == native.noise,
              "Highlight display changed the metered subject or noise")
    let object = Region(rect: .zero, face: false, sharpness: 0.8, eyes: "", hint: "", meteringRect: subject)
    all[7].analysis?.regions = [object]
    let stillLife = auto.metering(all[7])
    try check(stillLife.regions.first?.rect == subject && hit(7, 0, stillLife) == nil,
              "Subject box confused with zoom detail or face")
    let saved = all[7].source
    var old = all[7].analysis!
    cache.save(info, saved.id + ".meta")
    cache.save(old, saved.id + ".v4.vision")
    try check(cache.record(saved).analysis?.regions.first?.meteringRect == subject, "Lost subject in cache")
    old.regions[0].meteringRect = nil
    cache.save(old, saved.id + ".v4.vision")
    try check(cache.record(saved).analysis == nil, "Outdated object crop was used for metering")
    old.regions = [face]
    cache.save(old, saved.id + ".v4.vision")
    try check(cache.record(saved).analysis?.regions.first?.face == true, "Valid face cache discarded")
    session.query = Query(camera: "A", reverse: true)
    session.updateList()
    session.automaticExposure = false
    session.showClipping = true
    let marked = DisplayMode(automatic: false, warnings: true)
    try wait { [4, 8].allSatisfy { hit($0, 0, marked) != nil && hit($0, 1600, marked) != nil } }
    try check(hit(5, 0, marked) == nil && hit(7, 1600, marked) == nil
              && session.selected === all[6], "Incorrect neighbors after filter or mode change")
    try check(session.displayID == nil && session.notes.seen.isEmpty && all.allSatisfy { !$0.seen },
              "Preloading counted as a view")
    session.select(all[8])
    session.didDisplay(all[8])
    try check(session.notes.seen == [all[8].id], "Only the visible photo should count")
    // Keep an unrelated camera preview resident while loading the actual
    // RAW reduction. Neither lookup may satisfy the other or a 100% request.
    let url = directory.appending(path: "probe.nef")
    let source = Source(root: directory, url: url, sidecar: url.appendingPathExtension("xmp"),
                        id: "raw-fixture", stamp: "", issue: nil)
    let input = cache.cached(all[0].source, 0)!
    let corrected = cache.cached(all[8].source, 0)!
    let exposure = PreviewExposure(ev: 1.4, clippedFraction: 0.01, recoveryRisk: 0.002)
    let noise = NoiseMeasurement(luma: 2.4, chroma: 1.2, patches: 85)
    let frame = DisplayFrame(fit: corrected, original: input, exposure: exposure, noise: noise, mode: portrait)
    guard let small = DisplayFrame(fitting: frame, limit: 120) else {
        throw GalleryError.message("Missing fitted RAW preview")
    }
    cache.remember(small, for: source)
    let fresh = PictureCache(cache.root)
    fresh.memory.setObject(input, forKey: "\(source.id)-1600" as NSString)
    var embedded: DisplayFrame?
    _ = fresh.fetchDisplay(source, size: 1600, mode: auto, priority: .normal) { embedded = $0 }
    try wait { embedded != nil }
    try check(fresh.cachedFit(source, mode: portrait) == nil && fresh.restoreFit(source, mode: auto) == nil
              && fresh.restoreFit(source, mode: stillLife) == nil && fresh.restoreFit(source, mode: marked) == nil,
              "Camera preview or wrong exposure used as developed RAW")
    var stored: DisplayFrame?
    _ = fresh.fetchStoredFit(source, mode: portrait, priority: .high) { stored = $0 }
    try wait { stored != nil }
    try check(stored?.exposure == exposure && stored?.noise?.luma == noise.luma && stored?.raw == true
              && stored?.image.width == 120 && stored?.original.height == 80 && stored?.native == false
              && stored?.image !== stored?.original && stored !== embedded
              && stored?.mode == portrait && fresh.cachedDisplay(source, size: 0, mode: portrait) == nil,
              "Swapped exposure, original or measurements in stored RAW preview")
    let warnings = portrait.markingHighlights(true)
    try check(fresh.restoreFit(source, mode: warnings) == nil
              && fresh.restoreFit(source, mode: DisplayMode(automatic: false, warnings: false, regions: portrait.regions)) == nil,
              "Highlights or auto exposure from another mode")
    var immediate: DisplayFrame?
    let fromMemory = fresh.fetchStoredFit(source, mode: portrait, priority: .veryHigh) { immediate = $0 }
    try check(fromMemory == nil && immediate === stored, "Delayed RAW cache hit")
    let path = cache.root.appending(path: source.id + ".rawfit1")
    let bytes = try Data(contentsOf: path)
    var legacy = try PropertyListSerialization.propertyList(from: bytes, format: nil) as! [String: Any]
    legacy["version"] = 2
    var oldExposure = legacy["exposure"] as! [String: Any]
    oldExposure.removeValue(forKey: "recoveryRisk")
    legacy["exposure"] = oldExposure
    try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0).write(to: path)
    let oldFit = PictureCache(cache.root).restoreFit(source, mode: portrait)
    try check(oldFit != nil && oldFit?.exposure.recoveryRisk == nil, "Reused a preview as a recovery estimate")
    legacy["mode"] = try PropertyListSerialization.propertyList(
        from: PropertyListEncoder().encode(warnings), format: nil)
    try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0).write(to: path)
    try check(PictureCache(cache.root).restoreFit(source, mode: warnings) == nil,
              "Restored a retired two-color warning")
    legacy["mode"] = try PropertyListSerialization.propertyList(
        from: PropertyListEncoder().encode(portrait), format: nil)
    legacy["version"] = 1
    try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0).write(to: path)
    try check(PictureCache(cache.root).restoreFit(source, mode: portrait) == nil,
              "Restored obsolete noise or exposure readings")
    try check(Filmstrip.clamp(0) == 170 && Filmstrip.clamp(1000) == 420
              && Filmstrip.clamp(.nan) == 196 && Filmstrip.clamp(302) == 302, "Filmstrip width")
}
