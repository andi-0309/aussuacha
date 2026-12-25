import AppKit
import SwiftUI

struct Filmstrip: View {
    static let minWidth: CGFloat = 170
    static let defaultWidth: CGFloat = 196
    static let maxWidth: CGFloat = 420

    let model: Session
    let width: CGFloat

    @State private var position: String?
    @State private var folded = Set<String>()

    private struct ScrollTarget: Equatable {
        let selection: String?
        let index: Int?
        let scanning: Bool
        let width: CGFloat
        let query: Query
        let collapsed: Bool
        let pinned: Bool
        let series: String?
    }

    var body: some View {
        // A later camera batch can move the selected shot in capture-time
        // order without changing its ID. Re-anchor after the final batch too.
        let pinned = model.selected.flatMap { folded.contains($0.series) ? $0 : nil }
        let target = ScrollTarget(
            selection: model.selected?.id, index: model.index, scanning: model.scanning,
            width: width, query: model.query, collapsed: model.collapseSeries,
            pinned: pinned != nil, series: model.selected?.series)
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                FilmRows(
                    model: model, activeSeries: target.collapsed ? target.series : nil,
                    pinned: pinned, folded: $folded
                )
                    .environment(\.filmstripWidth, width)
            }
            .scrollIndicators(.never)
            .background {
                GeometryReader { bounds in
                    Color(nsColor: .windowBackgroundColor)
                        // A shorter window can clip the current row even if its width is unchanged.
                        .task(id: bounds.size.height) {
                            try? await Task.sleep(nanoseconds: 80_000_000)
                            guard !Task.isCancelled else { return }
                            centerSelection(reader)
                        }
                }
            }
            .scrollPosition(id: $position, anchor: .center)
            .onChange(of: model.collapseSeries) { folded.removeAll() }
            .onChange(of: target.selection) {
                if let key = model.selected?.series, folded.contains(key) { folded.remove(key) }
            }
            .onChange(of: target, initial: true) { _, value in
                position = value.selection
            }
            // Lazy stacks estimate off-screen heights before layout. Correct
            // the scroll anchor once the new aspect ratios have settled.
            .task(id: target) {
                for _ in 0..<2 {
                    try? await Task.sleep(nanoseconds: 48_000_000)
                    if Task.isCancelled { return }
                    centerSelection(reader)
                }
            }
        }
    }

    private func centerSelection(_ reader: ScrollViewProxy) {
        DispatchQueue.main.async {
            if let id = model.selected?.id {
                reader.scrollTo(id, anchor: .center)
            }
        }
    }
}

// Changing width affects visible thumbnails only. It must not renumber the
// entire folder or recreate the lazy stack on each step of the drag.
private struct FilmstripWidth: EnvironmentKey {
    static let defaultValue = Filmstrip.defaultWidth
}

private extension EnvironmentValues {
    var filmstripWidth: CGFloat {
        get { self[FilmstripWidth.self] }
        set { self[FilmstripWidth.self] = newValue }
    }
}

private struct FilmRows: View {
    let model: Session
    // Changing the active photo inside the same series only updates cells.
    let activeSeries: String?
    let pinned: Shot?
    @Binding var folded: Set<String>

    var body: some View {
        let rows = FilmRow.rows(
            model.visible, collapse: model.collapseSeries, activeSeries: activeSeries,
            pinned: pinned, folded: folded)
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                FilmEntry(model: model, row: row, folded: $folded)
                    .padding(.top, row.starts ? 6 : 0)
                    .padding(.bottom, row.ends ? 6 : 0)
                    .id(row.id)
            }
        }
        .scrollTargetLayout()
    }
}

// Evaluate predictions for the lazy rows. Changing a cover never changes the
// row's ID or moves a stack while the user is scrolling.
private struct FilmEntry: View {
    let model: Session
    let row: FilmRow
    @Binding var folded: Set<String>

    var body: some View {
        let candidates = row.folded || row.members.count > 3
            ? Session.comparisonCandidates(in: row.members) : []
        let shot = row.folded ? row.cover(selected: model.selected, candidates: candidates) : row.shot
        FilmCell(model: model, row: row, shot: shot, candidate: row.highlights(candidates), folded: $folded)
    }
}

