import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A single, replaceable, reduced RAW development per source version. Keep
/// both views, their settings and their readings together in an atomic file.
/// Camera JPEGs are separate and must never satisfy this lookup.
struct RAWPreview: Codable {
    // Keep the existing filename to replace old previews without doubling disk
    // usage. A missing or mismatched format invalidates the exposure and noise.
    private static let currentVersion = 3
    let version: Int
    // The old neutral render is still useful during a full-resolution upgrade.
    // Marked v2 previews contain the retired two-color warning.
    var isCurrent: Bool { version == Self.currentVersion }
    var usable: Bool { isCurrent || (version == 2 && !mode.warnings) }
    let mode: DisplayMode
    let exposure: PreviewExposure
    let noise: NoiseMeasurement?
    let picture: Data
    let neutral: Data?

    init?(_ fit: DisplayFrame) {
        func encode(_ image: CGImage) -> Data? {
            guard max(image.width, image.height) <= 1600 else { return nil }
            let data = NSMutableData()
            guard let sink = CGImageDestinationCreateWithData(
                data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(sink, image, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
            return CGImageDestinationFinalize(sink) ? data as Data : nil
        }
        guard fit.raw, let picture = encode(fit.image) else { return nil }
        if fit.image === fit.original {
            self.neutral = nil
        } else {
            guard let neutral = encode(fit.original) else { return nil }
            self.neutral = neutral
        }
        self.picture = picture
        version = Self.currentVersion
        mode = fit.mode
        exposure = fit.exposure
        noise = fit.noise
    }

    func decoded() -> (CGImage, CGImage)? {
        func decode(_ data: Data) -> CGImage? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let w = props[kCGImagePropertyPixelWidth] as? Int, (1...1600).contains(w),
                let h = props[kCGImagePropertyPixelHeight] as? Int, (1...1600).contains(h)
            else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        guard usable, let image = decode(picture) else { return nil }
        if let neutral {
            guard let original = decode(neutral), image.width == original.width, image.height == original.height
            else { return nil }
            return (image, original)
        }
        guard !mode.warnings || exposure.recoveryRisk == 0,
              !mode.automatic || exposure.ev == 0 else { return nil }
        return (image, image)
    }
}

extension DisplayFrame {
    convenience init?(stored: RAWPreview) {
        guard let (image, original) = stored.decoded() else { return nil }
        self.init(fit: image, original: original, exposure: stored.exposure, noise: stored.noise, mode: stored.mode)
    }
}

extension PictureCache {
    private func previewName(_ source: Source) -> String { source.id + ".rawfit1" }

    func remember(_ fit: DisplayFrame, for source: Source) {
        guard let entry = RAWPreview(fit) else { return }
        save(entry, previewName(source))
    }

    // Only call on a worker queue. A missed or corrupt entry is disposable.
    func restoreFit(_ source: Source, mode: DisplayMode) -> DisplayFrame? {
        if let hit = cachedFit(source, mode: mode) { return hit }
        guard let stored: RAWPreview = read(previewName(source)), stored.mode == mode,
            let result = DisplayFrame(stored: stored) else { return nil }
        cacheFit(result, source: source)
        return result
    }

    func fetchStoredFit(_ source: Source, mode: DisplayMode, priority: Operation.QueuePriority,
                        done: @escaping (DisplayFrame) -> Void) -> Operation? {
        if let fit = cachedFit(source, mode: mode) {
            done(fit)
            return nil
        }
        let op = BlockOperation()
        op.queuePriority = priority
        op.addExecutionBlock { [weak op] in
            guard op?.isCancelled == false, let fit = self.restoreFit(source, mode: mode),
                op?.isCancelled == false else { return }
            DispatchQueue.main.async { done(fit) }
        }
        previewQueue.addOperation(op)
        return op
    }
}
