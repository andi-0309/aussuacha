import CoreImage
import Foundation
import ImageIO
import Vision

struct CameraInfo: Codable {
    var model: String
    var serial: String?
    var date: Date?
    var width, height: Int
    var details: String
}

enum EyeStatus: String {
    case unavailable, uncertain, open, mixed, closed, visibleOpen, visibleClosed

    // Previous caches stored the German descriptions as raw values.
    init(stored: String) {
        switch stored {
        case "", "Keine Augen erkannt": self = .unavailable
        case "Augen unklar": self = .uncertain
        case "Augen wohl offen": self = .open
        case "Ein Auge evtl. geschlossen": self = .mixed
        case "Evtl. geschlossen": self = .closed
        case "Sichtbares Auge wohl offen": self = .visibleOpen
        case "Sichtbares Auge evtl. geschlossen": self = .visibleClosed
        default: self = EyeStatus(rawValue: stored) ?? .uncertain
        }
    }
}

struct Region: Codable {
    // All coordinates normalized, top left origin, EXIF orientation already applied.
    var rect: CGRect
    var face: Bool
    var sharpness: Double
    var eyes, hint: String
    var eyeValue: Double? = nil
    var smile: Double? = nil
    var eyeSharpness: Double? = nil
    // The full salient object, distinct from its high-detail zoom target.
    // Earlier analysis records only contain the latter.
    var meteringRect: CGRect? = nil
    var eyeStatus: EyeStatus { EyeStatus(stored: eyes) }
}

struct Analysis: Codable {
    var regions: [Region]
    var score: Double
    var features: [Double]
    var hints: [String]
    var uncertain: Bool
    var descriptor: [Double] = []
    var content: Data?

    // Reuse cached measurements without recomputing Vision requests or writing to disk.
    private static let legacyHints = [
        "Mögliche Bewegung": "Possible movement",
        "Fokus prüfen": "Check focus",
        "Eher weich": "Slightly soft",
        "Klare Details": "Sharp details",
        "Bildanalyse eingeschränkt": "Limited image analysis",
        "Augen prüfen": "Check eyes",
        "Mögliche Bewegungsunschärfe": "Possible motion blur",
        "Wenig Details am Motiv": "Low subject detail",
        "Motiv scharf": "Subject in focus",
        "Schärfe prüfen": "Check sharpness",
        "Mögliches Gegenlicht": "Possible backlighting",
        "Helle Stellen prüfen": "Check highlights",
        "Dunkle Stellen prüfen": "Check shadows",
        "Augen wohl offen": "Eyes likely open",
        "Mögliches Lächeln": "Possible smile",
        "Motiv prüfen": "Check subject",
        "Motiv hebt sich ab": "Good subject separation",
        "Drittelaufteilung": "Rule of thirds",
        "Zentrale Komposition": "Centered composition",
    ]

    mutating func translateLegacyHints() {
        for i in hints.indices {
            if let text = Self.legacyHints[hints[i]] { hints[i] = text }
        }
        for i in regions.indices {
            if let text = Self.legacyHints[regions[i].hint] { regions[i].hint = text }
        }
    }

    // Compare the color layout and contrast-normalized composition, then
    // incorporate semantic distance where Vision supplied a feature print.
    func distance(to other: Analysis) -> Double {
        guard descriptor.count == other.descriptor.count, !descriptor.isEmpty else { return 1 }
        var delta = 0.0
        for i in descriptor.indices { delta += abs(descriptor[i] - other.descriptor[i]) }
        delta = delta * 1.65 / Double(descriptor.count)
        if let a = content, let b = other.content, a.count == b.count, !a.isEmpty {
            var squared = 0.0
            a.withUnsafeBytes { (x: UnsafeRawBufferPointer) in
                b.withUnsafeBytes { (y: UnsafeRawBufferPointer) in
                    for i in 0..<a.count {
                        let d = Double(x[i]) - Double(y[i])
                        squared += d * d
                    }
                }
            }
            delta = delta * 0.60 + 0.19 * sqrt(squared) / 340
        }
        let faces = regions.first?.face == true ? regions.count : 0
        let others = other.regions.first?.face == true ? other.regions.count : 0
        return min(1, delta + min(0.06, Double(abs(faces - others)) * 0.035))
    }
}