private struct FilmCell: View {
    @Environment(\.filmstripWidth) private var width
    let model: Session
    let row: FilmRow
    let shot: Shot
    let candidate: Bool
    @Binding var folded: Set<String>
    @State private var hovering = false
    private let photoInset: CGFloat = 2.5
    private let footerHeight: CGFloat = 26
    private var photoWidth: CGFloat { width - 14 }
    private var previewSize: Int { max(photoWidth, photoHeight) > 210 ? 840 : 420 }
    // The EXIF dimensions already include rotation. Reserve space before
    // decoding so neither the selection nor a neighboring photo jumps.
    private var photoHeight: CGFloat {
        let info = shot.info
        let ratio = info.width > 0 && info.height > 0 ? CGFloat(info.height) / CGFloat(info.width) : 2 / 3
        // Give vertical photos more room, without cropping their edges.
        return min(420, photoWidth * min(1.3, max(0.5, ratio))).rounded()
    }
    private var selected: Bool { model.selected === shot }
    private var marked: Bool { model.marked.contains(shot.id) }
    private var caption: String {
        let stars = shot.xmp.rating ?? 0
        let series = row.folded
            ? "Collapsed series of \(row.members.count) photos"
            : "Series \(row.number) · \(row.position)/\(row.members.count)"
        var parts = [shot.name, series]
        if candidate { parts.append("Comparison candidate") }
        if (1...5).contains(stars) { parts.append(stars == 1 ? "1 star" : "\(stars) stars") }
        parts.append(shot.role)
        if let label = shot.xmp.label, !label.isEmpty { parts.append(label) }
        if marked { parts.append("Marked") }
        if shot.issue != nil || shot.unreadable { parts.append("Read error") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 0) {
            seriesBar
            VStack(spacing: 0) {
                PhotoLoad(model: model, shot: shot, size: previewSize, active: false) { image in
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
                }
                .id(previewSize)
                .frame(width: photoWidth, height: photoHeight)
                .background(Color.canvas)
                .clipped()
                .overlay(alignment: .topTrailing) { indicators }
                HStack(spacing: 3) {
                    SignalPair(shot: shot)
                        .scaleEffect(0.88, anchor: .leading)
                        .padding(.trailing, -3)
                    if candidate {
                        Image(systemName: "square.on.square")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                            .help("Strong comparison candidate · Hold C to compare")
                    }
                    rating.frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 5)
                .frame(width: photoWidth, height: footerHeight, alignment: .leading)
                .background(selected ? Color(red: 0.06, green: 0.18, blue: 0.31) : Color(white: 0.12))
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .stroke(Color.appBlue, lineWidth: 1.5).padding(-0.75)
                }
            }
        }
        .frame(width: width, height: photoHeight + footerHeight + 2 * photoInset, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { selectPhoto() }
        .onHover { hovering = $0 }
        .overlay(alignment: .topLeading) {
            if row.folded || (hovering && row.members.count > 1 && (row.position == 1 || selected)) {
                stackControl.padding(.leading, 14).padding(.top, 8)
            }
        }
        .contextMenu {
            if row.members.count > 1 {
                Button(row.folded ? "Expand this series" : "Collapse this series", action: toggleSeries)
            }
            Button(model.collapseSeries ? "Expand all series" : "Collapse other series") {
                model.collapseSeries.toggle()
            }
            Divider()
            Button(marked ? "Unmark" : "Mark") { model.toggleMark(shot) }
            Button("Remove from series") { model.assignGroup([shot], together: false) }
                .disabled((model.groups[shot.series]?.count ?? 1) == 1 || model.busy)
        }

        .accessibilityElement(children: .combine)
        .accessibilityLabel(caption)
        .accessibilityValue(SignalPair(shot: shot).descriptionText)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func selectPhoto() {
        guard !model.busy else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
        if row.folded { folded.remove(shot.series) }
        let flags = NSEvent.modifierFlags
        model.select(shot, extend: flags.contains(.command), range: flags.contains(.shift))
    }

    private func toggleSeries() {
        if row.folded { selectPhoto() } else { folded.insert(shot.series) }
    }

    private var stackControl: some View {
        Button(action: toggleSeries) {
            HStack(spacing: 4) {
                Image(systemName: row.folded ? "square.stack" : "chevron.up")
                Text(String(row.members.count)).monospacedDigit()
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7).frame(height: 22)
            .background(.black.opacity(0.77), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(row.folded ? "Expand this series" : "Collapse this series")
        .accessibilityLabel("\(row.folded ? "Expand" : "Collapse") series of \(row.members.count) photos")
    }

    private var seriesBar: some View {
        let top = row.starts ? photoInset : 0
        let bottom = row.ends ? photoInset : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom, topTrailingRadius: top
        )
        .fill(model.selected?.series == shot.series ? Color.appBlue : Color.primary.opacity(0.30))
        .frame(width: 2)
        .padding(.top, top)
        .padding(.bottom, bottom)
        .opacity(row.members.count > 1 && !row.folded ? 1 : 0)
        .frame(width: 9)
    }

    @ViewBuilder private var indicators: some View {
        if marked || shot.issue != nil || shot.unreadable {
            HStack(spacing: 4) {
                if shot.issue != nil || shot.unreadable {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if marked {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.white)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(4).background(.black.opacity(0.80), in: Capsule())
            .padding(5)
        }
    }

    @ViewBuilder private var rating: some View {
        let stars = shot.xmp.rating ?? 0
        let rejected = stars == -1 || shot.decision?.verdict == .rejected
        if stars > 0 || rejected || shot.xmp.label?.isEmpty == false {
            HStack(spacing: 4) {
                if let label = shot.xmp.label, !label.isEmpty {
                    Circle().fill(model.colorFor(label)).frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 0.75))
                }
                if stars > 0 {
                    // Allow all five stars and a color label at minimum width.
                    HStack(spacing: 1) {
                        ForEach(0..<min(stars, 5), id: \.self) { _ in
                            Image(systemName: "star.fill").resizable().scaledToFit()
                                .frame(minWidth: 0, maxWidth: 20, maxHeight: 20)
                        }
                    }
                    .foregroundStyle(Color(red: 1, green: 0.82, blue: 0.22))
                } else if rejected {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                }
            }
        }
    }
}
