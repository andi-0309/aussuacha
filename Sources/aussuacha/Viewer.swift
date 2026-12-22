import AppKit
import SwiftUI

extension Color {
    static func theme(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { a in
                a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            })
    }
    private static let deepBlue = NSColor(srgbRed: 0, green: 0.33, blue: 0.72, alpha: 1)
    static let appBlue = theme(deepBlue, NSColor(srgbRed: 0.48, green: 0.78, blue: 1, alpha: 1))
    static let fog = Color(nsColor: .secondaryLabelColor)
    static let canvas = theme(NSColor(white: 0.845, alpha: 1), NSColor(white: 0.095, alpha: 1))
    static let panel = theme(.white, NSColor(white: 0.15, alpha: 1))
    static let control = Color.primary.opacity(0.065)
    static let action = Color(nsColor: deepBlue)
    static let picks: [Color] = [.red, .yellow, .green, .blue, .purple]
}
extension Session {
    func colorFor(_ label: String) -> Color {
        filterCounts.index(of: label).map { Color.picks[$0] } ?? .white
    }
}
struct PhotoLoad<Content: View>: View {
    let model: Session
    let shot: Shot
    let size: Int
    var active = false
    var clock = false
    @ViewBuilder let content: (CGImage) -> Content

    var body: some View {
        let mode = DisplayMode(
            automatic: !clock && model.automaticExposure,
            warnings: !clock && (size == 0 || size == 1600) && model.showClipping)
        DisplayPhoto(
            model: model, shot: shot, size: size, active: active,
            upgradeFit: !clock && size == 1600, mode: mode, content: content)
            .id(shot.id)
    }
}

private struct DisplayPhoto<Content: View>: View {
    let model: Session
    let shot: Shot
    let size: Int
    let active: Bool
    let upgradeFit: Bool
    let mode: DisplayMode
    let content: (CGImage) -> Content
    @State private var image: DisplayFrame?
    @State private var op: Operation?
    @State private var highResolution: DisplayFrame?
    @State private var upgrade: Operation?
    @State private var failed = false
    @State private var upgradeFinished = false
    @State private var ticket = UUID()
    @State private var request = UUID()
    @State private var deferred: DispatchWorkItem?

    var body: some View {
        // The loader must keep its identity when the progress indicator
        // becomes an image. Only leaving the whole loader revokes its ticket.
        ZStack {
            if let image = highResolution ?? image {
                let before = (size == 0 || upgradeFit) && model.showOriginal
                content(before ? image.original : image.image)
                    .onChange(of: active ? model.displayToken : nil, initial: true) { _, value in
                        if value != nil { model.didDisplay(shot, ticket: ticket) }
                    }
            } else if failed {
                Label(
                    size == 0 ? "Originalauflösung nicht verfügbar" : "Bild nicht lesbar",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption).foregroundStyle(Color.appBlue)
            } else if size == 1600 || size == 0 {
                ProgressView(size == 0 ? "Originaldetails …" : "Vorschau …").controlSize(.small)
            } else {
                Color.control
            }
        }
        .overlay(alignment: .topLeading) {
            if active { readout }
        }
        .onAppear { load() }
        .onChange(of: mode) { _, _ in load() }
        .onDisappear {
            if model.visibleTicket == ticket { model.displayID = nil }
            ticket = UUID()
            cancel()
            upgradeFinished = false
            highResolution = nil
            image = nil
        }
    }

