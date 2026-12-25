import SwiftUI

struct FacePlacement {
    let box: CGRect
    let marker: CGPoint
    private let bounds: CGRect
    private static let inset = CGSize(width: 14, height: 13)
    static let labelSize = CGSize(width: 77, height: 24)
    private static let gap: CGFloat = 19

    // Shared with the image's click handler. Include the enlarged hover state
    // and limit the target to the photograph itself.
    var hit: CGRect {
        CGRect(origin: marker, size: .zero)
            .insetBy(dx: -Self.inset.width, dy: -Self.inset.height)
            .intersection(bounds)
    }

    init(_ region: CGRect, picture: CGRect, viewport: CGRect? = nil) {
        box = CGRect(
            x: picture.minX + region.minX * picture.width,
            y: picture.minY + region.minY * picture.height,
            width: region.width * picture.width, height: region.height * picture.height)
        let visible = viewport.map { picture.intersection($0) } ?? picture
        // Keep edge markers visible while panning. A face that leaves the
        // viewport must not leave a floating assessment at the window edge.
        bounds = visible.intersects(box) ? visible : picture
        let dx = min(Self.inset.width, bounds.width / 2)
        let dy = min(Self.inset.height, bounds.height / 2)
        marker = CGPoint(
            x: min(bounds.maxX - dx, max(bounds.minX + dx, box.midX)),
            y: min(bounds.maxY - dy, max(bounds.minY + dy, box.maxY + 8)))
    }

    func labelScale(in area: CGSize) -> CGFloat {
        // The entire card must fit on at least one side of the hover target.
        let across = (max(marker.x, area.width - marker.x) - Self.gap - 5) / Self.labelSize.width
        let down = (max(marker.y, area.height - marker.y) - Self.gap - 5) / Self.labelSize.height
        return max(
            0,
            min(
                1, (area.width - 10) / Self.labelSize.width, (area.height - 10) / Self.labelSize.height,
                max(across, down)))
    }

    func labelPoint(in area: CGSize) -> CGPoint {
        let scale = labelScale(in: area)
        let dx = Self.labelSize.width * scale / 2
        let dy = Self.labelSize.height * scale / 2
        let gap = Self.gap
        var center = marker
        if marker.x + gap + dx * 2 + 5 <= area.width + 0.001 {
            center.x += gap + dx
        } else if marker.x - gap - dx * 2 - 5 >= -0.001 {
            center.x -= gap + dx
        } else {
            // In a narrow split comparison, place the label below or above.
            center.y += (marker.y + gap + dy * 2 + 5 <= area.height + 0.001 ? 1 : -1) * (dy + gap)
        }
        return CGPoint(
            x: max(dx + 5, min(area.width - dx - 5, center.x)),
            y: max(dy + 5, min(area.height - dy - 5, center.y)))
    }
}

private struct FocusArc: Shape {
    func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY + 2))
        return path
    }
}

private struct AssessmentMark: View {
    let region: Region
    var body: some View {
        let face = Signal.face([region])
        let score = FaceRating.score([region])
        let focus = Signal.focus(region.sharpness)
        VStack(spacing: 1) {
            Text(score.map { String($0) } ?? "–")
                .font(.system(size: 10.5, weight: .heavy, design: .rounded)).monospacedDigit()
                .foregroundStyle(face.foreground)
                .frame(width: 15, height: 13)
                .background(face.background, in: Capsule())
            FocusArc().stroke(focus.level.background, style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                .frame(width: 17, height: 5)
        }
        .shadow(color: .black.opacity(0.48), radius: 1.6, y: 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RegionSignal(region: region).descriptionText)
    }
}

private struct AssessmentLabel: View {
    let region: Region

    var body: some View {
        let size = FacePlacement.labelSize
        let focus = Signal.focus(region.sharpness)
        HStack(spacing: 1) {
            value("faceid", FaceRating.score([region]).map(String.init) ?? "–", Signal.face([region]))
            value("scope", focus.digits, focus.level)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .compositingGroup()
        .shadow(color: .black.opacity(0.33), radius: 3, y: 1)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func value(_ symbol: String, _ digits: String, _ level: Signal) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold))
            Text(digits).font(.system(size: 14, weight: .heavy, design: .rounded)).monospacedDigit()
        }
        .fixedSize()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(level.foreground)
        .background(level.background)
    }
}

