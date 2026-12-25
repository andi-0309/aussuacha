import AppKit
import SwiftUI

struct DisplayMode: Equatable, Codable {
    let automatic: Bool
    let warnings: Bool
    // Snapshot geometry on the main thread. The analysis can finish while a
    // decoder is working, and new measurements must not reuse a provisional EV.
    let regions: [MeteringSubject]

    init(automatic: Bool, warnings: Bool, regions: [MeteringSubject] = []) {
        self.automatic = automatic
        self.warnings = warnings
        self.regions = regions
    }

    func metering(_ shot: Shot) -> DisplayMode {
        let frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        let subjects = (shot.analysis?.regions ?? []).map(MeteringSubject.init).filter {
            $0.face || $0.rect != frame
        }
        return DisplayMode(automatic: automatic, warnings: warnings, regions: subjects)
    }

    func markingHighlights(_ enabled: Bool) -> DisplayMode {
        DisplayMode(automatic: automatic, warnings: enabled, regions: regions)
    }

    fileprivate var cacheKey: String {
        var key = "\(automatic)-\(warnings)"
        for region in regions {
            let r = region.rect
            key += "|\(region.face):\(r.origin.x),\(r.origin.y),\(r.size.width),\(r.size.height)"
        }
        return key
    }
}

/// A single, immutable result ties the readout and the mask to the same image.
/// Native pixels stay in memory. Only the fitted pair may enter the disk cache.
final class DisplayFrame {
    let image: CGImage
    let original: CGImage
    let exposure: PreviewExposure
    let noise: NoiseMeasurement?
    let raw: Bool
    let native: Bool
    private let recoveryMap: RAWHighlights?
    let mode: DisplayMode

    init(_ input: CGImage, mode: DisplayMode, fullSize: Bool, url: URL? = nil,
         probe: (URL) -> RAWHighlights? = RAWHighlights.probe) {
        self.mode = mode
        self.original = input
        let isRAW = url.map(Imaging.isRAW) ?? false
        raw = isRAW
        let meter = PreviewExposure.measure(input, raw: isRAW, regions: mode.regions)
        if fullSize, isRAW, let url {
            let ev = mode.automatic ? meter.ev : 0
            let developed = ev == 0 ? input : Imaging.developedRAW(url, ev: ev)
            if let developed, developed.width == input.width, developed.height == input.height {
                let map: RAWHighlights? = meter.clippedFraction > 0 ? probe(url) : .clear
                recoveryMap = map
                image = mode.warnings ? map?.marking(developed) ?? developed : developed
                var reading = meter
                reading.recoveryRisk = map?.fraction
                exposure = reading
                noise = NoiseMeasurement.measure(developed)
                native = true
                return
            }
        }
        native = false
        recoveryMap = nil
        exposure = meter
        let rendered = meter.render(input, automatic: mode.automatic, warnings: mode.warnings, raw: isRAW)
        image = rendered
        if !fullSize {
            noise = nil
        } else if mode.warnings && !isRAW {
            // Apply the same correction to clean patches. Never measure the mask.
            noise = NoiseMeasurement.measure(input, correction: mode.automatic ? meter : nil, raw: isRAW)
        } else {
            noise = NoiseMeasurement.measure(rendered)
        }
    }
    /// Reuse the recovery probe, native development and noise reading for J.
    init?(marking plain: DisplayFrame) {
        guard plain.native, !plain.mode.warnings else { return nil }
        mode = plain.mode.markingHighlights(true)
        recoveryMap = plain.recoveryMap
        image = plain.recoveryMap?.marking(plain.image) ?? plain.image
        original = plain.original
        exposure = plain.exposure
        raw = true
        native = true
        noise = plain.noise
    }

