import AppKit
import SwiftUI

extension Session {
    func revealMarks() {
        fadeTask?.cancel()
        fadeTask = nil
        if marksHidden { marksHidden = false }
        guard faceMarks, fadeMarks, !photoOnly, selected?.hasFaces == true || comparison?.shot.hasFaces == true else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.fadeTask = nil
            withAnimation(.easeOut(duration: 0.25)) { self.marksHidden = true }
        }
        fadeTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: task)
    }

    func reviewKey(_ time: TimeInterval) {
        if let previous = previousReviewKey, time - previous < 1.4 {
            NSCursor.setHiddenUntilMouseMoves(true)
        }
        previousReviewKey = time
    }

    func endKeyboardReview() {
        if spaceDown != nil { releaseSpace(.infinity) }
        originalKey = nil
        endComparison()
        if previousReviewKey != nil { NSCursor.setHiddenUntilMouseMoves(false) }
        previousReviewKey = nil
        fadeTask?.cancel()
        fadeTask = nil
        marksHidden = false
    }

    func show(_ pass: ReviewPass) {
        if pass.scope.isCheck && !query.isCheck {
            beforeCheck = (query, selected?.id)
        }
        if !pass.scope.isCheck { beforeCheck = nil }
        query.use(pass)
    }

    func toggleCheck() {
        if query.isCheck {
            let previous = beforeCheck
            beforeCheck = nil
            query = previous?.query ?? Query(sort: query.sort, reverse: query.reverse)
            // Restore the starting frame when it still satisfies the old filters.
            if let id = previous?.photo, let original = shots.first(where: { $0.id == id }) {
                updateList(prefer: original)
            }
        } else {
            show(.quality)
        }
    }
}

// Use the native menu state column. A checkmark supplied as a label icon
// disappears when macOS suppresses menu images.
struct MenuCheck: View {
    let title: String
    let checked: Bool
    let action: () -> Void

    init(_ title: String, _ checked: Bool, action: @escaping () -> Void) {
        self.title = title
        self.checked = checked
        self.action = action
    }

    var body: some View {
        Toggle(title, isOn: Binding(get: { checked }, set: { _ in action() }))
    }
}

struct ReviewViews: View {
    let model: Session

    var body: some View {
        if model.query.activePass == nil {
            MenuCheck("Custom filters", true) {}.disabled(true)
            Divider()
        }
        ForEach(ReviewPass.presets, id: \.self) { pass in
            if pass == .missing { Divider() }
            item(pass)
        }
        Menu("Check by issue") {
            ForEach(ReviewPass.issues, id: \.self) { pass in item(pass) }
        }
        if model.query.isCheck {
            Divider()
            Button("Leave quality check") { model.toggleCheck() }
        }
    }

    private func item(_ pass: ReviewPass) -> some View {
        MenuCheck(pass.rawValue, model.query.activePass == pass) { model.show(pass) }
            .help(pass.purpose)
    }
}

struct ReviewViewButton: View {
    @Bindable var model: Session
    let compact: Bool
    let wide: Bool
    @State private var hovering = false

