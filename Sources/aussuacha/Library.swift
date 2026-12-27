import AppKit
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum WallTime {
    static func format(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = pattern
        f.isLenient = false
        return f
    }
    static let day = format("yyyy-MM-dd")
    static let time = format("HH:mm:ss")
    static let stamp = format("yyyy-MM-dd HH:mm:ss")
    static func offset(original: Date, day: String, time: String) -> Int? {
        let t = time.trimmingCharacters(in: .whitespaces)
        let normalized =
            t.count == 6 && t.allSatisfy(\.isNumber)
            ? "\(t.prefix(2)):\(t.dropFirst(2).prefix(2)):\(t.suffix(2))" : t
        let date = "\(day) \(normalized)"
        guard let target = stamp.date(from: date), stamp.string(from: target) == date else { return nil }
        return Int(target.timeIntervalSince(original).rounded())
    }
    static func delta(_ seconds: Int) -> String {
        let n = abs(seconds)
        let sign = seconds < 0 ? "−" : "+"
        let h = n >= 3600 ? "\(n / 3600) h " : ""
        return "\(sign)\(h)\(n / 60 % 60) min \(n % 60) s"
    }
}

struct Paths {
    let support: URL
    let cache: URL
    static let standard = Paths(
        // Keep the original data locations and bundle identifier across the rename.
        support: URL.applicationSupportDirectory.appending(path: "Lichtwahl"),
        cache: URL.cachesDirectory.appending(path: "de.lichtwahl.local/v2"))
    func ensure() throws {
        for dir in [support, cache] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
    static func key(_ string: String) -> String {
        // Keep existing cache and review IDs without formatting 32 strings per photo.
        let digits = Array("0123456789abcdef".utf8)
        var bytes = [UInt8]()
        bytes.reserveCapacity(SHA256.Digest.byteCount * 2)
        for byte in SHA256.hash(data: Data(string.utf8)) {
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 15)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
enum GalleryError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let s) = self { return s }
        return nil
    }
}

