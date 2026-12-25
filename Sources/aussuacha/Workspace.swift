import AppKit
import SwiftUI

struct SymbolButton: View {
    let name: String, hint: String
    var active = false
    var run: () -> Void
    init(_ name: String, _ hint: String, active: Bool = false, run: @escaping () -> Void) {
        self.name = name
        self.hint = hint
        self.active = active
        self.run = run
    }
    var body: some View {
        Button(action: run) {
            Image(systemName: name).font(.system(size: 14, weight: .medium))
                .foregroundStyle(active ? Color.appBlue : Color.primary.opacity(0.83))
                .frame(width: 30, height: 29).contentShape(Rectangle())
                .background(
                    active ? Color.appBlue.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint)
    }
}
struct Brand: View {
    var body: some View {
        ZStack {
            ForEach(0..<6) { i in
                Capsule().fill(
                    LinearGradient(
                        colors: [.appBlue, Color(red: 0.29, green: 0.64, blue: 0.93)], startPoint: .top,
                        endPoint: .bottom)
                )
                .frame(width: 7, height: 21).rotationEffect(.degrees(38)).offset(y: -14)
                .rotationEffect(.degrees(Double(i) * 60))
            }
        }.frame(width: 50, height: 50)
    }
}
struct Start: View {
    let model: Session
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Brand().scaleEffect(0.55).frame(width: 34, height: 34)
                Text("aussuacha").font(.title3.bold())
                Spacer()
                SymbolButton("keyboard", "Keyboard shortcuts") { model.panel = .guide }
                SymbolButton("gearshape", "Personal Selection") { model.panel = .model }
            }.padding(.horizontal, 18).frame(height: 52).background(Color.panel)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text("Photo folders").font(.system(size: 26, weight: .semibold))
                        Spacer()
                        Button {
                            model.choose()
                        } label: {
                            Label("Open folder", systemImage: "folder.badge.plus").padding(.horizontal, 9)
                                .padding(.vertical, 6)
                        }.buttonStyle(.borderedProminent).tint(.action).foregroundStyle(.white)
                    }
                    if model.recent.isEmpty {
                        Button {
                            model.choose()
                        } label: {
                            VStack(spacing: 15) {
                                Image(systemName: "photo.stack").font(.system(size: 40)).foregroundStyle(
                                    Color.appBlue)
                                Text("Start reviewing").font(.title3.bold())
                                Text("Press ⌘O to open a folder and its subfolders.").foregroundStyle(Color.fog)
                            }.frame(maxWidth: .infinity).padding(.vertical, 70).background(
                                Color.panel, in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    } else {
                        HStack {
                            Text("Recent folders").font(.headline)
                            Spacer()
                            Button("Clear list") {
                                model.recent = []
                                model.prefs.removeObject(forKey: "recent")
                            }.buttonStyle(.plain).foregroundStyle(Color.fog)
                        }
                        VStack(spacing: 0) {
                            ForEach(model.recent, id: \.self) { path in
                                Button {
                                    model.open(URL(fileURLWithPath: path))
                                } label: {
                                    HStack(spacing: 16) {
                                        Image(systemName: "folder.fill").font(.system(size: 31)).foregroundStyle(
                                            Color.appBlue)
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text((path as NSString).lastPathComponent).font(.headline)
                                            Text((path as NSString).abbreviatingWithTildeInPath).foregroundStyle(
                                                Color.fog
                                            ).lineLimit(1).truncationMode(.middle)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(Color.fog)
                                    }.padding(17).background(Color.panel).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                }.frame(maxWidth: 820).padding(48).frame(maxWidth: .infinity)
            }
            Divider()
            HStack {
                Label("On-device analysis", systemImage: "internaldrive")
                Spacer()
                Text("Includes subfolders   ·   Skips Lightroom previews")
            }.font(.callout).foregroundStyle(Color.fog).padding(14).background(Color.panel)
        }.background(Color(nsColor: .windowBackgroundColor))
    }
}

extension Filmstrip {
    static func clamp(_ value: CGFloat) -> CGFloat {
        value.isFinite ? min(maxWidth, max(minWidth, value.rounded())) : defaultWidth
    }
}

struct Workspace: View {
    let model: Session
    @State private var grabWidth: CGFloat?
    @State private var readout: ImageReadout?
    @AppStorage("filmWidth") private var storedFilmWidth = Double(Filmstrip.defaultWidth)
    @GestureState private var filmDrag: CGFloat = 0

    private var filmWidth: CGFloat {
        Filmstrip.clamp(CGFloat(storedFilmWidth) + filmDrag)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.immersive && !model.photoOnly {
                topbar.disabled(model.comparison != nil)
                if !model.skippedPaths.isEmpty {
                    Label(
                        "Unreadable items · \(model.skippedPaths.count). Check permissions and press ⌘R to rescan.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .help(model.skippedPaths.sorted().prefix(12).joined(separator: "\n"))
                    .font(.callout).foregroundStyle(.orange).padding(.bottom, 9)
                }
                Divider()
            }
            if let shot = model.selected {
                HStack(spacing: 0) {
                    if model.film && !model.immersive && !model.photoOnly {
                        Filmstrip(model: model, width: filmWidth)
                            .frame(width: filmWidth)
                            .allowsHitTesting(model.comparison == nil)
                            .overlay(alignment: .trailing) { filmHandle.offset(x: 4) }
                            .zIndex(1)
                        Divider()
                    }
                    GeometryReader { geo in
                        HStack(spacing: 0) {
                            Loupe(model: model, shot: shot)
                            if model.inspector && !model.photoOnly && (!model.immersive || model.zoom == 0) {
                                let width = min(
                                    model.detailWidth ?? Closeups.idealWidth(for: shot, area: geo.size),
                                    geo.size.width * 0.49)
                                Closeups(model: model, shot: shot).frame(width: width)
                                    .overlay(alignment: .leading) { handle(width).offset(x: -3) }
                                    .onChange(of: width, initial: true) { _, value in model.effectiveWidth = value
                                    }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        if model.immersive && !model.photoOnly && model.zoom == 0 {
                            Button {
                                NSApp.keyWindow?.toggleFullScreen(nil)
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 31, height: 31).background(.black.opacity(0.64), in: Circle())
                            }.buttonStyle(.plain).padding(12).help("Exit full screen · F")
                        }
                    }
                    .onContinuousHover { phase in
                        if case .active = phase {
                            model.previousReviewKey = nil
                            model.revealMarks()
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if model.photoOnly, let preview = model.comparison {
                            Text(compareCaption(preview)).font(.callout.weight(.medium))
                                .foregroundStyle(.white).padding(8)
                                .background(.black.opacity(0.7), in: Capsule()).padding(14)
                        }
                    }
                    .onPreferenceChange(ReadoutKey.self) { readout = $0 }
                    .onChange(of: model.comparison?.displayed?.id) { model.revealMarks() }
                    .onChange(of: shot.id + "-\(shot.prediction?.stars ?? -1)" + model.displayToken.uuidString,
                              initial: true) {
                        if model.selected === shot { model.displayedStars = shot.prediction?.stars }
                    }
                if !model.photoOnly {
                    Divider()
                    if let preview = model.comparison {
                        comparisonBar(preview).allowsHitTesting(false)
                    } else {
                        DecisionBar(model: model, shot: shot, readout: readout?.forSelection(model.displayToken))
                    }
                }
            } else {
                ContentUnavailableView {
                    Label(
                        model.scanning
                            ? "Reading folder…"
                            : model.quality.remaining > 0 ? "Checking selected photos…"
                            : model.query.active ? "No matches" : "No supported photos",
                        systemImage: "photo.on.rectangle")
                } actions: {
                    if model.query.isCheck {
                        Button("Leave quality check") { model.toggleCheck() }
                    } else if model.query.active {
                        Button("Show all") { model.query = Query() }
                    } else if !model.scanning {
                        Button("Open another folder") { model.choose() }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.canvas)
            }
            if !model.immersive && !model.photoOnly {
                Divider()
                status
            }
        }
        .onChange(of: model.query) { _, _ in model.updateList() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            model.immersive = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            model.immersive = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            model.endKeyboardReview()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { event in
            if let window = event.object as? NSWindow, window === model.reviewWindow {
                model.endKeyboardReview()
            }
        }
        .onAppear { model.immersive = NSApp.mainWindow?.styleMask.contains(.fullScreen) == true }
    }
    private var filmHandle: some View {
        Color.clear.frame(width: 9)
            .overlay {
                Capsule().fill(Color.secondary.opacity(0.7)).frame(width: 3, height: 32)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .onTapGesture(count: 2) { storedFilmWidth = Double(Filmstrip.defaultWidth) }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .updating($filmDrag) { value, offset, _ in offset = value.translation.width }
                    .onEnded { value in
                        storedFilmWidth = Double(
                            Filmstrip.clamp(CGFloat(storedFilmWidth) + value.translation.width))
                    }
            )
            .help("Drag to resize the filmstrip · Double-click to reset")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Filmstrip width")
            .accessibilityValue("\(Int(filmWidth)) points")
            .accessibilityAdjustableAction { direction in
                storedFilmWidth = Double(Filmstrip.clamp(filmWidth + (direction == .increment ? 20 : -20)))
            }
    }

    func handle(_ width: CGFloat) -> some View {
        Color.clear.frame(width: 7).contentShape(Rectangle())
            .overlay(Rectangle().fill(Color.panel.opacity(0.9)).frame(width: 1).allowsHitTesting(false))
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .onTapGesture(count: 2) { model.detailWidth = nil }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { v in
                    if grabWidth == nil { grabWidth = width }
                    model.resizeDetails((grabWidth ?? width) - v.translation.width)
                }.onEnded { _ in grabWidth = nil }
            )
            .help("Drag to resize · Double-click to reset")
    }
    private func compareCaption(_ preview: ComparisonPreview) -> String {
        if preview.failed { return "Comparison unavailable" }
        if preview.displayed == nil { return "Loading alternative…" }
        return "Comparing  ·  " + preview.shot.source.name
    }

    private func comparisonBar(_ preview: ComparisonPreview) -> some View {
        let photo = preview.displayed ?? preview.source
        let stats = preview.frame.map {
            ImageReadout(selection: model.displayToken, notice: ExposureNotice(
                exposure: $0.exposure, mode: $0.mode, iso: Int(CameraReadout(photo.info).iso),
                noise: $0.noise, raw: $0.raw), pending: $0.noise == nil && !$0.raw)
        }
        return HStack {
            PhotoNotes(model: model, shot: photo, readout: stats, compact: true)
            VStack(spacing: 3) {
                Text(compareCaption(preview)).font(.headline).foregroundStyle(Color.appBlue)
                    .lineLimit(1).truncationMode(.middle)
                Text("Release C to return").font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth: 340)
            CameraSummary(shot: photo, compact: true)
        }.padding(.horizontal, 16).frame(height: 54).background(Color.panel)
    }

    var topbar: some View {
        GeometryReader { bounds in
            let compact = bounds.size.width < 1250
            let wide = bounds.size.width >= 1450
            HStack(spacing: compact ? 4 : 9) {
                navigation(compact: compact, wide: wide)
                Divider().frame(height: 26)
                FilterBar(model: model)
                    .frame(maxWidth: .infinity)
                Divider().frame(height: 26)
                zoomControls(compact: compact, wide: wide)
            }
            .padding(.horizontal, compact ? 6 : 10)
            .frame(width: bounds.size.width, height: bounds.size.height)
        }
        .frame(height: 46)
    }

    private func navigation(compact: Bool, wide: Bool) -> some View {
        let folder = model.folder?.lastPathComponent ?? ""
        return HStack(spacing: compact ? 2 : 6) {
            SymbolButton("house", "Home") { model.stop() }
            Menu {
                Button("Open folder…") { model.choose() }
                Button("Rescan") { model.rescan() }.disabled(!model.canRescan)
                Divider()
                ForEach(model.recent, id: \.self) { path in
                    Button((path as NSString).abbreviatingWithTildeInPath) {
                        model.open(URL(fileURLWithPath: path))
                    }
                }
            } label: {
                if compact {
                    Image(systemName: "folder")
                } else {
                    Label(folder, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                }
            }
            .menuStyle(.borderlessButton)
            .frame(width: compact ? 36 : wide ? 116 : 88)
            .accessibilityLabel("Folder · \(folder)")
            .help(model.folder?.path ?? "Open folder")
            Menu {
                ReviewViews(model: model)
            } label: {
                if compact {
                    Image(systemName: model.query.pass?.symbol ?? "line.3.horizontal.decrease.circle")
                } else {
                    Text(model.query.viewName).lineLimit(1).truncationMode(.tail)
                }
            }
            .menuStyle(.borderlessButton)
            .frame(width: compact ? 35 : wide ? 150 : 115)
            .accessibilityLabel("Review views · " + model.query.viewName)
            .help("Review views · " + model.query.viewName + " · Q for quality check")
            SymbolButton("sidebar.left", "Filmstrip · Y", active: model.film) { model.film.toggle() }
        }
    }

    private func zoomControls(compact: Bool, wide: Bool) -> some View {
        HStack(spacing: compact ? 2 : 5) {
            // Reserve the slider width so that zooming never moves the filters.
            let sliderWidth: CGFloat = wide ? 82 : 0
            if wide && model.zoom > 0 {
                Slider(
                    value: Binding(
                        get: { log2(max(0.25, model.zoom)) },
                        set: { value in
                            model.zoom = abs(value) < 0.06 ? 1 : exp2(value)
                        }), in: -2...3
                )
                .frame(width: sliderWidth).controlSize(.small).help("Zoom · 25% to 800%")
            } else {
                Color.clear.frame(width: sliderWidth, height: 1)
            }
            Button {
                model.zoom = 0
            } label: {
                if compact {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").frame(width: 30)
                } else {
                    Text("Fit").fontWeight(model.zoom == 0 ? .semibold : .regular).frame(width: 36)
                }
            }
            .buttonStyle(.plain)
            .frame(height: 38)
            .accessibilityLabel("Fit")
            .accessibilityValue(model.zoom == 0 ? "On" : "Off")
            .help("Fit photo to window")
            .overlay(alignment: .bottom) {
                if model.zoom == 0 { Rectangle().frame(height: 2) }
            }
            Button {
                if model.zoom > 0 { model.zoom = 1 } else { model.startZoom(auto: true, factor: model.preset) }
            } label: {
                Text("\(Int(((model.zoom == 0 ? model.preset : model.zoom)*100).rounded()))%")
                    .monospacedDigit()
                    .frame(width: 46, height: 38)
            }.buttonStyle(.plain).overlay(alignment: .bottom) {
                if model.zoom > 0 { Rectangle().frame(height: 2) }
            }.help(model.zoom > 0 ? "Reset to 100%" : "Zoom to subject · Space")
            Menu {
                ForEach(Session.zoomSteps, id: \.self) { step in
                    Button("\(Int(step*100))%") {
                        model.preset = step
                        if model.zoom == 0 {
                            model.startZoom(auto: true, factor: step)
                        } else {
                            model.zoom = step
                        }
                    }
                }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Choose zoom level")
            SymbolButton("sidebar.right", "Close-ups · Period", active: model.inspector) {
                model.inspector.toggle()
            }
            more
        }
    }
    var status: some View {
        HStack(spacing: 10) {
            if model.scanning || model.analyzed < model.total {
                ProgressView(value: Double(model.analyzed), total: Double(max(1, model.total))).frame(width: 58)
                Text(
                    model.scanning
                        ? "Loaded \(model.shots.count)/\(model.total)"
                        : "Analyzing \(model.analyzed)/\(model.total)")
            } else {
                Text(model.total == 1 ? "1 photo" : "\(model.total) photos")
            }
            if model.needsReload && !model.reloading {
                Button("Reload changes ⌘R") { model.rescan() }.foregroundStyle(Color.appBlue)
                    .disabled(!model.canRescan)
            }
            if model.failed > 0 { Text("\(model.failed) unreadable").foregroundStyle(.orange) }
            Text("\(model.keptCount) selected")
                .help("AI suggests one star for \(model.suggestedCount) photos")
            if model.query.review != .all {
                if model.quality.remaining > 0 { Text("Measuring · \(model.quality.remaining) left") }
                if model.quality.incomplete > 0 {
                    Text("\(model.quality.incomplete) incomplete").help("Native measurements unavailable")
                }
                if let shot = model.selected, let issue = model.quality.findings[shot.id] {
                    Text(issue.summary).foregroundStyle(Color.primary).help(issue.summary)
                    if model.comparisonAlternative(for: shot) != nil { Text("Hold C").foregroundStyle(Color.appBlue) }
                } else if model.retainedRating != nil {
                    Text("Outside this view · Move on to hide")
                }
            }
            if !model.marked.isEmpty { Text("\(model.marked.count) marked").foregroundStyle(Color.appBlue) }
            Spacer()
            if model.busy {
                Text("Saving…")
            } else if model.comparison != nil {
                Text("Read-only comparison")
            } else if model.reloading {
                Text("Checking for new photos…").foregroundStyle(Color.primary)
            } else if !model.message.isEmpty {
                Text(model.message).foregroundStyle(Color.primary)
            } else if let s = model.selected {
                Text(s.name).truncationMode(.middle).help(s.name)
                if let i = model.index { Text("\(i+1) / \(model.visible.count)").fixedSize() }
            }
        }.monospacedDigit().buttonStyle(.plain).lineLimit(1).font(.caption).foregroundStyle(Color.fog).padding(
            .horizontal, 14
        ).frame(height: 22)
            .background(Color(nsColor: .windowBackgroundColor))
    }
    var more: some View {
        Menu {
            Toggle("Collapse series", isOn: Bindable(model).collapseSeries)
            Toggle("Photo only", isOn: Bindable(model).photoOnly).disabled(model.selected == nil)
            Button("Full screen") { NSApp.keyWindow?.toggleFullScreen(nil) }
            Menu("Photo display") {
                Toggle("Auto exposure", isOn: Bindable(model).automaticExposure)
                Toggle("Highlight warning", isOn: Bindable(model).showClipping)
                Divider()
                Toggle("Face ratings", isOn: Bindable(model).faceMarks)
                Toggle("Face boxes", isOn: Bindable(model).boxes)
                Button("Face close-ups") { model.toggleFaces() }.disabled(model.selected?.hasFaces != true)
                Button("Pan view") { model.toggleSidePan() }.disabled(model.selected == nil)
            }
            Button("Sync camera clock…") { model.panel = .clock }.disabled(model.selected == nil)
            Divider()
            Menu("Apply AI suggestions") {
                Button("Current series (\(model.currentGroup.count))…") {
                    model.prepare(model.currentGroup, title: "Entire series")
                }
                Button("Marked photos (\(model.marked.count))…") {
                    model.prepare(model.shots.filter { model.marked.contains($0.id) }, title: "All marked photos")
                }.disabled(model.marked.isEmpty)
                Button("Visible photos (\(model.visible.count))…") {
                    model.prepare(model.visible, title: "Current filter results")
                }
            }
            Divider()
            Button("Group marked photos into a series") {
                model.assignGroup(model.shots.filter { model.marked.contains($0.id) }, together: true)
            }.disabled(model.marked.count < 2)
            Button("Ungroup current series") { model.assignGroup(model.currentGroup, together: false) }.disabled(
                model.currentGroup.count < 2)
            Button("Restore automatic groups") {
                model.notes.series.removeAll()
                model.persist()
                model.regroup(force: true)
            }
            Button("Clear all marks") {
                model.marked.removeAll()
                model.updateList()
            }
            Divider()
            Toggle("Auto-advance after rating", isOn: Bindable(model).autoAdvance)
            Button("Personal Selection and Settings…") { model.panel = .model }
            Button("Keyboard shortcuts and help…") { model.panel = .guide }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.horizontal, 4)
    }
}

struct RatingSummary: View {
    let model: Session
    let shot: Shot
    var body: some View {
        let saved = shot.xmp.rating ?? 0
        let gold = Color.theme(NSColor(srgbRed: 0.72, green: 0.44, blue: 0.02, alpha: 1), .systemYellow)
        HStack(spacing: 15) {
            VStack(alignment: .leading, spacing: 3) {
                Text(shot.role).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    ForEach(1...5, id: \.self) { n in
                        Button { model.rate(n) } label: {
                            Image(systemName: saved >= n ? "star.fill" : "star")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(saved >= n ? gold : Color.primary.opacity(0.4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(n) stars")
                        .help(["", "1 · Keep", "2 · Black and white", "3 · Highlights", "4 stars", "5 stars"][n]
                            + (model.autoAdvance ? " and advance" : ""))
                    }
                    Button { model.rate(0) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).foregroundStyle(Color.fog).help("0 stars")
                }
            }.help("Saved rating · " + shot.role)
            Divider().frame(height: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(suggestionTitle).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                if let p = shot.prediction {
                    HStack(spacing: 4) {
                        Text(p.keep ? "1 ★  Keep" : "0 ★  Pass").font(.system(size: 13, weight: .semibold))
                        if p.uncertain { Image(systemName: "questionmark.circle") }
                    }.foregroundStyle(Color.appBlue)
                } else {
                    Text(shot.unreadable ? "Unavailable" : "Analyzing…")
                }
            }.frame(width: 98, alignment: .leading)
                .help(shot.prediction?.reason ?? "Press Return to apply the suggestion")
        }.lineLimit(1).fixedSize()
    }
    private var suggestionTitle: String {
        if let n = shot.xmp.rating, n != 0, let next = shot.prediction?.stars, n != next {
            return "AI · ↩  " + (n < 0 ? "×" : String(n)) + " → " + String(next) + " ★"
        }
        return model.scanning || model.analyzed < model.total ? "AI · Preliminary" : "AI pick  ↩"
    }
}

struct DecisionBar: View {
    let model: Session
    let shot: Shot
    let readout: ImageReadout?
    var body: some View {
        GeometryReader { area in
            let compact = area.size.width < 1160
            let gap: CGFloat = compact ? 9 : 18
            // Equal flexible outer columns keep rating controls centered at every window size.
            HStack(spacing: gap) {
                PhotoNotes(model: model, shot: shot, readout: readout, compact: compact)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: gap) {
                    Divider().frame(height: 38)
                    colors
                    Divider().frame(height: 38)
                    RatingSummary(model: model, shot: shot)
                    Divider().frame(height: 38)
                }.fixedSize()
                CameraSummary(shot: shot, compact: compact)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, compact ? 12 : 20)
            .frame(width: area.size.width, height: area.size.height)
        }
        .frame(height: 54).background(Color.panel)
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Color label").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(0..<5, id: \.self) { i in
                    Button {
                        model.color(i)
                    } label: {
                        Circle().fill(Color.picks[i]).frame(width: 14, height: 14).padding(3)
                            .overlay(
                                Circle().strokeBorder(
                                    shot.xmp.label.map(model.colorFor) == Color.picks[i]
                                        ? Color.primary : .clear,
                                    lineWidth: 1.5)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.labelNames[i])
                    .help(model.labelNames[i])
                }
                Button {
                    model.color(nil)
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.plain).foregroundStyle(Color.fog)
                .disabled(shot.xmp.label?.isEmpty != false)
                .help("Clear color label · ⌘0")
            }
        }
        .fixedSize()
    }
}
