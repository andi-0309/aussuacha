import AppKit
import SwiftUI

@main enum Entry {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--self-test" {
            let tmp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(
                path: "aussuachaTests-" + UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tmp) }
                for (title, test) in [
                    ("XMP", runXMPTests), ("Learning model", runLearningTests),
                    ("Image analysis", runImagingTests), ("Review", runWorkflowTests),
                    ("Subfolders", runFolderTests), ("Detail view", runDetailTests),
                    ("Rating indicators", runSignalTests), ("Face score", runFaceRatingTests),
                    ("Face overlay", runOverlayTests), ("Filmstrip", runFilmstripTests),
                    ("Compare", runComparisonTests), ("Review views", runReviewPassTests),
                    ("Zoom controls", runZoomTests), ("Camera metadata", runCameraReadoutTests),
                    ("Filters", runFilterTests), ("Preloading", runPreloadTests), ("Exposure", runExposureTests),
                    ("Exposure alerts", runExposureNoticeTests), ("Noise measurement", runNoiseTests),
                ] {
                    let dir = tmp.appending(path: title)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try test(dir)
                    print("✓ \(title)")
                }
            } catch {
                fputs("Error: \(error)\n", stderr)
                exit(1)
            }
        } else {
            AussuachaApp.main()
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    weak var model: Session?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let m = model {
            if m.busy {
                m.notify("Please wait for saving to finish.")
                return .terminateCancel
            }
            m.finishLearning()
            m.persist(now: true)
            m.io.sync {}
        }
        return .terminateNow
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let u = urls.first, !((model?.busy) ?? false) else { return }
        let input = urls.first(where: \.hasDirectoryPath) ?? u.deletingLastPathComponent()
        let picture = urls.first { !$0.hasDirectoryPath && Source.extensions.contains($0.pathExtension.lowercased()) }
        DispatchQueue.main.async { self.model?.open(input, selecting: picture) }
    }
}

struct AussuachaApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var updates = AppUpdates()
    @State private var model: Session = {
        #if DEBUG
            if Bundle.main.bundleIdentifier == "de.aussuacha.uitest" {
                let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "aussuacha-UI")
                return Session(
                    paths: Paths(support: base.appending(path: "Data"), cache: base.appending(path: "Cache")))
            }
        #endif
        return Session()
    }()
    var body: some Scene {
        Window("aussuacha", id: "aussuacha") {
            Root(model: model)
                .environmentObject(updates)
                .background(ReviewWindow { model.reviewWindow = $0 })
                .onAppear {
                    delegate.model = model
                    model.startKeys()
                    updates.start()
                }
        }
        .defaultSize(width: 1360, height: 875)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.check() }
                    .disabled(!updates.canCheck || model.busy || model.panel != nil)
            }
            CommandGroup(replacing: .newItem) {
                Button("Open folder…") { model.choose() }.keyboardShortcut("o")
                Button("Rescan") { model.rescan() }
                    .keyboardShortcut("r").disabled(!model.canRescan)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(
                    model.history.isEmpty || model.busy)
                Button("Redo") { model.undo(redo: true) }.keyboardShortcut(
                    "z", modifiers: [.command, .shift]
                )
                .disabled(model.future.isEmpty || model.busy)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.panel = .model }.keyboardShortcut(",").disabled(
                    model.busy || model.panel != nil)
            }
            CommandMenu("Review") {
                Menu("Review views") { ReviewViews(model: model) }.disabled(model.folder == nil)
                Toggle("Collapse series", isOn: $model.collapseSeries)
                Toggle("Photo only", isOn: $model.photoOnly).disabled(model.selected == nil)
                Divider()
                Button("Fit") { model.zoom = 0 }
                Button("Zoom to subject at 100%") { model.startZoom(auto: true, factor: 1) }
                if model.selected?.hasFaces == true {
                    Button("Faces") { model.toggleFaces() }
                }
                Button("Pan view") { model.toggleSidePan() }
                Toggle("Auto exposure", isOn: $model.automaticExposure)
                Toggle("Highlight warning", isOn: $model.showClipping)
                Button("Filmstrip") { model.film.toggle() }
                Button("Compare with series favorite") { model.compareFavorite() }
                    .keyboardShortcut("b", modifiers: [])
                    .help("Press B to switch to the series favorite and back. Return applies the suggestion to the displayed photo only.")
                    .disabled(model.selected == nil || model.busy || model.panel != nil)
                Divider()
                Button("Sync camera clock…") { model.panel = .clock }.disabled(model.selected == nil)
                Toggle("Auto-advance after rating", isOn: $model.autoAdvance)
                Button("Accept AI suggestion") { model.rate() }
                Button("Reject AI suggestion") { model.rate(reject: true) }
                Button("Skip") { model.skip() }
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard shortcuts and help") { model.panel = .guide }.keyboardShortcut("?")
            }
        }
    }
}

