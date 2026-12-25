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

    // Both counts and filtering use the same slot for equivalent XMP labels.
    func color(for label: String?) -> ColorFilter {
        guard let label, !label.isEmpty else { return .unlabelled }
        if let i = index(of: label) { return .slot(i) }
        return .custom(label)
    }

    fileprivate mutating func count(rating: Int?, label: String?) {
        // The rejected XMP value -1 is distinct from an absent rating or 0.
        let n = rating ?? 0
        if stars.indices.contains(n) { stars[n] += 1 }
        switch color(for: label) {
        case .unlabelled: noColor += 1
        case .slot(let i): colors[i] += 1
        case .custom(let name): other[name, default: 0] += 1
        }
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
        .help("\(title) · \(text)\n\(active ? "Remove this filter" : "Click to include this value. You can select several.")")
    }
}

struct FilterBar: View {
    @Bindable var model: Session

    private var selectedCustomLabels: [String] {
        model.query.colors.compactMap { color in
            if case .custom(let name) = color { return name }
            return nil
        }.sorted()
    }

    var body: some View {
        GeometryReader { area in
            let custom = selectedCustomLabels
            let width = area.size.width - (model.filterCounts.other.isEmpty && custom.isEmpty ? 0 : 28)
            let compact = width < 790
            let labels = width >= 1080
            let cameraWidth: CGFloat = compact ? 122 : width < 865 ? 153 : 194
            HStack(spacing: compact ? 4 : 9) {
                ratings(labels: labels)
                colors(labels: labels, custom: custom)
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
                    let active = model.query.stars.contains(i)
                    let title =
                        i == 0 ? "0 stars and unrated photos" : "\(i) \(i == 1 ? "star" : "stars")"
                    CountButton(
                        title: title, count: model.filterCounts.stars[i], active: active,
                        choose: { model.query.toggleStar(i) }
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

    private func colors(labels: Bool, custom: [String]) -> some View {
        let counts = model.filterCounts
        let current = model.query.colors
        return HStack(spacing: 8) {
            if labels { Text("Color").font(.callout.weight(.medium)).fixedSize() }
            HStack(spacing: 1) {
                CountButton(
                    title: FilterCounts.unlabelled, count: counts.noColor,
                    active: current.contains(.unlabelled),
                    choose: { model.query.toggleColor(.unlabelled) }
                ) {
                    Image(systemName: "circle.slash").font(.system(size: 13, weight: .medium))
                }
                ForEach(0..<5, id: \.self) { i in
                    let active = current.contains(.slot(i))
                    let label = model.labelNames[i]
                    let name = Session.colors[i]
                    CountButton(
                        title: label == name ? name : "\(name) · \(label)", count: counts.colors[i],
                        active: active,
                        choose: { model.query.toggleColor(.slot(i)) }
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
            if !counts.other.isEmpty || !custom.isEmpty {
                Menu {
                    Button("All colors") { model.query.colors.removeAll() }
                    Divider()
                    // Keep the last selected label removable after a rescan or edit.
                    ForEach(Set(counts.other.keys).union(custom).sorted(), id: \.self) { name in
                        Button {
                            model.query.toggleColor(.custom(name))
                        } label: {
                            let text = "\(name)  (\(counts.other[name, default: 0]))"
                            if current.contains(.custom(name)) { Label(text, systemImage: "checkmark") } else { Text(text) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(custom.isEmpty ? Color.primary : Color.appBlue)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More color labels")
                .help(custom.isEmpty ? "More XMP color labels" : "Color · \(custom.joined(separator: ", "))")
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
        counts.color(for: "Genehmigt") == counts.color(for: "Grün"),
        counts.color(for: "Purple") == counts.color(for: "In Arbeit"),
        counts.color(for: nil) == .unlabelled, counts.color(for: "") == .unlabelled,
        counts.color(for: "Guest") == .custom("Guest"), counts.color(for: "Test") != .custom("Guest"),
        counts.color(for: "Rot") == .slot(0), counts.color(for: "No color label") != .unlabelled
    else { throw GalleryError.message("Folder counts and filter results don’t match.") }
    var custom = FilterCounts(labelNames: ["Private", "Team", "Print", "Archive", "Delivery"])
    custom.count(rating: 1, label: "Print")
    guard custom.colors[2] == 1, custom.color(for: "Grün") == custom.color(for: "Print"),
        custom.color(for: "Print") == custom.color(for: "Approved")
    else { throw GalleryError.message("Custom color labels weren’t mapped correctly.") }

    var query = Query()
    query.toggleColor(.slot(2))
    query.toggleColor(.custom("Guest"))
    query.toggleColor(.unlabelled)
    query.toggleColor(.custom("Test"))
    query.toggleColor(.custom("Guest"))
    let labels: [String?] = ["Guest", "Test", "Green", "Print", nil, "Rot"]
    guard labels.filter({ query.colors.contains(custom.color(for: $0)) }) == ["Test", "Green", "Print", nil]
    else { throw GalleryError.message("Custom labels, aliases and unlabelled photos did not combine.") }
}