private let frame = CGRect(x: 0, y: 0, width: 1, height: 1)
private func clip(_ x: Double) -> Double { max(0, min(1, x)) }
private func topLeft(_ r: CGRect) -> CGRect {
    CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height).intersection(frame)
}

enum Imaging {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let exifDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        f.isLenient = false
        return f
    }()

    static func metadata(_ url: URL) -> CameraInfo {
        typealias Props = [CFString: Any]
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? Props } ?? [:]
        func sub(_ key: CFString) -> Props { props[key] as? Props ?? [:] }
        func string(_ v: Any?) -> String? {
            guard let s = v as? String ?? (v as? NSNumber)?.stringValue else { return nil }
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            return trimmed.isEmpty ? nil : trimmed
        }
        let exif = sub(kCGImagePropertyExifDictionary)
        let tiff = sub(kCGImagePropertyTIFFDictionary)
        var model = string(tiff[kCGImagePropertyTIFFModel]) ?? ""
        if let make = string(tiff[kCGImagePropertyTIFFMake])?.components(separatedBy: " ").first,
            !model.isEmpty, !model.localizedCaseInsensitiveContains(make)
        {
            model = make + " " + model
        }
        let ids = [
            exif[kCGImagePropertyExifBodySerialNumber],
            sub(kCGImagePropertyExifAuxDictionary)[kCGImagePropertyExifAuxSerialNumber],
            sub(kCGImagePropertyDNGDictionary)[kCGImagePropertyDNGCameraSerialNumber],
            sub(kCGImagePropertyMakerNikonDictionary)[kCGImagePropertyMakerNikonCameraSerialNumber],
            sub(kCGImagePropertyMakerCanonDictionary)[kCGImagePropertyMakerCanonCameraSerialNumber],
        ]
        let serial = ids.compactMap(string).first { $0.contains { $0 != "0" } }
        // Never substitute file timestamps, modification dates or digitization time.
        let date = string(exif[kCGImagePropertyExifDateTimeOriginal]).flatMap { s -> Date? in
            guard let d = exifDate.date(from: s), exifDate.string(from: d) == s else { return nil }
            return d
        }
        let width = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let swapped = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        var info: [String] = []
        func decimal(_ x: Double) -> String {
            String(format: "%.1f", x).replacingOccurrences(of: ".0", with: "")
        }
        if let n = exif[kCGImagePropertyExifFocalLength] as? Double { info.append(decimal(n) + " mm") }
        if let n = exif[kCGImagePropertyExifFNumber] as? Double { info.append("ƒ/" + decimal(n)) }
        if let n = exif[kCGImagePropertyExifExposureTime] as? Double, n > 0 {
            info.append((n < 0.5 ? String(format: "1/%.0f", 1 / n) : decimal(n)) + " s")
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first {
            info.append("ISO \(iso)")
        }
        return CameraInfo(
            model: model, serial: serial, date: date, width: swapped ? height : width,
            height: swapped ? width : height, details: info.joined(separator: "   "))
    }

    static func isRAW(_ url: URL) -> Bool {
        ["nef", "raf", "cr2", "cr3", "arw", "dng"].contains(url.pathExtension.lowercased())
    }

    /// Apply exposure before the decoder's tone curve and gamut conversion.
    /// No white balance, profile or contrast settings are overridden.
    static func developedRAW(_ url: URL, ev: Double, maxSize: Int? = nil) -> CGImage? {
        guard isRAW(url), ev.isFinite, let filter = CIRAWFilter(imageURL: url),
            let space = CGColorSpace(name: CGColorSpace.displayP3)
        else { return nil }
        if let size = maxSize {
            filter.isDraftModeEnabled = true
            let side = max(filter.nativeSize.width, filter.nativeSize.height)
            filter.scaleFactor = Float(min(1, CGFloat(size) / max(1, side)))
        }
        filter.exposure = Float(ev)
        guard let ci = filter.outputImage else { return nil }
        return context.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: space, deferred: false)
    }

    static func image(_ url: URL, maxSize: Int?) -> CGImage? {
        let raw = isRAW(url)
        if maxSize == nil, raw, let result = developedRAW(url, ev: 0) { return result }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var preview: CGImage?
        if let size = maxSize {
            guard size > 0 else { return nil }
            let settings: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceCreateThumbnailFromImageAlways: !raw, kCGImageSourceThumbnailMaxPixelSize: size,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            preview = CGImageSourceCreateThumbnailAtIndex(source, 0, settings as CFDictionary)
            if let p = preview, !raw || max(p.width, p.height) >= min(1000, size * 3 / 4) { return p }
        }

        // A camera's embedded JPEG can be as small as 320 px. At 1:1, always
        // ask the system RAW decoder for the actual sensor-derived image.
        if let maxSize, raw, let result = developedRAW(url, ev: 0, maxSize: maxSize) { return result }
        if maxSize != nil { return preview }
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        if raw {
            guard let w = props[kCGImagePropertyPixelWidth] as? Int,
                let h = props[kCGImagePropertyPixelHeight] as? Int,
                image.width >= w, image.height >= h
            else { return nil }
        }
        let orientation = props[kCGImagePropertyOrientation] as? Int32 ?? 1
        if orientation == 1 { return image }
        let ci = CIImage(cgImage: image).oriented(forExifOrientation: orientation)
        return context.createCGImage(ci, from: ci.extent)
    }

    static func crop(_ image: CGImage, rect: CGRect) -> CGImage? {
        let box = rect.intersection(frame)
        guard !box.isEmpty else { return nil }
        return image.cropping(
            to: box.applying(
                CGAffineTransform(
                    scaleX: CGFloat(image.width),
                    y: CGFloat(image.height))
            ).integral)
    }
}

