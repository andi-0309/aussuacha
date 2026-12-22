import AppKit
import SwiftUI

struct DisplayMode: Hashable, Codable {
    let automatic: Bool
    let warnings: Bool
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
    let mode: DisplayMode

    init(_ input: CGImage, mode: DisplayMode, fullSize: Bool, url: URL? = nil) {
        self.mode = mode
        self.original = input
        let isRAW = url.map(Imaging.isRAW) ?? false
        raw = isRAW
        let meter = PreviewExposure.measure(input, raw: isRAW)
        if fullSize, isRAW, let url {
            let ev = mode.automatic ? meter.ev : 0
            let developed = ev == 0 ? input : Imaging.developedRAW(url, ev: ev)
            let requested = PreviewExposure(ev: ev, clippedFraction: meter.clippedFraction, addedFraction: 0)
            if let developed,
                let result = requested.developed(input, adjusted: developed, warnings: mode.warnings)
            {
                image = result.0
                exposure =
                    mode.automatic
                    ? result.1
                    : PreviewExposure(
                        ev: meter.ev, clippedFraction: result.1.clippedFraction, addedFraction: 0)
                noise = NoiseMeasurement.measure(developed)
                native = true
                return
            }
        }
        native = false
        exposure = meter
        var measured: NoiseMeasurement?
        image = meter.render(
            input, automatic: mode.automatic, warnings: mode.warnings, raw: isRAW,
            sample: fullSize
                ? { raster, curve in
                    measured = NoiseMeasurement.measure(raster, curve: curve)
                } : nil)
        noise = measured
    }
    /// J only adds colour to the pixels already displayed. In particular it
    /// should never ask the RAW decoder to develop the same file a second time.
    init?(marking plain: DisplayFrame, original: CGImage) {
        guard plain.native, !plain.mode.warnings else { return nil }
        let value = plain.exposure
        let actual = PreviewExposure(
            ev: plain.mode.automatic ? value.ev : 0,
            clippedFraction: value.clippedFraction, addedFraction: value.addedFraction)
        guard let (marked, summary) = actual.developed(original, adjusted: plain.image, warnings: true) else {
            return nil
        }
        mode = DisplayMode(automatic: plain.mode.automatic, warnings: true)
        image = marked
        self.original = original
        exposure = PreviewExposure(
            ev: value.ev, clippedFraction: summary.clippedFraction,
            addedFraction: summary.addedFraction)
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
                let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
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

    init(fit: CGImage, original: CGImage, exposure: PreviewExposure, noise: NoiseMeasurement?, mode: DisplayMode) {
        image = fit
        self.original = original
        self.exposure = exposure
        self.noise = noise
        self.mode = mode
        native = false
        raw = true
    }

}

extension PictureCache {
    private func displayKey(_ source: Source, _ size: Int, _ mode: DisplayMode) -> NSString {
        "\(source.id)-\(size)-\(mode.automatic)-\(mode.warnings)" as NSString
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
        guard frame.raw, cachedFit(source, mode: frame.mode) == nil,
            let fit = DisplayFrame(fitting: frame) else { return }
        cacheFit(fit, source: source)
        if frame.native { remember(fit, for: source) }
    }

    func cacheFit(_ fit: DisplayFrame, source: Source) {
        let planes = fit.image === fit.original ? 1 : 2
        displayFrames.setObject(fit, forKey: fitKey(source, fit.mode),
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
                    let extra = frame.original === frame.image || (frame.native && frame.mode.warnings)
                        ? 0 : frame.original.bytesPerRow * frame.original.height
                    let frames = size == 0 ? self.detailFrames : self.displayFrames
                    frames.setObject(
                        frame, forKey: self.displayKey(source, size, frame.mode),
                        cost: frame.image.bytesPerRow * frame.image.height + extra)
                }
                if size == 0, mode.warnings, Imaging.isRAW(source.url) {
                    let normal = DisplayMode(automatic: mode.automatic, warnings: false)
                    let base: DisplayFrame
                    if let hit = self.cachedDisplay(source, size: 0, mode: normal) {
                        base = hit
                    } else {
                        base = DisplayFrame(input, mode: normal, fullSize: true, url: source.url)
                        save(base)
                    }
                    guard op?.isCancelled == false else { return nil }
                    if let marked = DisplayFrame(marking: base, original: input) {
                        save(marked)
                        return marked
                    }
                }
                let frame = DisplayFrame(input, mode: mode, fullSize: size == 0, url: source.url)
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
            if let prior = queue.operations.first(where: { $0.name == op.name && !$0.isCancelled && !$0.isFinished }) {
                if prior.queuePriority.rawValue < priority.rawValue { prior.queuePriority = priority }
                op.addDependency(prior)
            }
        }
        queue.addOperation(op)
        return op
    }
}

