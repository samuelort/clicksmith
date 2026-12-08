import AppKit
import IOKit.hid
import CoreGraphics
import ClicksmithCore

/// The engine's coordinator on the main thread: configuration, frontmost app, IPC with the
/// settings app, permissions, sleep and wake, and the status file.
///
/// Since 2.1 it never handles input itself. `InputService` owns the HID manager, the
/// devices, press dispatch and the suppression tap on a dedicated `InputThread`; this class
/// sends it an `InputContext` whenever something relevant changes and receives snapshots
/// back for the status file.
final class Engine: NSObject {
    private let inputThread = InputThread()
    private var input: InputService!
    private var hidRequested = false
    private var inputSnapshot = InputSnapshot()

    // Configuration (main thread only)
    private var config = ClicksmithConfig()
    private var compiled = CompiledConfig(ClicksmithConfig())

    // Context
    private var frontmostBundleID: String?
    private var frontmostName: String?
    private var emergencyPaused = false

    // Learning lifecycle (the observing itself happens on the input thread)
    private var learnRequest: LearnRequest?
    private var learnTimeout: DispatchWorkItem?

    private let hotKey = EmergencyHotKey()

    // Status
    private var status = EngineStatus(engineVersion: ClicksmithInfo.version, pid: getpid())
    private let statusWriter = StatusWriter()
    private var wakeRestartScheduled = false
    private var permissionTimer: Timer?
    private var diagnostic = false

    // MARK: - Startup