private struct Metrics {
    var focus = 0.0, exposure = 0.0, contrast = 0.0, light = 0.0
    var directional = false
    var hint: String {
        if directional { return "Possible movement" }
        if focus < 0.30 { return "Check focus" }
        if focus < 0.50 { return "Slightly soft" }
        return "Sharp details"
    }
}

private struct Raster {
    let width: Int, height: Int
    let luma: [UInt8]
    let saturation: Double
    let context, descriptor: [Double]

    init?(_ image: CGImage) {
        let scale = min(1, 1280 / Double(max(image.width, image.height)))
        let w = max(8, Int(Double(image.width) * scale))
        let h = max(8, Int(Double(image.height) * scale))
        width = w
        height = h
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var gray = [UInt8](repeating: 0, count: w * h)
        var sums = [Double](repeating: 0, count: 64 * 3)
        var sat = 0.0
        for y in 0..<h {
            let row = y * 8 / h * 8
            for x in 0..<w {
                let i = y * w + x
                let j = i * 4
                let r = Int(bytes[j])
                let g = Int(bytes[j + 1])
                let b = Int(bytes[j + 2])
                let light = (54 * r + 183 * g + 19 * b) >> 8
                gray[i] = UInt8(light)
                let k = row + x * 8 / w
                sums[k] += Double(light)
                sums[k + 64] += Double(r - g)
                sums[k + 128] += Double(b - g)
                sat += Double(max(r, g, b) - min(r, g, b))
            }
        }
        let count = Double(w * h)
        luma = gray
        saturation = clip(sat / (count * 95))
        var cells = sums.map { $0 * 64 / (255 * count) }
        let avg = cells.prefix(64).reduce(0, +) / 64
        let variance = cells.prefix(64).reduce(0) { $0 + ($1 - avg) * ($1 - avg) } / 64
        let deviation = max(0.10, sqrt(variance))
        var local: [Double] = []
        for y in stride(from: 0, to: 8, by: 2) {
            for x in stride(from: 0, to: 8, by: 2) {
                let i = y * 8 + x
                local.append(clip((cells[i] + cells[i + 1] + cells[i + 8] + cells[i + 9]) * 0.25))
            }
        }
        context = local
        for i in 0..<64 { cells.append((cells[i] - avg) * 0.22 / deviation) }
        descriptor = cells
    }

