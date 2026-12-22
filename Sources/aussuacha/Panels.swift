import SwiftUI

struct ClockPanel: View {
    let model: Session
    let shot: Shot
    @State private var date = ""
    @State private var time = ""
    @State private var subset = false
    @State private var priorZoom: CGFloat = 0
    @State private var priorCenter = CGPoint.zero
    @FocusState private var focus: Bool
    var candidates: [Shot] {
        model.shots.filter { $0.camera == shot.camera && (!subset || model.marked.contains($0.id)) }
    }
    var delta: Int? { shot.info.date.flatMap { WallTime.offset(original: $0, day: date, time: time) } }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 8) {
                    Loupe(model: model, shot: shot, clock: true)
                    HStack {
                        Text(shot.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Einpassen") { model.zoom = 0 }
                        Button("100 %") { model.zoom = 1 }
                        Button("200 %") { model.zoom = 2 }
                    }.controlSize(.small).padding(.horizontal, 15).padding(.bottom, 12)
                }.background(Color.canvas)
                form.frame(width: 355)
            }
            Divider()
            HStack {
                Text("Originale bleiben unverändert").foregroundStyle(Color.fog).font(.caption)
                Spacer()
                Button("Abbrechen") { model.panel = nil }.keyboardShortcut(.cancelAction)
                let valid = candidates.filter { $0.info.date != nil }
                Button(
                    valid.count == 1 ? "Für 1 Bild in XMP sichern" : "Für \(valid.count) Bilder in XMP sichern"
                ) {
                    if let delta { model.synchronize(valid, by: delta) }
                }.buttonStyle(.borderedProminent).tint(.action).foregroundStyle(.white)
                    .disabled(
                        delta == nil || valid.isEmpty || model.scanning
                            || valid.contains(where: { $0.issue != nil }))
            }.padding(16)
        }.frame(
            width: min(1050, (NSScreen.main?.visibleFrame.width ?? 1200) - 100),
            height: min(670, (NSScreen.main?.visibleFrame.height ?? 800) - 110)
        )
        .onAppear {
            let d = shot.info.date
            date = d.map(WallTime.day.string) ?? ""
            priorZoom = model.zoom
            priorCenter = model.center
            model.zoom = 0
            model.center = CGPoint(x: 0.5, y: 0.5)
            focus = true
        }.onDisappear {
            model.zoom = priorZoom
            model.center = priorCenter
        }
    }
    var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("Funkuhr abgleichen", systemImage: "clock.arrow.2.circlepath").font(.title2.bold())
                Text(shot.camera).fontWeight(.semibold)
                if shot.info.serial == nil {
                    Text(
                        "Keine Seriennummer. Bei mehreren Kameras dieses Modells zuerst passende Bilder markieren."
                    )
                    .foregroundStyle(.orange).font(.callout)
                }
                Divider()
                if let original = shot.info.date {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Aufnahmezeit der Kamera", systemImage: "lock").foregroundStyle(Color.fog)
                        Text(WallTime.stamp.string(from: original)).font(.title3.monospacedDigit())
                        if let other = shot.xmp.date {
                            Text(
                                "XMP   \(WallTime.stamp.string(from:other))\nBisher   \(WallTime.delta(Int(other.timeIntervalSince(original))))"
                            )
                            .font(.caption.monospacedDigit()).foregroundStyle(Color.fog)
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Uhrzeit auf der Funkuhr")
                        HStack {
                            TextField("HH:mm:ss", text: $time).focused($focus)
                            TextField("TT.MM.JJJJ", text: $date)
                        }.font(.title3.monospacedDigit()).textFieldStyle(.roundedBorder)
                        HStack {
                            Button("Vortag") {
                                date = WallTime.day.string(from: original.addingTimeInterval(-86400))
                            }
                            Button("Aufnahmetag") { date = WallTime.day.string(from: original) }
                            Button("Folgetag") {
                                date = WallTime.day.string(from: original.addingTimeInterval(86400))
                            }
                        }.controlSize(.small)
                    }
                    Picker("Geltungsbereich", selection: $subset) {
                        Text("Ganze Kamera").tag(false)
                        Text("Nur Markierung").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    let list = candidates
                    let valid = list.filter { $0.info.date != nil }
                    if model.scanning {
                        Text("Kameradaten werden eingelesen …")
                    } else if valid.isEmpty {
                        Text("Keine passenden Aufnahmen.").foregroundStyle(.orange)
                    } else {
                        Text(
                            "\(valid.count) \(valid.count == 1 ? "Aufnahme" : "Aufnahmen") · \(valid.filter { $0.xmp.date != nil }.count) mit XMP-Zeit"
                        ).font(.callout)
                        if valid.count < list.count {
                            Text("\(list.count-valid.count) ohne EXIF-Zeit bleiben ausgenommen.").foregroundStyle(
                                .orange)
                        }
                        if valid.contains(where: { $0.issue != nil }) {
                            Text("XMP-Fehler im Bereich. Bitte Auswahl eingrenzen.").foregroundStyle(.orange)
                        }
                    }
                    if let delta {
                        Text(WallTime.delta(delta)).font(.title2.bold().monospacedDigit()).foregroundStyle(
                            Color.appBlue)
                        if abs(delta) >= 43200 { Text("Großer Versatz. Datum prüfen.").foregroundStyle(.orange) }
                        Text("Ausgehend von der EXIF-Zeit").font(.caption).foregroundStyle(Color.fog)
                        ForEach(Array(([shot] + valid.filter { $0 !== shot }.prefix(3)))) { s in
                            if let d = s.info.date {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(s.name).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.fog)
                                    Text(
                                        "\(WallTime.time.string(from:d))  →  \(WallTime.stamp.string(from:d.addingTimeInterval(Double(delta))))"
                                    )
                                }.font(.caption.monospacedDigit())
                            }
                        }
                    } else {
                        Text("Sechs Ziffern eingeben, z. B. 143215.").font(.caption).foregroundStyle(Color.fog)
                    }
                } else {
                    Text(
                        "Diese Aufnahme enthält keine ursprüngliche EXIF-Zeit. Bitte ein anderes Referenzfoto wählen."
                    )
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }
}