    var body: some View {
        let active = model.query.activePass
        Button { model.reviewViewsOpen.toggle() } label: {
            HStack(spacing: compact ? 3 : 6) {
                Image(systemName: active?.symbol ?? "line.3.horizontal.decrease.circle")
                    .font(.system(size: 13, weight: .medium))
                if !compact {
                    Text(active?.toolbarTitle(wide: wide) ?? (wide ? "Custom filters" : "Custom"))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.90)
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(Color.appBlue)
            .frame(width: compact ? 35 : wide ? 150 : 115, height: 29)
            .background(hovering || model.reviewViewsOpen ? Color.appBlue.opacity(0.12) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Review views")
        .accessibilityValue(model.query.viewName)
        .help(model.query.viewHelp)
        .popover(isPresented: $model.reviewViewsOpen, arrowEdge: .bottom) {
            ReviewViewList(model: model)
        }
        .onDisappear { model.reviewViewsOpen = false }
    }
}

struct ReviewViewList: View {
    let model: Session
    @FocusState private var focused: Int?
    @State private var hovering: Int?
    private let passes = ReviewPass.presets + ReviewPass.issues

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if model.query.activePass == nil {
                    Label("Custom filters", systemImage: "checkmark").foregroundStyle(Color.appBlue)
                        .accessibilityAddTraits(.isSelected)
                } else {
                    Text("Review views").fontWeight(.semibold)
                }
                Spacer()
                Text("Replaces filters · Keeps sort order").foregroundStyle(.secondary)
            }
            .font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 6)
            ForEach(passes.indices, id: \.self) { index in
                let pass = passes[index]
                if index == ReviewPass.presets.count {
                    Divider().padding(.vertical, 4)
                    Text("Check by issue").font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                }
                row(index, title: pass.rawValue, symbol: pass.symbol, purpose: pass.purpose,
                    selected: model.query.activePass == pass, shortcut: pass == .quality && !model.query.isCheck)
            }
            if model.query.isCheck {
                Divider().padding(.vertical, 4)
                row(passes.count, title: "Leave quality check", symbol: "arrow.uturn.backward",
                    purpose: "Return to the previous view and filters.", selected: false, shortcut: true)
            }
        }
        .padding(7).frame(width: 364)
        .onChange(of: model.query.activePass, initial: true) { _, active in
            focused = active.flatMap { passes.firstIndex(of: $0) } ?? 0
        }
        .onMoveCommand { direction in
            guard direction == .up || direction == .down else { return }
            hovering = nil
            let count = passes.count + (model.query.isCheck ? 1 : 0)
            focused = ((focused ?? 0) + (direction == .down ? 1 : count - 1)) % count
        }
        .onKeyPress(.return) {
            if let focused { choose(focused) }
            return .handled
        }
        .onKeyPress("q") {
            model.reviewViewsOpen = false
            model.toggleCheck()
            return .handled
        }
        .onExitCommand { model.reviewViewsOpen = false }
    }

    private func choose(_ index: Int) {
        model.reviewViewsOpen = false
        if index == passes.count { model.toggleCheck() }
        else { model.show(passes[index]) }
    }

    private func row(_ index: Int, title: String, symbol: String, purpose: String, selected: Bool,
                     shortcut: Bool) -> some View {
        let highlighted = (hovering ?? focused) == index
        return Button { choose(index) } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 15))
                    .foregroundStyle(selected ? Color.appBlue : .secondary).frame(width: 19)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(purpose).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.9)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.appBlue)
                } else if shortcut {
                    Text("Q").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).frame(height: 40)
            .background(highlighted ? Color.appBlue.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable().focused($focused, equals: index).focusEffectDisabled()
        .onHover { inside in
            if inside { hovering = index }
            else if hovering == index { hovering = nil }
        }
        .accessibilityLabel(title)
        .accessibilityValue(purpose)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(purpose)
    }
}

extension Session {
    var showsFilmstrip: Bool { selected != nil && film && !immersive && !photoOnly }
    var canShowInspector: Bool { selected != nil && !photoOnly && (!immersive || zoom == 0) }
    var showsInspector: Bool { canShowInspector && inspector }
    var showsFacePanel: Bool { showsInspector && selected?.hasFaces == true && sideCenter == nil }
    var showsPanPanel: Bool { showsInspector && !showsFacePanel }

    func zoomIs(_ factor: CGFloat) -> Bool {
        selected != nil && abs(zoom - factor) < 0.0001
    }
}

struct WorkspaceMenuItems: View {
    let model: Session

    var body: some View {
        MenuCheck("Filmstrip", model.showsFilmstrip) { model.film.toggle() }
            .disabled(model.photoOnly || model.immersive || model.selected == nil)
        MenuCheck("Collapse series", model.collapseSeries) { model.collapseSeries.toggle() }
        MenuCheck("Photo only", model.photoOnly) { model.photoOnly.toggle() }.disabled(model.selected == nil)
        MenuCheck("Full screen", model.immersive) { model.reviewWindow?.toggleFullScreen(nil) }
            .disabled(model.folder == nil)
    }
}

struct PhotoMenuItems: View {
    let model: Session

    var body: some View {
        MenuCheck("Auto exposure", model.automaticExposure) { model.automaticExposure.toggle() }
        MenuCheck("Highlight warning", model.showClipping) { model.showClipping.toggle() }
        Divider()
        MenuCheck("Face ratings", model.faceMarks) { model.faceMarks.toggle() }
        MenuCheck("Face boxes", model.boxes) { model.boxes.toggle() }
        MenuCheck("Face close-ups", model.showsFacePanel) { model.toggleFaces() }
            .disabled(!model.canShowInspector || model.selected?.hasFaces != true)
        MenuCheck("Pan view", model.showsPanPanel) { model.toggleSidePan() }
            .disabled(!model.canShowInspector)
    }
}