    // Short versus long baseline gradients in the subject, with a soft noise
    // floor and a cap on isolated edges. Directionality is only a warning.
    func measure(_ rect: CGRect) -> Metrics {
        guard !rect.isNull, !rect.isEmpty, !rect.isInfinite else { return Metrics() }
        let w = width
        let h = height
        let x0 = max(3, Int(rect.minX * CGFloat(w)))
        let x1 = min(w - 3, Int(rect.maxX * CGFloat(w)))
        let y0 = max(3, Int(rect.minY * CGFloat(h)))
        let y1 = min(h - 3, Int(rect.maxY * CGFloat(h)))
        let step = max(1, Int(sqrt(Double(max(0, (x1 - x0) * (y1 - y0))) / 65000)))
        var sum = 0.0
        var square = 0.0
        var clipped = 0.0
        var gx = 0.0
        var gy = 0.0
        var broad = 0.0
        var n = 0.0
        for y in stride(from: y0, to: y1, by: step) {
            for x in stride(from: x0, to: x1, by: step) {
                let i = y * w + x
                let light = Double(luma[i])
                sum += light
                square += light * light
                if light < 6 || light > 249 { clipped += 1 }
                let dx = max(0, abs(Double(luma[i + 1]) - light) - 3)
                let dy = max(0, abs(Double(luma[i + w]) - light) - 3)
                let bx = abs(Double(luma[i + 3]) - Double(luma[i - 3]))
                let by = abs(Double(luma[i + 3 * w]) - Double(luma[i - 3 * w]))
                gx += min(6400, dx * dx)
                gy += min(6400, dy * dy)
                broad += bx * bx + by * by
                n += 1
            }
        }
        if n == 0 { return Metrics() }
        let avg = sum / n
        let contrast = clip(sqrt(max(0, square / n - avg * avg)) / 68)
        let acutance = sqrt((gx + gy) / (broad + n * 32))
        let detail = sqrt((gx + gy) / n)
        let focus = clip(0.68 * clip((acutance - 0.09) / 0.28) + 0.32 * clip((detail - 1.6) / 18))
        let exposure = clip(1 - 1.7 * clipped / n - max(0, abs(128 - avg) - 62) / 83)
        let directional = focus < 0.40 && detail > 1.7 && max(gx, gy) > 5.2 * min(gx, gy)
        return Metrics(
            focus: focus, exposure: exposure, contrast: contrast, light: avg / 255, directional: directional)
    }

    // Look for a distinct, textured detail *within* the salient object.
    // This also works without Vision if the request fails.
    func detail(in box: CGRect) -> CGRect {
        let bounded = box.intersection(frame)
        let size = min(0.34, max(0.11, max(bounded.width, bounded.height) * 0.5))
        let w = min(bounded.width, size)
        let h = min(bounded.height, size)
        var best = bounded
        var score = -1.0
        for y in 0...5 {
            for x in 0...5 {
                let r = CGRect(
                    x: bounded.minX + CGFloat(x) * (bounded.width - w) / 5,
                    y: bounded.minY + CGFloat(y) * (bounded.height - h) / 5, width: w, height: h)
                let m = measure(r)
                let value = m.focus * 0.52 + m.contrast * 0.34 + m.exposure * 0.14
                if value > score {
                    score = value
                    best = r
                }
            }
        }
        return best
    }
}

private struct Subject {
    var region: Region
    var metrics: Metrics
    var uncertain = false
}

extension Imaging {
    // Normalize landmark heights by the distance between corners. Use
    // perpendicular projections so a tilted head does not open the eyes.
    fileprivate static func profile(_ points: [CGPoint], minWidth: Double = 10)
        -> (height: Double, curve: Double, width: Double)?
    {
        guard points.count >= 4, let a = points.min(by: { $0.x < $1.x }),
            let b = points.max(by: { $0.x < $1.x })
        else { return nil }
        let dx = b.x - a.x
        let dy = b.y - a.y
        let square = dx * dx + dy * dy
        guard square >= minWidth * minWidth, square.isFinite else { return nil }
        let values = points.map { (dx * ($0.y - a.y) - dy * ($0.x - a.x)) / square }
        let top = values.max() ?? 0
        let bottom = values.min() ?? 0
        return (top - bottom, -(top + bottom) / 2, sqrt(square))
    }

    struct EyeReading {
        let status: EyeStatus
        let value: Double
        let points: [CGPoint]
        var split: Int? = nil
        var contours: [[CGPoint]] {
            guard let split else { return points.isEmpty ? [] : [points] }
            return [Array(points.prefix(split)), Array(points.dropFirst(split))]
        }
        static let missing = EyeReading(status: .unavailable, value: 0.5, points: [])
    }

