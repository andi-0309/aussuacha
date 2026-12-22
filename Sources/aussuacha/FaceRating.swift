import Foundation
import CoreImage
import Vision

/// Ten equal bands for the display only. Keep the unrounded measurements
/// for group averages, learning and the actual keep decision.
enum RatingScale {
    static func digit(_ value: Double) -> Int? {
        guard value.isFinite else { return nil }
        return min(9, Int((min(1, max(0, value)) * 10).nextUp))
    }
}

/// Measure each person separately. Unobserved eyes have no weight and
/// a smile can add at most two points without hiding a blink.
enum FaceRating {
    static func eye(_ region: Region) -> Double? {
        guard region.face else { return nil }
        let value = region.eyeValue.flatMap { (0...1).contains($0) ? $0 : nil }
        switch region.eyeStatus {
        case .unavailable, .uncertain: return nil
        case .mixed: return 0.5
        case .open, .visibleOpen: return value ?? 0.9
        case .closed, .visibleClosed: return value ?? 0.10
        }
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    static func eyeMean(_ regions: [Region]) -> Double? {
        mean(regions.compactMap(eye))
    }

    static func smileMean(_ regions: [Region]) -> Double? {
        mean(regions.filter(\.face).compactMap(\.smile).filter { (0...1).contains($0) })
    }

    private static func expression(_ region: Region, conservative: Bool) -> Double? {
        guard let value = eye(region) else { return nil }
        let smile = region.smile ?? 0.5
        let bonus = (0.5...1).contains(smile) ? (smile - 0.5) * 0.4 : 0
        switch region.eyeStatus {
        case .open, .visibleOpen:
            return min(1, 0.70 + max(0, value - 0.6) * 0.25 + bonus)
        case .mixed:
            return 0.45 + bonus * 0.5
        case .closed, .visibleClosed:
            let blink = min(0.2, value * 0.75 + bonus * 0.20)
            // Lid landmarks alone can confuse a squint with a blink. Give
            // smiling faces partial credit only for a remaining lid gap.
            // Retain the eye warning and conservative evidence for selection.
            guard !conservative, region.eyeValue != nil else { return blink }
            let gap = min(1, max(0, (value - 0.10) / 0.07))
            let smileEvidence = min(1, max(0, (bonus - 0.06) / 0.08))
            return blink + gap * smileEvidence * (0.57 + bonus - blink)
        case .uncertain, .unavailable: return nil
        }
    }

    /// The selection model uses both expression and technical evidence.
    /// Keep this value compatible with existing on-disk analyses.
    static func selectionQuality(_ regions: [Region]) -> Double? {
        mean(regions.compactMap { region -> Double? in
            guard let expression = expression(region, conservative: true) else { return nil }
            guard let focus = region.eyeSharpness, (0...1).contains(focus) else { return expression }
            return min(expression, expression * 0.65 + focus * 0.35, 0.10 + focus)
        })
    }

    /// The visible number describes expression alone. The focus arc and
    /// adjacent crosshair already communicate the independent sharpness.
    static func score(_ regions: [Region]) -> Int? {
        mean(regions.compactMap { expression($0, conservative: false) }).flatMap(RatingScale.digit)
    }

    static func summary(_ regions: [Region]) -> String {
        let faces = regions.filter(\.face)
        guard faces.count > 1 else { return "Gesicht" }
        let flagged = faces.filter {
            $0.eyeStatus == .closed || $0.eyeStatus == .visibleClosed || $0.eyeStatus == .mixed
        }.count
        return flagged == 0 ? "Gesichter" : "Gesichter · \(flagged) prüfen"
    }

    static func detail(_ regions: [Region]) -> String {
        let faces = regions.filter(\.face)
        let label = faces.count > 1 ? "Gesichter" : "Gesicht"
        guard let value = score(faces) else { return "\(label) –" }
        let measured = faces.compactMap(eye).count
        let count = measured < faces.count ? " · \(measured) von \(faces.count)" : ""
        return "\(summary(faces)) · \(value)/9" + count
    }
}

enum SmileAssessment {
    // Match a second local expression detector to Vision's face boxes only
    // when the correspondence is unambiguous in both directions.
    static func confirmations(_ faces: [VNFaceObservation], in image: CGImage) -> Set<Int> {
        guard !faces.isEmpty,
            let detector = CIDetector(ofType: CIDetectorTypeFace, context: nil,
                                      options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        else { return [] }
        let rects = faces.map { VNImageRectForNormalizedRect($0.boundingBox, image.width, image.height) }
        var hits = [Int: [Bool]]()
        let features = detector.features(in: CIImage(cgImage: image), options: [CIDetectorSmile: true])
        for case let face as CIFaceFeature in features {
            let b = face.bounds
            let matches = rects.indices.filter { i in
                let a = rects[i], overlap = a.intersection(b)
                guard !overlap.isEmpty else { return false }
                let area = overlap.width * overlap.height
                return area / (a.width * a.height + b.width * b.height - area) >= 0.35
            }
            if matches.count == 1 { hits[matches[0], default: []].append(face.hasSmile) }
        }
        return Set(hits.compactMap { $0.value == [true] ? $0.key : nil })
    }

    // Work in the tilted mouth's own frame. Raised corners on both lip
    // contours matter; a wide-open mouth by itself is not a smile.
    static func estimate(
        outer: [CGPoint], inner: [CGPoint], width: CGFloat, roll: Double, yaw: Double,
        confidence: Float, confirmed: Bool
    ) -> Double? {
        let side = abs(yaw) >= 0.75
        guard abs(yaw) < 1.32, roll.isFinite, confidence >= (side ? 0.70 : 0.60),
            outer.count >= 6, width >= 24
        else { return nil }
        let c = cos(roll), s = sin(roll)
        func along(_ p: CGPoint) -> Double { p.x * c + p.y * s }
        guard let a = outer.min(by: { along($0) < along($1) }),
              let b = outer.max(by: { along($0) < along($1) }) else { return nil }
        let dx = b.x - a.x, dy = b.y - a.y
        let distance = hypot(dx, dy)
        guard distance >= max(side ? 12 : 10, width * 0.16), distance <= width * 0.85 else { return nil }
        func curve(_ points: [CGPoint]) -> Double? {
            guard points.count >= 4 else { return nil }
            let v = points.map { (dx * ($0.y - a.y) - dy * ($0.x - a.x)) / (distance * distance) }
            guard let low = v.min(), let high = v.max(), high - low <= 0.95 else { return nil }
            return -(high + low) * 0.5
        }
        guard let bend = curve(outer) else { return nil }
        let inside = curve(inner)
        if side && inside == nil { return nil }
        let threshold = side ? 0.15 : 0.075
        let aligned = (inside ?? 0) >= (side ? 0.10 : 0.04)
        guard bend >= threshold && (aligned || confirmed) else { return 0.5 }
        let strength = min(1, (bend - threshold) / 0.14)
        let evidence = (confirmed && aligned ? 0.25 : 0.15) + 0.25 * strength
        return 0.5 + evidence * (side ? 0.85 : 1)
    }
}
