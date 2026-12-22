import SwiftUI

/// Aggregate the XMP values for the whole folder as the session refreshes.
/// Changing the current image or hovering over a button never scans the photos.
struct FilterCounts: Equatable {
    static let unlabelled = "No color label"
    private(set) var stars = [Int](repeating: 0, count: 6)
    private(set) var colors = [Int](repeating: 0, count: 5)
    private(set) var noColor = 0
    private(set) var other: [String: Int] = [:]
    private var aliases: [String: Int] = [:]

    init(_ shots: [Shot] = [], labelNames: [String] = Session.bridge) {
        // A custom Adobe label set takes priority over the built-in sets.
        for names in [
            labelNames, Session.bridge, Session.colors,
            // Keep recognizing German labels in existing XMP sidecars.
            Session.germanBridge, Session.germanColors,
            ["Auswählen", "Zweitklassig", "Bestätigt", "Überprüfen", "Aufgaben"],
        ] {
            for (index, name) in names.prefix(5).enumerated() where !name.isEmpty && aliases[name] == nil {
                aliases[name] = index
            }
        }
        for shot in shots {
            let metadata = shot.xmp
            count(rating: metadata.rating, label: metadata.label)
        }
    }

    func index(of label: String) -> Int? { aliases[label] }

    fileprivate mutating func count(rating: Int?, label: String?) {
        // The rejected XMP value -1 is distinct from an absent rating or 0.
        let n = rating ?? 0
        if stars.indices.contains(n) { stars[n] += 1 }
        guard let label, !label.isEmpty else {
            noColor += 1
            return
        }
        if let i = index(of: label) { colors[i] += 1 } else { other[label, default: 0] += 1 }
    }

    fileprivate func matches(_ label: String?, color: String) -> Bool {
        if color.isEmpty { return true }
        guard let label, !label.isEmpty else { return color == Self.unlabelled }
        if color == Self.unlabelled { return false }
        if let i = index(of: color) { return index(of: label) == i }
        return label == color
    }
}

extension Session {
    func matches(_ s: Shot, color: String) -> Bool {
        color.isEmpty || filterCounts.matches(s.xmp.label, color: color)
    }
}

private struct CountButton<Mark: View>: View {
    let title: String
    let count: Int
    let active: Bool
    let choose: () -> Void
    @ViewBuilder let mark: () -> Mark
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let text = "\(count) \(count == 1 ? "photo" : "photos") in this folder"
        Button(action: choose) {
            VStack(spacing: 2) {
                mark().frame(height: 15)
                Text(String(count))
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.60)
                    .padding(.horizontal, count >= 10_000 ? 1.5 : 3)
                    .foregroundStyle(active ? Color.appBlue : Color.primary.opacity(0.78))
            }
            .frame(minWidth: 26, maxWidth: 46).frame(height: 36)
            .background(active ? Color.appBlue.opacity(0.15) : hovering ? Color.control : .clear, in: shape)
            .overlay {
                if active { shape.strokeBorder(Color.appBlue, lineWidth: 1.25) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(text)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help("\(title) · \(text)\n\(active ? "Remove this filter" : "Filter by this value")")
    }
}

struct FilterBar: View {
    @Bindable var model: Session

    var body: some View {
        GeometryReader { area in
            let width = area.size.width - (model.filterCounts.other.isEmpty ? 0 : 28)
            let compact = width < 790
            let labels = width >= 1080
            let cameraWidth: CGFloat = compact ? 122 : width < 865 ? 153 : 194
            HStack(spacing: compact ? 4 : 9) {
                ratings(labels: labels)
                colors(labels: labels)
                camera(width: width < 685 ? nil : cameraWidth, compact: compact)
                ordering(compact: compact)
                reset
            }
            .frame(width: area.size.width, height: area.size.height)
        }
        .onChange(of: model.labelNames) { model.updateList() }
    }

