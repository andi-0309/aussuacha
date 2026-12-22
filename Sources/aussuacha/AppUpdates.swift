import Sparkle
import SwiftUI

// Only the app starts Sparkle. CLI tests and offline photo analysis never start a network session.
@MainActor
final class AppUpdates: ObservableObject {
    enum Policy: String, CaseIterable {
        case manual = "Manual"
        case notify = "Notify me"
        case automatic = "Install on quit"
    }

    private let controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    private var started = false
    @Published private(set) var canCheck = false
    @Published private(set) var policy = Policy.manual

    func start() {
        guard !started, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        started = true
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .combineLatest(updater.publisher(for: \.automaticallyDownloadsUpdates))
            .map { checks, installs in checks ? (installs ? .automatic : .notify) : .manual }
            .removeDuplicates().assign(to: &$policy)
        controller.startUpdater()
    }

    func changePolicy(_ value: Policy) {
        let updater = controller.updater
        if value != .automatic { updater.automaticallyDownloadsUpdates = false }
        updater.automaticallyChecksForUpdates = value != .manual
        if value == .automatic { updater.automaticallyDownloadsUpdates = true }
    }

    func check() {
        guard canCheck else { return }
        controller.updater.checkForUpdates()
    }
}

struct UpdatePreferences: View {
    @EnvironmentObject private var updates: AppUpdates
    var body: some View {
        HStack {
            Label("GitHub updates", systemImage: "arrow.triangle.2.circlepath")
            Spacer()
            Picker("GitHub updates", selection: Binding(get: { updates.policy }, set: updates.changePolicy)) {
                ForEach(AppUpdates.Policy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
        }
        .help("Check GitHub daily for signed releases, or choose Manual to check only from the app menu. Photos stay on your Mac.")
    }
}

// Keep review shortcuts out of other windows, especially Return in a Sparkle dialog.
struct ReviewWindow: NSViewRepresentable {
    let capture: (NSWindow?) -> Void

    final class Probe: NSView {
        var capture: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            capture?(window)
        }
    }

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.capture = capture
        return view
    }

    func updateNSView(_ nsView: Probe, context: Context) {}
}