    // Vision may extrapolate the far eye through the nose. On a turned face
    // use only the nearer eye. A hidden eye never counts as a blink.
    static func assessEyes(left: [CGPoint], right: [CGPoint], yaw: Double, confidence: Float) -> EyeReading {
        guard confidence > 0.58, yaw.isFinite else { return .missing }
        let angle = abs(yaw)
        let side = angle >= 0.50
        let minimum = confidence >= 0.70 ? 6.0 : 9.0
        let l = profile(left, minWidth: minimum)
        let r = profile(right, minWidth: minimum)
        func read(_ points: [CGPoint], _ height: Double, _ width: Double, single: Bool) -> EyeReading {
            let opening = side ? height * (1 - 0.22 * clip((angle - 0.5) / 0.65)) : height
            guard angle < 1.36, opening.isFinite, opening < 0.48 else {
                return EyeReading(status: .uncertain, value: 0.5, points: points)
            }
            let small = width < 9
            let status: EyeStatus
            if opening > (small ? 0.22 : 0.205) {
                status = single ? .visibleOpen : .open
            } else if opening < (small || side ? 0.105 : 0.125) {
                status = single ? .visibleClosed : .closed
            } else {
                return EyeReading(status: .uncertain, value: 0.5, points: points)
            }
            let raw = clip((opening - 0.09) / 0.19)
            let weight = small || single ? 0.8 : 1.0
            return EyeReading(status: status, value: 0.5 + weight * (raw - 0.5), points: points)
        }
        if side {
            guard let near = yaw > 0 ? l : r else { return .missing }
            return read(yaw > 0 ? left : right, near.height, near.width, single: true)
        }
        let readings = [l.map { read(left, $0.height, $0.width, single: true) },
                        r.map { read(right, $0.height, $0.width, single: true) }].compactMap { $0 }
        guard !readings.isEmpty else { return .missing }
        let known = readings.filter { $0.status != .uncertain }
        if let one = known.first, known.count == 1 { return one }
        let points = readings.flatMap(\.points)
        let split = readings.count == 2 ? readings[0].points.count : nil
        guard known.count == 2 else {
            return EyeReading(status: .uncertain, value: 0.5, points: points, split: split)
        }
        let state: EyeStatus = known[0].status != known[1].status
            ? .mixed : (known[0].status == .visibleOpen ? .open : .closed)
        return EyeReading(status: state, value: (known[0].value + known[1].value) / 2, points: points, split: split)
    }

