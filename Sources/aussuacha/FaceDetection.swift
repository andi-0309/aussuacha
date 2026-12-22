import Foundation
import ImageIO
import Vision

/// Vision supplies the bounding boxes in normalized, full-image coordinates
/// even for a request with a region of interest. All landmarks are computed
/// on the original image, once per surviving face.
enum FaceDetection {
    private struct Hit {
        let face: VNFaceObservation
        let primary: Bool
        let mirrored: Bool
        let confidence: Float
        let clipped: Bool

        var quality: Float { confidence - (clipped ? 0.16 : 0) }
    }

    private static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// A profile and its frontal estimate can differ in size and position.
    /// Use the intersection over the smaller box as well as center proximity.
    private static func sameFace(_ a: CGRect, _ b: CGRect) -> Bool {
        let common = a.intersection(b)
        guard !common.isEmpty else { return false }
        let smaller = min(a.width * a.height, b.width * b.height)
        let dx = abs(a.midX - b.midX) / max(a.width, b.width)
        let dy = abs(a.midY - b.midY) / max(a.height, b.height)
        return common.width * common.height >= smaller * 0.46 || dx * dx + dy * dy < 0.14
    }

    static func detect(_ image: CGImage, handler: VNImageRequestHandler)
        -> (faces: [VNFaceObservation], success: Bool)
    {
        var hits: [Hit] = []
        func scan(_ source: VNImageRequestHandler, roi: CGRect, primary: Bool = false, mirrored: Bool = false)
            -> Bool
        {
            let request = VNDetectFaceRectanglesRequest()
            request.revision = VNDetectFaceRectanglesRequestRevision3
            request.regionOfInterest = roi
            do { try source.perform([request]) } catch { return false }
            for result in request.results ?? [] {
                let b = result.boundingBox
                let visible = b.intersection(unit)
                guard result.confidence >= 0.40, !visible.isEmpty,
                    min(visible.width * CGFloat(image.width), visible.height * CGFloat(image.height)) >= 15
                else { continue }

                // A tile cutting through a head can shift its estimated
                // center and angle. Prefer a complete view when available.
                let clipped =
                    (roi.minX > 0 && b.minX < roi.minX + 0.005)
                    || (roi.minY > 0 && b.minY < roi.minY + 0.005)
                    || (roi.maxX < 1 && b.maxX > roi.maxX - 0.005)
                    || (roi.maxY < 1 && b.maxY > roi.maxY - 0.005)
                let face: VNFaceObservation
                if mirrored {
                    let original = CGRect(x: 1 - b.maxX, y: b.minY, width: b.width, height: b.height)
                    face = VNFaceObservation(
                        requestRevision: request.revision, boundingBox: original,
                        roll: result.roll.map { NSNumber(value: -$0.doubleValue) },
                        yaw: result.yaw.map { NSNumber(value: -$0.doubleValue) },
                        pitch: result.pitch)
                } else {
                    face = result
                }
                hits.append(
                    Hit(
                        face: face, primary: primary, mirrored: mirrored,
                        confidence: result.confidence, clipped: clipped))
            }
            return true
        }

        let success = scan(handler, roi: unit, primary: true)
        let sparse = hits.count < 2
        if min(image.width, image.height) >= 160 {
            // Recover small faces even if the initial detector only saw a
            // single portrait. The fifth window bridges both tile seams.
            for (x, y) in [(0.19, 0.19), (0, 0), (0.38, 0), (0, 0.38), (0.38, 0.38)] {
                _ = scan(handler, roi: CGRect(x: x, y: y, width: 0.62, height: 0.62))
            }
            if sparse {
                // A horizontal flip can recover an asymmetric profile. The
                // orientation flag avoids creating another full bitmap.
                let mirror = VNImageRequestHandler(cgImage: image, orientation: .upMirrored)
                _ = scan(mirror, roi: unit, mirrored: true)
            }
        }
        guard !hits.isEmpty else { return ([], success) }

        // Keep one estimate from the clearest unobstructed view. Mirrored
        // boxes provide extra evidence but never replace a direct detection.
        let sorted = hits.sorted { a, b in
            if a.mirrored != b.mirrored { return !a.mirrored }
            return a.quality > b.quality
        }
        var groups: [[Hit]] = []
        for hit in sorted {
            if let i = groups.firstIndex(where: { sameFace($0[0].face.boundingBox, hit.face.boundingBox) }) {
                groups[i].append(hit)
            } else {
                groups.append([hit])
            }
        }
        let plausible = groups.filter { group in
            let hit = group[0]
            if group.contains(where: { $0.primary }) { return true }
            guard !hit.clipped else { return false }
            return hit.confidence >= (hit.mirrored ? 0.74 : 0.60) || group.count >= 2
        }
        guard !plausible.isEmpty else { return ([], success) }
        let request = VNDetectFaceLandmarksRequest()
        request.inputFaceObservations = plausible.map { $0[0].face }
        try? handler.perform([request])
        var annotated = request.results ?? []
        var faces: [VNFaceObservation] = []
        for group in plausible {
            let hit = group[0]
            let box = hit.face.boundingBox
            let face: VNFaceObservation
            if let i = annotated.firstIndex(where: { sameFace(box, $0.boundingBox) }) {
                face = annotated.remove(at: i)
            } else {
                face = hit.face
            }
            // Do not turn an isolated weak tile or mirror hit into a
            // portrait without independent evidence in the original pixels.
            if !group.contains(where: { $0.primary }) {
                let required: Float = hit.mirrored ? 0.68 : (group.count > 1 ? 0.38 : 0.56)
                guard let landmarks = face.landmarks, landmarks.confidence >= required,
                    landmarks.leftEye != nil || landmarks.rightEye != nil
                else { continue }
            }
            if !faces.contains(where: { sameFace($0.boundingBox, face.boundingBox) }) {
                faces.append(face)
            }
        }
        faces.sort {
            let a = $0.boundingBox
            let b = $1.boundingBox
            return a.midX == b.midX ? a.midY > b.midY : a.midX < b.midX
        }
        return (faces, success)
    }
}
