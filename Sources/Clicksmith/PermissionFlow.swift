import AppKit
import ClicksmithCore

/// The two macOS permissions Clicksmith Engine needs.
enum EnginePermission: CaseIterable, Identifiable {
    case inputMonitoring, accessibility
    var id: Self { self }

    /// The exact pane in System Settings › Privacy & Security.
    var settingsURL: URL {
        switch self {
        case .inputMonitoring: return SystemSettingsLink.inputMonitoring
        case .accessibility: return SystemSettingsLink.accessibility
        }
    }

    func isGranted(in state: AppState) -> Bool {
        switch self {
        case .inputMonitoring: return state.inputMonitoringGranted
        case .accessibility: return state.accessibilityGranted
        }
    }
}

/// Smoother permission setup (2.2).
///
/// "Open" sends the user straight to the right pane. While they are there, the app re-reads
/// the engine's status every second, so the checklist turns green without any clicks. When
/// they come back to Clicksmith with a permission still shown as missing, the app restarts
/// the engine once by itself: a fresh process always sees a new grant, where a running one
/// may only notice on its next periodic check. The user never has to press Restart Engine.
final class PermissionFlow {
    static let shared = PermissionFlow()

    private var awaitingReturn = false
    private var lastRestart = Date.distantPast
    private var poll: Timer?
    private var pollUntil = Date.distantPast
    private var observer: NSObjectProtocol?

    /// Called once at launch.
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.appBecameActive()
            }
    }

    /// Opens System Settings at the pane for `permission` and watches for the change.
    func open(_ permission: EnginePermission) {
        AppLog.step("Permissions: opening System Settings for \(permission)")
        awaitingReturn = true
        NSWorkspace.shared.open(permission.settingsURL)
        startPolling()
    }

    /// Restarts the engine now (the manual fallback, also used after adding it by hand).
    func restartEngine() {
        let state = AppState.shared
        lastRestart = Date()
        state.engine.perform({ state.engine.restart() }) { message in
            state.engineMessage = message
            state.refreshStatus()
        }
    }

    private func appBecameActive() {
        let state = AppState.shared
        state.refreshStatus()
        guard awaitingReturn else { return }
        guard state.engineRunning, state.missingPermissions > 0 else {
            if state.missingPermissions == 0 { finish() }
            return
        }
        guard Date().timeIntervalSince(lastRestart) > 5 else { return }
        AppLog.step("Permissions: back from System Settings with \(state.missingPermissions) missing; restarting the engine")
        restartEngine()
    }

    private func startPolling() {
        pollUntil = Date().addingTimeInterval(600)
        guard poll == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    private func tick() {
        let state = AppState.shared
        state.refreshStatus()
        if state.engineRunning && state.missingPermissions == 0 {
            AppLog.step("Permissions: all granted")
            finish()
        } else if Date() > pollUntil {
            finish()
        }
    }

    private func finish() {
        awaitingReturn = false
        poll?.invalidate()
        poll = nil
    }
}
