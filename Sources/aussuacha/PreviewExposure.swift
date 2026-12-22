import CoreGraphics
import Foundation

/// Metering depends only on the location and kind of subject, not on ratings.
struct MeteringSubject: Equatable, Codable {
    let face: Bool
    let rect: CGRect

    init(_ region: Region) {
        face = region.face
        rect = region.meteringRect ?? region.rect
    }

    /// Face boxes include padding for the close-up viewer. Sample the inner
    /// face to avoid hair, clothing and bright sky around the head.
    fileprivate func bounds(in image: CGRect) -> CGRect? {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width.isFinite,
            rect.size.height.isFinite, rect.size.width > 0, rect.size.height > 0 else { return nil }
        let visible = rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !visible.isEmpty else { return nil }
        let margin: CGFloat = face ? 0.20 : 0.10
        let inner = visible.insetBy(dx: margin * visible.width, dy: margin * visible.height)
        let box = inner.applying(CGAffineTransform(scaleX: image.width, y: image.height))
        guard box.width >= 2, box.height >= 2 else { return nil }
        return box.integral.intersection(image)
    }
}

/// Statistics describe the rendered preview, never the sensor data.
struct PreviewExposure: Codable, Equatable {
    let ev: Double
    let clippedFraction: Double
    let addedFraction: Double
    // Available only when both RAW developments have actually been compared.
    var remainingFraction: Double? = nil

    static let warningEV = 2.0
    private static let maximumEV = 3.0
    var strongCorrection: Bool { abs(ev) >= Self.warningEV }

