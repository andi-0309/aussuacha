import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Every folder, including the apparent catalogue and the link target, is a
/// disposable fixture. No catalogue or image outside this directory is used.
func runFolderTests(_ directory: URL) throws {
    let fs = FileManager.default
    let base = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fs.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? fs.removeItem(at: base) }
    let root = base.appending(path: "Wedding")
    func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw GalleryError.message("Subfolders – " + message) }
    }
    let encoded = NSMutableData()
    guard
        let ctx = CGContext(
            data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
        let dest = CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw GalleryError.message("Failed to set up JPEG fixture.") }
    ctx.setFillColor(gray: 0.6, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
    guard let image = ctx.makeImage() else { throw GalleryError.message("Missing JPEG fixture.") }
    CGImageDestinationAddImage(dest, image, nil)
    try check(CGImageDestinationFinalize(dest), "JPEG encoding failed")
    let jpeg = encoded as Data
    var originals: [URL: Data] = [:]
    func create(_ url: URL, bytes: Data) throws {
        try fs.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .withoutOverwriting)
        originals[url] = bytes
    }

    let a = root.appending(path: "Camera-A/DSC_0001.JPG")
    let b = root.appending(path: "Camera-B/DSC_0001.JPG")
    let top = root.appending(path: "Start.jpg")
    let ordinary = root.appending(path: "LR/Day 2/Portrait.jpeg")
    let rawA = root.appending(path: "Camera-A/DSC_0100.NEF")
    let rawB = root.appending(path: "Camera-B/DSC_0100.NEF")
    for url in [a, b, top, ordinary] { try create(url, bytes: jpeg) }
    // Only the directory scanner sees these filename probes, never the RAW decoder.
    for url in [rawA, rawB] { try create(url, bytes: Data("NEF-Test".utf8)) }
    for path in [
        "LR/Catalog Previews.lrdata/00/01/preview.jpg",
        "Camera-A/Catalog Smart Previews.LRDATA/01/smart.jpg",
        "Camera-A/Catalog Smart Previews.LRDATA/02/Smart.DNG",
        "LR/Catalog.lrcat-data/Cache/cache.jpg",
        "Camera-B/Lightroom.lrlibrary/Originals/internal.jpg",
        "LR/Preview.lrprev", ".hidden/Photo.jpg", "Camera-B/.Preview.jpg",
    ] { try create(root.appending(path: path), bytes: jpeg) }
    let outside = base.appending(path: "Other folder/Do not follow.jpg")
    try create(outside, bytes: jpeg)
    try fs.createSymbolicLink(
        at: root.appending(path: "Link"), withDestinationURL: outside.deletingLastPathComponent())
    try fs.createSymbolicLink(at: root.appending(path: "Link.jpg"), withDestinationURL: outside)

    let store = XMPStore(directory: base.appending(path: "Journal"))
    let sideA = a.deletingPathExtension().appendingPathExtension("XMP")
    let sideB = b.appendingPathExtension("xmp")
    _ = try store.apply([XMPEdit(url: sideA, expected: XMPState(), rating: 3, label: "Red")])
    let previous = try Data(contentsOf: sideA)
    func scan(_ expected: [URL]) throws -> [Source] {
        let list = try Source.list(root)
        try check(
            list.count == expected.count && Set(list.map { $0.url.path }) == Set(expected.map(\.path)),
            "Unexpected scan results " + list.map { $0.url.path }.joined(separator: ", "))
        try check(Set(list.map(\.id)).count == list.count, "Duplicate photo ID")
        try check(list.allSatisfy { $0.issue == nil }, "Name conflict across separate folders")
        return list
    }
    let expected = [a, b, top, ordinary, rawA, rawB]
    let list = try scan(expected)
    try check(list.contains { $0.relativeName == "LR/Day 2/Portrait.jpeg" }, "Missing subfolder in photo name")
    let insidePreview = try Source.list(root.appending(path: "Camera-A/Catalog Smart Previews.LRDATA/02"))
    try check(insidePreview.isEmpty, "Smart preview inside a directly opened package")
    for (url, sidecar) in [
        (a, sideA), (b, sideB), (rawA, rawA.deletingPathExtension().appendingPathExtension("xmp")),
        (rawB, rawB.deletingPathExtension().appendingPathExtension("xmp")),
    ] {
        try check(
            list.first(where: { $0.url.path == url.path })?.sidecar.path == sidecar.path,
            "Sidecar assignment for " + url.path)
    }
    do {
        _ = try Source.list(root, cancelled: { true })
        throw GalleryError.message("Subfolders – Cancellation ignored")
    } catch is CancellationError {}
    let restricted = root.appending(path: "Restricted")
    try fs.createDirectory(at: restricted, withIntermediateDirectories: true)
    do {
        defer { try? fs.setAttributes([.posixPermissions: 0o700], ofItemAtPath: restricted.path) }
        try fs.setAttributes([.posixPermissions: 0o000], ofItemAtPath: restricted.path)
        if !fs.isReadableFile(atPath: restricted.path) {
            var skipped = [URL]()
            let partial = try Source.list(root, skipped: { skipped.append($0) })
            try check(
                partial.count == expected.count && skipped.map(\.lastPathComponent) == ["Restricted"],
                "Unreadable subfolder blocked the scan or went unreported")
            do {
                _ = try Source.list(restricted)
                throw GalleryError.message("Subfolders – No error for a restricted root folder")
            } catch is CocoaError {}
        }
    }
    let change = try store.apply([XMPEdit(url: sideB, expected: XMPState(), rating: 1)])
    try check(try XMPState.read(sideB).rating == 1, "Camera B lacks a rating")
    try check(try Data(contentsOf: sideA) == previous, "Rating a photo from camera B changed a photo from camera A")
    let added = root.appending(path: "Camera-B/Later/DSC_0001.JPG")
    try create(added, bytes: jpeg)
    let rescanned = try scan(expected + [added])
    try check(Set(list.map(\.id)).isSubset(of: Set(rescanned.map(\.id))), "IDs changed after rescan")
    _ = try store.undo(change)
    try check(!fs.fileExists(atPath: sideB.path), "New rating not undone")
    try check(try Data(contentsOf: sideA) == previous, "Undo affected camera A")
    for (url, bytes) in originals {
        try check(try Data(contentsOf: url) == bytes, "Test file changed " + url.path)
    }
}
