import SwiftUI

struct PhotoNotes: View {
    let model: Session
    let shot: Shot
    let readout: ImageReadout?
    let compact: Bool

    private var comparison: String? {
        guard let current = shot.prediction, let f = shot.analysis?.features, f.count >= 10 else { return nil }
        let others = (model.groups[shot.series] ?? []).filter { $0 !== shot && $0.prediction != nil }
        guard
            let alternative = others.first(where: { $0.prediction?.best == true })
                ?? others.max(by: { ($0.prediction?.strength ?? -1) < ($1.prediction?.strength ?? -1) }),
            let g = alternative.analysis?.features, g.count >= 10
        else { return nil }
        if !current.best { return "Favorit · " + alternative.name }
        var factors = [
            (f[0] - g[0], "mehr Motivschärfe"), (f[3] - g[3], "ausgewogenere Belichtung"),
            (f[4] - g[4], "stärkerer Bildaufbau"), (f[7] - g[7], "mehr Motivtrennung"),
        ]
        if let lhs = FaceRating.score(shot.analysis?.regions ?? []),
            let rhs = FaceRating.score(alternative.analysis?.regions ?? [])
        {
            factors.append((Double(lhs - rhs) / 9, "höhere Gesichtsnote"))
        }
        guard let (difference, label) = factors.max(by: { $0.0 < $1.0 }), difference >= 0.045
        else { return "Enger Vergleich mit " + alternative.name }
        return label.prefix(1).uppercased() + label.dropFirst() + " als " + alternative.source.name
    }
    var body: some View {
        let exif = CameraReadout(shot.info)
        let highISO = (Int(exif.iso) ?? 0) >= ExposureNotice.highISO
        let date = shot.date.map { WallTime.time.string(from: $0) + (shot.xmp.date == nil ? "" : " · XMP") }
        let dimensions = shot.info.width > 0 ? "\(shot.info.width) × \(shot.info.height) px" : nil
        let metadata = [shot.camera, shot.date.map { WallTime.stamp.string(from: $0) }, dimensions, shot.name]
            .compactMap { $0 }.joined(separator: "\n")

        HStack(spacing: compact ? 10 : 18) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: "camera").foregroundStyle(.secondary)
                    Text(exif.model).truncationMode(.middle)
                    if let date { Text(date).foregroundStyle(.secondary).fixedSize() }
                }
                .font(.system(size: 12, weight: .semibold))
                .help(metadata)
                HStack(spacing: compact ? 7 : 12) {
                    if exif.hasExposureData {
                        Text(exif.exposure)
                        Text(exif.aperture)
                        Text("ISO " + exif.iso)
                            .foregroundStyle(highISO ? tint(.check) : Color.primary)
                            .help(highISO ? "Hohe ISO · " + exif.iso : "ISO " + exif.iso)
                        Text(exif.focalLength)
                    } else {
                        Text(dimensions ?? "Keine EXIF-Daten").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: compact ? 13 : 15, weight: .semibold))
                .minimumScaleFactor(0.78)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider().frame(height: 38)
            VStack(alignment: .leading, spacing: 6) {
                assessment
                if model.showOriginal {
                    Text("Ohne Korrektur")
                } else if let readout {
                    CompactExposure(model: model, notice: readout.notice, pending: readout.pending)
                } else {
                    Text(shot.unreadable ? "Keine Messwerte" : "Messwerte …").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1).monospacedDigit().font(.system(size: 12, weight: .medium))
    }

    private var assessment: some View {
        let analysis = shot.analysis
        let faces = analysis?.regions.filter(\.face) ?? []
        let focus = Signal.focus(analysis?.features.first ?? .nan)
        let check =
            shot.prediction?.uncertain == true || analysis?.uncertain == true
            || faces.contains { [EyeStatus.closed, .visibleClosed, .mixed].contains($0.eyeStatus) }
        let details = explanation(faces, focus: focus.digits, check: check)
        return HStack(spacing: compact ? 7 : 12) {
            if let issue = shot.issue {
                Label(issue, systemImage: "exclamationmark.triangle.fill").foregroundStyle(tint(.warning))
            } else if analysis == nil {
                Text(shot.unreadable ? "Analyse nicht verfügbar" : "Analyse läuft …")
            } else {
                metric("scope", "Schärfe", focus.digits, focus.level)
                if let value = FaceRating.score(faces) {
                    metric("faceid", "Gesicht", String(value), Signal.face(faces))
                }
                if check {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(tint(.check))
                }
            }
        }
        .font(.system(size: 12, weight: .semibold)).minimumScaleFactor(0.85)
        .contentShape(Rectangle())
        .help(details)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(details)
    }

    private func metric(_ symbol: String, _ label: String, _ value: String, _ level: Signal) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint(level))
            Text(label)
            Text(value).fontWeight(.bold).foregroundStyle(tint(level))
        }
    }

    private func explanation(_ faces: [Region], focus: String, check: Bool) -> String {
        var lines = [shot.issue].compactMap { $0 }
        if let prediction = shot.prediction {
            let action = prediction.keep ? "Behalten" : "Zurückstellen"
            lines.append("KI · \(prediction.stars) ★ · " + action + (check ? " · Prüfen" : ""))
            if !prediction.reason.isEmpty && prediction.reason != action { lines.append(prediction.reason) }
        } else {
            lines.append(shot.unreadable ? "Analyse nicht verfügbar" : "Analyse läuft …")
        }
        if focus != "–" { lines.append("Schärfe \(focus)/9") }
        if !faces.isEmpty { lines.append(FaceRating.detail(faces)) }
        if let analysis = shot.analysis { lines += Self.extraHints(analysis.hints) }
        if let comparison { lines.append(comparison) }
        return lines.joined(separator: "\n")
    }

    static func extraHints(_ hints: [String]) -> [String] {
        let duplicates: Set<String> = [
            "Motiv scharf", "Schärfe prüfen", "Wenig Details am Motiv",
            "Augen prüfen", "Augen wohl offen", "Mögliches Lächeln",
        ]
        return hints.filter { !duplicates.contains($0) }
    }

    private func tint(_ level: Signal) -> Color {
        switch level {
        case .good: .theme(NSColor(srgbRed: 0.03, green: 0.47, blue: 0.33, alpha: 1), .systemMint)
        case .check: .theme(NSColor(srgbRed: 0.61, green: 0.31, blue: 0.00, alpha: 1), .systemYellow)
        case .warning:
            .theme(
                NSColor(srgbRed: 0.74, green: 0.055, blue: 0.13, alpha: 1),
                NSColor(srgbRed: 1, green: 0.46, blue: 0.5, alpha: 1))
        default: .appBlue
        }
    }
}