    @ViewBuilder private var readout: some View {
        let frame = highResolution ?? image
        let pending = size != 0 && !upgradeFinished
        let notice = frame.map {
            ExposureNotice(exposure: $0.exposure, mode: $0.mode, iso: Int(CameraReadout(shot.info).iso),
                           noise: $0.noise, raw: $0.raw)
        }
        if model.showInfo && !model.showOriginal {
            PhotoNotes(model: model, shot: shot, notice: notice, pending: pending)
                .shadow(color: .black.opacity(0.21), radius: 8, y: 2)
                .padding(12)
        } else if let notice {
            Group {
                if model.showOriginal {
                    Text("Ohne Korrektur")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                } else {
                    CompactExposure(model: model, notice: notice, pending: pending, floating: true)
                }
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 6))
            .padding(12).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func cancel() {
        request = UUID()
        deferred?.cancel()
        deferred = nil
        op?.cancel()
        op = nil
        upgrade?.cancel()
        upgrade = nil
    }

    private func load() {
        cancel()
        let code = request
        failed = false
        let fit = upgradeFit
        let needsFull = fit || size == 0
        let rawFit = fit && Imaging.isRAW(shot.source.url)
        if needsFull, let ready = model.cache.cachedDisplay(shot.source, size: 0, mode: mode) {
            highResolution = ready
            image = nil
            upgradeFinished = true
            return
        }
        // Keep the native image on screen when A or J changes. The readout
        // belongs to the old frame until its replacement has actually arrived.
        if rawFit {
            // A camera JPEG has a different tone curve, even at the same
            // nominal EV. Use it only as a last resort if the RAW fails.
            if highResolution == nil {
                op = model.cache.fetchStoredFit(shot.source, mode: mode, priority: .veryHigh) { fitted in
                    guard request == code, highResolution == nil else { return }
                    image = fitted
                    failed = false
                }
            }
        } else if size > 0 && highResolution == nil {
            op = model.cache.fetchDisplay(
                shot.source, size: size, mode: mode, priority: active ? .veryHigh : .normal
            ) { output in
                guard request == code, highResolution == nil else { return }
                image = output
                failed = output == nil
            }
        }
        guard needsFull else { return }
        upgradeFinished = false
        let work = DispatchWorkItem {
            guard request == code else { return }
            upgrade = model.cache.fetchDisplay(
                shot.source, size: 0, mode: mode, priority: active ? .veryHigh : .normal
            ) { output in
                guard request == code else { return }
                highResolution = output
                upgradeFinished = true
                if output != nil {
                    failed = false
                    image = nil
                } else if fit && image?.mode != mode {
                    op = model.cache.fetchDisplay(shot.source, size: size, mode: mode, priority: .veryHigh) {
                        preview in
                        guard request == code else { return }
                        image = preview
                        failed = preview == nil
                    }
                } else if size == 0 {
                    failed = true
                }
            }
        }
        // Coalesce rapid arrow key presses, including the side close-ups.
        // Explicit 100 % requests and changes to an open RAW stay immediate.
        if (size == 0 && active) || highResolution != nil || (rawFit && image?.mode != mode) {
            work.perform()
        } else {
            deferred = work
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(110), execute: work)
        }
    }
}