    // A fitted RAW must have the same development, P3 profile, mask and
    // measurements as its 100% counterpart. Never meter its reduced pixels.
    convenience init?(fitting frame: DisplayFrame, limit: Int = 1600) {
        guard frame.raw, limit > 0 else { return nil }
        func reduce(_ source: CGImage) -> CGImage? {
            let ratio = CGFloat(limit) / CGFloat(max(source.width, source.height))
            guard ratio < 1 else { return source }
            let w = max(1, Int((CGFloat(source.width) * ratio).rounded()))
            let h = max(1, Int((CGFloat(source.height) * ratio).rounded()))
            guard let space = source.colorSpace, space.model == .rgb,
                let context = CGContext(
                    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.interpolationQuality = .medium
            context.setBlendMode(.copy)
            context.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
            return context.makeImage()
        }
        guard let fitted = reduce(frame.image),
            let neutral = frame.original === frame.image ? fitted : reduce(frame.original)
        else { return nil }
        self.init(fit: fitted, original: neutral, exposure: frame.exposure, noise: frame.noise, mode: frame.mode)
    }

    init(fit: CGImage, original: CGImage, exposure: PreviewExposure, noise: NoiseMeasurement?, mode: DisplayMode)
    {
        image = fit
        recoveryMap = nil
        self.original = original
        self.exposure = exposure
        self.noise = noise
        self.mode = mode
        native = false
        raw = true
    }

}

extension PictureCache {
    func frame(_ image: CGImage, source: Source, mode: DisplayMode, fullSize: Bool) -> DisplayFrame {
        let frame = DisplayFrame(image, mode: mode, fullSize: fullSize, url: source.url) { _ in
            self.recoveryMap(source)
        }
        if fullSize && !mode.warnings {
            save(ReviewReading(frame), source.id + ".quality2")
        }
        return frame
    }

    private func displayKey(_ source: Source, _ size: Int, _ mode: DisplayMode) -> NSString {
        "\(source.id)-\(size)-\(mode.cacheKey)" as NSString
    }
    func cachedDisplay(_ source: Source, size: Int, mode: DisplayMode) -> DisplayFrame? {
        (size == 0 ? detailFrames : displayFrames).object(forKey: displayKey(source, size, mode))
    }

    // Keep camera JPEG previews (clock, analysis and failure fallback)
    // separate from reductions of the actual RAW development.
    private func fitKey(_ source: Source, _ mode: DisplayMode) -> NSString {
        "fit-\(displayKey(source, 0, mode))" as NSString
    }

    func cachedFit(_ source: Source, mode: DisplayMode) -> DisplayFrame? {
        displayFrames.object(forKey: fitKey(source, mode))
    }

    private func storeFit(_ frame: DisplayFrame, source: Source) {
        let cached = cachedFit(source, mode: frame.mode)
        // A legacy unmarked preview is useful while loading. Replace it
        // once the native result also has a measured highlight risk.
        guard frame.raw, cached == nil || (cached?.exposure.recoveryRisk == nil && frame.exposure.recoveryRisk != nil),
            let fit = DisplayFrame(fitting: frame)
        else { return }
        cacheFit(fit, source: source)
        if frame.native { remember(fit, for: source) }
    }

    func cacheFit(_ fit: DisplayFrame, source: Source) {
        let planes = fit.image === fit.original ? 1 : 2
        displayFrames.setObject(
            fit, forKey: fitKey(source, fit.mode),
            cost: fit.image.bytesPerRow * fit.image.height * planes)
    }

