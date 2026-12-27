import AppKit
import TokenBarCore

/// App bootstrap: accessory activation policy (menu-bar only, no Dock icon),
/// the status-item controller, and the tray-title refresh loop.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let intervalKey = "tokenbar.refresh.intervalMin"

    private let usageSource: any UsageDataSource
    private let localScheduler: LocalUsageScheduler
    private var backgroundUsageSession: LocalUsageScheduler.Session?
    private var installedRootGeneration = UserDefaults.standard.integer(forKey: ClaudeExtraRoots.generationKey)

    init(source: any UsageDataSource = UsageDataSources.current, scheduler: LocalUsageScheduler? = nil) {
        usageSource = source
        localScheduler = scheduler ?? LocalUsageScheduler(source: source)
        super.init()
        localScheduler.resetDisplay = { [weak self] in self?.clearBackgroundDisplay() }
    }
    private var statusController: StatusItemController?
    private var trayAnimator: TrayAnimator?
    private var titleRefreshTask: Task<Void, Never>?
    private var defaultsObserver: NSObjectProtocol?
    private var defaultsApplyScheduled = false
    // Last good fetches — a failed refresh keeps showing these.
    private(set) var lastGraph: UsagePayload?
    private var trayProjection: TrayDisplayProjection?
    private var refreshIntervalMin = AppDelegate.readIntervalMin()
    // Value gate for immediate filtered-rate replacement. Unrelated defaults
    // writes do not restart the local-source reader.
    private var lastHiddenRaw = UserDefaults.standard.string(forKey: ClientRegistry.tabHiddenKey) ?? ""
    // Value gate for the Claude extra-scan-roots list, same discipline as
    // lastHiddenRaw: didChangeNotification fires for every unrelated write,
    // so only re-push to the FFI registry when this specific key actually
    // changed (e.g. Settings added/removed a config dir).
    private var lastExtraRootsRaw = UserDefaults.standard.string(forKey: ClaudeExtraRoots.storageKey) ?? ""

    private static func readIntervalMin() -> Int {
        max(1, UserDefaults.standard.object(forKey: intervalKey).flatMap { $0 as? Int } ?? 30)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        SettingsWindowController.shared.registerSceneIfNeeded()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
#if DEBUG
        if TrayAnimationCPUTestConfiguration.current != nil {
            startTrayAnimationCPUTest()
            return
        }
#endif
        BetaMigration.runIfNeeded() // before anything reads defaults
        if !BuildIdentity.isNonUserRuntime(CommandLine.arguments) {
            TrayAnimator.migrateLegacyStyle()
        }
        ClientRegistry.migrateLegacyOrderKey() // fold the old limits order into the shared tab order, likewise before reads
        // refreshIntervalMin's initializer ran at AppDelegate construction in
        // main.swift, BEFORE the migration above — re-read it now so a migrated
        // (non-default) data-refresh interval is honored this session instead of
        // staying at the pre-migration default until the next defaults write.
        refreshIntervalMin = AppDelegate.readIntervalMin()
        // Retain launch timezone provenance for one-shot diagnostic graph APIs.
        AttributedSeriesModel.captureLaunchTimeZone()
        // Push any configured Claude extra scan roots. The FFI registry starts
        // empty every process launch (it's an in-memory RwLock, not persisted
        // core-side; UserDefaults is the source of truth Swift owns).
        //
        // This races the first scan by design and does not block launch. The
        // setter probes each path with `read_dir`, so an unmounted volume —
        // the case the keep-and-retry behavior exists for — could otherwise
        // stall startup. Losing that race costs one scan: the extra roots join
        // the next one. Freezing the menu bar until a dead network mount times
        // out costs considerably more.
        ClaudeExtraRoots.apply()

        // Same split for the same reason: the Keychain consent registry is
        // also an in-memory RwLock that starts empty, so Swift re-applies the
        // user's stored answer. Only a granted answer makes a call — an empty
        // registry already denies, which is exactly right both for someone who
        // has not been asked and for someone who said no.
        GrokBotKeychainConsent.applyIfGranted()

        // Captured Antigravity accounts: same in-memory registry story. The
        // label resolver goes first so no card can render a key as its label.
        AntigravityAccounts.installLabelResolver()
        AntigravityAccounts.apply()

        // Repoint a Dock tile still pinned to the old bundle file name.
        DockPinRepair.runIfNeeded()

        AppUpdates.startIfConfigured()
        localScheduler.fullVerificationInterval = Double(refreshIntervalMin) * 60
        SettingsWindowController.shared.configure(scheduler: localScheduler, source: usageSource)
        let controller = StatusItemController(scheduler: localScheduler, source: usageSource)
        statusController = controller
        let animator = TrayAnimator(controller: controller, source: usageSource, scheduler: localScheduler)
        trayAnimator = animator
        controller.quotaPayloadProvider = { [weak animator] in animator?.quota }
        // A fresh quota or rate fetch re-renders the title right away.
        animator.onQuotaUpdated = { [weak self] in self?.applyMenuBarState() }
        animator.start()
        startTitleRefresh()
        reconcileBackgroundUsageDemand()

        // didChangeNotification carries no key and fires for EVERY write — the
        // popover height slider mid-drag, active tab, lens, quota cache. Coalesce
        // onto the next main-queue turn so one burst of writes costs one pass
        // (which now also creates status items and renders their 1x/2x images)
        // instead of one per write, without adding a timer or poller. The
        // interval and hidden-set restarts stay value-gated inside the pass for
        // the same reason: an unconditional restart turned each unrelated write
        // into a forced full log re-read.
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleDefaultsApply() }
        }

        // Debug hooks: `--open-popover` shows the popover shortly after
        // launch, `--settings` the settings window — both screenshot aids.
        if CommandLine.arguments.contains("--open-popover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                controller.showPopover()
            }
        }
        if CommandLine.arguments.contains("--settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                SettingsWindowController.shared.show()
            }
        }
        if CommandLine.arguments.contains("--icon-gallery") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                IconGalleryWindowController.show()
            }
        }
    }

    private func scheduleDefaultsApply() {
        guard !defaultsApplyScheduled else { return }
        defaultsApplyScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.defaultsApplyScheduled = false
            self.applyMenuBarState()

            let next = AppDelegate.readIntervalMin()
            if next != self.refreshIntervalMin {
                self.refreshIntervalMin = next
                self.localScheduler.fullVerificationInterval = Double(next) * 60
            }

            // A visibility change alters the filtered live rate, which applyMenuBarState
            // cannot recompute from its cached rate. Value-gate the extra fetch.
            let hiddenRaw = UserDefaults.standard.string(
                forKey: ClientRegistry.tabHiddenKey) ?? ""
            if hiddenRaw != self.lastHiddenRaw {
                self.lastHiddenRaw = hiddenRaw
                self.trayAnimator?.refreshFilteredRate()
            }

            // Settings added/removed/edited a Claude config dir — push the
            // new list to the FFI registry immediately (D1: no restart).
            let extraRootsRaw = UserDefaults.standard.string(
                forKey: ClaudeExtraRoots.storageKey) ?? ""
            if extraRootsRaw != self.lastExtraRootsRaw {
                self.lastExtraRootsRaw = extraRootsRaw
                ClaudeExtraRoots.apply()
            }

            let installed = UserDefaults.standard.integer(forKey: ClaudeExtraRoots.generationKey)
            if installed != self.installedRootGeneration {
                self.installedRootGeneration = installed
                self.clearBackgroundDisplay()
                self.localScheduler.rootsChanged()
            }
            self.reconcileBackgroundUsageDemand()
        }
    }

