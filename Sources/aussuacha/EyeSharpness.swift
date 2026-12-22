import CoreGraphics
import Foundation

/// Estimate edge width on original pixels. A thumbnail can hide a missed
/// focus plane, especially next to hair, glasses and detailed backgrounds.
enum EyeSharpness {
    struct Result {
        let focus: Double
        let eyes: Double?
    }

    static func measure(_ image: CGImage, box: CGRect, contours: [[CGPoint]], size: CGSize) -> Result? {
        let sx = CGFloat(image.width) / size.width, sy = CGFloat(image.height) / size.height
        guard min(sx, sy) >= 0.98, abs(sx / sy - 1) < 0.02 else { return nil }
        let inner = box.insetBy(dx: box.width * 0.17, dy: box.height * 0.18)
        let face = detail(image, rect: inner)
        let readings = contours.compactMap { points -> Double? in
            guard points.count >= 4 else { return nil }
            let area = points.reduce(CGRect.null) { area, p in
                area.union(CGRect(x: p.x / size.width, y: 1 - p.y / size.height, width: 0, height: 0))
            }
            guard box.contains(CGPoint(x: area.midX, y: area.midY)) else { return nil }
            let padded = area.insetBy(dx: -box.width * 0.045, dy: -box.height * 0.06)
            return detail(image, rect: padded.intersection(box))
        }
        guard !readings.isEmpty else { return face.map { Result(focus: $0, eyes: nil) } }
        let average = readings.reduce(0, +) / Double(readings.count)
        // A single hard edge on a spectacle rim must be corroborated by
        // detail elsewhere on the face. A missing eye has no vote.
        let eyes = min(average, (face ?? average) + 0.16)
        return Result(focus: eyes * 0.65 + (face ?? eyes) * 0.35, eyes: eyes)
    }

    static func detail(_ image: CGImage, rect: CGRect) -> Double? {
        guard let patch = Imaging.crop(image, rect: rect) else { return nil }
        let w = patch.width, h = patch.height
        guard w >= 22, h >= 17, let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
            let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        ctx.draw(patch, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Sample without rescaling large faces. The diagonal residual is a
        // robust local noise estimate, independent of ISO and exposure gain.
        let step = max(1, Int(sqrt(Double(w * h) / 80000)))
        var residuals = [Int](repeating: 0, count: 256)
        var count = 0
        for y in stride(from: 1, to: h, by: step * 2) {
            for x in stride(from: 1, to: w, by: step * 2) {
                let i = y * w + x
                let d = Int(pixels[i]) - Int(pixels[i-1]) - Int(pixels[i-w]) + Int(pixels[i-w-1])
                residuals[abs(d) / 2] += 1
                count += 1
            }
        }
        var noise = 0
        while noise < 255, count > 2 * residuals[noise] {
            count -= 2 * residuals[noise]
            noise += 1
        }
        let sigma = Double(noise) * 1.48
        let threshold = max(26, sigma * 5)
        var fine = 0.0, broad = 0.0
        var peaks = [Double]()
        for y in stride(from: 6, to: h - 6, by: step) {
            for x in stride(from: 6, to: w - 6, by: step) {
                let i = y * w + x
                for d in [1, w] {
                    let v = d == 1 ? w : 1
                    // Smooth across the gradient, never along it.
                    func value(_ j: Int) -> Double {
                        (Double(pixels[j-v]) + 2 * Double(pixels[j]) + Double(pixels[j+v])) * 0.25
                    }
                    let g = abs(value(i+d) - value(i-d))
                    let b = abs(value(i+5*d) - value(i-5*d))
                    fine += g * g
                    broad += b * b
                    guard b >= threshold, g >= max(5, sigma * 2),
                        g >= abs(value(i) - value(i-2*d)), g > abs(value(i+2*d) - value(i))
                    else { continue }
                    let span = max(b, abs(value(i+3*d) - value(i-3*d)))
                    peaks.append(min(1, g / span))
                }
            }
        }
        guard peaks.count >= 18, broad > 0 else { return nil }
        peaks.sort()
        // The upper quintile is less sensitive to a few reflections than
        // the strongest edge. Require both narrow transitions and texture.
        let edge = peaks[peaks.count * 4 / 5]
        let texture = sqrt(fine / broad)
        let acutance = (min(0.52, texture) - 0.28) / 0.19
        let transition = (edge - 0.40) / 0.33
        return min(1, max(0, 0.55 * acutance + 0.45 * transition))
    }
}
