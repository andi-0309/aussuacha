import CoreImage
import Foundation

/// A sparse, oriented map of broad, nearly featureless RAW highlights.
/// It belongs to the source version, independent of subject metering, A and J.
/// This is an estimate from a second RAW development, not a sensor readout.
struct RAWHighlights: Codable, Equatable {
    struct Run: Codable, Equatable {
        let row, start, end: Int
    }
    let width, height: Int
    let runs: [Run]
    static let clear = RAWHighlights(width: 1, height: 1, runs: [])
    private static let limit = 1152
    private static let context = CIContext(options: [.cacheIntermediates: false])

    var fraction: Double {
        Double(runs.reduce(0) { $0 + $1.end - $1.start }) / Double(width * height)
    }

    var valid: Bool {
        guard (1...Self.limit + 2).contains(width), (1...Self.limit + 2).contains(height) else { return false }
        var previous = 0
        for run in runs {
            guard (0..<height).contains(run.row), run.start >= 0, run.start < run.end, run.end <= width,
                  run.row * width + run.start >= previous else { return false }
            previous = run.row * width + run.end
        }
        return true
    }

    /// Keep a bright dress with recoverable texture out of the warning.
    /// Pull back two stops before tone mapping and inspect the floating-point
    /// result with the system decoder's highlight recovery where available.
    static func probe(_ url: URL) -> RAWHighlights? {
        guard let filter = CIRAWFilter(imageURL: url),
              let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) else { return nil }
        let edge = max(filter.nativeSize.width, filter.nativeSize.height)
        guard edge.isFinite, edge > 0 else { return nil }
        filter.scaleFactor = Float(min(1, CGFloat(limit) / edge))
        filter.isDraftModeEnabled = true
        filter.baselineExposure = 0
        filter.exposure = -2
        filter.boostAmount = 0
        filter.isGamutMappingEnabled = false
        if filter.isLocalToneMapSupported { filter.localToneMapAmount = 0 }
        #if compiler(>=6.2)
        if #available(macOS 26, *), filter.isHighlightRecoverySupported {
            filter.isHighlightRecoveryEnabled = true
        }
        #endif
        guard let image = filter.outputImage, image.extent.width >= 3, image.extent.height >= 3,
              max(image.extent.width, image.extent.height) <= CGFloat(limit + 2) else { return nil }
        let w = Int(image.extent.width), h = Int(image.extent.height)
        var pixels = [SIMD4<Float>](repeating: .zero, count: w * h)
        pixels.withUnsafeMutableBytes { bytes in
            context.render(image, toBitmap: bytes.baseAddress!, rowBytes: w * MemoryLayout<SIMD4<Float>>.stride,
                           bounds: image.extent, format: .RGBAf, colorSpace: space)
        }
        return detect(pixels, width: w, height: h)
    }

    static func detect(_ pixels: [SIMD4<Float>], width: Int, height: Int) -> RAWHighlights? {
        guard (3...limit + 2).contains(width), (3...limit + 2).contains(height),
              pixels.count == width * height else { return nil }
        // Linear white at 1.0 becomes 0.25 after a two-stop pull.
        // Look for a common flat ceiling across channels. A single clipped
        // channel or a high but textured patch is insufficient.
        var levels = [Float](repeating: 0, count: pixels.count)
        var valid = false
        for i in pixels.indices {
            let p = pixels[i]
            guard p.w > 0.99, p.x.isFinite, p.y.isFinite, p.z.isFinite else { continue }
            valid = true
            let low = min(p.x, p.y, p.z)
            if low >= 0.24 && max(p.x, p.y, p.z) - low <= 0.003 {
                levels[i] = low
            }
        }
        guard valid else { return nil }
        var accepted = [UInt8](repeating: 0, count: pixels.count)
        let neighbors = [-width - 1, -width, -width + 1, -1, 1, width - 1, width, width + 1]
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let level = levels[i]
                guard level > 0 else { continue }
                // Compare nearby pixels. A single brighter glint elsewhere
                // must not move the threshold for the entire photo.
                let tolerance = min(0.0008, level * 0.002)
                var support = 0
                for d in neighbors where abs(levels[i + d] - level) <= tolerance { support += 1 }
                if support >= 7 { accepted[i] = 1 }
            }
        }
        // Suppress isolated glints. Only the interior can be marked, so a
        // flood cannot wrap across scanlines or step outside the buffer.
        var peak: Float = 0
        var patch = [Int]()
        for i in accepted.indices where accepted[i] == 1 {
            patch.removeAll(keepingCapacity: true)
            patch.append(i)
            accepted[i] = 2
            var head = 0
            while head < patch.count {
                let current = patch[head]
                for d in neighbors where accepted[current + d] == 1 {
                    accepted[current + d] = 2
                    patch.append(current + d)
                }
                head += 1
            }
            if patch.count < 8 {
                for j in patch { accepted[j] = 0 }
            } else {
                for j in patch { peak = max(peak, levels[j]) }
            }
        }
        // Only a broad plateau can set the common ceiling. Exclude lower
        // flat patches where the decoder still has headroom.
        if peak == 0 { return .clear }
        let cutoff = peak - min(0.0008, peak * 0.002)
        for i in accepted.indices where levels[i] < cutoff { accepted[i] = 0 }
        var runs = [Run]()
        for y in 0..<height {
            var x = 0
            while x < width {
                if accepted[y * width + x] == 0 { x += 1; continue }
                let start = x
                while x < width && accepted[y * width + x] == 2 { x += 1 }
                runs.append(Run(row: y, start: start, end: x))
            }
        }
        return runs.isEmpty ? .clear : RAWHighlights(width: width, height: height, runs: runs)
    }

    /// Apply the very same rows used for the percentage, without touching
    /// the original frame or the pixels used to measure noise.
    func marking(_ image: CGImage) -> CGImage {
        guard !runs.isEmpty, valid, let space = CGColorSpace(name: CGColorSpace.displayP3),
              let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                  bytesPerRow: 0, space: space, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                    CGImageAlphaInfo.premultipliedFirst.rawValue), let data = canvas.data else { return image }
        canvas.setBlendMode(.copy)
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        for run in runs {
            let start = (run.start * image.width + width / 2) / width
            let end = (run.end * image.width + width / 2) / width
            let top = (run.row * image.height + height / 2) / height
            let bottom = ((run.row + 1) * image.height + height / 2) / height
            for y in top..<bottom {
                let row = data.advanced(by: y * canvas.bytesPerRow).assumingMemoryBound(to: UInt32.self)
                for x in start..<end { row[x] = 0xFFFF_0000 }
            }
        }
        return canvas.makeImage() ?? image
    }
}

extension PictureCache {
    func recoveryMap(_ source: Source) -> RAWHighlights? {
        let key = source.id + ".recovery1"
        if let result: RAWHighlights = read(key), result.valid { return result }
        guard let result = RAWHighlights.probe(source.url) else { return nil }
        save(result, key)
        return result
    }
}