#if DEBUG
    /// Hermetic tray-rendering benchmark path. It intentionally skips migrations,
    /// defaults observers and all polling while preserving the
    /// shipping status-item controller, assets, renderer, and teardown ownership.
    private func startTrayAnimationCPUTest() {
        let controller = StatusItemController(scheduler: localScheduler, source: usageSource)
        statusController = controller
        let animator = TrayAnimator(controller: controller, source: usageSource, scheduler: localScheduler)
        trayAnimator = animator
        controller.updateTitle("1.0M/min")
        animator.start()
    }
#endif

    func applicationWillTerminate(_ notification: Notification) {
        titleRefreshTask?.cancel()
        localScheduler.stop()
        trayAnimator?.stop()
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        // Remove the status item / close the popover so ControlCenter tears
        // the menu-bar item down cleanly (avoids the ~40s RunningBoard
        // "waiting on exit context" stall seen on the 2026-06-16 quit).
        statusController?.tearDown()
    }

    /// Re-derive every menu-bar surface from the cached data and the current
    /// settings: the main item's title plus the individual client items.
    /// The rate comes only from the animator's demand-driven 30s reader.
    /// Both halves recompute from cache and the item pass is diffed, so calling
    /// this often is cheap.
    private func applyMenuBarState() {
        let mode = TrayMode.current
        let quotaRemaining = trayAnimator?.quotaRemaining
        // Before the title, so a gauge drawn fresh minutes ago turns grey on
        // the same pass as the title beside it (#420).
        trayAnimator?.syncStaleGauge()
        let rate = trayAnimator?.tokensPerMinRate
        statusController?.updateTitle(
            mode.title(graph: lastGraph, tokensPerMin: rate, quotaRemaining: quotaRemaining,
                       projection: trayProjection),
            color: mode.titleColor(quotaRemaining: quotaRemaining),
            quotaRemaining: mode == .quotaLeft ? quotaRemaining : nil,
            stale: mode == .quotaLeft && (trayAnimator?.readingIsStaleNow ?? false))

        let enabledClients = ClientTray.enabled()
        statusController?.reconcileClientItems(ClientTray.runtimePresentations(
            graph: lastGraph,
            payload: trayAnimator?.quota,
            enabled: enabledClients,
            selections: ClientTray.selections(),
            hidden: ClientRegistry.hiddenTabClients(),
            officialClients: enabledClients.isEmpty ? [] : AgentIconView.availableOfficialClientIDs()))
    }

    /// Only the menu-bar title and visible client items need a background graph.
    func reconcileBackgroundUsageDemand(trayNeedsGraph: Bool? = nil) {
        let trayNeedsGraph = trayNeedsGraph ?? (TrayMode.current.needsGraph
            || !ClientTray.enabled().subtracting(ClientRegistry.hiddenTabClients()).isEmpty)
        // lastGraph is last-good display state, not a native lease. Dropping it
        // here blanks resumed titles/client items until a refresh succeeds.
        guard trayNeedsGraph else {
            trayProjection = nil
            if let session = backgroundUsageSession { localScheduler.release(session) }
            backgroundUsageSession = nil
            return
        }
        if trayProjection == nil, let lastGraph {
            trayProjection = TrayDisplayProjection(graph: lastGraph)
        }
        let session = backgroundUsageSession ?? localScheduler.openSession(background: true)
        backgroundUsageSession = session
        localScheduler.update(session, queries: [.init(kind: "graph")], active: false) { [weak self] query, result in
            guard let self, query.year == nil,
                  case .success(.graph(let graph)) = result else { return }
            self.lastGraph = graph
            self.trayProjection = TrayDisplayProjection(graph: graph)
            self.applyMenuBarState()
        }
    }

    private func clearBackgroundDisplay() {
        lastGraph = nil
        trayProjection = nil
        applyMenuBarState()
    }

    /// Stale quota rendering has its own cheap cadence, even when no local
    /// rate or graph consumer exists. Quota network polling stays independent.
    private func startTitleRefresh() {
        titleRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.applyMenuBarState()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

}
