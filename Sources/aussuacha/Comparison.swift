import AppKit
import Observation

/// A temporary read-only display shared by the loupe and the face panel.
/// It never acquires the main viewer's display ticket or marks a photo seen.
@Observable final class ComparisonPreview {
    let source: Shot
    let shot: Shot
    let alignment: FaceAlignment
    private(set) var frame: DisplayFrame?
    private(set) var failed = false
    var displayed: Shot? { frame == nil ? nil : shot }
    var visibleAlignment: FaceAlignment? { frame == nil ? nil : alignment }
    func image(original: Bool) -> CGImage? { original ? frame?.original : frame?.image }

    @ObservationIgnored private var operations = [Operation]()
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var full = false

    init(source: Shot, shot: Shot) {
        self.source = source
        self.shot = shot
        alignment = FaceAlignment(reference: source.faceRegions, candidate: shot.faceRegions)
    }

    func load(cache: PictureCache, mode: DisplayMode, requireNative: Bool) {
        let input = shot.source
        let target = mode.metering(shot)
        if let native = cache.cachedDisplay(input, size: 0, mode: target) {
            frame = native
            return
        }
        // Keep the original visible during loading. Only a fitted comparison
        // may show a smaller image before the full resolution arrives.
        if !requireNative {
            let fit: (DisplayFrame?) -> Void = { [weak self] value in
                guard let self, let value, !self.cancelled, !self.full else { return }
                self.frame = value
                self.failed = false
            }
            if Imaging.isRAW(input.url) {
                track(cache.fetchStoredFit(input, mode: target, priority: .veryHigh, done: fit))
            } else {
                track(cache.fetchDisplay(input, size: 1600, mode: target, priority: .veryHigh, done: fit))
            }
        }
        track(cache.fetchDisplay(input, size: 0, mode: target, priority: .veryHigh) { [weak self] value in
            guard let self, !self.cancelled else { return }
            if let value {
                self.full = true
                self.frame = value
            } else if self.frame == nil && !requireNative && Imaging.isRAW(input.url) {
                // Match the normal loupe's last-resort camera preview for an
                // unsupported RAW. Never pass it off as a native zoom crop.
                self.track(cache.fetchDisplay(input, size: 1600, mode: target, priority: .veryHigh) { [weak self] fallback in
                    guard let self, !self.cancelled, self.frame == nil else { return }
                    self.frame = fallback
                    self.failed = fallback == nil
                })
            } else if self.frame == nil {
                self.failed = true
            }
        })
    }

    private func track(_ operation: Operation?) {
        if let operation { operations.append(operation) }
    }

    func cancel() {
        cancelled = true
        for operation in operations { operation.cancel() }
        operations.removeAll()
    }
}

extension Session {
    func beginComparison() {
        guard comparison == nil, !busy, panel == nil, let current = selected, displayID == current.id else { return }
        guard let candidate = comparisonAlternative(for: current), candidate !== current else {
            notify("No other photo in this series matches the filters")
            return
        }
        let preview = ComparisonPreview(source: current, shot: candidate)
        comparison = preview
        let mode = DisplayMode(automatic: automaticExposure, warnings: showClipping)
        let native = zoom > 0 || (inspector && !photoOnly && (sideCenter != nil || !current.hasFaces))
        preview.load(cache: cache, mode: mode, requireNative: native)
    }

    func endComparison() {
        guard let current = comparison else { return }
        current.cancel()
        comparisonKey = nil
        comparison = nil
    }
}

/// Pair nearby detections one-to-one by position and apparent size, without
/// inferring anyone's identity. Missing detections leave their tile in place.
struct FaceAlignment {
    let reference: [Region]
    let candidate: [Region]
    let indices: [Int?]

