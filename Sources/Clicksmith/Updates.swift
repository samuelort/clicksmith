import AppKit
import Sparkle
import ClicksmithCore

/// 3.0: in-app updates through Sparkle 2.
///
/// The feed (appcast.xml) lives on the repository's `appcast` branch and is written by the release
/// workflow. Every download is checked against the EdDSA key in Info.plist (SUPublicEDKey) before
/// anything is installed, so only builds signed with the project's private key can replace the app.
/// Sparkle asks once (on the second launch) whether to check automatically; "Check for Updates…"
/// always works. Nothing about the user or their Mac is sent: system profiling stays off.
///
/// After Sparkle swaps the bundle and relaunches the app, `AppState.restartEngineIfOutdated()`
/// restarts the engine so it runs the new build too.
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static let shared = Updates()

    private var controller: SPUStandardUpdaterController?
    /// A newer version found by a scheduled check that the user hasn't looked at yet.
    @Published private(set) var pendingVersion: String?

    private static let betaKey = "UpdatesIncludeBetas"

    /// False in builds without an update key (source builds, CI checks) and when not run from an app bundle.
    var isAvailable: Bool { controller != nil }
    var updater: SPUUpdater? { controller?.updater }

    /// Betas and release candidates. On by default for people already running one.
    var includeBetas: Bool {
        get { UserDefaults.standard.object(forKey: Self.betaKey) as? Bool ?? ClicksmithInfo.isPrerelease }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.betaKey)
            objectWillChange.send()
            updater?.resetUpdateCycleAfterShortDelay()
        }
    }

    var automaticallyChecks: Bool {
        get { updater?.automaticallyChecksForUpdates ?? false }
        set { updater?.automaticallyChecksForUpdates = newValue; objectWillChange.send() }
    }

    var automaticallyInstalls: Bool {
        get { updater?.automaticallyDownloadsUpdates ?? false }
        set { updater?.automaticallyDownloadsUpdates = newValue; objectWillChange.send() }
    }

    var lastCheck: Date? { updater?.lastUpdateCheckDate }

    static var isConfigured: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        let key = (info["SUPublicEDKey"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let feed = (info["SUFeedURL"] as? String) ?? ""
        return Bundle.main.bundleURL.pathExtension == "app" && !key.isEmpty && feed.hasPrefix("https://")
    }

    func start() {
        guard controller == nil else { return }
        guard Self.isConfigured else {
            AppLog.step("Updates off: this build has no update key")
            return
        }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        AppLog.step("Updates on (\(includeBetas ? "betas included" : "releases only"))")
    }

    /// "Check for Updates…" from a menu or Settings. A menu bar app has to come forward first.
    @objc func checkForUpdates(_ sender: Any?) {
        guard let controller else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(sender)
    }

    var canCheck: Bool { updater?.canCheckForUpdates ?? false }

    // MARK: - SPUUpdaterDelegate

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        includeBetas ? ["beta"] : []
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        AppLog.step("Update installed; relaunching")
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        AppLog.step("Update check ended: \(error.localizedDescription)")
    }

    // MARK: - SPUStandardUserDriverDelegate

    /// Clicksmith lives in the menu bar, so a scheduled update must not jump in front of other apps.
    /// Sparkle shows it behind them, and the menu bar menu gets an "Update to …" item meanwhile.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if !state.userInitiated { pendingVersion = update.displayVersionString }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        pendingVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        pendingVersion = nil
    }

    /// Shows "3.0 Beta 2" instead of the bare "3.0.0" that both betas share.
    func standardUserDriverRequestsVersionDisplayer() -> SUVersionDisplay? { VersionDisplay() }
}

private final class VersionDisplay: NSObject, SUVersionDisplay {
    func formatUpdateDisplayVersion(fromUpdate update: SUAppcastItem,
                                    andBundleDisplayVersion inOutBundleDisplayVersion: AutoreleasingUnsafeMutablePointer<NSString>,
                                    withBundleVersion bundleVersion: String) -> String {
        inOutBundleDisplayVersion.pointee = ClicksmithInfo.displayVersion as NSString
        return update.displayVersionString
    }

    func formatBundleDisplayVersion(_ bundleDisplayVersion: String, withBundleVersion bundleVersion: String,
                                    matchingUpdate: SUAppcastItem?) -> String {
        ClicksmithInfo.displayVersion
    }
}