    static func measure(_ image: CGImage, raw: Bool = false, regions: [MeteringSubject] = []) -> PreviewExposure {
        let neutral = PreviewExposure(ev: 0, clippedFraction: 0, addedFraction: 0)
        guard let raster = bitmap(image, scale: min(1, 640 / Double(max(image.width, image.height))), wide: raw),
            let data = raster.data
        else { return neutral }
        defer { withExtendedLifetime(raster) {} }

        let luma = raw ? (0.22897, 0.69174, 0.07929) : (0.2126, 0.7152, 0.0722)
        let frame = CGRect(x: 0, y: 0, width: raster.width, height: raster.height)
        func meter(_ box: CGRect, face: Bool) -> Double? {
            var lights = [Int](repeating: 0, count: 256)
            var count = 0
            for y in Int(box.minY)..<Int(box.maxY) {
                let row = data.advanced(by: y * raster.bytesPerRow).assumingMemoryBound(to: UInt32.self)
                for x in Int(box.minX)..<Int(box.maxX) {
                    let pixel = row[x]
                    guard pixel >> 24 != 0 else { continue }
                    let (r, g, b) = components(pixel)
                    let light = luma.0 * linear[r] + luma.1 * linear[g] + luma.2 * linear[b]
                    lights[Int(encoded[min(65535, Int(light * 65535 + 0.5))])] += 1
                    count += 1
                }
            }
            guard count > 0 else { return nil }
            return correction(lights, total: count, raw: raw, face: face)
        }

        // Meter each face separately in stops. Similar-sized faces share
        // the exposure, while small faces in the background have little say.
        func subjectEV(faces: Bool) -> Double? {
            var sum = 0.0, weights = 0.0
            for subject in regions where subject.face == faces {
                guard let box = subject.bounds(in: frame), let value = meter(box, face: faces) else { continue }
                let area = Double(box.width * box.height)
                let weight = area * sqrt(area)
                sum += weight * value
                weights += weight
            }
            return weights > 0 ? sum / weights : nil
        }
        guard let request = subjectEV(faces: true) ?? subjectEV(faces: false) ?? meter(frame, face: false)
        else { return neutral }
        let ev = Double(Int((request * 10).rounded())) / 10
        let curve = ExposureCurve(ev: ev)

        // Highlight diagnostics still describe the entire image, including
        // regions outside the metered subject. Use the same rule as the mask.
        var original = 0
        var added = 0
        var total = 0
        for y in 0..<raster.height {
            let row = data.advanced(by: y * raster.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<raster.width {
                let pixel = row[x]
                guard pixel >> 24 != 0 else { continue }
                let (r, g, b) = components(pixel)
                switch curve.clipping(r, g, b, peak: max(r, g, b), raw: raw) {
                case .original: original += 1
                case .added: added += 1
                case .none: break
                }
                total += 1
            }
        }
        guard total > 0 else { return neutral }
        return PreviewExposure(
            ev: ev, clippedFraction: Double(original) / Double(total),
            addedFraction: Double(added) / Double(total))
    }

    private static func correction(_ lights: [Int], total: Int, raw: Bool, face: Bool) -> Double {
        func percentile(_ percent: Int) -> Double {
            var n = 0
            for (index, frequency) in lights.enumerated() {
                n += frequency
                if n * 100 >= total * percent { return max(0.001, linear[index]) }
            }
            return 1
        }
        // Meter both directions on every frame, independently of J and of
        // exact channel saturation. Blend in stops, in linear-light space.
        let middle = percentile(50)
        let upper = percentile(80)
        let nearWhite = max(0, (middle - 0.82) / 0.18)
        if face {
            // Aim slightly above middle grey. Ease small changes so natural
            // skin-tone differences survive. Reserve extra RAW recovery for
            // severe overexposure across most of the face.
            let shift = 0.55 * log2(0.22 / middle) + 0.45 * log2(0.40 / upper)
            let eased = shift * (0.65 + 0.35 * min(1, abs(shift) / 2))
            let request = eased - (raw ? 0.7 * nearWhite : 0)
            let headroom = 0.30 + max(0, log2(0.90 / percentile(90)))
            return min(maximumEV, headroom, max(-maximumEV, request))
        }
        let midEV = log2(0.18 / middle)
        let upperEV = log2(0.50 / upper)
        let sceneEV = 0.4 * midEV + 0.6 * upperEV

        // The brighter part of a low-key portrait limits positive gain.
        // Back off a little on reductions to retain a bright scene's character.
        let liftLimit = max(0, upperEV) + 0.25 * sqrt(middle / upper)
        let balanced = sceneEV < 0 ? 0.8 * sceneEV : min(sceneEV, liftLimit)

        // On nearly uniform subjects, avoid turning white fabric into grey.
        // Taper this protection as the midtones themselves approach white.
        let contrast = min(1, log2(percentile(90) / percentile(10)) / 1.5)
        let flatEV = max(0, midEV) - (raw ? 1.5 * nearWhite : 0)
        let request = contrast * balanced + (1 - contrast) * flatEV
        let headroom = 0.25 + max(0, log2(0.92 / percentile(98)))
        return min(maximumEV, headroom, max(-maximumEV, request))
    }

    /// Compare the two real RAW developments at matching coordinates. No
    /// simulated gain is applied to an image that was already developed.
    func developed(_ original: CGImage, adjusted: CGImage, warnings: Bool) -> (CGImage, PreviewExposure)? {
        guard original.width == adjusted.width, original.height == adjusted.height else { return nil }
        if !warnings && ev == 0 { return (adjusted, self) }
        let scale = warnings ? 1 : min(1, 640 / Double(max(original.width, original.height)))
        guard let after = Self.bitmap(adjusted, scale: scale, wide: true),
            let before = ev == 0 ? after : Self.bitmap(original, scale: scale, wide: true),
            let source = before.data, let destination = after.data
        else { return nil }
        defer { withExtendedLifetime((before, after)) {} }

        var initial = 0
        var added = 0
        var remaining = 0
        for y in 0..<after.height {
            let from = source.advanced(by: y * before.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            let to = destination.advanced(by: y * after.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<after.width {
                let (r, g, b) = components(from[x])
                let clipped = ExposureCurve.whiteHighlight(r, g, b)
                if ev != 0 && (ev < 0 || !clipped) {
                    let (rr, gg, bb) = components(to[x])
                    if ExposureCurve.whiteHighlight(rr, gg, bb) {
                        remaining += 1
                        if !clipped {
                            added += 1
                            if warnings { to[x] = 0xFFFF_8800 }
                        }
                    }
                }
                if clipped {
                    initial += 1
                    if warnings { to[x] = 0xFFFF_0000 }
                }
            }
        }
        let n = Double(after.width * after.height)
        let actual = PreviewExposure(
            ev: ev, clippedFraction: Double(initial) / n, addedFraction: Double(added) / n,
            remainingFraction: ev < 0 ? Double(remaining) / n : nil)
        return (warnings ? (after.makeImage() ?? adjusted) : adjusted, actual)
    }

    func render(
        _ image: CGImage, automatic: Bool, warnings: Bool, raw: Bool = false
    ) -> CGImage {
        let correction = automatic && ev.isFinite ? min(Self.maximumEV, max(-Self.maximumEV, ev)) : 0
        guard correction != 0 || warnings, let raster = Self.bitmap(image, scale: 1, wide: raw),
            let data = raster.data
        else { return image }
        let curve = ExposureCurve(ev: correction)
        let bands = PixelBands(data: data, stride: raster.bytesPerRow, width: raster.width, height: raster.height)
        let jobs = raster.width * raster.height > 2_000_000 ? 4 : 1
        DispatchQueue.concurrentPerform(iterations: jobs) { index in
            bands.apply(
                curve, warnings: warnings, raw: raw,
                rows: (bands.height * index / jobs)..<(bands.height * (index + 1) / jobs))
        }
        return raster.makeImage() ?? image
    }

    private static func bitmap(_ image: CGImage, scale: Double, wide: Bool = false) -> CGContext? {
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        guard let rgb = CGColorSpace(name: wide ? CGColorSpace.displayP3 : CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            )
        else { return nil }
        // Sample actual pixels. Averaging neighbours would hide small clipped areas.
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context
    }
}

private let linear: [Double] = (0...255).map {
    let v = Double($0) / 255
    return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
}

private let encoded: [UInt8] = (0...65535).map {
    let v = Double($0) / 65535
    let s = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    return UInt8((s * 255).rounded())
}

private func components(_ pixel: UInt32) -> (Int, Int, Int) {
    let r = Int(pixel >> 16 & 255)
    let g = Int(pixel >> 8 & 255)
    let b = Int(pixel & 255)
    let a = Int(pixel >> 24)
    if a == 0 { return (0, 0, 0) }
    if a == 255 { return (r, g, b) }
    func straight(_ v: Int) -> Int { min(255, (v * 255 + a / 2) / a) }
    return (straight(r), straight(g), straight(b))
}

/// One linear gain for all three channels preserves colour ratios. Above the
/// knee a smooth shoulder trades highlight compression against new clipping.
/// The same lookup determines the reported fractions and the actual mask.
private struct ExposureCurve {
    let channels: [UInt8]

    init(ev: Double) {
        guard ev != 0 else {
            channels = []
            return
        }
        let gain = exp2(ev)
        let knee = 0.45
        let shoulder = gain > 1 ? 1 / (1 - knee) - 1 / (pow(gain, 0.95) - knee) : 0
        var table = [UInt8](repeating: 0, count: 256 * 256)
        for peak in 1...255 {
            let excess = max(0, linear[peak] * gain - knee)
            let scale = excess > 0 ? (knee + excess / (1 + shoulder * excess)) / linear[peak] : gain
            for component in 0...peak {
                table[peak * 256 + component] = encoded[min(65535, Int(linear[component] * scale * 65535 + 0.5))]
            }
        }
        channels = table
    }

    func clips(_ peak: Int) -> Bool { !channels.isEmpty && channels[peak * 257] == 255 }

    enum Clipping { case none, original, added }

    /// Two saturated channels, a nearly white third and high Display P3 luma.
    /// This describes the preview only. It cannot determine sensor headroom.
    fileprivate static func whiteHighlight(_ r: Int, _ g: Int, _ b: Int) -> Bool {
        guard min(r, g, b) >= 240 else { return false }
        let saturated = r == 255 ? g == 255 || b == 255 : g == 255 && b == 255
        return saturated && 59 * r + 177 * g + 20 * b >= 248 * 256
    }

    func clipping(_ r: Int, _ g: Int, _ b: Int, peak: Int, raw: Bool) -> Clipping {
        if peak == 255 && (!raw || Self.whiteHighlight(r, g, b)) { return .original }
        guard clips(peak) else { return .none }
        guard raw else { return .added }
        let offset = peak * 256
        let white = Self.whiteHighlight(
            Int(channels[offset + r]), Int(channels[offset + g]), Int(channels[offset + b]))
        return white ? .added : .none
    }
}

// Each render owns its bitmap. Synchronous workers write disjoint rows, and
// the owning CGContext stays alive until they have all returned.
private struct PixelBands: @unchecked Sendable {
    let data: UnsafeMutableRawPointer
    let stride, width, height: Int

    func apply(_ curve: ExposureCurve, warnings: Bool, raw: Bool, rows: Range<Int>) {
        let table = curve.channels
        for y in rows {
            let row = data.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                let pixel = row[x]
                let alpha = pixel >> 24
                guard alpha != 0 else { continue }
                let (r, g, b) = components(pixel)
                let peak = max(r, g, b)
                let rgb: UInt32
                switch warnings ? curve.clipping(r, g, b, peak: peak, raw: raw) : .none {
                case .original: rgb = 0xFF0000
                case .added: rgb = 0xFF8800
                case .none:
                    guard !table.isEmpty else { continue }
                    let offset = peak * 256
                    rgb =
                        UInt32(table[offset + r]) << 16 | UInt32(table[offset + g]) << 8
                        | UInt32(table[offset + b])
                }
                if alpha == 255 {
                    row[x] = 0xFF00_0000 | rgb
                } else {
                    func premultiply(_ v: UInt32) -> UInt32 { ((v & 255) * alpha + 127) / 255 }
                    row[x] =
                        alpha << 24 | premultiply(rgb >> 16) << 16 | premultiply(rgb >> 8) << 8 | premultiply(rgb)
                }
            }
        }
    }
}
