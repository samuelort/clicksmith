import Foundation
import AppKit
import ServiceManagement
import ClicksmithCore

/// Manages the engine's per-user launchd job (KeepAlive restarts the engine after its clean wake exit).
///
/// 2.1: "Start at login" uses `SMAppService.agent` with the launch agent plist bundled in
/// Clicksmith.app (Contents/Library/LaunchAgents), so the engine shows up by name in
/// System Settings › General › Login Items and follows the app when it moves. If macOS
/// refuses the registration (for example on some ad-hoc signed builds), it falls back to the
/// 2.0 hand-written plist in ~/Library/LaunchAgents and remembers that, so the engine always runs.
///
/// - "Start at login" ON  → SMAppService agent (fallback: plist in ~/Library/LaunchAgents)
/// - "Start at login" OFF → plist in Application Support, loaded for this session only
/// All methods that run launchctl block, so call them through `perform` (background queue).
final class EngineController {
    let label = ClicksmithInfo.engineLabel
    /// Name of the plist in Clicksmith.app/Contents/Library/LaunchAgents, written by the build script.
    var bundledPlistName: String { "\(label).plist" }
    private static let fallbackKey = "EngineUsesLegacyLaunchAgent"

    var engineAppURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LoginItems/Clicksmith Engine.app")
    }
    var engineExecutable: URL { engineAppURL.appendingPathComponent("Contents/MacOS/ClicksmithEngine") }
    var isBundled: Bool { FileManager.default.isExecutableFile(atPath: engineExecutable.path) }
    private var hasBundledPlist: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LaunchAgents/\(bundledPlistName)").path)
    }

    private var service: SMAppService { SMAppService.agent(plistName: bundledPlistName) }

    private var loginPlist: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    private var sessionPlist: URL { ClicksmithPaths.supportDirectory.appendingPathComponent("\(label).plist") }

    /// True when "start at login" had to fall back to the hand-written launch agent.
    private var usesLegacyFallback: Bool {
        get { UserDefaults.standard.bool(forKey: Self.fallbackKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.fallbackKey) }
    }

    var isInstalled: Bool {
        service.status == .enabled || service.status == .requiresApproval
            || FileManager.default.fileExists(atPath: loginPlist.path) || FileManager.default.fileExists(atPath: sessionPlist.path)
    }

    private var domain: String { "gui/\(getuid())" }

    private static let approvalMessage =
        "Allow “Clicksmith” in System Settings › General › Login Items so the engine can start at login."

    func perform(_ work: @escaping () -> String?, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let message = work()
            DispatchQueue.main.async { completion(message) }
        }
    }

    /// Installs or reinstalls the job and starts it. Returns an error message or nil.
    func install(atLogin: Bool) -> String? {
        guard isBundled else { return "Engine not found inside the app bundle. Run scripts/install.sh." }
        stopAndWait()
        ClicksmithPaths.ensureDirectory()
        if atLogin {
            try? FileManager.default.removeItem(at: sessionPlist)
            if hasBundledPlist {
                switch registerService() {
                case .registered:
                    try? FileManager.default.removeItem(at: loginPlist)
                    usesLegacyFallback = false
                    return nil
                case .needsApproval:
                    try? FileManager.default.removeItem(at: loginPlist)
                    usesLegacyFallback = false
                    SMAppService.openSystemSettingsLoginItems()
                    return Self.approvalMessage
                case .failed(let why):
                    AppLog.write("SMAppService registration failed (\(why)); using ~/Library/LaunchAgents")
                }
            }
            usesLegacyFallback = true
            return bootstrap(plist: loginPlist)
        } else {
            unregisterService()
            try? FileManager.default.removeItem(at: loginPlist)
            usesLegacyFallback = false
            return bootstrap(plist: sessionPlist)
        }
    }

    func uninstall() -> String? {
        stopAndWait()
        unregisterService()
        try? FileManager.default.removeItem(at: loginPlist)
        try? FileManager.default.removeItem(at: sessionPlist)
        usesLegacyFallback = false
        return nil
    }

    func restart() -> String? {
        let (code, out) = launchctl(["kickstart", "-k", "\(domain)/\(label)"])
        return code == 0 ? nil : "Restart failed: \(out)"
    }

    func isLoaded() -> Bool { launchctl(["print", "\(domain)/\(label)"]).0 == 0 }

    /// Makes sure the engine runs if it should, and that the job points at this copy of the app
    /// (e.g. after moving it to /Applications). Moves 2.0 installs over to SMAppService once.
    func ensureRunning(settings: EngineSettings) -> String? {
        guard settings.engineEnabled else { return nil }
        if settings.launchEngineAtLogin {
            if service.status == .requiresApproval { return Self.approvalMessage }
            let legacyPointsHere = Self.program(of: loginPlist) == engineExecutable.path
            if usesLegacyFallback || !hasBundledPlist {
                if legacyPointsHere && isLoaded() { return nil }
            } else if service.status == .enabled && !FileManager.default.fileExists(atPath: loginPlist.path)
                        && loadedFromThisBundle() {
                return nil
            }
            return install(atLogin: true)
        }
        if Self.program(of: sessionPlist) == engineExecutable.path && isLoaded() { return nil }
        return install(atLogin: false)
    }

    // MARK: - SMAppService

    private enum Registration { case registered, needsApproval, failed(String) }

    private func registerService() -> Registration {
        let s = service
        if s.status == .enabled { try? s.unregister() }   // re-register so it points at this copy of the app
        do {
            try s.register()
        } catch {
            if s.status == .requiresApproval { return .needsApproval }
            return .failed(error.localizedDescription)
        }
        switch s.status {
        case .enabled:
            // RunAtLoad starts it; give launchd a moment so callers see it running.
            for _ in 0..<20 where !isLoaded() { Thread.sleep(forTimeInterval: 0.15) }
            return .registered
        case .requiresApproval:
            return .needsApproval
        default:
            return .failed("status \(s.status.rawValue) after registering")
        }
    }

    private func unregisterService() {
        let s = service
        if s.status == .enabled || s.status == .requiresApproval { try? s.unregister() }
    }

    /// The running job was registered from this app bundle, not an older copy elsewhere.
    private func loadedFromThisBundle() -> Bool {
        let (code, out) = launchctl(["print", "\(domain)/\(label)"])
        return code == 0 && out.contains(Bundle.main.bundleURL.path)
    }

    // MARK: - launchctl

    private func bootstrap(plist target: URL) -> String? {
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try plistData().write(to: target, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        } catch {
            return "Could not write launch agent: \(error.localizedDescription)"
        }
        var lastError = ""
        for attempt in 1...5 {   // retry for the launchd bootout race
            let (code, out) = launchctl(["bootstrap", domain, target.path])
            if code == 0 { return nil }
            lastError = out
            Thread.sleep(forTimeInterval: Double(attempt) * 0.4)
        }
        return "launchctl bootstrap failed: \(lastError)"
    }

    private static func program(of plist: URL) -> String? {
        NSDictionary(contentsOf: plist)?["Program"] as? String
    }

    private func stopAndWait() {
        _ = launchctl(["bootout", "\(domain)/\(label)"])
        for _ in 0..<20 where isLoaded() { Thread.sleep(forTimeInterval: 0.15) }
    }

    private func plistData() throws -> Data {
        let dict: [String: Any] = [
            "Label": label,
            "Program": engineExecutable.path,
            "ProgramArguments": [engineExecutable.path],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ThrottleInterval": 3,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
            "AssociatedBundleIdentifiers": [Bundle.main.bundleIdentifier ?? "app.clicksmith.Clicksmith"],
            "StandardOutPath": ClicksmithPaths.logFile.path,
            "StandardErrorPath": ClicksmithPaths.logFile.path
        ]
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    @discardableResult
    func launchctl(_ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()   // read before wait: no pipe deadlock
        p.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        return (p.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// "Open Clicksmith at login" for the menu bar app itself.
enum MenuBarLoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return "macOS refused: \(error.localizedDescription). Make sure Clicksmith is in /Applications."
        }
    }
}

