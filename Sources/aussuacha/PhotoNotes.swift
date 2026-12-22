import SwiftUI

struct PhotoNotes: View {
    let model: Session
    let shot: Shot
    var notice: ExposureNotice? = nil
    var pending = false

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
           let rhs = FaceRating.score(alternative.analysis?.regions ?? []) {
            factors.append((Double(lhs - rhs) / 9, "höhere Gesichtsnote"))
        }
        guard let (difference, label) = factors.max(by: { $0.0 < $1.0 }), difference >= 0.045
        else { return "Enger Vergleich mit " + alternative.name }
        return label.prefix(1).uppercased() + label.dropFirst() + " als " + alternative.source.name
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            camera
                .padding(.horizontal, 14).padding(.vertical, 12)
            Divider()
            assessment
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color.primary.opacity(0.035))
            if let issue = shot.issue {
                Label(issue, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(tint(.warning))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 8)
            }
        }
        .frame(maxWidth: 330, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        .background(Color.panel)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
    }

    private var camera: some View {
        let exif = CameraReadout(shot.info)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7) {
                        Image(systemName: "camera").font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(exif.model)
                    }.fixedSize()
                    Text(exif.model).lineLimit(2).minimumScaleFactor(0.80).truncationMode(.middle)
                }
                .font(.system(size: 14, weight: .semibold))
                .help(shot.camera)
                Spacer(minLength: 0)
                if let date = shot.date {
                    Text(WallTime.time.string(from: date) + (shot.xmp.date == nil ? "" : " · XMP"))
                        .monospacedDigit().fixedSize().help(WallTime.stamp.string(from: date))
                }
                Button { model.showInfo = false } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("Bildinfo schließen").help("Bildinfo schließen · I")
            }.font(.system(size: 12))
            if exif.hasExposureData || notice?.iso != nil {
                let iso = notice?.iso.map { String($0) } ?? exif.iso
                let time = setting("Zeit", exif.exposure)
                let aperture = setting("Blende", exif.aperture)
                let sensitivity = setting("ISO", iso, warning: notice?.highISO == true)
                let focalLength = setting("Brennweite", exif.focalLength)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) {
                        time
                        aperture
                        sensitivity
                        focalLength
                    }.frame(minWidth: 230, idealWidth: 230)
                    VStack(spacing: 8) {
                        HStack(spacing: 5) {
                            time
                            aperture
                        }
                        HStack(spacing: 5) {
                            sensitivity
                            focalLength
                        }
                    }
                }
            }
            if let notice { CompactExposure(model: model, notice: notice, pending: pending) }
            HStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    Text(shot.name).fixedSize()
                    Text(shot.source.name).minimumScaleFactor(0.8).truncationMode(.middle)
                }.help(shot.name)
                Spacer(minLength: 0)
                if shot.info.width > 0 && shot.info.height > 0 {
                    Text("\(shot.info.width) × \(shot.info.height) px").monospacedDigit().fixedSize()
                }
            }.lineLimit(1).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.73))
        }
    }

    private func setting(_ name: String, _ value: String, warning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(name)
                if warning { Image(systemName: "exclamationmark.triangle.fill") }
            }
            .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.74)
            .foregroundStyle(warning ? tint(.check) : Color.primary.opacity(0.68))
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(0.72).foregroundStyle(warning ? tint(.check) : Color.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .help(warning ? "Hohe ISO · \(value)" : "\(name) · \(value)")
    }

    private var assessment: some View {
        let analysis = shot.analysis
        let faces = analysis?.regions.filter(\.face) ?? []
        let focus = Signal.focus(analysis?.features.first ?? .nan)
        let check = shot.prediction?.uncertain == true || analysis?.uncertain == true
            || faces.contains { [EyeStatus.closed, .visibleClosed, .mixed].contains($0.eyeStatus) }
        let details = explanation(faces, focus: focus.digits, check: check)
        return HStack(spacing: 12) {
            if let p = shot.prediction {
                Text("KI  \(p.stars) ★").monospacedDigit()
                if check {
                    ViewThatFits(in: .horizontal) {
                        Label("Prüfen", systemImage: "exclamationmark.triangle").fixedSize()
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .foregroundStyle(tint(.check))
                    .layoutPriority(-1)
                }
            } else {
                Text(shot.unreadable ? "Analyse nicht verfügbar" : "Analyse läuft …")
            }
            Spacer(minLength: 0)
            if focus.level != .unavailable {
                metric("scope", focus.digits, focus.level)
            }
            if let value = FaceRating.score(faces) {
                metric("faceid", String(value), Signal.face(faces))
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.primary.opacity(0.74))
        .lineLimit(1).minimumScaleFactor(0.80)
        .contentShape(Rectangle())
        .help(details)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(details)
    }

    private func metric(_ symbol: String, _ value: String, _ level: Signal) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(value).monospacedDigit().fontWeight(.semibold)
        }.foregroundStyle(tint(level))
    }

    private func explanation(_ faces: [Region], focus: String, check: Bool) -> String {
        var lines = [String]()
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
