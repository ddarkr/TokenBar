import Combine
import Foundation
import Sparkle

@MainActor
final class AppUpdates: NSObject, ObservableObject {
    static private(set) var shared: AppUpdates?

    static func startIfConfigured() {
        // TokenBar's double-dash options are probes, test modes and screenshot aids.
        guard shared == nil, Bundle.main.bundleURL.pathExtension == "app",
              !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }),
              let info = Bundle.main.infoDictionary,
              let version = info["CFBundleShortVersionString"] as? String,
              !version.isEmpty, !version.contains("-"),
              let feed = info["SUFeedURL"] as? String,
              let url = URL(string: feed), url.scheme == "https", url.host != nil,
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32
        else { return }
        shared = AppUpdates()
    }

    // No additional Sparkle channels: only the stable feed's default channel.
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    private var observations: [NSKeyValueObservation] = []
    @Published private(set) var updateAvailable = false

    private override init() {
        super.init()
        controller.startUpdater()
        // Forward changes from Sparkle's own UI as well as Settings. Never mirror
        // these preferences in a second defaults key or a cached SwiftUI value.
        observeUpdater(\.automaticallyChecksForUpdates)
        observeUpdater(\.automaticallyDownloadsUpdates)
        observeUpdater(\.canCheckForUpdates)
        observeUpdater(\.lastUpdateCheckDate)
    }

    private func observeUpdater<Value>(_ keyPath: KeyPath<SPUUpdater, Value>) {
        observations.append(controller.updater.observe(keyPath, options: [.prior]) { [weak self] _, change in
            guard change.isPrior else { return }
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        })
    }

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyDownloadsUpdates: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set { controller.updater.automaticallyDownloadsUpdates = newValue }
    }

    var lastUpdateCheckDate: Date? { controller.updater.lastUpdateCheckDate }
    var canCheckForUpdates: Bool { controller.updater.canCheckForUpdates }

    func checkForUpdates() {
        guard canCheckForUpdates else { return }
        controller.checkForUpdates(nil)
    }
}

extension AppUpdates: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        // Even on launch, wait for a click before bringing Sparkle forward.
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard !handleShowingUpdate else { return }
        MainActor.assumeIsolated { updateAvailable = true }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { updateAvailable = false }
    }
}