struct Source: Identifiable {
    static let extensions = Set(["jpeg", "jpg", "nef", "raf", "cr2", "cr3", "arw", "dng", "heic", "tiff", "tif"])
    let root: URL
    let url: URL
    let sidecar: URL
    let id: String
    let stamp: String
    let issue: String?
    var name: String { url.lastPathComponent }
    var relativeName: String {
        url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
    }
    static func version(_ url: URL) throws -> String {
        let values = try url.resourceValues(forKeys: [
            .fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize,
            let modified = values.contentModificationDate
        else { throw GalleryError.message("Not a regular image file.") }
        return "\(size)@\(modified.timeIntervalSinceReferenceDate.bitPattern)"
    }
    func validate() throws {
        let fresh = URL(fileURLWithPath: url.path)
        guard fresh.resolvingSymlinksInPath().path == fresh.path, try Self.version(fresh) == stamp else {
            throw GalleryError.message("\(name) changed outside the app. Press ⌘R to rescan the folder.")
        }
    }
    // Smart previews can themselves be valid DNG files. Prune Lightroom
    // stores before listing their contents, even if Finder sees plain folders.
    private static let lightroomStores: Set<String> = [
        "lrdata", "lrcat-data", "lrlibrary", "lrprev", "lrpreviews", "lrcat",
    ]

    private static func isStore(_ name: String) -> Bool {
        lightroomStores.contains((name as NSString).pathExtension.lowercased())
    }

    static func list(_ folder: URL, skipped: (URL) -> Void = { _ in }, cancelled: () -> Bool = { false }) throws
        -> [Source]
    {
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard !root.pathComponents.contains(where: isStore) else { return [] }
        var pending = [root]
        var result: [Source] = []
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
        ]
        while let directory = pending.popLast() {
            if cancelled() { throw CancellationError() }
            try autoreleasepool {
                let entries: [URL]
                do {
                    entries = try FileManager.default.contentsOfDirectory(
                        at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
                } catch {
                    if directory == root { throw error }
                    skipped(directory)
                    return
                }
                // Foundation may enumerate /var as /private/var. Preserve
                // the same root spelling for IDs, relative paths and XMP.
                let normalize = entries.first.map { $0.deletingLastPathComponent().path != directory.path } ?? false
                var files: [URL] = []
                for entry in entries {
                    if cancelled() { throw CancellationError() }
                    if isStore(entry.lastPathComponent) { continue }
                    do {
                        let flags = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                        if flags.isDirectory == true {
                            guard flags.isSymbolicLink != true,
                                try entry.resourceValues(forKeys: [.isPackageKey]).isPackage != true
                            else { continue }
                            pending.append(normalize ? entry.standardizedFileURL : entry)
                        } else if flags.isSymbolicLink != true || entry.pathExtension.lowercased() == "xmp" {
                            // Linked sidecars must remain visible to the reader, which rejects them.
                            // The root is already standardized. Keep the directory entry
                            // so the version check can use the prefetched file attributes.
                            files.append(normalize ? entry.standardizedFileURL : entry)
                        }
                    } catch {
                        skipped(entry)
                        // Never treat an unreadable sidecar as absent.
                        if entry.pathExtension.lowercased() == "xmp" {
                            files.append(normalize ? entry.standardizedFileURL : entry)
                        }
                    }
                }
                result.append(contentsOf: sources(in: files, root: root))
            }
        }
        // Extract each URL's filename once, preserving filenameOrder's path tie-break.
        return result.map { (source: $0, name: $0.name) }.sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.source.url.path < b.source.url.path : order == .orderedAscending
        }.map(\.source)
    }

    static func filenameOrder(_ a: Source, _ b: Source) -> Bool {
        let order = a.name.localizedStandardCompare(b.name)
        return order == .orderedSame ? a.url.path < b.url.path : order == .orderedAscending
    }

    // Only siblings in this one directory can compete for the same sidecar.
    private static func sources(in files: [URL], root: URL) -> [Source] {
        let pics = files.filter { extensions.contains($0.pathExtension.lowercased()) }
        let byName = Dictionary(grouping: files.filter { $0.pathExtension.lowercased() == "xmp" }) {
            $0.lastPathComponent.lowercased()
        }
        let stems = Dictionary(grouping: pics) { $0.deletingPathExtension().lastPathComponent.lowercased() }
        var result: [Source] = []
        for url in pics {
            let stem = url.deletingPathExtension()
            let siblings = stems[stem.lastPathComponent.lowercased()] ?? []
            let raw = siblings.filter {
                !["jpg", "jpeg", "heic", "tif", "tiff"].contains($0.pathExtension.lowercased())
            }
            // A JPEG must not silently donate its decisions to a RAW added later.
            let rendered = !raw.contains(url)
            let paired = siblings.count > 1 && rendered
            let standard = stem.appendingPathExtension("xmp")
            let qualified = url.appendingPathExtension("xmp")
            let proposed = rendered ? qualified : standard
            let exact = byName[standard.lastPathComponent.lowercased()] ?? []
            let long = byName[qualified.lastPathComponent.lowercased()] ?? []
            let candidates = paired ? long : exact + long
            let ambiguous =
                candidates.count > 1 || (raw.count > 1 && raw.contains(url))
                || (paired && raw.isEmpty && byName[(stem.lastPathComponent + ".xmp").lowercased()] != nil)
            guard let stamp = try? version(url) else { continue }
            let id = Paths.key(url.path + "\n" + stamp)
            result.append(
                Source(
                    root: root, url: url, sidecar: candidates.first ?? proposed, id: id, stamp: stamp,
                    issue: ambiguous ? "Ambiguous XMP sidecar. Saving is disabled." : nil))
        }
        let conflicts = Dictionary(grouping: result, by: { $0.sidecar.path.lowercased() })
        return result.map { s in
            (conflicts[s.sidecar.path.lowercased()]?.count ?? 0) > 1
                ? Source(
                    root: root, url: s.url, sidecar: s.sidecar, id: s.id, stamp: s.stamp,
                    issue: "Multiple photos share this XMP sidecar.")
                : s
        }
    }
}

struct Record {
    let source: Source
    let info: CameraInfo
    let xmp: XMPState
    let analysis: Analysis?
    let issue: String?
    var sidecarRevision: String? = nil
    var indexHit = false
}

@Observable final class Shot: Identifiable {
    let source: Source
    var id: String { source.id }
    let name: String
    let info: CameraInfo
    let camera: String
    var xmp: XMPState
    @ObservationIgnored var sidecarRevision: String?
    let issue: String?
    var analysis: Analysis?
    @ObservationIgnored var distances: [String: Double] = [:]
    var unreadable = false
    var series: String
    var prediction: Prediction?
    var decision: LocalRating?
    var skipped = false
    var seen = false
    var date: Date? { xmp.date ?? info.date }
    // A zero in a fresh XMP is often the catalogue default. Only a
    // deliberate local decision excludes it from later batch operations.
    var confirmedZero = false
    var hasRating: Bool {
        if decision != nil { return true }
        guard let rating = xmp.rating else { return false }
        return rating != 0 || confirmedZero
    }
    init(_ record: Record) {
        source = record.source
        name = record.source.relativeName
        info = record.info
        let model = record.info.model.isEmpty ? "Unknown camera" : record.info.model
        camera = model + (record.info.serial.map { " · \($0)" } ?? "")
        xmp = record.xmp
        sidecarRevision = record.sidecarRevision
        analysis = record.analysis
        issue = record.issue
        series = source.id
    }
    var role: String {
        switch xmp.rating {
        case 0: return "No selection"
        case 1: return "Keep"
        case 2: return "Black and white"
        case 3: return "Highlights"
        case -1: return "Rejected"
        case 4, 5: return "\(xmp.rating ?? 0) stars"
        default: return "Unrated"
        }
    }
    var sample: Sample? {
        guard let analysis else { return nil }
        return Sample(
            id: id, folder: source.root.path, series: series,
            features: analysis.features, score: analysis.score,
            bestFaceFocus: analysis.regions.lazy.filter(\.face).map(\.sharpness).max())
    }
}

final class PictureCache {
    let root: URL
    // Reuse image previews and ratings, but recompute landmarks from older releases.
    private let analysisSuffix = ".v4.vision"
    let memory = NSCache<NSString, CGImage>()
    let displayFrames = NSCache<NSString, DisplayFrame>()
    let detailFrames = NSCache<NSString, DisplayFrame>()
    let previewQueue = OperationQueue()
    let thumbnailQueue = OperationQueue()
    let detailQueue = OperationQueue()
    init(_ path: URL) {
        root = path
        // Native originals are shared with DisplayFrame. Keep them separate
        // from the small corrected previews so a single RAW cannot evict them.
        let mib = 1024 * 1024
        let gib = Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
        memory.totalCostLimit = 300 * mib
        displayFrames.totalCostLimit = 176 * mib
        detailFrames.totalCostLimit = (gib >= 24 ? 896 : gib >= 16 ? 608 : 320) * mib
        detailFrames.countLimit = 6
        previewQueue.maxConcurrentOperationCount = 2
        thumbnailQueue.maxConcurrentOperationCount = 3
        detailQueue.maxConcurrentOperationCount = 1
        previewQueue.qualityOfService = .userInitiated
        detailQueue.qualityOfService = .userInitiated
    }
    func record(_ source: Source, indexed: GalleryRow? = nil) -> Record {
        // Re-evaluate the XMP pairing on every listing, independently of
        // the photo. A new RAW can change the matching rules for a JPEG.
        let saved = indexed?.stamp == source.stamp ? indexed : nil
        let revision = XMPState.revision(source.sidecar)
        if let saved, let revision, revision == saved.revision, source.issue == nil,
           source.sidecar.lastPathComponent == saved.sidecar, saved.analysis != nil {
            return Record(source: source, info: saved.info, xmp: saved.state, analysis: saved.analysis,
                          issue: nil, sidecarRevision: revision, indexHit: true)
        }
        let info: CameraInfo =
            saved?.info ?? read(source.id + ".meta")
            ?? {
                let m = Imaging.metadata(source.url)
                save(m, source.id + ".meta")
                return m
            }()
        var analysis: Analysis? = saved?.analysis ?? read(source.id + analysisSuffix)
        // Earlier non-portrait records only describe the sharpest zoom detail.
        // Re-run those analyses once so old folders meter the whole subject too.
        if analysis?.regions.contains(where: { !$0.face && $0.meteringRect == nil }) == true {
            analysis = nil
        }
        analysis?.translateLegacyHints()
        do {
            let state = try XMPState.read(source.sidecar)
            let stable = revision == XMPState.revision(source.sidecar) ? revision : nil
            return Record(source: source, info: info, xmp: state, analysis: analysis,
                          issue: source.issue, sidecarRevision: stable)
        } catch {
            return Record(
                source: source, info: info, xmp: XMPState(), analysis: analysis, issue: error.localizedDescription
            )
        }
    }
    func read<T: Decodable>(_ name: String) -> T? {
        guard let bytes = try? Data(contentsOf: root.appending(path: name)) else { return nil }
        return try? PropertyListDecoder().decode(T.self, from: bytes)
    }
    func save<T: Encodable>(_ item: T, _ name: String) {
        try? PropertyListEncoder().encode(item).write(to: root.appending(path: name), options: .atomic)
    }
    func cached(_ s: Source, _ size: Int) -> CGImage? {
        memory.object(forKey: "\(s.id)-\(size)" as NSString)
    }
    func load(_ s: Source, _ size: Int) -> CGImage? {
        if let cached = cached(s, size) { return cached }
        let key = "\(s.id)-\(size)"
        let file = root.appending(path: key + ".jpg")
        var image: CGImage?
        if size > 0, let data = try? Data(contentsOf: file),
            let src = CGImageSourceCreateWithData(data as CFData, nil)
        {
            image = CGImageSourceCreateImageAtIndex(
                src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        if image == nil {
            image = Imaging.image(s.url, maxSize: size == 0 ? nil : size)
            if let image, size > 0 {
                let data = NSMutableData()
                if let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(
                        dest, image, [kCGImageDestinationLossyCompressionQuality: 0.91] as CFDictionary)
                    if CGImageDestinationFinalize(dest) { try? (data as Data).write(to: file, options: .atomic) }
                }
            }
        }
        if let image {
            memory.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
        }
        return image
    }
    func analyze(_ s: Source) -> Analysis? {
        guard let image = load(s, 1600) else { return nil }
        let result = Imaging.analyze(image, source: s.url)
        guard !result.features.isEmpty else { return nil }
        save(result, s.id + analysisSuffix)
        return result
    }
}