    func fetchDisplay(
        _ source: Source, size: Int, mode: DisplayMode, priority: Operation.QueuePriority,
        fitOnly: Bool = false, done: @escaping (DisplayFrame?) -> Void
    ) -> Operation? {
        let key = displayKey(source, size, mode)
        // Farther RAW neighbors only occupy a small fitted slot. If they
        // become current while developing, keep their original pixels too.
        let smallOnly = fitOnly && size == 0 && Imaging.isRAW(source.url)
        func ready() -> DisplayFrame? {
            if smallOnly, let fit = self.cachedFit(source, mode: mode) { return fit }
            return self.cachedDisplay(source, size: size, mode: mode)
        }
        if let frame = ready() {
            done(frame)
            return nil
        }
        let op = BlockOperation()
        op.queuePriority = priority
        op.addExecutionBlock { [weak op] in
            guard op?.isCancelled == false else { return }
            // Main and side views may be waiting for the same original on the serial detail queue.
            let output: DisplayFrame? = autoreleasepool {
                if let hit = ready() { return hit }
                if smallOnly, let stored = self.restoreFit(source, mode: mode) { return stored }
                guard let input = self.load(source, size), op?.isCancelled == false else { return nil }
                func save(_ frame: DisplayFrame) {
                    if op?.isCancelled != false || (smallOnly && op?.queuePriority == .veryLow) { return }
                    let extra =
                        frame.original === frame.image || (frame.native && frame.mode.warnings)
                        ? 0 : frame.original.bytesPerRow * frame.original.height
                    let frames = size == 0 ? self.detailFrames : self.displayFrames
                    frames.setObject(
                        frame, forKey: self.displayKey(source, size, frame.mode),
                        cost: frame.image.bytesPerRow * frame.image.height + extra)
                }
                if size == 0, mode.warnings, Imaging.isRAW(source.url) {
                    let normal = mode.markingHighlights(false)
                    let base: DisplayFrame
                    if let hit = self.cachedDisplay(source, size: 0, mode: normal) {
                        base = hit
                    } else {
                        base = self.frame(input, source: source, mode: normal, fullSize: true)
                        save(base)
                    }
                    guard op?.isCancelled == false else { return nil }
                    if let marked = DisplayFrame(marking: base) {
                        save(marked)
                        return marked
                    }
                }
                let frame = self.frame(input, source: source, mode: mode, fullSize: size == 0)
                save(frame)
                return frame
            }
            guard op?.isCancelled == false else { return }
            if !smallOnly { DispatchQueue.main.async { done(output) } }
            if size == 0, let output, output.raw {
                self.storeFit(output, source: source)
            }
            if smallOnly {
                let fit = self.cachedFit(source, mode: mode)
                DispatchQueue.main.async { done(fit) }
            }
        }
        let queue = size == 0 ? detailQueue : size == 1600 ? previewQueue : thumbnailQueue
        // A preloaded frame, the loupe and the face grid can request identical
        // pixels. Coalesce on the main thread, keeping separate cancellation
        // tickets for each consumer. The next reader will hit the frame cache.
        if size == 1600 || size == 0 {
            op.name = key as String
            if let prior = queue.operations.first(where: {
                $0.name == op.name && !$0.isCancelled && !$0.isFinished
            }) {
                if prior.queuePriority.rawValue < priority.rawValue { prior.queuePriority = priority }
                op.addDependency(prior)
            }
        }
        queue.addOperation(op)
        return op
    }
}

struct ExposureNotice: Equatable {
    static let highISO = 3200
    let exposure: PreviewExposure
    let mode: DisplayMode
    let iso: Int?
    var highISO: Bool { (iso ?? 0) >= Self.highISO }
    let noise: NoiseMeasurement?
    var raw = false
    var highlightFraction: Double? { exposure.highlightFraction(raw: raw) }
    var highlightWarning: Bool { (highlightFraction ?? 0) >= (raw ? 0.003 : 0.0001) }
    var clippingText: String {
        guard let value = highlightFraction else { return "RAW highlight check unavailable" }
        return (raw ? "RAW highlight risk " : "Source clipping ") + percent(value)
    }
    var contextWarning: Bool { highISO || exposure.strongCorrection }
    var gain: String {
        String(
            format: exposure.ev == 0 ? "%.1f EV" : "%+.1f EV", locale: Locale(identifier: "en_US_POSIX"),
            exposure.ev)
    }
    var context: String {
        var labels = [String]()
        if highISO, let iso { labels.append("ISO \(iso)") }
        labels.append(mode.automatic ? "Auto " + gain : "Auto off")
        if !mode.automatic && exposure.strongCorrection { labels.append("Suggested " + gain) }
        return labels.joined(separator: " · ")
    }
    func sigma(_ value: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
    func percent(_ value: Double) -> String {
        if value > 0 && value < 0.001 { return "< 0.1%" }
        return String(format: "%.1f%%", locale: Locale(identifier: "en_US_POSIX"), 100 * value)
    }
}

extension ExposureNotice {
    var exposureHelp: String {
        let target = mode.regions.isEmpty ? "Scene" : mode.regions.contains(where: \.face) ? "Face" : "Subject"
        return context + "\n\(target) metering · A toggles auto exposure. Hold V to compare."
            + "\nExposure warning at ±\(sigma(PreviewExposure.warningEV)) EV. ISO warning at \(Self.highISO)."
    }

    var noiseHelp: String {
        guard let noise else { return "Too few flat areas or no full-resolution image available." }
        let detail = "Luminance σ " + sigma(noise.luma) + " · Chroma σ " + sigma(noise.chroma)
        let source = mode.automatic && exposure.ev != 0 ? "After exposure correction" : "Original exposure"
        return detail + "\n\(source) · \(noise.patches) patches at 100%. Warning at σ 5."
    }

    var lightHelp: String {
        if raw {
            return clippingText + " · J\nRed marks areas that may be hard to recover. "
                + "The check looks for flat highlights in a separate RAW rendering at −2 EV. "
                + "Auto exposure does not affect the result."
        }
        return clippingText + " · J\nRed marks saturated channels in the original image, before auto exposure."
    }
}

/// Values belong to the actual frame on screen,
/// including the interval before its full-resolution measurement arrives.
struct CompactExposure: View {
    let model: Session
    let notice: ExposureNotice
    let pending: Bool