    private func ratings(labels: Bool) -> some View {
        HStack(spacing: 8) {
            if labels { Text("Stars").font(.callout.weight(.medium)).fixedSize() }
            HStack(spacing: 1) {
                ForEach(0...5, id: \.self) { i in
                    let active = model.query.stars == i
                    let title =
                        i == 0 ? "0 stars and unrated photos" : "\(i) \(i == 1 ? "star" : "stars")"
                    CountButton(
                        title: title, count: model.filterCounts.stars[i], active: active,
                        choose: { model.query.stars = active ? -2 : i }
                    ) {
                        HStack(spacing: 2) {
                            Text(String(i)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                            Image(systemName: i == 0 ? "star" : "star.fill")
                                .font(.system(size: 10, weight: .semibold))
                        }.foregroundStyle(active ? Color.appBlue : Color.primary)
                    }
                }
            }
            .padding(2)
            .background(Color.control, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    private func colors(labels: Bool) -> some View {
        let counts = model.filterCounts
        let current = model.query.color
        let custom = !current.isEmpty && current != FilterCounts.unlabelled && counts.index(of: current) == nil
        return HStack(spacing: 8) {
            if labels { Text("Color").font(.callout.weight(.medium)).fixedSize() }
            HStack(spacing: 1) {
                CountButton(
                    title: FilterCounts.unlabelled, count: counts.noColor,
                    active: current == FilterCounts.unlabelled,
                    choose: {
                        model.query.color = current == FilterCounts.unlabelled ? "" : FilterCounts.unlabelled
                    }
                ) {
                    Image(systemName: "circle.slash").font(.system(size: 13, weight: .medium))
                }
                ForEach(0..<5, id: \.self) { i in
                    let active = counts.index(of: current) == i
                    let label = model.labelNames[i]
                    let name = Session.colors[i]
                    CountButton(
                        title: label == name ? name : "\(name) · \(label)", count: counts.colors[i],
                        active: active,
                        choose: { model.query.color = active ? "" : label }
                    ) {
                        Circle()
                            .fill(Color.picks[i])
                            .overlay(Circle().strokeBorder(.black.opacity(0.25), lineWidth: 0.8))
                            .frame(width: 13, height: 13)
                    }
                }
            }
            .padding(2)
            .background(Color.control, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            if !counts.other.isEmpty || custom {
                Menu {
                    Button("All colors") { model.query.color = "" }
                    Divider()
                    ForEach(counts.other.keys.sorted(), id: \.self) { name in
                        Button {
                            model.query.color = current == name ? "" : name
                        } label: {
                            let text = "\(name)  (\(counts.other[name, default: 0]))"
                            if current == name { Label(text, systemImage: "checkmark") } else { Text(text) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(custom ? Color.appBlue : Color.primary)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More color labels")
                .help(custom ? "Color · \(current)" : "More XMP color labels")
            }
        }
    }

    private var cameraPicker: some View {
        Picker("Camera", selection: $model.query.camera) {
            Text("All cameras").tag("")
            ForEach(model.cameras, id: \.self) { camera in
                Text(camera).lineLimit(1).truncationMode(.middle).tag(camera)
            }
            if !model.query.camera.isEmpty && !model.cameras.contains(model.query.camera) {
                Text(model.query.camera).tag(model.query.camera)
            }
        }
        .labelsHidden()
    }

    private func camera(width: CGFloat?, compact: Bool) -> some View {
        Group {
            if let width {
                cameraPicker.controlSize(compact ? .small : .regular).frame(width: width)
            } else {
                Menu {
                    cameraPicker.pickerStyle(.inline)
                } label: {
                    Image(systemName: "camera")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 36, height: 29)
                .background(
                    model.query.camera.isEmpty ? Color.clear : Color.appBlue.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .accessibilityLabel("Camera")
                .accessibilityValue(model.query.camera.isEmpty ? "All cameras" : model.query.camera)
            }
        }
        .help(model.query.camera.isEmpty ? "Filter photos by camera" : model.query.camera)
    }

    private func ordering(compact: Bool) -> some View {
        let descendsByDefault = [Ordering.rating, .proposal, .rank].contains(model.query.sort)
        let descending = descendsByDefault != model.query.reverse
        let hint = descending ? "Descending · Sort ascending" : "Ascending · Sort descending"
        return HStack(spacing: 3) {
            Picker("Sort by", selection: $model.query.sort) {
                ForEach(Ordering.allCases, id: \.self) { order in Text(order.rawValue).tag(order) }
            }
            .labelsHidden().controlSize(compact ? .small : .regular)
            .frame(width: compact ? 115 : 137).help("Choose sort order")
            SymbolButton(
                descending ? "arrow.down" : "arrow.up", hint,
                active: model.query.reverse
            ) { model.query.reverse.toggle() }
        }
    }

    private var reset: some View {
        SymbolButton("arrow.counterclockwise", "Reset filters and sort order") {
            model.query = Query()
        }
        .disabled(model.query == Query())
    }
}

func runFilterTests(_ directory: URL) throws {
    var counts = FilterCounts()
    for (rating, label) in [
        (nil, nil), (0, "Rot"), (1, "Grün"), (2, "Genehmigt"), (3, "Approved"),
        (4, "Green"), (5, "Guest"), (-1, "Test"),
    ] as [(Int?, String?)] {
        counts.count(rating: rating, label: label)
    }
    guard counts.stars == [2, 1, 1, 1, 1, 1], counts.colors == [1, 0, 4, 0, 0],
        counts.noColor == 1, counts.other == ["Guest": 1, "Test": 1],
        counts.matches("Genehmigt", color: "Grün"), counts.matches("Purple", color: "In Arbeit"),
        counts.matches(nil, color: "No color label"), counts.matches(nil, color: ""),
        counts.matches("Guest", color: "Guest"), !counts.matches("Test", color: "Guest"),
        !counts.matches("Rot", color: "No color label"), !counts.matches(nil, color: "Gelb")
    else { throw GalleryError.message("Folder counts and filter results don’t match.") }
    var custom = FilterCounts(labelNames: ["Private", "Team", "Print", "Archive", "Delivery"])
    custom.count(rating: 1, label: "Print")
    guard custom.colors[2] == 1, custom.matches("Grün", color: "Print"),
        custom.matches("Print", color: "Approved")
    else { throw GalleryError.message("Custom color labels weren’t mapped correctly.") }
}