struct ExposureNotice {
    static let highISO = 3200
    let exposure: PreviewExposure
    let mode: DisplayMode
    let iso: Int?
    var highISO: Bool { (iso ?? 0) >= Self.highISO }
    let noise: NoiseMeasurement?
    var raw = false
    var showHighlights: Bool { mode.warnings || (raw ? clipped >= 0.003 : clipped > 0) }
    var highlightHelp: String {
        let condition =
            raw
            ? "Fast weiße Stellen mit mindestens zwei gesättigten Kanälen. Hinweis ab 0,3 % der Bildfläche."
            : "Mindestens ein Farbkanal ist gesättigt."
        return "Lichterwarnung · J\n" + condition
            + "\nRot vor der Korrektur, Orange zusätzlich durch die Automatik. Gemessen in der Vorschau. Im RAW kann mehr Zeichnung vorhanden sein."
    }
    var clippingText: String {
        if mode.automatic && exposure.ev < 0 {
            let before = percent(exposure.clippedFraction)
            if let remaining = exposure.remainingFraction {
                return "Clipping " + before + " → " + percent(remaining)
            }
            return "Clipping vorher " + before
        }
        return "Clipping " + percent(clipped)
    }
    var contextWarning: Bool { highISO || exposure.strongCorrection }
    var added: Double { mode.automatic ? exposure.addedFraction : 0 }
    var clipped: Double { exposure.clippedFraction + added }
    var gain: String {
        String(
            format: exposure.ev == 0 ? "%.1f EV" : "%+.1f EV", locale: Locale(identifier: "de_DE"), exposure.ev)
    }
    var context: String {
        var labels = [String]()
        if highISO, let iso { labels.append("ISO \(iso)") }
        labels.append(mode.automatic ? "Auto " + gain : "Auto aus")
        if !mode.automatic && exposure.strongCorrection { labels.append("Vorschlag " + gain) }
        return labels.joined(separator: " · ")
    }
    func sigma(_ value: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "de_DE"), value)
    }
    func percent(_ value: Double) -> String {
        if value > 0 && value < 0.001 { return "< 0,1 %" }
        return String(format: "%.1f %%", locale: Locale(identifier: "de_DE"), 100 * value)
    }
}

extension ExposureNotice {
    var noiseHelp: String {
        guard let noise else { return "Zu wenige gleichmäßige Bereiche oder keine volle Auflösung verfügbar." }
        let detail = "Helligkeit σ " + sigma(noise.luma) + " · Farbe σ " + sigma(noise.chroma)
        return detail + "\nGemessen in \(noise.patches) Bereichen bei 100 %. Warnung ab σ 5."
    }

    var lightHelp: String {
        let detail = "Vorher " + percent(exposure.clippedFraction) + " · Zusätzlich " + percent(added)
        return clippingText + " · " + detail + "\n" + highlightHelp
    }
}

/// One row for both locations. Values belong to the actual frame on screen,
/// including the interval before its full-resolution measurement arrives.
struct CompactExposure: View {
    let model: Session
    let notice: ExposureNotice
    let pending: Bool
    var floating = false