struct Root: View {
    @Bindable var model: Session
    var body: some View {
        Group {
            if model.folder == nil { Start(model: model) } else { Workspace(model: model) }
        }
        .frame(minWidth: 1000, minHeight: 620)
        .background(Color.panel)
        .environment(\.locale, Locale(identifier: "en_US"))
        .tint(Color.appBlue)
        .navigationTitle(model.folder.map { $0.lastPathComponent + "  ·  aussuacha" } ?? "aussuacha")
        .disabled(model.busy)
        .sheet(
            item: $model.panel,
            onDismiss: {
                model.bulk = []
                model.retry = nil
            }
        ) { sheet in
            Group {
                switch sheet {
                case .clock: if let shot = model.selected { ClockPanel(model: model, shot: shot) }
                case .model: SettingsPanel(model: model)
                case .batch: BatchPanel(model: model)
                case .guide: Guide(model: model)
                case .failure: Failure(model: model)
                }
            }
        }
    }
}

extension Session {
    func startKeys() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            if e.type == .keyUp {
                if let self, self.comparisonKey == e.keyCode {
                    self.endComparison()
                    self.revealMarks()
                    return nil
                }
                if let self, self.originalKey == e.keyCode {
                    self.originalKey = nil
                    return nil
                }
                if e.keyCode == 49, let self, self.spaceDown != nil {
                    self.releaseSpace(e.timestamp)
                    return nil
                }
                return e
            }
            guard let self, self.folder != nil, self.panel == nil,
                NSApp.modalWindow == nil, let window = e.window ?? NSApp.keyWindow, window.isKeyWindow, window === self.reviewWindow,
                window.attachedSheet == nil, window.sheetParent == nil,
                !(window.firstResponder is NSTextView)
            else { return e }
            if self.busy { return nil }
            let flags = e.modifierFlags
            let key = e.charactersIgnoringModifiers?.lowercased() ?? ""
            let code = e.keyCode
            if self.comparison != nil {
                if code == 53 { self.endComparison() }
                return flags.contains(.command) && key == "q" ? e : nil
            }
            if flags.contains(.control) { return e }
            if flags.intersection([.command, .option]).isEmpty && key == "q" {
                if !e.isARepeat { self.toggleCheck() }
                return nil
            }
            guard self.selected != nil else { return e }
            if flags.contains(.option) {
                guard ["+", "=", "-"].contains(key) else { return e }
                self.resizeDetails(self.effectiveWidth + (key == "-" ? -32 : 32))
                self.inspector = true
                return nil
            }
            if flags.contains(.command) {
                switch code {
                case 125, 126: self.move(code == 125 ? 1 : -1, within: true)
                default:
                    switch key {
                    case "0": self.color(nil)
                    case "y": self.film.toggle()
                    case ".", "/": self.toggleSidePan()
                    case "a": self.marked = Set(self.visible.map(\.id))
                    case "z": self.undo(redo: flags.contains(.shift))
                    default: return e
                    }
                }
                return nil
            }
            if e.isARepeat && !(123...126).contains(code) { return nil }
            if (123...126).contains(code) || [36, 76].contains(code) || ["0","1","2","3","4","5","b","k","x"].contains(key) {
                self.reviewKey(e.timestamp)
            }
            switch code {
            case 36, 76: self.rate()
            case 125, 126: self.move(code == 125 ? 1 : -1)
            case 123, 124:
                let n = code == 124 ? 1 : -1
                if self.zoom > 0 { self.focus(self.regionIndex + n) } else { self.move(n, series: true) }
            case 53:
                self.comparisonReturn = nil
                if self.photoOnly {
                    self.photoOnly = false
                    return nil
                }
                if self.zoom > 0 {
                    self.zoom = 0
                } else if self.sideCenter != nil && self.inspector && self.selected?.hasFaces == true {
                    self.showFaceGrid()
                } else if window.styleMask.contains(.fullScreen) {
                    window.toggleFullScreen(nil)
                } else {
                    self.marked.removeAll()
                    self.updateList()
                }
            default:
                switch key {
                case "0", "1", "2", "3", "4", "5": self.rate(Int(key))
                case "6", "7", "8", "9": self.color((Int(key) ?? 6) - 6)
                case "p": self.color(4)
                case "a": self.automaticExposure.toggle()
                case "v": self.originalKey = code
                case "b": self.compareFavorite()
                case "c":
                    guard self.spaceDown == nil else { return nil }
                    self.beginComparison()
                    if self.comparison != nil {
                        self.comparisonKey = code
                        self.revealMarks()
                    }
                case "h": self.photoOnly.toggle()
                case "s": self.collapseSeries.toggle()
                case "j": self.showClipping.toggle()
                case "e": self.zoom = 0
                case "f": window.toggleFullScreen(nil)
                case "y": self.film.toggle()
                case "x": self.rate(reject: true)
                case "k": self.skip()
                case "u": self.panel = .clock
                case "t": if let s = self.selected { self.toggleMark(s) }
                case " ": self.pressSpace(e.timestamp)
                case "z": self.toggleZoom(auto: false)
                case ".", "/": self.toggleFaces()
                case "+", "=": self.stepZoom(1)
                case "-": self.stepZoom(-1)
                default: return e
                }
            }
            return nil
        }
    }
}
