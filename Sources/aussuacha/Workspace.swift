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
                SymbolButton("keyboard", "Tastatur") { model.panel = .guide }
                SymbolButton("gearshape", "Persönliche Auswahl") { model.panel = .model }
            }.padding(.horizontal, 18).frame(height: 52).background(Color.panel)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text("Bilderordner").font(.system(size: 26, weight: .semibold))
                        Spacer()
                        Button {
                            model.choose()
                        } label: {
                            Label("Ordner öffnen", systemImage: "folder.badge.plus").padding(.horizontal, 9)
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
                                Text("Sichtung starten").font(.title3.bold())
                                Text("⌘O öffnet einen Ordner mit allen Unterordnern.").foregroundStyle(Color.fog)
                            }.frame(maxWidth: .infinity).padding(.vertical, 70).background(
                                Color.panel, in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    } else {
                        HStack {
                            Text("Zuletzt geöffnet").font(.headline)
                            Spacer()
                            Button("Liste leeren") {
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
                Label("Lokale Analyse", systemImage: "internaldrive")
                Spacer()
                Text("Unterordner eingeschlossen   ·   Lightroom-Vorschauen ausgeblendet")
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
    @AppStorage("filmWidth") private var storedFilmWidth = Double(Filmstrip.defaultWidth)
    @GestureState private var filmDrag: CGFloat = 0

    private var filmWidth: CGFloat {
        Filmstrip.clamp(CGFloat(storedFilmWidth) + filmDrag)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.immersive {
                topbar
                if !model.skippedPaths.isEmpty {
                    Label(
                        "\(model.skippedPaths.count) Einträge nicht lesbar. Zugriffsrechte prüfen und mit ⌘R neu laden.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .help(model.skippedPaths.sorted().prefix(12).joined(separator: "\n"))
                    .font(.callout).foregroundStyle(.orange).padding(.bottom, 9)
                }
                Divider()
            }
            if let shot = model.selected {
                HStack(spacing: 0) {
                    if model.film && !model.immersive {
                        Filmstrip(model: model, width: filmWidth)
                            .frame(width: filmWidth)
                            .overlay(alignment: .trailing) { filmHandle.offset(x: 4) }
                            .zIndex(1)
                        Divider()
                    }
                    GeometryReader { geo in
                        HStack(spacing: 0) {
                            Loupe(model: model, shot: shot)
                            if model.inspector && (!model.immersive || model.zoom == 0) {
                                let outside: CGFloat = model.immersive ? 0 : (model.film ? filmWidth + 44 : 43)
                                let width = min(
                                    model.detailWidth ?? ((geo.size.width + outside) * 0.27).rounded(),
                                    geo.size.width * 0.49)
                                Closeups(model: model, shot: shot).frame(width: width)
                                    .overlay(alignment: .leading) { handle(width).offset(x: -3) }
                                    .onChange(of: width, initial: true) { _, value in model.effectiveWidth = value
                                    }
                            }
                        }
                    }
                    if !model.immersive {
                        Divider()
                        rail(shot)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        if model.immersive && model.zoom == 0 {
                            Button {
                                NSApp.keyWindow?.toggleFullScreen(nil)
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 31, height: 31).background(.black.opacity(0.64), in: Circle())
                            }.buttonStyle(.plain).padding(12).help("Vollbild verlassen · F")
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if model.immersive {
                            RatingSummary(model: model, shot: shot)
                                .padding(.horizontal, 18).padding(.vertical, 6)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)).padding(10)
                        }
                    }
                if !model.immersive {
                    Divider()
                    DecisionBar(model: model, shot: shot)
                }
            } else {
                ContentUnavailableView {
                    Label(
                        model.scanning
                            ? "Ordner wird gelesen …"
                            : model.query.active ? "Keine Treffer" : "Keine unterstützten Aufnahmen",
                        systemImage: "photo.on.rectangle")
                } actions: {
                    if model.query.active {
                        Button("Alle anzeigen") { model.query = Query() }
                    } else if !model.scanning {
                        Button("Anderen Ordner öffnen") { model.choose() }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.canvas)
            }
            if !model.immersive {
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
            if model.spaceDown != nil { model.releaseSpace(.infinity) }
            model.originalKey = nil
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
                        storedFilmWidth = Double(Filmstrip.clamp(CGFloat(storedFilmWidth) + value.translation.width))
                    }
            )
            .help("Filmstreifen breiter oder schmaler ziehen · Doppelklick für Standardbreite")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Breite des Filmstreifens")
            .accessibilityValue("\(Int(filmWidth)) Punkte")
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
            .help("Breite ziehen · Doppelklick zum Zurücksetzen")
    }
    func rail(_ shot: Shot) -> some View {
        let hasFaces = shot.hasFaces
        return VStack(spacing: 8) {
            SymbolButton(
                "arrow.up.and.down.and.arrow.left.and.right",
                hasFaces ? "Verschiebbarer Ausschnitt · ⌘." : "Verschiebbarer Ausschnitt · Punkt oder ⌘.",
                active: model.inspector && (!hasFaces || model.sideCenter != nil)
            ) { model.toggleSidePan() }
            Divider().frame(width: 25)
            SymbolButton(
                "plusminus.circle", "Automatische Belichtung · A · Zum Vergleichen V gedrückt halten",
                active: model.automaticExposure
            ) {
                model.automaticExposure.toggle()
            }
            SymbolButton("exclamationmark.triangle", "Lichterwarnung · J", active: model.showClipping) {
                model.showClipping.toggle()
            }
            SymbolButton("info.circle", "Kamera, Belichtung und Rauschen · I", active: model.showInfo) {
                model.showInfo.toggle()
            }
            SymbolButton("clock.arrow.2.circlepath", "Funkuhr abgleichen · U") { model.panel = .clock }
            // Keep the other controls stationary as detection results arrive.
            if hasFaces {
                Divider().frame(width: 25)
                SymbolButton(
                    "person.crop.rectangle.stack", "Gesichter · Punkt",
                    active: model.inspector && model.sideCenter == nil
                ) { model.toggleFaces() }
                SymbolButton("face.smiling", "Gesichtsausdruck und Schärfe", active: model.faceMarks) {
                    model.faceMarks.toggle()
                }
                SymbolButton("viewfinder", "Gesichtsrahmen anzeigen", active: model.boxes) { model.boxes.toggle() }
            }
            Spacer()
            SymbolButton("keyboard", "Tastatur und Hilfe") { model.panel = .guide }
            SymbolButton("gearshape", "Persönliche Auswahl und Einstellungen") { model.panel = .model }
        }.frame(width: 42).padding(.vertical, 10)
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
        .frame(height: 52)
    }

    private func navigation(compact: Bool, wide: Bool) -> some View {
        let folder = model.folder?.lastPathComponent ?? ""
        return HStack(spacing: compact ? 2 : 6) {
            SymbolButton("house", "Zur Startseite") { model.stop() }
            Menu {
                Button("Ordner öffnen …") { model.choose() }
                Button("Ordner neu einlesen") { model.rescan() }.disabled(!model.canRescan)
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
            .accessibilityLabel("Ordner · \(folder)")
            .help(model.folder?.path ?? "Ordner öffnen")
            Button {
                model.rescan()
            } label: {
                HStack(spacing: 6) {
                    if model.reloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise").fontWeight(.semibold)
                    }
                    if wide { Text(model.reloading ? "Lese ein …" : "Neu einlesen").fontWeight(.medium) }
                }
                .font(.system(size: 12))
                .foregroundStyle(model.needsReload ? Color.appBlue : Color.primary)
                .frame(width: wide ? 112 : 30, height: 29)
                .background(
                    model.needsReload ? Color.appBlue.opacity(0.16) : Color.control,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(Rectangle())
            }
            .fixedSize().buttonStyle(.plain)
            .help("Ordner und Unterordner auf neue Bilder und Änderungen prüfen · ⌘R")
            .accessibilityLabel("Ordner neu einlesen")
            .disabled(!model.canRescan)
            SymbolButton("sidebar.left", "Filmstreifen · Y", active: model.film) { model.film.toggle() }
        }
    }

    private func zoomControls(compact: Bool, wide: Bool) -> some View {
        HStack(spacing: compact ? 2 : 5) {
            // Reserve the slider width so that zooming never moves the filters.
            let sliderWidth: CGFloat = compact ? 54 : wide ? 100 : 75
            if model.zoom > 0 {
                Slider(
                    value: Binding(
                        get: { log2(max(0.25, model.zoom)) },
                        set: { value in
                            model.zoom = abs(value) < 0.06 ? 1 : exp2(value)
                        }), in: -2...3
                )
                .frame(width: sliderWidth).controlSize(.small).help("Vergrößerung · 25 bis 800 Prozent")
            } else {
                Color.clear.frame(width: sliderWidth, height: 1)
            }
            Button {
                model.zoom = 0
            } label: {
                if compact {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").frame(width: 30)
                } else {
                    Text("Einpassen").fontWeight(model.zoom == 0 ? .semibold : .regular).frame(width: 76)
                }
            }
            .buttonStyle(.plain)
            .frame(height: 38)
            .accessibilityLabel("Einpassen")
            .accessibilityValue(model.zoom == 0 ? "Aktiv" : "Inaktiv")
            .help("Ganzes Bild einpassen")
            .overlay(alignment: .bottom) {
                if model.zoom == 0 { Rectangle().frame(height: 2) }
            }
            Button {
                if model.zoom > 0 { model.zoom = 1 } else { model.startZoom(auto: true, factor: model.preset) }
            } label: {
                Text("\(Int(((model.zoom == 0 ? model.preset : model.zoom)*100).rounded())) %")
                    .monospacedDigit()
                    .frame(width: 46, height: 38)
            }.buttonStyle(.plain).overlay(alignment: .bottom) {
                if model.zoom > 0 { Rectangle().frame(height: 2) }
            }.help(model.zoom > 0 ? "Auf 100 % zurücksetzen" : "Motiv vergrößern · Leertaste")
            Menu {
                ForEach(Session.zoomSteps, id: \.self) { step in
                    Button("\(Int(step*100)) %") {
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
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Zoomstufe wählen")
            SymbolButton("arrow.up.left.and.arrow.down.right", "Vollbild · F") {
                NSApp.keyWindow?.toggleFullScreen(nil)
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
                        ? "Eingelesen \(model.shots.count)/\(model.total)"
                        : "Analyse \(model.analyzed)/\(model.total)")
            } else {
                Text(model.total == 1 ? "1 Bild" : "\(model.total) Bilder")
            }
            if model.needsReload && !model.reloading {
                Button("Änderungen laden ⌘R") { model.rescan() }.foregroundStyle(Color.appBlue)
                    .disabled(!model.canRescan)
            }
            if model.failed > 0 { Text("\(model.failed) nicht lesbar").foregroundStyle(.orange) }
            Text("Auswahl \(model.keptCount)  ·  KI empfiehlt \(model.suggestedCount) mit 1 ★")
                .help("Die KI bewertet alle lesbaren Fotos. Für die übrigen empfiehlt sie 0 Sterne.")
            if !model.marked.isEmpty { Text("\(model.marked.count) markiert").foregroundStyle(Color.appBlue) }
            Spacer()
            if model.busy {
                Text("Speichere …")
            } else if model.reloading {
                Text("Suche nach neuen Bildern …").foregroundStyle(Color.primary)
            } else if !model.message.isEmpty {
                Text(model.message).foregroundStyle(Color.primary)
            } else if let s = model.selected {
                Text(s.name).truncationMode(.middle).help(s.name)
                if let i = model.index { Text("\(i+1) / \(model.visible.count)").fixedSize() }
            }
        }.monospacedDigit().buttonStyle(.plain).lineLimit(1).font(.caption).foregroundStyle(Color.fog).padding(
            .horizontal, 14
        ).frame(height: 27)
            .background(Color(nsColor: .windowBackgroundColor))
    }
    var more: some View {
        Menu {
            Menu("Vorschläge übernehmen") {
                Button("Aktuelle Serie (\(model.currentGroup.count)) …") {
                    model.prepare(model.currentGroup, title: "Ganze Serie")
                }
                Button("Markierung (\(model.marked.count)) …") {
                    model.prepare(model.shots.filter { model.marked.contains($0.id) }, title: "Alle Markierten")
                }.disabled(model.marked.isEmpty)
                Button("Sichtbare Auswahl (\(model.visible.count)) …") {
                    model.prepare(model.visible, title: "Aktuelle Filteransicht")
                }
            }
            Divider()
            Button("Markierte Bilder zur Serie verbinden") {
                model.assignGroup(model.shots.filter { model.marked.contains($0.id) }, together: true)
            }.disabled(model.marked.count < 2)
            Button("Aktuelle Serie auflösen") { model.assignGroup(model.currentGroup, together: false) }.disabled(
                model.currentGroup.count < 2)
            Button("Automatische Gruppen wiederherstellen") {
                model.notes.series.removeAll()
                model.persist()
                model.regroup(force: true)
            }
            Button("Alle Markierungen lösen") {
                model.marked.removeAll()
                model.updateList()
            }
            Divider()
            Toggle("Nach Bewertung weiterschalten", isOn: Bindable(model).autoAdvance)
            Button("Persönliche Auswahl und Einstellungen …") { model.panel = .model }
            Button("Tastatur und Hilfe …") { model.panel = .guide }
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
        HStack(spacing: 18) {
            HStack(spacing: 10) {
                Text(current).font(.system(size: 26, weight: .bold)).monospacedDigit().help(
                    "XMP · \(shot.role)")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Aktuelle Bewertung").font(.system(size: 12, weight: .semibold))
                    HStack(spacing: 5) {
                        ForEach(1...5, id: \.self) { n in
                            Button {
                                model.rate(n)
                            } label: {
                                Image(systemName: (shot.xmp.rating ?? 0) >= n ? "star.fill" : "star").font(
                                    .system(size: 17, weight: .medium)
                                )
                                .foregroundStyle(
                                    (shot.xmp.rating ?? 0) >= n ? Color.primary : Color.primary.opacity(0.45))
                            }.buttonStyle(.plain)
                                .help(
                                    [
                                        "", "1 · Behalten", "2 · Auch in Schwarzweiß",
                                        "3 · Highlight fürs Brautpaar", "4 Sterne", "5 Sterne",
                                    ][n] + (model.autoAdvance ? " und weiter" : ""))
                        }
                        Button {
                            model.rate(0)
                        } label: {
                            Image(systemName: "xmark.circle")
                        }.buttonStyle(.plain).foregroundStyle(Color.fog).help(model.autoAdvance ? "0 Sterne und weiter" : "0 Sterne")
                    }
                }
            }
            Divider().frame(height: 38)
            Button {
                model.showInfo.toggle()
            } label: {
                HStack(spacing: 10) {
                    Text(shot.prediction.map { "\($0.stars) ★" } ?? "–").font(.system(size: 26, weight: .bold))
                        .monospacedDigit()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(suggestionTitle).font(.system(size: 12, weight: .semibold))
                        if let p = shot.prediction {
                            HStack(spacing: 5) {
                                Text(p.keep ? "Behalten" : "Keine Auswahl").font(
                                    .system(size: 15, weight: .semibold))
                                if p.uncertain { Image(systemName: "questionmark.circle") }
                            }.onChange(of: shot.id + "-\(p.stars)" + model.displayToken.uuidString, initial: true)
                            { _, _ in
                                if model.selected === shot { model.displayedStars = p.stars }
                            }
                        } else {
                            Text(shot.unreadable ? "Nicht verfügbar" : "Analyse …")
                        }
                    }.frame(minWidth: 123, alignment: .leading)
                }.foregroundStyle(Color.appBlue).contentShape(Rectangle())
            }.buttonStyle(.plain).help((shot.prediction?.reason ?? "Vorschlag") + " · Details mit I einblenden")
        }.lineLimit(1).fixedSize()
    }
    private var suggestionTitle: String {
        if let n = shot.xmp.rating, n != 0, let next = shot.prediction?.stars, n != next {
            return "KI · ↩  " + (n < 0 ? "×" : String(n)) + " → " + String(next) + " ★"
        }
        return model.scanning || model.analyzed < model.total ? "KI · vorläufig" : "KI-Vorschlag  ↩"
    }
    private var current: String {
        guard let n = shot.xmp.rating else { return "–" }
        return n < 0 ? "×" : "\(n)"
    }
}

struct DecisionBar: View {
    let model: Session
    let shot: Shot
    var body: some View {
        HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Farbmarkierung").font(.system(size: 12, weight: .semibold))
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
                    .help("Farbe entfernen · ⌘0")
                }
            }
            Divider().frame(height: 38)
            RatingSummary(model: model, shot: shot)
        }
        .frame(maxWidth: .infinity).frame(height: 59).background(Color.panel)
    }
}
