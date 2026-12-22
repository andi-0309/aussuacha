import CoreImage
import Vision

/// Recheck difficult landmarks on two local views. Contrast in display
/// space keeps dark eyes and the rims of glasses visible on a shaded face.
enum EyeRefinement {
    private static let context = CIContext(options: [
        .cacheIntermediates: false, .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    ])

    static func refine(_ face: VNFaceObservation, in image: CGImage, initial: Imaging.EyeReading)
        -> Imaging.EyeReading
    {
        let closed = initial.status == .closed || initial.status == .visibleClosed
        let open = initial.status == .open || initial.status == .visibleOpen
        guard open || closed || initial.status == .uncertain || initial.status == .unavailable else {
            return initial
        }
        let confidence = face.landmarks?.confidence ?? 0
        if open && initial.value >= 0.65 && confidence >= 0.70 { return initial }
        if closed && initial.value <= 0.08 && confidence >= 0.80 { return initial }

        let box = VNImageRectForNormalizedRect(face.boundingBox, image.width, image.height)
        let yaw = face.yaw?.doubleValue ?? 0
        guard min(box.width, box.height) >= 38, abs(yaw) < 1.36 else { return initial }
        // Vision and the returned eye points use a bottom-left origin. Only
        // CGImage.cropping takes a rectangle measured down from the top.
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let area = box.insetBy(dx: -0.42 * box.width, dy: -0.42 * box.height).integral.intersection(bounds)
        guard !area.isEmpty else { return initial }
        let crop = CGRect(x: area.minX, y: bounds.height - area.maxY, width: area.width, height: area.height)
        guard let source = image.cropping(to: crop) else { return initial }
        let scale = 320 / max(area.width, area.height)
        let target = CGSize(width: (area.width * scale).rounded(), height: (area.height * scale).rounded())
        let local = CIImage(cgImage: source).transformed(
            by: CGAffineTransform(scaleX: target.width / area.width, y: target.height / area.height))

        // Redetect independently, including the face box. A nearby person's
        // eyes or a change from profile to frontal must not count as a vote.
        func read(mirrored: Bool) -> Imaging.EyeReading? {
            let bitmap: CGImage
            if !mirrored && max(image.width, image.height) > 1600 && max(area.width, area.height) <= 480 {
                // A larger source already gives new evidence without filtering.
                bitmap = source
            } else {
                let view = local.applyingFilter(
                    "CIColorControls",
                    parameters: [kCIInputContrastKey: mirrored ? 1.10 : 1.30, kCIInputSaturationKey: 0.15])
                guard let frame = context.createCGImage(view, from: CGRect(origin: .zero, size: target)) else {
                    return nil
                }
                bitmap = frame
            }
            let size = CGSize(width: bitmap.width, height: bitmap.height)
            let request = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(cgImage: bitmap, orientation: mirrored ? .upMirrored : .up)
            do { try handler.perform([request]) } catch { return nil }
            let matches = (request.results ?? []).filter { hit in
                let b = hit.boundingBox
                let found = CGRect(
                    x: area.minX + (mirrored ? 1 - b.maxX : b.minX) * area.width,
                    y: area.minY + b.minY * area.height,
                    width: b.width * area.width, height: b.height * area.height)
                let overlap = found.intersection(box)
                guard !overlap.isEmpty else { return false }
                let common = overlap.width * overlap.height
                return common >= 0.52 * (found.width * found.height + box.width * box.height - common)
                    && abs(found.midX - box.midX) < 0.20 * box.width
                    && abs(found.midY - box.midY) < 0.20 * box.height
            }
            guard matches.count == 1, let hit = matches.first, let landmarks = hit.landmarks,
                landmarks.confidence >= 0.70, let angle = hit.yaw?.doubleValue
            else { return nil }
            let pose = mirrored ? -angle : angle
            guard abs(pose - yaw) < 0.5, (abs(pose) >= 0.5) == (abs(yaw) >= 0.5) else { return nil }
            func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
                (region?.pointsInImage(imageSize: size) ?? []).map { p in
                    CGPoint(
                        x: area.minX + (mirrored ? size.width - p.x : p.x) * area.width / size.width,
                        y: area.minY + p.y * area.height / size.height)
                }
            }
            // Assess after undoing the scale so interpolation cannot promote
            // a tiny or obscured eye above the native minimum width.
            let result = Imaging.assessEyes(
                left: points(mirrored ? landmarks.rightEye : landmarks.leftEye),
                right: points(mirrored ? landmarks.leftEye : landmarks.rightEye),
                yaw: yaw, confidence: landmarks.confidence)
            guard !result.points.isEmpty, abs(result.value - 0.5) >= 0.12,
                [.open, .visibleOpen, .closed, .visibleClosed].contains(result.status)
            else { return nil }
            return result
        }

        guard let first = read(mirrored: false), let second = read(mirrored: true),
            first.status == second.status,
            let a = center(first.points), let b = center(second.points),
            box.contains(a), box.contains(b), hypot(a.x - b.x, a.y - b.y) <= box.width * 0.08
        else { return initial }
        if open || closed {
            // A clear contradiction can flag a suspected blink for review,
            // but never turn an observed closed eye directly into an open one.
            guard (first.value > 0.5) != open else { return initial }
            return Imaging.EyeReading(status: .uncertain, value: 0.5, points: initial.points, split: initial.split)
        }
        return abs(first.value - 0.5) <= abs(second.value - 0.5) ? first : second
    }

    private static func center(_ points: [CGPoint]) -> CGPoint? {
        guard !points.isEmpty else { return nil }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }
}
