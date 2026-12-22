import CoreGraphics
import CoreImage
import Foundation

/// Native 8-bit, 512 × 512 test images. No scaling, files or JPEG artifacts.
func runNoiseTests(_ directory: URL) throws {
    let side = 512
    typealias RGB = (Double, Double, Double)

    func image(_ pixel: (Int, Int, Double, Double) -> RGB) throws -> CGImage {
        // Start each fixture with the same two independent normal variates.
        // This keeps comparisons stable even if the tests run in another order.
        var state: UInt64 = 0xEC67_A890_310D_C2E4
        func uniform() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Double(state >> 32) + 0.5) / 4294967296.0
        }
        var rgba = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let radius = sqrt(-2 * log(uniform()))
                let angle = 2 * Double.pi * uniform()
                let (r, g, b) = pixel(x, y, radius * cos(angle), radius * sin(angle))
                let i = (y * side + x) * 4
                rgba[i] = UInt8(clamping: Int(r.rounded()))
                rgba[i + 1] = UInt8(clamping: Int(g.rounded()))
                rgba[i + 2] = UInt8(clamping: Int(b.rounded()))
            }
        }
        let format = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let data = CGDataProvider(data: Data(rgba) as CFData),
            let result = CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: 4 * side, space: space, bitmapInfo: format, provider: data,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw GalleryError.message("Noise test – Test image unavailable.") }
        return result
    }

    func required(_ frame: CGImage, _ name: String) throws -> NoiseMeasurement {
        guard let value = NoiseMeasurement.measure(frame),
            value.luma.isFinite, value.chroma.isFinite, value.luma >= 0, value.chroma >= 0
        else { throw GalleryError.message("Noise test – Invalid measurement for \(name).") }
        return value
    }

    func gray(_ sigma: Double) throws -> NoiseMeasurement {
        let frame = try image { _, _, n, _ in
            let v = 128 + sigma * n
            return (v, v, v)
        }
        return try required(frame, "Gray with σ = \(sigma)")
    }

    let clean = try gray(0)
    let mild = try gray(2)
    let strong = try gray(12)
    guard clean.luma < mild.luma && mild.luma < strong.luma && strong.luma > strong.chroma,
        abs(mild.luma - 2) < 0.3, abs(strong.luma - 12) < 1,
        !clean.warning, !mild.warning, strong.warning
    else { throw GalleryError.message("Noise test – Incorrect luminance noise scale.") }

    let color = try image { _, _, a, b in
        // Opposing channel fluctuations keep the Rec. 709 luma almost constant.
        let red = 15 * a
        let blue = 15 * b
        let green = -(0.2126 * red + 0.0722 * blue) / 0.7152
        return (128 + red, 128 + green, 128 + blue)
    }
    let colorful = try required(color, "Chroma noise")
    guard colorful.warning, colorful.chroma > strong.chroma, colorful.chroma > colorful.luma else {
        throw GalleryError.message("Noise test – Chroma and luminance noise confused.")
    }

    // A real boost should increase measured noise. The false-color overlay
    // and EXIF metadata must never enter the measurement.
    let dark = try image { x, _, a, _ in
        let v = x < 8 ? 255 : 40 + 3 * a
        return (v, v, v)
    }
    func displayed(auto: Bool, mask: Bool = false, full: Bool = true) -> NoiseMeasurement? {
        DisplayFrame(dark, mode: DisplayMode(automatic: auto, warnings: mask), fullSize: full).noise
    }
    let adjusted = DisplayFrame(dark, mode: DisplayMode(automatic: true, warnings: false), fullSize: true)
    guard let original = displayed(auto: false), let bright = adjusted.noise,
        let marked = displayed(auto: true, mask: true),
        !original.warning, bright.warning, bright.luma > original.luma * 1.5,
        bright == marked, bright == NoiseMeasurement.measure(adjusted.image),
        original == NoiseMeasurement.measure(dark),
        displayed(auto: true, full: false) == nil
    else { throw GalleryError.message("Noise test – Exposure, highlight overlay or resized preview.") }

    // Darkening also changes the measured standard deviation. This image has
    // no EXIF data, so its warning can only change because its pixels changed.
    let grain = try image { _, _, a, _ in
        let value = 146 + 7 * a
        return (value, value, value)
    }
    let reduction = PreviewExposure(ev: -2, clippedFraction: 0, addedFraction: 0)
    let reduced = reduction.render(grain, automatic: true, warnings: false)
    guard let high = NoiseMeasurement.measure(grain), high.warning,
        let low = NoiseMeasurement.measure(grain, correction: reduction), !low.warning,
        low.luma < 0.65 * high.luma, low == NoiseMeasurement.measure(reduced)
    else { throw GalleryError.message("Noise test – Negative correction ignored or applied twice.") }

    let edges = try image { x, y, _, _ in
        let v = ((x + 13) / 73 + (y + 9) / 89).isMultiple(of: 2) ? 76.0 : 182.0
        return (v, v, v)
    }
    if let structure = NoiseMeasurement.measure(edges), structure.warning || structure.luma >= strong.luma {
        throw GalleryError.message("Noise test – Sharp edges classified as heavy noise.")
    }
    let clipped = try image { _, _, _, _ in (255, 255, 255) }
    guard NoiseMeasurement.measure(clipped) == nil else {
        throw GalleryError.message("Noise test – Clipped area produced a measurement.")
    }

    // Compare compact patches against fully rendered, unmarked pixels.
    // The asymmetric crop exercises non-integral patch spacing and row padding.
    let ci = CIImage(cgImage: color)
    let area = CGRect(x: 17, y: 29, width: 467, height: 381)
    guard let p3 = CGColorSpace(name: CGColorSpace.displayP3),
        let native = CIContext().createCGImage(ci, from: area, format: .RGBA8, colorSpace: p3),
        let opaque = color.copy(colorSpace: p3), let white = clipped.copy(colorSpace: p3),
        let crop = opaque.cropping(to: CGRect(x: 19, y: 0, width: 455, height: side))
    else { throw GalleryError.message("Noise test – P3 images unavailable.") }
    for frame in [native, opaque, crop] {
        for ev in [-2.0, 1.3] {
            let correction = PreviewExposure(ev: ev, clippedFraction: 0, addedFraction: 0)
            let developed = correction.render(frame, automatic: true, warnings: false, raw: true)
            let full = try required(developed, "Corrected Display P3")
            guard NoiseMeasurement.measure(frame, correction: correction, raw: true) == full
            else { throw GalleryError.message("Noise test – Corrected P3 sample differs from full frame.") }
        }
    }
    guard NoiseMeasurement.measure(white) == nil else {
        throw GalleryError.message("Noise test – Clipped P3 area produced a measurement.")
    }
}