    fileprivate static func portrait(
        _ face: VNFaceObservation, in image: CGImage, raster: Raster, smileConfirmed: Bool,
        detail: () -> CGImage?
    ) -> Subject {
        let size = CGSize(width: image.width, height: image.height)
        let box = topLeft(face.boundingBox)
        let landmarks = face.landmarks
        let left = landmarks?.leftEye?.pointsInImage(imageSize: size) ?? []
        let right = landmarks?.rightEye?.pointsInImage(imageSize: size) ?? []
        let yaw = face.yaw?.doubleValue ?? 0
        let initial = assessEyes(left: left, right: right, yaw: yaw, confidence: landmarks?.confidence ?? 0)
        var eyes = EyeRefinement.refine(face, in: image, initial: initial)
        // If a tiny eye is still inconclusive after the local second pass,
        // re-read real source pixels once per frame. Never upscale the file.
        let pixels = box.width * size.width
        if (eyes.status == .uncertain || eyes.status == .unavailable),
            pixels >= 24, pixels < 130, abs(yaw) < 1.36, let large = detail() {
            let sx = CGFloat(large.width) / size.width, sy = CGFloat(large.height) / size.height
            if min(sx, sy) > 1.2 && abs(sx / sy - 1) < 0.02 {
                let input = EyeReading(status: eyes.status, value: eyes.value,
                    points: eyes.points.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }, split: eyes.split)
                let result = EyeRefinement.refine(face, in: large, initial: input)
                eyes = EyeReading(status: result.status, value: result.value,
                    points: result.points.map { CGPoint(x: $0.x / sx, y: $0.y / sy) }, split: result.split)
            }
        }
        let smile = SmileAssessment.estimate(
            outer: landmarks?.outerLips?.pointsInImage(imageSize: size) ?? [],
            inner: landmarks?.innerLips?.pointsInImage(imageSize: size) ?? [],
            width: pixels, roll: face.roll?.doubleValue ?? 0, yaw: yaw,
            confidence: landmarks?.confidence ?? 0, confirmed: smileConfirmed)
        var measure = raster.measure(box)
        let measured = detail().flatMap {
            EyeSharpness.measure($0, box: box, contours: eyes.contours, size: size)
        }
        // Never certify focus from a small thumbnail when no usable edges
        // were found in the original. Unknown focus stays in the review band.
        measure.focus = measured?.focus ?? min(0.49, measure.focus)
        if measure.focus >= 0.5 { measure.directional = false }
        let known = eyes.status != .uncertain && eyes.status != .unavailable
        let rect = box.insetBy(dx: -box.width * 0.12, dy: -box.height * 0.12).intersection(frame)
        let region = Region(
            rect: rect, face: true, sharpness: measure.focus, eyes: eyes.status.rawValue, hint: measure.hint,
            eyeValue: known ? eyes.value : nil, smile: smile, eyeSharpness: known ? measured?.eyes : nil)
        return Subject(region: region, metrics: measure, uncertain: eyes.status == .mixed || eyes.value < 0.2)
    }

    fileprivate static func findSubjects(
        _ image: CGImage, raster: Raster, handler: VNImageRequestHandler, source: URL?
    ) -> [Subject]
    {
        let (faces, success) = FaceDetection.detect(image, handler: handler)
        if !faces.isEmpty {
            let confirmed = SmileAssessment.confirmations(faces, in: image)
            var large: CGImage?
            var tried = false
            return faces.enumerated().map { index, face in
                portrait(face, in: image, raster: raster, smileConfirmed: confirmed.contains(index)) {
                    if !tried {
                        tried = true
                        large = source.map { Imaging.image($0, maxSize: nil) } ?? image
                    }
                    return large
                }
            }
        }
        let objects = VNGenerateObjectnessBasedSaliencyImageRequest()
        try? handler.perform([objects])
        let candidates = (objects.results?.first?.salientObjects ?? []).map {
            (box: topLeft($0.boundingBox), confidence: Double($0.confidence))
        }.filter { $0.box.width > 0.02 && $0.box.height > 0.02 }
        var attention: CGRect?
        if candidates.count != 1 || candidates[0].box.width * candidates[0].box.height > 0.53 {
            let request = VNGenerateAttentionBasedSaliencyImageRequest()
            try? handler.perform([request])
            if let spot = request.results?.first?.salientObjects?.first {
                let box = topLeft(spot.boundingBox)
                if box.width > 0.03 && box.height > 0.03 { attention = box }
            }
        }
        let box = primaryObject(candidates, attention: attention)
        let rect = raster.detail(in: box)
        let metrics = raster.measure(rect)
        let region = Region(
            rect: rect, face: false, sharpness: metrics.focus, eyes: "", hint: metrics.hint, meteringRect: box)
        return [Subject(region: region, metrics: metrics, uncertain: !success || candidates.count != 1
                        || box == attention)]
    }

    /// Vision's first object need not be the subject. Favor agreement
    /// between the two saliency maps before looking for sharp details.
    static func primaryObject(_ candidates: [(box: CGRect, confidence: Double)], attention: CGRect?) -> CGRect {
        func relevance(_ candidate: (box: CGRect, confidence: Double)) -> Double {
            let box = candidate.box
            let area = box.width * box.height
            let overlap = box.intersection(attention ?? .null)
            let agreement = overlap.isEmpty || area == 0 ? 0 : overlap.width * overlap.height / area
            return candidate.confidence + 0.25 * agreement + 0.10 * sqrt(area)
        }
        guard let best = candidates.max(by: { relevance($0) < relevance($1) }) else { return attention ?? frame }
        if best.box.width * best.box.height > 0.53, let attention { return attention }
        return best.box
    }

    fileprivate static func embedding(_ handler: VNImageRequestHandler) -> Data? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        request.imageCropAndScaleOption = .scaleFit
        try? handler.perform([request])
        guard let result = request.results?.first, result.elementType == .float else { return nil }
        return result.data.withUnsafeBytes { bytes in
            Data(bytes.bindMemory(to: Float.self).map { UInt8(clamping: Int(($0 * 340).rounded()) + 128) })
        }
    }
}