struct BatchPanel: View {
    let model: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Vorschläge übernehmen").font(.title2.bold())
            Text(model.scope).font(.headline)
            if !model.skippedPaths.isEmpty {
                Text("Einträge ohne Leserechte fehlen in dieser Auswahl.").foregroundStyle(.orange)
            }
            Text(
                "Der Stapel übernimmt Vorschläge für Fotos ohne Sterne. Manuell gesetzte oder bereits übernommene Bewertungen bleiben erhalten."
            )
            .foregroundStyle(Color.fog).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack {
                    ForEach(model.bulk, id: \.shot.id) { item in
                        HStack {
                            Text(item.shot.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(item.edit?.rating ?? 0) ★").foregroundStyle(Color.appBlue)
                        }
                    }
                }
            }.frame(height: 185)
            HStack {
                Spacer()
                Button("Abbrechen") { model.panel = nil }.keyboardShortcut(.cancelAction)
                Button("\(model.bulk.count) Bewertungen speichern") {
                    let jobs = model.bulk
                    model.panel = nil
                    model.write(jobs, title: "\(jobs.count) Vorschläge bestätigt")
                }.disabled(model.bulk.isEmpty).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 500)
    }
}
struct SettingsPanel: View {
    @Bindable var model: Session
    @State private var clear = false
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Persönliche Auswahl").font(.title2.bold())
            Text(
                "aussuacha schlägt 0 oder 1 Stern vor. Du vergibst 2 Sterne für Schwarzweiß und 3 Sterne für Highlights. Pro Motiv kommen bis zu zwei Varianten infrage."
            )
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("Lernstand", systemImage: "sparkles").font(.headline).foregroundStyle(Color.appBlue)
                    Spacer()
                    Toggle("Persönliche Vorschläge", isOn: $model.personalized)
                        .toggleStyle(.switch).controlSize(.small)
                        .help(
                            "Ausgeschaltet siehst du die allgemeine Auswahl. Das Modell lernt weiter. Sterne bleiben unverändert."
                        )
                }
                if !model.personalized {
                    Text("Allgemeine Vorschläge aktiv. Dein Modell lernt im Hintergrund weiter.")
                        .font(.callout).foregroundStyle(Color.appBlue)
                }
                Text(model.learningReport).font(.callout).monospacedDigit()
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.control, in: RoundedRectangle(cornerRadius: 9))
            Text(
                "Sterne werden sofort gespeichert. Nach der Sichtung von mindestens 95 % der lesbaren Fotos lernt aussuacha automatisch. Ungesehene und mit K übersprungene Bilder bleiben außen vor."
            )
            .font(.callout).foregroundStyle(Color.fog).fixedSize(horizontal: false, vertical: true)
            Divider()
            Toggle("Nach Bewertung weiterschalten", isOn: $model.autoAdvance)
                .toggleStyle(.switch).controlSize(.small)
                .help("Nach Sternen, Enter oder X zum nächsten Bild wechseln.")
            Text("Farbbezeichnungen für XMP").font(.headline)
            Text(
                "Die Texte müssen genau mit den Farbbeschriftungen in Adobe übereinstimmen. Änderungen gelten ab der nächsten Farbvergabe."
            )
            .font(.callout).foregroundStyle(Color.fog)
            HStack {
                ForEach(0..<5, id: \.self) { i in
                    VStack {
                        Circle().fill(Color.picks[i]).frame(width: 10, height: 10)
                        TextField(Session.colors[i], text: $model.labelNames[i])
                    }
                }
            }
            HStack {
                Button("Bridge DE") { model.labelNames = Session.bridge }
                Button("Lightroom DE") { model.labelNames = Session.colors }
                Button("Englisch") { model.labelNames = ["Red", "Yellow", "Green", "Blue", "Purple"] }
                Button("Bridge EN") { model.labelNames = ["Select", "Second", "Approved", "Review", "To Do"] }
            }.controlSize(.small)
            Divider()
            HStack {
                Button("Cache leeren") {
                    model.panel = nil
                    model.clearCache()
                }
                Button("Lernmodell zurücksetzen …", role: .destructive) { clear = true }
                Spacer()
                Button("Fertig") {
                    for i in 0..<5 where model.labelNames[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        model.labelNames[i] = Session.colors[i]
                    }
                    model.panel = nil
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 595)
            .alert("Persönliches Modell löschen?", isPresented: $clear) {
                Button("Abbrechen", role: .cancel) {}
                Button("Zurücksetzen", role: .destructive) {
                    model.panel = nil
                    model.resetModel()
                }
            } message: {
                Text(
                    "Lokale Trainingsentscheidungen, Ablehnungen, Messwerte und der Rückgängig-Verlauf gehen verloren. Alle XMP-Bewertungen und Bilder bleiben erhalten."
                )
            }
    }
}

