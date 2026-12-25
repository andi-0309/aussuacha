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
                        Button("Fit") { model.zoom = 0 }
                        Button("100%") { model.zoom = 1 }
                        Button("200%") { model.zoom = 2 }
                    }.controlSize(.small).padding(.horizontal, 15).padding(.bottom, 12)
                }.background(Color.canvas)
                form.frame(width: 355)
            }
            Divider()
            HStack {
                Text("Original files stay unchanged").foregroundStyle(Color.fog).font(.caption)
                Spacer()
                Button("Cancel") { model.panel = nil }.keyboardShortcut(.cancelAction)
                let valid = candidates.filter { $0.info.date != nil }
                Button(
                    valid.count == 1 ? "Save to XMP for 1 photo" : "Save to XMP for \(valid.count) photos"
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
                Label("Sync camera clock", systemImage: "clock.arrow.2.circlepath").font(.title2.bold())
                Text(shot.camera).fontWeight(.semibold)
                if shot.info.serial == nil {
                    Text(
                        "No serial number. If you used more than one camera of this model, mark the relevant photos first."
                    )
                    .foregroundStyle(.orange).font(.callout)
                }
                Divider()
                if let original = shot.info.date {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Camera capture time", systemImage: "lock").foregroundStyle(Color.fog)
                        Text(WallTime.stamp.string(from: original)).font(.title3.monospacedDigit())
                        if let other = shot.xmp.date {
                            Text(
                                "XMP   \(WallTime.stamp.string(from:other))\nCurrent offset   \(WallTime.delta(Int(other.timeIntervalSince(original))))"
                            )
                            .font(.caption.monospacedDigit()).foregroundStyle(Color.fog)
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Reference clock time")
                        HStack {
                            TextField("HH:mm:ss", text: $time).focused($focus)
                            TextField("YYYY-MM-DD", text: $date)
                        }.font(.title3.monospacedDigit()).textFieldStyle(.roundedBorder)
                        HStack {
                            Button("Day before") {
                                date = WallTime.day.string(from: original.addingTimeInterval(-86400))
                            }
                            Button("Capture date") { date = WallTime.day.string(from: original) }
                            Button("Day after") {
                                date = WallTime.day.string(from: original.addingTimeInterval(86400))
                            }
                        }.controlSize(.small)
                    }
                    Picker("Apply to", selection: $subset) {
                        Text("All from this camera").tag(false)
                        Text("Marked only").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    let list = candidates
                    let valid = list.filter { $0.info.date != nil }
                    if model.scanning {
                        Text("Reading camera metadata…")
                    } else if valid.isEmpty {
                        Text("No matching photos.").foregroundStyle(.orange)
                    } else {
                        Text(
                            "\(valid.count) \(valid.count == 1 ? "photo" : "photos") · \(valid.filter { $0.xmp.date != nil }.count) with XMP time"
                        ).font(.callout)
                        if valid.count < list.count {
                            Text("Skipped \(list.count-valid.count) without an EXIF timestamp.").foregroundStyle(
                                .orange)
                        }
                        if valid.contains(where: { $0.issue != nil }) {
                            Text("Some photos have XMP errors. Narrow the selection.").foregroundStyle(.orange)
                        }
                    }
                    if let delta {
                        Text(WallTime.delta(delta)).font(.title2.bold().monospacedDigit()).foregroundStyle(
                            Color.appBlue)
                        if abs(delta) >= 43200 { Text("Large offset. Check the date.").foregroundStyle(.orange) }
                        Text("Relative to the original EXIF time").font(.caption).foregroundStyle(Color.fog)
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
                        Text("Enter six digits, e.g. 143215.").font(.caption).foregroundStyle(Color.fog)
                    }
                } else {
                    Text(
                        "This photo has no original EXIF timestamp. Choose a different reference photo."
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
            Text("Apply AI suggestions").font(.title2.bold())
            Text(model.scope).font(.headline)
            if !model.skippedPaths.isEmpty {
                Text("This selection excludes files you don’t have permission to read.").foregroundStyle(.orange)
            }
            Text(
                "This applies suggestions to unstarred photos. Ratings you’ve already set or accepted will stay unchanged."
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
                Button("Cancel") { model.panel = nil }.keyboardShortcut(.cancelAction)
                Button("Save \(model.bulk.count) \(model.bulk.count == 1 ? "rating" : "ratings")") {
                    let jobs = model.bulk
                    model.panel = nil
                    model.write(jobs, title: "Accepted \(jobs.count) \(jobs.count == 1 ? "suggestion" : "suggestions")")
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
            Text("Personal Selection").font(.title2.bold())
            Text(
                "aussuacha suggests 0 or 1 star and picks up to two photos per series. Use 2 stars for black-and-white edits and 3 for highlights."
            )
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("Learning progress", systemImage: "sparkles").font(.headline).foregroundStyle(Color.appBlue)
                    Spacer()
                    Toggle("Personalized suggestions", isOn: $model.personalized)
                        .toggleStyle(.switch).controlSize(.small)
                        .help(
                            "Turn this off for standard suggestions. Your model keeps learning and your ratings stay the same."
                        )
                }
                if !model.personalized {
                    Text("Showing standard suggestions. Your model is still learning in the background.")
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
                "Ratings save immediately. Once you’ve viewed 95% of the readable photos, aussuacha learns from your choices. It excludes unseen photos and those skipped with K."
            )
            .font(.callout).foregroundStyle(Color.fog).fixedSize(horizontal: false, vertical: true)
            Divider()
            Toggle("Auto-advance after rating", isOn: $model.autoAdvance)
                .toggleStyle(.switch).controlSize(.small)
                .help("Move to the next photo after a star rating, Return or X.")
            Toggle("Fade face ratings after a pause", isOn: $model.fadeMarks)
                .toggleStyle(.switch).controlSize(.small)
                .help("Move the pointer over the photo to bring the ratings back.")
            UpdatePreferences()
            Text("XMP color labels").font(.headline)
            Text(
                "Label names must match your Adobe color labels exactly. Changes apply the next time you assign a color."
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
                Button("Bridge") { model.labelNames = Session.bridge }
                Button("Lightroom") { model.labelNames = Session.colors }
            }.controlSize(.small)
            Divider()
            HStack {
                Button("Clear cache") {
                    model.panel = nil
                    model.clearCache()
                }
                Button("Reset personal model…", role: .destructive) { clear = true }
                Spacer()
                Button("Done") {
                    for i in 0..<5 where model.labelNames[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        model.labelNames[i] = Session.colors[i]
                    }
                    model.panel = nil
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 595)
            .alert("Reset your personal model?", isPresented: $clear) {
                Button("Cancel", role: .cancel) {}
                Button("Reset", role: .destructive) {
                    model.panel = nil
                    model.resetModel()
                }
            } message: {
                Text(
                    "This deletes your local training data, rejected suggestions, measurements and undo history. Your photos and XMP ratings stay intact."
                )
            }
    }
}

struct Guide: View {
    let model: Session
    let keys = [
        ("↩", "Accept the AI suggestion, replacing any existing rating"),
        ("0 – 5  ·  ↩  ·  X", "Set auto-advance for these keys in the Review menu"),
        ("0 – 5", "0 no selection, 1 keep, 2 black and white, 3 highlight"),
        ("6 – 9  ·  P  ·  ⌘0", "Red, yellow, green, blue, purple or clear color"),
        ("X   ·   K", "Reject the suggestion or skip without deciding"),
        ("↑ ↓   ·   ← →", "Browse photos without rating or jump between series"),
        ("⌘↑ ↓", "Browse within a series"),
        ("Hold C", "Preview the closest contender. Release to return without rating."),
        ("S   ·   H", "Fold series or show the photo alone"),
        ("Q", "Check the selection for gaps or quality issues. Press again to return."),
        ("B", "Jump to the visible series favorite and back"),
        ("A  ·  J", "Toggle auto exposure or highlight warnings"),
        ("Hold V", "See the original preview without highlight warnings"),
        ("E  ·  F", "Fit or toggle full screen"),
        ("Space   ·   Z", "Zoom to the subject or center. Hold Space for a quick look."),
        ("Click   ·   Drag", "Inspect a detail or pan while zoomed in"),
        ("← →  ·  +  ·  −", "Switch faces while zoomed in or change the zoom level"),
        ("Y  ·  .  ·  ⌘.", "Toggle the filmstrip, face close-ups or pan view"),
        ("⌥+  ·  ⌥−", "Widen or narrow the close-up panel"),
        ("T  ·  ⌘Click  ·  ⇧Click", "Mark one photo, add to marks or mark a range"),
        ("⇧⌘Click", "Mark the entire series"),
        ("U  ·  ⌘O  ·  ⌘R", "Sync camera clock, open folder or rescan"),
        ("⌘Z   ·   ⇧⌘Z", "Undo or redo the last change"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Quick review").font(.title2.bold())
            Text(
                "✓ suggests one star. Other photos score from 0 to 9, with 9 the highest. The number by each face rates eye openness and expression. The arc shows sharpness. Both scores use the same 0–9 scale."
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
                "aussuacha writes only to XMP sidecars. Adobe apps may handle JPEG and DNG metadata differently. Back up your catalog before switching apps and press ⌘R to load external changes."
            )
            .font(.callout).foregroundStyle(Color.fog).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { model.panel = nil }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 650)
    }
}
struct Failure: View {
    let model: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Couldn’t complete the action", systemImage: "exclamationmark.triangle").font(.title2.bold())
                .foregroundStyle(.orange)
            Text(model.error).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            HStack {
                Button("Close") { model.panel = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                if let folder = model.folder {
                    Button("Rescan") {
                        model.panel = nil
                        model.open(folder, restoring: model.selected?.id)
                    }
                }
                if let retry = model.retry {
                    Button("Try again") {
                        model.panel = nil
                        retry()
                    }
                }
            }
        }.padding(24).frame(width: 520)
    }
}
