import CoreGraphics
import Foundation

func runExposureTests(_ directory: URL) throws {
    struct Failure: LocalizedError {
        let name: String
        var errorDescription: String? { "Belichtungstest fehlgeschlagen – " + name }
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
        else { throw Failure(name: "Testbild") }
        return result
    }
    func pixels(_ image: CGImage) throws -> [UInt32] {
        var values = [UInt32](repeating: 0, count: image.width * image.height)
        try values.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: 4 * image.width, space: image.colorSpace ?? space, bitmapInfo: format)
            else { throw Failure(name: "Ausgabepixel") }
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
    try check(exposure.ev == 3 && exposure.strongCorrection, "Begrenzte Aufhellung")
    try check(exposure.clippedFraction == 0.005 && exposure.addedFraction == 0.005, "Getrennte Anteile")
    let data = try PropertyListEncoder().encode(exposure)
    let decoded = try PropertyListDecoder().decode(PreviewExposure.self, from: data)
    try check(decoded == exposure, "Zwischenspeicher")
    try check(exposure.render(dark, automatic: false, warnings: false) === dark, "Originalansicht")
    let lifted = try pixels(exposure.render(dark, automatic: true, warnings: false))
    let warned = try pixels(exposure.render(dark, automatic: true, warnings: true))
    let rawWarnings = try pixels(exposure.render(dark, automatic: false, warnings: true))
    var expected = pattern
    expected[2] = 0xFFFF_0000
    try check(rawWarnings == expected, "Warnung ohne Aufhellung")
    expected = lifted
    expected[2] = 0xFFFF_0000
    expected[83] = 0xFFFF_8800
    try check(warned == expected, "Warnfarben und Position")
    try check(lifted[83] == 0xFFFF_FFFF && lifted[98] < 0xFFFF_FFFF, "Lichterschutz")
    try check((94...97).contains(Int(lifted[0] & 255)), "Lineare Aufhellung um drei Blenden")
    let original = try pixels(dark)
    try check(original == pattern, "Quellbild verändert")

    let mid = try image([0xFF76_7676], width: 1)
    try check(PreviewExposure.measure(mid).ev == 0, "Mittleres Grau")
    let white = try image([0xFFFF_FFFF], width: 1)
    let bright = PreviewExposure.measure(white, raw: true)
    try check(
        bright.ev == -1.5 && bright.strongCorrection && bright.clippedFraction == 1 && bright.addedFraction == 0, "Helles Bild")
    let marked = try pixels(bright.render(white, automatic: true, warnings: true))
    try check(marked == [0xFFFF_0000], "Ursprüngliche Sättigung nach Abdunklung")
    let transparent = try image([0, 0x8000_0080], width: 2)
    let alpha = PreviewExposure.measure(transparent)
    let red = try pixels(alpha.render(transparent, automatic: false, warnings: true))
    try check(alpha.clippedFraction == 1 && red == [0, 0x8080_0000], "Transparenz")

    // RAW warnings describe nearly white, clipped display pixels only. Saturated
    // colour and yellow highlights still count in the default diagnostics.
    var colors = [UInt32](repeating: 0xFF20_2020, count: 800)
    colors[0] = 0xFFFF_FFFF
    colors[1] = 0xFFFF_FFF0
    colors[2] = 0xFFF0_FFFF
    colors[3] = 0xFFFF_F0FF
    colors[4] = 0xFFFF_FF00
    colors[5] = 0xFFFF_1928
    colors[6] = 0xFFFF_FEFE
    colors[7] = 0xFFFD_FDFD
    colors[8] = 0xFFFD_1928
    colors[9] = 0xFFFF_FFE0
    let colorful = try image(colors, wide: true)
    let raw = PreviewExposure.measure(colorful, raw: true)
    let standard = PreviewExposure.measure(try image(colors))
    try check(raw.ev == standard.ev && standard.clippedFraction == 8.0 / 800, "RAW verändert die Belichtung")
    try check(raw.clippedFraction == 3.0 / 800 && raw.addedFraction == 2.0 / 800, "RAW-Lichter getrennt")
    let before = try pixels(raw.render(colorful, automatic: false, warnings: true, raw: true))
    var expectedBefore = colors
    for i in [0, 1, 2] { expectedBefore[i] = 0xFFFF_0000 }
    try check(before == expectedBefore, "RAW-Farben vor der Automatik")
    let after = try pixels(raw.render(colorful, automatic: true, warnings: true, raw: true))
    var expectedAfter = try pixels(raw.render(colorful, automatic: true, warnings: false, raw: true))
    try check(
        expectedAfter == pixels(standard.render(try image(colors), automatic: true, warnings: false)),
        "RAW-Warnmodus beeinflusst die Tonkurve")
    for i in [0, 1, 2] { expectedAfter[i] = 0xFFFF_0000 }
    for i in [6, 7] { expectedAfter[i] = 0xFFFF_8800 }
    try check(after == expectedAfter, "RAW-Maske entspricht nicht den Anteilen")

    // A mostly clipped frame must remain diagnosable after darkening.
    var highKey = [UInt32](repeating: 0xFFFF_FFFF, count: 100)
    highKey[40] = 0xFFFE_FEFE
    let pale = try image(highKey)
    let highlights = PreviewExposure.measure(pale, raw: true)
    let paleMask = try pixels(highlights.render(pale, automatic: true, warnings: true, raw: true))
    try check(
        highlights.clippedFraction == 0.99 && highlights.addedFraction == 0
            && paleMask.filter { $0 == 0xFFFF_0000 }.count == 99 && paleMask[40] != 0xFFFF_0000,
        "Weiße RAW-Flächen und noch nicht gesättigte Tonwerte verwechselt")

    // A bright scene with intact detail should not become grey, nor a
    // dark background wash out a subject that is already properly exposed.
    let wedding = try image(Array(repeating: 0xFFE7_E7E7, count: 100))
    let lowKey = try image(Array(repeating: 0xFF15_1515, count: 70) + Array(repeating: 0xFFD8_B9A4, count: 30))
    try check(PreviewExposure.measure(wedding, raw: true).ev == 0, "Helles Kleid abgedunkelt")
    try check(PreviewExposure.measure(lowKey, raw: true).ev == 0, "Dunkler Hintergrund dominiert")
    try check(PreviewExposure.measure(white).ev == 0, "Ausgefressenes JPEG grau eingefärbt")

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
    try check(reduced.ev == -0.9 && reduced.clippedFraction == 0.03 && reduced.addedFraction == 0,
              "Überbelichtete Mitteltöne mit hellen Flächen")
    try check(PreviewExposure.measure(nearWhite, raw: true).ev == reduced.ev
              && PreviewExposure.measure(nearWhite).ev < 0, "Korrektur setzt Clipping voraus")
    try check(reduced.render(portrait, automatic: false, warnings: false, raw: true) === portrait,
              "Abschaltbare Abdunklung")
    let darker = try pixels(reduced.render(portrait, automatic: true, warnings: false, raw: true))
    try check(darker[45] & 255 < 204 && darker[99] & 255 < 255, "Negative EV im Vorschaubild")
    let gentle = try greys([(114, 100)])
    try check(PreviewExposure.measure(gentle, raw: true).ev == 0.1, "Kleine Korrektur verworfen")
    let extremes = try greys([(251, 100)])
    try check(PreviewExposure.measure(extremes, raw: true).ev < 0, "Sehr helle Fläche ohne Clipping")

    // Use separate native developments. Orange is based on the actual
    // result from the decoder. A flat gain table would predict other pixels.
    let first = try image([0xFFFF_FFFF, 0xFFFD_FDFD, 0xFF83_7365, 0xFFFF_0033], width: 4, wide: true)
    let second = try image([0xFFFF_FFFF, 0xFFFE_FEFE, 0xFFFF_FFFF, 0xFFFF_0033], width: 4, wide: true)
    let gain = PreviewExposure(ev: 0.8, clippedFraction: 0.25, addedFraction: 0)
    guard let mask = gain.developed(first, adjusted: second, warnings: true),
        let plain = gain.developed(first, adjusted: second, warnings: false)
    else { throw Failure(name: "Getrennte RAW-Entwicklungen") }
    try check(
        plain.0 === second && plain.1 == mask.1 && plain.1.addedFraction == 0.25
            && plain.1.clippedFraction == 0.25, "Originale und zusätzliche Lichter")
    try check(
        try pixels(mask.0) == [0xFFFF_0000, 0xFFFE_FEFE, 0xFFFF_8800, 0xFFFF_0033],
        "Warnmaske auf entwickelten RAW-Pixeln")
    try check(mask.0.colorSpace?.name == CGColorSpace.displayP3, "Farbraum der RAW-Vorschau")
    try check(gain.developed(white, adjusted: second, warnings: true) == nil, "Abweichende Bildmaße")

    let recovery = PreviewExposure(ev: -0.9, clippedFraction: 0, addedFraction: 0)
    let partly = try image([0xFFFF_FFFF, 0xFFFF_FFFF, 0xFFFA_FAFA, 0xFF60_6060], width: 4, wide: true)
    guard let recovered = recovery.developed(partly, adjusted: first, warnings: false),
        let overlay = recovery.developed(partly, adjusted: first, warnings: true)
    else { throw Failure(name: "Abgesenkte RAW-Entwicklung fehlt") }
    try check(recovered.1.clippedFraction == 0.5 && recovered.1.remainingFraction == 0.25
              && recovered.1.addedFraction == 0 && recovered.1 == overlay.1, "Verbleibende RAW-Lichter")
    try check(try pixels(overlay.0).prefix(2).allSatisfy { $0 == 0xFFFF_0000 }, "Ursprüngliche Warnmaske")

    // Achromatic ramps should remain neutral across all preview settings.
    let ramp = try image((0...255).map { 0xFF00_0000 | UInt32($0) * 0x0001_0101 }, width: 256)
    for ev in [-1.5, -1.0, 0, 0.5, 1.0, 2.0, 3.0] {
        let tone = PreviewExposure(ev: ev, clippedFraction: 0, addedFraction: 0)
        let values = try pixels(tone.render(ramp, automatic: true, warnings: false, raw: true))
        try check(
            values.allSatisfy { ($0 & 255) == (($0 >> 8) & 255) && ($0 & 255) == (($0 >> 16) & 255) },
            "Farbstich im Grauverlauf")
    }

    // A large highlight area should reduce gain. Odd image height exercises
    // the last row in the parallel rendering path.
    var wide = [UInt32](repeating: 0xFF24_2424, count: 2000 * 1001)
    wide.replaceSubrange(0..<200000, with: repeatElement(UInt32(0xFFF6_F6F6), count: 200000))
    wide[wide.count - 1] = 0xFFFF_FFFF
    let frame = try image(wide, width: 2000)
    let limited = PreviewExposure.measure(frame)
    try check(limited.ev > 0 && !limited.strongCorrection && limited.addedFraction == 0, "Flächige Lichter")
    let rendered = limited.render(frame, automatic: true, warnings: true)
    let output = try pixels(rendered)
    try check(rendered.width == 2000 && rendered.height == 1001 && output.last == 0xFFFF_0000, "Volle Auflösung")
}