    private var amber: Color {
        .theme(NSColor(srgbRed: 0.61, green: 0.31, blue: 0, alpha: 1), .systemYellow)
    }
    private var normal: Color { .fog }
    private var noiseText: String {
        guard let noise = notice.noise else { return pending ? "…" : "–" }
        return "σ " + notice.sigma(max(noise.luma, noise.chroma))
    }
    private var noiseWarning: Bool { notice.noise?.warning == true }
    private func exposureText(short: Bool) -> String {
        if notice.mode.automatic { return (short ? "" : "Auto ") + notice.gain }
        if short { return "Off" }
        return notice.exposure.strongCorrection ? "Off · " + notice.gain : "Auto off"
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(short: false).fixedSize(horizontal: true, vertical: false)
            row(short: true)
        }
        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.82)
        .buttonStyle(.plain)
        .foregroundStyle(normal)
    }

    private func row(short: Bool) -> some View {
        HStack(spacing: short ? 6 : 12) {
            Button {
                model.automaticExposure.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(
                        systemName: notice.exposure.strongCorrection
                            ? "exclamationmark.triangle.fill" : "plusminus.circle")
                    Text(exposureText(short: short))
                }
            }
            .foregroundStyle(notice.exposure.strongCorrection ? amber : normal)
            .help(notice.exposureHelp)
            .accessibilityLabel(notice.exposureHelp)
            HStack(spacing: 4) {
                if noiseWarning { Image(systemName: "exclamationmark.triangle.fill") }
                if !short { Text("Noise").fontWeight(.regular) }
                Text(noiseText)
            }
            .foregroundStyle(noiseWarning ? amber : normal)
            .help(pending && notice.noise == nil ? "Waiting for full resolution" : notice.noiseHelp)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((noiseWarning ? "High noise " : "Noise ") + noiseText)
            Button {
                model.showClipping.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: notice.mode.warnings ? "sun.max.fill" : "sun.max")
                    Text(notice.highlightFraction.map(notice.percent) ?? (pending ? "…" : "–"))
                }
            }
            .foregroundStyle(notice.highlightWarning ? amber : notice.mode.warnings ? .appBlue : normal)
            .help(notice.lightHelp)
            .accessibilityLabel(notice.clippingText)
        }
    }
}

func runExposureNoticeTests(_ directory: URL) throws {
    func report(_ iso: Int?, _ gain: Double, automatic: Bool = true) -> ExposureNotice {
        ExposureNotice(
            exposure: PreviewExposure(ev: gain, clippedFraction: 0.02),
            mode: DisplayMode(automatic: automatic, warnings: false), iso: iso, noise: nil)
    }
    func highlight(_ risk: Double?, automatic: Bool = true, warnings: Bool = false) -> ExposureNotice {
        ExposureNotice(
            exposure: PreviewExposure(ev: 1.2, clippedFraction: 0.06, recoveryRisk: risk),
            mode: DisplayMode(automatic: automatic, warnings: warnings), iso: nil, noise: nil, raw: true)
    }
    guard !highlight(nil).highlightWarning, highlight(nil).highlightFraction == nil,
          !highlight(0.0029).highlightWarning, highlight(0.003).highlightWarning,
          highlight(0.004).clippingText == "RAW highlight risk 0.4%",
          highlight(0.004, automatic: false, warnings: true).clippingText == highlight(0.004).clippingText
    else { throw GalleryError.message("RAW warnings must describe the recovery result.") }
    guard !report(nil, 0).contextWarning, !report(3199, 1.9).contextWarning, report(3200, 0).highISO,
        report(800, 2).contextWarning, report(6400, 2).context.contains("ISO 6400"),
        !report(6400, 1.9).exposure.strongCorrection, report(100, 2).exposureHelp.contains("±2.0 EV"),
        report(nil, 1.5).gain == "+1.5 EV",
        report(nil, 0).context == "Auto 0.0 EV",
        report(nil, -0.9).context == "Auto -0.9 EV", !report(nil, -1.9).contextWarning,
        report(nil, -2).contextWarning, report(nil, 0, automatic: false).context == "Auto off",
        report(nil, -1.9, automatic: false).context == "Auto off",
        report(nil, -2, automatic: false).context == "Auto off · Suggested -2.0 EV",
        report(nil, 1.5, automatic: false).highlightFraction == 0.02,
        report(100, 1.5).highlightFraction == 0.02
    else { throw GalleryError.message("Unexpected exposure or ISO warning.") }
}
