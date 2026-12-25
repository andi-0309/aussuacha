import CoreGraphics
import Foundation

func runExposureTests(_ directory: URL) throws {
    struct Failure: LocalizedError {
        let name: String
        var errorDescription: String? { "Exposure test failed – " + name }
    }
    func check(_ condition: Bool, _ name: String) throws {
        if !condition { throw Failure(name: name) }
    }
    // Test pixels are premultiplied AARRGGBB, arranged from the top left.
    let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure(name: "sRGB") }
    func image(_ pixels: [UInt32], width: Int = 10, wide: Bool = false) throws -> CGImage {
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let source = CGDataProvider(data: data as CFData),
            let result = CGImage(
                width: width, height: pixels.count / width, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: wide ? CGColorSpace(name: CGColorSpace.displayP3)! : space,
                bitmapInfo: CGBitmapInfo(rawValue: format), provider: source, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent)
        else { throw Failure(name: "Test image") }
        return result
    }
    func pixels(_ image: CGImage) throws -> [UInt32] {
        var values = [UInt32](repeating: 0, count: image.width * image.height)
        try values.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: 4 * image.width, space: image.colorSpace ?? space, bitmapInfo: format)
            else { throw Failure(name: "Output pixels") }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return values
    }

    var pattern = [UInt32](repeating: 0xFF20_2020, count: 200)
    pattern[2] = 0xFF10_FF40
    pattern[83] = 0xFFFD_FDFD
    pattern[98] = 0xFFB0_B0B0
    let dark = try image(pattern)
    let exposure = PreviewExposure.measure(dark)
    try check(exposure.ev == 3 && exposure.strongCorrection, "Limited brightening")
    try check(exposure.clippedFraction == 0.005, "Only source saturation counts")
    let data = try PropertyListEncoder().encode(exposure)
    let decoded = try PropertyListDecoder().decode(PreviewExposure.self, from: data)
    try check(decoded == exposure, "Cache")
    try check(exposure.render(dark, automatic: false, warnings: false) === dark, "Original view")
    let lifted = try pixels(exposure.render(dark, automatic: true, warnings: false))
    let warned = try pixels(exposure.render(dark, automatic: true, warnings: true))
    let rawWarnings = try pixels(exposure.render(dark, automatic: false, warnings: true))
    var expected = pattern
    expected[2] = 0xFFFF_0000
    try check(rawWarnings == expected, "Warning without brightening")
    expected = lifted
    expected[2] = 0xFFFF_0000
    try check(warned == expected, "One red warning independent of auto exposure")
    try check(lifted[83] == 0xFFFF_FFFF && lifted[98] < 0xFFFF_FFFF, "Highlight protection")
    try check((94...97).contains(Int(lifted[0] & 255)), "Three stops of linear brightening")
    let original = try pixels(dark)
    try check(original == pattern, "Source image changed")

    let mid = try image([0xFF76_7676], width: 1)
    try check(PreviewExposure.measure(mid).ev == 0, "Midtone gray")
    let white = try image([0xFFFF_FFFF], width: 1)
    let bright = PreviewExposure.measure(white, raw: true)
    try check(
        bright.ev == -1.5 && !bright.strongCorrection && bright.clippedFraction == 1 && bright.recoveryRisk == nil,
        "Bright photo")
    for sign in [-1.0, 1.0] {
        let mild = PreviewExposure(ev: sign * 1.9, clippedFraction: 0)
        let strong = PreviewExposure(ev: sign * 2.0, clippedFraction: 0)
        try check(!mild.strongCorrection && strong.strongCorrection, "Two-stop warning boundary")
    }
    let reduction = PreviewExposure(ev: -3, clippedFraction: 1)
    let dimmed = try pixels(reduction.render(white, automatic: true, warnings: false))
    try check((98...100).contains(Int(dimmed[0] & 255)), "Three stops of linear darkening")
    let marked = try pixels(bright.render(white, automatic: true, warnings: true))
    try check(marked == [0xFFFF_0000], "Initial saturation after darkening")
    let transparent = try image([0, 0x8000_0080], width: 2)
    let alpha = PreviewExposure.measure(transparent)
    let red = try pixels(alpha.render(transparent, automatic: false, warnings: true))
    try check(alpha.clippedFraction == 1 && red == [0, 0x8080_0000], "Transparency")

    // A preview alone cannot distinguish lost detail from recoverable white.
    let colorful = try image([0xFFFF_FFFF, 0xFFFF_FFF0, 0xFFFF_0033, 0xFFFF_FEFE], width: 4, wide: true)
    let raw = PreviewExposure.measure(colorful, raw: true)
    try check(raw.clippedFraction > 0 && raw.highlightFraction(raw: true) == nil, "Unverified RAW highlights")
    for auto in [true, false] {
        let before = try pixels(raw.render(colorful, automatic: auto, warnings: false, raw: true))
        let after = try pixels(raw.render(colorful, automatic: auto, warnings: true, raw: true))
        try check(before == after, "Preview-only RAW warning")
    }

    // A bright, flat ceiling after the recovery pull survives. Textured
    // whites, a small glint and a single saturated channel stay clear.
    let w = 64, h = 48
    let flat = SIMD4<Float>(0.42, 0.42, 0.42, 1)
    var linear = [SIMD4<Float>](repeating: SIMD4(0.11, 0.11, 0.11, 1), count: w * h)
    for y in 4..<18 {
        for x in 37..<58 {
            let v: Float = (x + y).isMultiple(of: 2) ? 0.42 : 0.395
            linear[y * w + x] = SIMD4(v, v, v, 1)
            linear[(y + 22) * w + x] = SIMD4(0.42, 0.34, 0.29, 1)
        }
    }
    for y in 26..<29 { for x in 4..<7 { linear[y * w + x] = flat } }
    try check(RAWHighlights.detect(linear, width: w, height: h) == .clear, "Spurious RAW risk")
    for y in 4..<18 { for x in 4..<22 { linear[y * w + x] = flat } }
    // A brighter isolated reflection cannot set the threshold for the rest.
    for y in 35..<38 { for x in 3..<6 { linear[y * w + x] = SIMD4(0.55, 0.55, 0.55, 1) } }
    guard let map = RAWHighlights.detect(linear, width: w, height: h) else { throw Failure(name: "No map") }
    try check(map.valid && map.fraction == 192.0 / Double(w * h), "Area of broad RAW highlight")
    let testRAW = directory.appending(path: "synthetic.nef")
    let canvas = try image(Array(repeating: 0xFFFF_FFFF, count: w * h * 4), width: 2 * w, wide: true)
    var probes = 0
    let base = DisplayFrame(canvas, mode: DisplayMode(automatic: false, warnings: false),
                            fullSize: true, url: testRAW) { _ in probes += 1; return map }
    guard let overlay = DisplayFrame(marking: base) else { throw Failure(name: "No RAW overlay") }
    let mask = try pixels(overlay.image)
    try check(probes == 1 && base.image === canvas && overlay.original === canvas && overlay.noise == base.noise
              && overlay.exposure == base.exposure && overlay.exposure.recoveryRisk == map.fraction
              && overlay.image.colorSpace?.name == CGColorSpace.displayP3, "J altered RAW measurements")
    for i in mask.indices {
        let expected = (10..<42).contains(i % (w * 2)) && (10..<34).contains(i / (w * 2))
        try check(mask[i] == (expected ? 0xFFFF_0000 : 0xFFFF_FFFF), "Mask position or color")
    }
    let unavailable = DisplayFrame(canvas, mode: overlay.mode, fullSize: true, url: testRAW) { _ in nil }
    try check(unavailable.image === canvas && unavailable.exposure.recoveryRisk == nil,
              "Missing probe treated as known RAW risk")
    let clear = DisplayFrame(canvas, mode: overlay.mode, fullSize: true, url: testRAW) { _ in .clear }
    guard let saved = RAWPreview(clear), let restored = DisplayFrame(stored: saved) else {
        throw Failure(name: "Could not reload a clear warning with auto exposure off")
    }
    try check(restored.image === restored.original && restored.exposure.recoveryRisk == 0, "Empty mask cache")
    let corrupt = RAWHighlights(width: w, height: h, runs: [.init(row: h, start: 0, end: 4)])
    try check(!corrupt.valid && corrupt.marking(canvas) === canvas &&
              RAWHighlights.detect(Array(repeating: .zero, count: w * h), width: w, height: h) == nil,
              "Invalid highlight data")

    // A bright scene with intact detail should not become grey, nor a
    // dark background wash out a subject that is already properly exposed.
    let wedding = try image(Array(repeating: 0xFFE7_E7E7, count: 100))
    let lowKey = try image(Array(repeating: 0xFF15_1515, count: 70) + Array(repeating: 0xFFD8_B9A4, count: 30))
    try check(PreviewExposure.measure(wedding, raw: true).ev == 0, "Bright dress darkened")
    try check(PreviewExposure.measure(lowKey, raw: true).ev == 0, "Dark background dominated")
    try check(PreviewExposure.measure(white).ev == 0, "Clipped JPEG rendered gray")

    // Two equally sized faces on opposite diagonals, in very different light.
    // A clipped background must not dictate the exposure of the nearer face.
    func subject(_ rect: CGRect, object: CGRect? = nil) -> MeteringSubject {
        MeteringSubject(Region(rect: rect, face: object == nil, sharpness: 0.5,
                               eyes: "", hint: "", meteringRect: object))
    }
    let shaded = subject(CGRect(x: 0.125, y: 0.125, width: 0.25, height: 0.25))
    let lit = subject(CGRect(x: 0.625, y: 0.625, width: 0.25, height: 0.25))
    let distant = subject(CGRect(x: 0.75, y: 0.75, width: 0.0625, height: 0.0625))
    var backlight = [UInt32](repeating: 0xFFFF_FFFF, count: 128 * 128)
    for y in 16..<48 {
        for x in 16..<48 {
            backlight[y * 128 + x] = 0xFF3C_3C3C
            backlight[(y + 64) * 128 + x + 64] = 0xFFFA_FAFA
        }
    }
    let backlit = try image(backlight, width: 128, wide: true)
    func reading(_ subjects: [MeteringSubject]) -> PreviewExposure {
        PreviewExposure.measure(backlit, raw: true, regions: subjects)
    }
    let global = reading([])
    let shadedEV = reading([shaded])
    let litEV = reading([lit])
    try check(global.ev < 0 && shadedEV.ev >= 2 && litEV.ev <= -2, "Meter the selected subject in both directions")
    try check(shadedEV.clippedFraction == 0.875 && global.clippedFraction == shadedEV.clippedFraction,
              "Subject metering hid highlights elsewhere")
    let pair = reading([shaded, lit])
    try check(pair == reading([lit, shaded]) && abs(pair.ev - (shadedEV.ev + litEV.ev) / 2) <= 0.11,
              "Exposure depends on face order")
    try check(abs(reading([shaded, distant]).ev - shadedEV.ev) < 0.25, "Distant bystander dominated")
    let object = subject(lit.rect, object: shaded.rect)
    try check(reading([object]).ev > 1 && reading([object, lit]) == litEV,
              "Use the salient object before the detail crop and prioritize faces")
    try check(reading([subject(.null), subject(.zero), subject(CGRect(x: 2, y: 2, width: 1, height: 1))]) == global,
              "Unusable regions should fall back to scene metering")

    // High midtones and a white dress, just below the old 80th-percentile
    // cut-off. The EV decision must not rely on exact 255 values.
    func greys(_ bins: [(Int, Int)]) throws -> CGImage {
        let pixels = bins.flatMap { value, count in
            Array(repeating: 0xFF00_0000 | UInt32(value) * 0x0001_0101, count: count)
        }
        return try image(pixels, wide: true)
    }
    let scene = [(156, 10), (179, 15), (204, 25), (216, 15), (224, 10), (229, 5), (251, 10), (254, 7)]
    let portrait = try greys(scene + [(255, 3)])
    let nearWhite = try greys(scene + [(254, 3)])
    let reduced = PreviewExposure.measure(portrait, raw: true)
    try check(reduced.ev == -0.9 && abs(reduced.clippedFraction - 0.10) < 0.0001,
              "Overexposed midtones and bright areas")
    try check(PreviewExposure.measure(nearWhite, raw: true).ev == reduced.ev
              && PreviewExposure.measure(nearWhite).ev < 0, "Correction required clipping")
    try check(reduced.render(portrait, automatic: false, warnings: false, raw: true) === portrait,
              "Optional darkening")
    let darker = try pixels(reduced.render(portrait, automatic: true, warnings: false, raw: true))
    try check(darker[45] & 255 < 204 && darker[99] & 255 < 255, "Negative EV in preview")
    let gentle = try greys([(114, 100)])
    try check(PreviewExposure.measure(gentle, raw: true).ev == 0.1, "Small correction discarded")
    let extremes = try greys([(251, 100)])
    try check(PreviewExposure.measure(extremes, raw: true).ev < 0, "Bright area without clipping")

    // Achromatic ramps should remain neutral across all preview settings.
    let ramp = try image((0...255).map { 0xFF00_0000 | UInt32($0) * 0x0001_0101 }, width: 256)
    for ev in [-3.0, -2.0, -1.5, -1.0, 0, 0.5, 1.0, 2.0, 3.0] {
        let tone = PreviewExposure(ev: ev, clippedFraction: 0)
        let values = try pixels(tone.render(ramp, automatic: true, warnings: false, raw: true))
        try check(
            values.allSatisfy { ($0 & 255) == (($0 >> 8) & 255) && ($0 & 255) == (($0 >> 16) & 255) },
            "Color cast in gray ramp")
    }

    // A large highlight area should reduce gain. Odd image height exercises
    // the last row in the parallel rendering path.
    var wide = [UInt32](repeating: 0xFF24_2424, count: 2000 * 1001)
    wide.replaceSubrange(0..<200000, with: repeatElement(UInt32(0xFFF6_F6F6), count: 200000))
    wide[wide.count - 1] = 0xFFFF_FFFF
    let frame = try image(wide, width: 2000)
    let limited = PreviewExposure.measure(frame)
    try check(limited.ev > 0 && !limited.strongCorrection, "Large highlight areas")
    let rendered = limited.render(frame, automatic: true, warnings: true)
    let output = try pixels(rendered)
    try check(rendered.width == 2000 && rendered.height == 1001 && output.last == 0xFFFF_0000, "Full resolution")
}