    private var amber: Color {
        floating ? Color(red: 1, green: 0.82, blue: 0.32)
            : .theme(NSColor(srgbRed: 0.61, green: 0.31, blue: 0, alpha: 1), .systemYellow)
    }
    private var normal: Color { floating ? .white : .primary }
    private var noiseText: String {
        guard let noise = notice.noise else { return pending ? "…" : "–" }
        return "σ " + notice.sigma(max(noise.luma, noise.chroma))
    }
    private var noiseWarning: Bool { notice.noise?.warning == true }
    private var exposureText: String {
        if notice.mode.automatic { return notice.gain }
        return notice.exposure.strongCorrection ? "Aus · " + notice.gain : "Auto aus"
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
            if floating && notice.highISO, let iso = notice.iso {
                Text("ISO \(iso)").foregroundStyle(amber)
            }
            Button { model.automaticExposure.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: notice.exposure.strongCorrection ? "exclamationmark.triangle.fill" : "plusminus.circle")
                    Text(short && !notice.mode.automatic ? "Aus" : exposureText)
                }
            }
            .foregroundStyle(notice.exposure.strongCorrection ? amber : normal)
            .help(notice.context + "\nAutomatische Belichtung · A. Warnung ab ±1,5 EV und ISO 3200.")
            .accessibilityLabel(notice.context)
            HStack(spacing: 4) {
                if noiseWarning { Image(systemName: "exclamationmark.triangle.fill") }
                if !short { Text("Rauschen").fontWeight(.regular) }
                Text(noiseText)
            }
            .foregroundStyle(noiseWarning ? amber : normal)
            .help(pending && notice.noise == nil ? "Warte auf volle Auflösung" : notice.noiseHelp)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((noiseWarning ? "Starkes Rauschen " : "Rauschen ") + noiseText)
            if !floating || notice.showHighlights {
                Button { model.showClipping.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: notice.mode.warnings ? "sun.max.fill" : "sun.max")
                        Text(notice.percent(notice.clipped))
                    }
                }
                .foregroundStyle(notice.showHighlights ? amber : normal)
                .help(notice.lightHelp)
                .accessibilityLabel(notice.clippingText)
            }
        }
    }
}

func runExposureNoticeTests(_ directory: URL) throws {
    func report(_ iso: Int?, _ gain: Double, automatic: Bool = true) -> ExposureNotice {
        ExposureNotice(
            exposure: PreviewExposure(ev: gain, clippedFraction: 0.02, addedFraction: 0.04),
            mode: DisplayMode(automatic: automatic, warnings: false), iso: iso, noise: nil)
    }
    func highlight(_ amount: Double, raw: Bool = true, warnings: Bool = false) -> Bool {
        ExposureNotice(
            exposure: PreviewExposure(ev: 0, clippedFraction: amount, addedFraction: 0),
            mode: DisplayMode(automatic: false, warnings: warnings), iso: nil, noise: nil, raw: raw
        ).showHighlights
    }
    let recovered = ExposureNotice(
        exposure: PreviewExposure(ev: -0.9, clippedFraction: 0.027, addedFraction: 0, remainingFraction: 0.004),
        mode: DisplayMode(automatic: true, warnings: false), iso: nil, noise: nil, raw: true)
    guard recovered.showHighlights, recovered.clippingText == "Clipping 2,7 % → 0,4 %"
    else { throw GalleryError.message("Lichter vor und nach der Korrektur verwechselt.") }
    guard !highlight(0.0029), highlight(0.003), highlight(0, warnings: true), highlight(0.0001, raw: false)
    else { throw GalleryError.message("Flächenschwelle der RAW-Warnung stimmt nicht.") }
    guard !report(nil, 0).contextWarning, !report(3199, 1.4).contextWarning, report(3200, 0).highISO,
        report(800, 1.5).contextWarning, report(6400, 2).context.contains("ISO 6400"),
        report(nil, 1.5).gain == "+1,5 EV",
        report(nil, 0).context == "Auto 0,0 EV",
        report(nil, -0.9).context == "Auto -0,9 EV", !report(nil, -1.4).contextWarning,
        report(nil, -1.5).contextWarning, report(nil, 0, automatic: false).context == "Auto aus",
        report(nil, -1.5, automatic: false).context == "Auto aus · Vorschlag -1,5 EV",
        report(nil, 1.5, automatic: false).clipped == 0.02,
        abs(report(100, 1.5).clipped - 0.06) < 0.0001
    else { throw GalleryError.message("Belichtungs- und ISO-Hinweise stimmen nicht.") }
}
