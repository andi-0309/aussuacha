import CoreGraphics
import Foundation

func runPreloadTests(_ directory: URL) throws {
    func check(_ ok: Bool, _ why: String) throws {
        if !ok { throw GalleryError.message("Vorladen – " + why) }
    }
    func wait(_ ready: () -> Bool) throws {
        let until = Date().addingTimeInterval(6)
        while !ready() {
            try check(Date() < until, "Vorschauen oder Originale fehlen")
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }
    let suite = "de.aussuacha.test." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let session = Session(
        paths: Paths(support: directory.appending(path: "Daten"), cache: directory.appending(path: "Cache")),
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
              && session.scan.jobs[all[0].id]?.queuePriority == .normal, "Priorität der Gesichtsanalyse")
    try wait {
        [5, 7].allSatisfy { hit($0, 0, auto) != nil }
            && [3, 4, 5, 7, 8, 9].allSatisfy { hit($0, 1600, auto) != nil }
    }
    try check(hit(1, 0, auto) == nil && hit(1, 1600, auto) == nil, "Überholter Auftrag nach Sprung")
    var ready: DisplayFrame?
    let op = cache.fetchDisplay(all[7].source, size: 0, mode: auto, priority: .veryHigh) { ready = $0 }
    try check(op == nil && ready != nil && ready === hit(7, 0, auto)
              && ready?.mode == auto && ready?.exposure.ev != 0, "Entwickelte Vorschau nicht direkt verfügbar")
    session.query = Query(camera: "A", reverse: true)
    session.updateList()
    session.automaticExposure = false
    session.showClipping = true
    let marked = DisplayMode(automatic: false, warnings: true)
    try wait { [4, 8].allSatisfy { hit($0, 0, marked) != nil && hit($0, 1600, marked) != nil } }
    try check(hit(5, 0, marked) == nil && hit(7, 1600, marked) == nil
              && session.selected === all[6], "Falsche Nachbarn bei Filter oder Moduswechsel")
    try check(session.displayID == nil && session.notes.seen.isEmpty && all.allSatisfy { !$0.seen },
              "Vorladen wurde als Sichtung verbucht")
    session.select(all[8])
    session.didDisplay(all[8])
    try check(session.notes.seen == [all[8].id], "Nur das sichtbare Foto darf zählen")
    // Keep an unrelated camera preview resident while loading the actual
    // RAW reduction. Neither lookup may satisfy the other or a 100% request.
    let url = directory.appending(path: "probe.nef")
    let source = Source(root: directory, url: url, sidecar: url.appendingPathExtension("xmp"),
                        id: "raw-fixture", stamp: "", issue: nil)
    let input = cache.cached(all[0].source, 0)!
    let corrected = cache.cached(all[8].source, 0)!
    let exposure = PreviewExposure(ev: 1.4, clippedFraction: 0.01, addedFraction: 0.02)
    let noise = NoiseMeasurement(luma: 2.4, chroma: 1.2, patches: 85)
    let frame = DisplayFrame(fit: corrected, original: input, exposure: exposure, noise: noise, mode: auto)
    guard let small = DisplayFrame(fitting: frame, limit: 120) else {
        throw GalleryError.message("Verkleinerte RAW-Ansicht fehlt")
    }
    cache.remember(small, for: source)
    let fresh = PictureCache(cache.root)
    fresh.memory.setObject(input, forKey: "\(source.id)-1600" as NSString)
    var embedded: DisplayFrame?
    _ = fresh.fetchDisplay(source, size: 1600, mode: auto, priority: .normal) { embedded = $0 }
    try wait { embedded != nil }
    try check(fresh.cachedFit(source, mode: auto) == nil && fresh.restoreFit(source, mode: marked) == nil,
              "Kameravorschau oder andere Belichtung wurde als fertige RAW-Ansicht benutzt")
    var stored: DisplayFrame?
    _ = fresh.fetchStoredFit(source, mode: auto, priority: .high) { stored = $0 }
    try wait { stored != nil }
    try check(stored?.exposure == exposure && stored?.noise?.luma == noise.luma && stored?.raw == true
              && stored?.image.width == 120 && stored?.original.height == 80 && stored?.native == false
              && stored?.image !== stored?.original && stored !== embedded
              && fresh.cachedDisplay(source, size: 0, mode: auto) == nil,
              "Belichtung, Original oder Messwerte im gespeicherten RAW-Bild vertauscht")
    let warnings = DisplayMode(automatic: true, warnings: true)
    try check(fresh.restoreFit(source, mode: warnings) == nil
              && fresh.restoreFit(source, mode: DisplayMode(automatic: false, warnings: false)) == nil,
              "Lichterwarnung oder Automatik aus einem fremden Modus eingeblendet")
    var immediate: DisplayFrame?
    let fromMemory = fresh.fetchStoredFit(source, mode: auto, priority: .veryHigh) { immediate = $0 }
    try check(fromMemory == nil && immediate === stored, "RAW-Speichertreffer verzögert")
    try check(Filmstrip.clamp(0) == 170 && Filmstrip.clamp(1000) == 420
              && Filmstrip.clamp(.nan) == 196 && Filmstrip.clamp(302) == 302, "Filmstreifenbreite")
}