/// Hit testing for the callout uses the same oriented coordinates as the
/// image. The decoration never captures a drag or prevents zooming the photo.
struct FaceOverlay: View {
    let model: Session
    let shot: Shot
    let picture: CGRect
    let area: CGSize
    @State private var hovered: Int?
    var body: some View {
        let list = shot.faceRegions
        let visible = CGRect(origin: .zero, size: area)
        let placements = list.map { FacePlacement($0.rect, picture: picture, viewport: visible) }
        let active = hovered ?? model.hoveredRegion
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(list.indices, id: \.self) { i in
                let p = placements[i]
                if model.boxes && p.box.intersects(visible) && model.zoom == 0 {
                    Rectangle().strokeBorder(.black.opacity(0.62), lineWidth: 2.5)
                        .overlay(Rectangle().strokeBorder(.white, lineWidth: 1))
                        .frame(width: p.box.width, height: p.box.height)
                        .overlay(alignment: .topLeading) {
                            Text("\(i+1)").font(.caption.bold()).padding(3).foregroundStyle(.white)
                                .background(.black.opacity(0.75))
                        }.position(x: p.box.midX, y: p.box.midY)
                }
                if model.showsFaceMarks && p.box.intersects(visible) {
                    AssessmentMark(region: list[i]).scaleEffect(
                        active == i ? 1.28 : (p.box.width < 23 ? 0.77 : 1)
                    )
                    .position(p.marker)
                    .zIndex(active == i ? 2 : 1)
                }
            }
            if model.showsFaceMarks, let i = active, list.indices.contains(i),
                placements[i].box.intersects(visible)
            {
                AssessmentLabel(region: list[i])
                    .scaleEffect(placements[i].labelScale(in: area))
                    .position(placements[i].labelPoint(in: area))
                    .zIndex(3)
            }
        }
        .frame(width: area.width, height: area.height)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            var next: Int?
            if case .active(let p) = phase, model.faceMarks {
                next =
                    list.indices.first {
                        placements[$0].box.intersects(visible)
                            && placements[$0].hit.contains(p)
                    }
                    ?? list.indices.first { placements[$0].box.contains(p) }
            }
            if hovered != next { hovered = next }
        }
        .clipped()
    }
}

func runOverlayTests(_ directory: URL) throws {
    let area = CGSize(width: 900, height: 600)
    let main = FacePlacement(
        CGRect(x: 0.20, y: 0.10, width: 0.1, height: 0.2), picture: CGRect(origin: .zero, size: area))
    let far = FacePlacement(
        CGRect(x: 0.94, y: 0.90, width: 0.06, height: 0.1), picture: CGRect(origin: .zero, size: area))
    let zoom = FacePlacement(
        CGRect(x: 0.3, y: 0.2, width: 0.1, height: 0.1),
        picture: CGRect(x: -300, y: -100, width: 1800, height: 1200))
    guard abs(main.marker.x - 225) < 0.001, abs(main.marker.y - 188) < 0.001, main.hit.contains(main.marker),
        main.labelPoint(in: area).x > main.marker.x, far.labelPoint(in: area).x < far.marker.x,
        far.marker.y + 8 < area.height,
        far.labelPoint(in: area).y + FacePlacement.labelSize.height / 2 < area.height,
        abs(zoom.marker.x - 330) < 0.001, abs(zoom.marker.y - 268) < 0.001
    else { throw GalleryError.message("Face marker is off the subject") }
    for size in [
        area, CGSize(width: 220, height: 420), CGSize(width: 160, height: 130), CGSize(width: 250, height: 115),
    ] {
        let visible = CGRect(origin: .zero, size: size)
        for x in [0.0, 0.5, 0.95] {
            for y in [0.0, 0.40, 0.95] {
                let p = FacePlacement(CGRect(x: x, y: y, width: 0.05, height: 0.05), picture: visible)
                let scale = p.labelScale(in: size)
                let card = CGRect(origin: p.labelPoint(in: size), size: .zero).insetBy(
                    dx: -FacePlacement.labelSize.width * scale / 2,
                    dy: -FacePlacement.labelSize.height * scale / 2)
                guard visible.contains(p.hit), visible.contains(card), !p.hit.intersects(card) else {
                    throw GalleryError.message("Face overlay edge or hit area is obscured")
                }
            }
        }
    }
    let partial = FacePlacement(
        CGRect(x: 0.65, y: 0.54, width: 0.1, height: 0.1),
        picture: CGRect(x: -300, y: -100, width: 1800, height: 1200),
        viewport: CGRect(origin: .zero, size: area))
    guard partial.hit.maxX == area.width && partial.hit.maxY == area.height else {
        throw GalleryError.message("Face marker is clipped at the edge of the zoomed view")
    }
}