extension Imaging {
    static func analyze(_ image: CGImage, source: URL? = nil) -> Analysis {
        guard let raster = Raster(image) else {
            return Analysis(
                regions: [], score: 0, features: [],
                hints: ["Limited image analysis"], uncertain: true)
        }
        let handler = VNImageRequestHandler(cgImage: image)
        let subjects = findSubjects(image, raster: raster, handler: handler, source: source)
        let global = raster.measure(frame)
        let portraits = subjects[0].region.face
        let people = portraits ? subjects : [subjects[0]]
        func average(_ fn: (Subject) -> Double) -> Double {
            people.reduce(0.0) { $0 + fn($1) } / Double(people.count)
        }
        let focus = 0.8 * average { $0.metrics.focus } + 0.2 * (people.map(\.metrics.focus).min() ?? 0)
        let regions = people.map(\.region)
        let eyeMean = FaceRating.eyeMean(regions)
        let eyes = eyeMean ?? 0.5
        let smile = FaceRating.smileMean(regions) ?? 0.5
        let light = average { $0.metrics.light }
        let exposure = average { $0.metrics.exposure }
        let rect = people.reduce(CGRect.null) { $0.union($1.region.rect) }
        let size = sqrt(rect.width * rect.height)
        let separation = clip(0.5 + focus - global.focus)
        let x = min(abs(rect.midX - 0.33), abs(rect.midX - 0.67))
        let y = min(abs(rect.midY - 0.33), abs(rect.midY - 0.67))
        let thirds = clip(1 - hypot(x, y) * 2.5)
        let center = clip(0.90 - hypot(rect.midX - 0.5, rect.midY - 0.5) * 2.1)
        let composition = max(thirds, center)

        // Technical priors. Keep deliberate silhouettes and isolated subjects
        // viable and expose uncertainty rather than automatically discarding.
        let backlight = global.light > light + 0.20 || (global.exposure < 0.55 && exposure > 0.8)
        let motion = people.contains { $0.metrics.directional }
        let badEyes =
            portraits
            && people.contains {
                $0.region.eyeStatus == .closed || $0.region.eyeStatus == .visibleClosed
                    || $0.region.eyeStatus == .mixed
            }
        let contrast = global.contrast
        let features =
            [
                focus, eyes, smile, exposure, composition, contrast, raster.saturation,
                separation, portraits ? 1.0 : 0.0, Double(size),
            ] + raster.context
        var score = focus * 0.43 + exposure * 0.17 + composition * 0.105 + contrast * 0.12 + separation * 0.075
        if let expression = FaceRating.selectionQuality(regions) {
            score += (expression - 0.60) * 0.20
        }
        if focus < 0.18 { score -= motion ? 0.035 : 0.12 }
        if backlight { score += 0.03 }
        if exposure < 0.24 && !backlight { score -= 0.09 }
        var hints: [String] = []
        if badEyes { hints.append("Check eyes") }
        if motion { hints.append("Possible motion blur") }
        if focus < 0.30 {
            hints.append("Low subject detail")
        } else if focus > 0.62 {
            hints.append("Subject in focus")
        } else {
            hints.append("Check sharpness")
        }
        if backlight {
            hints.append("Possible backlighting")
        } else if exposure < 0.54 {
            hints.append(light > 0.50 ? "Check highlights" : "Check shadows")
        }
        if portraits && !badEyes && eyeMean != nil { hints.append("Eyes likely open") }
        if portraits && smile > 0.71 { hints.append("Possible smile") }
        if !portraits && subjects[0].uncertain { hints.append("Check subject") }
        if separation > 0.72 { hints.append("Good subject separation") }
        if composition > 0.83 { hints.append(thirds > center ? "Rule of thirds" : "Centered composition") }
        let uncertain = motion || badEyes || backlight || focus < 0.44 || (portraits && eyeMean == nil)
            || people.contains { $0.uncertain }
        return Analysis(
            regions: subjects.map(\.region), score: clip(score), features: features, hints: hints,
            uncertain: uncertain, descriptor: raster.descriptor, content: embedding(handler))
    }
}
