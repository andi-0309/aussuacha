import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Exercise the real asynchronous session and sidecars. Display callbacks stand
/// in for SwiftUI. The tests never synthesize keystrokes or open a user folder.
func runWorkflowTests(_ directory: URL) throws {
    func failure(_ text: String) -> GalleryError { .message("Sichtungstest – " + text) }
    func check(_ condition: Bool, _ text: String) throws {
        if !condition { throw failure(text) }
    }
    try check(Thread.isMainThread, "Hauptthread erforderlich")
    let token = UUID().uuidString
    let suite = "de.aussuacha.test." + token
    guard let prefs = UserDefaults(suiteName: suite) else { throw failure("Testprofil") }
    defer { prefs.removePersistentDomain(forName: suite) }
    let base = directory.appendingPathComponent(token, isDirectory: true)
    let folder = base.appending(path: "Aufnahmen")
    let paths = Paths(support: base.appending(path: "Daten"), cache: base.appending(path: "Cache"))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    let fixture = [
        ("N-Uhr", "N1", "14:30:42"), ("N-Bild", "N1", "15:00:00"), ("N-Spät", "N1", "23:59:50"),
        ("F-Uhr", "F1", "14:35:10"), ("F-Bild", "F1", "15:00:00"), ("F-Früh", "F1", "00:00:30"),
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
        else { throw failure("Testbild anlegen") }
        ctx.setFillColor(gray: 0.3, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        if name != "N-Uhr" {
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
        guard let image = ctx.makeImage() else { throw failure("Testbild rendern") }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        try check(CGImageDestinationFinalize(dest), "JPEG schreiben")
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
            try check(Date() < end, "Zeitüberschreitung beim Schritt " + text)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }
    func loaded() throws {
        try wait("Ordneranalyse") {
            !session.scanning && session.shots.count == fixture.count && session.analyzed == fixture.count
                && session.dirty.isEmpty && session.refresh == nil
        }
        try check(
            session.failed == 0 && session.shots.allSatisfy { $0.prediction != nil }, "Vorauswahl unvollständig")
    }
    func finish() throws {
        try wait("Speichern") { !session.busy }
        try check(session.panel != .failure, session.error)
    }
    func photo(_ name: String) throws -> Shot {
        guard let s = session.shots.first(where: { $0.name == name + ".jpg" }) else {
            throw failure(name + " fehlt")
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
            let delta = WallTime.offset(original: original, day: "29.03.2026", time: time)
        else { throw failure("Funkuhr eingeben") }
        try check(delta == seconds, "Falscher Versatz")
        let sameCamera = session.shots.filter { $0.camera == ref.camera }
        try check(sameCamera.count == 3, "Kameras desselben Modells vermischt")
        session.synchronize(sameCamera, by: delta)
        try finish()
        for shot in sameCamera { try check(try disk(shot).date == shot.date, "Zeit nicht in XMP") }
    }
    session.open(folder)
    try loaded()
    try check(session.cameras.count == 3, "Seriennummern fehlen")
    let shown = session.selected
    let originalCount = session.suggestedCount
    let seenBefore = session.notes.seen
    session.personalized = false
    try check(
        session.selected === shown && session.notes.seen == seenBefore
            && session.shots.allSatisfy { $0.prediction?.stars == $0.prediction?.generalStars }
            && prefs.object(forKey: "personalized") as? Bool == false, "Umschalten auf allgemeine Empfehlungen")
    session.personalized = true
    try check(
        session.suggestedCount == originalCount && session.selected === shown,
        "Persönliche Auswahl wiederherstellen")
    try check(
        session.shots.allSatisfy { !FileManager.default.fileExists(atPath: $0.source.sidecar.path) },
        "Analyse hat Sidecars erzeugt")
    let n = try photo("N-Uhr")
    let f = try photo("F-Uhr")
    let n2 = try photo("N-Bild")
    let f2 = try photo("F-Bild")
    let late = try photo("N-Spät")
    let early = try photo("F-Früh")
    try sync(n, "14:32:15", 93)
    try check(
        stamp(n2) == "29.03.2026 15:01:33" && stamp(late) == "30.03.2026 00:01:23", "Nikon über Mitternacht")
    try check(f.xmp.date == nil && f2.xmp.date == nil, "Fremde Kamera korrigiert")
    let depth = session.history.count
    try sync(n, "143215", 93)
    try check(session.history.count == depth, "Wiederholter Abgleich verbraucht eine zusätzliche Rücknahme")
    try check(stamp(n2) == "29.03.2026 15:01:33", "Versatz doppelt angewandt")
    try sync(f, "14:33:00", -130)
    try check(
        stamp(f2) == "29.03.2026 14:57:50" && stamp(early) == "28.03.2026 23:58:20", "Fuji über Mitternacht")
    try check(
        session.visible.prefix(5).map(\.id) == [early, n, f, f2, n2].map(\.id), "Reihenfolge nach Abgleich")
    session.undo()
    try finish()
    try check(f.xmp.date == nil && f2.xmp.date == nil && early.xmp.date == nil, "Rückgängig unvollständig")
    try check(try disk(f).date == nil && stamp(n2) == "29.03.2026 15:01:33", "Falsche Kamera zurückgesetzt")
    session.undo(redo: true)
    try finish()
    try check(try disk(f2).date == f2.date && stamp(f2) == "29.03.2026 14:57:50", "Wiederholen der Zeitkorrektur")
    if let original = late.info.date {
        try check(
            WallTime.offset(original: original, day: "30.03.2026", time: "00:01:23") == 93, "Expliziter Folgetag")
    }

    // Staying on a rating must also work if the new value would hide
    // this shot. Keep the position, update counts and drop it on navigation.
    try check(!session.autoAdvance, "Weiterschalten muss anfangs ausgeschaltet sein")
    session.query = Query(camera: n.camera, stars: 0, sort: .rating, reverse: true)
    session.updateList()
    display(n2)
    let tokenBeforeRating = session.displayToken
    let filtered = session.visible.map(\.id)
    try check(filtered == [late, n2, n].map(\.id), "Reihenfolge vor Einzelbewertung")
    session.rate(3)
    try finish()
    session.regroup()
    try check(
        try disk(n2).rating == 3 && session.selected === n2 && session.displayID == n2.id
            && session.displayToken == tokenBeforeRating && session.visible.map(\.id) == filtered
            && session.filterCounts.stars[3] == 1 && session.filterCounts.stars[0] == fixture.count - 1,
        "Ziffer wechselt das Bild oder verfälscht den Filterzähler")
    session.move(1)
    try check(
        session.selected === n && session.visible.map(\.id) == [late, n].map(\.id)
            && session.query.stars == 0 && session.retainedRating == nil,
        "Bewertetes Bild bleibt nach Navigation im Filter")
    session.undo()
    try finish()
    try check(session.selected === n2 && session.visible.map(\.id) == filtered, "Rücknahme im Filter")
    session.undo(redo: true)
    try finish()
    try check(session.selected === n2 && session.query.stars == 0, "Wiederholen löscht den Filter")
    session.query.camera = f.camera
    session.updateList()
    try check(!session.visible.contains { $0 === n2 } && session.retainedRating == nil,
              "Filterwechsel behält ein ausgefiltertes Foto")
    session.query = Query()
    session.updateList()
    session.undo()
    try finish()
    display(n)
    session.rate()
    try finish()
    try check(
        try disk(n).rating == 0 && session.selected === n && session.displayID == n.id,
        "Enter wechselt trotz ausgeschalteter Automatik das Bild")
    session.undo()
    try finish()
    session.autoAdvance = true
    display(late)
    session.rate(1)
    try finish()
    try check(session.selected === late && session.message.contains("Ende der Ansicht"),
              "Weiterschalten am Ordnerende")
    session.undo()
    try finish()

    display(n)
    let proposal = n.prediction
    n.prediction = nil
    session.rate()
    try check(!session.busy && session.selected === n && n.xmp.rating == nil, "Bestätigung ohne Vorschlag")
    n.prediction = proposal
    try check(proposal?.stars == 0, "Flächiges Testbild hat keinen Nullvorschlag")
    session.displayedStars = 5
    session.rate()
    try check(!session.busy && session.selected === n, "Veralteter Bildschirmwert bestätigt")
    display(n)
    session.rate()
    session.rate()
    try finish()
    try check(
        try disk(n).rating == 0 && n.decision?.verdict == .confirmed && session.selected === f,
        "Null bestätigen und weiter")
    session.rate()
    try check(!session.busy && f.xmp.rating == nil, "Zu frühes Return vor Bildanzeige")
    display(f)
    session.rate(2)
    try finish()
    try check(
        try disk(f).rating == 2 && f.decision?.verdict == .manual && session.selected === f2, "Direktbewertung")
    session.undo()
    try finish()
    try check(
        try disk(f).rating == nil && session.selected === f && session.learner.decision(f.id) == nil,
        "Rückgängig nach Bildwechsel")
    session.undo(redo: true)
    try finish()
    display(f)
    let savedRating = try Data(contentsOf: f.source.sidecar)
    session.move(1)
    session.move(-1)
    try check(
        try Data(contentsOf: f.source.sidecar) == savedRating && f.decision?.verdict == .manual
            && session.selected === f, "Blättern hat die Bewertung verändert")
    display(f)
    let replacement = session.displayedStars
    session.rate()
    try finish()
    try check(
        try disk(f).rating == replacement && f.decision?.verdict == .confirmed && session.selected === f2,
        "Enter hat die bisherige Wertung nicht durch die sichtbare Empfehlung ersetzt")
    session.undo()
    try finish()
    try check(
        try Data(contentsOf: f.source.sidecar) == savedRating && f.decision?.verdict == .manual
            && f.xmp.rating == 2, "Frühere Bewertung nach Enter nicht wiederhergestellt")
    display(f)
    session.color(0)
    try finish()
    try check(try disk(f).label == session.labelNames[0] && f.xmp.rating == 2, "Farbmarkierung")

    let a = try photo("A")
    let b = try photo("B")
    display(a)
    session.skip()
    try check(a.skipped && a.decision == nil && session.selected === b, "Überspringen")
    display(b)
    session.autoAdvance = false
    session.rate(reject: true)
    try finish()
    try check(b.decision?.verdict == .rejected && b.xmp.rating == nil && session.selected === b,
              "Ablehnung hat das Bild gewechselt oder Sterne geschrieben")
    session.autoAdvance = true
    for item in [a, b] {
        try check(!FileManager.default.fileExists(atPath: item.source.sidecar.path), "Ungewollte Sidecar-Datei")
    }
    // A visible image can be rated before Vision has returned. No generated
    // target may stand in for the actual digit, and repeated E must be safe.
    display(a)
    let oldAnalysis = a.analysis
    a.prediction = nil
    a.analysis = nil
    try check(session.displayID == a.id, "Auswahl blockiert die Bewertung")
    session.rate(3)
    try finish()
    try check(try disk(a).rating == 3 && a.decision?.stars == 3, "Frühe Ziffer nicht direkt gespeichert")
    a.analysis = oldAnalysis
    session.dirty.insert(a.id)
    session.regroup()
    session.finishLearning()
    session.io.sync {}
    try check(session.learner.decision(a.id) == nil, "Modell lernt bereits während der Sichtung")
    session.undo()
    try finish()
    try check(try disk(a).rating == nil && session.learner.decision(a.id) == nil, "Frühe Ziffer nicht rückgängig")
    display(a)
    session.skip()
    try check(
        session.shots.allSatisfy { [0, 1].contains($0.prediction?.stars ?? -1) },
        "Erstauswahl enthält höhere Sterne")

    let series = try ["C1", "C2", "C3"].map(photo)
    try check(
        Set(series.map(\.series)).count == 1 && series.filter { $0.prediction?.best == true }.count == 1,
        "Automatische Serie ohne eindeutigen Favoriten")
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
            "Vergleich übernimmt die alte Anzeige")
        session.didDisplay(start)
        session.rate()
        try check(!session.busy && session.displayID == nil, "Enter während des Vergleichswechsels")
        session.didDisplay(favorite)
        session.displayedStars = 0
        session.rate()
        try check(!session.busy, "Alter Vorschlag beim Vergleich bestätigt")
        session.compareFavorite()
        try check(session.selected === start, "Vergleich springt zum zweiten Vorschlag statt zurück")
        session.compareFavorite()
        session.move(1)
        session.move(-1)
        session.compareFavorite()
        try check(session.selected === second, "Nach Navigation fehlt der zweite Vorschlag")
        session.compareFavorite()
        second.prediction?.keep = false
        second.prediction?.stars = 0
        session.query.reverse = true
        session.updateList()
        session.compareFavorite()
        try check(
            session.selected === start && session.query.reverse && session.marked == [start.id, second.id]
                && session.history.count == history && series.allSatisfy { !$0.hasRating },
            "Vergleich nach Sortierwechsel oder unerwünschte Wertung")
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
            "Enter hat nicht ausschließlich den angezeigten Serienfavoriten gewertet")
        session.query.stars = 0
        session.updateList()
        session.compareFavorite()
        try check(
            session.selected === start && session.query.stars == 0
                && !session.visible.contains { $0 === favorite },
            "Vergleich verlässt den aktiven Filter")
        session.query = Query()
        session.updateList()
        session.undo()
        try finish()
        session.marked.removeAll()
        session.predict(series)
    }
    display(series[0])
    let oldStars = session.displayedStars
    series[0].prediction?.reason = "Anderer Erklärungstext"
    session.predict(series)
    try check(session.displayedStars == oldStars, "Gleicher sichtbarer Stern blockiert nach neuer Erklärung")
    session.assignGroup(series, together: false)
    try check(Set(series.map(\.series)).count == 3, "Serie trennen")
    session.assignGroup(series, together: true)
    let arranged = session.visible.filter { $0.series == series[0].series }
    session.select(arranged[0])
    try check(session.neighbor(1) === arranged[1], "Enter weicht von sichtbarer Serienfolge ab")
    session.select(arranged[1], range: true)
    try check(session.marked == Set(arranged.prefix(2).map(\.id)), "Falscher Bereich im Filmstreifen")
    session.select(arranged[1], extend: true)
    try check(
        session.marked == [arranged[0].id] && session.selected === arranged[1]
            && session.visible.count == fixture.count, "Markierung hat die sichtbare Auswahl verändert")
    session.query = Query(camera: f.camera, sort: .name, reverse: true)
    session.updateList()
    try check(
        session.visible.map(\.id) == [f, early, f2].map(\.id) && session.neighbor(1) === early,
        "Kamerafilter, umgekehrte Dateinamen oder Navigation")
    session.query.color = "Red"
    session.updateList()
    try check(session.visible.map(\.id) == [f.id], "Englischer Farbfilter findet rote Markierung nicht")
    session.query.stars = 0
    session.updateList()
    try check(session.visible.isEmpty && session.selected == nil, "Sternfilter ignoriert die Farbauswahl")
    session.query.stars = 2
    session.updateList()
    try check(
        session.selected === f && session.visible.count == 1 && session.marked == [arranged[0].id],
        "Filterkombination oder ausgeblendete Markierung verloren")
    session.query = Query()
    session.updateList(prefer: arranged[1])
    try check(
        session.visible.count == fixture.count && session.visible.first === early
            && session.selected === arranged[1], "Zeitfolge nach Zurücksetzen der Filter")
    session.marked.removeAll()
    session.prepare(series + [f, b], title: "Testauswahl")
    try check(session.bulk.count == 3, "Sammelauswahl enthält geschützte Bilder")
    let expected = session.bulk.map { $0.decision?.stars }
    session.panel = nil
    session.write(session.bulk, title: "Serie bestätigen")
    try finish()
    for (s, stars) in zip(series, expected) {
        try check(try disk(s).rating == stars && s.decision?.verdict == .confirmed, "Sammelbestätigung")
    }
    session.undo()
    try finish()
    try check(
        series.allSatisfy { !$0.hasRating && session.learner.decision($0.id) == nil }, "Sammelaktion zurücknehmen"
    )
    session.undo(redo: true)
    try finish()
    session.select(try photo("D"))
    for name in ["D", "E"] {
        let shot = try photo(name)
        try check(session.selected === shot, "Enter-Folge verloren")
        display(shot)
        let stars = shot.prediction?.stars
        session.rate()
        try finish()
        try check(
            try disk(shot).rating == stars && shot.decision?.verdict == .confirmed,
            "Enter-Folge falsch gespeichert")
    }

    // Simulate an external metadata writer after the image has loaded. Only
    // the expendable test sidecar is changed, then restored before retrying.
    display(f2)
    let saved = try Data(contentsOf: f2.source.sidecar)
    let modified = saved + Data("\n".utf8)
    try modified.write(to: f2.source.sidecar, options: .atomic)
    session.rate(3)
    try wait("Externer Konflikt") { !session.busy }
    try check(
        session.panel == .failure && session.selected === f2 && session.retry != nil, "Konflikt verschwiegen")
    try check(
        try Data(contentsOf: f2.source.sidecar) == modified && session.learner.decision(f2.id) == nil,
        "Fehlgeschlagene Bewertung übernommen")
    try saved.write(to: f2.source.sidecar, options: .atomic)
    session.panel = nil
    session.retry?()
    try finish()
    try check(try disk(f2).rating == 3 && session.selected === n2, "Wiederholen nach Schreibkonflikt")

    session.stop()
    session.io.sync {}
    session = Session(paths: paths, prefs: prefs)
    try check(session.autoAdvance, "Aktiviertes Weiterschalten nach Neustart vergessen")
    session.autoAdvance = false
    try check(
        session.recent.first == folder.standardizedFileURL.resolvingSymlinksInPath().path, "Zuletzt geöffnet")
    session.open(folder, selecting: folder.appending(path: "C2.jpg"))
    try loaded()
    try check(session.selected?.source.name == "C2.jpg", "Bild im wieder geöffneten Ordner")
    try check(try photo("A").skipped && photo("B").decision?.verdict == .rejected, "Prüfstatus nach Neustart")
    try check(try photo("N-Uhr").decision?.stars == 0 && photo("F-Uhr").xmp.rating == 2, "Sterne nach Neustart")
    try check(
        try stamp(photo("F-Bild")) == "29.03.2026 14:57:50" && stamp(photo("N-Bild")) == "29.03.2026 15:01:33",
        "Zeit nach Neustart")
    // A catalogue zero is open immediately, in the same queue as a
    // missing rating. Reviewed photos still get a proposal of their own.
    let prior = try photo("A")
    _ = try session.store.apply([XMPEdit(url: prior.source.sidecar, expected: prior.xmp, rating: 0)])
    let priorBytes = try Data(contentsOf: prior.source.sidecar)
    let adobeRejected = try photo("N-Spät")
    let rejectPacket = String(decoding: priorBytes, as: UTF8.self)
        .replacingOccurrences(of: #"Rating="0""#, with: #"Rating="-1""#)
    try Data(rejectPacket.utf8).write(to: adobeRejected.source.sidecar, options: .atomic)
    session.open(folder)
    try loaded()
    let external = try photo("A")
    let confirmed = try photo("N-Uhr")
    let rated = try photo("F-Uhr")
    let rejected = try photo("N-Spät")
    try check(
        !external.hasRating && confirmed.hasRating && rated.hasRating && rejected.hasRating
            && rejected.xmp.rating == -1,
        "Ungeprüfte Null und geschützte Entscheidungen verwechselt")
    try check(
        try Data(contentsOf: external.source.sidecar) == priorBytes && external.decision == nil,
        "Einlesen verändert externe Null")
    session.prepare([external, confirmed, rated, rejected], title: "Prüfstatus")
    try check(session.bulk.map(\.shot.id) == [external.id], "Falsche Aufnahmen im Stapel")
    session.panel = nil
    session.bulk = []
    display(external)
    session.rate()
    try finish()
    try check(external.hasRating && external.decision?.verdict == .confirmed, "Nullwert nicht bestätigt")
    session.undo()
    try finish()
    try check(try disk(external).rating == 0 && !external.hasRating, "Externe Null nach Rücknahme")
    session.open(folder)
    try loaded()
    let openZero = try photo("A")
    try check(!openZero.hasRating, "Rücknahme hinterlässt einen lokalen Schutz")
    display(openZero)
    session.rate(0)
    try finish()
    try check(openZero.hasRating && openZero.confirmedZero, "Bestätigung 0 auf 0 nicht gesichert")
    session.undo()
    try finish()
    try check(!openZero.hasRating && !openZero.confirmedZero, "0 auf 0 nicht rückgängig")
    session.undo(redo: true)
    try finish()
    try check(openZero.hasRating && openZero.confirmedZero, "0 auf 0 nicht wiederholt")
    session.resetModel()
    try finish()
    session.open(folder)
    try loaded()
    try check(try photo("A").hasRating && photo("N-Uhr").hasRating, "Modellreset gibt bestätigte Nullen frei")
    let locked = try photo("A")
    display(locked)
    session.rate(3)
    try finish()
    session.undo()
    try finish()
    try check(locked.hasRating && locked.confirmedZero, "Rücknahme nach Modellreset verliert den Prüfstatus")
    // A rescan during review must leave the visible photo in place and
    // preserve undo for unchanged files. Only disposable copies are used.
    func waitForRescan(_ count: Int) throws {
        try wait("Neu einlesen") {
            !session.reloading && !session.scanning && session.dirty.isEmpty && session.refresh == nil
                && session.analyzed == session.total
        }
        try check(
            session.total == count && session.shots.count == count && session.failed == 0
                && session.shots.allSatisfy { $0.prediction != nil },
            "Fehlende Aufnahme oder KI-Bewertung nach Nachscan")
    }
    let cameraFolder = folder.appending(path: "Kamera/Später")
    let lr = folder.appending(path: "Kamera/Previews.lrdata")
    for path in [cameraFolder, lr] {
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
    }
    let extra = cameraFolder.appending(path: "Neu.jpg")
    let extraXMP = extra.appendingPathExtension("xmp")
    try FileManager.default.copyItem(at: locked.source.url, to: extra)
    try FileManager.default.copyItem(at: locked.source.url, to: lr.appending(path: "Vorschau.jpg"))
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
        !session.canRescan && session.selected === locked, "Nachscan löscht Auswahl oder erlaubt Doppelstart")
    try waitForRescan(fixture.count + 1)
    try check(
        !session.needsReload && session.marked.contains(locked.id) && session.query == filterBefore
            && session.selected === locked && session.displayToken == tokenBefore && session.zoom == 1
            && session.message == "1 neues Bild" && !session.future.isEmpty,
        "Nachscan verliert den Sichtungsstand")
    let arrival = try photo("Kamera/Später/Neu")
    try check(
        try !arrival.hasRating && Data(contentsOf: extraXMP) == initialExtra, "Neue Null beim Einlesen bestätigt")
    session.rescan()
    try waitForRescan(fixture.count + 1)
    try check(session.message == "Ordner ist aktuell", "Unveränderter Ordner nicht erkannt")
    display(arrival)
    session.rescan()
    session.rate(3)
    try finish()
    try waitForRescan(fixture.count + 1)
    try check(
        try photo("Kamera/Später/Neu") === arrival && disk(arrival).rating == 3 && arrival.xmp.rating == 3,
        "Speichern während des Einlesens verloren")
    session.undo()
    try finish()
    try check(try Data(contentsOf: extraXMP) == initialExtra && !arrival.hasRating, "Rücknahme beim Nachscan")
    _ = try session.store.apply([XMPEdit(url: extraXMP, expected: arrival.xmp, rating: 2)])
    session.rescan()
    try waitForRescan(fixture.count + 1)
    let changed = try photo("Kamera/Später/Neu")
    try check(
        session.selected === changed && changed.hasRating && changed.xmp.rating == 2 && session.future.isEmpty,
        "Fremde XMP-Änderung oder alte Rücknahme nach dem Nachscan")
    try FileManager.default.removeItem(at: extra)
    session.rescan()
    try waitForRescan(fixture.count)
    try check(
        try XMPState.read(extraXMP).rating == 2 && session.selected !== changed, "Entfernte Aufnahme noch aktiv")
    let jpeg = try photo("N-Uhr")
    let laterRaw = folder.appending(path: "N-Uhr.NEF")
    try Data("Test".utf8).write(to: laterRaw)
    let rescanned = try Source.list(folder)
    try check(
        rescanned.first { $0.url.lastPathComponent == "N-Uhr.jpg" }?.sidecar == jpeg.source.sidecar
            && rescanned.first { $0.url.lastPathComponent == "N-Uhr.NEF" }?.sidecar != jpeg.source.sidecar,
        "Neues RAW übernimmt ungewollt JPEG-Wertung")
    for (url, bytes) in originals { try check(try Data(contentsOf: url) == bytes, "Original wurde verändert") }

    // Fresh twenty-image folder. 18 is insufficient, 19 triggers learning.
    let ready = base.appending(path: "Endauswahl")
    try FileManager.default.createDirectory(at: ready, withIntermediateDirectories: true)
    for n in 1...20 {
        try FileManager.default.copyItem(at: jpeg.source.url, to: ready.appending(path: "Foto-\(n).jpg"))
    }
    session.open(ready)
    try waitForRescan(20)
    let start = session.shots
    display(start[0])
    session.rate(3)
    try finish()
    try check(
        try disk(start[0]).rating == 3 && session.learner.decision(start[0].id) == nil,
        "Der erste Stern muss sofort gespeichert werden, ohne das Modell zu ändern")
    display(start[1])
    session.skip()
    display(start[2])
    session.rate()
    try finish()
    for shot in start[3..<18] { display(shot) }
    session.query.stars = 3
    session.updateList()
    try check(session.visible.count == 1 && session.filterCounts.stars[3] == 1, "Sternfilter oder Ordnerzähler")
    session.finishLearning()
    session.io.sync {}
    try check(session.learner.decision(start[0].id) == nil, "Filter hat Lernschwelle verändert")
    session.stop()
    session.io.sync {}
    session = Session(paths: paths, prefs: prefs)
    try check(!session.autoAdvance, "Deaktiviertes Weiterschalten nach Neustart vergessen")
    session.open(ready)
    try waitForRescan(20)
    let round = session.shots
    try check(
        round.filter(\.seen).count == 18 && round[1].skipped && round[0].decision?.stars == 3,
        "Auswahl nach Neustart fehlt")
    // Simulated preloading, opening a second time and selecting a thumbnail
    // are not equivalent to a visible image in the loupe.
    session.select(round[19])
    display(round[0])
    session.finishLearning()
    session.io.sync {}
    try check(session.learner.decision(round[0].id) == nil, "Zu frühes Lernen nach erneutem Öffnen")
    let accepted = round[2].decision?.proposal
    round[2].prediction?.stars = accepted == 0 ? 1 : 0
    round[2].prediction?.keep = accepted == 0
    display(round[18])
    try wait("Automatische Übernahme nach Sichtung") { session.learner.decision(round[0].id)?.stars == 3 }
    try check(
        session.learner.decision(round[1].id) == nil && session.learner.decision(round[19].id) == nil,
        "Übersprungenes oder ungesehenes Foto trainiert")
    try check(
        session.learner.decision(round[2].id)?.verdict == .confirmed
            && accepted != nil && session.learner.decision(round[2].id)?.prediction.stars == accepted
            && session.learner.decision(round[3].id)?.verdict == .unselected,
        "Bestätigung und ungewähltes Bild verwechselt")
    for item in round where item !== round[0] && item !== round[2] {
        try check(
            !FileManager.default.fileExists(atPath: item.source.sidecar.path), "Automatisches Lernen schreibt XMP"
        )
    }
    display(round[3])
    session.rate(2)
    try finish()
    session.finishLearning()
    session.io.sync {}
    try check(session.learner.decision(round[3].id)?.stars == 2, "Spätere Korrektur nicht übernommen")
    session.undo()
    try finish()
    session.stop()
    session.io.sync {}
    let reopened = Learner(directory: paths.support.appending(path: "Auswahl"))
    try check(
        reopened.decision(round[3].id)?.verdict == .unselected
            && reopened.decision(round[2].id)?.verdict == .confirmed, "Lernstand nach Rücknahme und Schließen")
    try check(
        !Session.nearEnd(seen: 950, readable: 1001) && Session.nearEnd(seen: 951, readable: 1001)
            && !Session.nearEnd(seen: 1, readable: 0), "95-Prozent-Grenze")
    print("✓ Automatisches Lernen · 18/20, Neustart, 19/20, Korrektur und Rücknahme")
}
