import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Every open gets a new in-memory cache and an empty local preview directory.
/// Only the gallery and the session's local review notes survive a restart.
func runGalleryIndexTests(_ directory: URL) throws {
    let fs = FileManager.default
    let token = UUID().uuidString
    let base = directory.appending(path: token)
    let gallery = base.appending(path: "Wedding")
    let indexFolder = gallery.appending(path: "aussuacha")
    let database = indexFolder.appending(path: "gallery.sqlite")
    let legacy = gallery.appending(path: ".aussuacha")
    let legacyDatabase = legacy.appending(path: "gallery.sqlite")
    let first = gallery.appending(path: "A/Portrait.jpg")
    let second = gallery.appending(path: "B/Portrait.jpg")
    let sidecar = first.appendingPathExtension("xmp")
    let suite = "de.aussuacha.index." + token
    let prefs = UserDefaults(suiteName: suite)!
    try fs.createDirectory(at: base, withIntermediateDirectories: true)
    defer {
        prefs.removePersistentDomain(forName: suite)
        try? fs.removeItem(at: base)
    }
    func failure(_ text: String) -> GalleryError { .message("Gallery index – " + text) }
    func check(_ condition: Bool, _ why: String) throws {
        if !condition { throw failure(why) }
    }
    func jpeg(_ model: String) throws -> Data {
        let data = NSMutableData()
        guard let ctx = CGContext(data: nil, width: 240, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw failure("JPEG fixture") }
        ctx.setFillColor(gray: 0.6, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 160))
        ctx.setFillColor(gray: 0.1, alpha: 1)
        ctx.fill(CGRect(x: 60, y: 40, width: 110, height: 80))
        guard let image = ctx.makeImage() else { throw failure("Missing test image") }
        let props = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: model]]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        try check(CGImageDestinationFinalize(dest), "JPEG encoding failed")
        return data as Data
    }
    let bytes = try jpeg("Test camera")
    for photo in [first, second] {
        try fs.createDirectory(at: photo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: photo)
    }
    // A project explicitly writable by its owning group should allow new
    // sidecars and the new index to be shared with that group.
    for folder in [gallery, first.deletingLastPathComponent()] {
        try fs.setAttributes([.posixPermissions: 0o770], ofItemAtPath: folder.path)
    }
    func mode(_ url: URL) throws -> Int {
        let attributes = try fs.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
    }

    func fresh() -> Session {
        Session(paths: Paths(support: base.appending(path: "Support"),
                             cache: base.appending(path: UUID().uuidString)), prefs: prefs)
    }
    var session = fresh()
    func close(_ owner: Session? = nil) {
        let current = owner ?? session
        current.stop()
        current.io.sync {}
        current.cache.previewQueue.waitUntilAllOperationsAreFinished()
        current.cache.detailQueue.waitUntilAllOperationsAreFinished()
    }
    defer { close() }
    func wait(_ done: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        while !done() {
            if session.panel == .failure { throw failure(session.error) }
            try check(Date() < deadline, "Timed out waiting for changes")
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        try check(session.panel != .failure, session.error)
    }
    func loaded(_ count: Int, in owner: Session? = nil) throws {
        let current = owner ?? session
        try wait {
            !current.scanning && !current.reloading && current.analyzed == current.total
                && current.refresh == nil && current.dirty.isEmpty
        }
        try check(current.panel != .failure && current.shots.count == count && current.failed == 0,
                  "Incorrect or unreadable photo list")
    }
    func photo(_ url: URL, in owner: Session? = nil) throws -> Shot {
        guard let item = (owner ?? session).shots.first(where: { $0.source.url.path == url.path }) else {
            throw failure("Missing " + url.lastPathComponent)
        }
        return item
    }
    func rows() throws -> [String: GalleryRow] {
        let decoder = PropertyListDecoder()
        return try GalleryDatabase(database, create: false).payloads(cancelled: { false })
            .compactMapValues { GalleryRow.decode($0, with: decoder) }
    }
    func reopenWithoutAnalysis(_ count: Int, at folder: URL? = nil) throws {
        session = fresh()
        session.open(folder ?? gallery)
        let queue = session.scan.analysis
        queue.isSuspended = true
        defer { queue.isSuspended = false }
        try wait { !session.scanning }
        try check(session.scan.jobs.isEmpty && session.analyzed == count,
                  "Reopened an unchanged photo by scheduling a new analysis")
        try loaded(count)
    }

    // One distinctive legacy cache entry and one new analysis must both survive.
    guard let source = try Source.list(gallery).first(where: { $0.url.path == first.path }) else {
        throw failure("Missing first photo")
    }
    let marker = CameraInfo(model: "Cached camera", width: 240, height: 160, details: "35 mm")
    let face = Region(rect: CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3), face: true,
                      sharpness: 0.77, eyes: "open", hint: "")
    let result = Analysis(regions: [face], score: 0.78, features: Array(repeating: 0.6, count: 26),
                          hints: [], uncertain: false)
    session.cache.save(marker, source.id + ".meta")
    session.cache.save(result, source.id + ".v4.vision")
    let external = XMPStore(directory: base.appending(path: "External"))
    _ = try external.apply([XMPEdit(url: sidecar, expected: XMPState(), rating: 1, label: "Blue")])
    let stamp = Date(timeIntervalSince1970: 1_700_000_000)
    try fs.setAttributes([.modificationDate: stamp], ofItemAtPath: sidecar.path)
    let before = try Data(contentsOf: sidecar)
    session.open(gallery)
    try loaded(2)
    try check(try photo(first).info.model == marker.model, "Discarded valid local metadata")
    close()
    try check(fs.fileExists(atPath: database.path), "No index in the gallery")
    try check(try mode(database) & 0o077 == 0o060 && mode(sidecar) & 0o077 == 0o060
              && mode(indexFolder) & 0o077 == 0o070,
              "Shared group access missing or permissions granted to others")
    let initial = try rows()
    let dbBefore = try Data(contentsOf: database)
    let dateBefore = try database.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    try check(Set(initial.keys) == ["A/Portrait.jpg", "B/Portrait.jpg"]
              && initial.values.allSatisfy { $0.analysis != nil }
              && initial["A/Portrait.jpg"]?.state.rating == 1, "Missing relative paths, XMP or new analysis")
    do {
        _ = try GalleryDatabase(database, create: false).payloads(cancelled: { true })
        throw failure("A cancelled index read returned a snapshot")
    } catch is CancellationError {}
    try reopenWithoutAnalysis(2)
    let warm = try photo(first)
    try check(session.cache.record(warm.source, indexed: initial["A/Portrait.jpg"]).indexHit,
              "Unchanged XMP was ineligible for reuse")
    try check(warm.info.model == marker.model && warm.analysis?.regions.first?.sharpness == face.sharpness
              && warm.xmp.rating == 1 && warm.xmp.label == "Blue", "Incomplete cached record")
    try check(try photo(second).xmp.rating == nil && Data(contentsOf: sidecar) == before,
              "Mixed up identical filenames or wrote an XMP during browsing")
    close()

    let dateAfter = try database.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    try check(try dbBefore == Data(contentsOf: database) && dateBefore == dateAfter,
              "An unchanged gallery was rewritten")

    // Opening a gallery from a previous version should move its index intact.
    try fs.moveItem(at: indexFolder, to: legacy)
    try reopenWithoutAnalysis(2)
    close()
    let migratedDate = try database.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    try check(try !fs.fileExists(atPath: legacy.path) && Data(contentsOf: database) == dbBefore
              && migratedDate == dateBefore, "Legacy index was left behind or rewritten")

    // Both indexes are valid, but only the visible one contains the cached analysis.
    _ = try GalleryDatabase(legacyDatabase, create: true)
    let emptyIndex = try Data(contentsOf: legacyDatabase)
    try reopenWithoutAnalysis(2)
    close()
    try check(try Data(contentsOf: database) == dbBefore && Data(contentsOf: legacyDatabase) == emptyIndex,
              "Opening a gallery with both indexes changed one of them")
    try fs.removeItem(at: legacy)

    // Renaming the enclosing folder changes path-derived IDs. File access
    // must use the current location, even when reusing old measurements.
    let moved = base.appending(path: "Renamed wedding")
    try fs.moveItem(at: gallery, to: moved)
    try reopenWithoutAnalysis(2, at: moved)
    let relocated = try photo(moved.appending(path: "A/Portrait.jpg"))
    try check(relocated.id != warm.id && relocated.info.model == marker.model && relocated.xmp == warm.xmp
              && relocated.source.sidecar.path == moved.appending(path: "A/Portrait.jpg.xmp").path,
              "Renamed gallery lost its analysis or retained old sidecar paths")
    close()
    try fs.moveItem(at: moved, to: gallery)

    // Simulate an editor replacing a rating and preserving the modification date.
    _ = try external.apply([XMPEdit(url: sidecar, expected: warm.xmp, rating: 3)])
    try fs.setAttributes([.modificationDate: stamp], ofItemAtPath: sidecar.path)
    try check(try Data(contentsOf: sidecar).count == before.count, "Expected same-size XMP fixture")
    try reopenWithoutAnalysis(2)
    let updated = try photo(first)
    try check(!session.cache.record(updated.source, indexed: initial["A/Portrait.jpg"]).indexHit,
              "Accepted an obsolete XMP fingerprint")
    try check(updated.xmp.rating == 3 && updated.info.model == marker.model,
              "Missed a same-size XMP change or discarded unchanged camera metadata")
    session.indexQueue.sync {}
    let staleRow = initial["A/Portrait.jpg"]!
    try GalleryDatabase(database, create: true).write(
        ["A/Portrait.jpg": (updated.source, staleRow)], removing: [])
    try check(try rows()["A/Portrait.jpg"]?.state.rating == 3, "Late analysis replaced another reviewer’s edit")
    let third = gallery.appending(path: "B/Later.jpg")
    try bytes.write(to: third)
    try fs.removeItem(at: second)
    session.rescan()
    try loaded(2)
    try check(try photo(first) === updated && photo(third).info.model == "Test camera",
              "Rescan lost an unchanged photo or skipped an arrival")
    close()
    let rescanned = try rows()
    try check(Set(rescanned.keys) == ["A/Portrait.jpg", "B/Later.jpg"]
              && rescanned["A/Portrait.jpg"]?.state == updated.xmp, "Rescan left stale database rows")
    try reopenWithoutAnalysis(2)
    _ = try photo(third)
    let ambiguous = first.deletingPathExtension().appendingPathExtension("XMP")
    _ = try external.apply([XMPEdit(url: ambiguous, expected: XMPState(), rating: 2)])
    session.rescan()
    try loaded(2)
    try check(try photo(first).issue != nil, "Cached sidecar bypassed an ambiguous pairing")
    try fs.removeItem(at: ambiguous)
    try fs.removeItem(at: sidecar)
    let replacement = try jpeg("Replacement camera")
    try replacement.write(to: third, options: .atomic)
    close()
    session = fresh()
    session.open(gallery)
    try loaded(2)
    let unmarked = try photo(first)
    try check(try unmarked.xmp == XMPState() && unmarked.issue == nil
              && photo(third).info.model == "Replacement camera", "Stale XMP or replaced photo")
    session.select(unmarked)
    session.didDisplay(unmarked)
    session.rate(2)
    try wait { !session.busy }
    close()
    try check(try rows()["A/Portrait.jpg"]?.state == XMPState.read(sidecar), "Save left stale XMP data")
    try reopenWithoutAnalysis(2)
    try check(try photo(first).xmp.rating == 2 && XMPState.read(sidecar).rating == 2,
              "An app rating was lost on reopening")
    // Independent reviewers share only gallery files. XMP remains authoritative,
    // while each reviewer's undo history and local decisions remain private.
    do {
        let otherSuite = suite + ".other"
        let otherPrefs = UserDefaults(suiteName: otherSuite)!
        let other = Session(paths: Paths(support: base.appending(path: "Other support"),
                                         cache: base.appending(path: "Other cache")), prefs: otherPrefs)
        defer { close(other); otherPrefs.removePersistentDomain(forName: otherSuite) }
        other.open(gallery)
        try loaded(2, in: other)
        let stale = try photo(first, in: other)
        let partnerPick = try photo(third, in: other)
        try check(stale.xmp.rating == 2 && stale.decision == nil && !stale.seen, "Shared private review state")
        func rate(_ item: Shot, _ stars: Int, in owner: Session) {
            owner.select(item)
            owner.didDisplay(item)
            owner.rate(stars)
        }
        let mine = try photo(first)
        rate(mine, 1, in: session)
        rate(partnerPick, 3, in: other)
        try wait { !session.busy && !other.busy }
        try check(other.panel == nil && mine.xmp.rating == 1 && partnerPick.xmp.rating == 3,
                  "Lost simultaneous ratings on different photos")
        rate(stale, 3, in: other)
        try wait { !other.busy }
        try check(try other.panel == .failure && XMPState.read(sidecar).rating == 1
                  && other.history.count == 1 && stale.decision == nil, "A stale review overwrote a newer XMP")
        other.panel = nil
        other.retry = nil
        session.rescan()
        other.rescan()
        try loaded(2)
        try loaded(2, in: other)
        try check(try photo(first, in: other).xmp.rating == 1 && photo(third).xmp.rating == 3
                  && photo(first) === mine && photo(third, in: other) === partnerPick,
                  "Rescan lost a concurrent rating or replaced the wrong shot")
        session.undo()
        other.undo()
        try wait { !session.busy && !other.busy }
        try check(try other.panel == nil && XMPState.read(sidecar).rating == 2
                  && XMPState.read(partnerPick.source.sidecar) == XMPState(), "Unrelated rescan broke undo")
    }
    close()
    let undone = try rows()
    try check(undone["A/Portrait.jpg"]?.state.rating == 2 && undone["B/Later.jpg"]?.state == XMPState(),
              "Concurrent undo left stale XMP data")
    try reopenWithoutAnalysis(2)
    try check(try photo(first).xmp.rating == 2 && photo(third).xmp == XMPState(), "Reopened stale ratings")
    close()

    // Unsafe legacy folders must stay in place while a separate visible index is built.
    func openWithUnsafeLegacy() throws {
        try fs.removeItem(at: indexFolder)
        session = fresh()
        session.open(gallery)
        try loaded(2)
        close()
        try check(try rows().count == 2, "Unsafe legacy folder blocked creation of a visible index")
    }
    let damaged = Data("damaged index".utf8)
    try fs.createDirectory(at: legacy, withIntermediateDirectories: false)
    try damaged.write(to: legacyDatabase)
    try openWithUnsafeLegacy()
    try check(try Data(contentsOf: legacyDatabase) == damaged, "Moved or changed an invalid legacy database")
    try emptyIndex.write(to: legacyDatabase)
    let extra = legacy.appending(path: "notes.txt")
    let notes = Data("Keep these notes".utf8)
    try notes.write(to: extra)
    try openWithUnsafeLegacy()
    try check(try Data(contentsOf: extra) == notes && Data(contentsOf: legacyDatabase) == emptyIndex,
              "Moved or changed a legacy folder with unrelated files")
    try fs.removeItem(at: extra)
    let target = base.appending(path: "Linked index")
    try fs.moveItem(at: legacy, to: target)
    try fs.createSymbolicLink(atPath: legacy.path, withDestinationPath: target.path)
    try openWithUnsafeLegacy()
    try check(try fs.destinationOfSymbolicLink(atPath: legacy.path) == target.path
              && Data(contentsOf: legacyDatabase) == emptyIndex, "Moved or followed a linked legacy folder")
    try fs.removeItem(at: legacy)

    // A bad cache must never prevent access to the actual files.
    let saved = try Data(contentsOf: sidecar)
    try damaged.write(to: database, options: .atomic)
    session = fresh()
    session.open(gallery)
    try loaded(2)
    try check(try photo(first).xmp.rating == 2, "Unusable index blocked XMP loading")
    close()
    let outside = base.appending(path: "Outside")
    try fs.createDirectory(at: outside, withIntermediateDirectories: true)
    try fs.moveItem(at: indexFolder, to: base.appending(path: "Old index"))
    try fs.createSymbolicLink(at: indexFolder, withDestinationURL: outside)
    session = fresh()
    session.open(gallery)
    try loaded(2)
    close()
    try check(try fs.contentsOfDirectory(atPath: outside.path).isEmpty, "Followed a linked index directory")
    try fs.removeItem(at: indexFolder)
    try fs.createDirectory(at: indexFolder, withIntermediateDirectories: true)
    try fs.createSymbolicLink(at: database, withDestinationURL: first)
    session = fresh()
    session.open(gallery)
    try loaded(2)
    close()
    try check(try Data(contentsOf: first) == bytes && Data(contentsOf: third) == replacement
              && Data(contentsOf: sidecar) == saved, "A linked index modified an original or sidecar")
    try fs.removeItem(at: indexFolder)
    defer { try? fs.setAttributes([.posixPermissions: 0o700], ofItemAtPath: gallery.path) }
    try fs.setAttributes([.posixPermissions: 0o555], ofItemAtPath: gallery.path)
    if !fs.isWritableFile(atPath: gallery.path) {
        session = fresh()
        session.open(gallery)
        try loaded(2)
        try check(try photo(first).xmp.rating == 2 && !fs.fileExists(atPath: indexFolder.path),
                  "Read-only gallery failed")
    }
}