struct Guide: View {
    let model: Session
    let keys = [
        ("↩", "KI-Vorschlag übernehmen, auch bei vorhandenen Sternen"),
        ("0 – 5  ·  ↩  ·  X", "Weiterschalten im Menü „Sichtung“ ein- oder ausschalten"),
        ("0 – 5", "0 keine Auswahl, 1 behalten, 2 Schwarzweiß, 3 Highlight"),
        ("6 – 9  ·  P  ·  ⌘0", "Rot, Gelb, Grün, Blau, Lila oder Farbe entfernen"),
        ("X   ·   K", "Vorschlag ablehnen oder ohne Entscheidung überspringen"),
        ("↑ ↓   ·   ← →", "Ohne Bewertung blättern oder zur nächsten Serie springen"),
        ("⌘↑ ↓", "Innerhalb einer Serie blättern"),
        ("B", "Zum sichtbaren Serienfavoriten und wieder zurück"),
        ("A  ·  J", "Automatische Belichtung oder Lichterwarnung umschalten"),
        ("V halten", "Unkorrigierte Vorschau ohne Lichterwarnung zeigen"),
        ("E  ·  F  ·  I", "Einpassen, Vollbild oder Aufnahmeinformationen"),
        ("Leertaste   ·   Z", "Motiv oder Mitte vergrößern. Leertaste für kurze Prüfung halten."),
        ("Klick   ·   Ziehen", "Eigenen Ausschnitt prüfen oder im Zoom verschieben"),
        ("← →  ·  +  ·  −", "Im Zoom das Gesicht wechseln oder die Vergrößerung ändern"),
        ("Y  ·  .  ·  ⌘.", "Filmstreifen, Nahaufnahmen, verschiebbarer Seitenausschnitt"),
        ("⌥+  ·  ⌥−", "Nahaufnahmen breiter oder schmaler anzeigen"),
        ("T  ·  ⌘Klick  ·  ⇧Klick", "Einzelbild markieren, Auswahl ergänzen oder Bereich markieren"),
        ("⇧⌘Klick", "Ganze Motivgruppe markieren"),
        ("U  ·  ⌘O  ·  ⌘R", "Funkuhr, Ordner öffnen oder neu einlesen"),
        ("⌘Z   ·   ⇧⌘Z", "Letzte Änderung rückgängig machen oder wiederholen"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Schnell sichten").font(.title2.bold())
            Text(
                "✓ empfiehlt einen Stern. Die Zahlen 0 bis 9 zeigen Alternativen, 9 ist die beste. Gesicht und Schärfe reichen ebenfalls von 0 bis 9. Die Zahl am Gesicht bewertet Augenöffnung und Ausdruck. Der Bogen zeigt die Schärfe."
            ).font(.callout).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 17, verticalSpacing: 9) {
                    ForEach(keys, id: \.0) { item in
                        GridRow {
                            Text(item.0).fontWeight(.medium).foregroundStyle(Color.appBlue)
                            Text(item.1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 10)
            }
            .frame(height: 336)
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            Text(
                "aussuacha schreibt ausschließlich XMP-Sidecars. JPEG und DNG können in Adobe abweichen. Vor einem Wechsel aktuelle Katalogdaten sichern und externe Änderungen mit ⌘R laden."
            )
            .font(.callout).foregroundStyle(Color.fog).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Fertig") { model.panel = nil }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 650)
    }
}
struct Failure: View {
    let model: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Aktion nicht abgeschlossen", systemImage: "exclamationmark.triangle").font(.title2.bold())
                .foregroundStyle(.orange)
            Text(model.error).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            HStack {
                Button("Schließen") { model.panel = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                if let folder = model.folder {
                    Button("Neu einlesen") {
                        model.panel = nil
                        model.open(folder, restoring: model.selected?.id)
                    }
                }
                if let retry = model.retry {
                    Button("Erneut versuchen") {
                        model.panel = nil
                        retry()
                    }
                }
            }
        }.padding(24).frame(width: 520)
    }
}
