import AppKit
import SwiftUI

struct Filmstrip: View {
    static let minWidth: CGFloat = 170
    static let defaultWidth: CGFloat = 196
    static let maxWidth: CGFloat = 420

    let model: Session
    let width: CGFloat

    @State private var position: String?

    private struct ScrollTarget: Equatable {
        let selection: String?
        let index: Int?
        let scanning: Bool
        let width: CGFloat
        let query: Query
    }

    var body: some View {
        // A later camera batch can move the selected shot in capture-time
        // order without changing its ID. Re-anchor after the final batch too.
        let target = ScrollTarget(
            selection: model.selected?.id, index: model.index, scanning: model.scanning,
            width: width, query: model.query)
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                FilmRows(model: model)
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

// Cameras may alternate between two motifs. Keep the same series number when
// a motif reappears, but interrupt its bar at every intervening photograph.
private struct FilmRow: Identifiable {
    let shot: Shot
    let series: Int
    let position: Int
    let count: Int
    let starts: Bool
    let ends: Bool
    var id: String { shot.id }
}

private struct FilmRows: View {
    let model: Session
    private let seriesInset: CGFloat = 8

    // Only the visible sequence and its group assignments affect numbering.
    // Selection, ratings and analysis signals are observed by individual cells.
    private var rows: [FilmRow] {
        let shots = model.visible
        let keys = shots.map(\.series)
        var totals = [String: Int]()
        for key in keys { totals[key, default: 0] += 1 }
        var numbers = [String: Int]()
        var positions = [String: Int]()
        return shots.indices.map { index in
            let key = keys[index]
            let series = numbers[key] ?? numbers.count + 1
            numbers[key] = series
            positions[key, default: 0] += 1
            return FilmRow(
                shot: shots[index], series: series, position: positions[key] ?? 1, count: totals[key] ?? 1,
                starts: index == 0 || keys[index - 1] != key,
                ends: index == shots.count - 1 || keys[index + 1] != key)
        }
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                FilmCell(model: model, row: row)
                    .padding(.top, row.starts ? seriesInset : 0)
                    .padding(.bottom, row.ends ? seriesInset : 0)
                    .id(row.id)
            }
        }
        .scrollTargetLayout()
    }
}

private struct FilmCell: View {
    @Environment(\.filmstripWidth) private var width
    let model: Session
    let row: FilmRow
    private let photoInset: CGFloat = 3.5
    private let footerHeight: CGFloat = 31
    private var photoWidth: CGFloat { width - 19 }
    private var previewSize: Int { width > 225 ? 840 : 420 }
    // The EXIF dimensions already include rotation. Reserve space before
    // decoding so neither the selection nor a neighbouring photo jumps.
    private var photoHeight: CGFloat {
        let info = shot.info
        let ratio = info.width > 0 && info.height > 0 ? CGFloat(info.height) / CGFloat(info.width) : 2 / 3
        return (photoWidth * min(1, max(0.5, ratio))).rounded()
    }
    private var shot: Shot { row.shot }
    private var selected: Bool { model.selected === shot }
    private var marked: Bool { model.marked.contains(shot.id) }
    private var caption: String {
        let stars = shot.xmp.rating ?? 0
        var parts = [shot.name, "Serie \(row.series) · \(row.position)/\(row.count)"]
        if (1...3).contains(stars) { parts.append(stars == 1 ? "1 Stern" : "\(stars) Sterne") }
        parts.append(shot.role)
        if let label = shot.xmp.label, !label.isEmpty { parts.append(label) }
        if marked { parts.append("Markiert") }
        if shot.issue != nil || shot.unreadable { parts.append("Lesefehler") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 3) {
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
                HStack(spacing: 4) {
                    SignalPair(shot: shot)
                    rating.frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 6)
                .frame(width: photoWidth, height: footerHeight, alignment: .leading)
                .background(selected ? Color(red: 0.04, green: 0.20, blue: 0.37) : Color(white: 0.10))
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .stroke(Color.appBlue, lineWidth: 2.5).padding(-1.25)
                }
            }
        }
        .frame(width: width, height: photoHeight + footerHeight + 2 * photoInset, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !model.busy else { return }
            NSApp.keyWindow?.makeFirstResponder(nil)
            let flags = NSEvent.modifierFlags
            model.select(shot, extend: flags.contains(.command), range: flags.contains(.shift))
        }
        .contextMenu {
            Button(marked ? "Markierung lösen" : "Markieren") { model.toggleMark(shot) }
            Button("Aus Serie lösen") { model.assignGroup([shot], together: false) }
                .disabled((model.groups[shot.series]?.count ?? 1) == 1 || model.busy)
        }

        .accessibilityElement(children: .combine)
        .accessibilityLabel(caption)
        .accessibilityValue(SignalPair(shot: shot).descriptionText)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var seriesBar: some View {
        let top = row.starts ? photoInset : 0
        let bottom = row.ends ? photoInset : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom, topTrailingRadius: top
        )
        .fill(model.selected?.series == shot.series ? Color.appBlue : Color.primary.opacity(0.30))
        .frame(width: 3)
        .padding(.top, top)
        .padding(.bottom, bottom)
        .opacity(row.count > 1 ? 1 : 0)
        .frame(width: 8)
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
                    // Allow all five stars and a colour label at minimum width.
                    HStack(spacing: 1) {
                        ForEach(0..<min(stars, 5), id: \.self) { _ in
                            Image(systemName: "star.fill").resizable().scaledToFit()
                                .frame(minWidth: 0, maxWidth: 19, maxHeight: 19)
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