struct Loupe: View {
    @Environment(\.displayScale) private var displayScale
    let model: Session
    let shot: Shot
    var clock = false
    var body: some View {
        let detail = model.zoom > 0
        ZStack {
            (model.immersive && !clock ? Color.black : Color.canvas).onTapGesture {
                if model.immersive && !clock { NSApp.keyWindow?.toggleFullScreen(nil) }
            }
            PhotoLoad(model: model, shot: shot, size: detail ? 0 : 1600, active: !clock, clock: clock) { cg in
                if detail {
                    DetailViewport(
                        image: cg, zoom: max(0.25, model.zoom), center: model.center,
                        onPan: { p in
                            model.center = p
                            if !clock { model.manual = p }
                        }, onZoom: { model.zoom = $0 }, onExit: { model.zoom = 0 }
                    )
                    .overlay {
                        if !clock && !model.showOriginal && model.faceMarks {
                            GeometryReader { area in
                                let map = DetailGeometry(
                                    area: area.size, pixels: CGSize(width: cg.width, height: cg.height),
                                    scale: displayScale, zoom: max(0.25, model.zoom), center: model.center)
                                FaceOverlay(model: model, shot: shot, picture: map.picture, area: area.size)
                            }.allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("Originaldetails \(Int((model.zoom*100).rounded())) Prozent")
                } else {
                    fit(cg)
                }
            }.id("\(shot.id)-\(detail)")
        }.clipped()
    }
    private func fit(_ cg: CGImage) -> some View {
        GeometryReader { geo in
            let factor = min(geo.size.width / CGFloat(cg.width), geo.size.height / CGFloat(cg.height))
            let w = CGFloat(cg.width) * factor
            let h = CGFloat(cg.height) * factor
            Image(decorative: cg, scale: 1).resizable().interpolation(.high)
                .frame(width: w, height: h)
                .overlay {
                    if !clock && !model.showOriginal {
                        let size = CGSize(width: w, height: h)
                        FaceOverlay(
                            model: model, shot: shot, picture: CGRect(origin: .zero, size: size), area: size)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { p in
                    guard w > 0, h > 0 else { return }
                    if !clock { NSApp.keyWindow?.makeFirstResponder(nil) }
                    let target = CGPoint(x: p.x / w, y: p.y / h)
                    let faces = shot.faceRegions
                    if !clock, !model.showOriginal, model.faceMarks,
                        let i = faces.firstIndex(where: { face in
                            FacePlacement(face.rect, picture: CGRect(x: 0, y: 0, width: w, height: h))
                                .hit.contains(p)
                        })
                    {
                        model.focus(i)
                        model.zoom = model.preset
                        return
                    }
                    model.center = target
                    if !clock {
                        model.manual = target
                        if let i = faces.firstIndex(where: { $0.rect.contains(target) }) {
                            model.regionIndex = i
                        }
                    }
                    model.zoom = clock ? 1 : model.preset
                }
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

struct Closeups: View {
    let model: Session
    let shot: Shot
    var body: some View {
        let faces = shot.faceRegions
        let center = model.sideCenter ?? (faces.isEmpty ? model.subjectPoint(shot) : nil)
        ZStack {
            Color.canvas
            // The face grid can already use the exposed preview. Explicit
            // 100% inspection always waits for the full native resolution.
            PhotoLoad(model: model, shot: shot, size: center == nil ? 1600 : 0) { image in
                if let center {
                    DetailViewport(
                        image: image, zoom: model.sideZoom, center: center,
                        onPan: { p in
                            model.sideManual = true
                            model.sideCenter = p
                        }, onZoom: { model.sideZoom = $0 }, onExit: { model.showFaceGrid() }
                    )
                    .accessibilityLabel("Verschiebbarer Seitenausschnitt")
                    .overlay(alignment: .bottom) {
                        HStack(spacing: 4) {
                            if !faces.isEmpty {
                                SymbolButton("square.grid.2x2", "Zurück zu allen Gesichtern") {
                                    model.showFaceGrid()
                                }
                                Divider().frame(height: 16)
                            }
                            SymbolButton("minus", "Ausschnitt verkleinern") {
                                model.sideZoom = Session.zoomSteps.last { $0 < model.sideZoom - 0.001 } ?? 0.25
                            }
                            Button("\(Int((model.sideZoom*100).rounded())) %") { model.sideZoom = 1 }
                                .buttonStyle(.plain).monospacedDigit().frame(minWidth: 48).help("Originalgröße")
                            SymbolButton("plus", "Ausschnitt vergrößern") {
                                model.sideZoom = Session.zoomSteps.first { $0 > model.sideZoom + 0.001 } ?? 8
                            }
                        }.padding(.horizontal, 4).background(
                            .regularMaterial, in: RoundedRectangle(cornerRadius: 6)
                        ).padding(.bottom, 10)
                    }
                } else if !faces.isEmpty {
                    RegionSheet(model: model, image: image, regions: faces).id(shot.id)
                }
            }.id(shot.id + (center == nil ? "-faces" : "-detail"))
        }.clipped()
    }
}

private struct RegionSheet: View {
    let model: Session
    let image: CGImage
    let regions: [Region]
    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let cols = columnCount(w, h)
            let rows = CGFloat((regions.count + cols - 1) / cols)
            let cellW = max(1, (w - CGFloat(cols - 1)) / CGFloat(cols))
            let cellH = max(min(118, cellW), min((h - rows + 1) / rows, cellW * (regions.count == 1 ? 1.28 : 1)))
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellW), spacing: 1), count: cols), spacing: 1)
                {
                    ForEach(Array(regions.enumerated()), id: \.offset) { index, r in
                        region(index, r, size: CGSize(width: cellW, height: cellH))
                    }
                }
            }
        }
    }
    private func columnCount(_ width: CGFloat, _ height: CGFloat) -> Int {
        let ratio = (width / max(1, height)) * CGFloat(regions.count) / 1.23
        return min(regions.count, max(1, Int(sqrt(ratio).rounded())), max(1, Int(width / 116)))
    }
    // Fit a rectangle of the tile's exact aspect around a face, then use
    // this same rectangle to convert the click back to original pixels.
    @ViewBuilder private func region(_ index: Int, _ region: Region, size: CGSize) -> some View {
        let bounds = CGSize(width: image.width, height: image.height)
        let r = region.rect
        let ratio = size.width / size.height
        let width = min(
            bounds.width, bounds.height * ratio,
            max(r.width * bounds.width, r.height * bounds.height * ratio) * 1.02)
        let height = width / ratio
        let rect = CGRect(
            x: max(0, min(bounds.width - width, bounds.width * r.midX - width / 2)),
            y: max(0, min(bounds.height - height, bounds.height * r.midY - height / 2)), width: width,
            height: height
        ).integral.intersection(CGRect(origin: .zero, size: bounds))
        if let crop = image.cropping(to: rect) {
            Image(decorative: crop, scale: 1).resizable().interpolation(.high)
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .bottomLeading) { RegionSignal(region: region).padding(4) }
                .overlay(alignment: .topTrailing) {
                    if model.boxes || model.hoveredRegion == index {
                        Text("\(index+1)").font(.caption.bold()).padding(4).foregroundStyle(.white).background(
                            .black.opacity(0.65))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Ausschnitt \(index+1) · \(RegionSignal(region: region).descriptionText)")
                .accessibilityAddTraits(.isButton)
                .contentShape(Rectangle())
                .onTapGesture { p in
                    model.openDetail(
                        at: CGPoint(
                            x: (rect.minX + p.x / size.width * rect.width) / bounds.width,
                            y: (rect.minY + p.y / size.height * rect.height) / bounds.height))
                }
                .onHover { inside in
                    if inside {
                        model.hoveredRegion = index
                    } else if model.hoveredRegion == index {
                        model.hoveredRegion = nil
                    }
                }
        }
    }
}