    init(reference: [Region], candidate: [Region]) {
        self.reference = reference
        self.candidate = candidate
        var pairs: [(a: Int, b: Int, cost: CGFloat)] = []
        for (i, face) in reference.enumerated() {
            let a = face.rect
            guard !a.isEmpty else { continue }
            for (j, other) in candidate.enumerated() {
                let b = other.rect
                guard !b.isEmpty else { continue }
                let ratio = sqrt(b.width * b.height / (a.width * a.height))
                guard (0.50...2).contains(ratio) else { continue }
                let dx = (a.midX - b.midX) / max(0.055, a.width, b.width)
                let dy = (a.midY - b.midY) / max(0.055, a.height, b.height)
                let cost = hypot(dx, dy) + 0.6 * abs(log(ratio))
                guard cost <= 1.65, hypot(a.midX - b.midX, a.midY - b.midY) <= 0.24 else { continue }
                pairs.append((i, j, cost))
            }
        }
        var result = [Int?](repeating: nil, count: reference.count)
        var used = Set<Int>()
        for pair in pairs.sorted(by: { $0.cost < $1.cost }) where result[pair.a] == nil {
            if used.insert(pair.b).inserted { result[pair.a] = pair.b }
        }
        indices = result
    }

    // Translate a zoom or pan anchor relative to the nearest face. Preserve
    // actual pixel zoom and a manual crop that lies away from any face.
    func aligned(_ point: CGPoint) -> CGPoint {
        var closest: CGFloat = 1.15
        var anchor: Int?
        for (i, face) in reference.enumerated() {
            let r = face.rect
            guard !r.isEmpty else { continue }
            let distance = hypot((point.x - r.midX) / r.width, (point.y - r.midY) / r.height)
            if distance < closest {
                closest = distance
                anchor = i
            }
        }
        guard let i = anchor, let j = indices[i] else { return point }
        let a = reference[i].rect
        let b = candidate[j].rect
        return CGPoint(
            x: min(1, max(0, b.midX + (point.x - a.midX) * b.width / a.width)),
            y: min(1, max(0, b.midY + (point.y - a.midY) * b.height / a.height)))
    }
}

