import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

func runImagingTests(_ directory: URL) throws {
    struct Failure: LocalizedError {
        var name: String
        var errorDescription: String? { "Bildtest fehlgeschlagen – " + name }
    }
    func check(_ condition: Bool, _ name: String) throws {
        if !condition { throw Failure(name: name) }
    }
    func eye(_ width: CGFloat, _ height: CGFloat) -> [CGPoint] {
        [
            CGPoint.zero, CGPoint(x: width / 2, y: height / 2), CGPoint(x: width, y: 0),
            CGPoint(x: width / 2, y: -height / 2),
        ]
    }
    let open = eye(12, 3.5)
    let closed = eye(12, 0.8)
    let small = eye(8, 2.4)
    func status(_ left: [CGPoint], _ right: [CGPoint], _ yaw: Double, _ confidence: Float = 0.85) -> EyeStatus {
        Imaging.assessEyes(left: left, right: right, yaw: yaw, confidence: confidence).status
    }
    try check(status(open, open, 0) == .open && status(open, closed, 0) == .mixed
              && status(closed, closed, 0) == .closed, "Frontaler Blick")
    try check(
        status(open, closed, 1) == .visibleOpen && status([], small, -0.85) == .visibleOpen,
        "Seitlicher Blick in beide Richtungen")
    try check(
        status(closed, open, 1) == .visibleClosed && status([], closed, -0.82) == .visibleClosed,
        "Geschlossenes sichtbares Auge")
    try check(
        status([], open, 0) == .visibleOpen && status(open, [], 1.5) == .uncertain,
        "Unvollständige Messung")
    try check(
        status([], [], 0) == .unavailable && status(small, small, 0, 0.50) == .unavailable
            && status(eye(3, 1), [], 1) == .unavailable, "Fehlende, zu kleine oder unzuverlässige Augen")
    let tilted = open.map { $0.applying(CGAffineTransform(rotationAngle: 0.48)) }
    try check(status(tilted, tilted, 0) == .open, "Geneigtes Gesicht")
    let dir = directory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("Orientierung.jpg")
    guard
        let ctx = CGContext(
            data: nil, width: 960, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Failure(name: "Bitmap") }
    ctx.setFillColor(gray: 0.36, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 960, height: 640))
    guard let plain = ctx.makeImage() else { throw Failure(name: "Leeres Testbild") }
    // Textured subject in upper right. No assumption that the center is sharp.
    ctx.setFillColor(red: 0.91, green: 0.72, blue: 0.16, alpha: 1)
    ctx.fillEllipse(in: CGRect(x: 665, y: 365, width: 220, height: 214))
    for j in 0..<18 {
        for i in 0..<16 {
            ctx.setFillColor(gray: (i + j).isMultiple(of: 2) ? 0.1 : 0.95, alpha: 1)
            ctx.fill(CGRect(x: 695 + i * 10, y: 403 + j * 8, width: 10, height: 8))
        }
    }
    guard let image = ctx.makeImage(),
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw Failure(name: "JPEG anlegen") }
    let props: [CFString: Any] = [
        kCGImagePropertyOrientation: 6,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "NIKON Z 6"],
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: "2026:03:29 02:45:15",
            kCGImagePropertyExifBodySerialNumber: "123ABC",
        ],
    ]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    try check(CGImageDestinationFinalize(dest), "JPEG abschließen")
    let bytes = try Data(contentsOf: url)
    let info = Imaging.metadata(url)
    try check(info.width == 640 && info.height == 960, "EXIF-Ausrichtung")
    try check(info.serial == "123ABC" && info.model == "NIKON Z 6", "Seriennummer und Modell")
    try check(info.date == ISO8601DateFormatter().date(from: "2026-03-29T02:45:15Z"), "Wanduhrzeit")
    let preview = Imaging.image(url, maxSize: 480)
    try check(preview?.width == 320 && preview?.height == 480, "Vorschauformat")
    guard let full = Imaging.image(url, maxSize: nil) else { throw Failure(name: "Volle Auflösung") }
    try check(full.width == 640 && full.height == 960, "Originalabmessungen")
    let patch = Imaging.crop(full, rect: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
    try check(patch?.width == 320 && patch?.height == 480, "Originalausschnitt")
    try check(Imaging.crop(full, rect: CGRect(x: 2, y: 2, width: 1, height: 1)) == nil, "Ungültiger Ausschnitt")
    try check(try Data(contentsOf: url) == bytes, "Original erhalten")

    // A crisp background must not rescue a soft eye. The selected region
    // uses top-left coordinates, Vision supplies bottom-left contours.
    let nativeSize = CGSize(width: image.width, height: image.height)
    let target = CGRect(x: 0.72, y: 0.14, width: 0.17, height: 0.23)
    let points = open.map { CGPoint(x: 731 + $0.x * 4, y: 482 + $0.y * 4) }
    let blurred = CIImage(cgImage: image).applyingGaussianBlur(sigma: 3.4)
    let softened = blurred.cropped(to: CGRect(x: 688, y: 393, width: 172, height: 164))
        .composited(over: CIImage(cgImage: image))
    guard let soft = CIContext().createCGImage(softened, from: softened.extent),
          let clearFace = EyeSharpness.measure(image, box: target, contours: [points], size: nativeSize),
          let softFace = EyeSharpness.measure(soft, box: target, contours: [points], size: nativeSize),
          let clearEye = clearFace.eyes, let softEye = softFace.eyes
    else { throw Failure(name: "Messbare Augenpartie") }
    try check(clearEye > 0.75 && softEye < 0.43 && softFace.focus < 0.45,
              "Schärfe der Umgebung überdeckt weiche Augen")
    try check(EyeSharpness.measure(image, box: target, contours: [points, []], size: nativeSize)?.eyes == clearEye,
              "Verdecktes Auge verändert die Schärfe")
    try check(EyeSharpness.measure(plain, box: target, contours: [points], size: nativeSize) == nil
              && EyeSharpness.measure(image, box: target, contours: [], size: nativeSize)?.eyes == nil
              && EyeSharpness.measure(image, box: target, contours: [points], size: CGSize(width: 640, height: 960)) == nil,
              "Flache, fehlende oder verdrehte Messbereiche")
    let texture = CGRect(x: 0.05, y: 0.72, width: 0.25, height: 0.28)
    let subject = CGRect(x: 0.42, y: 0.35, width: 0.21, height: 0.36)
    let attention = CGRect(x: 0.31, y: 0.14, width: 0.41, height: 0.62)
    try check(Imaging.primaryObject([(texture, 0.51), (subject, 0.46)], attention: attention) == subject
              && Imaging.primaryObject([(subject, 0.46), (texture, 0.51)], attention: attention) == subject
              && Imaging.primaryObject([], attention: attention) == attention,
              "Randstruktur verdrängt das Hauptmotiv")
    let hot = Imaging.analyze(image)
    let blank = Imaging.analyze(plain)
    guard let main = hot.regions.first else { throw Failure(name: "Kein Motiv") }
    try check(main.rect.midX > 0.60 && main.rect.midY < 0.48, "Außermittige Struktur")
    try check(hot.score > blank.score && blank.score < 0.30, "Qualitätsabstufung")
    try check(hot.features.count == 26 && hot.features.allSatisfy { (0...1).contains($0) }, "Merkmale")
    let encoded = try PropertyListEncoder().encode(hot)
    let decoded = try PropertyListDecoder().decode(Analysis.self, from: encoded)
    try check(hot.distance(to: decoded) == 0 && hot.distance(to: blank) > 0, "Ähnlichkeit und Cache")
}