    func start() {
        inputThread.start()
        input = InputService(thread: inputThread, performer: ActionPoster())
        input.onSnapshot = { [weak self] snap in self?.inputChanged(snap) }
        input.onLearnResult = { [weak self] result in self?.learnResultArrived(result) }
        input.onHIDFailure = { [weak self] code in self?.hidFailed(code) }

        carryOverPreviousStatus()
        loadConfigSync()
        observeSystem()
        observeIPC()

        let front = NSWorkspace.shared.frontmostApplication
        frontmostBundleID = front?.bundleIdentifier
        frontmostName = front?.localizedName
        noteExternal(front)

        hotKey.onPress = { [weak self] in self?.emergencyPause() }
        applyConfig()

        status.accessibility = CGPreflightPostEventAccess()
        if !status.accessibility { _ = CGRequestPostEventAccess() }

        let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        if access == kIOHIDAccessTypeGranted {
            status.inputMonitoring = "granted"
            hidRequested = true
            input.openHID()
        } else {
            status.inputMonitoring = access == kIOHIDAccessTypeDenied ? "denied" : "unknown"
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            status.lastError = "Input Monitoring is not granted. Allow “Clicksmith Engine” in Privacy & Security."
            EngineLog.write("Waiting for Input Monitoring permission")
        }

        permissionTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.periodicCheck()
        }
        permissionTimer?.tolerance = 1
        EngineLog.write("Clicksmith Engine \(ClicksmithInfo.version) started\(status.startedAfterWake ? " (wake recovery)" : "")")
        publishStatus(now: true)
    }

    private func carryOverPreviousStatus() {
        guard let previous = IPCFiles.read(EngineStatus.self, from: ClicksmithPaths.status) else { return }
        status.lastSleep = previous.lastSleep
        status.lastWake = previous.lastWake
        status.lastWakeRecovery = previous.lastWakeRecovery
        status.lastExternalBundleID = previous.lastExternalBundleID
        status.lastExternalAppName = previous.lastExternalAppName
        if previous.pendingWakeRestart {
            status.startedAfterWake = true
            status.lastWakeRecovery = Date()
        }
    }

    private func hidFailed(_ result: IOReturn) {
        status.lastError = "Could not open HID manager (\(result)). Restarting with a fresh process."
        EngineLog.write("ERROR: could not open HID manager (\(result)); exiting so launchd starts a fresh process")
        publishStatus(now: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(1) }
    }

    private func inputChanged(_ snap: InputSnapshot) {
        let firstStart = inputSnapshot.hidStarted == nil && snap.hidStarted != nil
        inputSnapshot = snap
        if firstStart { status.lastError = nil }
        publishStatus()
    }

    // MARK: - Learning

    private func beginLearning() {
        guard let req = IPCFiles.read(LearnRequest.self, from: ClicksmithPaths.learnRequest),
              Date().timeIntervalSince(req.startedAt) < 30 else { return }
        learnTimeout?.cancel()
        learnRequest = req
        input.beginLearning(req)
        let timeout = DispatchWorkItem { [weak self] in self?.endLearning(writeResult: true) }
        learnTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + req.timeout, execute: timeout)
        EngineLog.write("Button learning started (\(req.mode.rawValue))")
    }

    private func learnResultArrived(_ result: LearnResult) {
        guard let req = learnRequest, req.id == result.requestID else { return }
        IPCFiles.write(result, to: ClicksmithPaths.learnResult)
        DarwinNotify.post(IPCName.learnResult)
        if result.finished { endLearning(writeResult: false) }
    }

    private func endLearning(writeResult: Bool) {
        guard let req = learnRequest else { return }
        learnTimeout?.cancel()
        learnTimeout = nil
        learnRequest = nil
        input.endLearning { found in
            if writeResult {
                IPCFiles.write(LearnResult(requestID: req.id, buttons: found, finished: true), to: ClicksmithPaths.learnResult)
                DarwinNotify.post(IPCName.learnResult)
            }
            EngineLog.write("Button learning ended (\(found.count) detected)")
        }
    }

    // MARK: - Configuration

    private func loadConfigSync() {
        do { config = try ConfigStore.load() }
        catch {
            status.lastError = "\(error)"
            EngineLog.write("ERROR: \(error) — running with empty configuration")
        }
    }

    private func reloadConfig() {
        // Parse off the main thread, swap on the main thread.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try ConfigStore.load() }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let c):
                    self.config = c
                    self.status.lastError = nil
                    self.applyConfig()
                case .failure(let e):
                    // Keep the last good configuration running.
                    self.status.lastError = "Configuration not applied: \(e)"
                    EngineLog.write("ERROR: configuration not applied: \(e)")
                    self.publishStatus()
                }
            }
        }
    }

    private func applyConfig() {
        compiled = CompiledConfig(config)
        diagnostic = config.settings.diagnosticModeActive
        // The escape hatch stays on whenever left/right-click blocking is allowed.
        if config.settings.emergencyHotKeyEffective { hotKey.register() } else { hotKey.unregister() }
        refreshContext()
    }

    /// Sends the input thread a fresh context: watch lists and suppression for the frontmost app.
    private func refreshContext() {
        let active = !(config.settings.paused || emergencyPaused)
        input.apply(InputContext(compiled: compiled, bundleID: frontmostBundleID, active: active,
                                 repeatGuardMs: config.settings.duplicateGuardMs, diagnostic: diagnostic,
                                 suppressedButtons: active ? compiled.suppressedSystemButtons(bundleID: frontmostBundleID) : []))
        status.paused = config.settings.paused
        status.emergencyPaused = emergencyPaused
        status.activeMappings = compiled.mappings.count
        updateFrontmostStatus()
        publishStatus()
    }

    private func updateFrontmostStatus() {
        status.frontmostBundleID = frontmostBundleID
        status.frontmostAppName = frontmostName
        status.activeProfile = compiled.profileName(bundleID: frontmostBundleID, appName: frontmostName)
    }

    // MARK: - System events

    private func observeSystem() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(appActivated(_:)),
                       name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    /// Remembers the last app in front that isn't Clicksmith, so the UI can show its profile.
    private func noteExternal(_ app: NSRunningApplication?) {
        guard let id = app?.bundleIdentifier, !ClicksmithInfo.isOwnBundle(id) else { return }
        status.lastExternalBundleID = id
        status.lastExternalAppName = app?.localizedName
    }

    /// Most app switches don't involve an app with overrides. Those only update the
    /// status (coalesced write) instead of rebuilding watch lists and the event tap.
    @objc private func appActivated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let previous = frontmostBundleID
        frontmostBundleID = app?.bundleIdentifier
        frontmostName = app?.localizedName
        noteExternal(app)
        if compiled.profileDiffers(previous, frontmostBundleID) {
            refreshContext()
        } else {
            updateFrontmostStatus()
            publishStatus()
        }
    }

    @objc private func willSleep() {
        status.lastSleep = Date()
        EngineLog.write("System will sleep")
        publishStatus(now: true)
    }

    /// Proven v3.5 recovery: don't repair IOHID in-process; exit cleanly and let launchd
    /// start a fresh process, which recreates IOHIDManager and enumerates explicitly.
    @objc private func didWake() {
        guard !wakeRestartScheduled else { return }
        wakeRestartScheduled = true
        status.lastWake = Date()
        status.pendingWakeRestart = true
        let delay = config.settings.wakeRestartDelay
        EngineLog.write("System woke; fresh-process restart in \(delay)s")
        publishStatus(now: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.input.shutdown()
            EngineLog.write("Wake recovery: exiting cleanly; launchd will start a fresh engine")
            exit(0)
        }
    }

    // MARK: - IPC

    private func observeIPC() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        let names = [IPCName.configChanged, IPCName.learnStart, IPCName.learnStop, IPCName.resumeFromEmergency]
        for name in names {
            CFNotificationCenterAddObserver(center, observer, { _, observer, name, _, _ in
                guard let observer, let name else { return }
                let engine = Unmanaged<Engine>.fromOpaque(observer).takeUnretainedValue()
                let value = name.rawValue as String
                DispatchQueue.main.async { engine.handleIPC(value) }
            }, name as CFString, nil, .deliverImmediately)
        }
    }

    private func handleIPC(_ name: String) {
        switch name {
        case IPCName.configChanged: reloadConfig()
        case IPCName.learnStart: beginLearning()
        case IPCName.learnStop: endLearning(writeResult: true)
        case IPCName.resumeFromEmergency:
            // Any local process can post a notification, so require the app's request file.
            guard let req = IPCFiles.read(ResumeRequest.self, from: ClicksmithPaths.resumeRequest), req.isFresh else {
                EngineLog.write("Ignored resume request without a valid request file")
                return
            }
            try? FileManager.default.removeItem(at: ClicksmithPaths.resumeRequest)
            emergencyPaused = false
            EngineLog.write("Resumed after emergency pause")
            refreshContext()
        default: break
        }
    }

    private func emergencyPause() {
        emergencyPaused = true
        EngineLog.write("Emergency pause (⌃⌥⌘⎋): all mappings and suppression disabled")
        refreshContext()
    }

    // MARK: - Periodic checks (main thread, every 5 s)

    private func periodicCheck() {
        var changed = false
        let ax = CGPreflightPostEventAccess()
        if ax != status.accessibility { status.accessibility = ax; changed = true }

        let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        let im = access == kIOHIDAccessTypeGranted ? "granted" : (access == kIOHIDAccessTypeDenied ? "denied" : "unknown")
        if im != status.inputMonitoring {
            status.inputMonitoring = im
            changed = true
            if im == "granted" && !hidRequested {
                EngineLog.write("Input Monitoring granted; restarting with a fresh process")
                publishStatus(now: true)
                exit(0)
            }
        }

        let diag = config.settings.diagnosticModeActive
        if diag != diagnostic {
            diagnostic = diag
            refreshContext()
            changed = true
        }
        if diagnostic {
            input.readLatency { [weak self] value in
                guard let self, let value else { return }
                self.status.latencyAvgMicros = value.avg
                self.status.latencyMaxMicros = value.max
                self.publishStatus()
            }
        } else if status.latencyAvgMicros != nil {
            status.latencyAvgMicros = nil
            status.latencyMaxMicros = nil
            changed = true
        }
        if changed { publishStatus() }
    }

    private func publishStatus(now: Bool = false) {
        status.devices = inputSnapshot.devices
        status.listeningDevices = inputSnapshot.listeningDevices
        status.suppressionActive = inputSnapshot.suppressionActive
        status.lastHIDStart = inputSnapshot.hidStarted ?? status.lastHIDStart
        status.lastEnumeration = inputSnapshot.lastEnumeration ?? status.lastEnumeration
        if now { statusWriter.writeNow(status) } else { statusWriter.write(status) }
    }
}
