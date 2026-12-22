import CoreGraphics
import Foundation

/// Noise in rendered, native-resolution sRGB pixels (8-bit code values).
/// Samples are independent of EXIF data. A small preview is never a substitute.
struct NoiseMeasurement: Codable, Equatable {
    let luma: Double
    let chroma: Double
    let patches: Int
    var warning: Bool { max(luma, chroma) >= 5 }

    private static let patchSize = 16
    private static let gridLimit = 20

    private static func origin(_ index: Int, span: Int, count: Int) -> Int {
        (2 * index + 1) * span / (2 * count) - patchSize / 2
    }

    /// Pass the actual developed frame, before drawing any highlight overlay.
    /// If only the original is available, render the same correction on its
    /// unscaled patches first. A RAW development must never receive gain twice.
    static func measure(
        _ image: CGImage, correction: PreviewExposure? = nil, raw: Bool = false
    ) -> NoiseMeasurement? {
        let samples = nativeSamples(image) ?? image
        let adjusted = correction?.render(samples, automatic: true, warnings: false, raw: raw) ?? samples
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let raster = CGContext(
                data: nil, width: adjusted.width, height: adjusted.height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return nil }
        raster.interpolationQuality = .none
        raster.setBlendMode(.copy)
        raster.draw(adjusted, in: CGRect(x: 0, y: 0, width: adjusted.width, height: adjusted.height))
        return measure(raster)
    }

    /// Gather native patches into a 320 × 320 grid, preserving the original
    /// channel layout and profile. Also accept the renderer's BGRA output.
    private static func nativeSamples(_ image: CGImage) -> CGImage? {
        let side = patchSize * gridLimit
        let stride = image.bytesPerRow
        let order = image.bitmapInfo.intersection(.byteOrderMask)
        guard image.width >= side, image.height >= side,
            image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.decode == nil,
            order.isEmpty || order == .byteOrder32Big || order == .byteOrder32Little,
            let space = image.colorSpace, space.model == .rgb,
            let bytes = image.dataProvider?.data, let source = CFDataGetBytePtr(bytes),
            stride / 4 >= image.width, CFDataGetLength(bytes) == stride * image.height,
            let samples = CFDataCreateMutable(nil, side * side * 4)
        else { return nil }
        defer { withExtendedLifetime(bytes) {} }
        CFDataSetLength(samples, side * side * 4)
        guard let base = CFDataGetMutableBytePtr(samples) else { return nil }
        for row in 0..<gridLimit {
            let y = origin(row, span: image.height, count: gridLimit)
            for col in 0..<gridLimit {
                let x = origin(col, span: image.width, count: gridLimit)
                let from = source.advanced(by: y * stride + x * 4)
                let to = base.advanced(by: (row * side + col) * patchSize * 4)
                for line in 0..<patchSize {
                    to.advanced(by: line * side * 4).update(
                        from: from.advanced(by: line * stride), count: patchSize * 4)
                }
            }
        }
        guard let provider = CGDataProvider(data: samples) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: space, bitmapInfo: image.bitmapInfo, provider: provider,
            decode: nil, shouldInterpolate: false, intent: image.renderingIntent)
    }

    /// Measure only the final sRGB values, including for the clipping test.
    private static func measure(_ ctx: CGContext) -> NoiseMeasurement? {
        let n = patchSize
        let cols = min(gridLimit, ctx.width / n)
        let rows = min(gridLimit, ctx.height / n)
        guard cols * rows >= 12, let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var values = [SIMD3<Double>](repeating: .zero, count: n * n)
        var luminance = [Double]()
        var colour = [Double]()
        for row in 0..<rows {
            for col in 0..<cols {
                let originY = origin(row, span: ctx.height, count: rows)
                let originX = origin(col, span: ctx.width, count: cols)
                let offset = originY * ctx.bytesPerRow + originX * 4
                var clipped = 0
                for y in 0..<n {
                    let p = data.advanced(by: offset + y * ctx.bytesPerRow)
                    for x in 0..<n {
                        let i = x * 4
                        let r = Double(p[i + 2])
                        let g = Double(p[i + 1])
                        let b = Double(p[i])
                        let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        if p[i + 3] != 255 || l < 5 || max(r, g, b) >= 254 { clipped += 1 }
                        values[y * n + x] = SIMD3(l, (r - g) / sqrt(2), (b - g) / sqrt(2))
                    }
                }
                guard clipped <= 3, let sigma = flatPatch(values, n) else { continue }
                luminance.append(sigma.x)
                colour.append(max(sigma.y, sigma.z))
            }
        }
        guard luminance.count >= max(12, rows * cols / 25) else { return nil }
        // A lower central quantile limits the influence of residual fine texture.
        let index = (luminance.count - 1) * 2 / 5
        return NoiseMeasurement(
            luma: luminance.sorted()[index], chroma: colour.sorted()[index], patches: luminance.count)
    }

    /// Fit a plane for the local illumination in each channel. Its three
    /// fitted coefficients consume three degrees of freedom in the variance.
    private static func flatPatch(_ v: [SIMD3<Double>], _ n: Int) -> SIMD3<Double>? {
        let center = Double(n - 1) / 2
        let count = Double(v.count)
        let norm = count * Double(n * n - 1) / 12
        var mean = SIMD3<Double>.zero
        var dx = mean
        var dy = mean
        var horizontal = mean
        var vertical = mean
        for y in 0..<n {
            for x in 0..<n {
                let i = y * n + x
                let p = v[i]
                mean += p
                dx += p * (Double(x) - center)
                dy += p * (Double(y) - center)
                if x > 0 {
                    let d = p - v[i - 1]
                    horizontal += d * d
                }
                if y > 0 {
                    let d = p - v[i - n]
                    vertical += d * d
                }
            }
        }
        mean /= count
        dx /= norm
        dy /= norm
        var squares = SIMD3<Double>.zero
        var quadrants = [SIMD3<Double>](repeating: .zero, count: 4)
        for y in 0..<n {
            for x in 0..<n {
                let residual = v[y * n + x] - mean - dx * (Double(x) - center) - dy * (Double(y) - center)
                squares += residual * residual
                quadrants[(y >= n / 2 ? 2 : 0) + (x >= n / 2 ? 1 : 0)] += residual * residual
            }
        }
        let variance = squares / (count - 3)
        for c in 0..<3 {
            let power = variance[c]
            // Exclude strong gradients, edges, repetitive patterns and
            // patches whose texture is concentrated in one quadrant.
            if (abs(dx[c]) + abs(dy[c])) * Double(n) > max(10, 2.5 * sqrt(power)) { return nil }
            if power < 0.5 { continue }
            let h = horizontal[c] / Double(n * (n - 1))
            let w = vertical[c] / Double(n * (n - 1))
            if min(h, w) < 0.12 * power || max(h, w) > 3.3 * power || max(h, w) > 4 * min(h, w) { return nil }
            if quadrants.contains(where: { $0[c] > 0.54 * squares[c] }) { return nil }
        }
        return SIMD3(sqrt(variance.x), sqrt(variance.y), sqrt(variance.z))
    }
}