/// One-time migration from the stand-alone rival3-dpi engine, so the DPI button doesn't fire twice.
enum LegacyMigration {
    static var legacyPlist: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(ClicksmithInfo.legacyRivalLabel).plist")
    }
    static var backupPlist: URL { ClicksmithPaths.supportDirectory.appendingPathComponent("rival3-dpi.plist.backup") }
    static var isLegacyInstalled: Bool { FileManager.default.fileExists(atPath: legacyPlist.path) }
    static var canRestore: Bool { FileManager.default.fileExists(atPath: backupPlist.path) && !isLegacyInstalled }

    /// Stops rival3-dpi (files kept as a backup) and returns the equivalent Clicksmith mapping.
    static func migrate(using engine: EngineController) -> ButtonMapping {
        engine.launchctl(["bootout", "gui/\(getuid())/\(ClicksmithInfo.legacyRivalLabel)"])
        ClicksmithPaths.ensureDirectory()
        try? FileManager.default.removeItem(at: backupPlist)
        try? FileManager.default.moveItem(at: legacyPlist, to: backupPlist)
        return ButtonMapping(device: KnownDevices.rival, deviceName: "Rival 3 Wireless Gen 2",
                             button: KnownDevices.rivalDPI, label: "DPI Button", systemButtonNumber: nil,
                             defaultAction: ButtonAction.sending(.screenshot))
    }

    static func restore(using engine: EngineController) -> String? {
        do { try FileManager.default.moveItem(at: backupPlist, to: legacyPlist) }
        catch { return error.localizedDescription }
        let (code, out) = engine.launchctl(["bootstrap", "gui/\(getuid())", legacyPlist.path])
        return code == 0 ? nil : out
    }
}