func runComparisonTests(_ directory: URL) throws {
    func check(_ ok: Bool, _ why: String) throws {
        if !ok { throw GalleryError.message("Comparison – " + why) }
    }
    func face(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat) -> Region {
        Region(rect: CGRect(x: x, y: y, width: size, height: size), face: true, sharpness: 0.6, eyes: "", hint: "")
    }
    let left = face(0.20, 0.2, 0.10)
    let right = face(0.65, 0.3, 0.10)
    let shifted = face(0.225, 0.24, 0.12)
    let next = face(0.68, 0.32, 0.09)
    let pair = FaceAlignment(reference: [left, right], candidate: [next, shifted])
    let point = CGPoint(x: 0.24, y: 0.22)
    let mapped = pair.aligned(point)
    try check(pair.indices == [1, 0] && abs(mapped.x - 0.273) < 0.0001 && abs(mapped.y - 0.264) < 0.0001,
              "Swapped detections or panned detail mapped to the wrong face")
    let corner = CGPoint(x: 0.1, y: 0.8)
    let missing = FaceAlignment(reference: [left, right], candidate: [next])
    try check(missing.indices == [nil, 0] && missing.aligned(point) == point && pair.aligned(corner) == corner,
              "Missing face moved an unrelated crop")
    let area = CGSize(width: 1150, height: 700)
    let single = FaceGridLayout(width: 300, height: 640, count: 2)
    let group = FaceGridLayout(width: 440, height: 640, count: 4)
    try check(single.columns == 1 && group.columns == 2 && group.cell.height * 2 + 1 <= 640,
              "Face tiles did not adapt to the available space")
    let tile = CGSize(width: 350, height: 440)
    let tiny = CGRect(x: 0.5, y: 0.3, width: 0.02, height: 0.03)
    let crop = FaceGridLayout.cropWidth(tiny, bounds: CGSize(width: 6000, height: 4000), tile: tile,
                                        originalWidth: 6000, displayScale: 2)
    let fit = FaceGridLayout.cropWidth(tiny, bounds: CGSize(width: 1500, height: 1000), tile: tile,
                                       originalWidth: 6000, displayScale: 2)
    try check(crop == 350 && fit * 4 == crop, "Tiny faces were enlarged beyond 2x or shifted on upgrade")
    let geometry = DetailGeometry(area: area, pixels: CGSize(width: 6000, height: 4000), scale: 2,
                                  zoom: 1, center: mapped, showsNavigator: false)
    try check(geometry.map.isEmpty && geometry.picture.width == 3000, "Photo-only zoom lost its native scale")

    let suite = "de.aussuacha.test." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let session = Session(
        paths: Paths(support: directory.appending(path: "Data"), cache: directory.appending(path: "Cache")),
        prefs: prefs)
    defer {
        session.endComparison()
        session.stop()
        session.cache.previewQueue.waitUntilAllOperationsAreFinished()
        session.cache.detailQueue.waitUntilAllOperationsAreFinished()
        prefs.removePersistentDomain(forName: suite)
    }
    func shot(_ id: String, _ faces: [Region], score: Double) -> Shot {
        let url = directory.appending(path: id + ".jpg")
        let source = Source(root: directory, url: url, sidecar: url.appendingPathExtension("xmp"),
                            id: id, stamp: "", issue: nil)
        let info = CameraInfo(model: "", width: 4000, height: 4000, details: "")
        let analysis = Analysis(regions: faces, score: score, features: [], hints: [], uncertain: false)
        let value = Shot(Record(source: source, info: info, xmp: XMPState(), analysis: analysis, issue: nil))
        value.series = "burst"
        return value
    }
    let a = shot("source", [left, right], score: 0.5)
    let b = shot("alternative", [next, shifted], score: 0.9)
    let portrait = shot("portrait", [left], score: 0.5)
    let crowd = shot("crowd", [left, right, shifted, next], score: 0.5)
    try check(Closeups.idealWidth(for: portrait, area: area) < Closeups.idealWidth(for: crowd, area: area),
              "Automatic pane width ignored group size")
    let context = CGContext(data: nil, width: 160, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(gray: 0.5, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
    let pixels = context.makeImage()!
    session.cache.memory.setObject(pixels, forKey: "\(b.id)-0" as NSString)
    session.shots = [a, b]
    session.groups = ["burst": [a, b]]
    session.visible = [a, b]
    session.selected = a
    session.zoom = 1
    session.center = point
    session.beginComparison()
    try check(session.comparison == nil, "Preview began before the selected image appeared")
    session.didDisplay(a)
    let token = session.displayToken
    session.beginComparison()
    let limit = Date().addingTimeInterval(6)
    while session.comparison?.displayed == nil && Date() < limit {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    try check(session.comparison?.displayed === b && session.comparison?.frame?.original === pixels
              && session.comparison?.frame?.mode == DisplayMode(automatic: true, warnings: false).metering(b),
              "The native comparison frame did not use its own exposure")
    session.rate(2)
    session.color(3)
    session.skip()
    try check(!session.busy && !a.skipped && !b.skipped && session.selected === a
              && a.xmp.rating == nil && b.xmp.label == nil, "An edit escaped a held comparison")
    session.comparisonKey = 8
    session.endComparison()
    try check(session.comparison == nil && session.comparisonKey == nil && session.selected === a
              && session.center == point && session.zoom == 1 && session.displayID == a.id
              && session.displayToken == token && session.notes.seen == [a.id] && !b.seen
              && session.history.isEmpty && session.marked.isEmpty, "A comparison changed review state")
    session.beginComparison()
    try check(session.comparison?.displayed === b, "Cached alternative was not immediately available")
    session.query.stars = [1]
    try check(session.comparison == nil, "Changing the filter did not cancel the comparison")
    session.beginComparison()
    try check(session.comparison == nil, "Compared a hidden photo")
}
